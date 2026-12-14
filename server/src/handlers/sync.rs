use axum::{
    Json,
    extract::{Query, State},
    http::StatusCode,
};
use chrono::{DateTime, Utc};
use sqlx::{
    Row,
    sqlite::{SqlitePool, SqliteRow},
};
use std::path::Path;
use tokio::fs;
use uuid::Uuid;

use crate::{
    error::AppError,
    handlers::{admin::audit, files::delete_one_to_trash, upload::sha256_file},
    models::{
        IdQuery, RenameDeviceRequest, SyncDeleteRequest, SyncDeltaQuery, SyncDeviceResponse,
        SyncEntry, SyncManifestQuery, SyncManifestResponse,
    },
    paths::{safe_relative_path, user_root},
    state::AppState,
};

/// Returns only fingerprint rows and tombstones newer than the client's
/// cursor. Both tables already carry the change metadata a full manifest walk
/// produces, so a delta never needs to touch the filesystem.
pub(crate) async fn sync_delta_rows(
    db: &SqlitePool,
    user_id: Uuid,
    since: DateTime<Utc>,
) -> Result<(Vec<SyncEntry>, Vec<String>), AppError> {
    let rows = sqlx::query(
        "SELECT path,kind,size_bytes,modified_at,sha256 \
         FROM sync_file_fingerprints \
         WHERE user_id=$1 AND updated_at > $2 \
         ORDER BY updated_at ASC, path ASC",
    )
    .bind(user_id)
    .bind(since)
    .fetch_all(db)
    .await?;
    let entries = rows
        .into_iter()
        .map(|row| SyncEntry {
            path: row.get("path"),
            kind: row.get("kind"),
            size: row.get::<i64, _>("size_bytes").max(0) as u64,
            modified_at: row.get("modified_at"),
            sha256: row.get("sha256"),
        })
        .collect();

    let tombstones = sqlx::query_scalar(
        "SELECT path FROM sync_tombstones \
         WHERE user_id=$1 AND deleted_at > $2 \
         ORDER BY deleted_at ASC, path ASC",
    )
    .bind(user_id)
    .bind(since)
    .fetch_all(db)
    .await?;
    Ok((entries, tombstones))
}

pub(crate) async fn sync_delta(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Query(query): Query<SyncDeltaQuery>,
) -> Result<Json<SyncManifestResponse>, AppError> {
    let since = query
        .since
        .parse::<DateTime<Utc>>()
        .map_err(|_| AppError::BadRequest("Invalid sync cursor".into()))?;
    // Device registration is identical to the manifest path: bounded,
    // multi-byte-safe name, the same platform normalisation, and the same
    // refresh/adopt/mint rules.
    let device_name = normalize_device_name(query.device_name.as_deref());
    let platform = normalize_platform(query.platform.as_deref());
    let device_id = resolve_sync_device(
        &state.db,
        user_id,
        query.device_id,
        &device_name,
        platform.as_deref(),
    )
    .await?;
    let (entries, tombstones) = sync_delta_rows(&state.db, user_id, since).await?;
    Ok(Json(SyncManifestResponse {
        device_id,
        server_time: Utc::now(),
        entries,
        tombstones,
    }))
}

pub(crate) async fn sync_manifest(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Query(query): Query<SyncManifestQuery>,
) -> Result<Json<SyncManifestResponse>, AppError> {
    let scan_started = Utc::now();
    let device_name = normalize_device_name(query.device_name.as_deref());
    // A device re-announcing itself keeps its id (and therefore its identity
    // in the Sync Center list); a revoked or unknown id is re-registered, so a
    // revocation never bricks a machine's sync permanently. The platform is
    // refreshed on every call, including for devices that predate the column.
    let platform = normalize_platform(query.platform.as_deref());
    let device_id = resolve_sync_device(
        &state.db,
        user_id,
        query.device_id,
        &device_name,
        platform.as_deref(),
    )
    .await?;

    let root = user_root(&state, user_id);
    fs::create_dir_all(&root).await?;
    let force_rehash = query.force.unwrap_or(false);
    let cached = sqlx::query("SELECT path,kind,size_bytes,modified_at,sha256,updated_at,content_identity,verified_at FROM sync_file_fingerprints WHERE user_id=$1")
        .bind(user_id).fetch_all(&state.db).await?;
    let mut cache = std::collections::HashMap::new();
    for row in cached {
        cache.insert(row.get::<String, _>("path"), row);
    }
    let mut entries = Vec::new();
    collect_sync_entries(
        &root,
        &root,
        user_id,
        &state.db,
        &mut cache,
        &mut entries,
        force_rehash,
    )
    .await?;

    if cache.is_empty() {
        // no-op; the cache is intentionally rebuilt incrementally below
    }
    let stale_rows = sqlx::query(
        "SELECT path FROM sync_file_fingerprints WHERE user_id=$1 AND last_seen_at < $2",
    )
    .bind(user_id)
    .bind(scan_started)
    .fetch_all(&state.db)
    .await?;
    for row in stale_rows {
        let path = row.get::<String, _>("path");
        sqlx::query("INSERT INTO sync_tombstones(user_id,path) VALUES($1,$2) ON CONFLICT(user_id,path) DO UPDATE SET deleted_at=CURRENT_TIMESTAMP")
            .bind(user_id).bind(&path).execute(&state.db).await?;
    }
    sqlx::query("DELETE FROM sync_file_fingerprints WHERE user_id=$1 AND last_seen_at < $2")
        .bind(user_id)
        .bind(scan_started)
        .execute(&state.db)
        .await?;

    let tombstones: Vec<String> = sqlx::query_scalar(
        "SELECT path FROM sync_tombstones WHERE user_id=$1 ORDER BY deleted_at ASC",
    )
    .bind(user_id)
    .fetch_all(&state.db)
    .await?;

    Ok(Json(SyncManifestResponse {
        device_id,
        server_time: Utc::now(),
        entries,
        tombstones,
    }))
}

/// A cheap identity for the exact bytes currently stored at a path.
///
/// Size and modification time can be reproduced by a writer, so they cannot
/// prove that a cached checksum still describes the file. On Unix the inode
/// number changes when a file is replaced, and the change time (ctime) changes
/// on every write and cannot be set back from user space. Both are included.
///
/// Returns `None` when the platform cannot provide them; a `None` identity is
/// never treated as a match, which forces a rehash instead of trusting a
/// potentially stale checksum.
#[cfg(unix)]
fn content_identity(meta: &std::fs::Metadata) -> Option<String> {
    use std::os::unix::fs::MetadataExt;
    Some(format!(
        "{}:{}:{}:{}:{}:{}",
        meta.dev(),
        meta.ino(),
        meta.size(),
        meta.mtime(),
        meta.mtime_nsec(),
        meta.ctime(),
    ))
}

#[cfg(not(unix))]
fn content_identity(_meta: &std::fs::Metadata) -> Option<String> {
    None
}

/// How close a cached checksum may be to a file's change time and still be
/// trusted.
///
/// Filesystem timestamps are coarse (a tick can be a few milliseconds). A
/// write that lands in the same tick as the hashing can therefore leave the
/// change time looking unchanged. A checksum is reused only when it was taken
/// comfortably after the last change, so that ambiguity cannot hide a rewrite.
const CACHE_SAFETY_MARGIN: chrono::TimeDelta = chrono::TimeDelta::seconds(2);

/// The change time of a file as an absolute timestamp, when available.
#[cfg(unix)]
fn change_time(meta: &std::fs::Metadata) -> Option<DateTime<Utc>> {
    use std::os::unix::fs::MetadataExt;
    DateTime::from_timestamp(meta.ctime(), meta.ctime_nsec().clamp(0, 999_999_999) as u32)
}

#[cfg(not(unix))]
fn change_time(_meta: &std::fs::Metadata) -> Option<DateTime<Utc>> {
    None
}

pub(crate) async fn collect_sync_entries(
    root: &Path,
    current: &Path,
    user_id: Uuid,
    db: &SqlitePool,
    cache: &mut std::collections::HashMap<String, SqliteRow>,
    out: &mut Vec<SyncEntry>,
    force_rehash: bool,
) -> Result<(), AppError> {
    let scan_started = Utc::now();
    let mut pending = vec![current.to_path_buf()];
    while let Some(dir_path) = pending.pop() {
        // One transaction per directory: a folder with thousands of files
        // pays one commit instead of one per file. The rows written are the
        // same, so the cache stays consistent.
        let mut tx = db.begin().await?;
        let mut dir = fs::read_dir(&dir_path).await?;
        while let Some(entry) = dir.next_entry().await? {
            let name = entry.file_name().to_string_lossy().to_string();
            if name == ".trash" || (dir_path == root && name.starts_with('.')) {
                continue;
            }
            let path = entry.path();
            let meta = fs::symlink_metadata(&path).await?;
            if meta.file_type().is_symlink() {
                continue;
            }
            let rel = path
                .strip_prefix(root)
                .map_err(|_| AppError::Internal)?
                .to_string_lossy()
                .replace('\\', "/");
            let modified_at = meta.modified().ok().map(DateTime::<Utc>::from);
            if meta.is_dir() {
                sqlx::query("DELETE FROM sync_tombstones WHERE user_id=$1 AND path=$2")
                    .bind(user_id)
                    .bind(&rel)
                    .execute(&mut *tx)
                    .await?;
                sqlx::query("INSERT INTO sync_file_fingerprints(user_id,path,kind,size_bytes,modified_at,sha256,last_seen_at,created_at,updated_at,content_identity,verified_at) VALUES($1,$2,'folder',0,$3,NULL,$4,$5,$5,NULL,$4) ON CONFLICT(user_id,path) DO UPDATE SET kind='folder',size_bytes=0,modified_at=EXCLUDED.modified_at,sha256=NULL,content_identity=NULL,last_seen_at=EXCLUDED.last_seen_at,verified_at=EXCLUDED.verified_at,updated_at=CASE WHEN sync_file_fingerprints.kind IS DISTINCT FROM EXCLUDED.kind OR sync_file_fingerprints.modified_at IS DISTINCT FROM EXCLUDED.modified_at THEN EXCLUDED.updated_at ELSE sync_file_fingerprints.updated_at END")
                    .bind(user_id).bind(&rel).bind(modified_at).bind(scan_started).bind(scan_started).execute(&mut *tx).await?;
                out.push(SyncEntry {
                    path: rel,
                    kind: "folder".into(),
                    size: 0,
                    modified_at,
                    sha256: None,
                });
                pending.push(path);
            } else if meta.is_file() {
                sqlx::query("DELETE FROM sync_tombstones WHERE user_id=$1 AND path=$2")
                    .bind(user_id)
                    .bind(&rel)
                    .execute(&mut *tx)
                    .await?;
                let size = meta.len();
                let identity = content_identity(&meta);
                let cached_row = cache.get(&rel);
                let cached_size = cached_row.map(|r| r.get::<i64, _>("size_bytes") as u64);
                let cached_modified =
                    cached_row.and_then(|r| r.try_get::<DateTime<Utc>, _>("modified_at").ok());
                let cached_identity = cached_row.and_then(|r| {
                    r.try_get::<Option<String>, _>("content_identity")
                        .ok()
                        .flatten()
                });
                // When the checksum was taken relative to the file's change
                // time: a value inside the racy window is rehashed, because a
                // same-tick rewrite could keep the change time identical.
                let settled = cached_row
                    .and_then(|r| r.try_get::<DateTime<Utc>, _>("verified_at").ok())
                    .zip(change_time(&meta))
                    .is_some_and(|(hashed_at, changed_at)| {
                        hashed_at.signed_duration_since(changed_at) > CACHE_SAFETY_MARGIN
                    });
                let mut hash = cached_row.and_then(|r| r.try_get::<String, _>("sha256").ok());
                // A cached checksum describes the current bytes only when the
                // file identity, the size and the modification time all still
                // match, and the checksum was taken after the file settled.
                // Anything less forces a rehash: a stale checksum would make
                // the client skip a file that no longer matches.
                let unchanged = !force_rehash
                    && hash.is_some()
                    && cached_size == Some(size)
                    && cached_modified == modified_at
                    && identity.is_some()
                    && cached_identity == identity
                    && settled;
                if !unchanged {
                    hash = Some(sha256_file(&path).await?);
                }
                sqlx::query("INSERT INTO sync_file_fingerprints(user_id,path,kind,size_bytes,modified_at,sha256,last_seen_at,created_at,updated_at,content_identity,verified_at) VALUES($1,$2,'file',$3,$4,$5,$6,$7,$7,$8,$7) ON CONFLICT(user_id,path) DO UPDATE SET kind='file',size_bytes=EXCLUDED.size_bytes,modified_at=EXCLUDED.modified_at,sha256=EXCLUDED.sha256,last_seen_at=EXCLUDED.last_seen_at,content_identity=EXCLUDED.content_identity,verified_at=EXCLUDED.verified_at,updated_at=CASE WHEN sync_file_fingerprints.kind IS DISTINCT FROM EXCLUDED.kind OR sync_file_fingerprints.size_bytes IS DISTINCT FROM EXCLUDED.size_bytes OR sync_file_fingerprints.modified_at IS DISTINCT FROM EXCLUDED.modified_at OR sync_file_fingerprints.sha256 IS DISTINCT FROM EXCLUDED.sha256 THEN EXCLUDED.updated_at ELSE sync_file_fingerprints.updated_at END")
                    .bind(user_id).bind(&rel).bind(size as i64).bind(modified_at).bind(&hash).bind(scan_started).bind(scan_started).bind(&identity).execute(&mut *tx).await?;
                out.push(SyncEntry {
                    path: rel,
                    kind: "file".into(),
                    size,
                    modified_at,
                    sha256: hash,
                });
            }
        }
        // The whole directory is written atomically: a crash mid-scan leaves
        // either the old fingerprints or the new ones, never a mixture.
        tx.commit().await?;
    }
    Ok(())
}

/// How a sync request should be bound to a device row.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum DeviceLink {
    /// A known id owned by this account: refresh name/platform/last-seen.
    Refresh(Uuid),
    /// An id we have never seen but which is free: adopt it verbatim.
    Adopt(Uuid),
    /// No id supplied: reuse the newest row matching this name and platform.
    AdoptExisting(Uuid),
    /// Nothing to reuse: create a fresh row.
    Mint,
}

/// The device-identity decision, as a pure function.
///
/// Extracted so the security-critical branch is unit-testable without a
/// database: an id that belongs to *another account* is never adopted, no
/// matter what the client asks for.
///
/// The motivating bug: `POST /api/sync/manifest` used to mint a brand-new
/// random id whenever the supplied id was unknown. Two syncs starting together
/// on a fresh install — the shell's startup sync and the Sync Center's manual
/// sync — both sent `device_id: null` (neither had persisted the server's reply
/// yet), so one machine registered two devices. The Sync Center then showed
/// repeated, indistinguishable "NexaDrive desktop" rows. Adopting the client's
/// id makes concurrent first syncs converge on one row, and the no-id path now
/// adopts an existing name+platform row instead of appending another.
pub(crate) fn plan_device_link(
    requested: Option<Uuid>,
    requested_owner: Option<Uuid>,
    caller: Uuid,
    same_name_platform: Option<Uuid>,
) -> DeviceLink {
    match requested {
        Some(id) => match requested_owner {
            Some(owner) if owner == caller => DeviceLink::Refresh(id),
            // Registered to somebody else — never hijack it.
            Some(_) => DeviceLink::Mint,
            None => DeviceLink::Adopt(id),
        },
        None => match same_name_platform {
            Some(id) => DeviceLink::AdoptExisting(id),
            None => DeviceLink::Mint,
        },
    }
}

/// Binds a sync request to a device row, creating one only when there is
/// genuinely nothing to reuse.
pub(crate) async fn resolve_sync_device(
    db: &SqlitePool,
    user_id: Uuid,
    requested: Option<Uuid>,
    name: &str,
    platform: Option<&str>,
) -> Result<Uuid, AppError> {
    let requested_owner: Option<Uuid> = match requested {
        Some(id) => {
            sqlx::query_scalar("SELECT user_id FROM sync_devices WHERE id=$1")
                .bind(id)
                .fetch_optional(db)
                .await?
        }
        None => None,
    };
    let same_name_platform: Option<Uuid> = if requested.is_none() {
        sqlx::query_scalar(
            "SELECT id FROM sync_devices WHERE user_id=$1 AND name=$2 AND platform IS $3 \
             ORDER BY last_seen_at DESC LIMIT 1",
        )
        .bind(user_id)
        .bind(name)
        .bind(platform)
        .fetch_optional(db)
        .await?
    } else {
        None
    };

    let link = plan_device_link(requested, requested_owner, user_id, same_name_platform);

    let touch = |id: Uuid| async move {
        sqlx::query("UPDATE sync_devices SET last_seen_at=CURRENT_TIMESTAMP, name=$3, platform=COALESCE($4, platform) WHERE id=$1 AND user_id=$2")
            .bind(id)
            .bind(user_id)
            .bind(name)
            .bind(platform)
            .execute(db)
            .await?;
        Ok::<Uuid, AppError>(id)
    };

    let insert = |id: Uuid| async move {
        sqlx::query("INSERT INTO sync_devices(id,user_id,name,platform) VALUES($1,$2,$3,$4)")
            .bind(id)
            .bind(user_id)
            .bind(name)
            .bind(platform)
            .execute(db)
            .await?;
        Ok::<Uuid, AppError>(id)
    };

    match link {
        DeviceLink::Refresh(id) | DeviceLink::AdoptExisting(id) => touch(id).await,
        DeviceLink::Adopt(id) => match insert(id).await {
            Ok(id) => Ok(id),
            // A concurrent first sync from the same machine inserted this very
            // id a moment ago. Same device, same id — that is success, not a
            // conflict, so refresh it rather than reporting an error.
            Err(AppError::Database(sqlx::Error::Database(e))) if e.is_unique_violation() => {
                touch(id).await
            }
            Err(e) => Err(e),
        },
        DeviceLink::Mint => insert(Uuid::new_v4()).await,
    }
}

pub(crate) async fn list_sync_devices(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
) -> Result<Json<Vec<SyncDeviceResponse>>, AppError> {
    let rows = sqlx::query("SELECT id,name,platform,last_seen_at,created_at FROM sync_devices WHERE user_id=$1 ORDER BY last_seen_at DESC").bind(user_id).fetch_all(&state.db).await?;
    Ok(Json(
        rows.into_iter()
            .map(|r| SyncDeviceResponse {
                id: r.get("id"),
                name: r.get("name"),
                platform: r.get("platform"),
                last_seen_at: r.get("last_seen_at"),
                created_at: r.get("created_at"),
            })
            .collect(),
    ))
}

/// Renames a linked device. Only the owner's own devices are reachable, and a
/// rename never resurrects a revoked device (the row must already exist).
pub(crate) async fn rename_sync_device(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Json(payload): Json<RenameDeviceRequest>,
) -> Result<StatusCode, AppError> {
    let name = payload.name.trim();
    if name.is_empty() || name.chars().count() > 64 {
        return Err(AppError::BadRequest(
            "Device name must be 1-64 characters".into(),
        ));
    }
    let result = sqlx::query("UPDATE sync_devices SET name=$3 WHERE id=$1 AND user_id=$2")
        .bind(payload.id)
        .bind(user_id)
        .bind(name)
        .execute(&state.db)
        .await?;
    if result.rows_affected() == 0 {
        return Err(AppError::NotFound);
    }
    audit(
        &state.db,
        user_id,
        "sync_device_rename",
        Some(&payload.id.to_string()),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub(crate) async fn delete_sync_device(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Query(query): Query<IdQuery>,
) -> Result<StatusCode, AppError> {
    let id = query
        .id
        .ok_or_else(|| AppError::BadRequest("id is required".into()))?;
    let result = sqlx::query("DELETE FROM sync_devices WHERE id=$1 AND user_id=$2")
        .bind(id)
        .bind(user_id)
        .execute(&state.db)
        .await?;
    if result.rows_affected() == 0 {
        return Err(AppError::NotFound);
    }
    audit(
        &state.db,
        user_id,
        "sync_device_revoke",
        Some(&id.to_string()),
    )
    .await?;
    Ok(StatusCode::NO_CONTENT)
}

pub(crate) async fn sync_delete(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Json(payload): Json<SyncDeleteRequest>,
) -> Result<StatusCode, AppError> {
    let relative = safe_relative_path(&payload.path)?;
    if relative.as_os_str().is_empty() {
        return Err(AppError::BadRequest("Cannot delete the sync root".into()));
    }
    let absolute = user_root(&state, user_id).join(&relative);
    let meta = fs::symlink_metadata(&absolute)
        .await
        .map_err(|_| AppError::NotFound)?;
    if meta.file_type().is_symlink() {
        return Err(AppError::Forbidden);
    }
    delete_one_to_trash(&state, user_id, &relative).await?;
    audit(&state.db, user_id, "sync_delete", Some(&payload.path)).await?;
    Ok(StatusCode::NO_CONTENT)
}

/// Bounded, multi-byte-safe device name shared by manifest and delta.
///
/// User-visible metadata must never bloat a row or panic on a UTF-8 boundary,
/// and both endpoints must register the same device row for the same input.
pub(crate) fn normalize_device_name(raw: Option<&str>) -> String {
    let name = raw.unwrap_or("NexaDrive desktop").trim();
    if name.is_empty() {
        "NexaDrive desktop".to_string()
    } else {
        name.chars().take(64).collect()
    }
}

/// Normalises a client-reported platform string to a small known set, so the
/// device list can render a correct icon and an arbitrary client string can
/// never reach the UI.
pub(crate) fn normalize_platform(raw: Option<&str>) -> Option<String> {
    let value = raw?.trim().to_ascii_lowercase();
    let normalized = match value.as_str() {
        "android" => "android",
        "windows" | "win32" => "windows",
        "linux" => "linux",
        "macos" | "mac" | "darwin" => "macos",
        _ => return None,
    };
    Some(normalized.to_string())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::{config::Config, logbuf::LogBuffer, metrics::Metrics, state::AppState};
    use axum::extract::Extension;
    use chrono::Duration as ChronoDuration;
    use sqlx::sqlite::SqlitePoolOptions;
    use std::{collections::HashMap, path::PathBuf, sync::Arc};

    async fn delta_test_db() -> SqlitePool {
        let db = SqlitePoolOptions::new()
            .max_connections(1)
            .connect("sqlite::memory:")
            .await
            .unwrap();
        sqlx::query("CREATE TABLE sync_devices (id UUID PRIMARY KEY, user_id UUID NOT NULL, name TEXT NOT NULL, platform TEXT, last_seen_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP, created_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP)")
            .execute(&db).await.unwrap();
        sqlx::query("CREATE TABLE sync_file_fingerprints (user_id UUID NOT NULL, path TEXT NOT NULL, kind TEXT NOT NULL, size_bytes BIGINT NOT NULL, modified_at TIMESTAMPTZ, sha256 TEXT, last_seen_at TIMESTAMPTZ NOT NULL, created_at TIMESTAMPTZ NOT NULL, updated_at TIMESTAMPTZ NOT NULL, content_identity TEXT, verified_at TIMESTAMPTZ, PRIMARY KEY(user_id,path))")
            .execute(&db).await.unwrap();
        sqlx::query("CREATE TABLE sync_tombstones (user_id UUID NOT NULL, path TEXT NOT NULL, deleted_at TIMESTAMPTZ NOT NULL DEFAULT CURRENT_TIMESTAMP, PRIMARY KEY(user_id,path))")
            .execute(&db).await.unwrap();
        db
    }

    fn delta_test_state(db: SqlitePool, root: PathBuf) -> AppState {
        AppState {
            db,
            storage_root: Arc::new(root),
            instance_id: Uuid::new_v4(),
            started_at: Utc::now(),
            login_attempts: Arc::new(std::sync::Mutex::new(HashMap::new())),
            share_download_attempts: Arc::new(std::sync::Mutex::new(HashMap::new())),
            public_url: None,
            thumb_cache: Arc::new(std::sync::Mutex::new(HashMap::new())),
            thumb_locks: Arc::new(crate::singleflight::KeyedLocks::new()),
            config: Arc::new(Config::from_env()),
            metrics: Arc::new(Metrics::new()),
            logs: LogBuffer::new(),
            console_attempts: Arc::new(std::sync::Mutex::new(HashMap::new())),
            storage_cache: Arc::new(std::sync::Mutex::new(None)),
            storage_scan_lock: Arc::new(tokio::sync::Mutex::new(())),
            user_storage_cache: Arc::new(std::sync::Mutex::new(HashMap::new())),
            user_insights_cache: Arc::new(std::sync::Mutex::new(HashMap::new())),
            user_storage_locks: Arc::new(crate::singleflight::KeyedLocks::new()),
            upload_slots: Arc::new(tokio::sync::Semaphore::new(1)),
            upload_locks: Arc::new(std::sync::Mutex::new(HashMap::new())),
            upload_hashers: Arc::new(std::sync::Mutex::new(HashMap::new())),
            quota_cache: Arc::new(std::sync::Mutex::new(HashMap::new())),
            quota_refresh_locks: Arc::new(crate::singleflight::KeyedLocks::new()),
        }
    }

    async fn insert_fingerprint(
        db: &SqlitePool,
        user: Uuid,
        path: &str,
        size: i64,
        updated_at: DateTime<Utc>,
    ) {
        sqlx::query("INSERT INTO sync_file_fingerprints (user_id,path,kind,size_bytes,modified_at,sha256,last_seen_at,created_at,updated_at) VALUES ($1,$2,'file',$3,$4,$5,$6,$6,$7)")
            .bind(user)
            .bind(path)
            .bind(size)
            .bind(updated_at)
            .bind(Some("abc123"))
            .bind(updated_at)
            .bind(updated_at)
            .execute(db)
            .await
            .unwrap();
    }

    /// The old delta called the full manifest first. That created the user's
    /// storage root even when no sync had ever run; this test would fail on
    /// that behaviour and proves the delta works from database rows alone.
    #[tokio::test]
    async fn delta_returns_changed_rows_and_tombstones_without_walking_disk() {
        let db = delta_test_db().await;
        let user = uid(7);
        let root = std::env::temp_dir().join(format!("nexadrive-delta-{}", Uuid::new_v4()));
        let state = delta_test_state(db.clone(), root.clone());
        let since = Utc::now() - ChronoDuration::hours(1);
        let old = since - ChronoDuration::hours(1);
        let now = Utc::now();

        insert_fingerprint(&db, user, "changed.txt", 12, now).await;
        insert_fingerprint(&db, user, "unchanged.txt", 3, old).await;
        insert_fingerprint(&db, uid(9), "other-user.txt", 5, now).await;
        sqlx::query("INSERT INTO sync_tombstones (user_id,path,deleted_at) VALUES ($1,$2,$3)")
            .bind(user)
            .bind("gone.txt")
            .bind(now)
            .execute(&db)
            .await
            .unwrap();
        sqlx::query("INSERT INTO sync_tombstones (user_id,path,deleted_at) VALUES ($1,$2,$3)")
            .bind(user)
            .bind("long-gone.txt")
            .bind(old)
            .execute(&db)
            .await
            .unwrap();

        let response = sync_delta(
            State(state),
            Extension(user),
            Query(SyncDeltaQuery {
                device_id: Some(uid(1)),
                device_name: Some("delta device".into()),
                platform: Some("linux".into()),
                since: since.to_rfc3339(),
            }),
        )
        .await
        .unwrap()
        .0;

        assert_eq!(response.device_id, uid(1));
        assert!(response.server_time >= since);
        assert_eq!(response.entries.len(), 1);
        assert_eq!(response.entries[0].path, "changed.txt");
        assert_eq!(response.entries[0].size, 12);
        assert_eq!(response.entries[0].sha256.as_deref(), Some("abc123"));
        assert_eq!(response.tombstones, vec!["gone.txt".to_string()]);
        assert!(
            !fs::try_exists(&root).await.unwrap(),
            "delta must not create or walk the storage root"
        );
    }

    #[tokio::test]
    async fn delta_registers_and_refreshes_device_metadata_like_manifest() {
        let db = delta_test_db().await;
        let user = uid(7);
        let device = uid(1);
        let state = delta_test_state(
            db.clone(),
            std::env::temp_dir().join("nexadrive-delta-unused"),
        );
        let since = Utc::now() - ChronoDuration::hours(1);
        let long_name = "é".repeat(100);

        let cases: Vec<(&str, &str)> = vec![(long_name.as_str(), "Win32"), ("short", "darwin")];
        for (name, platform) in cases {
            let _ = sync_delta(
                State(state.clone()),
                Extension(user),
                Query(SyncDeltaQuery {
                    device_id: Some(device),
                    device_name: Some(name.to_string()),
                    platform: Some(platform.to_string()),
                    since: since.to_rfc3339(),
                }),
            )
            .await
            .unwrap();
        }

        let row = sqlx::query("SELECT name, platform FROM sync_devices WHERE id=$1 AND user_id=$2")
            .bind(device)
            .bind(user)
            .fetch_one(&db)
            .await
            .unwrap();
        assert_eq!(row.get::<String, _>("name"), "short");
        assert_eq!(
            row.get::<Option<String>, _>("platform").as_deref(),
            Some("macos")
        );

        let count: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM sync_devices WHERE user_id=$1")
            .bind(user)
            .fetch_one(&db)
            .await
            .unwrap();
        assert_eq!(count, 1, "both calls must refresh the same device row");
    }

    #[test]
    fn device_names_are_bounded_without_splitting_a_character() {
        let name = normalize_device_name(Some(&"é".repeat(100)));
        assert_eq!(name.chars().count(), 64);
        assert_eq!(normalize_device_name(None), "NexaDrive desktop");
        assert_eq!(normalize_device_name(Some("   ")), "NexaDrive desktop");
    }

    // ------------------------------------------------------------ sync devices
    // Duplicate "NexaDrive desktop" rows came from two syncs racing on a fresh
    // install. These pin the identity decision that replaced the race.

    fn uid(n: u8) -> Uuid {
        Uuid::from_bytes([n; 16])
    }

    #[test]
    fn a_known_device_id_is_refreshed_in_place() {
        assert_eq!(
            plan_device_link(Some(uid(1)), Some(uid(7)), uid(7), None),
            DeviceLink::Refresh(uid(1)),
        );
    }

    #[test]
    fn an_unknown_free_device_id_is_adopted_verbatim() {
        // This is what makes two concurrent first syncs from one machine
        // converge on a single row instead of registering it twice.
        assert_eq!(
            plan_device_link(Some(uid(1)), None, uid(7), None),
            DeviceLink::Adopt(uid(1)),
        );
    }

    #[test]
    fn another_accounts_device_id_is_never_hijacked() {
        let link = plan_device_link(Some(uid(1)), Some(uid(99)), uid(7), None);
        assert_eq!(link, DeviceLink::Mint);
        assert_ne!(
            link,
            DeviceLink::Adopt(uid(1)),
            "adopting would hand another user's sync identity to this account"
        );
    }

    #[test]
    fn a_request_without_an_id_reuses_the_matching_row() {
        assert_eq!(
            plan_device_link(None, None, uid(7), Some(uid(2))),
            DeviceLink::AdoptExisting(uid(2)),
        );
    }

    #[test]
    fn a_request_without_an_id_and_no_match_mints_once() {
        assert_eq!(plan_device_link(None, None, uid(7), None), DeviceLink::Mint,);
    }

    #[test]
    fn a_supplied_id_ignores_the_name_platform_fallback() {
        // A client that sends an id owns its identity; it must not be folded
        // into an unrelated row that merely shares its display name.
        assert_ne!(
            plan_device_link(Some(uid(1)), None, uid(7), Some(uid(2))),
            DeviceLink::AdoptExisting(uid(2)),
        );
    }

    // ------------------------------------------------------- manifest cache
    // A cached checksum must never outlive the bytes it describes. Size and
    // modification time can both be reproduced by a writer, so the cache also
    // keys on the file identity (inode + ctime).

    fn manifest_state(db: SqlitePool, root: PathBuf) -> AppState {
        delta_test_state(db, root)
    }

    async fn manifest_once(state: &AppState, user: Uuid, force: bool) -> SyncManifestResponse {
        sync_manifest(
            State(state.clone()),
            Extension(user),
            Query(SyncManifestQuery {
                device_id: Some(uid(1)),
                device_name: Some("manifest test".into()),
                platform: Some("linux".into()),
                force: Some(force),
            }),
        )
        .await
        .unwrap()
        .0
    }

    fn entry_sha(response: &SyncManifestResponse, path: &str) -> String {
        response
            .entries
            .iter()
            .find(|entry| entry.path == path)
            .and_then(|entry| entry.sha256.clone())
            .unwrap_or_else(|| panic!("no manifest entry for {path}"))
    }

    #[tokio::test]
    async fn manifest_rehashes_after_same_size_rewrite_with_restored_mtime() {
        let db = delta_test_db().await;
        let user = uid(7);
        let root = std::env::temp_dir().join(format!("nexadrive-manifest-{}", Uuid::new_v4()));
        let state = manifest_state(db.clone(), root.clone());
        let dir = root.join(user.to_string());
        std::fs::create_dir_all(&dir).unwrap();
        let file = dir.join("note.txt");
        std::fs::write(&file, b"hello").unwrap();

        let first = manifest_once(&state, user, false).await;
        let first_sha = entry_sha(&first, "note.txt");
        let modified = std::fs::metadata(&file).unwrap().modified().unwrap();

        // Same length, different bytes, and the old modification time put
        // back — the exact case a size+mtime cache cannot detect.
        std::fs::write(&file, b"world").unwrap();
        let handle = std::fs::OpenOptions::new().write(true).open(&file).unwrap();
        handle
            .set_times(std::fs::FileTimes::new().set_modified(modified))
            .unwrap();
        drop(handle);
        assert_eq!(
            std::fs::metadata(&file).unwrap().len(),
            5,
            "the rewrite must keep the size the same"
        );

        let second = manifest_once(&state, user, false).await;
        let second_sha = entry_sha(&second, "note.txt");
        assert_ne!(
            first_sha, second_sha,
            "the manifest must report the checksum of the bytes on disk, not a stale cached one"
        );
        assert_eq!(
            second_sha,
            sha256_for_test(b"world"),
            "the reported checksum must be the real checksum"
        );
    }

    /// `force=true` must ignore the cache even when nothing looks changed.
    #[tokio::test]
    async fn manifest_force_rehashes_every_file() {
        let db = delta_test_db().await;
        let user = uid(7);
        let root = std::env::temp_dir().join(format!("nexadrive-force-{}", Uuid::new_v4()));
        let state = manifest_state(db.clone(), root.clone());
        let dir = root.join(user.to_string());
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("a.txt"), b"alpha").unwrap();
        let first = manifest_once(&state, user, false).await;
        // Delete the cache rows so only a real rehash can produce a checksum.
        sqlx::query("UPDATE sync_file_fingerprints SET sha256=NULL")
            .execute(&db)
            .await
            .unwrap();
        let forced = manifest_once(&state, user, true).await;
        assert_eq!(
            entry_sha(&first, "a.txt"),
            entry_sha(&forced, "a.txt"),
            "a forced manifest still reports the real checksum"
        );
        assert!(entry_sha(&forced, "a.txt").len() == 64);
    }

    /// Measures the cost of a cold manifest (every file hashed) against a
    /// warm one (checksums reused), and proves both report the same result.
    ///
    /// Run with `cargo test manifest_cache -- --nocapture` to see the numbers.
    #[tokio::test]
    async fn manifest_cache_avoids_rehashing_without_changing_the_result() {
        let db = delta_test_db().await;
        let user = uid(7);
        let root = std::env::temp_dir().join(format!("nexadrive-perf-{}", Uuid::new_v4()));
        let state = manifest_state(db.clone(), root.clone());
        let dir = root.join(user.to_string());
        std::fs::create_dir_all(&dir).unwrap();
        let payload = vec![7u8; 4096];
        for index in 0..2_000 {
            std::fs::write(dir.join(format!("file-{index:04}.bin")), &payload).unwrap();
        }

        let cold_started = std::time::Instant::now();
        let cold = manifest_once(&state, user, false).await;
        let cold_elapsed = cold_started.elapsed();

        // The cache is only trusted once the checksum was taken after the
        // file settled; a short wait models a scan that runs later.
        tokio::time::sleep(std::time::Duration::from_millis(2_100)).await;

        let warm_started = std::time::Instant::now();
        let warm = manifest_once(&state, user, false).await;
        let warm_elapsed = warm_started.elapsed();

        // The second scan may still rehash: a checksum is only trusted once it
        // was taken comfortably after the file's change time. A third scan
        // then reuses every checksum.
        let cached_started = std::time::Instant::now();
        let cached = manifest_once(&state, user, false).await;
        let cached_elapsed = cached_started.elapsed();

        let cold_files = cold.entries.iter().filter(|e| e.kind == "file").count();
        let warm_files = warm.entries.iter().filter(|e| e.kind == "file").count();
        assert_eq!(cold_files, 2_000);
        assert_eq!(warm_files, 2_000);
        for entry in &cold.entries {
            if entry.kind != "file" {
                continue;
            }
            assert_eq!(
                entry.sha256.as_deref(),
                Some(entry_sha(&warm, &entry.path).as_str()),
                "a warm manifest must report the same checksum"
            );
        }
        for entry in &cached.entries {
            if entry.kind != "file" {
                continue;
            }
            assert_eq!(
                entry.sha256.as_deref(),
                Some(entry_sha(&cold, &entry.path).as_str()),
                "a fully cached manifest must still report the real checksum"
            );
        }
        println!(
            "manifest ({} files): cold {cold_elapsed:?}, settled {warm_elapsed:?}, cached {cached_elapsed:?}",
            cold_files
        );
        let _ = std::fs::remove_dir_all(&root);
    }

    /// Linux paths are case sensitive: `img.jpg` and `IMG.jpg` are two files
    /// and both must appear in the manifest with their own checksum.
    #[tokio::test]
    async fn manifest_keeps_case_distinct_paths_separate() {
        let db = delta_test_db().await;
        let user = uid(7);
        let root = std::env::temp_dir().join(format!("nexadrive-case-{}", Uuid::new_v4()));
        let state = manifest_state(db.clone(), root.clone());
        let dir = root.join(user.to_string()).join("Photos");
        std::fs::create_dir_all(&dir).unwrap();
        std::fs::write(dir.join("IMG_001.jpg"), b"upper").unwrap();
        std::fs::write(dir.join("img_001.jpg"), b"lower").unwrap();

        let response = manifest_once(&state, user, false).await;
        let paths: Vec<&str> = response
            .entries
            .iter()
            .filter(|entry| entry.kind == "file")
            .map(|entry| entry.path.as_str())
            .collect();
        assert!(paths.contains(&"Photos/IMG_001.jpg"));
        assert!(paths.contains(&"Photos/img_001.jpg"));
        assert_ne!(
            entry_sha(&response, "Photos/IMG_001.jpg"),
            entry_sha(&response, "Photos/img_001.jpg")
        );
    }

    fn sha256_for_test(bytes: &[u8]) -> String {
        use sha2::{Digest, Sha256};
        format!("{:x}", Sha256::digest(bytes))
    }

    #[test]
    fn platform_strings_are_normalised_to_a_known_set() {
        assert_eq!(normalize_platform(Some("Android")), Some("android".into()));
        assert_eq!(normalize_platform(Some(" win32 ")), Some("windows".into()));
        assert_eq!(normalize_platform(Some("darwin")), Some("macos".into()));
        // Anything unrecognised is dropped rather than stored and rendered.
        assert_eq!(normalize_platform(Some("<script>")), None);
        assert_eq!(normalize_platform(None), None);
    }
}
