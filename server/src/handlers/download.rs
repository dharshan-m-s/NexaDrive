use axum::{
    body::{Body, Bytes},
    extract::{Query, State},
    http::{HeaderMap, HeaderValue, StatusCode, header},
    response::{IntoResponse, Response},
};
use image::{ImageDecoder, ImageReader, Limits, codecs::jpeg::JpegEncoder};
use std::{
    io::Cursor,
    path::{Path, PathBuf},
    process::{ExitStatus, Stdio},
    sync::Arc,
    time::{Duration, Instant, SystemTime},
};
use tokio::{
    fs,
    io::{AsyncRead, AsyncReadExt, AsyncSeekExt},
    process::Command,
    time::timeout,
};
use tokio_util::io::ReaderStream;
use uuid::Uuid;

use crate::{
    error::AppError,
    handlers::admin::audit,
    models::{PathQuery, ThumbQuery},
    paths::{
        content_disposition, is_office, is_pdf, is_photo, is_video, mime_for_file,
        mime_is_safe_inline, parse_byte_range, safe_relative_path, user_root,
    },
    state::{AppState, CachedThumb},
};

pub(crate) async fn download_file(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Query(query): Query<PathQuery>,
    headers: HeaderMap,
) -> Result<Response, AppError> {
    let relative = safe_relative_path(query.path.as_deref().unwrap_or(""))?;
    let absolute = user_root(&state, user_id).join(&relative);
    let file = fs::File::open(&absolute)
        .await
        .map_err(|_| AppError::NotFound)?;
    let metadata = file.metadata().await?;
    if !metadata.is_file() {
        return Err(AppError::BadRequest("Not a file".into()));
    }
    let name = relative
        .file_name()
        .unwrap_or_default()
        .to_string_lossy()
        .replace('"', "'")
        .replace(['\r', '\n'], "_");
    audit(
        &state.db,
        user_id,
        "download",
        Some(&relative.to_string_lossy()),
    )
    .await?;
    let requested_range = headers
        .get(header::RANGE)
        .and_then(|v| v.to_str().ok())
        .map(str::to_string);
    Ok(file_response(file, &metadata, &name, requested_range.as_deref()).await)
}

/// Builds the HTTP response for a stored file: real Content-Type, correct
/// disposition (inline for safe media so players can stream, attachment
/// otherwise), and single-range support so video/audio seeking works. The
/// body always streams from disk — nothing is buffered whole.
pub(crate) async fn file_response(
    file: fs::File,
    metadata: &std::fs::Metadata,
    name: &str,
    range_header: Option<&str>,
) -> Response {
    let size = metadata.len();
    let mime = mime_for_file(Path::new(name));
    let disposition = content_disposition(name, mime_is_safe_inline(mime));

    let mut headers = HeaderMap::new();
    headers.insert(
        header::CONTENT_TYPE,
        HeaderValue::from_str(mime).unwrap_or(HeaderValue::from_static("application/octet-stream")),
    );
    headers.insert(header::ACCEPT_RANGES, HeaderValue::from_static("bytes"));
    headers.insert(
        header::CONTENT_DISPOSITION,
        HeaderValue::from_str(&disposition).unwrap_or(HeaderValue::from_static("attachment")),
    );

    match range_header.map(|h| parse_byte_range(Some(h), size)) {
        Some(Ok(Some(range))) => {
            headers.insert(
                header::CONTENT_RANGE,
                HeaderValue::from_str(&format!("bytes {}-{}/{}", range.start, range.end, size))
                    .unwrap_or(HeaderValue::from_static("bytes */*")),
            );
            let length = range.end - range.start + 1;
            headers.insert(
                header::CONTENT_LENGTH,
                HeaderValue::from_str(&length.to_string()).unwrap_or(HeaderValue::from_static("0")),
            );
            let mut file = file;
            if file
                .seek(std::io::SeekFrom::Start(range.start))
                .await
                .is_err()
            {
                return AppError::Io(std::io::Error::other("seek failed")).into_response();
            }
            let stream = async_stream_range(file, range.start, length);
            (
                StatusCode::PARTIAL_CONTENT,
                headers,
                Body::from_stream(stream),
            )
                .into_response()
        }
        Some(Err(())) => {
            // Unsatisfiable or unsupported range: 416 with the full extent.
            headers.remove(header::CONTENT_DISPOSITION);
            headers.insert(
                header::CONTENT_RANGE,
                HeaderValue::from_str(&format!("bytes */{}", size))
                    .unwrap_or(HeaderValue::from_static("bytes */*")),
            );
            (StatusCode::RANGE_NOT_SATISFIABLE, headers).into_response()
        }
        _ => {
            headers.insert(
                header::CONTENT_LENGTH,
                HeaderValue::from_str(&size.to_string()).unwrap_or(HeaderValue::from_static("0")),
            );
            (headers, Body::from_stream(ReaderStream::new(file))).into_response()
        }
    }
}

/// Streams [start, start+length) from an open file with a bounded chunk size.
fn async_stream_range(
    file: fs::File,
    start: u64,
    length: u64,
) -> impl futures_util::Stream<Item = Result<Vec<u8>, std::io::Error>> {
    const CHUNK: u64 = 256 * 1024;
    futures_util::stream::unfold(
        (file, start, length),
        |(mut file, pos, remaining)| async move {
            if remaining == 0 {
                return None;
            }
            let want = remaining.min(CHUNK) as usize;
            let mut buf = vec![0u8; want];
            match file.read_exact(&mut buf).await {
                Ok(n) => {
                    let got = n as u64;
                    let next_pos = pos + got;
                    let next_remaining = remaining.saturating_sub(got);
                    buf.truncate(n);
                    Some((Ok(buf), (file, next_pos, next_remaining)))
                }
                Err(e) => Some((Err(e), (file, pos, 0))),
            }
        },
    )
}

const THUMB_CACHE_MAX_ENTRIES: usize = 1024;
/// A 2048 px preview is a few hundred KB, so the entry ceiling alone could
/// pin hundreds of megabytes. The byte budget keeps the cache useful on a
/// small server.
const THUMB_CACHE_MAX_BYTES: usize = 128 * 1024 * 1024;
/// External preview generators are optional. A slow or hostile file must never
/// pin a request, so they run under a hard timeout and kill-on-drop.
const THUMB_TOOL_TIMEOUT: Duration = Duration::from_secs(20);
const THUMB_TOOL_MAX_STDOUT: usize = 8 * 1024 * 1024;
/// Decoders are given real limits. A hostile image must not be able to claim
/// gigapixel dimensions and allocate until the process dies.
const THUMB_MAX_SOURCE_DIMENSION: u32 = 16384;
// ~67M pixels: the largest RGB buffer this budget can hold
// (67,108,864 * 3 bytes <= THUMB_MAX_DECODE_BYTES).
const THUMB_MAX_SOURCE_PIXELS: u64 = 67_108_864;
const THUMB_MAX_DECODE_BYTES: u64 = 256 * 1024 * 1024;
fn thumbnail_limits() -> Limits {
    let mut limits = Limits::default();
    limits.max_image_width = Some(THUMB_MAX_SOURCE_DIMENSION);
    limits.max_image_height = Some(THUMB_MAX_SOURCE_DIMENSION);
    limits.max_alloc = Some(THUMB_MAX_DECODE_BYTES);
    limits
}

fn check_decoded_size(img: &image::DynamicImage) -> Result<(), AppError> {
    check_decoded_dimensions(img.width(), img.height())
}

fn check_decoded_dimensions(width: u32, height: u32) -> Result<(), AppError> {
    if width > THUMB_MAX_SOURCE_DIMENSION
        || height > THUMB_MAX_SOURCE_DIMENSION
        || u64::from(width).saturating_mul(u64::from(height)) > THUMB_MAX_SOURCE_PIXELS
    {
        return Err(AppError::UnsupportedMedia);
    }
    Ok(())
}

/// Deletes abandoned PDF-render directories under the server-owned temp root.
/// Only the known prefix is touched; user storage is never scanned here.
pub(crate) async fn cleanup_stale_thumbnail_dirs(
    root: &Path,
    max_age: Duration,
) -> Result<(), AppError> {
    let mut entries = match fs::read_dir(root).await {
        Ok(entries) => entries,
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(AppError::Io(error)),
    };
    while let Some(entry) = entries.next_entry().await? {
        let name = entry.file_name().to_string_lossy().to_string();
        if !name.starts_with("nexadrive-thumb-") || !entry.file_type().await?.is_dir() {
            continue;
        }
        let stale = entry
            .metadata()
            .await
            .ok()
            .and_then(|m| m.modified().ok())
            .and_then(|m| m.elapsed().ok())
            .is_some_and(|age| age > max_age);
        if stale {
            let _ = fs::remove_dir_all(entry.path()).await;
        }
    }
    Ok(())
}

/// Builds the thumbnail cache key. The key includes the absolute path, the
/// modification time (seconds and nanoseconds when available), the file
/// size, the requested max edge and the generator identity. A file replaced
/// within the same second therefore gets a new key.
fn thumbnail_cache_key(
    absolute: &Path,
    modified: Option<SystemTime>,
    size: u64,
    max: u32,
    generator: &str,
) -> String {
    let modified_secs = modified
        .and_then(|m| m.duration_since(SystemTime::UNIX_EPOCH).ok())
        .map(|d| d.as_secs())
        .unwrap_or(0);
    let modified_nanos = modified
        .and_then(|m| m.duration_since(SystemTime::UNIX_EPOCH).ok())
        .map(|d| d.as_nanos())
        .unwrap_or(0);
    format!(
        "{}:{}:{}:{}:{}:{}",
        absolute.to_string_lossy(),
        modified_secs,
        modified_nanos,
        size,
        max,
        generator
    )
}

/// Serves a small JPEG thumbnail, generated server-side and kept in a bounded
/// in-memory cache. Images are decoded in-process; video and PDF previews use
/// optional system tools (`ffmpeg` / `pdftoppm`) and degrade to 415 when those
/// tools are unavailable. Clients keep full-resolution originals off the wire.
pub(crate) async fn thumbnail(
    State(state): State<AppState>,
    axum::extract::Extension(user_id): axum::extract::Extension<Uuid>,
    Query(query): Query<ThumbQuery>,
) -> Result<Response, AppError> {
    let relative = safe_relative_path(query.path.as_deref().unwrap_or(""))?;
    if relative.as_os_str().is_empty() {
        return Err(AppError::BadRequest("path is required".into()));
    }
    let absolute = user_root(&state, user_id).join(&relative);
    let file = fs::File::open(&absolute)
        .await
        .map_err(|_| AppError::NotFound)?;
    let metadata = file.metadata().await?;
    if !metadata.is_file() {
        return Err(AppError::BadRequest("Not a file".into()));
    }
    let photo = is_photo(&absolute);
    let video = is_video(&absolute);
    let pdf = is_pdf(&absolute);
    let office = is_office(&absolute);
    if !(photo || video || pdf || office) {
        return Err(AppError::BadRequest(
            "Preview is not available for this file type".into(),
        ));
    }
    // 512 is the grid size. The photo viewer asks for a larger, still bounded
    // preview (2048) instead of downloading and decoding the full original.
    let max = query.max.unwrap_or(512).clamp(32, 2048);
    // Nanosecond resolution is included so a file replaced within the
    // same second (for example a different-sized version) gets a new
    // cache key.
    let modified = metadata.modified().ok();
    // The generator is part of the cache key so switching tools or adding
    // video/PDF support cannot serve a stale preview for the same path.
    let generator = if photo {
        "image"
    } else if video {
        "video-ffmpeg"
    } else if pdf {
        "pdf-pdftoppm"
    } else {
        "office-libreoffice"
    };
    let key = thumbnail_cache_key(&absolute, modified, metadata.len(), max, generator);
    let ttl = state.config.thumb_cache_ttl;

    let cached = {
        let mut guard = state.thumb_cache.lock().map_err(|_| AppError::Internal)?;
        match guard.get(&key) {
            Some(hit) if hit.generated.elapsed() < ttl => Some(hit.bytes.clone()),
            Some(_) => {
                guard.remove(&key);
                None
            }
            None => None,
        }
    };
    if let Some(bytes) = cached {
        return Ok(thumb_response(bytes));
    }

    // Identical misses (the grid and the viewer often request the same key at
    // once) share one generation instead of decoding the same file in parallel.
    let _singleflight = state.thumb_locks.lock(key.clone()).await?;
    let cached = {
        let mut guard = state.thumb_cache.lock().map_err(|_| AppError::Internal)?;
        match guard.get(&key) {
            Some(hit) if hit.generated.elapsed() < ttl => Some(hit.bytes.clone()),
            Some(_) => {
                guard.remove(&key);
                None
            }
            None => None,
        }
    };
    if let Some(bytes) = cached {
        return Ok(thumb_response(bytes));
    }

    let bytes = if photo {
        photo_thumbnail(&absolute, max).await?
    } else if video {
        video_thumbnail(&absolute.to_string_lossy(), max).await?
    } else if pdf {
        pdf_thumbnail(
            &state.config.thumbnail_temp_dir,
            &absolute.to_string_lossy(),
            max,
        )
        .await?
    } else {
        office_thumbnail(
            &state.config.thumbnail_temp_dir,
            &absolute.to_string_lossy(),
            max,
        )
        .await?
    };

    {
        let mut guard = state.thumb_cache.lock().map_err(|_| AppError::Internal)?;
        guard.insert(
            key,
            CachedThumb {
                generated: Instant::now(),
                bytes: bytes.clone(),
            },
        );
        if guard.len() > THUMB_CACHE_MAX_ENTRIES {
            let now = Instant::now();
            guard.retain(|_, cached| now.duration_since(cached.generated) < ttl);
            if guard.len() > THUMB_CACHE_MAX_ENTRIES {
                let mut oldest: Vec<(Instant, String)> = guard
                    .iter()
                    .map(|(key, cached)| (cached.generated, key.clone()))
                    .collect();
                oldest.sort_unstable_by_key(|(generated, _)| *generated);
                let excess = guard.len() - THUMB_CACHE_MAX_ENTRIES;
                for (_, key) in oldest.into_iter().take(excess) {
                    guard.remove(&key);
                }
            }
        }
        let mut total: usize = guard.values().map(|cached| cached.bytes.len()).sum();
        if total > THUMB_CACHE_MAX_BYTES {
            let mut oldest: Vec<(String, Instant)> = guard
                .iter()
                .map(|(key, cached)| (key.clone(), cached.generated))
                .collect();
            oldest.sort_by_key(|(_, generated)| *generated);
            for (key, _) in oldest {
                if total <= THUMB_CACHE_MAX_BYTES {
                    break;
                }
                if let Some(removed) = guard.remove(&key) {
                    total = total.saturating_sub(removed.bytes.len());
                }
            }
        }
    }
    Ok(thumb_response(bytes))
}

/// Produces a photo thumbnail, falling back to an external scale-down for
/// images the in-process decoder refuses (beyond the hard limits), so any
/// image still gets a bounded thumbnail.
async fn photo_thumbnail(path: &Path, max: u32) -> Result<Arc<[u8]>, AppError> {
    match photo_thumbnail_inprocess(path, max).await {
        Ok(bytes) => Ok(bytes),
        Err(AppError::UnsupportedMedia) => photo_thumbnail_scaled(path, max).await,
        Err(error) => Err(error),
    }
}

/// Decodes a photo with hard limits and encodes the preview off the async
/// runtime. Phone photos carry EXIF orientation, which must be applied before
/// the thumbnail is cut.
async fn photo_thumbnail_inprocess(path: &Path, max: u32) -> Result<Arc<[u8]>, AppError> {
    let path = path.to_path_buf();
    tokio::task::spawn_blocking(move || {
        let mut reader = ImageReader::open(&path).map_err(|_| AppError::UnsupportedMedia)?;
        reader.limits(thumbnail_limits());
        let mut decoder = reader
            .into_decoder()
            .map_err(|_| AppError::UnsupportedMedia)?;
        let orientation = decoder
            .orientation()
            .unwrap_or(image::metadata::Orientation::NoTransforms);
        let img =
            image::DynamicImage::from_decoder(decoder).map_err(|_| AppError::UnsupportedMedia)?;
        check_decoded_size(&img)?;
        encode_thumbnail(img, max, Some(orientation))
    })
    .await
    .map_err(|_| AppError::Internal)?
}

/// Scales a photo that exceeds the in-process decode limits down with an
/// external tool. The tool writes a bounded JPEG to stdout, so a huge source
/// costs a small thumbnail instead of a full decode of the original.
async fn photo_thumbnail_scaled(path: &Path, max: u32) -> Result<Arc<[u8]>, AppError> {
    let mut args: Vec<String> = Vec::new();
    args.push(path.to_string_lossy().into_owned());
    args.push("-resize".to_string());
    args.push(format!("{max}x{max}"));
    args.push("-quality".to_string());
    args.push("84".to_string());
    args.push("-format".to_string());
    args.push("jpeg".to_string());
    args.push("-".to_string());
    let refs: Vec<&str> = args.iter().map(|arg| arg.as_str()).collect();
    let (status, bytes) = run_preview_tool("convert", &refs).await?;
    if !status.success() {
        return Err(AppError::UnsupportedMedia);
    }
    Ok(Arc::from(bytes))
}

fn encode_thumbnail(
    mut img: image::DynamicImage,
    max: u32,
    orientation: Option<image::metadata::Orientation>,
) -> Result<Arc<[u8]>, AppError> {
    check_decoded_size(&img)?;
    if let Some(orientation) =
        orientation.filter(|orientation| *orientation != image::metadata::Orientation::NoTransforms)
    {
        img.apply_orientation(orientation);
    }
    let thumb = img.thumbnail(max, max);
    // Grid thumbnails are small enough that 84 is visually lossless; the
    // viewer's larger preview gets a higher quality so zooming does not show
    // JPEG blocking.
    let quality = if max > 1024 { 90 } else { 84 };
    let mut out = Cursor::new(Vec::new());
    thumb
        .write_with_encoder(JpegEncoder::new_with_quality(&mut out, quality))
        .map_err(|_| AppError::Internal)?;
    Ok(Arc::from(out.into_inner()))
}

/// Reads at most `max` bytes from a tool's stdout. Exceeding the cap is an
/// error; the child is killed on drop, so a runaway generator cannot leave a
/// process behind or force an unbounded allocation.
async fn read_capped<R: AsyncRead + Unpin>(reader: &mut R, max: usize) -> std::io::Result<Vec<u8>> {
    let mut bytes = Vec::new();
    let mut buf = [0u8; 16 * 1024];
    loop {
        let read = reader.read(&mut buf).await?;
        if read == 0 {
            return Ok(bytes);
        }
        if bytes.len().saturating_add(read) > max {
            return Err(std::io::Error::other(
                "preview tool output exceeded its cap",
            ));
        }
        bytes.extend_from_slice(&buf[..read]);
    }
}

/// Runs an optional preview generator with fixed argv (never a shell) and a
/// bounded stdout read. No unbounded `Command::output()` buffer is involved.
async fn run_preview_tool(
    program: &'static str,
    args: &[&str],
) -> Result<(ExitStatus, Vec<u8>), AppError> {
    let mut command = Command::new(program);
    command
        .args(args)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .stdout(Stdio::piped())
        .kill_on_drop(true);
    let mut child = command.spawn().map_err(|_| AppError::UnsupportedMedia)?;
    let mut stdout = child.stdout.take().ok_or(AppError::Internal)?;
    let bytes = timeout(
        THUMB_TOOL_TIMEOUT,
        read_capped(&mut stdout, THUMB_TOOL_MAX_STDOUT),
    )
    .await
    .map_err(|_| AppError::UnsupportedMedia)?
    .map_err(|_| AppError::UnsupportedMedia)?;
    let status = timeout(THUMB_TOOL_TIMEOUT, child.wait())
        .await
        .map_err(|_| AppError::UnsupportedMedia)?
        .map_err(|_| AppError::UnsupportedMedia)?;
    Ok((status, bytes))
}

/// Normalizes an external tool's first frame into the same bounded JPEG format
/// as in-process image previews, also off the async runtime.
async fn decode_thumbnail_frame(bytes: Vec<u8>, max: u32) -> Result<Arc<[u8]>, AppError> {
    if bytes.is_empty() || bytes.len() > THUMB_TOOL_MAX_STDOUT {
        return Err(AppError::UnsupportedMedia);
    }
    tokio::task::spawn_blocking(move || {
        let mut reader = ImageReader::new(Cursor::new(bytes))
            .with_guessed_format()
            .map_err(|_| AppError::UnsupportedMedia)?;
        reader.limits(thumbnail_limits());
        let mut decoder = reader
            .into_decoder()
            .map_err(|_| AppError::UnsupportedMedia)?;
        let orientation = decoder
            .orientation()
            .unwrap_or(image::metadata::Orientation::NoTransforms);
        let img =
            image::DynamicImage::from_decoder(decoder).map_err(|_| AppError::UnsupportedMedia)?;
        encode_thumbnail(img, max, Some(orientation))
    })
    .await
    .map_err(|_| AppError::Internal)?
}

/// ffmpeg writes a single MJPEG frame to stdout.
async fn video_thumbnail(path: &str, max: u32) -> Result<Arc<[u8]>, AppError> {
    let (status, stdout) = run_preview_tool(
        "ffmpeg",
        &[
            "-nostdin",
            "-hide_banner",
            "-loglevel",
            "error",
            "-i",
            path,
            "-frames:v",
            "1",
            "-an",
            "-sn",
            "-dn",
            "-f",
            "image2pipe",
            "-vcodec",
            "mjpeg",
            "pipe:1",
        ],
    )
    .await?;
    if !status.success() {
        return Err(AppError::UnsupportedMedia);
    }
    decode_thumbnail_frame(stdout, max).await
}

/// pdftoppm writes to files, not stdout, so render into a private temporary
/// directory and remove it on every path. The prefix is a fresh UUID and no
/// user-controlled string ever reaches an argv element or shell.
async fn pdf_thumbnail(temp_root: &Path, path: &str, max: u32) -> Result<Arc<[u8]>, AppError> {
    let dir: PathBuf = temp_root.join(format!("nexadrive-thumb-{}", Uuid::new_v4()));
    fs::create_dir(&dir)
        .await
        .map_err(|_| AppError::UnsupportedMedia)?;
    let prefix = dir.join("page");
    let prefix_arg = prefix.to_string_lossy().to_string();
    let max_arg = max.to_string();

    let result = async {
        let (status, _) = run_preview_tool(
            "pdftoppm",
            &[
                "-f",
                "1",
                "-l",
                "1",
                "-singlefile",
                "-scale-to",
                &max_arg,
                "-jpeg",
                path,
                &prefix_arg,
            ],
        )
        .await?;
        if !status.success() {
            return Err(AppError::UnsupportedMedia);
        }
        let bytes = fs::read(dir.join("page.jpg"))
            .await
            .map_err(|_| AppError::UnsupportedMedia)?;
        decode_thumbnail_frame(bytes, max).await
    }
    .await;

    let _ = fs::remove_dir_all(&dir).await;
    result
}

/// Converts a Word document (DOC, DOCX) to PDF with LibreOffice
/// headless, then renders the first page of that PDF. LibreOffice runs with a
/// fixed argv (never a shell), an isolated temp directory for HOME/TMPDIR,
/// a hard timeout and kill-on-drop.
async fn office_thumbnail(temp_root: &Path, path: &str, max: u32) -> Result<Arc<[u8]>, AppError> {
    // Isolated conversion directory; removed on every exit path.
    let convert_dir: PathBuf = temp_root.join(format!("nexadrive-thumb-{}", Uuid::new_v4()));
    fs::create_dir(&convert_dir)
        .await
        .map_err(|_| AppError::UnsupportedMedia)?;
    // The converted PDF must stay alive until the render has read it,
    // so the conversion directory is removed only after the render.
    let render = match convert_office_to_pdf(Path::new(path), &convert_dir).await {
        Ok(pdf_path) => {
            // The converted PDF is rendered by the same first-page
            // pipeline as native PDFs.
            pdf_thumbnail(temp_root, &pdf_path.to_string_lossy(), max).await
        }
        Err(error) => Err(error),
    };
    let _ = fs::remove_dir_all(&convert_dir).await;
    render
}

/// Runs `libreoffice --headless --convert-to pdf` on [file] into [out_dir]
/// and returns the produced PDF path.
async fn convert_office_to_pdf(file: &Path, out_dir: &Path) -> Result<PathBuf, AppError> {
    let mut command = Command::new("libreoffice");
    command
        .arg("--headless")
        .arg("--nologo")
        .arg("--convert-to")
        .arg("pdf")
        .arg("--outdir")
        .arg(out_dir)
        .arg("--")
        .arg(file)
        .stdin(Stdio::null())
        .stderr(Stdio::null())
        .stdout(Stdio::null())
        .env("HOME", out_dir)
        .env("TMPDIR", out_dir)
        .kill_on_drop(true);
    let mut child = command.spawn().map_err(|_| AppError::UnsupportedMedia)?;
    let status = timeout(THUMB_TOOL_TIMEOUT, child.wait())
        .await
        .map_err(|_| AppError::UnsupportedMedia)?
        .map_err(|_| AppError::UnsupportedMedia)?;
    if !status.success() {
        return Err(AppError::UnsupportedMedia);
    }
    let mut entries = match fs::read_dir(out_dir).await {
        Ok(entries) => entries,
        Err(_) => return Err(AppError::UnsupportedMedia),
    };
    while let Some(entry) = entries.next_entry().await? {
        if entry.file_name().to_string_lossy().ends_with(".pdf") {
            return Ok(entry.path());
        }
    }
    Err(AppError::UnsupportedMedia)
}

fn thumb_response(bytes: Arc<[u8]>) -> Response {
    let mut headers = HeaderMap::new();
    headers.insert(header::CONTENT_TYPE, HeaderValue::from_static("image/jpeg"));
    headers.insert(
        header::CONTENT_LENGTH,
        HeaderValue::from_str(&bytes.len().to_string()).unwrap(),
    );
    // security_headers replaces the global no-store with a private cache
    // policy when it sees this marker, and strips the marker itself.
    headers.insert(
        "x-nexadrive-cacheable",
        HeaderValue::from_static("thumbnail"),
    );
    // Share the cached allocation with the response instead of copying the
    // whole JPEG for every viewer.
    (headers, Body::from(Bytes::from_owner(bytes))).into_response()
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::{fs::File, time::SystemTime};

    #[test]
    fn decoded_images_are_bounded_before_encoding() {
        assert!(check_decoded_dimensions(THUMB_MAX_SOURCE_DIMENSION + 1, 1).is_err());
        assert!(check_decoded_dimensions(1, THUMB_MAX_SOURCE_DIMENSION + 1).is_err());
        // 5000x5000 = 25M pixels and 8000x6000 = 48M pixels are now allowed.
        assert!(check_decoded_dimensions(5000, 5000).is_ok());
        assert!(check_decoded_dimensions(8000, 6000).is_ok());
        // 9000x7500 = 67.5M pixels exceeds the pixel budget.
        assert!(check_decoded_dimensions(9000, 7500).is_err());
        let fine = image::DynamicImage::new_rgb8(2048, 2048);
        assert!(check_decoded_size(&fine).is_ok());
    }

    #[tokio::test]
    async fn stale_thumbnail_scratch_dirs_are_removed() {
        let root = std::env::temp_dir().join(format!("nexadrive-thumb-root-{}", Uuid::new_v4()));
        fs::create_dir_all(&root).await.unwrap();
        let stale = root.join(format!("nexadrive-thumb-{}", Uuid::new_v4()));
        let fresh = root.join(format!("nexadrive-thumb-{}", Uuid::new_v4()));
        fs::create_dir_all(&stale).await.unwrap();
        fs::create_dir_all(&fresh).await.unwrap();
        let ttl = Duration::from_secs(24 * 60 * 60);
        let times = std::fs::FileTimes::new().set_modified(SystemTime::now() - ttl * 2);
        File::open(&stale).unwrap().set_times(times).unwrap();

        cleanup_stale_thumbnail_dirs(&root, ttl).await.unwrap();
        assert!(!stale.exists());
        assert!(fresh.exists());
        let _ = fs::remove_dir_all(&root).await;
    }

    #[test]
    fn thumbnail_cache_key_includes_size_and_subsecond_mtime() {
        let path = std::env::temp_dir().join("nexadrive-thumb-key-test");
        let base = SystemTime::now();
        let key1 = thumbnail_cache_key(&path, Some(base), 4, 512, "image");
        let key1b = thumbnail_cache_key(&path, Some(base), 4, 512, "image");
        assert_eq!(key1, key1b);
        // A different-sized version of the same file keeps the mtime but
        // must get a different key.
        let key2 = thumbnail_cache_key(&path, Some(base), 5, 512, "image");
        assert_ne!(key1, key2);
        // A newer mtime within the same second must also get a new key.
        let later = base + std::time::Duration::from_nanos(700_000_000);
        let key3 = thumbnail_cache_key(&path, Some(later), 4, 512, "image");
        assert_ne!(key1, key3);
    }

    fn optional_tool_exists(name: &str) -> bool {
        std::process::Command::new(name)
            .arg("--version")
            .output()
            .map(|output| output.status.success())
            .unwrap_or(false)
    }

    #[tokio::test]
    async fn office_thumbnail_renders_first_page() {
        if !optional_tool_exists("libreoffice") || !optional_tool_exists("pdftoppm") {
            // Optional preview tools are absent in this environment.
            return;
        }
        let root = std::env::temp_dir().join(format!("nexadrive-office-test-{}", Uuid::new_v4()));
        std::fs::create_dir_all(&root).unwrap();
        let txt = root.join("note.txt");
        std::fs::write(&txt, "Hello from NexaDrive").unwrap();
        let converted = std::process::Command::new("libreoffice")
            .args(["--headless", "--nologo", "--convert-to", "odt", "--outdir"])
            .arg(&root)
            .arg("--")
            .arg(&txt)
            .output()
            .unwrap();
        assert!(converted.status.success(), "libreoffice failed");
        let odt = root.join("note.odt");
        assert!(odt.exists());
        let result = office_thumbnail(&root, &odt.to_string_lossy(), 512).await;
        let _ = std::fs::remove_dir_all(&root);
        let bytes = result.expect("office thumbnail should render");
        assert!(!bytes.is_empty());
        // The rendered preview is encoded as JPEG.
        assert_eq!(&bytes[0..2], &[0xFF, 0xD8]);
    }
}
