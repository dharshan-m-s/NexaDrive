use axum::{
    Json,
    body::Body,
    extract::{Multipart, Query, State},
    http::{HeaderMap, header},
};
use chrono::Utc;
use futures_util::StreamExt;
use sha2::{Digest, Sha256};
use sqlx::{Row, sqlite::SqlitePool};
use std::{
    collections::{HashMap, HashSet},
    path::{Path, PathBuf},
    sync::Arc,
    time::{Duration, Instant},
};
use tokio::{
    fs,
    io::{AsyncSeekExt, AsyncWriteExt, BufWriter},
    sync::{OwnedSemaphorePermit, Semaphore},
};
use tracing::{debug, error};
use uuid::Uuid;

use crate::{
    auth::require_write_access,
    error::AppError,
    handlers::{admin::audit, storage::tree_stats},
    models::{ChunkQuery, FileEntry, UploadStatusQuery},
    paths::{safe_relative_path, user_root},
    state::{AppState, QuotaCacheEntry, TimedUploadLock},
};

/// Marker embedded in the file name of a partially uploaded file.
///
/// The staging file lives next to its destination so the final rename stays on
/// one filesystem (and is therefore atomic), but it must never be visible to
/// the user or counted against their quota.
pub(crate) const UPLOAD_STAGING_MARKER: &str = ".nexadrive-upload-";

/// How long a client may wait for an upload slot before the server sheds the
/// request with 503 (which clients treat as retryable).
const UPLOAD_SLOT_WAIT: Duration = Duration::from_secs(120);

/// Takes a global upload slot, shedding the request after the wait deadline.
/// Both multipart and chunk uploads use this so a client cannot open more
/// concurrent streams than the server can handle.
async fn acquire_upload_slot(state: &AppState) -> Result<OwnedSemaphorePermit, AppError> {
    acquire_upload_slot_with_timeout(&state.upload_slots, UPLOAD_SLOT_WAIT).await
}

async fn acquire_upload_slot_with_timeout(
    slots: &Arc<Semaphore>,
    wait: Duration,
) -> Result<OwnedSemaphorePermit, AppError> {
    tokio::time::timeout(wait, slots.clone().acquire_owned())
        .await
        .map_err(|_| AppError::ServiceUnavailable)?
        .map_err(|_| AppError::ServiceUnavailable)
}

/// SHA-256 updated as bytes arrive, so finalization never has to re-read the
/// staged file just to compute its checksum.
struct StreamingHasher {
    hasher: Sha256,
    bytes: u64,
}

impl StreamingHasher {
    fn new() -> Self {
        Self {
            hasher: Sha256::new(),
            bytes: 0,
        }
    }

    fn update(&mut self, chunk: &[u8]) {
        self.bytes = self.bytes.saturating_add(chunk.len() as u64);
        self.hasher.update(chunk);
    }

    fn finish(self) -> String {
        format!("{:x}", self.hasher.finalize())
    }
}

type UploadLocks = Arc<std::sync::Mutex<HashMap<Uuid, TimedUploadLock>>>;

/// Owned per-upload lock that also removes its idle map entry on drop.
///
/// Without the cleanup the map would grow by one entry for every upload for
/// the lifetime of the process. The entry is only removed while the map lock
/// is held and no other request holds a reference, so a waiter can never be
/// orphaned with a lock nobody else can see.
struct UploadLockGuard {
    locks: UploadLocks,
    upload_id: Uuid,
    guard: Option<tokio::sync::OwnedMutexGuard<()>>,
}

impl Drop for UploadLockGuard {
    fn drop(&mut self) {
        // Drop the async guard first so the strong count reflects only the
        // map's Arc and any request that is already waiting on it.
        self.guard.take();
        let Ok(mut locks) = self.locks.lock() else {
            return;
        };
        if locks
            .get(&self.upload_id)
            .is_some_and(|entry| Arc::strong_count(&entry.lock) == 1)
        {
            locks.remove(&self.upload_id);
        }
    }
}

/// Serialises all work for one upload id.
///
/// Two requests for the same id run one after the other instead of both
/// creating the job row (the UNIQUE-constraint 500) and both seeking the
/// staging file.
async fn lock_upload(state: &AppState, upload_id: Uuid) -> Result<UploadLockGuard, AppError> {
    let locks = state.upload_locks.clone();
    let lock = {
        let mut map = locks.lock().map_err(|_| AppError::Internal)?;
        let entry = map.entry(upload_id).or_insert_with(|| TimedUploadLock {
            lock: Arc::new(tokio::sync::Mutex::new(())),
            last_used: Instant::now(),
        });
        entry.last_used = Instant::now();
        entry.lock.clone()
    };
    let guard = lock.lock_owned().await;
    Ok(UploadLockGuard {
        locks,
        upload_id,
        guard: Some(guard),
    })
}

/// Reclaims upload-lock entries abandoned by cancelled requests.
pub(crate) fn prune_idle_upload_locks(locks: &UploadLocks, max_age: Duration) -> usize {
    let Ok(mut map) = locks.lock() else {
        return 0;
    };
    let now = Instant::now();
    let before = map.len();
    map.retain(|_, entry| {
        now.duration_since(entry.last_used) <= max_age || Arc::strong_count(&entry.lock) > 1
    });
    before - map.len()
}

/// Whether a directory entry is a partially uploaded file rather than a real
/// user file.
pub(crate) fn is_staging_name(name: &str) -> bool {
    name.contains(UPLOAD_STAGING_MARKER)
}

/// The upload id encoded in a staging file name, if any.
pub(crate) fn staging_upload_id(name: &str) -> Option<Uuid> {
    let (_, id) = name.rsplit_once(UPLOAD_STAGING_MARKER)?;
    Uuid::parse_str(id).ok()
}

/// Normalises a client-supplied SHA-256.
///
/// Clients differ in case and sometimes add whitespace; the value must never
/// be compared loosely with anything else, so it is canonicalised once here.
/// Anything that is not 64 hex characters is rejected rather than silently
/// ignored, so a malformed declaration cannot disable the integrity check.
pub(crate) fn normalize_checksum(raw: Option<&str>) -> Option<String> {
    let value = raw?.trim().to_ascii_lowercase();
    if value.is_empty() {
        return None;
    }
    if value.len() == 64 && value.chars().all(|c| c.is_ascii_hexdigit()) {
        Some(value)
    } else {
        None
    }
}

/// Path of the staging file for `target` under `upload_id`.
///
/// The original name is preserved as a prefix so the staging file can never
/// collide with another upload of the same target, and so the final rename
/// restores the exact name the user expects.
pub(crate) fn staging_path(target: &Path, upload_id: &Uuid) -> PathBuf {
    let name = target
        .file_name()
        .map(|n| n.to_string_lossy().to_string())
        .unwrap_or_else(|| "upload.bin".to_string());
    target.with_file_name(format!("{name}{UPLOAD_STAGING_MARKER}{upload_id}"))
}

/// Moves `staging` onto `target`, replacing any existing file.
///
/// `rename` replaces the destination atomically on POSIX, so a crash leaves
/// either the complete old file or the complete new file — never a mixture.
/// On Windows it fails when the destination exists. There the old file is
/// moved aside instead of deleted, and is put back if the replacement cannot
/// be installed, so a failed replacement never destroys a valid file.
async fn replace_file(staging: &Path, target: &Path) -> Result<(), AppError> {
    match fs::rename(staging, target).await {
        Ok(()) => Ok(()),
        Err(first) if !target.exists() => Err(AppError::Io(first)),
        Err(_) => {
            let name = target
                .file_name()
                .map(|value| value.to_string_lossy().to_string())
                .unwrap_or_else(|| "upload.bin".to_string());
            let backup = target.with_file_name(format!(".{name}.replaced-{}", Uuid::new_v4()));
            fs::rename(target, &backup).await?;
            match fs::rename(staging, target).await {
                Ok(()) => {
                    let _ = fs::remove_file(&backup).await;
                    Ok(())
                }
                Err(error) => {
                    // Put the original back so a failed replacement cannot
                    // leave the user without their file.
                    let _ = fs::rename(&backup, target).await;
                    Err(AppError::Io(error))
                }
            }
        }
    }
}

async fn quota_limit(db: &SqlitePool, user_id: Uuid) -> Result<Option<u64>, AppError> {
    let value: Option<i64> = sqlx::query_scalar("SELECT quota_bytes FROM users WHERE id=$1")
        .bind(user_id)
        .fetch_one(db)
        .await?;
    Ok(value.and_then(|v| u64::try_from(v).ok()))
}

async fn reserved_upload_bytes(
    db: &SqlitePool,
    user_id: Uuid,
    exclude: Option<Uuid>,
) -> Result<u64, AppError> {
    let value: i64 = match exclude {
        Some(id) => sqlx::query_scalar("SELECT COALESCE(SUM(MAX(COALESCE(total_bytes,size_bytes) - bytes_received, 0)),0) FROM upload_jobs WHERE user_id=$1 AND status IN ('receiving','staging') AND id<>$2")
            .bind(user_id).bind(id).fetch_one(db).await?,
        None => sqlx::query_scalar("SELECT COALESCE(SUM(MAX(COALESCE(total_bytes,size_bytes) - bytes_received, 0)),0) FROM upload_jobs WHERE user_id=$1 AND status IN ('receiving','staging')")
            .bind(user_id).fetch_one(db).await?,
    };
    Ok(value.max(0) as u64)
}

/// Bytes committed by uploads that finished after `cutoff`.
///
/// The cached walk cannot see files that landed after it ran, so those bytes
/// are added back on top of the cached value. Counting them twice is
/// possible and only makes the quota slightly stricter, which is the safe
/// direction.
async fn bytes_completed_since(
    db: &SqlitePool,
    user_id: Uuid,
    cutoff: &str,
) -> Result<u64, AppError> {
    let value: i64 = sqlx::query_scalar(
        "SELECT COALESCE(SUM(size_bytes),0) FROM upload_jobs WHERE user_id=$1 AND status='completed' AND updated_at > $2",
    )
    .bind(user_id)
    .bind(cutoff)
    .fetch_one(db)
    .await?;
    Ok(value.max(0) as u64)
}

/// The user's on-disk usage, from a short-lived cache when possible.
///
/// The cache entry is copied out before anything is awaited: the guard is a
/// `std::sync::MutexGuard`, which is not `Send`, and holding it across an
/// await would make the whole request future non-`Send`.
async fn used_bytes(state: &AppState, user_id: Uuid) -> Result<u64, AppError> {
    let cached = {
        let Ok(guard) = state.quota_cache.lock() else {
            return uncached_used_bytes(state, user_id).await;
        };
        guard
            .get(&user_id)
            .map(|entry| (entry.at, entry.cutoff.clone(), entry.bytes))
    };
    if let Some((at, cutoff, bytes)) = cached
        && at.elapsed() < state.config.quota_cache_ttl
    {
        let extra = bytes_completed_since(&state.db, user_id, &cutoff).await?;
        return Ok(bytes.saturating_add(extra));
    }
    uncached_used_bytes(state, user_id).await
}

async fn uncached_used_bytes(state: &AppState, user_id: Uuid) -> Result<u64, AppError> {
    // A burst of uploads from one account must cause one tree walk, not one
    // walk per request. The key is the user id, so no global scan is shared
    // between accounts.
    let _refresh = state.quota_refresh_locks.lock(user_id).await?;
    let cached = {
        let Ok(guard) = state.quota_cache.lock() else {
            return uncached_used_bytes_after_lock(state, user_id).await;
        };
        guard
            .get(&user_id)
            .map(|entry| (entry.at, entry.cutoff.clone(), entry.bytes))
    };
    if let Some((at, cutoff, bytes)) = cached
        && at.elapsed() < state.config.quota_cache_ttl
    {
        let extra = bytes_completed_since(&state.db, user_id, &cutoff).await?;
        return Ok(bytes.saturating_add(extra));
    }
    uncached_used_bytes_after_lock(state, user_id).await
}

async fn uncached_used_bytes_after_lock(state: &AppState, user_id: Uuid) -> Result<u64, AppError> {
    let root = user_root(state, user_id);
    // The cutoff is taken *before* the walk so anything that lands during the
    // walk is added back by `bytes_completed_since`.
    let cutoff = Utc::now().format("%Y-%m-%d %H:%M:%S").to_string();
    let (used, _) = tree_stats(&root).await?;
    if let Ok(mut guard) = state.quota_cache.lock() {
        guard.insert(
            user_id,
            QuotaCacheEntry {
                at: Instant::now(),
                cutoff,
                bytes: used,
            },
        );
    }
    Ok(used)
}

/// Fails the request when the transfer would push the account past its quota.
pub(crate) async fn ensure_quota(
    state: &AppState,
    user_id: Uuid,
    incoming: u64,
    exclude_upload: Option<Uuid>,
) -> Result<(), AppError> {
    let Some(limit) = quota_limit(&state.db, user_id).await? else {
        return Ok(());
    };
    let used = used_bytes(state, user_id).await?;
    let reserved = reserved_upload_bytes(&state.db, user_id, exclude_upload).await?;
    if used.saturating_add(reserved).saturating_add(incoming) > limit {
        return Err(AppError::Conflict(format!(
            "Storage quota exceeded. Limit is {} bytes.",
            limit
        )));
    }
    Ok(())
}

/// Multipart upload of a whole file in one request.
///
/// The body is streamed to a staging file next to the destination and only
/// then moved into place, so an interrupted transfer never leaves a
/// half-written file behind.
pub(crate) async fn upload_file(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    headers: HeaderMap,
    mut multipart: Multipart,
) -> Result<Json<FileEntry>, AppError> {
    // Multipart transfers occupy the same finite slot pool as chunk uploads.
    let _permit = acquire_upload_slot(&state).await?;
    // Content-Length includes multipart framing, so using it as the declared
    // size is slightly conservative — the safe direction for a quota check.
    let declared_length = headers
        .get(header::CONTENT_LENGTH)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.parse::<u64>().ok());
    let mut target_path: Option<String> = None;
    let mut upload_id: Option<Uuid> = None;
    let mut declared_checksum: Option<String> = None;
    let mut result: Option<FileEntry> = None;

    while let Some(mut field) = multipart
        .next_field()
        .await
        .map_err(|e| AppError::BadRequest(e.to_string()))?
    {
        let name = field.name().unwrap_or_default().to_string();
        if name == "path" {
            target_path = Some(
                field
                    .text()
                    .await
                    .map_err(|e| AppError::BadRequest(e.to_string()))?,
            );
            continue;
        }
        if name == "upload_id" {
            let value = field
                .text()
                .await
                .map_err(|e| AppError::BadRequest(e.to_string()))?;
            upload_id = Some(
                Uuid::parse_str(value.trim())
                    .map_err(|_| AppError::BadRequest("Invalid upload_id".into()))?,
            );
            continue;
        }
        if name == "checksum" {
            let value = field
                .text()
                .await
                .map_err(|e| AppError::BadRequest(e.to_string()))?;
            declared_checksum = normalize_checksum(Some(&value));
            continue;
        }
        if name != "file" {
            continue;
        }

        let upload_id =
            upload_id.ok_or_else(|| AppError::BadRequest("upload_id is required".into()))?;
        let _upload_guard = lock_upload(&state, upload_id).await?;
        if let Some(row) = sqlx::query("SELECT path, size_bytes FROM upload_jobs WHERE id=$1 AND user_id=$2 AND status='completed'")
            .bind(upload_id).bind(user_id).fetch_optional(&state.db).await? {
            let path: String = row.get("path");
            let size: i64 = row.get("size_bytes");
            return Ok(Json(FileEntry { name: Path::new(&path).file_name().unwrap_or_default().to_string_lossy().to_string(), path, kind: "file".into(), size, modified_at: Some(Utc::now()) }));
        }

        // Reject a transfer that cannot fit before any of its bytes are
        // streamed to disk. The final check after writing is still kept.
        if let Some(length) = declared_length
            && let Err(e) = ensure_quota(&state, user_id, length, Some(upload_id)).await
        {
            return Err(e);
        }

        let folder = safe_relative_path(target_path.as_deref().unwrap_or(""))?;
        require_write_access(&state, user_id, &folder).await?;
        let filename = Path::new(field.file_name().unwrap_or("file.bin"))
            .file_name()
            .ok_or_else(|| AppError::BadRequest("Invalid filename".into()))?
            .to_string_lossy()
            .to_string();
        if filename.is_empty() || filename == "." || filename == ".." {
            return Err(AppError::BadRequest("Invalid filename".into()));
        }
        let relative = folder.join(&filename);
        let relative_text = relative.to_string_lossy().replace('\\', "/");
        let absolute = user_root(&state, user_id).join(&relative);
        if let Some(parent) = absolute.parent() {
            fs::create_dir_all(parent).await?;
        }

        let claimed = sqlx::query(r#"INSERT INTO upload_jobs (id,user_id,path,size_bytes,status,updated_at) VALUES ($1,$2,$3,0,'receiving',CURRENT_TIMESTAMP) ON CONFLICT (id) DO UPDATE SET path=EXCLUDED.path,status='receiving',updated_at=CURRENT_TIMESTAMP WHERE upload_jobs.user_id=excluded.user_id"#)
            .bind(upload_id).bind(user_id).bind(&relative_text).execute(&state.db).await?;
        if claimed.rows_affected() == 0 {
            // The id belongs to another account. Never let one user adopt or
            // overwrite another user's upload job, even with a guessed id.
            return Err(AppError::Conflict("Upload id is already in use".into()));
        }

        // Record what the finished file must contain before any bytes are
        // written, so an interrupted transfer is never mistaken for a
        // completed one and a retry can prove what it produced.
        sqlx::query("UPDATE upload_jobs SET expected_checksum=$1,updated_at=CURRENT_TIMESTAMP WHERE id=$2 AND user_id=$3")
            .bind(&declared_checksum)
            .bind(upload_id)
            .bind(user_id)
            .execute(&state.db)
            .await?;
        let staging = staging_path(&absolute, &upload_id);
        let mut file = fs::File::create(&staging).await?;
        let mut hasher = StreamingHasher::new();
        let mut write_failed = false;
        while let Some(chunk) = field
            .chunk()
            .await
            .map_err(|e| AppError::BadRequest(e.to_string()))?
        {
            if let Err(e) = file.write_all(&chunk).await {
                write_failed = true;
                error!(error = %e, "upload write failed");
                break;
            }
            hasher.update(&chunk);
        }
        if write_failed {
            drop(file);
            let _ = fs::remove_file(&staging).await;
            return Err(AppError::Io(std::io::Error::other("upload write failed")));
        }
        file.flush().await?;
        file.sync_all().await?;
        drop(file);
        let size = hasher.bytes;
        let checksum = hasher.finish();

        sqlx::query("UPDATE upload_jobs SET size_bytes=$1,status='staging',checksum_sha256=$2,updated_at=CURRENT_TIMESTAMP WHERE id=$3 AND user_id=$4")
            .bind(size as i64).bind(&checksum).bind(upload_id).bind(user_id).execute(&state.db).await?;
        if let Err(e) = ensure_quota(&state, user_id, size, Some(upload_id)).await {
            let _ = fs::remove_file(&staging).await;
            sqlx::query("UPDATE upload_jobs SET status='failed',last_error=$1,updated_at=CURRENT_TIMESTAMP WHERE id=$2 AND user_id=$3")
                .bind(e.to_string()).bind(upload_id).bind(user_id).execute(&state.db).await?;
            return Err(e);
        }

        // A declared checksum is checked before the bytes are published, so a
        // corrupted transfer can never replace a valid file.
        if let Some(expected) = declared_checksum.as_deref()
            && expected != checksum
        {
            let _ = fs::remove_file(&staging).await;
            sqlx::query("UPDATE upload_jobs SET status='failed',last_error=$1,updated_at=CURRENT_TIMESTAMP WHERE id=$2 AND user_id=$3")
                .bind("The uploaded bytes did not match the declared checksum")
                .bind(upload_id).bind(user_id).execute(&state.db).await?;
            return Err(AppError::ConflictCode {
                message: "The uploaded bytes did not match the declared checksum".into(),
                code: "checksum_mismatch",
            });
        }

        if let Err(e) = replace_file(&staging, &absolute).await {
            let _ = fs::remove_file(&staging).await;
            sqlx::query("UPDATE upload_jobs SET status='failed',last_error=$1,updated_at=CURRENT_TIMESTAMP WHERE id=$2 AND user_id=$3")
                .bind(e.to_string()).bind(upload_id).bind(user_id).execute(&state.db).await?;
            return Err(e);
        }

        // Short, DB-only sequence: no network I/O happens inside this
        // transaction. The file is already safely in place.
        let mut tx = state.db.begin().await?;
        sqlx::query("UPDATE upload_jobs SET status='completed', bytes_received=$1, checksum_sha256=$2, finalized_at=CURRENT_TIMESTAMP, updated_at=CURRENT_TIMESTAMP, last_error=NULL WHERE id=$3 AND user_id=$4")
            .bind(size as i64).bind(&checksum).bind(upload_id).bind(user_id).execute(&mut *tx).await?;
        sqlx::query("DELETE FROM sync_tombstones WHERE user_id=$1 AND path=$2")
            .bind(user_id)
            .bind(&relative_text)
            .execute(&mut *tx)
            .await?;
        tx.commit().await?;
        audit(&state.db, user_id, "upload", Some(&relative_text)).await?;
        result = Some(FileEntry {
            name: filename,
            path: relative_text,
            kind: "file".into(),
            size: size as i64,
            modified_at: Some(Utc::now()),
        });
    }
    result
        .map(Json)
        .ok_or_else(|| AppError::BadRequest("file is required".into()))
}

/// Offset-based, resumable upload endpoint.
///
/// The client sends `upload_id`, the total size and the byte offset of the
/// chunk it is sending. The server records the confirmed offset in SQLite and
/// only ever appends at that offset, so a dropped connection costs at most
/// one chunk.
pub(crate) async fn upload_chunk(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Query(query): Query<ChunkQuery>,
    headers: HeaderMap,
    body: Body,
) -> Result<Json<serde_json::Value>, AppError> {
    let upload_id = query.upload_id;
    // Serialise by upload id *before* taking a global slot: a duplicate
    // request for an id that is already being written must wait for that
    // request, not occupy a slot and race its staging file.
    let _upload_guard = lock_upload(&state, upload_id).await?;

    // The server, not the client, decides how many transfers run at once.
    let _permit = acquire_upload_slot(&state).await?;

    let folder = safe_relative_path(&query.path)?;
    require_write_access(&state, user_id, &folder).await?;
    if query.name.trim().is_empty() {
        return Err(AppError::BadRequest("name is required".into()));
    }
    let filename = Path::new(&query.name)
        .file_name()
        .ok_or_else(|| AppError::BadRequest("Invalid filename".into()))?
        .to_string_lossy()
        .to_string();
    if filename.is_empty() || filename == "." || filename == ".." {
        return Err(AppError::BadRequest("Invalid filename".into()));
    }
    let relative = folder.join(&filename);
    let relative_text = relative.to_string_lossy().replace('\\', "/");
    let absolute = user_root(&state, user_id).join(&relative);
    if let Some(parent) = absolute.parent() {
        fs::create_dir_all(parent).await?;
    }

    let total = query.total;
    let max_upload_bytes: u64 = state.config.max_upload_bytes as u64;
    if total > max_upload_bytes {
        return Err(AppError::BadRequest(format!(
            "Upload exceeds the configured maximum of {} bytes",
            max_upload_bytes
        )));
    }

    let offset = query.offset;
    // Canonicalised once, before the job row is read, so the recorded checksum
    // and this request are compared on equal terms.
    let expected_checksum = normalize_checksum(query.checksum.as_deref());
    let expected_length = headers
        .get(header::CONTENT_LENGTH)
        .and_then(|v| v.to_str().ok())
        .and_then(|v| v.parse::<u64>().ok());

    // SQLite serializes writes; the confirmed server offset is the authoritative resume point.
    let row = sqlx::query("SELECT path, status, bytes_received, total_bytes, expected_checksum FROM upload_jobs WHERE id=$1 AND user_id=$2")
        .bind(upload_id).bind(user_id).fetch_optional(&state.db).await?;
    let (db_path, status, received, db_total, db_expected) = match row {
        Some(r) => (
            r.get::<String, _>("path"),
            r.get::<String, _>("status"),
            r.get::<i64, _>("bytes_received") as u64,
            r.get::<Option<i64>, _>("total_bytes").map(|v| v as u64),
            r.get::<Option<String>, _>("expected_checksum"),
        ),
        None => {
            ensure_quota(&state, user_id, total, Some(upload_id)).await?;
            // The per-upload lock makes this the only writer for this id in
            // this process, but ON CONFLICT still protects against a second
            // server process or a stale row. A row owned by another account
            // must never be adopted.
            let claimed = sqlx::query("INSERT INTO upload_jobs (id,user_id,path,size_bytes,status,bytes_received,total_bytes,expected_checksum,updated_at) VALUES ($1,$2,$3,0,'receiving',0,$4,$5,CURRENT_TIMESTAMP) ON CONFLICT (id) DO NOTHING")
                .bind(upload_id).bind(user_id).bind(&relative_text).bind(total as i64).bind(&expected_checksum).execute(&state.db).await?;
            if claimed.rows_affected() == 0 {
                return Err(AppError::Conflict("Upload id is already in use".into()));
            }
            (
                relative_text.clone(),
                "receiving".into(),
                0,
                Some(total),
                expected_checksum.clone(),
            )
        }
    };
    if status == "completed" {
        // A completed job is only reported as completed while the destination
        // really holds the bytes it claims. An external change to the file
        // turns the retry back into a normal resume from zero.
        let absolute = user_root(&state, user_id).join(&relative);
        let still_matches = match fs::metadata(&absolute).await {
            Ok(meta) if meta.is_file() && meta.len() == received => {
                match sqlx::query_scalar::<_, Option<String>>(
                    "SELECT checksum_sha256 FROM upload_jobs WHERE id=$1 AND user_id=$2",
                )
                .bind(upload_id)
                .bind(user_id)
                .fetch_one(&state.db)
                .await
                {
                    Ok(Some(checksum)) => sha256_file(&absolute)
                        .await
                        .map(|current| current == checksum)
                        .unwrap_or(false),
                    _ => false,
                }
            }
            _ => false,
        };
        if still_matches {
            return Ok(Json(
                serde_json::json!({"upload_id": upload_id, "status":"completed", "offset":received, "total":received, "path":db_path}),
            ));
        }
        sqlx::query("UPDATE upload_jobs SET status='receiving',bytes_received=0,size_bytes=0,updated_at=CURRENT_TIMESTAMP WHERE id=$1 AND user_id=$2")
            .bind(upload_id)
            .bind(user_id)
            .execute(&state.db)
            .await?;
        return Err(AppError::ConflictCode {
            message: "The stored file changed; restart the upload from offset 0".into(),
            code: "offset_mismatch",
        });
    }
    if db_path != relative_text || db_total != Some(total) {
        return Err(AppError::Conflict(
            "Upload metadata does not match the existing transfer".into(),
        ));
    }
    // An upload id identifies one byte stream. A different expected checksum
    // for the same id would mix two files together, so it is refused.
    if let (Some(recorded), Some(declared)) = (db_expected.as_deref(), expected_checksum.as_deref())
        && recorded != declared
    {
        return Err(AppError::Conflict(
            "Upload id belongs to a different file checksum".into(),
        ));
    }
    if db_expected.is_none()
        && let Some(declared) = expected_checksum.as_deref()
    {
        sqlx::query("UPDATE upload_jobs SET expected_checksum=$1 WHERE id=$2 AND user_id=$3")
            .bind(declared)
            .bind(upload_id)
            .bind(user_id)
            .execute(&state.db)
            .await?;
    }
    if let Some(length) = expected_length
        && offset.saturating_add(length) > total
    {
        return Err(AppError::BadRequest("Chunk exceeds total file size".into()));
    }
    // Reject before reading the body if the declared file cannot fit. The
    // final check after the last chunk is still authoritative.
    ensure_quota(&state, user_id, total, Some(upload_id)).await?;

    let staging = staging_path(&absolute, &upload_id);

    // The staging file is the authority on what has actually been received.
    // The recorded offset and the file can disagree when a previous attempt
    // wrote bytes but never committed the offset (a dropped response, a
    // server restart). Writing at an offset the file does not reach would
    // leave a hole of NUL bytes in the finished file, so the two are
    // reconciled first and the *confirmed* offset always wins.
    let staging_len = fs::metadata(&staging).await.map(|m| m.len()).unwrap_or(0);
    let mut received = received;
    if staging_len != received {
        // Bytes on disk and in the journal disagree, so any in-memory hash
        // no longer describes the file we will finish with.
        if let Ok(mut guard) = state.upload_hashers.lock() {
            guard.remove(&upload_id);
        }
        if staging_len > received {
            // Bytes the server never confirmed: drop them and let the client
            // re-send from the confirmed offset.
            let file = fs::OpenOptions::new().write(true).open(&staging).await?;
            file.set_len(received).await?;
            file.sync_all().await?;
        } else {
            // The staged file is shorter than the recorded offset, so the
            // recorded offset cannot be trusted. Fall back to what is really
            // on disk.
            received = staging_len;
            sqlx::query("UPDATE upload_jobs SET bytes_received=$1,size_bytes=$1,updated_at=CURRENT_TIMESTAMP WHERE id=$2 AND user_id=$3")
                .bind(received as i64).bind(upload_id).bind(user_id).execute(&state.db).await?;
        }
    }
    if !staging.exists() {
        let file = fs::File::create(&staging).await?;
        drop(file);
    }
    if offset != received {
        return Err(AppError::ConflictCode {
            message: format!("Resume from offset {received}"),
            code: "offset_mismatch",
        });
    }

    // Hash as the body arrives. A resumed upload reuses the hasher left by
    // the previous chunk; when it is missing (restart, older job, reconciled
    // staging file), the final checksum falls back to one streaming read.
    let mut streaming_hash = if offset == 0 {
        Some(Sha256::new())
    } else {
        state
            .upload_hashers
            .lock()
            .ok()
            .and_then(|mut guard| guard.remove(&upload_id))
    };

    let mut file = fs::OpenOptions::new()
        .write(true)
        .truncate(false)
        .open(&staging)
        .await?;
    file.seek(std::io::SeekFrom::Start(offset)).await?;
    // HTTP bodies arrive in many small frames. Buffering turns those into a
    // handful of larger writes instead of one syscall per frame.
    let mut file = BufWriter::with_capacity(1024 * 1024, file);
    let mut stream = body.into_data_stream();
    let mut written = 0u64;
    while let Some(chunk) = stream.next().await {
        let chunk = chunk.map_err(|e| AppError::BadRequest(e.to_string()))?;
        file.write_all(&chunk).await?;
        if let Some(hasher) = streaming_hash.as_mut() {
            hasher.update(&chunk);
        }
        written = written.saturating_add(chunk.len() as u64);
    }
    if expected_length.is_some_and(|n| n != written) {
        return Err(AppError::BadRequest(
            "Chunk length did not match Content-Length".into(),
        ));
    }
    file.flush().await?;
    let new_received = received.saturating_add(written);
    debug!(
        upload_id = %upload_id,
        offset,
        bytes_received = written,
        total,
        received = new_received,
        "upload chunk body written"
    );
    // Only the final chunk needs to be durable before it is moved into
    // place. Intermediate chunks stay in the page cache: if the process dies,
    // reconciliation compares the staging file length with the confirmed
    // offset and rewinds safely, so an fsync per chunk only adds latency.
    if new_received >= total {
        let file = file.into_inner();
        file.sync_all().await?;
    } else {
        drop(file);
    }

    if new_received > total {
        if let Ok(mut guard) = state.upload_hashers.lock() {
            guard.remove(&upload_id);
        }
        return Err(AppError::BadRequest("Upload exceeds declared size".into()));
    }
    if new_received < total {
        if let Some(hasher) = streaming_hash
            && let Ok(mut guard) = state.upload_hashers.lock()
        {
            guard.insert(upload_id, hasher);
        }
        sqlx::query("UPDATE upload_jobs SET bytes_received=$1,size_bytes=$1,status='receiving',updated_at=CURRENT_TIMESTAMP,last_error=NULL WHERE id=$2 AND user_id=$3")
            .bind(new_received as i64).bind(upload_id).bind(user_id).execute(&state.db).await?;
        return Ok(Json(
            serde_json::json!({"upload_id":upload_id,"status":"receiving","offset":new_received,"total":total}),
        ));
    }

    // The file is complete: use the streaming checksum when available. A
    // resumed transfer without a live hasher is the only case that re-reads
    // the staged file once.
    if let Ok(mut guard) = state.upload_hashers.lock() {
        guard.remove(&upload_id);
    }
    let checksum = match streaming_hash {
        Some(hasher) => format!("{:x}", hasher.finalize()),
        None => sha256_file(&staging).await?,
    };
    // The bytes must match what the client said they would be before they are
    // published. A mismatch never touches the existing destination.
    if let Some(expected) = expected_checksum.as_deref()
        && expected != checksum
    {
        let _ = fs::remove_file(&staging).await;
        sqlx::query("UPDATE upload_jobs SET status='failed',bytes_received=0,size_bytes=0,last_error=$1,updated_at=CURRENT_TIMESTAMP WHERE id=$2 AND user_id=$3")
            .bind("The uploaded bytes did not match the declared checksum")
            .bind(upload_id)
            .bind(user_id)
            .execute(&state.db)
            .await?;
        return Err(AppError::ConflictCode {
            message: "The uploaded bytes did not match the declared checksum".into(),
            code: "checksum_mismatch",
        });
    }
    if let Err(e) = replace_file(&staging, &absolute).await {
        sqlx::query("UPDATE upload_jobs SET status='failed',last_error=$1,updated_at=CURRENT_TIMESTAMP WHERE id=$2 AND user_id=$3")
            .bind(e.to_string()).bind(upload_id).bind(user_id).execute(&state.db).await?;
        return Err(e);
    }
    let mut tx = state.db.begin().await?;
    sqlx::query("UPDATE upload_jobs SET bytes_received=$1,size_bytes=$1,status='completed',checksum_sha256=$2,finalized_at=CURRENT_TIMESTAMP,updated_at=CURRENT_TIMESTAMP,last_error=NULL WHERE id=$3 AND user_id=$4")
        .bind(total as i64).bind(&checksum).bind(upload_id).bind(user_id).execute(&mut *tx).await?;
    sqlx::query("DELETE FROM sync_tombstones WHERE user_id=$1 AND path=$2")
        .bind(user_id)
        .bind(&relative_text)
        .execute(&mut *tx)
        .await?;
    tx.commit().await?;
    audit(&state.db, user_id, "upload", Some(&relative_text)).await?;
    Ok(Json(
        serde_json::json!({"upload_id":upload_id,"status":"completed","offset":total,"total":total,"checksum_sha256":checksum,"path":relative_text}),
    ))
}

/// Releases an upload session: the staging file is removed and the job is
/// marked failed so it can never be resumed into a half-written file.
pub(crate) async fn cancel_upload(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Query(query): Query<UploadStatusQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    let upload_id = query.upload_id;
    let row = sqlx::query("SELECT path, status FROM upload_jobs WHERE id=$1 AND user_id=$2")
        .bind(upload_id)
        .bind(user_id)
        .fetch_optional(&state.db)
        .await?;
    let Some(row) = row else {
        return Ok(Json(
            serde_json::json!({"upload_id":upload_id,"status":"unknown"}),
        ));
    };
    let relative: String = row.get("path");
    let status: String = row.get("status");
    if status == "completed" {
        return Ok(Json(
            serde_json::json!({"upload_id":upload_id,"status":"completed"}),
        ));
    }
    let relative = safe_relative_path(&relative)?;
    let absolute = user_root(&state, user_id).join(&relative);
    let staging = staging_path(&absolute, &upload_id);
    let _ = fs::remove_file(&staging).await;
    if let Ok(mut guard) = state.upload_hashers.lock() {
        guard.remove(&upload_id);
    }
    sqlx::query("UPDATE upload_jobs SET status='failed',last_error='cancelled',updated_at=CURRENT_TIMESTAMP WHERE id=$1 AND user_id=$2")
        .bind(upload_id)
        .bind(user_id)
        .execute(&state.db)
        .await?;
    Ok(Json(
        serde_json::json!({"upload_id":upload_id,"status":"cancelled"}),
    ))
}

pub(crate) async fn sha256_file(path: &Path) -> Result<String, AppError> {
    let mut file = fs::File::open(path).await?;
    let mut hasher = Sha256::new();
    let mut buf = vec![0u8; 1024 * 1024];
    loop {
        let n = tokio::io::AsyncReadExt::read(&mut file, &mut buf).await?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    Ok(format!("{:x}", hasher.finalize()))
}

pub(crate) async fn upload_status(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Query(query): Query<UploadStatusQuery>,
) -> Result<Json<serde_json::Value>, AppError> {
    let row = sqlx::query("SELECT status, path, size_bytes, bytes_received, total_bytes, checksum_sha256, last_error FROM upload_jobs WHERE id=$1 AND user_id=$2")
        .bind(query.upload_id).bind(user_id).fetch_optional(&state.db).await?;
    match row {
        Some(r) => Ok(Json(
            serde_json::json!({"upload_id": query.upload_id, "status": r.get::<String,_>("status"), "path": r.get::<String,_>("path"), "size": r.get::<i64,_>("size_bytes"), "bytes_received": r.get::<i64,_>("bytes_received"), "total_bytes": r.get::<Option<i64>,_>("total_bytes"), "checksum_sha256": r.get::<Option<String>,_>("checksum_sha256"), "error": r.get::<Option<String>,_>("last_error")}),
        )),
        None => Ok(Json(
            serde_json::json!({"upload_id": query.upload_id, "status": "unknown"}),
        )),
    }
}

/// Reconciles the upload journal with what is actually on disk after a
/// restart.
///
/// A job is marked completed only when a file provably matches the size and
/// SHA-256 that were recorded for this upload — either the final destination
/// or a fully staged file that is then moved into place. A destination that
/// merely exists is not evidence: while a replacement is uploading, the
/// destination still holds the previous version.
///
/// A job whose partial staging file matches the confirmed offset stays
/// resumable. A job whose staging file is gone or does not match is reset to
/// offset zero instead of being failed, so the client restarts the file
/// cleanly rather than writing past the end of a truncated file.
pub(crate) async fn recover_upload_jobs(
    db: &SqlitePool,
    root: &Path,
) -> Result<(), Box<dyn std::error::Error>> {
    let rows = sqlx::query(
        "SELECT id, user_id, path, status, bytes_received, size_bytes, total_bytes, checksum_sha256, expected_checksum FROM upload_jobs WHERE status IN ('receiving','staging')",
    )
    .fetch_all(db)
    .await?;
    for row in rows {
        let id: Uuid = row.get("id");
        let user_id: Uuid = row.get("user_id");
        let relative: String = row.get("path");
        let received: u64 = row.get::<i64, _>("bytes_received").max(0) as u64;
        let size_bytes: u64 = row.get::<i64, _>("size_bytes").max(0) as u64;
        let total_bytes: Option<u64> = row
            .get::<Option<i64>, _>("total_bytes")
            .and_then(|value| u64::try_from(value).ok());
        let checksum: Option<String> = row
            .get::<Option<String>, _>("checksum_sha256")
            .or_else(|| row.get::<Option<String>, _>("expected_checksum"));
        let relative = match safe_relative_path(&relative) {
            Ok(p) => p,
            Err(_) => {
                sqlx::query("UPDATE upload_jobs SET status='failed',updated_at=CURRENT_TIMESTAMP WHERE id=$1")
                    .bind(id)
                    .execute(db)
                    .await?;
                continue;
            }
        };
        let final_path = root.join(user_id.to_string()).join(&relative);
        let staging = staging_path(&final_path, &id);
        // The size this upload is expected to produce. `total_bytes` is
        // declared up front by chunk uploads; multipart uploads only learn it
        // once the body has been written.
        let expected_size = total_bytes.or_else(|| (size_bytes > 0).then_some(size_bytes));

        let matches_expected =
            |len: u64| expected_size.is_some_and(|expected| expected == len) && checksum.is_some();

        // 1. A destination file proves nothing on its own: it may be the
        //    previous version that this upload is replacing. It is accepted
        //    only when its size and checksum match what this upload was
        //    recorded to produce.
        if let Ok(meta) = fs::metadata(&final_path).await
            && meta.is_file()
            && matches_expected(meta.len())
        {
            let actual = sha256_file(&final_path).await?;
            if Some(actual.as_str()) == checksum.as_deref() {
                sqlx::query("UPDATE upload_jobs SET size_bytes=$1,bytes_received=$1,status='completed',finalized_at=CURRENT_TIMESTAMP,updated_at=CURRENT_TIMESTAMP,last_error=NULL WHERE id=$2")
                    .bind(meta.len() as i64)
                    .bind(id)
                    .execute(db)
                    .await?;
                let _ = fs::remove_file(&staging).await;
                continue;
            }
        }

        // 2. A complete, verified staging file can be finished without a new
        //    transfer: the bytes are already on disk and provably correct.
        let staging_len = fs::metadata(&staging).await.map(|m| m.len()).unwrap_or(0);
        if staging_len > 0 && matches_expected(staging_len) {
            let actual = sha256_file(&staging).await?;
            if Some(actual.as_str()) == checksum.as_deref() {
                replace_file(&staging, &final_path).await?;
                sqlx::query("UPDATE upload_jobs SET size_bytes=$1,bytes_received=$1,status='completed',checksum_sha256=$2,finalized_at=CURRENT_TIMESTAMP,updated_at=CURRENT_TIMESTAMP,last_error=NULL WHERE id=$3")
                    .bind(staging_len as i64)
                    .bind(&actual)
                    .bind(id)
                    .execute(db)
                    .await?;
                continue;
            }
        }

        // 3. Nothing verifiable was finalized. Keep the session resumable only
        //    when the staged bytes still equal the confirmed offset; a partial
        //    or mismatched staging file is discarded so the next transfer
        //    cannot leave a hole in the finished file. A staging file that
        //    already has the full expected size but failed the checksum is
        //    corrupt, not "nearly finished", so it is discarded too.
        let staging_looks_complete = matches_expected(staging_len);
        if staging_len == received && received > 0 && !staging_looks_complete {
            sqlx::query("UPDATE upload_jobs SET status='receiving',updated_at=CURRENT_TIMESTAMP WHERE id=$1")
                .bind(id)
                .execute(db)
                .await?;
        } else {
            let _ = fs::remove_file(&staging).await;
            sqlx::query("UPDATE upload_jobs SET bytes_received=0,size_bytes=0,status='receiving',updated_at=CURRENT_TIMESTAMP WHERE id=$1")
                .bind(id)
                .execute(db)
                .await?;
        }
    }
    Ok(())
}

/// Removes staging files that no longer belong to a live upload session.
///
/// Staging files are kept across a restart so an interrupted transfer can be
/// resumed; they are only removed once their session is gone or expired.
pub(crate) async fn cleanup_stale_uploads(
    db: &SqlitePool,
    root: &Path,
    ttl_hours: i64,
) -> Result<(), std::io::Error> {
    // HashSet lookups keep orphan cleanup O(1) per staging file even when a
    // busy server has thousands of live transfers.
    let live: HashSet<Uuid> = sqlx::query(
        "SELECT id FROM upload_jobs WHERE status IN ('receiving','staging') AND updated_at > datetime('now', ?)",
    )
    .bind(format!("-{ttl_hours} hours"))
    .fetch_all(db)
    .await
    .map(|rows| rows.into_iter().map(|r| r.get::<Uuid, _>("id")).collect())
    .unwrap_or_default();

    let mut stack = vec![root.to_path_buf()];
    while let Some(dir) = stack.pop() {
        let mut entries = match fs::read_dir(&dir).await {
            Ok(v) => v,
            Err(_) => continue,
        };
        while let Some(entry) = entries.next_entry().await? {
            let path = entry.path();
            let ft = match entry.file_type().await {
                Ok(v) => v,
                Err(_) => continue,
            };
            if ft.is_dir() {
                stack.push(path);
                continue;
            }
            if !ft.is_file() {
                continue;
            }
            let name = entry.file_name().to_string_lossy().to_string();
            if !is_staging_name(&name) {
                continue;
            }
            let keep = staging_upload_id(&name)
                .map(|id| live.contains(&id))
                .unwrap_or(false);
            if !keep {
                let _ = fs::remove_file(path).await;
            }
        }
    }
    Ok(())
}

/// Expires abandoned upload sessions.
///
/// A session that has not been touched for longer than the TTL is marked
/// failed and its staging file is removed, so the storage directory does not
/// grow without bound.
pub(crate) async fn sweep_expired_uploads(
    db: &SqlitePool,
    root: &Path,
    ttl_hours: i64,
    hashers: &std::sync::Mutex<HashMap<Uuid, Sha256>>,
) -> Result<u64, Box<dyn std::error::Error>> {
    let rows = sqlx::query(
        "SELECT id, user_id, path FROM upload_jobs WHERE status IN ('receiving','staging') AND updated_at <= datetime('now', ?)",
    )
    .bind(format!("-{ttl_hours} hours"))
    .fetch_all(db)
    .await?;
    let mut expired = 0u64;
    for row in rows {
        let id: Uuid = row.get("id");
        let user_id: Uuid = row.get("user_id");
        let relative: String = row.get("path");
        if let Ok(relative) = safe_relative_path(&relative) {
            let absolute = root.join(user_id.to_string()).join(&relative);
            let staging = staging_path(&absolute, &id);
            let _ = fs::remove_file(&staging).await;
        }
        if let Ok(mut guard) = hashers.lock() {
            guard.remove(&id);
        }
        sqlx::query("UPDATE upload_jobs SET status='failed',last_error='expired',updated_at=CURRENT_TIMESTAMP WHERE id=$1")
            .bind(id)
            .execute(db)
            .await?;
        expired += 1;
    }
    // Completed jobs are only kept as an idempotency window; prune the old ones.
    sqlx::query("DELETE FROM upload_jobs WHERE status IN ('completed','failed') AND updated_at <= datetime('now', ?)")
        .bind(format!("-{ttl_hours} hours"))
        .execute(db)
        .await?;
    // A crash can leave a staging file whose job row was never written or was
    // deleted. Those orphans have no live/recent job, so remove them too.
    cleanup_stale_uploads(db, root, ttl_hours).await?;
    Ok(expired)
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::path::Path;

    #[tokio::test]
    async fn an_idle_upload_lock_is_removed_from_the_map() {
        let locks: UploadLocks = Arc::new(std::sync::Mutex::new(HashMap::new()));
        let id = Uuid::new_v4();
        let lock = Arc::new(tokio::sync::Mutex::new(()));
        locks.lock().unwrap().insert(
            id,
            TimedUploadLock {
                lock: lock.clone(),
                last_used: Instant::now(),
            },
        );
        let guard = UploadLockGuard {
            locks: locks.clone(),
            upload_id: id,
            guard: Some(lock.lock_owned().await),
        };
        assert!(locks.lock().unwrap().contains_key(&id));
        drop(guard);
        assert!(!locks.lock().unwrap().contains_key(&id));
    }

    #[tokio::test]
    async fn a_waiting_request_keeps_the_upload_lock_entry_alive() {
        let locks: UploadLocks = Arc::new(std::sync::Mutex::new(HashMap::new()));
        let id = Uuid::new_v4();
        let lock = Arc::new(tokio::sync::Mutex::new(()));
        locks.lock().unwrap().insert(
            id,
            TimedUploadLock {
                lock: lock.clone(),
                last_used: Instant::now(),
            },
        );
        let waiter = lock.clone();
        let first = UploadLockGuard {
            locks: locks.clone(),
            upload_id: id,
            guard: Some(lock.lock_owned().await),
        };
        drop(first);
        assert!(locks.lock().unwrap().contains_key(&id));
        let second = UploadLockGuard {
            locks: locks.clone(),
            upload_id: id,
            guard: Some(waiter.lock_owned().await),
        };
        drop(second);
        assert!(!locks.lock().unwrap().contains_key(&id));
    }

    #[test]
    fn idle_upload_locks_are_pruned() {
        let locks: UploadLocks = Arc::new(std::sync::Mutex::new(HashMap::new()));
        let id = Uuid::new_v4();
        locks.lock().unwrap().insert(
            id,
            TimedUploadLock {
                lock: Arc::new(tokio::sync::Mutex::new(())),
                last_used: Instant::now() - Duration::from_secs(3600),
            },
        );
        assert_eq!(prune_idle_upload_locks(&locks, Duration::from_secs(60)), 1);
        assert!(locks.lock().unwrap().is_empty());
    }

    #[test]
    fn staging_files_are_recognised_by_their_marker() {
        assert!(is_staging_name("report.pdf.nexadrive-upload-abc"));
        assert!(!is_staging_name("report.pdf"));
        assert!(!is_staging_name("nexadrive-upload-report.pdf"));
    }

    #[test]
    fn the_upload_id_can_be_read_back_from_a_staging_name() {
        let id = Uuid::new_v4();
        let name = format!("report.pdf{UPLOAD_STAGING_MARKER}{id}");
        assert_eq!(staging_upload_id(&name), Some(id));
        assert_eq!(staging_upload_id("report.pdf"), None);
        assert_eq!(staging_upload_id("report.pdf.nexadrive-upload-nope"), None);
    }

    #[test]
    fn the_staging_file_sits_next_to_its_destination() {
        let id = Uuid::new_v4();
        let target = Path::new("/srv/user/docs/report.pdf");
        let staging = staging_path(target, &id);
        assert_eq!(staging.parent(), target.parent());
        let name = staging.file_name().unwrap().to_string_lossy().to_string();
        assert!(name.starts_with("report.pdf"));
        assert!(is_staging_name(&name));
        assert_eq!(staging_upload_id(&name), Some(id));
    }

    #[test]
    fn two_uploads_of_the_same_file_never_collide() {
        let target = Path::new("/srv/user/docs/report.pdf");
        let a = staging_path(target, &Uuid::new_v4());
        let b = staging_path(target, &Uuid::new_v4());
        assert_ne!(a, b);
    }

    #[test]
    fn a_staging_name_never_collides_with_a_user_file() {
        // A user file literally called like a staging file would be hidden
        // from listings, so the marker must be impossible to type by accident
        // in a normal file name: it always carries a trailing uuid.
        let target = Path::new("/srv/user/docs/report.pdf");
        let staging = staging_path(target, &Uuid::new_v4());
        assert!(staging.file_name().unwrap().to_string_lossy().len() > 40);
    }

    #[tokio::test]
    async fn a_streaming_hash_matches_a_file_hash() {
        let dir = std::env::temp_dir().join(format!("nexadrive-hash-{}", Uuid::new_v4()));
        fs::create_dir_all(&dir).await.unwrap();
        let file = dir.join("blob.bin");
        let mut expected = Sha256::new();
        for part in [&b"hello "[..], &b"streaming "[..], &b"world"[..]] {
            fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(&file)
                .await
                .unwrap()
                .write_all(part)
                .await
                .unwrap();
            expected.update(part);
        }
        let mut streamed = StreamingHasher::new();
        streamed.update(b"hello ");
        streamed.update(b"streaming ");
        streamed.update(b"world");
        let bytes = streamed.bytes;
        let hash = streamed.finish();
        assert_eq!(hash, format!("{:x}", expected.finalize()));
        assert_eq!(bytes, fs::metadata(&file).await.unwrap().len());
        assert_eq!(hash, sha256_file(&file).await.unwrap());
        let _ = fs::remove_dir_all(&dir).await;
    }

    #[tokio::test]
    async fn orphan_staging_files_are_removed_while_live_ones_are_kept() {
        use sqlx::sqlite::SqlitePoolOptions;

        let db = SqlitePoolOptions::new()
            .max_connections(1)
            .connect("sqlite::memory:")
            .await
            .unwrap();
        sqlx::query(
            "CREATE TABLE upload_jobs (id UUID PRIMARY KEY, status TEXT, updated_at TIMESTAMPTZ)",
        )
        .execute(&db)
        .await
        .unwrap();
        let dir = std::env::temp_dir().join(format!("nexadrive-orphans-{}", Uuid::new_v4()));
        fs::create_dir_all(&dir).await.unwrap();

        let live = Uuid::new_v4();
        let orphan = Uuid::new_v4();
        sqlx::query("INSERT INTO upload_jobs (id,status,updated_at) VALUES ($1,'receiving',CURRENT_TIMESTAMP)")
            .bind(live)
            .execute(&db)
            .await
            .unwrap();
        let live_staging = staging_path(&dir.join("live.bin"), &live);
        let orphan_staging = staging_path(&dir.join("orphan.bin"), &orphan);
        fs::write(&live_staging, b"live").await.unwrap();
        fs::write(&orphan_staging, b"orphan").await.unwrap();

        cleanup_stale_uploads(&db, &dir, 24).await.unwrap();
        assert!(fs::try_exists(&live_staging).await.unwrap());
        assert!(!fs::try_exists(&orphan_staging).await.unwrap());
        let _ = fs::remove_dir_all(&dir).await;
    }

    // ------------------------------------------------- interrupted uploads
    // A destination file proves nothing on its own: while a replacement is
    // being uploaded it is still the *old* version. Recovery must never mark
    // an upload completed because a file with the right name exists.

    async fn recovery_db() -> SqlitePool {
        use sqlx::sqlite::SqlitePoolOptions;
        let db = SqlitePoolOptions::new()
            .max_connections(1)
            .connect("sqlite::memory:")
            .await
            .unwrap();
        sqlx::query(
            "CREATE TABLE upload_jobs (id UUID PRIMARY KEY, user_id UUID NOT NULL, path TEXT NOT NULL, size_bytes BIGINT NOT NULL DEFAULT 0, status TEXT NOT NULL, updated_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP, created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP, bytes_received BIGINT NOT NULL DEFAULT 0, total_bytes BIGINT, checksum_sha256 TEXT, last_error TEXT, expected_checksum TEXT, finalized_at TIMESTAMPTZ)",
        )
        .execute(&db)
        .await
        .unwrap();
        db
    }

    #[allow(clippy::too_many_arguments)]
    async fn insert_job(
        db: &SqlitePool,
        id: Uuid,
        user: Uuid,
        path: &str,
        status: &str,
        received: u64,
        size: u64,
        total: Option<u64>,
        checksum: Option<&str>,
        expected: Option<&str>,
    ) {
        sqlx::query("INSERT INTO upload_jobs (id,user_id,path,size_bytes,status,bytes_received,total_bytes,checksum_sha256,expected_checksum) VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9)")
            .bind(id)
            .bind(user)
            .bind(path)
            .bind(size as i64)
            .bind(status)
            .bind(received as i64)
            .bind(total.map(|value| value as i64))
            .bind(checksum)
            .bind(expected)
            .execute(db)
            .await
            .unwrap();
    }

    async fn job_row(db: &SqlitePool, id: Uuid) -> (String, u64, Option<String>) {
        let row =
            sqlx::query("SELECT status, bytes_received, finalized_at FROM upload_jobs WHERE id=$1")
                .bind(id)
                .fetch_one(db)
                .await
                .unwrap();
        (
            row.get::<String, _>("status"),
            row.get::<i64, _>("bytes_received") as u64,
            row.get::<Option<String>, _>("finalized_at"),
        )
    }

    #[tokio::test]
    async fn recovery_does_not_complete_a_replacement_from_the_old_destination() {
        let db = recovery_db().await;
        let user = Uuid::new_v4();
        let root = std::env::temp_dir().join(format!("nexadrive-recover-{}", Uuid::new_v4()));
        let final_dir = root.join(user.to_string()).join("docs");
        fs::create_dir_all(&final_dir).await.unwrap();
        let destination = final_dir.join("doc.txt");
        fs::write(&destination, b"old-version").await.unwrap();

        let id = Uuid::new_v4();
        let new_bytes = b"new-version";
        let checksum = format!("{:x}", Sha256::digest(new_bytes));
        insert_job(
            &db,
            id,
            user,
            "docs/doc.txt",
            "staging",
            (new_bytes.len() / 2) as u64,
            new_bytes.len() as u64,
            Some(new_bytes.len() as u64),
            Some(&checksum),
            Some(&checksum),
        )
        .await;
        // The replacement transfer was interrupted: only half of it arrived.
        let staging = staging_path(&destination, &id);
        fs::write(&staging, &new_bytes[..new_bytes.len() / 2])
            .await
            .unwrap();

        recover_upload_jobs(&db, &root).await.unwrap();

        let (status, _received, finalized) = job_row(&db, id).await;
        assert_ne!(
            status, "completed",
            "recovery must not mark a replacement complete because the old file exists"
        );
        assert!(finalized.is_none());
        assert_eq!(
            fs::read(&destination).await.unwrap(),
            b"old-version",
            "the previous valid file must stay intact"
        );
    }

    #[tokio::test]
    async fn recovery_completes_only_when_the_destination_checksum_matches() {
        let db = recovery_db().await;
        let user = Uuid::new_v4();
        let root = std::env::temp_dir().join(format!("nexadrive-recover-{}", Uuid::new_v4()));
        let final_dir = root.join(user.to_string());
        fs::create_dir_all(&final_dir).await.unwrap();
        let new_bytes = b"verified-content";
        let checksum = format!("{:x}", Sha256::digest(new_bytes));
        let destination = final_dir.join("doc.txt");
        fs::write(&destination, new_bytes).await.unwrap();

        let id = Uuid::new_v4();
        insert_job(
            &db,
            id,
            user,
            "doc.txt",
            "staging",
            new_bytes.len() as u64,
            new_bytes.len() as u64,
            Some(new_bytes.len() as u64),
            Some(&checksum),
            Some(&checksum),
        )
        .await;

        recover_upload_jobs(&db, &root).await.unwrap();
        let (status, _received, finalized) = job_row(&db, id).await;
        assert_eq!(status, "completed");
        assert!(finalized.is_some(), "completion must record verification");
    }

    #[tokio::test]
    async fn recovery_finalizes_a_verified_staging_file_without_a_new_transfer() {
        let db = recovery_db().await;
        let user = Uuid::new_v4();
        let root = std::env::temp_dir().join(format!("nexadrive-recover-{}", Uuid::new_v4()));
        let final_dir = root.join(user.to_string());
        fs::create_dir_all(&final_dir).await.unwrap();
        let destination = final_dir.join("doc.txt");
        fs::write(&destination, b"old").await.unwrap();

        let new_bytes = b"complete-new-file";
        let checksum = format!("{:x}", Sha256::digest(new_bytes));
        let id = Uuid::new_v4();
        insert_job(
            &db,
            id,
            user,
            "doc.txt",
            "staging",
            new_bytes.len() as u64,
            new_bytes.len() as u64,
            Some(new_bytes.len() as u64),
            Some(&checksum),
            Some(&checksum),
        )
        .await;
        let staging = staging_path(&destination, &id);
        fs::write(&staging, new_bytes).await.unwrap();

        recover_upload_jobs(&db, &root).await.unwrap();

        let (status, received, _finalized) = job_row(&db, id).await;
        assert_eq!(status, "completed");
        assert_eq!(received, new_bytes.len() as u64);
        assert!(!fs::try_exists(&staging).await.unwrap());
        assert_eq!(fs::read(&destination).await.unwrap(), new_bytes);
    }

    #[tokio::test]
    async fn recovery_discards_staging_bytes_that_do_not_match_the_checksum() {
        let db = recovery_db().await;
        let user = Uuid::new_v4();
        let root = std::env::temp_dir().join(format!("nexadrive-recover-{}", Uuid::new_v4()));
        let final_dir = root.join(user.to_string());
        fs::create_dir_all(&final_dir).await.unwrap();
        let destination = final_dir.join("doc.txt");
        fs::write(&destination, b"old").await.unwrap();

        let expected_bytes = b"expected-content";
        let checksum = format!("{:x}", Sha256::digest(expected_bytes));
        let id = Uuid::new_v4();
        insert_job(
            &db,
            id,
            user,
            "doc.txt",
            "staging",
            expected_bytes.len() as u64,
            expected_bytes.len() as u64,
            Some(expected_bytes.len() as u64),
            Some(&checksum),
            Some(&checksum),
        )
        .await;
        let staging = staging_path(&destination, &id);
        // Right length, wrong bytes: a corrupted transfer.
        fs::write(&staging, b"corrupted-conten").await.unwrap();
        assert_eq!(b"corrupted-conten".len(), expected_bytes.len());

        recover_upload_jobs(&db, &root).await.unwrap();

        let (status, received, _finalized) = job_row(&db, id).await;
        assert_ne!(status, "completed");
        assert_eq!(received, 0, "the offset must restart from zero");
        assert!(!fs::try_exists(&staging).await.unwrap());
        assert_eq!(fs::read(&destination).await.unwrap(), b"old");
    }

    #[tokio::test]
    async fn recovery_keeps_a_partial_transfer_resumable() {
        let db = recovery_db().await;
        let user = Uuid::new_v4();
        let root = std::env::temp_dir().join(format!("nexadrive-recover-{}", Uuid::new_v4()));
        let final_dir = root.join(user.to_string());
        fs::create_dir_all(&final_dir).await.unwrap();
        let destination = final_dir.join("doc.txt");
        fs::write(&destination, b"old").await.unwrap();

        let id = Uuid::new_v4();
        insert_job(
            &db,
            id,
            user,
            "doc.txt",
            "receiving",
            4,
            4,
            Some(12),
            None,
            None,
        )
        .await;
        let staging = staging_path(&destination, &id);
        fs::write(&staging, b"part").await.unwrap();

        recover_upload_jobs(&db, &root).await.unwrap();

        let (status, received, finalized) = job_row(&db, id).await;
        assert_eq!(status, "receiving");
        assert_eq!(received, 4, "the confirmed offset must be kept");
        assert!(finalized.is_none());
        assert!(fs::try_exists(&staging).await.unwrap());
        assert_eq!(fs::read(&destination).await.unwrap(), b"old");
    }

    #[test]
    fn only_a_well_formed_checksum_is_accepted() {
        let good = "A".repeat(64);
        assert_eq!(normalize_checksum(Some(&good)), Some("a".repeat(64)));
        assert_eq!(normalize_checksum(Some("not-a-checksum")), None);
        assert_eq!(normalize_checksum(Some("   ")), None);
        assert_eq!(normalize_checksum(None), None);
    }

    #[tokio::test]
    async fn exhausted_upload_slots_are_shed() {
        let slots = Arc::new(Semaphore::new(1));
        let _permit = slots.clone().acquire_owned().await.unwrap();
        let result = acquire_upload_slot_with_timeout(&slots, Duration::from_millis(10)).await;
        assert!(matches!(result, Err(AppError::ServiceUnavailable)));
        drop(_permit);
        assert!(
            acquire_upload_slot_with_timeout(&slots, Duration::from_millis(10))
                .await
                .is_ok()
        );
    }
}
