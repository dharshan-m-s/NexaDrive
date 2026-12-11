import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('source manifest declares no broad storage permission', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    final withoutRemove = manifest.replaceAllMapped(
      RegExp(r'<uses-permission[^>]*tools:node="remove"[^>]*/>'),
      (m) => '',
    );
    expect(withoutRemove.contains('READ_EXTERNAL_STORAGE'), isFalse);
    expect(withoutRemove.contains('WRITE_EXTERNAL_STORAGE'), isFalse);
    expect(manifest.contains('requestLegacyExternalStorage'), isFalse);
  });

  test('source manifest strips storage permissions injected by plugins', () {
    final manifest =
        File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
    expect(
        manifest.contains('android.permission.READ_EXTERNAL_STORAGE'), isTrue);
    expect(
        manifest.contains('android.permission.WRITE_EXTERNAL_STORAGE'), isTrue);
    expect(manifest.contains('tools:node="remove"'), isTrue);
  });
}
