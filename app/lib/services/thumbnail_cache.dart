import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'temp_cleanup.dart';

/// Small disk-backed cache for generated image, video and PDF previews.
///
/// Thumbnails are cheap to regenerate server-side, so the cache only exists
/// to avoid re-downloading the same preview bytes on every app launch. It is
/// keyed by (server + path) so switching servers never leaks files.
///
/// The budget is deliberately small: NexaDrive only stores server-generated,
/// already resized preview bytes, so a few hundred thumbnails are enough
/// while a large folder is being browsed. Reads are asynchronous and
/// deduplicated per cache key; writes go through a temporary file and a
/// rename so an interrupted write never leaves a half-written entry, and
/// pruning is debounced so a burst of writes does not rescan the directory
/// for each one.
class ThumbnailCache {
  static const _cacheDirName = 'thumbnails';

  /// Short default retention for regenerable previews.
  static const defaultMaxAge = Duration(days: 3);

  /// Conservative default disk budget: 16 MB and 128 entries. This bounds
  /// the app's on-disk thumbnail footprint without evicting previews that
  /// are actively being browsed.
  static const int maxEntries = 128;
  static const int maxBytes = 16 * 1024 * 1024;

  /// Debounce window for pruning after writes.
  static const Duration pruneDebounce = Duration(milliseconds: 250);

  ThumbnailCache._(this._dir, this.maxAge);

  /// Creates a cache rooted at [dir]. Used by tests.
  @visibleForTesting
  ThumbnailCache.test(Directory dir) : this._(dir, defaultMaxAge);

  final Directory _dir;

  /// Configurable lifetime for regenerable thumbnail bytes.
  final Duration maxAge;

  /// Coalesces pruning after writes so a burst of writes does not trigger
  /// a directory scan per write.
  bool _pruneScheduled = false;
  Timer? _pruneTimer;

  /// In-flight reads, so concurrent requests for the same key share one
  /// filesystem read instead of racing.
  final Map<String, Future<Uint8List?>> _pendingReads =
      <String, Future<Uint8List?>>{};

  /// Serializes writes per cache key, so two writes for the same key
  /// cannot interleave their temporary files or rename twice.
  final Map<String, Future<void>> _writeChain = <String, Future<void>>{};

  /// Monotonic counter used to give each temporary file a unique name.
  static int _tempCounter = 0;

  static Future<ThumbnailCache> open({
    Duration maxAge = defaultMaxAge,
  }) async {
    final base = await getApplicationCacheDirectory();
    final dir =
        Directory('${base.path}${Platform.pathSeparator}$_cacheDirName');
    await dir.create(recursive: true);
    final cache = ThumbnailCache._(dir, maxAge);
    await cache._shrink();
    return cache;
  }

  /// Prunes a thumbnail directory without opening a repository. Used by the
  /// periodic cache sweep so stale files vanish even if Photos is never opened.
  static Future<void> prune({
    Directory? directory,
    Duration maxAge = defaultMaxAge,
  }) async {
    final dir = directory ??
        Directory(
          '${(await getApplicationCacheDirectory()).path}${Platform.pathSeparator}$_cacheDirName',
        );
    if (!await dir.exists()) return;
    await ThumbnailCache._(dir, maxAge)._shrink();
  }

  static String _key(String serverUrl, String path) {
    final digest = md5.convert('${serverUrl.trim()}|$path'.codeUnits);
    return digest.toString();
  }

  String _fileFor(String serverUrl, String path) {
    return '${_dir.path}${Platform.pathSeparator}${_key(serverUrl, path)}.jpg';
  }

  /// Asynchronous, deduplicated read. Returns null on miss, expiry,
  /// IO error or a corrupted/partially written entry (which is removed).
  Future<Uint8List?> read(String serverUrl, String path) {
    final key = _fileFor(serverUrl, path);
    final pending = _pendingReads[key];
    if (pending != null) return pending;
    final future = _readFile(key);
    _pendingReads[key] = future;
    future.whenComplete(() => _pendingReads.remove(key));
    return future;
  }

  Future<Uint8List?> _readFile(String key) async {
    final file = File(key);
    try {
      if (!await file.exists()) return null;
      final modified = await file.lastModified();
      if (DateTime.now().difference(modified) > maxAge) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        return null;
      }
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) {
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        return null;
      }
      return bytes;
    } catch (_) {
      // Missing, corrupted or partially written entries are dropped.
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      return null;
    }
  }

  /// Atomically stores [bytes] for (serverUrl, path).
  ///
  /// The bytes go to a uniquely named temporary file first; only a fully
  /// written file is renamed into place, so an interrupted write never
  /// leaves a partial cache entry under its final name. Writes for the
  /// same key are serialized so simultaneous writes cannot overwrite
  /// each other's temporary file.
  Future<void> write(String serverUrl, String path, Uint8List bytes) {
    final key = _fileFor(serverUrl, path);
    final previous = _writeChain[key] ?? Future<void>.value();
    final future = previous.then((_) => _writeBytes(key, bytes));
    future.whenComplete(() => _scheduleShrink());
    _writeChain[key] = future;
    return future;
  }

  Future<void> _writeBytes(String key, Uint8List bytes) async {
    final file = File(key);
    _tempCounter++;
    final temp = File('$key.tmp$_tempCounter');
    // The temporary file belongs to this write until the final rename
    // (or its failure cleanup) completes, so cleanup paths must not
    // delete it mid-write.
    TempCleanup.registerActive(temp.path);
    try {
      await temp.writeAsBytes(bytes, flush: true);
      // rename replaces an existing destination, so the final entry
      // never has a missing window.
      await temp.rename(file.path);
    } catch (_) {
      // A failed write must not leave its temporary file behind.
      try {
        if (await temp.exists()) await temp.delete();
      } catch (_) {}
    } finally {
      TempCleanup.unregisterActive(temp.path);
    }
  }

  /// Deletes every cached thumbnail. Used on sign-out so a shared device
  /// does not keep one account's previews around for the next one.
  Future<void> clear() async {
    try {
      final entities = await _dir.list().toList();
      for (final entity in entities) {
        if (TempCleanup.isActive(entity.path) ||
            TempCleanup.containsActiveUnder(entity.path)) {
          // An in-flight write owns this path; leave it alone.
          continue;
        }
        try {
          await entity.delete(recursive: true);
        } catch (_) {}
      }
    } catch (_) {}
  }

  /// Coalesces pruning after writes instead of scanning on every write.
  void _scheduleShrink() {
    if (_pruneScheduled) return;
    _pruneScheduled = true;
    _pruneTimer?.cancel();
    _pruneTimer = Timer(pruneDebounce, () {
      _pruneTimer = null;
      _pruneScheduled = false;
      unawaited(_shrink());
    });
  }

  /// Drops expired entries, then enforces [maxEntries] and [maxBytes] by
  /// deleting the oldest entries first.
  Future<void> _shrink() async {
    try {
      final entries = <(File, int, DateTime)>[];
      for (final e in (await _dir.list().toList())) {
        if (e is! File) continue;
        // Never prune a temporary file that belongs to an in-flight
        // write; only completed cache entries are managed.
        if (e.path.contains('.tmp')) continue;
        if (TempCleanup.isActive(e.path)) continue;
        try {
          final modified = await e.lastModified();
          if (DateTime.now().difference(modified) > maxAge) {
            try {
              if (await e.exists()) await e.delete();
            } catch (_) {}
            continue;
          }
          final length = await e.length();
          entries.add((e, length, modified));
        } catch (_) {}
      }
      var total = entries.fold<int>(0, (sum, e) => sum + e.$2);
      // Oldest first, so the least recently used entries are dropped.
      entries.sort((a, b) => a.$3.compareTo(b.$3));
      var index = 0;
      while ((entries.length > maxEntries || total > maxBytes) &&
          index < entries.length) {
        final victim = entries[index];
        index++;
        total -= victim.$2;
        try {
          await victim.$1.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }
}
