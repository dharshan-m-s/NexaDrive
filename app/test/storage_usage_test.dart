import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/storage_usage.dart';
import 'package:nexadrive/services/temp_cleanup.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';

class _FakePathProviderPlatform extends PathProviderPlatform {
  final Map<String, String> paths;

  _FakePathProviderPlatform(this.paths);

  @override
  Future<String?> getApplicationCachePath() async => paths['cache'];

  @override
  Future<String?> getApplicationSupportPath() async => paths['support'];

  @override
  Future<String?> getTemporaryPath() async => paths['temp'];
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    var base = Directory('/var/tmp');
    if (!await base.exists()) base = Directory.systemTemp;
    root = await base.createTemp('nexadrive-storage-test');
    PathProviderPlatform.instance = _FakePathProviderPlatform(<String, String>{
      'cache': '${root.path}/cache',
      'support': '${root.path}/support',
      'temp': '${root.path}/temp',
    });
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('measure classifies real files into the four categories', () async {
    final cache = Directory('${root.path}/cache');
    final support = Directory('${root.path}/support');
    final temp = Directory('${root.path}/temp');
    await cache.create(recursive: true);
    await support.create(recursive: true);
    await temp.create(recursive: true);
    await Directory('${cache.path}/thumbnails').create();
    await File('${cache.path}/thumbnails/t.jpg').writeAsString('12345');
    await File('${cache.path}/other.bin').writeAsString('123456789');
    await File('${support.path}/keep.txt').writeAsString('keep');
    await File('${temp.path}/.nexadrive-stage-abc').writeAsString('temp');

    final usage = await StorageUsageService.measure();
    final byId = {for (final e in usage.entries) e.id: e};
    expect(byId['thumbnail_cache']!.bytes, 5);
    expect(byId['thumbnail_cache']!.fileCount, 1);
    expect(byId['other_cache']!.bytes, 9);
    expect(byId['other_cache']!.fileCount, 1);
    expect(byId['temporary_files']!.bytes, 4);
    expect(byId['temporary_files']!.fileCount, 1);
    expect(byId['persistent_data']!.bytes, 4);
    expect(byId['persistent_data']!.fileCount, 1);
    expect(
      usage.totalBytes,
      byId.values.fold<int>(0, (s, e) => s + e.bytes),
    );
  });

  test(
      'clearRegenerableCache removes regenerable files but keeps persistent data',
      () async {
    final cache = Directory('${root.path}/cache');
    final support = Directory('${root.path}/support');
    final temp = Directory('${root.path}/temp');
    await cache.create(recursive: true);
    await support.create(recursive: true);
    await temp.create(recursive: true);
    await Directory('${cache.path}/thumbnails').create();
    await File('${cache.path}/thumbnails/t.jpg').writeAsString('12345');
    await File('${support.path}/keep.txt').writeAsString('keep');
    await File('${temp.path}/.nexadrive-stage-abc').writeAsString('temp');

    final usage = await StorageUsageService.measure();
    final keepFile = File('${support.path}/keep.txt');
    final keepSize = await keepFile.length();
    final before = usage.totalBytes;
    final freed = await StorageUsageService.clearRegenerableCache();
    expect(freed, before - keepSize);

    final after = await StorageUsageService.measure();
    expect(after.totalBytes, keepSize);
    expect(await File('${support.path}/keep.txt').exists(), isTrue);
    expect(await File('${cache.path}/thumbnails/t.jpg').exists(), isFalse);
  });
  test('clearRegenerableCache protects files owned by active operations',
      () async {
    final cache = Directory('${root.path}/cache');
    final support = Directory('${root.path}/support');
    final temp = Directory('${root.path}/temp');
    await cache.create(recursive: true);
    await support.create(recursive: true);
    await temp.create(recursive: true);
    await Directory('${cache.path}/thumbnails').create();
    await Directory('${cache.path}/nested').create();
    await File('${cache.path}/thumbnails/t.jpg').writeAsString('12345');
    await File('${cache.path}/thumbnails/active.jpg').writeAsString('active');
    await File('${cache.path}/other.bin').writeAsString('123456789');
    await File('${cache.path}/nested/inactive.txt').writeAsString('in');
    await File('${cache.path}/nested/keep.txt').writeAsString('keep');
    await File('${temp.path}/.nexadrive-stage-abc').writeAsString('temp');
    await File('${temp.path}/.nexadrive-stage-active').writeAsString('act');
    await File('${support.path}/keep.txt').writeAsString('keep');

    TempCleanup.registerActive('${cache.path}/thumbnails/active.jpg');
    TempCleanup.registerActive('${cache.path}/nested/keep.txt');
    TempCleanup.registerActive('${temp.path}/.nexadrive-stage-active');

    final freed = await StorageUsageService.clearRegenerableCache();

    // Active files survive.
    expect(await File('${cache.path}/thumbnails/active.jpg').exists(), isTrue);
    expect(await File('${cache.path}/nested/keep.txt').exists(), isTrue);
    expect(await File('${temp.path}/.nexadrive-stage-active').exists(), isTrue);
    // Inactive regenerable files are removed.
    expect(await File('${cache.path}/thumbnails/t.jpg').exists(), isFalse);
    expect(await File('${cache.path}/other.bin').exists(), isFalse);
    expect(await File('${cache.path}/nested/inactive.txt').exists(), isFalse);
    expect(await File('${temp.path}/.nexadrive-stage-abc').exists(), isFalse);
    // Persistent data survives.
    expect(await File('${support.path}/keep.txt').exists(), isTrue);
    // The nested directory survives because it contains an active file.
    expect(await Directory('${cache.path}/nested').exists(), isTrue);

    // Freed bytes match exactly the removed files (5 + 9 + 2 + 4).
    expect(freed, 20);
  });

  test('freed byte count matches the actual disk change', () async {
    final cache = Directory('${root.path}/cache');
    final support = Directory('${root.path}/support');
    final temp = Directory('${root.path}/temp');
    await cache.create(recursive: true);
    await support.create(recursive: true);
    await temp.create(recursive: true);
    await File('${cache.path}/a.bin').writeAsString('123456789');
    await Directory('${cache.path}/sub').create();
    await File('${cache.path}/sub/b.bin').writeAsString('x');
    await File('${temp.path}/.nexadrive-stage-abc').writeAsString('temp');
    await File('${support.path}/keep.txt').writeAsString('keep');

    final before = await StorageUsageService.measure();
    final beforeTotal = before.totalBytes;
    final freed = await StorageUsageService.clearRegenerableCache();
    final after = await StorageUsageService.measure();

    // before: 9 (a.bin) + 1 (sub/b.bin) + 4 (temp) + 4 (keep.txt) = 18
    expect(beforeTotal, 18);
    expect(freed, 14);
    expect(after.totalBytes, 4);
    expect(await File('${support.path}/keep.txt').exists(), isTrue);
  });
}
