import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:nexadrive/services/android_folder_backup.dart';
import 'package:nexadrive/services/api.dart';
import 'package:nexadrive/services/folder_access_policy.dart';
import 'package:nexadrive/services/session.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channelName = 'nexadrive/folder_picker';
const _oldUri = 'content://old';
const _newUri = 'content://new';

class _ThrowingClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    throw Exception('offline');
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late List<MethodCall> calls;
  Object? pickResult;
  bool persistedGrant = false;
  bool newTreeValid = true;

  setUp(() {
    calls = <MethodCall>[];
    pickResult = _newUri;
    persistedGrant = false;
    newTreeValid = true;
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(_channelName), null);
  });

  Future<void> setModeAndRecords({required String mode}) async {
    SharedPreferences.setMockInitialValues(<String, Object>{
      'nexadrive.folderAccess.mode': mode,
      'android_sync_folders_v2': jsonEncode(<Map<String, String>>[
        <String, String>{'uri': _oldUri, 'name': 'Old', 'remoteName': 'Old'},
      ]),
    });
    if (mode == 'session') {
      await FolderAccessPolicy.setMode(FolderAccessMode.session);
    }
  }

  Future<void> mockChannel() async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(_channelName),
            (call) async {
      calls.add(call);
      switch (call.method) {
        case 'hasFolderPermission':
          return call.arguments['uri'] == _oldUri ? persistedGrant : true;
        case 'listFolder':
          final uri = call.arguments['uri'];
          if (uri == _oldUri) {
            // An unusable payload: no 'files' list, so the source fails.
            return <String, dynamic>{'name': 'Old'};
          }
          if (!newTreeValid) {
            return <String, dynamic>{'name': 'New'};
          }
          return <String, dynamic>{
            'name': 'New',
            'files': <Map<String, dynamic>>[],
          };
        case 'pickFolder':
          return pickResult;
        case 'takeFolderPermission':
          return true;
        default:
          return null;
      }
    });
  }

  Future<List<Map<String, String>>> folderRecords() async {
    final backup =
        AndroidFolderBackup(Api(Session(), client: _ThrowingClient()));
    return backup.folderRecords();
  }

  Future<void> runSync() async {
    final api = Api(Session(), client: _ThrowingClient());
    final backup = AndroidFolderBackup(api);
    await backup.sync();
  }

  test(
      'session-only missing grant re-selects the folder without persisting a grant',
      () async {
    await setModeAndRecords(mode: 'session');
    await mockChannel();
    await runSync();

    final records = await folderRecords();
    expect(records, hasLength(1));
    expect(records.single['uri'], _newUri,
        reason: 'the stored record is replaced by the re-selected tree');
    expect(
      calls.where((call) => call.method == 'takeFolderPermission'),
      isEmpty,
      reason: 'session mode must not persist a folder permission',
    );
  });

  test('an ongoing missing grant takes the permission for the new tree',
      () async {
    await setModeAndRecords(mode: 'ongoing');
    persistedGrant = false;
    await mockChannel();
    await runSync();

    final records = await folderRecords();
    expect(records.single['uri'], _newUri);
    final permissionCalls =
        calls.where((call) => call.method == 'takeFolderPermission').toList();
    expect(permissionCalls, hasLength(1));
    expect((permissionCalls.single.arguments! as Map)['uri'], _newUri);
  });

  test('a cancelled re-selection preserves the stored record', () async {
    await setModeAndRecords(mode: 'session');
    pickResult = null;
    await mockChannel();
    await runSync();

    final records = await folderRecords();
    expect(records.single['uri'], _oldUri,
        reason: 'cancelling the re-selection must preserve the record');
  });

  test('an invalid re-selected tree preserves the stored record', () async {
    await setModeAndRecords(mode: 'session');
    newTreeValid = false;
    await mockChannel();
    await runSync();

    final records = await folderRecords();
    expect(records.single['uri'], _oldUri);
  });

  test('a transient provider error does not trigger a re-selection', () async {
    await setModeAndRecords(mode: 'ongoing');
    persistedGrant = true;
    await mockChannel();
    await runSync();

    final records = await folderRecords();
    expect(records.single['uri'], _oldUri);
    expect(calls.where((call) => call.method == 'pickFolder'), isEmpty);
  });
}
