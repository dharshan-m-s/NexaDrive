import 'dart:async';

import 'cache_policy.dart';
import 'image_pipeline.dart';
import 'temp_cleanup.dart';
import 'thumbnail_cache.dart';
import 'upload_manager.dart';
import '../update/update_downloader.dart';

/// Periodic janitor for every regenerable cache the app owns.
///
/// It is deliberately additive to explicit invalidation: delete/rename/logout
/// still clear caches immediately, while this sweep guarantees that stale bytes
/// disappear even when a screen is never opened again. Durable state (sessions,
/// sync baselines, transfer queues, update preferences) is never touched.
class CacheMaintenance {
  CacheMaintenance._();

  static const Duration interval = Duration(hours: 1);

  static Timer? _timer;
  static bool _sweeping = false;

  /// Loads the selected retention and starts the hourly sweep.
  static Future<void> start() async {
    await CachePolicy.load();
    await sweep();
    _timer?.cancel();
    _timer = Timer.periodic(interval, (_) => unawaited(sweep()));
  }

  /// Re-prunes immediately after the user changes the retention setting.
  static Future<void> applySelection() => sweep();

  static Future<void> sweep() async {
    if (_sweeping) return;
    _sweeping = true;
    try {
      // Decoded frames can always be rebuilt from the byte caches. Never
      // call `clearLiveImages()` here: that would detach images currently
      // on screen. Flutter's own image cache eviction (via
      // PaintingBinding.instance.imageCache) already reclaims memory under
      // its own limits; clearing it on a timer would needlessly re-decode
      // every visible image.
      ImageRepository.pruneAll();
      ImageRepository.enforceGlobalMemoryBudget();
      await Future.wait<void>(<Future<void>>[
        TempCleanup.sweep(maxAge: CachePolicy.tempTtl),
        ThumbnailCache.prune(maxAge: CachePolicy.current.value),
        UpdateCache.prune(maxAge: CachePolicy.current.value),
        UploadManager.liveCurrent?.pruneScratchFiles() ?? Future<void>.value(),
      ]);
    } catch (_) {
      // Cache cleanup is best-effort and must never break the running app.
    } finally {
      _sweeping = false;
    }
  }

  static void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
