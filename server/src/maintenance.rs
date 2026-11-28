use std::{
    collections::HashMap,
    hash::Hash,
    path::Path,
    sync::Mutex,
    time::{Duration, Instant},
};

use sqlx::{Row, sqlite::SqlitePool};
use tracing::{debug, info, warn};

use crate::{
    error::AppError,
    handlers::upload::prune_idle_upload_locks,
    metrics::MaintenanceInfo,
    state::{AppState, CachedThumb, LoginAttempt, QuotaCacheEntry},
};

/// Rows removed by one maintenance sweep. Kept as a small value so the
/// background task can log one informative line instead of many.
#[derive(Debug, Default, PartialEq, Eq)]
pub(crate) struct MaintenanceSummary {
    pub(crate) audit_logs: u64,
    pub(crate) sessions: u64,
    pub(crate) console_sessions: u64,
    pub(crate) notifications: u64,
    pub(crate) expired_shares: u64,
    pub(crate) tombstones: u64,
    pub(crate) throttle_entries: usize,
    /// Expired memory-cache entries and stale orphaned scratch files removed.
    pub(crate) cache_entries: usize,
    /// Abandoned singleflight/upload-lock entries removed.
    pub(crate) idle_locks: usize,
    pub(crate) wal_checkpointed: bool,
}

impl MaintenanceSummary {
    pub(crate) fn is_empty(&self) -> bool {
        self.audit_logs == 0
            && self.sessions == 0
            && self.console_sessions == 0
            && self.notifications == 0
            && self.expired_shares == 0
            && self.tombstones == 0
            && self.throttle_entries == 0
            && self.cache_entries == 0
            && self.idle_locks == 0
            && !self.wal_checkpointed
    }
}

/// Retention windows used by the sweep, separated from `Config` so pruning is
/// testable without touching process-wide environment variables.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Retention {
    pub(crate) audit_days: i64,
    pub(crate) notification_days: i64,
    pub(crate) expired_session_days: i64,
    pub(crate) tombstone_days: i64,
    pub(crate) expired_share_days: i64,
}

/// Bounded batch size: even a database with years of unpruned rows is cleaned
/// incrementally instead of in one long write transaction.
const PRUNE_BATCH: i64 = 1000;
/// Keep the bounded work per sweep predictable. A later sweep continues.
const MAX_PRUNE_BATCHES: usize = 20;
/// Throttle maps already expire after 15 minutes; an hour of slack covers
/// in-flight requests without letting the maps grow forever.
const THROTTLE_MAX_AGE: Duration = Duration::from_secs(60 * 60);

/// Removes stale rows from entries whose age is measured against `created_at`.
async fn prune_created(db: &SqlitePool, table: &str, cutoff: &str) -> Result<u64, AppError> {
    let sql = format!(
        "DELETE FROM {table} WHERE id IN \
         (SELECT id FROM {table} WHERE created_at < datetime('now', ?) LIMIT {PRUNE_BATCH})"
    );
    let mut removed = 0;
    for _ in 0..MAX_PRUNE_BATCHES {
        let affected = sqlx::query(sqlx::AssertSqlSafe(sql.clone()))
            .bind(cutoff)
            .execute(db)
            .await?
            .rows_affected();
        removed += affected;
        if affected < PRUNE_BATCH as u64 {
            break;
        }
    }
    Ok(removed)
}

/// Removes bearer sessions that expired longer ago than the grace window.
/// A short grace window keeps the console's "expired" count useful while
/// still bounding the table.
async fn prune_expired_sessions(db: &SqlitePool, grace_days: i64) -> Result<u64, AppError> {
    let cutoff = format!("-{grace_days} days");
    let mut removed = 0;
    for _ in 0..MAX_PRUNE_BATCHES {
        let affected = sqlx::query(
            "DELETE FROM sessions WHERE id IN \
             (SELECT id FROM sessions WHERE expires_at < datetime('now', ?) LIMIT 1000)",
        )
        .bind(&cutoff)
        .execute(db)
        .await?
        .rows_affected();
        removed += affected;
        if affected < PRUNE_BATCH as u64 {
            break;
        }
    }
    Ok(removed)
}

/// Console sessions cannot be used once expired, so they need no grace window.
async fn prune_expired_console_sessions(db: &SqlitePool) -> Result<u64, AppError> {
    let mut removed = 0;
    for _ in 0..MAX_PRUNE_BATCHES {
        let affected = sqlx::query(
            "DELETE FROM console_sessions WHERE id IN \
             (SELECT id FROM console_sessions WHERE expires_at <= CURRENT_TIMESTAMP LIMIT 1000)",
        )
        .execute(db)
        .await?
        .rows_affected();
        removed += affected;
        if affected < PRUNE_BATCH as u64 {
            break;
        }
    }
    Ok(removed)
}

/// Expired link shares are already filtered by every public handler. A short
/// grace window keeps them visible in the owner's list before the row is gone.
async fn prune_expired_shares(db: &SqlitePool, grace_days: i64) -> Result<u64, AppError> {
    let cutoff = format!("-{grace_days} days");
    let mut removed = 0;
    for _ in 0..MAX_PRUNE_BATCHES {
        let affected = sqlx::query(
            "DELETE FROM shares WHERE id IN \
             (SELECT id FROM shares WHERE expires_at IS NOT NULL \
              AND expires_at < datetime('now', ?) LIMIT 1000)",
        )
        .bind(&cutoff)
        .execute(db)
        .await?
        .rows_affected();
        removed += affected;
        if affected < PRUNE_BATCH as u64 {
            break;
        }
    }
    Ok(removed)
}

/// Tombstones must outlive any realistic offline client window; deleting them
/// sooner could make a client miss a removal. The window is configurable but
/// bounded so a typo cannot silently shorten it to zero.
async fn prune_sync_tombstones(db: &SqlitePool, retention_days: i64) -> Result<u64, AppError> {
    let cutoff = format!("-{retention_days} days");
    let mut removed = 0;
    for _ in 0..MAX_PRUNE_BATCHES {
        let affected = sqlx::query(
            "DELETE FROM sync_tombstones WHERE rowid IN \
             (SELECT rowid FROM sync_tombstones WHERE deleted_at < datetime('now', ?) LIMIT 1000)",
        )
        .bind(&cutoff)
        .execute(db)
        .await?
        .rows_affected();
        removed += affected;
        if affected < PRUNE_BATCH as u64 {
            break;
        }
    }
    Ok(removed)
}

pub(crate) async fn prune_tables(
    db: &SqlitePool,
    retention: Retention,
) -> Result<MaintenanceSummary, AppError> {
    Ok(MaintenanceSummary {
        audit_logs: prune_created(db, "audit_logs", &format!("-{} days", retention.audit_days))
            .await?,
        sessions: prune_expired_sessions(db, retention.expired_session_days).await?,
        console_sessions: prune_expired_console_sessions(db).await?,
        notifications: prune_created(
            db,
            "notifications",
            &format!("-{} days", retention.notification_days),
        )
        .await?,
        expired_shares: prune_expired_shares(db, retention.expired_share_days).await?,
        tombstones: prune_sync_tombstones(db, retention.tombstone_days).await?,
        ..MaintenanceSummary::default()
    })
}

pub(crate) fn prune_attempts(
    map: &Mutex<HashMap<String, LoginAttempt>>,
    max_age: Duration,
) -> usize {
    let Ok(mut guard) = map.lock() else {
        return 0;
    };
    let now = Instant::now();
    let before = guard.len();
    guard.retain(|_, entry| now.duration_since(entry.window_started) <= max_age);
    before - guard.len()
}

/// Generic helper for maps whose value carries the time it was stored.
fn prune_instant_map<K: Eq + Hash, V>(
    map: &Mutex<HashMap<K, (Instant, V)>>,
    ttl: Duration,
) -> usize {
    let Ok(mut guard) = map.lock() else {
        return 0;
    };
    let now = Instant::now();
    let before = guard.len();
    guard.retain(|_, (stored, _)| now.duration_since(*stored) <= ttl);
    before - guard.len()
}

fn prune_thumb_cache(cache: &Mutex<HashMap<String, CachedThumb>>, ttl: Duration) -> usize {
    let Ok(mut guard) = cache.lock() else {
        return 0;
    };
    let now = Instant::now();
    let before = guard.len();
    guard.retain(|_, entry| now.duration_since(entry.generated) <= ttl);
    before - guard.len()
}

fn prune_quota_cache(cache: &Mutex<HashMap<uuid::Uuid, QuotaCacheEntry>>, ttl: Duration) -> usize {
    let Ok(mut guard) = cache.lock() else {
        return 0;
    };
    let now = Instant::now();
    let before = guard.len();
    guard.retain(|_, entry| now.duration_since(entry.at) <= ttl);
    before - guard.len()
}

/// Removes orphaned SQLite snapshots left by an abruptly terminated backup.
/// Active snapshots are protected by their `SnapshotGuard` and are much newer
/// than this window; legacy names are included so upgrades clean up too.
pub(crate) fn cleanup_stale_snapshots(db_path: &Path, max_age: Duration) -> usize {
    let Some(parent) = db_path.parent().filter(|p| !p.as_os_str().is_empty()) else {
        return 0;
    };
    let Ok(entries) = std::fs::read_dir(parent) else {
        return 0;
    };
    let mut removed = 0;
    for entry in entries.flatten() {
        let Ok(kind) = entry.file_type() else {
            continue;
        };
        if !kind.is_file() {
            continue;
        }
        let name = entry.file_name().to_string_lossy().to_string();
        let is_snapshot = name.ends_with(".db")
            && (name.starts_with(".backup-") || name.starts_with(".nexadrive-db-backup-"));
        if !is_snapshot {
            continue;
        }
        let stale = entry
            .metadata()
            .ok()
            .and_then(|m| m.modified().ok())
            .and_then(|modified| modified.elapsed().ok())
            .is_some_and(|age| age > max_age);
        if stale && std::fs::remove_file(entry.path()).is_ok() {
            removed += 1;
        }
    }
    removed
}

/// Size of the WAL sidecar in bytes; 0 when there is no sidecar.
pub(crate) fn wal_bytes(db_path: &str) -> u64 {
    std::fs::metadata(format!("{db_path}-wal"))
        .map(|m| m.len())
        .unwrap_or(0)
}

pub(crate) fn should_checkpoint(wal_size: u64, threshold_bytes: u64) -> bool {
    threshold_bytes > 0 && wal_size >= threshold_bytes
}

async fn checkpoint_wal(state: &AppState) -> Result<bool, AppError> {
    let threshold_bytes = state.config.wal_checkpoint_threshold_mb * 1024 * 1024;
    let before = wal_bytes(&state.config.database_path);
    if !should_checkpoint(before, threshold_bytes) {
        return Ok(false);
    }
    // PASSIVE never blocks readers and never rewrites the main database. A
    // VACUUM would need an exclusive lock plus enough free space for a whole
    // copy; that is deliberately not done on a timer.
    let row = sqlx::query("PRAGMA wal_checkpoint(PASSIVE)")
        .fetch_one(&state.db)
        .await?;
    let busy: i64 = row.get(0);
    let frames: i64 = row.get(2);
    if busy != 0 {
        warn!(
            busy,
            "passive WAL checkpoint could not complete; retrying next sweep"
        );
    }
    state.metrics.record_maintenance(MaintenanceInfo {
        at: chrono::Utc::now(),
        wal_bytes_before: before,
        wal_threshold_bytes: threshold_bytes,
        checkpointed_frames: frames.max(0),
        busy: busy != 0,
    });
    debug!(before, frames, "checkpointed SQLite WAL");
    Ok(true)
}

/// One periodic sweep: bounded row pruning, throttle-map hygiene and a
/// threshold-triggered WAL checkpoint. Called from a single background task.
pub(crate) async fn run_once(state: &AppState) -> Result<MaintenanceSummary, AppError> {
    let mut summary = prune_tables(
        &state.db,
        Retention {
            audit_days: state.config.audit_retention_days,
            notification_days: state.config.notification_retention_days,
            expired_session_days: state.config.expired_session_retention_days,
            tombstone_days: state.config.sync_tombstone_retention_days,
            expired_share_days: state.config.expired_share_retention_days,
        },
    )
    .await?;
    summary.throttle_entries += prune_attempts(&state.login_attempts, THROTTLE_MAX_AGE);
    summary.throttle_entries += prune_attempts(&state.share_download_attempts, THROTTLE_MAX_AGE);
    summary.throttle_entries += prune_attempts(&state.console_attempts, THROTTLE_MAX_AGE);
    summary.cache_entries += prune_thumb_cache(&state.thumb_cache, state.config.thumb_cache_ttl);
    summary.cache_entries +=
        prune_instant_map(&state.user_storage_cache, state.config.storage_cache_ttl);
    summary.cache_entries +=
        prune_instant_map(&state.user_insights_cache, state.config.storage_cache_ttl);
    summary.cache_entries += prune_quota_cache(&state.quota_cache, state.config.quota_cache_ttl);
    summary.cache_entries += cleanup_stale_snapshots(
        Path::new(&state.config.database_path),
        Duration::from_secs(state.config.backup_snapshot_retention_days as u64 * 24 * 3600),
    );
    summary.idle_locks += state.thumb_locks.prune_idle(state.config.idle_lock_ttl);
    summary.idle_locks += state
        .user_storage_locks
        .prune_idle(state.config.idle_lock_ttl);
    summary.idle_locks += state
        .quota_refresh_locks
        .prune_idle(state.config.idle_lock_ttl);
    summary.idle_locks += prune_idle_upload_locks(&state.upload_locks, state.config.idle_lock_ttl);
    if let Err(error) = crate::handlers::download::cleanup_stale_thumbnail_dirs(
        &state.config.thumbnail_temp_dir,
        state.config.thumbnail_scratch_ttl,
    )
    .await
    {
        warn!(%error, "thumbnail scratch cleanup failed");
    }
    summary.wal_checkpointed = checkpoint_wal(state).await?;
    if !summary.is_empty() {
        info!(
            audit_logs = summary.audit_logs,
            sessions = summary.sessions,
            console_sessions = summary.console_sessions,
            notifications = summary.notifications,
            expired_shares = summary.expired_shares,
            tombstones = summary.tombstones,
            throttle_entries = summary.throttle_entries,
            cache_entries = summary.cache_entries,
            idle_locks = summary.idle_locks,
            wal_checkpointed = summary.wal_checkpointed,
            "database maintenance sweep completed"
        );
    }
    Ok(summary)
}

/// WAL sidecars for snapshots live next to the database, never in storage.
pub(crate) fn snapshot_path(db_path: &str, prefix: &str, id: uuid::Uuid) -> std::path::PathBuf {
    let base = Path::new(db_path)
        .parent()
        .filter(|p| !p.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    base.join(format!("{prefix}{id}.db"))
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::{Duration as ChronoDuration, Utc};
    use sqlx::sqlite::SqlitePoolOptions;
    use std::time::SystemTime;
    use uuid::Uuid;

    async fn test_db() -> SqlitePool {
        let db = SqlitePoolOptions::new()
            .max_connections(1)
            .connect("sqlite::memory:")
            .await
            .unwrap();
        sqlx::query("CREATE TABLE audit_logs (id TEXT PRIMARY KEY, created_at TIMESTAMPTZ)")
            .execute(&db)
            .await
            .unwrap();
        sqlx::query("CREATE TABLE notifications (id TEXT PRIMARY KEY, created_at TIMESTAMPTZ)")
            .execute(&db)
            .await
            .unwrap();
        sqlx::query("CREATE TABLE sessions (id TEXT PRIMARY KEY, expires_at TIMESTAMPTZ)")
            .execute(&db)
            .await
            .unwrap();
        sqlx::query("CREATE TABLE console_sessions (id TEXT PRIMARY KEY, expires_at TIMESTAMPTZ)")
            .execute(&db)
            .await
            .unwrap();
        sqlx::query(
            "CREATE TABLE shares (id TEXT PRIMARY KEY, expires_at TIMESTAMPTZ, created_at TIMESTAMPTZ)",
        )
        .execute(&db)
        .await
        .unwrap();
        sqlx::query(
            "CREATE TABLE sync_tombstones (user_id TEXT, path TEXT, deleted_at TIMESTAMPTZ, PRIMARY KEY (user_id, path))",
        )
        .execute(&db)
        .await
        .unwrap();
        db
    }

    #[tokio::test]
    async fn retention_prunes_only_rows_outside_each_window() {
        let db = test_db().await;
        let old = (Utc::now() - ChronoDuration::days(100)).to_rfc3339();
        let recent = (Utc::now() - ChronoDuration::days(1)).to_rfc3339();
        let future = (Utc::now() + ChronoDuration::days(1)).to_rfc3339();
        for (table, time) in [
            ("audit_logs", &old),
            ("notifications", &old),
            ("sessions", &old),
            ("console_sessions", &old),
            ("audit_logs", &recent),
            ("notifications", &recent),
            ("sessions", &future),
            ("console_sessions", &future),
        ] {
            sqlx::query(sqlx::AssertSqlSafe(format!(
                "INSERT INTO {table} (id, {}) VALUES ($1, $2)",
                if table.contains("sessions") {
                    "expires_at"
                } else {
                    "created_at"
                }
            )))
            .bind(Uuid::new_v4().to_string())
            .bind(time)
            .execute(&db)
            .await
            .unwrap();
        }
        let summary = prune_tables(
            &db,
            Retention {
                audit_days: 90,
                notification_days: 30,
                expired_session_days: 7,
                tombstone_days: 90,
                expired_share_days: 7,
            },
        )
        .await
        .unwrap();
        assert_eq!(summary.audit_logs, 1);
        assert_eq!(summary.notifications, 1);
        assert_eq!(summary.sessions, 1);
        assert_eq!(summary.console_sessions, 1);
        for table in [
            "audit_logs",
            "notifications",
            "sessions",
            "console_sessions",
        ] {
            let count: i64 =
                sqlx::query_scalar(sqlx::AssertSqlSafe(format!("SELECT COUNT(*) FROM {table}")))
                    .fetch_one(&db)
                    .await
                    .unwrap();
            assert_eq!(count, 1, "{table} should keep its recent row");
        }
    }

    #[test]
    fn throttle_pruning_drops_only_stale_windows() {
        let map = Mutex::new(HashMap::new());
        {
            let mut guard = map.lock().unwrap();
            guard.insert(
                "old".into(),
                LoginAttempt {
                    window_started: Instant::now() - Duration::from_secs(7200),
                    failures: 3,
                },
            );
            guard.insert(
                "new".into(),
                LoginAttempt {
                    window_started: Instant::now(),
                    failures: 3,
                },
            );
        }
        assert_eq!(prune_attempts(&map, THROTTLE_MAX_AGE), 1);
        let guard = map.lock().unwrap();
        assert!(guard.contains_key("new"));
        assert!(!guard.contains_key("old"));
    }

    #[test]
    fn wal_checkpoint_has_a_real_threshold() {
        assert!(!should_checkpoint(1024, 1024 * 1024));
        assert!(!should_checkpoint(1024, 0));
        assert!(should_checkpoint(1024 * 1024, 1024 * 1024));
    }

    #[test]
    fn snapshots_are_written_next_to_the_database_not_in_storage() {
        let path = snapshot_path("/srv/nexadrive/data/nexadrive.db", ".backup-", Uuid::nil());
        assert_eq!(
            path,
            std::path::Path::new(
                "/srv/nexadrive/data/.backup-00000000-0000-0000-0000-000000000000.db"
            )
        );
    }

    #[tokio::test]
    async fn expired_shares_and_tombstones_are_pruned() {
        let db = test_db().await;
        let old = (Utc::now() - ChronoDuration::days(100)).to_rfc3339();
        let recent = (Utc::now() - ChronoDuration::days(1)).to_rfc3339();
        for (id, expires) in [
            (Uuid::new_v4().to_string(), &old),
            (Uuid::new_v4().to_string(), &recent),
        ] {
            sqlx::query("INSERT INTO shares (id, expires_at) VALUES ($1, $2)")
                .bind(id)
                .bind(expires)
                .execute(&db)
                .await
                .unwrap();
        }
        for (path, deleted) in [("old.txt", &old), ("new.txt", &recent)] {
            sqlx::query(
                "INSERT INTO sync_tombstones (user_id, path, deleted_at) VALUES ($1, $2, $3)",
            )
            .bind(Uuid::new_v4().to_string())
            .bind(path)
            .bind(deleted)
            .execute(&db)
            .await
            .unwrap();
        }
        let summary = prune_tables(
            &db,
            Retention {
                audit_days: 90,
                notification_days: 90,
                expired_session_days: 7,
                tombstone_days: 90,
                expired_share_days: 7,
            },
        )
        .await
        .unwrap();
        assert_eq!(summary.expired_shares, 1);
        assert_eq!(summary.tombstones, 1);
        let shares: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM shares")
            .fetch_one(&db)
            .await
            .unwrap();
        let tombstones: i64 = sqlx::query_scalar("SELECT COUNT(*) FROM sync_tombstones")
            .fetch_one(&db)
            .await
            .unwrap();
        assert_eq!(shares, 1);
        assert_eq!(tombstones, 1);
    }

    #[test]
    fn time_based_caches_are_pruned_by_age() {
        let old = Instant::now() - Duration::from_secs(3600);
        let now = Instant::now();
        let ttl = Duration::from_secs(60);

        let thumbs = Mutex::new(HashMap::from([
            (
                "old".to_string(),
                CachedThumb {
                    generated: old,
                    bytes: std::sync::Arc::from(vec![1u8]),
                },
            ),
            (
                "new".to_string(),
                CachedThumb {
                    generated: now,
                    bytes: std::sync::Arc::from(vec![2u8]),
                },
            ),
        ]));
        assert_eq!(prune_thumb_cache(&thumbs, ttl), 1);
        assert!(thumbs.lock().unwrap().contains_key("new"));

        let user = Uuid::new_v4();
        let storage = Mutex::new(HashMap::from([
            (user, (old, 1u64)),
            (Uuid::new_v4(), (now, 2u64)),
        ]));
        assert_eq!(prune_instant_map(&storage, ttl), 1);

        let quota = Mutex::new(HashMap::from([
            (
                user,
                QuotaCacheEntry {
                    at: old,
                    cutoff: String::new(),
                    bytes: 1,
                },
            ),
            (
                Uuid::new_v4(),
                QuotaCacheEntry {
                    at: now,
                    cutoff: String::new(),
                    bytes: 2,
                },
            ),
        ]));
        assert_eq!(prune_quota_cache(&quota, ttl), 1);
    }

    #[test]
    fn stale_backup_snapshots_are_removed() {
        let root = std::env::temp_dir().join(format!("nexadrive-backup-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&root).unwrap();
        let ttl = Duration::from_secs(24 * 3600);
        let stale = root.join(".backup-old.db");
        let legacy = root.join(".nexadrive-db-backup-old.db");
        let fresh = root.join(".backup-fresh.db");
        let unrelated = root.join("notes.txt");
        for path in [&stale, &legacy, &fresh, &unrelated] {
            std::fs::write(path, b"x").unwrap();
        }
        let times = std::fs::FileTimes::new().set_modified(SystemTime::now() - ttl * 2);
        for path in [&stale, &legacy] {
            std::fs::File::open(path).unwrap().set_times(times).unwrap();
        }
        assert_eq!(cleanup_stale_snapshots(&root.join("nexadrive.db"), ttl), 2);
        assert!(!stale.exists());
        assert!(!legacy.exists());
        assert!(fresh.exists());
        assert!(unrelated.exists());
        let _ = std::fs::remove_dir_all(&root);
    }
}
