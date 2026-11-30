use std::{
    path::{Path, PathBuf},
    time::Duration,
};

/// All environment-driven configuration, read once at startup.
///
/// Preserves the exact defaults, parsing and fallbacks the server previously
/// applied ad hoc via `std::env::var` so behavior is unchanged. `ADMIN_PASSWORD`
/// stays optional: it is only required when the database has no users yet.
pub(crate) struct Config {
    pub(crate) database_path: String,
    pub(crate) storage_root: PathBuf,
    pub(crate) bind_addr: String,
    pub(crate) public_url: Option<String>,
    pub(crate) admin_username: String,
    pub(crate) admin_display_name: String,
    pub(crate) admin_password: Option<String>,
    pub(crate) max_upload_bytes: usize,
    pub(crate) max_concurrent_uploads: usize,
    pub(crate) upload_session_ttl_hours: i64,
    /// How long security-relevant audit rows are kept. Older rows are pruned
    /// by the periodic maintenance sweep.
    pub(crate) audit_retention_days: i64,
    /// How long ordinary notifications are kept. They are a convenience, not
    /// durable history, and the API only ever shows the newest 100.
    pub(crate) notification_retention_days: i64,
    /// Grace period after a bearer session expires before its row is pruned.
    /// A short grace window keeps the console's "expired" count meaningful.
    pub(crate) expired_session_retention_days: i64,
    /// Checkpoint the WAL when its sidecar grows past this many MiB. A passive
    /// checkpoint reclaims WAL space without blocking readers or rewriting the
    /// database; an unconditional VACUUM would do neither.
    pub(crate) wal_checkpoint_threshold_mb: u64,
    /// Server-owned directory for short-lived thumbnail scratch files. Never
    /// inside STORAGE_ROOT, so backups do not pick it up.
    pub(crate) thumbnail_temp_dir: PathBuf,
    /// How long a generated thumbnail may be served from memory.
    pub(crate) thumb_cache_ttl: Duration,
    /// How long a per-user storage summary may be reused before a tree walk.
    pub(crate) storage_cache_ttl: Duration,
    /// How long an on-disk usage reading may be reused for quota checks.
    pub(crate) quota_cache_ttl: Duration,
    /// Idle lifetime of singleflight lock-map entries. Active entries are
    /// never pruned; this only reclaims entries abandoned by cancelled requests.
    pub(crate) idle_lock_ttl: Duration,
    /// How long abandoned PDF-render scratch directories are kept.
    pub(crate) thumbnail_scratch_ttl: Duration,
    /// Tombstone retention must exceed the longest supported offline client
    /// window; pruning sooner could make a client miss a deletion.
    pub(crate) sync_tombstone_retention_days: i64,
    /// Grace window after a share link expires before its row is pruned.
    pub(crate) expired_share_retention_days: i64,
    /// Maximum age of an orphaned SQLite backup snapshot after a crash.
    pub(crate) backup_snapshot_retention_days: i64,
    pub(crate) cors_origins: String,
    pub(crate) rust_log: String,
    pub(crate) restic_repository: Option<String>,
    pub(crate) restic_password_file: Option<String>,
    pub(crate) restic_bin: String,

    // ------------------------------------------------- local console (dashboard)
    /// Loopback-only bind address for the administration console. `off` (or an
    /// empty value) disables the console entirely.
    pub(crate) console_bind_addr: String,
    /// Directory holding the built dashboard (index.html + assets).
    pub(crate) console_dist_dir: PathBuf,
    /// Console session lifetime in hours.
    pub(crate) console_session_ttl_hours: i64,
    /// Whether the guarded "restart NexaDrive" action is enabled. Off by
    /// default; even when on, it only runs a fixed helper with no arguments.
    pub(crate) console_allow_restart: bool,
    /// Absolute path to the argument-less restart helper. Never user-supplied.
    pub(crate) console_restart_helper: String,
}

/// Parses an optional integer env value, keeping it inside a safe range.
///
/// Keeping the parsing pure makes retention knobs testable without mutating
/// process-wide environment variables in parallel tests. Bad values fall back
/// to the conservative default rather than shortening a retention window by
/// accident.
fn parse_bounded<T>(raw: Option<String>, default: T, max: T) -> T
where
    T: std::str::FromStr + PartialOrd + Default,
{
    raw.and_then(|v| v.trim().parse().ok())
        .filter(|v| *v > T::default() && *v <= max)
        .unwrap_or(default)
}

/// Scratch files live beside `STORAGE_ROOT`, not inside it, so backups never
/// archive regenerable previews. For the installed service this resolves to
/// `$NEXADRIVE_HOME/temp/thumbnails`, which is already writable under
/// `ProtectSystem=strict`.
fn default_thumbnail_temp_dir(storage_root: &Path) -> PathBuf {
    match storage_root.parent() {
        Some(parent) if !parent.as_os_str().is_empty() => parent.join("temp/thumbnails"),
        _ => PathBuf::from("temp/thumbnails"),
    }
}

impl Config {
    pub(crate) fn from_env() -> Self {
        let console_bind_addr = std::env::var("CONSOLE_BIND_ADDR")
            .ok()
            .map(|v| v.trim().to_string())
            .filter(|v| !v.is_empty())
            .unwrap_or_else(|| "127.0.0.1:8090".into());
        let storage_root =
            PathBuf::from(std::env::var("STORAGE_ROOT").unwrap_or_else(|_| "./storage".into()));
        let thumbnail_temp_dir = std::env::var("THUMBNAIL_TEMP_DIR")
            .map(PathBuf::from)
            .unwrap_or_else(|_| default_thumbnail_temp_dir(&storage_root));
        Self {
            database_path: std::env::var("DATABASE_PATH")
                .unwrap_or_else(|_| "./data/nexadrive.db".into()),
            storage_root,
            bind_addr: std::env::var("BIND_ADDR").unwrap_or_else(|_| "127.0.0.1:8080".into()),
            public_url: std::env::var("PUBLIC_URL")
                .ok()
                .map(|v| v.trim().trim_end_matches('/').to_string())
                .filter(|v| !v.is_empty()),
            admin_username: std::env::var("ADMIN_USERNAME").unwrap_or_else(|_| "admin".into()),
            admin_display_name: std::env::var("ADMIN_DISPLAY_NAME")
                .unwrap_or_else(|_| "Administrator".into()),
            admin_password: std::env::var("ADMIN_PASSWORD").ok(),
            max_upload_bytes: std::env::var("MAX_UPLOAD_BYTES")
                .ok()
                .and_then(|v| v.parse().ok())
                .unwrap_or(10usize * 1024 * 1024 * 1024),
            // How many upload streams may be in flight at once. Each stream
            // holds a task, a file handle and a connection, so the server
            // caps them instead of trusting every client to be polite.
            max_concurrent_uploads: std::env::var("MAX_CONCURRENT_UPLOADS")
                .ok()
                .and_then(|v| v.parse().ok())
                .filter(|v| *v > 0)
                .unwrap_or(8),
            // How long an unfinished upload session (and its staging file) is
            // kept so a client can resume after a crash or a server restart.
            upload_session_ttl_hours: parse_bounded(
                std::env::var("UPLOAD_SESSION_TTL_HOURS").ok(),
                24,
                24 * 7,
            ),
            audit_retention_days: parse_bounded(
                std::env::var("AUDIT_RETENTION_DAYS").ok(),
                90,
                3650,
            ),
            notification_retention_days: parse_bounded(
                std::env::var("NOTIFICATION_RETENTION_DAYS").ok(),
                90,
                3650,
            ),
            expired_session_retention_days: parse_bounded(
                std::env::var("EXPIRED_SESSION_RETENTION_DAYS").ok(),
                7,
                365,
            ),
            wal_checkpoint_threshold_mb: parse_bounded(
                std::env::var("WAL_CHECKPOINT_THRESHOLD_MB").ok(),
                64,
                4096,
            ) as u64,
            thumbnail_temp_dir,
            thumb_cache_ttl: Duration::from_secs(parse_bounded(
                std::env::var("THUMB_CACHE_TTL_SECONDS").ok(),
                600,
                24 * 60 * 60,
            )),
            storage_cache_ttl: Duration::from_secs(parse_bounded(
                std::env::var("STORAGE_CACHE_TTL_SECONDS").ok(),
                30,
                60 * 60,
            )),
            quota_cache_ttl: Duration::from_secs(parse_bounded(
                std::env::var("QUOTA_CACHE_TTL_SECONDS").ok(),
                5,
                5 * 60,
            )),
            idle_lock_ttl: Duration::from_secs(
                parse_bounded(std::env::var("IDLE_LOCK_TTL_MINUTES").ok(), 60, 24 * 60) * 60,
            ),
            thumbnail_scratch_ttl: Duration::from_secs(
                parse_bounded(
                    std::env::var("THUMBNAIL_SCRATCH_TTL_HOURS").ok(),
                    24,
                    7 * 24,
                ) * 3600,
            ),
            sync_tombstone_retention_days: parse_bounded(
                std::env::var("SYNC_TOMBSTONE_RETENTION_DAYS").ok(),
                90,
                3650,
            ),
            expired_share_retention_days: parse_bounded(
                std::env::var("EXPIRED_SHARE_RETENTION_DAYS").ok(),
                7,
                365,
            ),
            backup_snapshot_retention_days: parse_bounded(
                std::env::var("BACKUP_SNAPSHOT_RETENTION_DAYS").ok(),
                2,
                30,
            ),
            cors_origins: std::env::var("CORS_ORIGINS").unwrap_or_default(),
            rust_log: std::env::var("RUST_LOG")
                .unwrap_or_else(|_| "info,nexadrive_server=debug".into()),
            restic_repository: std::env::var("RESTIC_REPOSITORY").ok(),
            restic_password_file: std::env::var("RESTIC_PASSWORD_FILE").ok(),
            restic_bin: std::env::var("RESTIC_BIN").unwrap_or_else(|_| "restic".into()),

            console_bind_addr,
            console_dist_dir: PathBuf::from(
                std::env::var("CONSOLE_DIST_DIR").unwrap_or_else(|_| "../dashboard/dist".into()),
            ),
            console_session_ttl_hours: std::env::var("CONSOLE_SESSION_TTL_HOURS")
                .ok()
                .and_then(|v| v.parse().ok())
                .filter(|v| *v > 0 && *v <= 24 * 14)
                .unwrap_or(12),
            console_allow_restart: std::env::var("CONSOLE_ALLOW_RESTART")
                .map(|v| matches!(v.trim().to_ascii_lowercase().as_str(), "1" | "true" | "yes"))
                .unwrap_or(false),
            console_restart_helper: std::env::var("CONSOLE_RESTART_HELPER")
                .unwrap_or_else(|_| "/usr/local/libexec/nexadrive-restart".into()),
        }
    }

    /// Whether the local console should be started at all.
    pub(crate) fn console_enabled(&self) -> bool {
        !self.console_bind_addr.eq_ignore_ascii_case("off")
    }
}

/// True when `addr` is a `host:port` whose host is a loopback address.
///
/// Used as a hard startup gate: the console refuses to run on any other
/// interface so a misconfiguration can never publish the control plane.
pub(crate) fn is_loopback_bind(addr: &str) -> bool {
    let host = if let Some(rest) = addr.strip_prefix('[') {
        // IPv6 literal: [::1]:8090
        match rest.split_once(']') {
            Some((h, _)) => h,
            None => return false,
        }
    } else {
        match addr.rsplit_once(':') {
            Some((h, _)) => h,
            None => return false,
        }
    };
    matches!(host, "127.0.0.1" | "::1" | "localhost")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn loopback_binds_are_accepted() {
        assert!(is_loopback_bind("127.0.0.1:8090"));
        assert!(is_loopback_bind("127.0.0.1:0"));
        assert!(is_loopback_bind("[::1]:8090"));
        assert!(is_loopback_bind("localhost:8090"));
    }

    #[test]
    fn retention_and_threshold_knobs_keep_safe_defaults() {
        assert_eq!(parse_bounded(None::<String>, 90_i64, 3650), 90);
        assert_eq!(parse_bounded(Some("30".into()), 90_i64, 3650), 30);
        // Zero, negative, unparsable and absurd values must never silently
        // shorten the security log window or force a full VACUUM.
        assert_eq!(parse_bounded(Some("0".into()), 90_i64, 3650), 90);
        assert_eq!(parse_bounded(Some("-1".into()), 90_i64, 3650), 90);
        assert_eq!(parse_bounded(Some("99999".into()), 90_i64, 3650), 90);
        assert_eq!(parse_bounded(Some("nope".into()), 90_i64, 3650), 90);
        assert_eq!(parse_bounded(Some("128".into()), 64_i64, 4096), 128);
        assert_eq!(
            Duration::from_secs(parse_bounded(Some("120".into()), 600_u64, 86400)),
            Duration::from_secs(120)
        );
        assert_eq!(
            parse_bounded(Some("0".into()), 90_i64, 3650),
            90,
            "retention cannot be disabled by a typo"
        );
    }

    #[test]
    fn non_loopback_binds_are_rejected() {
        assert!(!is_loopback_bind("0.0.0.0:8090"));
        assert!(!is_loopback_bind("192.168.1.10:8090"));
        assert!(!is_loopback_bind("100.87.162.46:8090"));
        assert!(!is_loopback_bind("[::]:8090"));
        assert!(!is_loopback_bind("example.com:8090"));
        assert!(!is_loopback_bind("8090"));
    }

    #[test]
    fn thumbnail_scratch_defaults_beside_storage_root() {
        assert_eq!(
            default_thumbnail_temp_dir(&PathBuf::from("./storage")),
            PathBuf::from("./temp/thumbnails")
        );
        assert_eq!(
            default_thumbnail_temp_dir(&PathBuf::from("/opt/nexadrive/storage")),
            PathBuf::from("/opt/nexadrive/temp/thumbnails")
        );
    }
}
