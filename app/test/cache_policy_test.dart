import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/cache_policy.dart';
import 'package:nexadrive/services/timed_flag_set.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  tearDown(() => CachePolicy.resetForTesting());

  test('invalid stored retention values fall back to the safe default',
      () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      CachePolicy.key: 24 * 30 + 1,
    });
    expect(await CachePolicy.load(), CachePolicy.defaultRetention);
    expect(CachePolicy.current.value, CachePolicy.defaultRetention);
  });

  test('stored retention is loaded and derived TTLs stay short', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      CachePolicy.key: 6,
    });
    expect(await CachePolicy.load(), const Duration(hours: 6));
    expect(CachePolicy.thumbnailMemoryTtl, const Duration(hours: 6));
    expect(CachePolicy.originalMemoryTtl, const Duration(minutes: 30));
    expect(CachePolicy.failureMemoryTtl, const Duration(minutes: 15));
    expect(CachePolicy.tempTtl, const Duration(hours: 6));
  });

  test('selection clamps below one hour and persists', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await CachePolicy.setRetention(const Duration(minutes: 5));
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getInt(CachePolicy.key), 1);
    expect(CachePolicy.current.value, const Duration(hours: 1));
    expect(CachePolicy.label(const Duration(days: 1)), '1 day');
  });

  test('timed negative flags expire after the selected lifetime', () async {
    final flags = TimedFlagSet<String>(ttl: const Duration(milliseconds: 1));
    flags.add('photo.jpg');
    expect(flags.contains('photo.jpg'), isTrue);
    await Future<void>.delayed(const Duration(milliseconds: 5));
    expect(flags.contains('photo.jpg'), isFalse);
  });
}
