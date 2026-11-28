-- Additive maintenance migration. Existing migration files are immutable; all
-- new indexes and the duplicate-index cleanup live here.

-- Audit queries page by created_at DESC, filter by action/outcome, and prune by
-- age. The old (user_id, created_at) index cannot serve any of those well.
CREATE INDEX IF NOT EXISTS audit_logs_created_at_idx
    ON audit_logs (created_at DESC);
CREATE INDEX IF NOT EXISTS audit_logs_action_created_idx
    ON audit_logs (action, created_at DESC);
CREATE INDEX IF NOT EXISTS audit_logs_outcome_created_idx
    ON audit_logs (outcome, created_at DESC);

-- Incremental sync already has (user_id, updated_at) and (user_id,
-- deleted_at) indexes from 0001, so it needs no new index here.

-- Periodic pruning of expired sessions and notifications.
CREATE INDEX IF NOT EXISTS sessions_expires_at_idx ON sessions (expires_at);
CREATE INDEX IF NOT EXISTS console_sessions_expires_at_idx ON console_sessions (expires_at);
CREATE INDEX IF NOT EXISTS notifications_created_at_idx ON notifications (created_at);
CREATE INDEX IF NOT EXISTS shares_expires_at_idx ON shares (expires_at) WHERE expires_at IS NOT NULL;
CREATE INDEX IF NOT EXISTS sync_tombstones_deleted_idx ON sync_tombstones (deleted_at);

-- 0001 created two identical upload-job indexes. SQLite supports DROP INDEX
-- IF EXISTS, so remove the redundant one without touching the original file.
DROP INDEX IF EXISTS upload_jobs_resume_idx;
