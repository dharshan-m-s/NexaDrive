import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/services/temp_cleanup.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory root;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('nexadrive-cleanup-test');
  });

  tearDown(() async {
    if (await root.exists()) await root.delete(recursive: true);
  });

  Future<File> staleFile(String name) async {
    final file = File('${root.path}/$name');
    await file.writeAsString('stale');
    file.setLastModifiedSync(DateTime.now().subtract(const Duration(days: 2)));
    return file;
  }

  test('only exact NexaDrive temp names are considered managed', () {
    for (final path in <String>[
      '/tmp/.nexadrive-download-1.tmp',
      '/tmp/.nexadrive-sync-1.tmp',
      '/tmp/nexadrive-text-1.tmp',
      '/tmp/nexadrive-pdf-1.pdf',
      r'C:\apps\.nexadrive-stage-1',
      r'C:\apps\nexadrive-finish-update-1.cmd',
      '/tmp/.photo.jpg.nexadrive-123e4567-e89b-12d3-a456-426614174000.part',
    ]) {
      expect(TempCleanup.isManagedPath(path), isTrue, reason: path);
    }
    for (final path in <String>[
      '/tmp/nexadrive-notes.txt',
      '/tmp/report.pdf',
      '/tmp/.nexadrive-unrelated.tmp',
    ]) {
      expect(TempCleanup.isManagedPath(path), isFalse, reason: path);
    }
  });

  test('tracked stale files are deleted and recent entries survive', () async {
    final old = await staleFile('.nexadrive-download-old.tmp');
    final recent = File('${root.path}/.nexadrive-download-recent.tmp');
    await recent.writeAsString('fresh');
    final userFile = await staleFile('nexadrive-notes.txt');
    final journal = File('${root.path}/temp_files.json');
    await journal.writeAsString(jsonEncode(<Object?>[
      <String, Object?>{
        'path': old.path,
        'createdAt':
            DateTime.now().subtract(const Duration(days: 2)).toIso8601String(),
      },
      <String, Object?>{
        'path': recent.path,
        'createdAt': DateTime.now().toIso8601String(),
      },
      <String, Object?>{
        'path': userFile.path,
        'createdAt':
            DateTime.now().subtract(const Duration(days: 2)).toIso8601String(),
      },
    ]));

    await TempCleanup.sweepJournal(supportDirectory: root);

    expect(old.existsSync(), isFalse);
    expect(recent.existsSync(), isTrue);
    // A journal alone must never be treated as permission to delete an
    // arbitrary user document.
    expect(userFile.existsSync(), isTrue);
    final remaining = jsonDecode(journal.readAsStringSync()) as List<Object?>;
    expect(remaining, hasLength(1));
    expect((remaining.single as Map)['path'], recent.path);
  });

  test('prefix sweep removes only old app-owned files', () async {
    final old = await staleFile('nexadrive-pdf-old.pdf');
    final recent = File('${root.path}/nexadrive-text-recent.tmp');
    await recent.writeAsString('fresh');
    final unrelated = await staleFile('nexadrive-notes.txt');

    await TempCleanup.sweepPrefixes(root);

    expect(old.existsSync(), isFalse);
    expect(recent.existsSync(), isTrue);
    expect(unrelated.existsSync(), isTrue);
  });

  test('a durable download part is reclaimed by the prefix sweep', () async {
    final part = await staleFile(
      '.photo.jpg.nexadrive-123e4567-e89b-12d3-a456-426614174000.part',
    );

    await TempCleanup.sweepPrefixes(root);

    expect(part.existsSync(), isFalse);
  });

  test('callers can shorten or extend the sweep age', () async {
    final file = await staleFile('nexadrive-text-custom.tmp');

    await TempCleanup.sweepPrefixes(root, maxAge: const Duration(days: 7));
    expect(file.existsSync(), isTrue);

    await TempCleanup.sweepPrefixes(root, maxAge: Duration.zero);
    expect(file.existsSync(), isFalse);
  });

  test('an active stale managed file survives the sweep', () async {
    final old = await staleFile('.nexadrive-download-old.tmp');
    TempCleanup.registerActive(old.path);
    await TempCleanup.sweepPrefixes(root, maxAge: Duration.zero);
    expect(old.existsSync(), isTrue);
  });

  test('an active durable download part survives the sweep', () async {
    final part = await staleFile(
      '.photo.jpg.nexadrive-123e4567-e89b-12d3-a456-426614174000.part',
    );
    TempCleanup.registerActive(part.path);
    await TempCleanup.sweepPrefixes(root, maxAge: Duration.zero);
    expect(part.existsSync(), isTrue);
  });

  test('a directory containing an active file is not recursively deleted',
      () async {
    final dir = Directory('${root.path}/nested');
    await dir.create();
    final inner = await staleFile('nested/.nexadrive-stage-x.tmp');
    final other = await staleFile('nexadrive-pdf-old.pdf');
    TempCleanup.registerActive(inner.path);
    await TempCleanup.sweepPrefixes(root, maxAge: Duration.zero);
    expect(other.existsSync(), isFalse);
    expect(inner.existsSync(), isTrue);
    expect(await dir.exists(), isTrue);
  });
}
