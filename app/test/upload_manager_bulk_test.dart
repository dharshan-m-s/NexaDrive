import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/upload_item.dart';
import 'package:nexadrive/services/upload_manager.dart';
import 'package:nexadrive/services/upload_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;
  late File journal;
  late UploadManager manager;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nexadrive-queue-test');
    journal = File('${root.path}/queue.jsonl');
    manager = UploadManager.forTesting(journal);
    await manager.ready;
  });

  tearDown(() async {
    manager.dispose();
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<List<String>> enqueueFiles(int count) async {
    final sources = <UploadSource>[];
    for (var i = 0; i < count; i++) {
      final file = File('${root.path}/file-$i.bin');
      await file.writeAsBytes(List<int>.filled(8, i));
      sources.add(UploadSource(
        path: file.path,
        name: 'file-$i.bin',
        size: 8,
      ));
    }
    return manager.enqueueAll(sources, 'Camera');
  }

  test('pause all holds every waiting transfer and resume all restarts them',
      () async {
    await enqueueFiles(3);

    expect(await manager.pauseAll(), 3);
    expect(
      manager
          .items()
          .every((UploadItem item) => item.state == UploadState.paused),
      isTrue,
    );

    // A second pause is a no-op, not a second state transition.
    expect(await manager.pauseAll(), 0);

    expect(await manager.resumeAll(), 3);
    expect(
      manager
          .items()
          .every((UploadItem item) => item.state == UploadState.queued),
      isTrue,
    );
  });

  test('completed transfers do not survive a queue restore', () async {
    final now = DateTime(2026, 11, 20, 9);
    final done = UploadItem(
      id: 'done-1',
      localPath: '${root.path}/done.jpg',
      name: 'done.jpg',
      folder: '',
      size: 16,
      transferred: 16,
      state: UploadState.completed,
      error: null,
      attempts: 0,
      temporarySource: false,
      createdAt: now,
      updatedAt: now,
    );
    final active = UploadItem(
      id: 'active-1',
      localPath: '${root.path}/active.jpg',
      name: 'active.jpg',
      folder: '',
      size: 16,
      transferred: 0,
      state: UploadState.queued,
      error: null,
      attempts: 0,
      temporarySource: false,
      createdAt: now,
      updatedAt: now,
    );
    await UploadStore(journal).appendAll([done, active]);

    final restored = UploadManager.forTesting(journal);
    addTearDown(restored.dispose);
    await restored.ready;

    expect(
      restored.items().map((item) => item.id),
      <String>['active-1'],
      reason: 'a finished transfer is a transient status, not queue history',
    );
    final persisted = await UploadStore(journal).load();
    expect(persisted.map((item) => item.id), <String>['active-1']);
  });

  test('cancelled queued uploads leave no per-transfer bookkeeping', () async {
    await enqueueFiles(5);
    final ids = manager.items().map((item) => item.id).toList(growable: false);

    for (final id in ids) {
      await manager.cancel(id);
    }

    expect(manager.items().every((item) => item.state == UploadState.cancelled),
        isTrue);
    expect(manager.debugPendingBookkeeping, 0,
        reason: 'completed and cancelled ids must not be retained in maps');
  });

  test('delete all empties the in-memory queue and the journal', () async {
    await enqueueFiles(4);
    expect(manager.items(), hasLength(4));

    expect(await manager.removeAll(), 4);
    expect(manager.items(), isEmpty);
    expect(manager.pendingCount, 0);

    // A new manager reading the same journal must see nothing either.
    final reloaded = await UploadStore(journal).load();
    expect(reloaded, isEmpty);
  });

  test('private staged share sources are journaled and deduplicated', () async {
    final staged = File('${root.path}/shared-original.mp4');
    await staged.writeAsBytes(List<int>.filled(16, 7));
    final source = UploadSource(
      path: staged.path,
      name: 'shared-original.mp4',
      size: 16,
      temporary: true,
    );

    final firstId = await manager.enqueue(source, '');
    final duplicateId = await manager.enqueue(source, '');

    expect(duplicateId, firstId);
    expect(manager.items(), hasLength(1));
    expect(manager.items().single.temporarySource, isTrue);

    final restored = await UploadStore(journal).load();
    expect(restored.single.localPath, staged.path);
    expect(restored.single.temporarySource, isTrue);
  });

  test(
    'enqueue revives a previously failed source instead of returning a dead id',
    () async {
      final sourceFile = File('${root.path}/retry-source.bin');
      await sourceFile.writeAsBytes(List<int>.filled(8, 3));
      final failed = UploadItem(
        id: 'previous-failed-upload',
        localPath: sourceFile.path,
        name: 'retry-source.bin',
        folder: 'Camera',
        size: 8,
        transferred: 0,
        state: UploadState.failed,
        error: 'Temporary provider failure',
        attempts: 1,
        temporarySource: false,
        createdAt: DateTime.now(),
        updatedAt: DateTime.now(),
      );
      await UploadStore(journal).appendAll([failed]);

      manager.dispose();
      manager = UploadManager.forTesting(journal);
      await manager.ready;

      final id = await manager.enqueue(
        UploadSource(path: sourceFile.path, name: 'retry-source.bin', size: 8),
        'Camera',
      );

      expect(id, 'previous-failed-upload');
      expect(manager.item(id)?.state, UploadState.queued);
      expect(manager.item(id)?.error, isNull);
    },
  );

  test('folder sources keep only the document URI, not copied bytes', () async {
    const uri = 'content://com.android.providers.downloads.documents/tree/x';
    final id = await manager.enqueue(
      const UploadSource(
        path: uri,
        sourceUri: uri,
        name: 'photo.jpg',
        size: 123,
        relativePath: '2026/photo.jpg',
      ),
      'Camera',
    );

    final item =
        manager.items().singleWhere((UploadItem entry) => entry.id == id);
    expect(item.sourceUri, uri);
    expect(item.localPath, uri);
    expect(item.folder, 'Camera/2026');
    expect(item.temporarySource, isFalse);

    final reloaded = await UploadStore(journal).load();
    expect(reloaded.single.sourceUri, uri);
  });
}
