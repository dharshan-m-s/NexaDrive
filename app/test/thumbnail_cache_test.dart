import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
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
}
