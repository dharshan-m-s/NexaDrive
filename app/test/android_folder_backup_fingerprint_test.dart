import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/android_folder_backup.dart';

void main() {
  test('same content, size and destination reuses the saved fingerprint',
      () {
    final previous = <String, dynamic>{
      'sha256': 'abc',
      'size': 10,
      'remotePath': 'Root/a.txt',
      'id': 'id-1',
      'lastModified': 1000,
    };
    final reuse = canReuseSavedFingerprint(
      previous,
      id: 'id-1',
      size: 10,
      lastModified: 1000,
      remotePath: 'Root/a.txt',
    );
    expect(reuse, isTrue,
        reason: 'same content, size and destination means no upload');
    expect(confirmsUnchanged(previous, 'abc', 10, 'Root/a.txt'), isTrue);
  });

  test('same content and size but a changed destination requires an upload',
      () {
    final previous = <String, dynamic>{
      'sha256': 'abc',
      'size': 10,
      'remotePath': 'Root/a.txt',
      'id': 'id-1',
      'lastModified': 1000,
    };
    final reuse = canReuseSavedFingerprint(
      previous,
      id: 'id-1',
      size: 10,
      lastModified: 1000,
      remotePath: 'Root/b.txt',
    );
    expect(reuse, isFalse,
        reason: 'a changed destination is an upload candidate');
    expect(confirmsUnchanged(previous, 'abc', 10, 'Root/b.txt'), isFalse);
  });

  test('different content, same destination requires an upload', () {
    final previous = <String, dynamic>{
      'sha256': 'abc',
      'size': 10,
      'remotePath': 'Root/a.txt',
      'id': 'id-1',
      'lastModified': 1000,
    };
    expect(confirmsUnchanged(previous, 'xyz', 10, 'Root/a.txt'), isFalse,
        reason: 'the saved hash must match the file hash');
  });

  test('an interrupted upload to a changed destination does not reuse '
      'the pending identity', () {
    final previous = <String, dynamic>{
      'pendingSha256': 'abc',
      'pendingRemotePath': 'Root/a.txt',
      'uploadId': 'upload-1',
    };
    expect(matchingPendingUploadId(previous, 'abc', 'Root/b.txt'),
        isNull,
        reason: 'the pending upload was for the old destination');
    expect(matchingPendingUploadId(previous, 'abc', 'Root/a.txt'),
        'upload-1');
  });
}
