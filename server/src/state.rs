use chrono::{DateTime, Utc};
use sha2::Sha256;
use sqlx::sqlite::SqlitePool;
use std::{
    collections::HashMap,
    path::PathBuf,
    sync::{Arc, Mutex},
    time::Instant,
};
use tokio::sync::Semaphore;
use uuid::Uuid;

use crate::{
    config::Config,
    logbuf::LogBuffer,
    metrics::Metrics,
    models::{StorageResponse, StorageSummaryResponse},
    singleflight::KeyedLocks,
    storage_stats::StorageSummary,
};

#[derive(Clone)]
pub(crate) struct AppState {
    pub(crate) db: SqlitePool,
    pub(crate) storage_root: Arc<PathBuf>,
    pub(crate) instance_id: Uuid,
    pub(crate) started_at: DateTime<Utc>,
    pub(crate) login_attempts: Arc<Mutex<HashMap<String, LoginAttempt>>>,
    pub(crate) share_download_attempts: Arc<Mutex<HashMap<String, LoginAttempt>>>,
    pub(crate) public_url: Option<String>,
    pub(crate) thumb_cache: Arc<Mutex<HashMap<String, CachedThumb>>>,
    /// Singleflight locks keyed by thumbnail cache key. Identical misses share
    /// one generation instead of each decoding the same image.
    pub(crate) thumb_locks: Arc<KeyedLocks<String>>,
    pub(crate) config: Arc<Config>,
    /// Process-wide request/latency counters and the in-memory metric series.
    pub(crate) metrics: Arc<Metrics>,
    /// Bounded ring of recent (redacted) server log lines.
    pub(crate) logs: LogBuffer,
    /// Separate throttle for dashboard sign-in attempts so console failures can
    /// never lock out the native clients' login path (or vice versa).
    pub(crate) console_attempts: Arc<Mutex<HashMap<String, LoginAttempt>>>,
    /// Short-lived cache of the whole-storage roll-up (scanning the tree on
    /// every dashboard refresh would be wasteful).
    pub(crate) storage_cache: Arc<Mutex<Option<(Instant, StorageSummary)>>>,
    /// Singleflight for the expensive whole-instance scan.
    pub(crate) storage_scan_lock: Arc<tokio::sync::Mutex<()>>,
    /// Short-lived, per-account copies of the two storage endpoints. Never a
    /// global cache: these numbers are user-specific.
    pub(crate) user_storage_cache: Arc<Mutex<HashMap<Uuid, (Instant, StorageSummaryResponse)>>>,
    pub(crate) user_insights_cache: Arc<Mutex<HashMap<Uuid, (Instant, StorageResponse)>>>,
    /// Singleflight for per-account storage walks.
    pub(crate) user_storage_locks: Arc<KeyedLocks<Uuid>>,
    /// Slots for in-flight upload streams. The server, not the client, decides
    /// how many transfers may run at once.
    pub(crate) upload_slots: Arc<Semaphore>,
    /// One async lock per upload id.
    ///
    /// A client retry can overlap the request it is retrying (the old socket
    /// is still being drained), and the Android foreground/background workers
    /// can briefly race. Two chunk handlers for the same id must never append
    /// to the same staging file or race the select-then-insert of its job row.
    pub(crate) upload_locks: Arc<Mutex<HashMap<Uuid, TimedUploadLock>>>,
    /// Streaming SHA-256 state for chunk uploads that are still in flight.
    /// Cleared when a job completes, is cancelled or expires; a missing entry
    /// after a restart simply falls back to hashing the staged file once.
    pub(crate) upload_hashers: Arc<Mutex<HashMap<Uuid, Sha256>>>,
    /// Short-lived cache of each user's on-disk usage, so the quota check does
    /// not re-walk the whole tree on every single upload.
    pub(crate) quota_cache: Arc<Mutex<HashMap<Uuid, QuotaCacheEntry>>>,
    /// Singleflight for quota cache refreshes: a burst of uploads from one
    /// account must trigger one tree walk, not one per request.
    pub(crate) quota_refresh_locks: Arc<KeyedLocks<Uuid>>,
}

/// One upload-id lock with the last time a request used it. Cancelled requests
/// can leave a map entry behind before they own a guard; the timestamp lets the
/// upload sweep reclaim only entries that have been idle for a full TTL.
pub(crate) struct TimedUploadLock {
    pub(crate) lock: Arc<tokio::sync::Mutex<()>>,
    pub(crate) last_used: Instant,
}

/// A cached "bytes used" reading for one account.
pub(crate) struct QuotaCacheEntry {
    /// When the walk that produced [bytes] finished.
    pub(crate) at: Instant,
    /// The `updated_at` timestamp of the walk, in SQLite's text format, so
    /// uploads that completed since then can be added back on top.
    pub(crate) cutoff: String,
    pub(crate) bytes: u64,
}

pub(crate) struct CachedThumb {
    pub(crate) generated: Instant,
    /// Shared between the cache and every response, so a cache hit does not
    /// copy a whole JPEG for each viewer.
    pub(crate) bytes: Arc<[u8]>,
}

#[derive(Clone, Copy)]
pub(crate) struct LoginAttempt {
    pub(crate) window_started: Instant,
    pub(crate) failures: u32,
}
