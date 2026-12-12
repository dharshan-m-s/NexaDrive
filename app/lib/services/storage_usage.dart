import 'dart:io';

import 'package:path_provider/path_provider.dart';

import 'temp_cleanup.dart';

/// One measured storage category.
class StorageUsageEntry {
  const StorageUsageEntry({
    required this.id,
    required this.label,
    required this.bytes,
    required this.fileCount,
  });

  final String id;
  final String label;

  /// Actual measured bytes under this category.
  final int bytes;

  /// Number of files found under this category.
  final int fileCount;

  String get human => formatBytes(bytes);
}

/// Formats [bytes] as a human-readable size: B below 1 KB, KB below
/// 1 MB, MB below 1 GB and GB at or above 1 GB.
String formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) {
    final kb = (bytes / 1024).toStringAsFixed(1);
    return '$kb KB';
  }
  if (bytes < 1024 * 1024 * 1024) {
    final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
    return '$mb MB';
  }
  final gb = (bytes / (1024 * 1024 * 1024)).toStringAsFixed(1);
  return '$gb GB';
}

/// Measured local disk usage, split by category.
class StorageUsage {
  const StorageUsage({required this.entries, required this.totalBytes});

  /// Ordered entries: thumbnail cache, temporary files, other regenerable
  /// cache, persistent data.
  final List<StorageUsageEntry> entries;

  /// Actual total bytes found under the measured directories.
  final int totalBytes;

  int get totalFiles => entries.fold<int>(0, (sum, e) => sum + e.fileCount);

  /// Human-readable form of [totalBytes].
  String get totalHuman => formatBytes(totalBytes);
}

class _Tally {
  int bytes = 0;
  int files = 0;
}

/// Measures real local disk usage by walking the directories the app owns.
///
/// Only the app-owned directories are walked recursively. The shared system
/// temporary directory is inspected only at its top level for known
/// NexaDrive-managed file names, so unrelated files there are never
/// accounted for or removed.
///
/// Categories:
/// - `thumbnail_cache`: the application cache `thumbnails/` directory.
/// - `temporary_files`: files NexaDrive owns as temporary (tracked or
///   matching its managed filename prefixes / durable `.part` names).
/// - `other_cache`: remaining files under the application cache directory.
/// - `persistent_data`: everything under the application support directory
///   that is not a temporary file.
class StorageUsageService {
  StorageUsageService._();

  static const List<StorageUsageEntry> categoryIds = <StorageUsageEntry>[
    StorageUsageEntry(
      id: 'thumbnail_cache',
      label: 'Thumbnail and preview cache',
      bytes: 0,
      fileCount: 0,
    ),
    StorageUsageEntry(
      id: 'temporary_files',
      label: 'Temporary files',
      bytes: 0,
      fileCount: 0,
    ),
    StorageUsageEntry(
      id: 'other_cache',
      label: 'Other regenerable cache',
      bytes: 0,
      fileCount: 0,
    ),
    StorageUsageEntry(
      id: 'persistent_data',
      label: 'Persistent application data',
      bytes: 0,
      fileCount: 0,
    ),
  ];

  /// The most recent measurement, refreshed after every cleanup.
  static StorageUsage? lastMeasurement;

  /// Last time a manual "clear regenerable cache" ran.
  static DateTime? lastCleanup;

  /// Records [time] as the last manual cleanup time.
  static void markCleanup([DateTime? time]) {
    lastCleanup = time ?? DateTime.now();
  }

  static Future<StorageUsage> measure() async {
    final cacheBase = await _safeDir(getApplicationCacheDirectory);
    final supportBase = await _safeDir(getApplicationSupportDirectory);
    final tempBase = await _safeDir(getTemporaryDirectory);
    final systemTemp = Directory.systemTemp;

    final totals = <String, _Tally>{
      for (final entry in categoryIds) entry.id: _Tally(),
    };

    final seen = <String>{};

    Future<void> addFile(String path) async {
      if (!seen.add(path)) return;
      final file = File(path);
      try {
        if (!await file.exists()) return;
        final entity = await file.stat();
        if (entity.type != FileSystemEntityType.file) return;
        final entry =
            _classify(path, cacheBase: cacheBase, supportBase: supportBase);
        if (entry == null) return;
        totals[entry.id]!.bytes += entity.size;
        totals[entry.id]!.files++;
      } catch (_) {}
    }

    /// Walks [dir] recursively without following symbolic links.
    Future<void> walk(Directory dir) async {
      try {
        if (!await dir.exists()) return;
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is Link) continue;
          if (entity is File) {
            await addFile(entity.path);
          } else if (entity is Directory) {
            await walk(entity);
          }
        }
      } catch (_) {}
    }

    /// Inspects only known NexaDrive-managed file names at the top level
    /// of [dir], so unrelated files in the shared temp directories are
    /// neither accounted for nor touched.
    Future<void> walkManagedTopLevel(Directory dir) async {
      try {
        if (!await dir.exists()) return;
        await for (final entity in dir.list(followLinks: false)) {
          if (entity is Link || entity is! File) continue;
          if (!TempCleanup.isManagedPath(entity.path)) continue;
          await addFile(entity.path);
        }
      } catch (_) {}
    }

    if (cacheBase != null) await walk(cacheBase);
    if (supportBase != null) await walk(supportBase);
    if (tempBase != null) await walkManagedTopLevel(tempBase);
    await walkManagedTopLevel(systemTemp);

    final entries = categoryIds.map((entry) {
      final tally = totals[entry.id]!;
      return StorageUsageEntry(
        id: entry.id,
        label: entry.label,
        bytes: tally.bytes,
        fileCount: tally.files,
      );
    }).toList();

    final usage = StorageUsage(
      entries: entries,
      totalBytes: entries.fold<int>(0, (sum, e) => sum + e.bytes),
    );
    lastMeasurement = usage;
    return usage;
  }

  static StorageUsageEntry? _classify(
    String path, {
    required Directory? cacheBase,
    required Directory? supportBase,
  }) {
    if (TempCleanup.isManagedPath(path)) return _byId('temporary_files');
    if (cacheBase != null &&
        path.startsWith('${cacheBase.path}${Platform.pathSeparator}')) {
      final relative =
          path.substring(cacheBase.path.length + Platform.pathSeparator.length);
      if (relative == 'thumbnails' ||
          relative.startsWith('thumbnails${Platform.pathSeparator}')) {
        return _byId('thumbnail_cache');
      }
      return _byId('other_cache');
    }
    if (supportBase != null &&
        path.startsWith('${supportBase.path}${Platform.pathSeparator}')) {
      return _byId('persistent_data');
    }
    return null;
  }

  static StorageUsageEntry _byId(String id) {
    for (final entry in categoryIds) {
      if (entry.id == id) return entry;
    }
    throw StateError('Unknown category $id');
  }

  static Future<Directory?> _safeDir(
    Future<Directory> Function() lookup,
  ) async {
    try {
      return await lookup();
    } catch (_) {
      return null;
    }
  }

  /// Lists every file under [dir], without following symbolic links.
  static Future<List<String>> _listFiles(Directory dir) async {
    final paths = <String>[];
    Future<void> walk(Directory current) async {
      try {
        if (!await current.exists()) return;
        await for (final entity in current.list(followLinks: false)) {
          if (entity is Link) continue;
          if (entity is File) {
            paths.add(entity.path);
          } else if (entity is Directory) {
            await walk(entity);
          }
        }
      } catch (_) {}
    }

    await walk(dir);
    return paths;
  }

  /// Lists every directory under [dir] (the root excluded).
  static Future<List<Directory>> _listDirectories(Directory dir) async {
    final dirs = <Directory>[];
    Future<void> walk(Directory current) async {
      try {
        if (!await current.exists()) return;
        await for (final entity in current.list(followLinks: false)) {
          if (entity is Link) continue;
          if (entity is Directory) {
            dirs.add(entity);
            await walk(entity);
          }
        }
      } catch (_) {}
    }

    await walk(dir);
    return dirs;
  }

  /// Deletes every regenerable file: the whole application cache
  /// directory (thumbnail cache and other regenerable caches) plus
  /// NexaDrive-managed temporary files.
  ///
  /// Persistent application data (the support directory) is never
  /// touched. Files owned by a still-active operation are never deleted,
  /// and a directory that contains an active file is never recursively
  /// deleted: only eligible children are removed.
  static Future<int> clearRegenerableCache() async {
    var freed = 0;

    // Application cache directory: delete eligible files individually so a
    // directory that contains active files keeps its other children.
    final cacheBase = await _safeDir(getApplicationCacheDirectory);
    if (cacheBase != null) {
      final files = await _listFiles(cacheBase);
      for (final path in files) {
        final file = File(path);
        var size = 0;
        try {
          if (await file.exists()) size = await file.length();
        } catch (_) {}
        // Eligibility is rechecked by the safe deleter immediately
        // before the delete.
        if (await SafeDeleter.deleteFileIfEligible(file)) {
          freed += size;
        }
      }
      // Then remove directories that hold no eligible files left. The
      // safe directory policy refuses to remove a directory that contains
      // an active path.
      final dirs = await _listDirectories(cacheBase);
      // Deepest first so children are removed before their parents.
      dirs.sort((a, b) => b.path.length.compareTo(a.path.length));
      for (final dir in dirs) {
        await SafeDeleter.deleteDirectoryIfEligible(dir);
      }
    }

    // NexaDrive-managed temporary files in the app temp directory and in
    // the shared system temp directory. Only known managed file names are
    // considered, and only top-level entries are inspected.
    for (final base in <Future<Directory> Function()>[
      getTemporaryDirectory,
      () async => Directory.systemTemp,
    ]) {
      final baseDir = await _safeDir(base);
      if (baseDir == null) continue;
      try {
        if (!await baseDir.exists()) continue;
        final entities = await baseDir.list(followLinks: false).toList();
        for (final entity in entities) {
          if (entity is! File) continue;
          if (!TempCleanup.isManagedPath(entity.path)) continue;
          final file = File(entity.path);
          var size = 0;
          try {
            if (await file.exists()) size = await file.length();
          } catch (_) {}
          if (await SafeDeleter.deleteFileIfEligible(file)) {
            freed += size;
          }
        }
      } catch (_) {}
    }

    // Refresh the measurements after the cleanup.
    await measure();
    markCleanup();
    return freed;
  }
}
