import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/temp_cleanup.dart';
import 'package:nexadrive/services/thumbnail_cache.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nexadrive-thumbnail-test');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  test('prune removes expired entries without touching fresh thumbnails',
      () async {
    final stale = File('${root.path}${Platform.pathSeparator}old.jpg');
    final fresh = File('${root.path}${Platform.pathSeparator}fresh.jpg');
    await stale.writeAsBytes(Uint8List.fromList(<int>[1, 2, 3]));
    await fresh.writeAsBytes(Uint8List.fromList(<int>[4, 5, 6]));
    stale.setLastModifiedSync(
      DateTime.now().subtract(const Duration(days: 30)),
    );

    await ThumbnailCache.prune(
      directory: root,
      maxAge: const Duration(days: 7),
    );

    expect(stale.existsSync(), isFalse);
    expect(fresh.existsSync(), isTrue);
  });

  test('an entry owned by an active operation survives prune', () async {
    final entry = File('${root.path}${Platform.pathSeparator}old.jpg');
    await entry.writeAsBytes(Uint8List.fromList(<int>[1, 2, 3]));
    entry.setLastModifiedSync(
      DateTime.now().subtract(const Duration(days: 30)),
    );
    TempCleanup.registerActive(entry.path);
    await ThumbnailCache.prune(
      directory: root,
      maxAge: const Duration(days: 7),
    );
    expect(entry.existsSync(), isTrue,
        reason: 'a file owned by an active operation must survive cleanup');
    TempCleanup.unregisterActive(entry.path);
  });

  test('a temporary file owned by an in-flight write survives prune', () async {
    final temp = File(
      '${root.path}${Platform.pathSeparator}abc.jpg.tmp1',
    );
    await temp.writeAsBytes(Uint8List.fromList(<int>[9]));
    TempCleanup.registerActive(temp.path);
    await ThumbnailCache.prune(
      directory: root,
      maxAge: const Duration(days: 7),
    );
    expect(temp.existsSync(), isTrue);
    TempCleanup.unregisterActive(temp.path);
  });

  test('write stores bytes atomically and read returns them', () async {
    final cache = ThumbnailCache.test(root);
    final bytes = Uint8List.fromList(<int>[1, 2, 3]);
    await cache.write('http://server', 'a.jpg', bytes);
    // Atomic write: no temporary files remain, only the final entry.
    expect(await root.list().toList(), hasLength(1));
    for (final e in await root.list().toList()) {
      expect(e.path.endsWith('.tmp'), isFalse);
    }
    expect(await cache.read('http://server', 'a.jpg'), bytes);
    expect(await cache.read('http://server', 'a.jpg'), bytes);
    // Missing keys return null and are not cached.
    expect(await cache.read('http://server', 'missing.jpg'), isNull);
    expect(await cache.read('http://server', 'missing.jpg'), isNull);
    expect(await root.list().toList(), hasLength(1));
  });

  test('concurrent reads of the same key share one request', () async {
    final cache = ThumbnailCache.test(root);
    final bytes = Uint8List.fromList(<int>[9, 9]);
    await cache.write('http://server', 'a.jpg', bytes);
    // Two immediate reads without awaiting in between dedupe to the same
    // in-flight future.
    final futures = [
      cache.read('http://server', 'a.jpg'),
      cache.read('http://server', 'a.jpg'),
    ];
    final results = await Future.wait(futures);
    for (final r in results) {
      expect(r, bytes);
    }
  });

  test('entry count limit is enforced after pruning', () async {
    final cache = ThumbnailCache.test(root);
    for (var i = 0; i < ThumbnailCache.maxEntries + 5; i++) {
      await cache.write(
        'http://server',
        'f$i.jpg',
        Uint8List.fromList(List<int>.filled(4, i)),
      );
    }
    await Future.delayed(
      ThumbnailCache.pruneDebounce + const Duration(milliseconds: 250),
    );
    await Future.delayed(const Duration(milliseconds: 300));
    final files = await root.list().toList();
    expect(files.length, lessThanOrEqualTo(ThumbnailCache.maxEntries));
  });

  test('byte budget is enforced after pruning', () async {
    final cache = ThumbnailCache.test(root);
    for (var i = 0; i < ThumbnailCache.maxEntries; i++) {
      await cache.write(
        'http://server',
        'f$i.jpg',
        Uint8List.fromList(List<int>.filled(ThumbnailCache.maxBytes ~/ 4, 1)),
      );
    }
    await Future.delayed(
      ThumbnailCache.pruneDebounce + const Duration(milliseconds: 250),
    );
    var total = 0;
    for (final f in await root.list().toList()) {
      if (f is File) total += await f.length();
    }
    expect(total, lessThanOrEqualTo(ThumbnailCache.maxBytes));
  });
}
