import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/android_folder_backup.dart';
import 'package:nexadrive/services/api.dart';
import 'package:nexadrive/services/content_source.dart';
import 'package:nexadrive/services/upload_manager.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_folder_backup.dart';

const _foldersKey = 'android_sync_folders_v2';
const _stateKey = 'android_sync_backup_state_v1';
const _lastSyncKey = 'android_sync_last_backup_at_v1';

FakeDoc doc(
  String path,
  String content, {
  String? id,
  int lastModified = 1000,
}) =>
    FakeDoc(
      path,
      bytes: utf8.encode(content),
      id: id ?? 'id-$path',
      lastModified: lastModified,
    );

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
    temp = await Directory.systemTemp.createTemp('nexa-integrity-');
    channel = FakeFolderChannel();
    server = FakeBackupServer();
    api = server.api();
    manager = await installTestUploadManager(temp);
    backup = AndroidFolderBackup(api);
    ContentSource.resetTimeouts();
    AndroidFolderBackup.scanPageTimeout = const Duration(seconds: 120);
  });

  tearDown(() async {
    ContentSource.resetTimeouts();
    AndroidFolderBackup.scanPageTimeout = const Duration(seconds: 120);
    manager.dispose();
    channel.dispose();
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  Future<void> configure(
    List<FakeTree> trees, {
    List<String>? remoteNames,
  }) async {
    for (final tree in trees) {
      channel.addTree(tree);
    }
    final records = <Map<String, String>>[
      for (var i = 0; i < trees.length; i++)
        <String, String>{
          'uri': trees[i].uri,
          'name': trees[i].name,
          'remoteName': remoteNames?[i] ?? trees[i].name,
        },
    ];
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_foldersKey, folderRecordsJson(records));
    await prefs.setString('android_sync_backup_state_format_v2', '2');
  }

  Future<FolderBackupResult> runSync({AndroidFolderBackup? engine}) =>
      (engine ?? backup).sync(
        deviceId: 'device-1',
        deviceName: 'test',
        platform: 'android',
      );

  FolderSyncStats only(FolderBackupResult result) {
    expect(result.folders, hasLength(1));
    return result.folders.single;
  }

  String docUri(FakeTree tree, FakeDoc document) =>
      '${tree.uri}/doc/${document.id ?? document.path}';

  group('remote verification', () {
    test('a failed manifest verification never reports a folder as synced',
        () async {
      final tree = FakeTree('content://tree/manifest-fail', 'Camera',
          <FakeDoc>[doc('a.txt', 'alpha')]);
      await configure([tree]);
      server.manifestStatus = 500;

      final result = await runSync();

      expect(only(result).complete, isFalse);
      expect(result.error, isNotNull);
      expect(server.chunkCalls, 0, reason: 'nothing may be uploaded blindly');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_lastSyncKey), isNull);
    });

    test(
        'an older server without a manifest cannot skip a same-size changed '
        'file', () async {
      const remotePath = 'Camera/a.txt';
      final tree = FakeTree('content://tree/older-server', 'Camera',
          <FakeDoc>[doc('a.txt', 'alpha')]);
      await configure([tree]);
      final first = await runSync();
      expect(only(first).uploaded, 1);

      // Same length, different bytes: only the checksum can tell them apart.
      server.put(remotePath, utf8.encode('BRAVO'));
      server.manifestStatus = 404;

      final second = await runSync();
      final stats = only(second);

      expect(stats.uploaded, 1,
          reason: 'the changed remote file must be re-uploaded');
      expect(stats.unchanged, 0);
      expect(stats.complete, isTrue);
      expect(server.files[remotePath], utf8.encode('alpha'));
    });

    test('paths that differ only by case are separate files', () async {
      final tree = FakeTree('content://tree/case', 'Case', <FakeDoc>[
        doc('Photos/IMG_001.jpg', 'upper', id: 'upper'),
        doc('Photos/img_001.jpg', 'lower', id: 'lower'),
      ]);
      await configure([tree]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.uploaded, 2);
      expect(stats.skipped, 0);
      expect(server.files['Case/Photos/IMG_001.jpg'], utf8.encode('upper'));
      expect(server.files['Case/Photos/img_001.jpg'], utf8.encode('lower'));
    });
  });

  group('stuck providers', () {
    test('a provider that never returns fails one folder and frees resources',
        () async {
      ContentSource.openTimeout = const Duration(milliseconds: 200);
      ContentSource.readTimeout = const Duration(milliseconds: 200);
      final stuckDoc = doc('stuck.txt', 'never returns');
      final stuck =
          FakeTree('content://tree/stuck', 'Stuck', <FakeDoc>[stuckDoc]);
      final healthy = FakeTree('content://tree/healthy', 'Healthy',
          <FakeDoc>[doc('ok.txt', 'fine')]);
      await configure([stuck, healthy]);
      channel.hangingReads.add(docUri(stuck, stuckDoc));

      final result = await runSync();

      final stuckStats = result.folders.firstWhere((f) => f.name == 'Stuck');
      final healthyStats =
          result.folders.firstWhere((f) => f.name == 'Healthy');

      expect(stuckStats.complete, isFalse);
      expect(stuckStats.failed, greaterThan(0));
      expect(stuckStats.uploaded, 0);
      expect(healthyStats.complete, isTrue,
          reason: 'a stuck folder must not block the remaining folders');
      expect(healthyStats.uploaded, 1);
      expect(channel.openSessions, 0,
          reason: 'the timed-out provider stream must be closed');
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_lastSyncKey), isNull);
    });

    test('a hanging open is reported instead of retried forever', () async {
      ContentSource.openTimeout = const Duration(milliseconds: 200);
      final slow = doc('slow.txt', 'slow');
      final tree = FakeTree('content://tree/slow', 'Slow', <FakeDoc>[slow]);
      await configure([tree]);
      channel.hangingUris.add(docUri(tree, slow));

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isFalse);
      expect(stats.uploaded, 0);
      expect(stats.issues.join(' '), contains('deadline'));
    });
  });

  group('folder lifecycle', () {
    test('removing a folder during a sync stops its uploads and stays removed',
        () async {
      final folderA = FakeTree('content://tree/a', 'FolderA', <FakeDoc>[
        for (var i = 0; i < 6; i++) doc('a-$i.txt', 'a$i'),
      ]);
      final folderB = FakeTree('content://tree/b', 'FolderB', <FakeDoc>[
        doc('b-0.txt', 'b0'),
      ]);
      await configure([folderA, folderB]);

      var removed = false;
      channel.beforeOpen = (uri) async {
        if (removed || !uri.startsWith(folderA.uri)) return;
        removed = true;
        await backup.removeFolder(folderA.uri);
      };

      final result = await runSync();

      expect(result.folders.map((f) => f.name), <String>['FolderB']);
      expect(result.folders.single.complete, isTrue);
      expect(
        server.files.keys.where((path) => path.startsWith('FolderA/')),
        isEmpty,
        reason: 'no file from a removed folder may be uploaded',
      );
      expect(server.files.containsKey('FolderB/b-0.txt'), isTrue);

      // A restart must not resurrect the removed folder.
      final restarted = AndroidFolderBackup(api);
      final records = await restarted.folderRecords();
      expect(records.map((r) => r['uri']), <String>[folderB.uri]);
      final prefs = await SharedPreferences.getInstance();
      expect(
        prefs.getString(_stateKey) ?? '',
        isNot(contains(folderA.uri)),
        reason: 'fingerprints of a removed folder must not be restored',
      );
    });

    test('re-selecting a folder onto another folder URI is refused', () async {
      final treeA = FakeTree('content://tree/a', 'FolderA', <FakeDoc>[
        doc('a.txt', 'a'),
      ]);
      final treeB = FakeTree('content://tree/b', 'FolderB', <FakeDoc>[
        doc('b.txt', 'b'),
      ]);
      await configure([treeA, treeB]);
      // Folder A lost its grant; the user picks folder B's tree again.
      channel.trees.remove(treeA.uri);
      channel.deniedPermission.add(treeA.uri);
      channel.pickQueue.add(treeB.uri);

      final result = await runSync();

      final statsA = result.folders.firstWhere((f) => f.name == 'FolderA');
      expect(statsA.complete, isFalse);
      expect(statsA.error, contains('already used'));

      final records = await backup.folderRecords();
      expect(records, hasLength(2),
          reason: 'neither configured folder may be lost');
      expect(
          records.map((r) => r['uri']),
          containsAll(<String>[
            treeA.uri,
            treeB.uri,
          ]));
    });

    test('two folders with the same name get different destinations', () async {
      final first = FakeTree(
          'content://tree/one', 'Camera', <FakeDoc>[doc('one.txt', 'one')]);
      final second = FakeTree(
          'content://tree/two', 'Camera', <FakeDoc>[doc('two.txt', 'two')]);
      channel.addTree(first);
      channel.addTree(second);
      channel.pickQueue.addAll(<String>[first.uri, second.uri]);

      await backup.pickAndAddFolder();
      await backup.pickAndAddFolder();

      final records = await backup.folderRecords();
      expect(records, hasLength(2));
      expect(
        records.map((r) => r['remoteName']).toSet(),
        <String>{'Camera', 'Camera (Phone Backup 2)'},
      );
    });

    test('a pre-existing unrelated remote folder is never merged into',
        () async {
      final tree = FakeTree(
          'content://tree/pre', 'Camera', <FakeDoc>[doc('mine.txt', 'mine')]);
      await configure([tree]);
      server.put('Camera/other-photo.jpg', utf8.encode('not mine'));

      final result = await runSync();

      expect(only(result).complete, isTrue);
      expect(server.files['Camera/other-photo.jpg'], utf8.encode('not mine'),
          reason: 'the unrelated folder must stay untouched');
      expect(server.files.keys.any((path) => path.contains('Phone Backup')),
          isTrue);
    });

    test('legacy records with saved fingerprints keep their destination',
        () async {
      final document = doc('nested/a.txt', 'hello');
      final tree =
          FakeTree('content://tree/legacy', 'Camera', <FakeDoc>[document]);
      await configure([tree]);
      // A pre-existing folder plus saved fingerprints for this source.
      server.put('Camera/nested/a.txt', document.bytes);
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _stateKey,
        jsonEncode(<String, dynamic>{
          '${tree.uri}::nested/a.txt': <String, dynamic>{
            'sha256': sha256.convert(document.bytes).toString(),
            'size': document.bytes.length,
            'remotePath': 'Camera/nested/a.txt',
            'id': document.id,
            'lastModified': document.lastModified,
          },
        }),
      );

      final result = await runSync();

      expect(only(result).unchanged, 1);
      expect(server.files.keys.any((path) => path.contains('Phone Backup')),
          isFalse,
          reason: 'a proven source keeps its destination');
    });
  });

  group('configuration validation', () {
    Future<Object?> readRaw() async {
      final prefs = await SharedPreferences.getInstance();
      return prefs.getString(_foldersKey);
    }

    test('invalid JSON is reported and never treated as "no folders"',
        () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_foldersKey, '{not json');

      final result = await runSync();

      expect(result.error, contains('damaged'));
      expect(server.chunkCalls, 0);
      expect(await readRaw(), '{not json',
          reason: 'the damaged value must be preserved for recovery');
    });

    test('a malformed record is reported, not silently dropped', () async {
      final prefs = await SharedPreferences.getInstance();
      final raw = jsonEncode(<dynamic>[
        <String, String>{
          'uri': 'content://tree/ok',
          'name': 'Ok',
          'remoteName': 'Ok',
        },
        <String, String>{'name': 'no-uri'},
      ]);
      await prefs.setString(_foldersKey, raw);

      final result = await runSync();

      expect(result.error, contains('damaged record'));
      expect(await readRaw(), raw);
    });

    test('duplicate URIs, duplicate ids and bad roots are reported', () async {
      final prefs = await SharedPreferences.getInstance();
      final duplicate = jsonEncode(<dynamic>[
        <String, String>{
          'uri': 'content://tree/one',
          'name': 'One',
          'remoteName': 'One',
        },
        <String, String>{
          'uri': 'content://tree/one',
          'name': 'Again',
          'remoteName': 'Again',
        },
      ]);
      await prefs.setString(_foldersKey, duplicate);
      expect(() => backup.folderRecords(),
          throwsA(isA<FolderConfigurationException>()));

      await prefs.setString(
          _foldersKey,
          jsonEncode(<String, dynamic>{
            'version': 99,
            'folders': <dynamic>[],
          }));
      expect(() => backup.folderRecords(),
          throwsA(isA<FolderConfigurationException>()));

      await prefs.setString(_foldersKey, jsonEncode('a string'));
      expect(() => backup.folderRecords(),
          throwsA(isA<FolderConfigurationException>()));
    });

    test('repair keeps every valid record and reports the rest', () async {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _foldersKey,
        jsonEncode(<dynamic>[
          <String, String>{
            'uri': 'content://tree/keep',
            'name': 'Keep',
            'remoteName': 'Keep',
          },
          <String, String>{'name': 'broken'},
        ]),
      );

      final dropped = await backup.repairFolderRecords();

      expect(dropped, hasLength(1));
      final records = await backup.folderRecords();
      expect(records, hasLength(1));
      expect(records.single['uri'], 'content://tree/keep');
    });
  });

  group('source consistency', () {
    test('a file that grows while hashing is not reported synced', () async {
      final document = doc('grow.txt', 'short');
      final tree = FakeTree('content://tree/grow', 'Grow', <FakeDoc>[document]);
      await configure([tree]);
      var opens = 0;
      channel.beforeOpen = (uri) async {
        opens++;
        if (opens == 1) document.bytes.addAll(utf8.encode(' and more'));
      };

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isFalse);
      expect(stats.uploaded, 0);
      expect(server.files, isEmpty);
    });

    test('a file replaced with the same size during upload is not synced',
        () async {
      final document = doc('swap.txt', 'AAAA');
      final tree = FakeTree('content://tree/swap', 'Swap', <FakeDoc>[document]);
      await configure([tree]);
      var opens = 0;
      channel.beforeOpen = (uri) async {
        opens++;
        if (opens == 2) {
          document.bytes
            ..clear()
            ..addAll(utf8.encode('BBBB'));
        }
      };

      final result = await runSync();
      final stats = only(result);

      expect(stats.complete, isFalse);
      expect(stats.uploaded, 0);
      expect(stats.uploadErrors + stats.failed, greaterThan(0));
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString(_lastSyncKey), isNull);
    });

    test('a source that disappears after the upload is not marked synced',
        () async {
      final document = doc('gone.txt', 'bye');
      final tree = FakeTree('content://tree/gone', 'Gone', <FakeDoc>[document]);
      await configure([tree]);
      var opens = 0;
      channel.beforeOpen = (uri) async {
        opens++;
        if (opens >= 3) document.readFails = true;
      };

      final result = await runSync();

      expect(only(result).complete, isFalse);
    });
  });

  group('large folders', () {
    test('paged enumeration reads every entry exactly once', () async {
      channel.pageSize = 2;
      final tree = FakeTree(
        'content://tree/paged',
        'Paged',
        <FakeDoc>[for (var i = 0; i < 7; i++) doc('p/$i.txt', 'content $i')],
      );
      await configure([tree]);

      final result = await runSync();
      final stats = only(result);

      expect(stats.discovered, 7);
      expect(stats.validFiles, 7);
      expect(stats.uploaded, 7);
      expect(stats.skipped, 0);
      expect(stats.complete, isTrue);
      final pageCalls =
          channel.calls.where((call) => call.method == 'nextFolderScanPage');
      expect(pageCalls.length, greaterThanOrEqualTo(3));
    });

    test('an older host without paged scans still syncs', () async {
      channel.paged = false;
      final tree = FakeTree('content://tree/legacy-host', 'Legacy',
          <FakeDoc>[doc('a.txt', 'a'), doc('b.txt', 'b')]);
      await configure([tree]);

      final result = await runSync();

      expect(only(result).uploaded, 2);
      expect(only(result).complete, isTrue);
    });
  });
}
