# NexaDrive Sync Performance Overhaul Report

## Files changed

- `app/android/app/src/main/kotlin/io/nexadrive/app/FolderPickerBridge.kt`
  - `Entry` gains `id` (document id) and `lastModified`.
  - The folder query now also reads `DocumentsContract.Document.COLUMN_LAST_MODIFIED`.
  - Removed the fallback that opened a file descriptor to learn its size.
- `app/android/app/src/main/kotlin/io/nexadrive/app/MainActivity.kt`
  - `listFolder` now maps `id` and `lastModified` into the payload.
- `app/lib/services/android_folder_backup.dart`
  - New `_FolderFile` plan type and `_hashFileForPipeline` / `_hashFilesBounded`
    (wave size 2) helpers.
  - `_syncOneFolder` rewritten as phases: parse metadata, metadata-assisted
    fingerprint decision, bounded hashing, classification, batched enqueue,
    then wait for all uploads.
  - Fingerprint records now store `id`, `lastModified`, `size`,
    `remotePath`, `sha256`, and pending upload identity fields.
  - `sync()` and `_syncOneFolder` accept `forceHash`.
- `app/lib/services/sync_service.dart`
  - `sync()` and `_scanLocal` accept `forceHash`; when set, every local file
    is rehashed even if metadata matches.
- `app/lib/ui/screens/files/files_screen.dart`
  - Preview priming for `Category.document` is limited to `doc` and `docx`.
- `server/src/paths.rs`
  - `is_office_doc` now matches only `doc` and `docx`.
  - `is_presentation` and `is_office_sheet` removed.
  - `is_office` is now only the DOC/DOCX set.

## Root causes

1. The Android backup loop hashed every file on every sync, even when the
   file had not changed.
2. The native folder scan did not return the document id or
   last-modified timestamp, so no metadata could be used for reuse.
3. Files with an unknown size were probed by opening a file descriptor during
   the metadata scan.
4. The backup loop waited for each upload to finish before moving to the
   next file, so uploads were serialized even though the UploadManager has
   its own bounded worker pool.
5. The server and the Files screen treated ODT, RTF, PPT, XLS and ODS as
   preview-supported, but they are not in the required preview set.

## Preview formats

Supported previews: images (JPEG, PNG, WebP, GIF, BMP and other supported
image formats), videos (frame thumbnail), PDF (first page), DOC and DOCX
(first page via LibreOffice).

Not supported (type-specific icon only, no conversion attempt): APK, ZIP
and other archives, fonts, executables, 3D/CAD files, spreadsheets
(XLS/XLSX/ODS/CSV/TSV), presentations (PPT/PPTX/ODP), ODT, RTF, EPUB.

Audio has no artwork extraction in this codebase; audio files keep the
clean audio icon fallback.

## Fingerprint cache decision process (Android)

A saved record is reused only when all of these hold:
- a saved `sha256` exists,
- the document identity (`id`) is present and unchanged,
- the size matches,
- the last-modified timestamp is present and unchanged.

Otherwise the file is rehashed. If the recomputed hash equals the saved
hash and the size matches, only the metadata record is refreshed and no
upload happens. If the hash differs, the file becomes an upload candidate.

A file with a missing id or missing last-modified timestamp is always
rehashed. A changed id is treated as changed content and the file is
rehashed. SHA-256 stays the authoritative content fingerprint.

The successful `sha256` is only written after the upload is verified
(server `checksum_sha256` and destination path). While an upload is
pending, the stored `sha256` stays null.

## Bounded processing

- Hash operations run in waves of at most 2 concurrent hash operations.
- Upload concurrency stays with the existing UploadManager (3).
- Upload candidates are all enqueued before waiting for any completion.
- State is saved in batches: once before enqueue (crash recovery keeps the
  pending upload identity), once after the uploads settle.

## Force verification

`AndroidFolderBackup.sync({forceHash: true})` and
`SyncManager.sync({forceHash: true})` recalculate SHA-256 for every file,
even when metadata matches. This is an explicit recovery option and is not
run automatically.

## Tests executed

- `cargo test` (server): 99 passed, 0 failed. This includes the updated
  `paths::tests::office_preview_type_detection` and the existing
  `office_thumbnail_renders_first_page`.
- Flutter tests could not be run: no Dart/Flutter SDK is available in this
  environment. Dart files were checked by structural review only.

## Remaining limitations

- Metadata alone cannot prove content equality; files with missing id or
  missing last-modified timestamp are always rehashed.
- Audio album artwork extraction is not implemented.
- Server batch metadata endpoints for sync were not added.
- No 1,000-file benchmark was measured in this environment.

## Fixes in this pass

### Real hash concurrency limit

`hashFilesInWaves` in `app/lib/services/android_folder_backup.dart` now
takes lazy task factories instead of already-started futures. A task
starts only when its wave begins, so at most `maxConcurrentHash` (2)
hash operations are ever in flight. Results keep input order, and a
failing task does not block the other tasks in its wave.

`app/test/hash_files_in_waves_test.dart` covers the concurrency limit
and the failed-task case.

### forceHash with an in-flight sync

`SyncManager.sync` now tracks whether the in-flight run is a
force-hash run. A force-hash request never joins a normal run; it
chains after it. Multiple force-hash requests join the same
force-hash run.

### Unreliable timestamps

A last-modified value of zero or null is treated as unreliable, so
the file is rehashed instead of reusing a saved fingerprint.

### Office thumbnail cleanup order

`office_thumbnail` now keeps the conversion directory alive for
the whole render and removes it only after the first-page render
finished. Cleanup happens on success and on error paths.

### UploadManager queue persistence

Investigated: each `enqueue` performs one small journal append, and
the UploadManager already has batched paths (`enqueueAll`,
`_persistAll`). For a 1,000-file folder the journal appends are far
smaller than the uploads themselves, so the per-file enqueue loop
was retained rather than replacing it with a new batch API.

## Tests executed

- `cargo test` (server): 99 passed, 0 failed.
- Flutter tests could not be run: no Dart/Flutter SDK is available in
  this environment.

## Review findings that needed no code change

### Image thumbnail pipeline (server and Flutter)

- In-process decode already has hard limits: max source dimension 16384,
  max source pixels ~67M, max decode buffer 256 MB.
- EXIF orientation is applied before the thumbnail is cut.
- `img.thumbnail(max, max)` preserves aspect ratio and bounds the output.
- The ImageMagick fallback uses fixed argv (no shell), a stdout cap,
  the same tool timeout and kill-on-drop.
- The Flutter image pipeline fetches server-generated thumbnails with a
  max edge and caches them by rendition key; it never decodes the
  original for a grid thumbnail.

### Remaining limitations

- A file that changes between hashing and uploading is caught by the
  server checksum verification, which fails the upload; it is not
  recorded as successfully backed up.
- Metadata alone cannot prove content equality; files with missing id
  or missing last-modified timestamp are always rehashed.
- Audio album artwork extraction is not implemented.
- Server batch metadata endpoints for sync were not added.
- No 1,000-file benchmark was measured in this environment.

## Second pass fixes

- Destination matching: reuse and unchanged classification now also
  require the saved `remotePath` to equal the file's remote path.
  Pending-upload identity reuse requires the same destination.
- Thumbnail cache key now includes the file size and the
  nanosecond-resolution modification time (seconds are still
  included), so a file replaced within the same second gets a new
  cache entry.
- `hashFilesInWaves` rejects `maxConcurrent <= 0` with an
  `ArgumentError` and converts synchronous task-factory throws into
  an individual failed task (null) without aborting the wave.
- New Dart tests: `hash_files_in_waves_test.dart` (validation,
  concurrency limits, order, failure isolation, sync throw) and
  `android_folder_backup_fingerprint_test.dart` (destination
  matching, content mismatch, pending upload to a changed
  destination).

## CI fix-up

- Removed a duplicate `var uploaded = 0;` declaration in
  `AndroidFolderBackup._syncOneFolder` (the same declaration at the top
  of the function was kept).
- Made the upload enqueue and phase-6 error paths null-safe when a
  state record for a file is missing, by coalescing to an empty map
  before `Map<String, dynamic>.from(...)`.
- Ran the Dart formatter over the touched Dart files
  (`android_folder_backup.dart`, `sync_service.dart`,
  `hash_files_in_waves_test.dart`, `android_folder_backup_fingerprint_test.dart`).
- Removed the unnecessary `dart:async` import from
  `hash_files_in_waves_test.dart` and replaced the invalid
  top-level `syncThrowingFactory` function declaration with an inline
  closure in the factories list.
- Updated `server/Cargo.lock`: `url` 2.5.8 -> 2.5.9 and
  `form_urlencoded` 1.2.2 -> 1.2.3 (dependency audit).
