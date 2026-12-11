import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/storage_usage.dart';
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
}
