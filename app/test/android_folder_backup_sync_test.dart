import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/android_folder_backup.dart';
import 'package:nexadrive/services/api.dart';
import 'package:nexadrive/services/upload_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_folder_backup.dart';

const _foldersKey = 'android_sync_folders_v2';
const _stateKey = 'android_sync_backup_state_v1';
const _lastSyncKey = 'android_sync_last_backup_at_v1';
const _resultsKey = 'android_sync_folder_results_v1';

/// Builds documents whose names sort naturally, with stable ids and
/// timestamps, so fingerprint reuse is testable across runs.
List<FakeDoc> docsFor(int count, {String prefix = 'file'}) {
  return List<FakeDoc>.generate(count, (index) {
    final name = '$prefix-${index.toString().padLeft(4, '0')}.txt';
    return FakeDoc(
      'nested/$name',
      bytes: utf8.encode('content of $name'),
      id: 'id-$prefix-$index',
      lastModified: 2000 + index,
    );
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory temp;
  late FakeFolderChannel channel;
  late FakeBackupServer server;
  late Api api;
  late AndroidFolderBackup backup;
  late UploadManager manager;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    temp = await Directory.systemTemp.createTemp('nexa-folder-backup-');
    channel = FakeFolderChannel();
    server = FakeBackupServer();
    api = server.api();
    manager = await installTestUploadManager(temp);
    backup = AndroidFolderBackup(api);
  });

  tearDown(() async {
    manager.dispose();
    channel.dispose();
    // Some uploads flush after the test body; the temp dir is disposable,
    // so retry a short time before giving up.
    if (await temp.exists()) {
      for (var attempt = 0; attempt < 50; attempt++) {
        try {
          await temp.delete(recursive: true);
          break;
        } catch (_) {
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }
    }
  });

  Future<void> configure(
    List<FakeTree> trees, {
    List<String>? names,
    List<String>? remoteNames,
  }) async {
    for (final tree in trees) {
      channel.addTree(tree);
    }
    final records = <Map<String, String>>[
      for (var i = 0; i < trees.length; i++)
        <String, String>{
          'uri': trees[i].uri,
          'name': names?[i] ?? trees[i].name,
          'remoteName': remoteNames?[i] ?? trees[i].name,
        },
    ];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_foldersKey, folderRecordsJson(records));
    await prefs.setString('android_sync_backup_state_format_v2', '2');
  }

  Future<FolderBackupResult> runSync({bool forceHash = false}) => backup.sync(
        forceHash: forceHash,
        deviceId: 'device-1',
        deviceName: 'test',
        platform: 'android',
      );

  FolderSyncStats only(FolderBackupResult result) {
    expect(result.folders, hasLength(1));
    return result.folders.single;
  }

  group('large folders', () {
    test('444-file folder uploads and verifies all 444', () async {
      final tree = FakeTree('content://tree/444', 'Camera', docsFor(444));
      await configure([tree]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.scanComplete, isTrue);
      expect(stats.discovered, 444);
      expect(stats.validFiles, 444);
      expect(stats.uploaded, 444);
      expect(stats.failed, 0);
      expect(stats.pending, 0);
      expect(stats.complete, isTrue, reason: stats.issues.join('\n'));
      expect(server.files, hasLength(444),
          reason: 'every discovered file must exist on the server');
      expect(result.errors, 0);
      final sample = server.files['Camera/nested/file-0443.txt'];
      expect(sample, isNotNull);
      expect(FakeBackupServer.sha(sample!),
          FakeBackupServer.sha(utf8.encode('content of file-0443.txt')));
    });

    test('700-file folder uploads and verifies all 700', () async {
      final tree = FakeTree(
          'content://tree/700', 'Videos', docsFor(700, prefix: 'clip'));
      await configure([tree]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.discovered, 700);
      expect(stats.validFiles, 700);
      expect(stats.uploaded, 700);
      expect(stats.complete, isTrue, reason: stats.issues.join('\n'));
      expect(server.files, hasLength(700));
    });

    test('a 1,000-file folder keeps reads bounded and finishes', () async {
      final tree = FakeTree(
          'content://tree/1000', 'Bulk', docsFor(1000, prefix: 'bulk'));
      await configure([tree]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.uploaded, 1000);
      expect(stats.complete, isTrue);
      expect(channel.maxOpenSessions, lessThanOrEqualTo(5),
          reason: 'concurrent provider streams must stay bounded');
    }, timeout: const Timeout(Duration(minutes: 2)));

    test('a repeated sync of unchanged files uploads nothing', () async {
      await configure([
        FakeTree('content://tree/again', 'Docs', docsFor(6, prefix: 'same')),
      ]);
      await runSync();
      final chunksAfterFirst = server.chunkCalls;

      final second = await runSync();

      expect(second.uploaded, 0);
      expect(only(second).unchanged, 6);
      expect(only(second).complete, isTrue);
      expect(server.chunkCalls, chunksAfterFirst);
      expect(server.uploadOrder, hasLength(6));
    });
  });

  group('multi-folder orchestration', () {
    test('three configured folders are all scanned and synced', () async {
      await configure([
        FakeTree('content://a', 'FolderA', docsFor(5, prefix: 'a')),
        FakeTree('content://b', 'FolderB', docsFor(7, prefix: 'b')),
        FakeTree('content://c', 'FolderC', docsFor(3, prefix: 'c')),
      ]);

      final result = await runSync();

      expect(result.folders, hasLength(3));
      expect(result.folders.map((f) => f.name),
          containsAll(<String>['FolderA', 'FolderB', 'FolderC']));
      expect(result.folders.every((f) => f.complete), isTrue);
      expect(result.uploaded, 15);
      expect(server.folders,
          containsAll(<String>['FolderA', 'FolderB', 'FolderC']));
      expect(server.files.keys.where((p) => p.startsWith('FolderA/')),
          hasLength(5));
      expect(server.files.keys.where((p) => p.startsWith('FolderB/')),
          hasLength(7));
      expect(server.files.keys.where((p) => p.startsWith('FolderC/')),
          hasLength(3));
    });

    test('folder 1 failing does not stop folders 2 and 3', () async {
      await configure([
        FakeTree('content://a', 'FolderA', docsFor(2, prefix: 'a')),
        FakeTree('content://b', 'FolderB', docsFor(2, prefix: 'b')),
        FakeTree('content://c', 'FolderC', docsFor(2, prefix: 'c')),
      ]);
      channel.listErrors['content://a'] = 'provider_failed';

      final result = await runSync();

      expect(result.folders, hasLength(3));
      expect(result.folders[0].complete, isFalse);
      expect(result.folders[0].error, isNotNull);
      expect(result.folders[1].complete, isTrue);
      expect(result.folders[2].complete, isTrue);
      expect(server.files.keys.where((p) => p.startsWith('FolderB/')),
          hasLength(2));
      expect(server.files.keys.where((p) => p.startsWith('FolderC/')),
          hasLength(2));
    });

    test('folder 2 failing does not stop folders 1 and 3', () async {
      await configure([
        FakeTree('content://a', 'FolderA', docsFor(2, prefix: 'a')),
        FakeTree('content://b', 'FolderB', docsFor(2, prefix: 'b')),
        FakeTree('content://c', 'FolderC', docsFor(2, prefix: 'c')),
      ]);
      channel.listErrors['content://b'] = 'provider_failed';

      final result = await runSync();

      expect(result.folders[0].complete, isTrue);
      expect(result.folders[1].complete, isFalse);
      expect(result.folders[2].complete, isTrue);
      expect(server.files.keys.where((p) => p.startsWith('FolderA/')),
          hasLength(2));
      expect(server.files.keys.where((p) => p.startsWith('FolderC/')),
          hasLength(2));
    });

    test('identical display names with different URIs stay independent',
        () async {
      await configure(
        [
          FakeTree('content://one', 'Camera', docsFor(2, prefix: 'one')),
          FakeTree('content://two', 'Camera', docsFor(3, prefix: 'two')),
          FakeTree('content://three', 'Camera', docsFor(4, prefix: 'three')),
        ],
        names: const <String>['Camera', 'Camera', 'Camera'],
        remoteNames: const <String>['Camera', 'Camera 2', 'Camera 3'],
      );

      final result = await runSync();

      expect(result.folders, hasLength(3));
      expect(result.folders.map((f) => f.uri).toSet(), hasLength(3));
      expect(result.folders.every((f) => f.complete), isTrue);
      expect(server.files.keys.where((p) => p.startsWith('Camera/')),
          hasLength(2));
      expect(server.files.keys.where((p) => p.startsWith('Camera 2/')),
          hasLength(3));
      expect(server.files.keys.where((p) => p.startsWith('Camera 3/')),
          hasLength(4));
    });

    test('a folder with no changes does not block other folders', () async {
      await configure([
        FakeTree('content://a', 'FolderA', docsFor(2, prefix: 'a')),
        FakeTree('content://b', 'FolderB', docsFor(2, prefix: 'b')),
      ]);
      await runSync();

      final treeB = channel.trees['content://b']!;
      treeB.docs.add(FakeDoc('nested/new.txt',
          bytes: utf8.encode('new'), id: 'id-b-new', lastModified: 9000));

      final second = await runSync();

      expect(second.folders[0].unchanged, 2);
      expect(second.folders[1].uploaded, 1);
      expect(second.folders.every((f) => f.complete), isTrue);
    });

    test('three folders survive a restart and keep their records', () async {
      await configure([
        FakeTree('content://a', 'A', docsFor(1, prefix: 'a')),
        FakeTree('content://b', 'B', docsFor(1, prefix: 'b')),
        FakeTree('content://c', 'C', docsFor(1, prefix: 'c')),
      ]);
      await runSync();

      // A new engine instance, as after an app restart.
      final restarted = AndroidFolderBackup(api);
      final records = await restarted.folderRecords();
      final results = await restarted.lastFolderResults();

      expect(records, hasLength(3));
      expect(records.map((r) => r['uri']).toSet(), hasLength(3));
      expect(results, hasLength(3));
      expect(results.every((r) => r.complete), isTrue);
      expect(await restarted.lastSyncAt(), isNotNull);
    });

    test('concurrent sync requests collapse into one run', () async {
      await configure([
        FakeTree('content://a', 'A', docsFor(3, prefix: 'a')),
      ]);

      final results = await Future.wait([runSync(), runSync()]);

      expect(server.manifestCalls, 1);
      expect(results[0].uploaded, 3);
      expect(results[1].uploaded, 3);
      expect(server.uploadOrder, hasLength(3));
      expect(server.files, hasLength(3));
    });

    test('removing and re-adding folder 2 keeps folders 1 and 3 intact',
        () async {
      await configure([
        FakeTree('content://a', 'FolderA', docsFor(2, prefix: 'a')),
        FakeTree('content://b', 'FolderB', docsFor(2, prefix: 'b')),
        FakeTree('content://c', 'FolderC', docsFor(2, prefix: 'c')),
      ]);
      await runSync();

      await backup.removeFolder('content://b');
      var records = await backup.folderRecords();
      expect(records.map((r) => r['uri']), isNot(contains('content://b')));
      expect(records, hasLength(2));

      channel.pickQueue.add('content://b');
      await backup.pickAndAddFolder();
      records = await backup.folderRecords();
      expect(records, hasLength(3));

      final second = await runSync();
      final a = second.folders.firstWhere((f) => f.name == 'FolderA');
      final c = second.folders.firstWhere((f) => f.name == 'FolderC');
      expect(a.uploaded, 0);
      expect(c.uploaded, 0);
      expect(a.complete && c.complete, isTrue);
    });
  });

  group('scan correctness', () {
    test('a genuinely empty folder completes successfully', () async {
      await configure(
          [FakeTree('content://empty', 'Empty', const <FakeDoc>[])]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.scanComplete, isTrue);
      expect(stats.validFiles, 0);
      expect(stats.complete, isTrue);
      expect(await backup.lastSyncAt(), isNotNull);
    });

    test('an incomplete native scan is never reported as success', () async {
      await configure([
        FakeTree('content://partial', 'Partial', docsFor(2),
            scanComplete: false),
      ]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isFalse);
      expect(stats.error, isNotNull);
      expect(server.files, isEmpty);
      expect(await backup.lastSyncAt(), isNull);
    });

    test('unknown size is resolved instead of rejecting the file', () async {
      await configure([
        FakeTree('content://unknown', 'Unknown', <FakeDoc>[
          FakeDoc('unknown.bin',
              bytes: List<int>.filled(32, 7),
              id: 'id-unknown',
              lastModified: 1000,
              reportedSize: -1),
        ]),
      ]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isTrue, reason: stats.issues.join('\n'));
      expect(stats.uploaded, 1);
      expect(server.files['Unknown/unknown.bin'], hasLength(32));
    });

    test('an unresolvable size is reported as a failure, not skipped',
        () async {
      await configure([
        FakeTree('content://nosize', 'NoSize', <FakeDoc>[
          FakeDoc('mystery.bin',
              bytes: List<int>.filled(8, 1),
              id: 'id-nosize',
              reportedSize: -1,
              sizeResolvable: false),
          FakeDoc('ok.txt', bytes: utf8.encode('ok'), id: 'id-ok'),
        ]),
      ]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isFalse);
      expect(stats.failed, 1);
      expect(stats.uploaded, 1, reason: 'the good file still uploads');
      expect(stats.issues.join(' '), contains('mystery.bin'));
      expect(server.files.keys, contains('NoSize/ok.txt'));
      expect(server.files.keys, isNot(contains('NoSize/mystery.bin')));
    });

    test('an unreadable document does not silently disappear', () async {
      await configure([
        FakeTree('content://unreadable', 'Bad', <FakeDoc>[
          FakeDoc('broken.txt',
              bytes: utf8.encode('cannot read'),
              id: 'id-broken',
              readFails: true),
        ]),
      ]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isFalse);
      expect(stats.failed, 1);
      expect(stats.issues.join(' '), contains('broken.txt'));
      expect(server.files, isEmpty);
    });

    test('duplicate destination paths are reported, not silently merged',
        () async {
      final tree = FakeTree('content://dups', 'Dups', <FakeDoc>[
        FakeDoc('same.txt', bytes: utf8.encode('one'), id: 'id-1'),
        FakeDoc('same.txt', bytes: utf8.encode('two'), id: 'id-2'),
      ]);
      await configure([tree]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.skipped, 1);
      expect(stats.complete, isFalse);
      expect(stats.issues.join(' '), contains('same backup path'));
      expect(server.files, hasLength(1));
    });

    test('nested folders, Unicode and special characters keep their paths',
        () async {
      await configure([
        FakeTree('content://names', 'Names', <FakeDoc>[
          FakeDoc('Fotos 2024/Ünïcode — café.txt',
              bytes: utf8.encode('unicode'), id: 'id-u', lastModified: 1200),
          FakeDoc('a/b/c/deep file #1.txt',
              bytes: utf8.encode('deep'), id: 'id-d', lastModified: 1300),
          FakeDoc('empty.txt', bytes: const <int>[], id: 'id-e'),
        ]),
      ]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isTrue, reason: stats.issues.join('\n'));
      expect(
          server.files.keys, contains('Names/Fotos 2024/Ünïcode — café.txt'));
      expect(server.files.keys, contains('Names/a/b/c/deep file #1.txt'));
      expect(server.files['Names/empty.txt'], isEmpty);
      expect(server.folders, contains('Names/a/b/c'));
    });

    test('a scan-level error marks the folder incomplete', () async {
      await configure([
        FakeTree(
          'content://scanerr',
          'ScanErr',
          <FakeDoc>[
            FakeDoc('fine.txt', bytes: utf8.encode('fine'), id: 'id-f'),
          ],
          scanErrors: <Map<String, String>>[
            <String, String>{'path': 'lost.txt', 'reason': 'no display name'},
          ],
          extraSkipped: 1,
        ),
      ]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.scanErrors, 1);
      expect(stats.skipped, 1);
      expect(stats.complete, isFalse);
    });
  });

  group('upload integrity', () {
    test('a permanently failed upload is reported and retried', () async {
      await configure([
        FakeTree('content://fail', 'Fail', <FakeDoc>[
          FakeDoc('bad.txt', bytes: utf8.encode('bad'), id: 'id-bad'),
          FakeDoc('good.txt', bytes: utf8.encode('good'), id: 'id-good'),
        ]),
      ]);
      server.rejectChunkFor['bad.txt'] = 1;

      final first = await runSync();
      final firstStats = only(first);

      expect(firstStats.complete, isFalse);
      expect(firstStats.uploadErrors, greaterThanOrEqualTo(1));
      expect(firstStats.uploaded, 1);
      expect(server.files.keys, contains('Fail/good.txt'));
      expect(server.files.keys, isNot(contains('Fail/bad.txt')));

      final retry = await runSync();
      final retryStats = only(retry);
      expect(retryStats.complete, isTrue, reason: retryStats.issues.join('\n'));
      expect(server.files.keys, contains('Fail/bad.txt'));
      expect(server.files['Fail/bad.txt'], utf8.encode('bad'));
    });

    test('a paused upload cannot be marked synced', () async {
      await configure([
        FakeTree('content://pause', 'Pause', <FakeDoc>[
          FakeDoc('held.txt', bytes: utf8.encode('held'), id: 'id-held'),
        ]),
      ]);
      const sourceUri = 'content://pause/doc/id-held';
      final id = await manager.enqueue(
        const UploadSource(
          path: sourceUri,
          sourceUri: sourceUri,
          name: 'held.txt',
          size: 4,
        ),
        'Pause',
      );
      await manager.pause(id);

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isFalse);
      expect(stats.pending, 1);
      expect(stats.uploaded, 0);
      expect(server.files.keys, isNot(contains('Pause/held.txt')));
    });

    test('an interrupted multi-chunk upload resumes from the server offset',
        () async {
      final big = List<int>.generate(17 * 1024 * 1024, (i) => i % 251);
      await configure([
        FakeTree('content://big', 'Big', <FakeDoc>[
          FakeDoc('big.bin', bytes: big, id: 'id-big', lastModified: 5),
        ]),
      ]);
      server.transientOffsets[16 * 1024 * 1024] = 1;

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isTrue, reason: stats.issues.join('\n'));
      expect(server.files['Big/big.bin'], hasLength(big.length));
      expect(server.chunkOffsets.where((o) => o == 0), hasLength(1),
          reason: 'the upload must not restart from zero');
      expect(server.chunkOffsets, contains(16 * 1024 * 1024));
    });

    test('remote deletion after a backup triggers a re-upload', () async {
      await configure([
        FakeTree('content://remote', 'Remote', docsFor(2, prefix: 'r')),
      ]);
      await runSync();
      server.remoteDelete('Remote/nested/r-0000.txt');

      final second = await runSync();
      final stats = only(second);

      expect(stats.uploaded, 1);
      expect(stats.unchanged, 1);
      expect(stats.complete, isTrue);
      expect(server.files.keys, contains('Remote/nested/r-0000.txt'));
    });

    test('a remote file with different content is repaired', () async {
      await configure([
        FakeTree('content://repair', 'Repair', docsFor(1, prefix: 'x')),
      ]);
      await runSync();
      final path = 'Repair/nested/x-0000.txt';
      final expected = server.files[path]!;
      // Same size, different bytes: only a checksum comparison can notice.
      final tampered = List<int>.filled(expected.length, 65);
      server.put(path, tampered);

      final second = await runSync();

      expect(only(second).uploaded, 1);
      expect(server.files[path], expected);
      expect(server.files[path], isNot(tampered));
    });

    test('a partial folder failure stays incomplete with a result per folder',
        () async {
      await configure([
        FakeTree('content://p1', 'Good', docsFor(2, prefix: 'g')),
        FakeTree('content://p2', 'Half', <FakeDoc>[
          FakeDoc('ok.txt',
              bytes: utf8.encode('ok'), id: 'id-ok', lastModified: 1),
          FakeDoc('no.txt',
              bytes: utf8.encode('no'),
              id: 'id-no',
              lastModified: 2,
              readFails: true),
        ]),
      ]);

      final result = await runSync();

      expect(result.folders[0].complete, isTrue);
      expect(result.folders[1].complete, isFalse);
      expect(result.errors, 1);
      expect(result.error, isNotNull);
      expect(result.allSynced, isFalse);
      expect(await backup.lastSyncAt(), isNull);
    });
  });

  group('fingerprints, migration and local changes', () {
    test('re-selecting a folder migrates fingerprints and uploads nothing',
        () async {
      const oldUri = 'content://old-tree';
      const newUri = 'content://new-tree';
      final docs = docsFor(4, prefix: 'mig');
      await configure(
        [FakeTree(oldUri, 'Photos', docs)],
        remoteNames: const <String>['Photos Backup'],
      );
      await runSync();
      expect(server.files, hasLength(4));

      // Android revokes the old grant; the user picks the same tree again.
      channel.deniedPermission.add(oldUri);
      channel.listErrors[oldUri] = 'permission_denied';
      channel.addTree(FakeTree(newUri, 'Photos', docs));
      channel.pickQueue.add(newUri);

      final second = await runSync();
      final stats = only(second);

      expect(stats.complete, isTrue, reason: stats.issues.join('\n'));
      expect(stats.uploaded, 0,
          reason: 'a new URI for the same folder must not re-upload');
      expect(stats.unchanged, 4);
      expect(server.files, hasLength(4));

      final records = await backup.folderRecords();
      expect(records.single['uri'], newUri);
      expect(records.single['remoteName'], 'Photos Backup',
          reason: 'the destination name must be preserved');

      final prefs = await SharedPreferences.getInstance();
      final state = jsonDecode(prefs.getString(_stateKey)!) as Map;
      expect(state.keys.where((k) => k.toString().startsWith('$newUri::')),
          hasLength(4));
      expect(state.keys.where((k) => k.toString().startsWith('$oldUri::')),
          isEmpty);
    });

    test('a changed file is uploaded again, a new file is added', () async {
      final tree = FakeTree('content://changes', 'Changes', <FakeDoc>[
        FakeDoc('keep.txt',
            bytes: utf8.encode('keep'), id: 'id-keep', lastModified: 1),
      ]);
      await configure([tree]);
      await runSync();

      tree.docs[0] = FakeDoc('keep.txt',
          bytes: utf8.encode('keep changed'), id: 'id-keep', lastModified: 2);
      tree.docs.add(FakeDoc('new.txt',
          bytes: utf8.encode('brand new'), id: 'id-new', lastModified: 3));

      final second = await runSync();
      final stats = only(second);

      expect(stats.uploaded, 2);
      expect(stats.complete, isTrue);
      expect(server.files['Changes/keep.txt'], utf8.encode('keep changed'));
      expect(server.files['Changes/new.txt'], utf8.encode('brand new'));
    });

    test('deleting a phone file never deletes the server copy', () async {
      final tree =
          FakeTree('content://deleted', 'Deleted', docsFor(2, prefix: 'd'));
      await configure([tree]);
      await runSync();

      tree.docs.removeAt(0);
      final second = await runSync();

      expect(second.uploaded, 0);
      expect(second.folders.single.validFiles, 1);
      expect(server.files, hasLength(2),
          reason: 'this is a one-way backup; the server copy stays');
      expect(server.files.keys, contains('Deleted/nested/d-0000.txt'));
    });

    test('a missing remote root re-creates every file below it', () async {
      await configure([
        FakeTree('content://rootgone', 'RootGone', docsFor(3, prefix: 'rg')),
      ]);
      await runSync();
      server.files.clear();
      server.folders.clear();

      final second = await runSync();
      final stats = only(second);

      expect(stats.uploaded, 3);
      expect(stats.complete, isTrue);
      expect(server.files, hasLength(3));
    });
  });

  group('reporting state', () {
    test('per-folder results persist and expose every count', () async {
      await configure([
        FakeTree('content://counts', 'Counts', docsFor(3, prefix: 'c')),
      ]);

      final result = await runSync();
      final stats = only(result);
      final json = stats.toJson();

      expect(json['discovered'], 3);
      expect(json['directories'], 0);
      expect(json['validFiles'], 3);
      expect(json['uploaded'], 3);
      expect(json['unchanged'], 0);
      expect(json['failed'], 0);
      expect(json['complete'], true);

      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_resultsKey), isNotNull);
      expect(prefs.getString(_lastSyncKey), isNotNull);
    });

    test('a failed run does not advance the last-sync timestamp', () async {
      await configure([
        FakeTree('content://t', 'T', docsFor(1, prefix: 't')),
      ]);
      await runSync();
      final first = await backup.lastSyncAt();
      expect(first, isNotNull);

      channel.listErrors['content://t'] = 'provider_failed';
      final failed = await runSync();

      expect(failed.errors, 1);
      expect(await backup.lastSyncAt(), first,
          reason: 'a failed folder must not look freshly synced');
    });
  });
}
