import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'api.dart';
import 'cache_policy.dart';
import 'thumbnail_cache.dart';

/// Which rendition of a stored image a request is for.
///
/// The two renditions are deliberately distinct value types rather than a
/// boolean flag: it makes "the viewer accidentally rendered a thumbnail"
/// unrepresentable instead of merely discouraged.
enum ImageRendition {
  /// Server-generated, downscaled preview used for grids and placeholders.
  thumbnail,

  /// The exact bytes the user uploaded. Never downscaled, never recompressed,
  /// never substituted. This is what the photo viewer must render.
  original,
}

/// Identity of one cached image rendition.
///
/// A key includes the [rendition], so a thumbnail can never satisfy an
/// original request even when the same path is requested in both qualities.
/// [fingerprint] carries the server's `modified_at`/`size` for the file, so an
/// edited file is never served from a stale cache entry.
@immutable
class ImageKey {
  const ImageKey({
    required this.namespace,
    required this.path,
    required this.rendition,
    this.fingerprint = '',
    this.maxEdge = 0,
  });

  /// Cache namespace: normalised server URL **plus** the signed-in account
  /// (see `Session.cacheNamespace`). Two accounts on one server therefore
  /// never share cached bytes.
  final String namespace;
  final String path;
  final ImageRendition rendition;

  /// Server-side version marker (`modified_at` + size). Empty means "unknown",
  /// in which case the key is still safe to use, just less precise.
  final String fingerprint;

  /// Requested longest edge for thumbnails; 0 for originals.
  final int maxEdge;

  ImageKey copyWithPath(String newPath) => ImageKey(
        namespace: namespace,
        path: newPath,
        rendition: rendition,
        fingerprint: fingerprint,
        maxEdge: maxEdge,
      );

  ImageKey withMaxEdge(int max) => ImageKey(
        namespace: namespace,
        path: path,
        rendition: rendition,
        fingerprint: fingerprint,
        maxEdge: max,
      );

  @override
  bool operator ==(Object other) =>
      other is ImageKey &&
      other.namespace == namespace &&
      other.path == path &&
      other.rendition == rendition &&
      other.fingerprint == fingerprint &&
      other.maxEdge == maxEdge;

  @override
  int get hashCode =>
      Object.hash(namespace, path, rendition, fingerprint, maxEdge);

  @override
  String toString() => 'ImageKey(${rendition.name}, $path, max=$maxEdge)';
}

/// Result of a successful image fetch: the bytes plus the key they were
/// resolved for, so a caller can assert which rendition it received.
@immutable
class ImageData {
  const ImageData(this.bytes, {required this.key});

  final Uint8List bytes;
  final ImageKey key;

  bool get isOriginal => key.rendition == ImageRendition.original;
}

/// Raised when the server cannot produce a thumbnail (missing codec, absent
/// optional video/PDF tool, or unsupported format). Callers must handle this
/// explicitly rather than silently substituting a poor-quality representation.
class ThumbnailUnavailable implements Exception {
  const ThumbnailUnavailable(this.path);
  final String path;
  @override
  String toString() => 'No thumbnail available for $path';
}

/// Centralized image acquisition and caching for NexaDrive.
///
/// ## Image quality contract
///
/// 1. [original] fetches `/api/files/download` and returns those bytes
///    **unmodified**; nothing here decodes, resizes or re-encodes them.
/// 2. [thumbnail] fetches `/api/files/thumbnail` and is only ever used for
///    grids and as a low-cost placeholder.
/// 3. Cache entries are keyed by [ImageKey], which includes the rendition, so
///    the two qualities occupy disjoint key spaces. A thumbnail can never be
///    returned for an original request.
/// 4. Both in-memory caches are bounded (entries *and* bytes), so browsing a
///    large library cannot exhaust memory. Originals are bounded separately
///    and much more tightly than thumbnails.
class ImageRepository {
  ImageRepository(
    this.api, {
    this.diskCache,
    this.maxThumbBytes = 24 * 1024 * 1024,
    this.maxOriginalBytes = 16 * 1024 * 1024,
    this.maxThumbEntries = 256,
    this.maxOriginalEntries = 6,
    Duration? thumbnailTtl,
    Duration? originalTtl,
    Duration? failureTtl,
  })  : _thumbnailTtlOverride = thumbnailTtl,
        _originalTtlOverride = originalTtl,
        _failureTtlOverride = failureTtl {
    _instances.add(WeakReference(this));
  }

  final Api api;

  /// Optional persistent thumbnail cache. Assignable so a screen can attach
  /// it once the async directory lookup resolves without dropping the memory
  /// cache it has already warmed.
  ThumbnailCache? diskCache;

  /// Byte budgets for the two disjoint in-memory caches.
  final int maxThumbBytes;
  final int maxOriginalBytes;

  /// Entry ceilings, so many tiny entries cannot pin memory either.
  final int maxThumbEntries;
  final int maxOriginalEntries;

  /// Time budgets for regenerable in-memory bytes and failure records.
  ///
  /// When no override was supplied the current [CachePolicy] values are
  /// used, so changing the retention setting immediately affects existing
  /// repositories instead of freezing the TTL captured at construction.
  final Duration? _thumbnailTtlOverride;
  final Duration? _originalTtlOverride;
  final Duration? _failureTtlOverride;

  Duration get thumbnailTtl =>
      _thumbnailTtlOverride ?? CachePolicy.thumbnailMemoryTtl;
  Duration get originalTtl =>
      _originalTtlOverride ?? CachePolicy.originalMemoryTtl;
  Duration get failureTtl =>
      _failureTtlOverride ?? CachePolicy.failureMemoryTtl;

  /// Live repositories, so a global sweep can expire their caches without
  /// keeping dead screens alive.
  static final Set<WeakReference<ImageRepository>> _instances =
      <WeakReference<ImageRepository>>{};

  final _LruByteCache _thumbs = _LruByteCache();
  final _LruByteCache _originals = _LruByteCache();

  /// Resolved failures, so a broken file does not retry on every rebuild.
  ///
  /// Bounded: a folder full of unreadable files must not grow these sets
  /// without limit for the lifetime of the repository. Oldest entries are
  /// evicted first; a re-viewed file simply retries once more.
  static const int _maxFailures = 512;
  final Map<ImageKey, DateTime> _failedOriginals = <ImageKey, DateTime>{};
  final Map<ImageKey, DateTime> _failedThumbs = <ImageKey, DateTime>{};

  /// Records [key] as failed, keeping the map insertion-ordered and bounded.
  static void _rememberFailure(Map<ImageKey, DateTime> failures, ImageKey key) {
    failures.remove(key);
    failures[key] = DateTime.now();
    while (failures.length > _maxFailures) {
      failures.remove(failures.keys.first);
    }
  }

  bool _hasFailure(Map<ImageKey, DateTime> failures, ImageKey key) {
    final at = failures[key];
    if (at == null) return false;
    if (DateTime.now().difference(at) > failureTtl) {
      failures.remove(key);
      return false;
    }
    return true;
  }

  /// Builds the canonical key for a photo descriptor returned by the server.
  static ImageKey keyFor(
    Map<String, dynamic> photo, {
    required String namespace,
    required ImageRendition rendition,
    int maxEdge = 512,
  }) {
    final path = (photo['path'] ?? '').toString();
    return ImageKey(
      namespace: namespace,
      path: path,
      rendition: rendition,
      fingerprint: imageFingerprint(photo),
      maxEdge: rendition == ImageRendition.thumbnail ? maxEdge : 0,
    );
  }

  /// Version marker for a file: modification time plus size. Both are present
  /// in file listings and change whenever the file's content changes.
  static String imageFingerprint(Map<String, dynamic> entry) {
    final modified = (entry['modified_at'] ?? '').toString();
    final size = (entry['size'] ?? '').toString();
    return '$modified|$size';
  }

  /// Cached thumbnail bytes for [key], or null on miss. Never consults the
  /// original cache.
  Uint8List? peekThumbnail(ImageKey key) {
    assert(key.rendition == ImageRendition.thumbnail);
    return _thumbs.get(key);
  }

  /// Cached original bytes for [key], or null on miss. Never consults the
  /// thumbnail cache: this is the guarantee the photo viewer depends on.
  Uint8List? peekOriginal(ImageKey key) {
    assert(key.rendition == ImageRendition.original);
    return _originals.get(key);
  }

  /// True when this rendition already failed; callers can render an error
  /// state instead of retrying from a build callback.
  bool hasFailed(ImageKey key) => key.rendition == ImageRendition.original
      ? _hasFailure(_failedOriginals, key)
      : _hasFailure(_failedThumbs, key);

  /// Clears a recorded failure so the user can retry explicitly.
  void clearFailure(ImageKey key) {
    _failedOriginals.remove(key);
    _failedThumbs.remove(key);
  }

  /// Fully forgets [key]: cached bytes *and* any recorded failure.
  ///
  /// This is what an explicit Retry must use. Re-decoding the same cached bytes
  /// fails identically, so a Retry that only cleared the failure flag would be a
  /// button that can never succeed — for instance when a transfer was truncated
  /// in flight. Dropping the bytes forces a real re-download.
  void forget(ImageKey key) {
    _failedOriginals.remove(key);
    _failedThumbs.remove(key);
    if (key.rendition == ImageRendition.original) {
      _originals.remove(key);
    } else {
      _thumbs.remove(key);
    }
  }

  /// Forgets every cached rendition and failure for [path].
  ///
  /// Used when a file is deleted, renamed or restored: a path can be reused
  /// with different bytes, and stale thumbnails must not suppress a fresh
  /// preview. Keys include a fingerprint, so this scans both caches instead of
  /// relying on an exact key reconstructed by the caller.
  void forgetPath(String path) {
    if (path.isEmpty) return;
    bool matches(ImageKey key) => key.path == path;
    _failedOriginals.removeWhere((key, _) => matches(key));
    _failedThumbs.removeWhere((key, _) => matches(key));
    _originals.removeWhere(matches);
    _thumbs.removeWhere(matches);
  }

  /// Fetches the FULL-RESOLUTION original for [key].
  ///
  /// The returned bytes are exactly what the server stored; no client-side
  /// transformation is applied. Bounded LRU caching keeps only the newest few
  /// originals in memory.
  Future<ImageData> original(ImageKey key) async {
    assert(key.rendition == ImageRendition.original);
    final cached = _originals.get(key);
    if (cached != null) return ImageData(cached, key: key);
    try {
      final bytes = await api.download(key.path);
      if (bytes.isEmpty) {
        throw ApiException(502, 'The server returned an empty image.');
      }
      _originals.put(
        key,
        bytes,
        maxEntries: maxOriginalEntries,
        maxBytes: maxOriginalBytes,
      );
      _failedOriginals.remove(key);
      enforceGlobalMemoryBudget();
      return ImageData(bytes, key: key);
    } catch (e) {
      _rememberFailure(_failedOriginals, key);
      rethrow;
    }
  }

  /// Fetches a server-generated thumbnail for [key].
  ///
  /// Consults the memory cache first, then the disk cache (which survives
  /// restarts), then the network. Throws [ThumbnailUnavailable] when the
  /// server cannot produce one; callers must handle that explicitly.
  Future<ImageData> thumbnail(ImageKey key, {int max = 512}) async {
    assert(key.rendition == ImageRendition.thumbnail);
    final resolved = key.maxEdge == max ? key : key.withMaxEdge(max);
    final memory = _thumbs.get(resolved);
    if (memory != null) return ImageData(memory, key: resolved);

    final disk = diskCache;
    final namespace = api.session.cacheNamespace;
    if (disk != null) {
      final cached = await disk.read(namespace, _diskKey(resolved));
      if (cached != null) {
        _thumbs.put(
          resolved,
          cached,
          maxEntries: maxThumbEntries,
          maxBytes: maxThumbBytes,
        );
        enforceGlobalMemoryBudget();
        return ImageData(cached, key: resolved);
      }
    }

    try {
      final bytes = await api.thumbnail(resolved.path, max: max);
      _thumbs.put(
        resolved,
        bytes,
        maxEntries: maxThumbEntries,
        maxBytes: maxThumbBytes,
      );
      _failedThumbs.remove(resolved);
      unawaited(disk?.write(namespace, _diskKey(resolved), bytes));
      enforceGlobalMemoryBudget();
      return ImageData(bytes, key: resolved);
    } on ApiException catch (e) {
      _rememberFailure(_failedThumbs, resolved);
      if (e.status == 415) throw ThumbnailUnavailable(resolved.path);
      rethrow;
    } catch (_) {
      _rememberFailure(_failedThumbs, resolved);
      rethrow;
    }
  }

  /// Disk-cache namespace. Includes the rendition and the max edge so a
  /// thumbnail cached at 512 is never served for a request at another size.
  String _diskKey(ImageKey key) =>
      '${key.rendition.name}|${key.maxEdge}|${key.fingerprint}|${key.path}';

  /// Central memory budget shared by every live repository, so the
  /// aggregate in-memory consumption stays bounded no matter how many
  /// repositories (screens) exist.
  static const int globalThumbBytes = 32 * 1024 * 1024;
  static const int globalOriginalBytes = 16 * 1024 * 1024;

  /// Re-budgets every live repository against the central limits.
  ///
  /// The budget is genuinely global: entries are dropped in global
  /// least-recently-used order across all repositories, so one
  /// repository's more recently used images are not evicted while
  /// another repository's older images are kept.
  static void enforceGlobalMemoryBudget() {
    final repos = <ImageRepository>[];
    for (final reference in _instances) {
      final repo = reference.target;
      if (repo != null) repos.add(repo);
    }
    _trimGlobalBudget(
      repos.map((repo) => repo._thumbs).toList(),
      globalThumbBytes,
    );
    _trimGlobalBudget(
      repos.map((repo) => repo._originals).toList(),
      globalOriginalBytes,
    );
  }

  static int _totalBytes(List<_LruByteCache> caches) =>
      caches.fold<int>(0, (sum, cache) => sum + cache.bytes);

  /// Drops the globally least recently used entries until the
  /// aggregate of [caches] fits [budget].
  static void _trimGlobalBudget(List<_LruByteCache> caches, int budget) {
    while (_totalBytes(caches) > budget) {
      _LruByteCache? target;
      ImageKey? targetKey;
      DateTime? targetTime;
      for (final cache in caches) {
        if (cache.length == 0) continue;
        final key = cache.firstKey();
        if (key == null) continue;
        final time = cache.lastUsedAt(key);
        if (targetTime == null || time.isBefore(targetTime)) {
          targetTime = time;
          target = cache;
          targetKey = key;
        }
      }
      if (target == null || targetKey == null) break;
      target.remove(targetKey);
    }
  }

  /// Expires cached bytes and failures across every live repository.
  static void pruneAll() {
    enforceGlobalMemoryBudget();
    final stale = <WeakReference<ImageRepository>>[];
    for (final reference in _instances) {
      final repo = reference.target;
      if (repo == null) {
        stale.add(reference);
      } else {
        repo.pruneExpired();
      }
    }
    _instances.removeAll(stale);
  }

  /// Expires this repository's regenerable caches. Explicit invalidation and
  /// LRU byte budgets still apply; this only adds a time bound.
  void pruneExpired() {
    _thumbs.pruneOlderThan(thumbnailTtl);
    _originals.pruneOlderThan(originalTtl);
    final cutoff = DateTime.now().subtract(failureTtl);
    _failedThumbs.removeWhere((_, at) => at.isBefore(cutoff));
    _failedOriginals.removeWhere((_, at) => at.isBefore(cutoff));
  }

  /// Drops everything. Used on sign-out so one account's images never leak
  /// into another's session.
  void clear() {
    _thumbs.clear();
    _originals.clear();
    _failedOriginals.clear();
    _failedThumbs.clear();
  }

  /// Approximate bytes currently held in memory (both caches).
  int get memoryBytes => _thumbs.bytes + _originals.bytes;
}

/// Minimal insertion-ordered LRU with both an entry and a byte budget.
class _LruByteCache {
  final LinkedHashMap<ImageKey, Uint8List> _entries = LinkedHashMap();
  final Map<ImageKey, DateTime> _lastUsed = <ImageKey, DateTime>{};
  int _bytes = 0;

  int get bytes => _bytes;
  int get length => _entries.length;

  /// The least recently used key, or null when the cache is empty.
  ImageKey? firstKey() => _entries.isEmpty ? null : _entries.keys.first;

  /// Last-use time of [key].
  DateTime lastUsedAt(ImageKey key) =>
      _lastUsed[key] ?? DateTime.fromMillisecondsSinceEpoch(0);

  Uint8List? get(ImageKey key) {
    final value = _entries.remove(key);
    if (value == null) return null;
    _entries[key] = value; // re-insert as most recently used
    _lastUsed[key] = DateTime.now();
    return value;
  }

  void put(
    ImageKey key,
    Uint8List value, {
    required int maxEntries,
    required int maxBytes,
  }) {
    final previous = _entries.remove(key);
    if (previous != null) _bytes -= previous.length;
    _lastUsed.remove(key);
    _entries[key] = value;
    _lastUsed[key] = DateTime.now();
    _bytes += value.length;
    // Evict least-recently-used first. Always keep at least one entry so a
    // single image larger than the budget is still usable.
    while (_entries.length > maxEntries ||
        (_bytes > maxBytes && _entries.length > 1)) {
      final oldest = _entries.keys.first;
      final removed = _entries.remove(oldest);
      _lastUsed.remove(oldest);
      if (removed != null) _bytes -= removed.length;
    }
  }

  void remove(ImageKey key) {
    final removed = _entries.remove(key);
    _lastUsed.remove(key);
    if (removed != null) _bytes -= removed.length;
  }

  void removeWhere(bool Function(ImageKey key) test) {
    final stale = _entries.keys.where(test).toList(growable: false);
    for (final key in stale) {
      remove(key);
    }
  }

  /// Trims this cache down to [maxBytes] by dropping least recently used
  /// entries first.
  void trimToBytes(int maxBytes) {
    while (_entries.isNotEmpty && _bytes > maxBytes) {
      final oldest = _entries.keys.first;
      remove(oldest);
    }
  }

  /// Trims this cache down to [maxEntries] by dropping least recently
  /// used entries first.
  void trimToEntries(int maxEntries) {
    while (_entries.length > maxEntries && _entries.isNotEmpty) {
      remove(_entries.keys.first);
    }
  }

  void pruneOlderThan(Duration ttl) {
    final cutoff = DateTime.now().subtract(ttl);
    final stale = _lastUsed.entries
        .where((entry) => entry.value.isBefore(cutoff))
        .map((entry) => entry.key)
        .toList(growable: false);
    for (final key in stale) {
      remove(key);
    }
  }

  void clear() {
    _entries.clear();
    _lastUsed.clear();
    _bytes = 0;
  }
}
