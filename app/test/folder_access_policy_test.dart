import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/folder_access_policy.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('folder access defaults to ongoing', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    expect(await FolderAccessPolicy.mode(), FolderAccessMode.ongoing);
  });

  test('session mode is persisted', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await FolderAccessPolicy.setMode(FolderAccessMode.session);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(FolderAccessPolicy.key), 'session');
    expect(await FolderAccessPolicy.mode(), FolderAccessMode.session);
  });

  test('ongoing mode is persisted', () async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    await FolderAccessPolicy.setMode(FolderAccessMode.ongoing);
    expect(await FolderAccessPolicy.mode(), FolderAccessMode.ongoing);
  });
}
