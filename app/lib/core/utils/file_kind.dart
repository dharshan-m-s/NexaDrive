import 'package:flutter/material.dart';

import '../design/app_colors.dart';

/// File-type detection and the shared visual identity for NexaDrive icons.
///
/// Screens never invent folder or file artwork. They ask [FileKind] for the
/// category/format and render it through [NexaFileGlyph], so a PDF looks the
/// same in list, grid, search, shared and dashboard views.
enum Category {
  folder,
  image,
  video,
  audio,
  pdf,
  document,
  archive,
  text,
  unknown
}

/// A finer-grained format used only for icon identity and labels.
enum FileFormat {
  folder,
  image,
  video,
  audio,
  pdf,
  word,
  sheet,
  slides,
  text,
  code,
  archive,
  unknown
}

abstract final class FileKind {
  static const Set<String> _images = {
    'jpg',
    'jpeg',
    'png',
    'gif',
    'webp',
    'bmp',
    'heic',
    'heif',
    'tif',
    'tiff',
    'svg',
    'avif',
    'raw',
    'cr2',
    'cr3',
    'dng',
    'nef',
    'arw'
  };
  static const Set<String> _video = {
    'mp4',
    'mov',
    'mkv',
    'webm',
    'avi',
    'm4v',
    '3gp'
  };
  static const Set<String> _audio = {
    'mp3',
    'aac',
    'm4a',
    'wav',
    'flac',
    'ogg',
    'opus',
    'aiff',
    'midi',
    'wma'
  };
  static const Set<String> _doc = {
    'doc',
    'docx',
    'odt',
    'rtf',
    'pages',
    'epub'
  };
  static const Set<String> _sheet = {'xls', 'xlsx', 'ods', 'csv', 'tsv'};
  static const Set<String> _slides = {'ppt', 'pptx', 'odp', 'key'};
  static const Set<String> _text = {
    'txt',
    'md',
    'markdown',
    'log',
    'nfo',
    'ini',
    'cfg',
    'conf',
    'toml',
  };
  static const Set<String> _code = {
    'json',
    'xml',
    'yaml',
    'yml',
    'html',
    'htm',
    'css',
    'js',
    'jsx',
    'ts',
    'tsx',
    'dart',
    'rs',
    'py',
    'rb',
    'go',
    'java',
    'c',
    'h',
    'cpp',
    'hpp',
    'sh',
    'sql',
    'kt',
    'swift',
  };
  static const Set<String> _archive = {
    'zip',
    'tar',
    'gz',
    'tgz',
    '7z',
    'rar',
    'bz2',
    'xz',
    'zst',
    'iso'
  };

  /// Returns the lowercase extension without the leading dot.
  static String ext(String filename) {
    final i = filename.lastIndexOf('.');
    if (i < 0 || i == filename.length - 1) return '';
    return filename.substring(i + 1).toLowerCase();
  }

  /// Accurate MIME types for every known extension. Unknown or
  /// unregistered extensions fall back to 'application/octet-stream'.
  static const Map<String, String> _mimeByExtension = <String, String>{
    // Images.
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'png': 'image/png',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'bmp': 'image/bmp',
    'tif': 'image/tiff',
    'tiff': 'image/tiff',
    'heic': 'image/heic',
    'heif': 'image/heif',
    'svg': 'image/svg+xml',
    'avif': 'image/avif',
    'raw': 'image/x-raw',
    'cr2': 'image/x-raw',
    'cr3': 'image/x-raw',
    'dng': 'image/x-raw',
    'nef': 'image/x-raw',
    'arw': 'image/x-raw',
    // Videos.
    'mp4': 'video/mp4',
    'mov': 'video/quicktime',
    'mkv': 'video/x-matroska',
    'webm': 'video/webm',
    'avi': 'video/x-msvideo',
    'm4v': 'video/x-m4v',
    '3gp': 'video/3gpp',
    // Audio.
    'mp3': 'audio/mpeg',
    'aac': 'audio/aac',
    'm4a': 'audio/mp4',
    'wav': 'audio/wav',
    'flac': 'audio/flac',
    'ogg': 'audio/ogg',
    'opus': 'audio/ogg',
    'aiff': 'audio/aiff',
    'midi': 'audio/midi',
    'wma': 'audio/x-ms-wma',
    // Documents and spreadsheets.
    'pdf': 'application/pdf',
    'doc': 'application/msword',
    'docx':
        'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
    'odt': 'application/vnd.oasis.opendocument.text',
    'rtf': 'application/rtf',
    'epub': 'application/epub+zip',
    'xls': 'application/vnd.ms-excel',
    'xlsx': 'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
    'ods': 'application/vnd.oasis.opendocument.spreadsheet',
    'csv': 'text/csv',
    'tsv': 'text/tab-separated-values',
    // Presentations.
    'ppt': 'application/vnd.ms-powerpoint',
    'pptx':
        'application/vnd.openxmlformats-officedocument.presentationml.presentation',
    'odp': 'application/vnd.oasis.opendocument.presentation',
    // Text and code.
    'txt': 'text/plain',
    'md': 'text/markdown',
    'markdown': 'text/markdown',
    'log': 'text/plain',
    'nfo': 'text/plain',
    'ini': 'text/plain',
    'cfg': 'text/plain',
    'conf': 'text/plain',
    'toml': 'text/plain',
    'json': 'application/json',
    'xml': 'text/xml',
    'yaml': 'text/yaml',
    'yml': 'text/yaml',
    'html': 'text/html',
    'htm': 'text/html',
    'css': 'text/css',
    'js': 'text/javascript',
    'jsx': 'text/javascript',
    'ts': 'text/plain',
    'tsx': 'text/plain',
    'sql': 'text/sql',
    // Archives.
    'zip': 'application/zip',
    'tar': 'application/x-tar',
    'gz': 'application/gzip',
    'tgz': 'application/gzip',
    '7z': 'application/x-7z-compressed',
    'rar': 'application/vnd.rar',
    'bz2': 'application/x-bzip2',
    'xz': 'application/x-xz',
    'zst': 'application/zstd',
    'iso': 'application/x-iso',
    // Android packages.
    'apk': 'application/vnd.android.package-archive',
    'aab': 'application/vnd.android.package-archive',
    'xapk': 'application/vnd.android.package-archive',
    // Fonts.
    'ttf': 'font/ttf',
    'otf': 'font/otf',
    'woff': 'font/woff',
    'woff2': 'font/woff2',
    // 3D models.
    'obj': 'model/obj',
    'stl': 'model/stl',
    'blend': 'model/blend',
    'fbx': 'application/x-fbx',
    // CAD.
    'dwg': 'application/autodesk.dwg',
    'step': 'application/step',
    // Other known types.
    'sqlite': 'application/x-sqlite3',
    'db': 'application/x-sqlite3',
    'pem': 'application/x-pem-file',
    'crt': 'application/x-x509-ca-cert',
  };

  static String mimeFor({required String name, required String type}) {
    if (type == 'folder') return 'application/vnd.nexadrive.folder';
    final e = ext(name);
    return _mimeByExtension[e] ?? 'application/octet-stream';
  }

  static Category category({required String name, required String type}) {
    if (type == 'folder') return Category.folder;
    final format = formatOf(name);
    return switch (format) {
      FileFormat.folder => Category.folder,
      FileFormat.image => Category.image,
      FileFormat.video => Category.video,
      FileFormat.audio => Category.audio,
      FileFormat.pdf => Category.pdf,
      FileFormat.word ||
      FileFormat.sheet ||
      FileFormat.slides =>
        Category.document,
      FileFormat.text || FileFormat.code => Category.text,
      FileFormat.archive => Category.archive,
      FileFormat.unknown => Category.unknown,
    };
  }

  /// The format identity used by the shared glyph component.
  static FileFormat formatOf(String name, {String type = 'file'}) {
    if (type == 'folder') return FileFormat.folder;
    final e = ext(name);
    if (_images.contains(e)) return FileFormat.image;
    if (_video.contains(e)) return FileFormat.video;
    if (_audio.contains(e)) return FileFormat.audio;
    if (e == 'pdf') return FileFormat.pdf;
    if (_doc.contains(e)) return FileFormat.word;
    if (_sheet.contains(e)) return FileFormat.sheet;
    if (_slides.contains(e)) return FileFormat.slides;
    if (_archive.contains(e)) return FileFormat.archive;
    if (_code.contains(e)) return FileFormat.code;
    if (_text.contains(e)) return FileFormat.text;
    return FileFormat.unknown;
  }

  /// A short, restrained mark printed on the document glyph.
  static String formatMark(FileFormat format, [String name = '']) {
    switch (format) {
      case FileFormat.pdf:
        return 'PDF';
      case FileFormat.word:
        return 'DOC';
      case FileFormat.sheet:
        return 'XLS';
      case FileFormat.slides:
        return 'PPT';
      case FileFormat.text:
        return 'TXT';
      case FileFormat.code:
        return '</>';
      case FileFormat.archive:
        final e = ext(name);
        if (e.isNotEmpty && e.length <= 4) return e.toUpperCase();
        return 'ARC';
      case FileFormat.audio:
        return 'AUD';
      case FileFormat.video:
        return 'VID';
      case FileFormat.image:
        return 'IMG';
      case FileFormat.folder:
      case FileFormat.unknown:
        return '';
    }
  }

  /// The single tint for a format, tuned for light and dark Tidal Ember surfaces.
  static Color formatTint(FileFormat format, Brightness brightness) {
    final dark = brightness == Brightness.dark;
    return switch (format) {
      FileFormat.folder =>
        dark ? AppColors.folderOchreDark : AppColors.folderOchreLight,
      FileFormat.pdf => dark ? AppColors.filePdfDark : AppColors.filePdfLight,
      FileFormat.archive =>
        dark ? AppColors.fileArchiveDark : AppColors.fileArchiveLight,
      FileFormat.word =>
        dark ? AppColors.fileWordDark : AppColors.fileWordLight,
      FileFormat.sheet =>
        dark ? AppColors.fileSheetDark : AppColors.fileSheetLight,
      FileFormat.slides =>
        dark ? AppColors.fileSlidesDark : AppColors.fileSlidesLight,
      FileFormat.text =>
        dark ? AppColors.fileTextDark : AppColors.fileTextLight,
      FileFormat.code =>
        dark ? AppColors.fileCodeDark : AppColors.fileCodeLight,
      FileFormat.audio =>
        dark ? AppColors.fileAudioDark : AppColors.fileAudioLight,
      FileFormat.video =>
        dark ? AppColors.fileVideoDark : AppColors.fileVideoLight,
      FileFormat.image =>
        dark ? AppColors.fileImageDark : AppColors.fileImageLight,
      FileFormat.unknown =>
        dark ? AppColors.fileTextDark : AppColors.fileTextLight,
    };
  }

  /// Compatibility helper for code that still asks by [Category].
  static IconData icon(Category category) {
    switch (category) {
      case Category.folder:
        return Icons.folder_rounded;
      case Category.image:
        return Icons.image_rounded;
      case Category.video:
        return Icons.movie_rounded;
      case Category.audio:
        return Icons.music_note_rounded;
      case Category.pdf:
        return Icons.picture_as_pdf_rounded;
      case Category.document:
        return Icons.description_rounded;
      case Category.archive:
        return Icons.folder_zip_rounded;
      case Category.text:
        return Icons.article_rounded;
      case Category.unknown:
        return Icons.insert_drive_file_rounded;
    }
  }

  /// Compatibility tint. New UI uses [formatTint].
  static Color tint(Category category, Brightness brightness) {
    return switch (category) {
      Category.folder => AppColors.accentFor(brightness),
      Category.image => formatTint(FileFormat.image, brightness),
      Category.video => formatTint(FileFormat.video, brightness),
      Category.audio => formatTint(FileFormat.audio, brightness),
      Category.pdf => formatTint(FileFormat.pdf, brightness),
      Category.document => formatTint(FileFormat.text, brightness),
      Category.archive => formatTint(FileFormat.archive, brightness),
      Category.text => formatTint(FileFormat.text, brightness),
      Category.unknown => AppColors.textTertiaryFor(brightness),
    };
  }

  static Color tileFill(Category category, Brightness brightness) {
    final color = tint(category, brightness);
    return brightness == Brightness.dark
        ? color.withValues(alpha: 0.20)
        : color.withValues(alpha: 0.10);
  }

  static Color tintValue(Category category) => tint(category, Brightness.light);

  static String label(Category category) {
    switch (category) {
      case Category.folder:
        return 'Folder';
      case Category.image:
        return 'Image';
      case Category.video:
        return 'Video';
      case Category.audio:
        return 'Audio';
      case Category.pdf:
        return 'PDF';
      case Category.document:
        return 'Document';
      case Category.archive:
        return 'Archive';
      case Category.text:
        return 'Text';
      case Category.unknown:
        return 'File';
    }
  }

  static bool isPreviewable(Category category) {
    switch (category) {
      case Category.image:
      case Category.text:
      case Category.pdf:
        return true;
      default:
        return false;
    }
  }

  static bool isPlayable(Category category) {
    switch (category) {
      case Category.video:
      case Category.audio:
        return true;
      default:
        return false;
    }
  }
}
