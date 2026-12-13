import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/temp_cleanup.dart';
import 'package:nexadrive/services/upload_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late File journal;
  late UploadManager manager;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nexadrive-upload-temp-test');
    journal = File('${root.path}/queue.jsonl');
    manager = UploadManager.forTesting(journal);
    await manager.ready;
  });

  tearDown(() async {
    manager.dispose();
    if (await root.exists()) await root.delete(recursive: true);
  });

  UploadSource tempSource(File sourceFile) {
    return UploadSource(
      path: sourceFile.path,
      name: 'src.bin',
      size: 4,
      temporary: true,
    );
  }

  test('an active temporary upload source survives cleanup', () async {
    final sourceFile = File('${root.path}/.nexadrive-stage-src.bin');
    await sourceFile.writeAsBytes(List<int>.filled(4, 1));
    final id = await manager.enqueue(tempSource(sourceFile), 'Camera');
    final item = manager.items().single;
    expect(item.temporarySource, isTrue);
    expect(TempCleanup.isActive(sourceFile.path), isTrue);

    // A prefix sweep must not delete a file a queued upload still owns.
    await TempCleanup.sweepPrefixes(root, maxAge: Duration.zero);
    expect(sourceFile.existsSync(), isTrue);

    // Safe deletion also refuses the active path.
    expect(await SafeDeleter.deleteFileIfEligible(sourceFile), isFalse);
    expect(sourceFile.existsSync(), isTrue);

    // Cancelling removes the app-owned source and unregisters it.
    await manager.cancel(id);
    expect(sourceFile.existsSync(), isFalse);
    expect(TempCleanup.isActive(sourceFile.path), isFalse);
  });

  test('a paused temporary upload source stays active', () async {
    final sourceFile = File('${root.path}/.nexadrive-stage-src.bin');
    await sourceFile.writeAsBytes(List<int>.filled(4, 1));
    final id = await manager.enqueue(tempSource(sourceFile), 'Camera');
    await manager.pause(id);
    expect(TempCleanup.isActive(sourceFile.path), isTrue);
    expect(sourceFile.existsSync(), isTrue);
  });
}
