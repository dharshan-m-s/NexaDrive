-- Identity of the file the cached checksum was computed from.
--
-- Size and modification time alone cannot prove that a file's contents are
-- unchanged: a writer can rewrite bytes and restore the timestamp. The inode
-- and change time (ctime) of a file change on every content update and cannot
-- be set back from user space, so a cached checksum is reused only when both
-- still match. NULL means "not recorded", which forces a rehash.
ALTER TABLE sync_file_fingerprints ADD COLUMN content_identity TEXT;

-- When the checksum was last computed (or confirmed) by a scan. A checksum is
-- reused only when it was taken comfortably after the file's change time, so
-- a same-tick rewrite can never hide behind a cached value.
ALTER TABLE sync_file_fingerprints ADD COLUMN verified_at TIMESTAMPTZ;

-- The checksum the client expects the finished file to have. Persisted so an
-- interrupted upload can never be mistaken for a completed one.
ALTER TABLE upload_jobs ADD COLUMN expected_checksum TEXT;

-- Set only after the final destination has been verified (size and checksum)
-- against the upload that produced it.
ALTER TABLE upload_jobs ADD COLUMN finalized_at TIMESTAMPTZ;
