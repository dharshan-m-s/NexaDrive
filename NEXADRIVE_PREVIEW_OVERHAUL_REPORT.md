# NexaDrive — Universal File Previews, Thumbnail Reliability & Progressive Loading Overhaul

## Root causes found

1. `_ensureThumb()` in `app/lib/ui/screens/files/files_screen.dart` added the
   entry path to `_loadingThumbs` before waiting for a request slot, then
   re-checked `_loadingThumbs.contains(entry.path)` after claiming the slot.
   The check always matched its own request, so the request released the slot
   and returned early: no thumbnail was ever fetched.
2. The server thumbnail endpoint only accepted image, video and PDF paths
   (`is_photo || is_video || is_pdf`), so Word/ODT/RTF/PPT/PPTX/ODP/XLS/XLSX/ODS
   files were rejected with "Preview is not available for this file type".
3. The Flutter side restricted preview priming to image, video and PDF
   (`_isPreviewable()`), so document-family files never even requested a
   server preview.
4. A manual grid-density picker dialog (`showNexaGridLayoutPicker`) and its
   menu entries still existed in Files and Photos, contradicting the
   pinch-to-density requirement.

## Files modified

- `app/lib/ui/screens/files/files_screen.dart`
  - `_ensureThumb()` request lifecycle fixed: the request that owns the
    loading marker is no longer rejected by it; slot release happens on every
    exit path; stale (folder-changed) requests are dropped and release the
    slot; loading markers are cleared by the owning request only.
  - `_isPreviewable()` expanded to include `Category.document`
    (Word, ODT, RTF, PPT, PPTX, ODP and the common spreadsheets).
  - Manual grid-density picker removed (`_showGridLayoutPicker`,
    `_FileHeaderAction.layout`, the "Grid layout" menu entry, and the now
    unused `onLayout` plumbing).
- `app/lib/ui/screens/photos/photos_screen.dart`
  - `_showGridDensityPicker()`, the `layout` menu action and its menu entry
    removed.
- `app/lib/ui/widgets/nexa_grid_layout.dart` (new)
  - `NexaGridLayout` vocabulary moved here (clamp, label, columnsFor) so the
    pinch path keeps one shared code path.
- `app/lib/ui/widgets/nexa_layout_picker.dart` (deleted) and
  `app/test/nexa_layout_picker_test.dart` (deleted).
- `app/lib/ui/widgets/nexa_components.dart` — export now points at
  `nexa_grid_layout.dart`.
- `server/src/paths.rs` — added `is_office_doc`, `is_presentation`,
  `is_office_sheet`, and `is_office`.
- `server/src/handlers/download.rs`
  - thumbnail endpoint now accepts office files and dispatches them to a new
    LibreOffice pipeline.
  - new `office_thumbnail()` and `convert_office_to_pdf()`: fixed argv, no
    shell, isolated temp dir (HOME/TMPDIR), hard timeout, kill-on-drop,
    cleanup of the conversion dir; the converted PDF is rendered by the
    existing pdftoppm first-page pipeline.
  - new test `office_thumbnail_renders_first_page`.

## New preview formats supported (server)

- Documents: DOC, DOCX, ODT, RTF.
- Presentations: PPT, PPTX, ODP.
- Spreadsheets: XLS, XLSX, ODS (first sheet as a PDF page).
Previously supported and unchanged: JPEG/JPG/PNG/WebP/GIF/BMP/TIFF/HEIC/HEIF/AVIF
and RAW camera formats (in-process decode or ImageMagick fallback), MP4/MKV/MOV/AVI/WebM/M4V/3GP
(ffmpeg frame), PDF (pdftoppm first page).

## Required server dependencies

- `libreoffice` (headless mode) for DOC/DOCX/ODT/RTF/PPT/PPTX/ODP/XLS/XLSX/ODS.
- `pdftoppm` for PDF and for the first page of converted office files.
- `ffmpeg` for video frame extraction.
- ImageMagick `convert`/`magick` as the external scale-down fallback for
  images beyond the in-process decoder limits.
Missing optional tools yield `UnsupportedMedia` (HTTP 415) and the app falls
back to the format glyph; they do not break the Files screen.

## Tests executed and results

- `cargo test` (server): 99 passed, 0 failed. Includes the new
  `paths::tests::office_preview_type_detection` and
  `handlers::download::tests::office_thumbnail_renders_first_page`
  (the latter runs for real because LibreOffice and pdftoppm are installed;
  it skips when they are absent).
- Flutter tests could not be run: no Flutter SDK is installed in this
  environment. Dart-level changes were reviewed manually.

## Formats that remain unsupported (and why)

- Audio (MP3, AAC, M4A, WAV, FLAC, OGG, OPUS): no server-side artwork
  extraction or audio-to-image pipeline is implemented.
- Archives (ZIP, RAR, 7Z, TAR, GZ): no safe metadata-only preview renderer.
- EPUB, APK, fonts, 3D/CAD: no generators.
- CSV/TSV: LibreOffice does not convert them to PDF, so they stay unsupported
  (glyph fallback). (XLS/XLSX/ODS are supported.)
- Unknown extensions: glyph/extension fallback.

## Remaining limitations

- Progressive (cursor-based) file listing is not implemented; the Files and
  Photos screens still request the whole folder in one response.
- Progressive thumbnail delivery beyond the existing lazy priming,
  deduplication and bounded concurrency already in place.
- Audio artwork, archive, EPUB, APK, font and CAD previews were not added.
- Flutter widget/unit tests for the `_ensureThumb()` lifecycle, pinch
  density, and the new preview categories could not be executed here
  (no Flutter SDK). The existing Rust suite passes.
- The manual density picker was removed entirely; density is changed only
  by pinching the grid (or by restoring the persisted preference).
