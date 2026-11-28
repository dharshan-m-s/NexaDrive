import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// User-selected lifetime for regenerable caches.
///
/// This intentionally excludes durable state: session/profile values, sync
/// baselines, Android backup state, transfer queues and update check timestamps
/// must survive until the user explicitly clears them. Only bytes that can be
/// re-downloaded or recreated are governed by this policy.
class CachePolicy {
  CachePolicy._();

  static const String key = 'nexadrive.cache.retention_hours';
  static const Duration defaultRetention = Duration(days: 7);

  /// Values offered in Settings. Shorter values free storage sooner but make
  /// more network requests; longer values favour offline reuse.
  static const List<Duration> options = <Duration>[
    Duration(hours: 1),
    Duration(hours: 6),
    Duration(hours: 24),
    Duration(days: 7),
    Duration(days: 30),
  ];

  static final ValueNotifier<Duration> current =
      ValueNotifier<Duration>(defaultRetention);

  static Future<Duration> load({SharedPreferences? prefs}) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    final hours = store.getInt(key);
    final selected = hours != null && hours > 0 && hours <= 24 * 30
        ? Duration(hours: hours)
        : defaultRetention;
    current.value = selected;
    return selected;
  }

  static Future<void> setRetention(
    Duration retention, {
    SharedPreferences? prefs,
  }) async {
    final store = prefs ?? await SharedPreferences.getInstance();
    final hours = retention.inHours < 1 ? 1 : retention.inHours;
    await store.setInt(key, hours);
    current.value = Duration(hours: hours);
  }

  static String label(Duration retention) {
    if (retention.inHours < 24) return '${retention.inHours} hours';
    final days = retention.inDays;
    return days == 1 ? '1 day' : '$days days';
  }

  /// In-memory byte caches are kept much shorter than disk caches: they can be
  /// refilled from disk, and large originals are expensive to retain.
  static Duration get thumbnailMemoryTtl =>
      capped(current.value, const Duration(hours: 6));

  static Duration get originalMemoryTtl =>
      capped(current.value, const Duration(minutes: 30));

  static Duration get failureMemoryTtl =>
      capped(current.value, const Duration(minutes: 15));

  /// Temp files are crash residue, not offline content. Even with a long cache
  /// retention they never live longer than one day.
  static Duration get tempTtl =>
      capped(current.value, const Duration(hours: 24));

  static Duration capped(Duration value, Duration maximum) =>
      value < maximum ? value : maximum;

  @visibleForTesting
  static void resetForTesting() => current.value = defaultRetention;
}
