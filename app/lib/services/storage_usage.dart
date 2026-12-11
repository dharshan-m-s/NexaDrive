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

  String get human {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) {
      final kb = (bytes / 1024).toStringAsFixed(1);
      return '$kb KB';
    }
    final mb = (bytes / (1024 * 1024)).toStringAsFixed(1);
    return '$mb MB';
  }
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
}

class _Tally {
  int bytes = 0;
  int files = 0;
}

/// Measures real local disk usage by walking the directories the app owns.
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

  static Future<StorageUsage> measure() async {
    final cacheBase = await _safeDir(getApplicationCacheDirectory);
    final supportBase = await _safeDir(getApplicationSupportDirectory);
    final tempBase = await _safeDir(getTemporaryDirectory);
    final systemTemp = Directory.systemTemp;

    final totals = <String, _Tally>{
      for (final entry in categoryIds) entry.id: _Tally(),
    };

    Future<void> addFile(String path) async {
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

    Future<void> walk(Directory dir) async {
      try {
        if (!await dir.exists()) return;
        await for (final entity in dir.list()) {
          if (entity is File) {
            await addFile(entity.path);
          } else if (entity is Directory) {
            await walk(entity);
          }
        }
      } catch (_) {}
    }

    if (cacheBase != null) await walk(cacheBase);
    if (supportBase != null) await walk(supportBase);
    if (tempBase != null) await walk(tempBase);
    try {
      await for (final entity in systemTemp.list()) {
        if (entity is File) await addFile(entity.path);
        if (entity is Directory) await walk(entity);
      }
    } catch (_) {}

    final entries = categoryIds.map((entry) {
      final tally = totals[entry.id]!;
      return StorageUsageEntry(
        id: entry.id,
        label: entry.label,
        bytes: tally.bytes,
        fileCount: tally.files,
      );
    }).toList();

    return StorageUsage(
      entries: entries,
      totalBytes: entries.fold<int>(0, (sum, e) => sum + e.bytes),
    );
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
      Future<Directory> Function() lookup) async {
    try {
      return await lookup();
    } catch (_) {
      return null;
    }
  }

  /// Last time a manual "clear regenerable cache" ran.
  static DateTime? lastCleanup;

  /// Records [time] as the last manual cleanup time.
  static void markCleanup([DateTime? time]) {
    lastCleanup = time ?? DateTime.now();
  }

  /// Deletes every regenerable file: the whole application cache
  /// directory (thumbnail cache and other regenerable caches) plus
  /// NexaDrive-managed temporary files.
  ///
  /// Persistent application data (the support directory) is never
  /// touched.
  static Future<int> clearRegenerableCache() async {
    var freed = 0;
    final cacheBase = await _safeDir(getApplicationCacheDirectory);
    if (cacheBase != null) {
      final entities = await cacheBase.list(recursive: true).toList();
      var total = 0;
      for (final entity in entities) {
        if (entity is! File) continue;
        if (TempCleanup.isActive(entity.path)) continue;
        try {
          if (await entity.exists()) total += await entity.length();
        } catch (_) {}
      }
      for (final entity in entities) {
        try {
          if (await entity.exists()) await entity.delete(recursive: true);
        } catch (_) {}
      }
      freed = total;
    }
    for (final lookup in <Future<Directory> Function()>[
      getTemporaryDirectory,
      () async => Directory.systemTemp,
    ]) {
      final base = await _safeDir(lookup);
      if (base == null) continue;
      await for (final entity in base.list()) {
        if (entity is File && TempCleanup.isManagedPath(entity.path)) {
          try {
            final file = File(entity.path);
            if (await file.exists()) {
              freed += await file.length();
              await file.delete();
            }
          } catch (_) {}
        }
      }
    }
    return freed;
  }
}
