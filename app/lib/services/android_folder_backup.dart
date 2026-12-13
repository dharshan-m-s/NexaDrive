import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import 'api.dart';
import 'content_source.dart';
import 'folder_access_policy.dart';
import 'upload_manager.dart';
import 'upload_item.dart';

class _UploadIntegrityException implements Exception {
  const _UploadIntegrityException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// One file plan built from the metadata the native scanner collected.
class _FolderFile {
  _FolderFile({
    required this.sourceUri,
    required this.relative,
    required this.id,
    required this.lastModified,
    required this.size,
    required this.fileName,
    required this.relativeDirectory,
    required this.relativePath,
    required this.remotePath,
    required this.stateKey,
  });

  final String sourceUri;
  final String relative;
  final String? id;
  final int? lastModified;
  final int size;
  final String fileName;
  final String relativeDirectory;
  final String relativePath;
  final String remotePath;
  final String stateKey;
  String? hash;
  bool needsHash = false;
  String? uploadId;
}

/// Initial target for concurrent hash operations.
const int maxConcurrentHash = 2;

/// Runs the lazy task factories in waves of at most [maxConcurrent]
/// tasks. A task starts only when its wave begins, so at most
/// [maxConcurrent] tasks are ever in flight. Results keep the input
/// order.
Future<List<String?>> hashFilesInWaves(
  List<Future<String?> Function()> tasks, {
  int maxConcurrent = maxConcurrentHash,
}) async {
  if (maxConcurrent <= 0) {
    throw ArgumentError.value(
      maxConcurrent,
      'maxConcurrent',
      'must be greater than zero',
    );
  }
  final results = List<String?>.filled(tasks.length, null);
  var index = 0;
  while (index < tasks.length) {
    final wave = <Future<String?>>[];
    final waveIndices = <int>[];
    while (wave.length < maxConcurrent && index < tasks.length) {
      final taskIndex = index++;
      try {
        wave.add(tasks[taskIndex]());
        waveIndices.add(taskIndex);
      } catch (_) {
        // A task factory that throws synchronously fails its task;
        // the result stays null.
      }
    }
    if (wave.isEmpty) continue;
    final values = await Future.wait(
      wave.map((task) async {
        try {
          return await task;
        } catch (_) {
          // A failed hash task must not block the other tasks in its
          // wave.
          return null;
        }
      }),
    );
    for (var i = 0; i < waveIndices.length; i++) {
      results[waveIndices[i]] = values[i];
    }
  }
  return results;
}

/// Returns the upload id of a pending upload for the same content
/// (`hash`) at the same destination (`remotePath`), or null when none
/// matches.
String? matchingPendingUploadId(
  Map<String, dynamic>? previous,
  String hash,
  String remotePath,
) {
  if (previous == null) return null;
  if (previous['pendingSha256'] != hash) return null;
  if (previous['pendingRemotePath'] != remotePath) return null;
  final existingId = previous['uploadId']?.toString();
  if (existingId == null || existingId.isEmpty) return null;
  return existingId;
}

/// A saved fingerprint can be reused only when the saved hash, the file
/// size and the intended remote destination path all match the file.
bool canReuseSavedFingerprint(
  Map<String, dynamic>? previous, {
  required String? id,
  required int? size,
  required int? lastModified,
  required String remotePath,
}) {
  if (previous == null) return false;
  if (previous['sha256'] == null || id == null) return false;
  // A zero or missing timestamp is not reliable, so the file must be
  // rehashed.
  if (lastModified == null || lastModified <= 0) return false;
  // A changed destination is an upload candidate even when the content
  // and size match.
  if (previous['remotePath'] != remotePath) return false;
  if ((previous['size'] as num?)?.toInt() != size) return false;
  if (previous['lastModified'] != lastModified) return false;
  if (previous['id'] != id) return false;
  return true;
}

/// Returns true when the saved fingerprint confirms the file is
/// unchanged: the saved hash equals the file's hash, the size matches
/// and the intended remote destination path matches.
bool confirmsUnchanged(
  Map<String, dynamic>? previous,
  String hash,
  int size,
  String remotePath,
) {
  if (previous == null) return false;
  if (previous['sha256'] != hash) return false;
  if ((previous['size'] as num?)?.toInt() != size) return false;
  if (previous['remotePath'] != remotePath) return false;
  return true;
}

/// Android's selected Storage Access Framework trees are one-way backup
/// sources. Every tree is tracked independently and backed up into a normal
/// folder in the user's NexaDrive Files root.
class AndroidFolderBackup {
  AndroidFolderBackup(this.api);

  final Api api;

  static const _treeKey = 'android_sync_tree_uri_v1';
  static const _nameKey = 'android_sync_tree_name_v1';
  static const _foldersKey = 'android_sync_folders_v2';
  static const _stateKey = 'android_sync_backup_state_v1';
  static const _stateFormatKey = 'android_sync_backup_state_format_v2';
  static const _lastSyncKey = 'android_sync_last_backup_at_v1';
  static const _channel = MethodChannel('nexadrive/folder_picker');

  Future<DateTime?> lastSyncAt() async {
    final prefs = await SharedPreferences.getInstance();
    return DateTime.tryParse(prefs.getString(_lastSyncKey) ?? '')?.toLocal();
  }

  /// A copy of the configured sources. URI is the stable identity; labels are
  /// display/remote folder names and can be changed without losing permission.
  Future<List<Map<String, String>>> folderRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_foldersKey);
    if (raw != null && raw.isNotEmpty) {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((entry) {
              final map = Map<String, dynamic>.from(entry);
              return <String, String>{
                'uri': map['uri']?.toString() ?? '',
                'name': map['name']?.toString() ?? 'Phone backup',
                'remoteName': map['remoteName']?.toString() ??
                    map['name']?.toString() ??
                    'Phone backup',
              };
            })
            .where((entry) => entry['uri']!.isNotEmpty)
            .toList();
      }
    }

    // Upgrade installations that used the original single-folder setting.
    final legacyUri = prefs.getString(_treeKey);
    if (legacyUri == null || legacyUri.isEmpty) return <Map<String, String>>[];
    final legacyName = prefs.getString(_nameKey) ?? 'Phone backup';
    final record = <String, String>{
      'uri': legacyUri,
      'name': legacyName,
      'remoteName': _safeFolderName(legacyName),
    };
    await _saveFolderRecords([record]);
    return [record];
  }

  Future<void> _saveFolderRecords(List<Map<String, String>> records) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_foldersKey, jsonEncode(records));
    // Keep the legacy keys in sync for older builds rolling back safely.
    if (records.isNotEmpty) {
      await prefs.setString(_treeKey, records.first['uri']!);
      await prefs.setString(_nameKey, records.first['name']!);
    } else {
      await prefs.remove(_treeKey);
      await prefs.remove(_nameKey);
    }
  }

  String _safeFolderName(String value) {
    final cleaned = value
        .replaceAll(RegExp(r'[/\\:*?"<>|]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return cleaned.isEmpty || cleaned == '.' || cleaned == '..'
        ? 'Phone backup'
        : cleaned;
  }

  String _safePathSegment(String value) {
    final cleaned = value.replaceAll(RegExp(r'[/\\]'), '_').trim();
    return cleaned.isEmpty || cleaned == '.' || cleaned == '..' ? '_' : cleaned;
  }

  Future<String?> folderLabel() async {
    final records = await folderRecords();
    if (records.isEmpty) return null;
    return records.map((entry) => entry['name']).join(' • ');
  }

  Future<String?> pickAndAddFolder() async {
    final uri = await _channel.invokeMethod<String>('pickFolder');
    if (uri == null || uri.isEmpty) return null;
    // Ongoing access requires the persistable URI grant to exist; take it
    // from the picked URI and verify. A provider that cannot keep the
    // grant means the folder cannot be used for ongoing backup.
    if (await FolderAccessPolicy.mode() == FolderAccessMode.ongoing) {
      final granted = await _channel.invokeMethod<bool>(
          'takeFolderPermission', <String, Object>{'uri': uri});
      if (granted != true) return null;
    }

    Map<String, dynamic>? payload;
    try {
      payload = await _channel.invokeMapMethod<String, dynamic>(
        'listFolder',
        <String, Object>{'uri': uri},
      );
      if (payload == null || payload['files'] is! List) {
        throw StateError('Android could not read the selected folder.');
      }
    } catch (_) {
      // The native picker persisted the grant before returning. If validating
      // the selected tree fails, release that unused permission immediately.
      await _releaseTreePermission(uri);
      rethrow;
    }

    final name = (payload['name'] as String?)?.trim();
    final safeName = name == null || name.isEmpty ? 'Phone backup' : name;
    final records = List<Map<String, String>>.of(await folderRecords());
    if (records.any((entry) => entry['uri'] == uri)) {
      return safeName;
    }
    // If this installation is upgrading from the original one-folder
    // setting, migrate its fingerprints before a second source is added.
    if (records.length == 1) {
      final state = await _loadState();
      await _migrateLegacyState(records, state);
    }

    final base = _safeFolderName(safeName);
    final used =
        records.map((entry) => entry['remoteName']!.toLowerCase()).toSet();
    // Do not silently merge a phone backup into an unrelated folder that
    // already exists in My Files. If the server is temporarily unreachable,
    // still allow the folder to be configured; the actual sync will report
    // the network error rather than losing the user's selection.
    try {
      final existing = await api.listFiles('');
      used.addAll(
        existing
            .map((entry) => entry['name']?.toString().toLowerCase() ?? '')
            .where((name) => name.isNotEmpty),
      );
    } catch (_) {}
    var remoteName = base;
    var suffix = 2;
    while (used.contains(remoteName.toLowerCase())) {
      remoteName = '$base (Phone Backup $suffix)';
      suffix++;
    }
    records.add({
      'uri': uri,
      'name': safeName,
      'remoteName': remoteName,
    });
    await _saveFolderRecords(records);
    return safeName;
  }

  /// Kept as an alias for existing callers; Android now adds rather than
  /// replacing a configured source.
  Future<String?> pickAndSetFolder() => pickAndAddFolder();

  Future<void> _releaseTreePermission(String uri) async {
    try {
      await _channel.invokeMethod<void>(
        'releaseFolderPermission',
        <String, Object>{'uri': uri},
      );
    } catch (_) {
      // The user may already have revoked the grant, or the native host may
      // be an older build. Removing the backup source must still complete.
    }
  }

  /// Whether a persisted read grant exists for [uri].
  ///
  /// This verifies the actual URI permission (SAF), not any runtime
  /// storage permission.
  Future<bool> hasPersistedPermission(String uri) async {
    try {
      final granted = await _channel.invokeMethod<bool>(
          'hasFolderPermission', <String, Object>{'uri': uri});
      return granted ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<void> removeFolder(String uri) async {
    final records = List<Map<String, String>>.of(await folderRecords());
    final removed = records.any((entry) => entry['uri'] == uri);
    records.removeWhere((entry) => entry['uri'] == uri);
    await _saveFolderRecords(records);
    // Drop fingerprints for a removed source. If it is added again later,
    // it may receive a collision-safe new destination folder and must be
    // populated there rather than incorrectly skipped as already uploaded.
    final state = await _loadState();
    state.removeWhere((key, _) => key.startsWith('$uri::'));
    await _saveState(state);
    if (removed) await _releaseTreePermission(uri);
  }

  Future<void> clearFolder() async {
    final prefs = await SharedPreferences.getInstance();
    List<Map<String, String>> records;
    try {
      records = await folderRecords();
    } catch (_) {
      // A malformed multi-folder preference must not make it impossible to
      // stop backup and clear the legacy source record.
      final legacyUri = prefs.getString(_treeKey);
      records = legacyUri == null
          ? <Map<String, String>>[]
          : <Map<String, String>>[
              {'uri': legacyUri}
            ];
    }
    await prefs.remove(_foldersKey);
    await prefs.remove(_treeKey);
    await prefs.remove(_nameKey);
    await prefs.remove(_stateKey);
    await prefs.remove(_stateFormatKey);
    await prefs.remove(_lastSyncKey);
    for (final record in records) {
      await _releaseTreePermission(record['uri']!);
    }
  }

  Future<Map<String, Map<String, dynamic>>> _loadState() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_stateKey);
    if (raw == null || raw.isEmpty) return {};
    final decoded = jsonDecode(raw) as Map<String, dynamic>;
    return decoded.map(
      (key, value) => MapEntry(key, Map<String, dynamic>.from(value as Map)),
    );
  }

  Future<void> _saveState(
    Map<String, Map<String, dynamic>> state,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_stateKey, jsonEncode(state));
    await prefs.setString(_stateFormatKey, '2');
  }

  /// Migrates the original one-folder fingerprint keys so upgrading does not
  /// force a complete duplicate upload on the first run after this release.
  Future<void> _migrateLegacyState(
    List<Map<String, String>> records,
    Map<String, Map<String, dynamic>> state,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    if (prefs.getString(_stateFormatKey) == '2' || records.length != 1) return;
    final uri = records.single['uri']!;
    final migrated = <String, Map<String, dynamic>>{};
    for (final entry in state.entries) {
      if (entry.key.startsWith('$uri::')) {
        migrated[entry.key] = entry.value;
      } else {
        // Legacy keys were relative paths. A filename may itself contain
        // "::", so checking for that substring would misclassify valid paths.
        migrated['$uri::${entry.key}'] = entry.value;
      }
    }
    state
      ..clear()
      ..addAll(migrated);
    await _saveState(state);
  }

  /// Reads a bounded range from a SAF document. The native bridge owns the
  /// provider descriptor and closes it even if hashing or upload is cancelled.
  Stream<List<int>> _readUri(String uri, int offset, int length) async* {
    if (length == 0) return;
    final sessionId = await ContentSource.openStream(uri, offset);
    var remaining = length;
    try {
      while (remaining > 0) {
        final count = remaining < ContentSource.maxRange
            ? remaining
            : ContentSource.maxRange;
        final bytes = await ContentSource.readNext(sessionId, count);
        if (bytes.isEmpty) {
          throw const FormatException(
            'The selected file changed or ended while it was being read.',
          );
        }
        if (bytes.length > remaining) {
          throw const FormatException(
            'The document provider returned too much data.',
          );
        }
        remaining -= bytes.length;
        yield bytes;
      }
    } finally {
      await ContentSource.closeStream(sessionId);
    }
  }

  Future<String> _hashUri(String uri, int size) async {
    if (size == 0) return sha256.convert(const <int>[]).toString();
    final digest = await sha256.bind(_readUri(uri, 0, size)).first;
    return digest.toString();
  }

  /// Hashes one file for the bounded pipeline. A file that cannot be read
  /// during hashing is reported as null; other files in the wave are still
  /// hashed.
  Future<String?> _hashFileForPipeline(String uri, int size) async {
    try {
      return await _hashUri(uri, size);
    } catch (_) {
      return null;
    }
  }

  Future<void> _ensureRemoteFolder(String path, Set<String> created) async {
    if (path.isEmpty || created.contains(path)) return;
    try {
      await api.createFolder(path);
    } on ApiException catch (error) {
      if (error.status != 409 &&
          !error.message.toLowerCase().contains('already exists')) {
        rethrow;
      }
    }
    created.add(path);
  }

  void _verifyCompletedUpload(
    Map<String, dynamic> response, {
    required int size,
    required String expectedSha256,
    required String expectedRemotePath,
  }) {
    final received = (response['offset'] as num?)?.toInt() ??
        (response['bytes_received'] as num?)?.toInt();
    if (response['status'] != 'completed' || received != size) {
      throw StateError(
        'The server has not confirmed completion of this upload.',
      );
    }
    final actualPath = response['path']?.toString();
    if (actualPath != expectedRemotePath) {
      throw _UploadIntegrityException(
        'The server upload belongs to a different destination path.',
      );
    }
    final checksum = response['checksum_sha256']?.toString();
    if (checksum != expectedSha256) {
      throw _UploadIntegrityException(
        'The uploaded bytes do not match the selected source file.',
      );
    }
  }

  /// Lists a stored folder source, re-asking for access when the stored SAF
  /// tree is no longer readable (the user revoked the grant in settings or
  /// denied the original picker).
  ///
  /// A missing tree used to fail the whole sync. Now the folder is re-picked
  /// through the system picker — which asks for permission again — and the
  /// stored record is updated to the new tree URI. Returns null only when
  /// the re-selection is cancelled.
  /// Classifies a folder-listing failure.
  ///
  /// Only permission-type failures (revoked SAF grant, missing persisted
  /// grant) may justify re-picking the folder. Network errors, invalid
  /// URIs and general provider I/O must not trigger a picker.
  static bool _isPermissionFailure(Object error) {
    if (error is PlatformException) {
      final code = error.code.toLowerCase();
      return code.contains('permission') ||
          code.contains('security') ||
          code.contains('denied');
    }
    return false;
  }

  Future<({String uri, Map<String, dynamic> payload})?> _listFolderSource(
    String uri,
  ) async {
    Map<String, dynamic>? payload;
    Object? error;
    try {
      payload = await _channel.invokeMapMethod<String, dynamic>(
        'listFolder',
        <String, Object>{'uri': uri},
      );
    } catch (e) {
      error = e;
    }
    if (payload != null && payload['files'] is List) {
      return (uri: uri, payload: payload);
    }
    // Decide whether the failure is a permission problem that
    // justifies re-picking the folder.
    var mayRePick = error != null && _isPermissionFailure(error);
    if (!mayRePick && !await hasPersistedPermission(uri)) {
      // No persisted grant: the configured tree is not accessible.
      mayRePick = true;
    }
    if (!mayRePick) {
      // The provider failed for another reason (network error,
      // invalid URI, general provider I/O). Never silently re-pick.
      return null;
    }
    // The stored tree lost its access; re-select through the system
    // picker. In session mode the new pick is not persisted.
    final newUri = await _channel.invokeMethod<String>('pickFolder');
    if (newUri == null || newUri.isEmpty) return null;
    final mode = await FolderAccessPolicy.mode();
    if (mode == FolderAccessMode.ongoing) {
      // Ongoing access requires the persistable URI grant for the
      // new tree, mirroring pickAndAddFolder.
      final granted = await _channel.invokeMethod<bool>(
        'takeFolderPermission',
        <String, Object>{'uri': newUri},
      );
      if (granted != true) return null;
    }
    // Validate the new tree before replacing the stored URI, so an
    // invalid replacement preserves the old config and fingerprints.
    Map<String, dynamic>? retry;
    try {
      retry = await _channel.invokeMapMethod<String, dynamic>(
        'listFolder',
        <String, Object>{'uri': newUri},
      );
    } catch (_) {
      if (mode == FolderAccessMode.ongoing) {
        await _releaseTreePermission(newUri);
      }
      return null;
    }
    if (retry == null || retry['files'] is! List) {
      if (mode == FolderAccessMode.ongoing) {
        await _releaseTreePermission(newUri);
      }
      return null;
    }
    await _replaceFolderUri(uri, newUri);
    return (uri: newUri, payload: retry);
  }

  /// Replaces a stored folder record's URI after a re-pick, so later syncs
  /// and the Sync Center read the new tree.
  Future<void> _replaceFolderUri(String oldUri, String newUri) async {
    final records = List<Map<String, String>>.of(await folderRecords());
    final index = records.indexWhere((entry) => entry['uri'] == oldUri);
    if (index < 0) return;
    records[index] = {...records[index], 'uri': newUri};
    await _saveFolderRecords(records);
  }

  Future<({int uploaded, int checked, int errors})> _syncOneFolder({
    required Map<String, String> folder,
    required Map<String, Map<String, dynamic>> state,
    required Set<String> createdFolders,
    required void Function(String)? onProgress,
    bool forceHash = false,
  }) async {
    final folderUri = folder['uri']!;
    final sourceName = folder['name']!;
    final rootName = folder['remoteName']!;
    onProgress?.call('Scanning $sourceName…');
    final source = await _listFolderSource(folderUri);
    if (source == null) {
      throw StateError(
        '“$sourceName” is no longer accessible. Remove it and add it again.',
      );
    }
    // The uri may have been re-picked if the stored tree lost its permission.
    final uri = source.uri;
    final rawFiles = source.payload['files'] as List;
    await _ensureRemoteFolder(rootName, createdFolders);
    var uploaded = 0;
    var errors = 0;
    var checked = 0;
    final seenRemotePaths = <String>{};

    // Phase 1: parse the metadata the native scanner already collected.
    // No file is opened here.
    final files = <_FolderFile>[];
    for (final item in rawFiles) {
      if (item is! Map) continue;
      final file = Map<String, dynamic>.from(item);
      final sourceUri = file['sourceUri']?.toString();
      final relative = file['path']?.toString() ?? '';
      final name = file['name']?.toString() ?? '';
      final id = file['id']?.toString();
      final lastModified = (file['lastModified'] as num?)?.toInt();
      final size = (file['size'] as num?)?.toInt();
      if (sourceUri == null ||
          sourceUri.isEmpty ||
          name.isEmpty ||
          size == null ||
          size < 0) {
        errors++;
        onProgress?.call('Skipping unreadable item in $sourceName');
        continue;
      }
      final segments = relative
          .split('/')
          .where((part) => part.isNotEmpty)
          .map(_safePathSegment)
          .toList(growable: false);
      if (segments.isEmpty) {
        errors++;
        continue;
      }
      final fileName = _safePathSegment(segments.last);
      final relativeDirectory = segments.length > 1
          ? segments.sublist(0, segments.length - 1).join('/')
          : '';
      final remoteFolder =
          relativeDirectory.isEmpty ? rootName : '$rootName/$relativeDirectory';
      final remotePath = '$remoteFolder/$fileName';
      if (!seenRemotePaths.add(remotePath.toLowerCase())) {
        errors++;
        onProgress?.call(
          'Two source items map to the same backup path: $remotePath',
        );
        continue;
      }
      final stateKey = '$uri::$relative';
      checked++;
      files.add(_FolderFile(
        sourceUri: sourceUri,
        relative: relative,
        id: id,
        lastModified: lastModified,
        size: size,
        fileName: fileName,
        relativeDirectory: relativeDirectory,
        relativePath: segments.join('/'),
        remotePath: remotePath,
        stateKey: stateKey,
      ));
    }

    onProgress?.call('Checked ${files.length} file(s) in $sourceName');

    // Phase 2: decide which files can reuse a saved fingerprint.
    // A reuse needs a saved hash, the same document identity, the same
    // size, a known, unchanged last-modified timestamp and the same
    // remote destination path.
    for (final file in files) {
      if (forceHash) {
        // Explicit full verification: hash every file again.
        file.needsHash = true;
        continue;
      }
      final previous = state[file.stateKey];
      final canReuse = canReuseSavedFingerprint(
        previous,
        id: file.id,
        size: file.size,
        lastModified: file.lastModified,
        remotePath: file.remotePath,
      );
      if (canReuse) {
        file.hash = previous!['sha256'].toString();
      } else {
        file.needsHash = true;
      }
    }

    // Phase 3: hash the changed or uncertain files with bounded
    // concurrency. Two concurrent hash operations are the initial target;
    // batches are awaited before the next batch starts, so a 1,000-file
    // folder never creates hundreds of concurrent provider streams.
    final hashTasks = <Future<String?> Function()>[];
    for (final file in files) {
      if (file.needsHash) {
        hashTasks.add(() => _hashFileForPipeline(file.sourceUri, file.size));
      }
    }
    final hashResults = await hashFilesInWaves(hashTasks);
    var hashIndex = 0;
    for (final file in files) {
      if (!file.needsHash) continue;
      final hash = hashResults[hashIndex];
      hashIndex++;
      if (hash == null) {
        errors++;
        onProgress?.call('Could not hash $sourceName/${file.relative}');
        continue;
      }
      file.hash = hash;
    }

    // Phase 4: classify every file as unchanged or as an upload candidate.
    final uploadFiles = <_FolderFile>[];
    for (final file in files) {
      final hash = file.hash;
      if (hash == null) continue;
      final previous = state[file.stateKey];
      final unchanged = confirmsUnchanged(
        previous,
        hash,
        file.size,
        file.remotePath,
      );
      if (unchanged) {
        // The content is unchanged; only refresh the metadata record.
        state[file.stateKey] = {
          'sha256': hash,
          'size': file.size,
          'remotePath': file.remotePath,
          'id': file.id,
          'lastModified': file.lastModified,
        };
        continue;
      }
      // Upload candidate. Reuse the transfer identity when a pending
      // upload for the same bytes already exists (crash recovery).
      var uploadId = const Uuid().v4();
      final existingId = matchingPendingUploadId(
        previous,
        hash,
        file.remotePath,
      );
      if (existingId != null) {
        uploadId = existingId;
      }
      // The stored sha256 stays null while the upload is pending: the file
      // content is not confirmed at the destination yet, so a later run
      // must not treat the old hash as valid.
      state[file.stateKey] = {
        'sha256': null,
        'size': file.size,
        'remotePath': file.remotePath,
        'id': file.id,
        'lastModified': file.lastModified,
        'pendingSha256': hash,
        'pendingRemotePath': file.remotePath,
        'uploadId': uploadId,
      };
      var current = rootName;
      for (final segment in file.relativeDirectory
          .split('/')
          .where((part) => part.isNotEmpty)) {
        current = '$current/$segment';
        await _ensureRemoteFolder(current, createdFolders);
      }
      file.uploadId = uploadId;
      uploadFiles.add(file);
    }

    // Batch the state writes: one save before the uploads are enqueued
    // (so a crash between the write and the enqueue recovers the same
    // server session), and one after the uploads settle.
    await _saveState(state);

    onProgress?.call('Preparing uploads in $sourceName');

    // Phase 5: enqueue every upload candidate without waiting for the
    // first one. The UploadManager owns the bounded upload workers
    // (initial concurrency 3).
    var fileErrors = 0;
    if (uploadFiles.isNotEmpty) {
      final manager = UploadManager.current;
      manager.attach(api);
      await manager.ready;
      for (final file in uploadFiles) {
        try {
          final queuedId = await manager.enqueue(
            UploadSource(
              path: file.sourceUri,
              sourceUri: file.sourceUri,
              name: file.fileName,
              size: file.size,
              relativePath: file.relativePath,
            ),
            rootName,
            uploadId: file.uploadId,
          );
          if (queuedId != file.uploadId) {
            file.uploadId = queuedId;
            final record = Map<String, dynamic>.from(
              state[file.stateKey] ?? const <String, dynamic>{},
            );
            record['uploadId'] = queuedId;
            state[file.stateKey] = record;
          }
        } catch (error) {
          fileErrors++;
          onProgress?.call(
            'Could not queue $sourceName/${file.relative}: $error',
          );
          final failed = Map<String, dynamic>.from(
            state[file.stateKey] ?? const <String, dynamic>{},
          );
          failed
            ..remove('pendingSha256')
            ..remove('pendingRemotePath')
            ..remove('uploadId');
          state[file.stateKey] = failed;
        }
      }
      await _saveState(state);

      // Phase 6: wait for the enqueued uploads to settle, then verify
      // each completed upload against its source hash and destination.
      for (final file in uploadFiles) {
        final uploadId = file.uploadId;
        if (uploadId == null || uploadId.isEmpty) continue;
        try {
          final transfer = await manager.waitForCompletion(uploadId);
          if (transfer.state != UploadState.completed) {
            throw StateError(
              transfer.error ??
                  'The upload was ${transfer.state.name} before completion.',
            );
          }
          final completed = await api.uploadStatus(uploadId);
          _verifyCompletedUpload(
            completed,
            size: file.size,
            expectedSha256: file.hash!,
            expectedRemotePath: file.remotePath,
          );
          state[file.stateKey] = {
            'sha256': file.hash,
            'size': file.size,
            'remotePath': file.remotePath,
            'id': file.id,
            'lastModified': file.lastModified,
          };
          uploaded++;
        } catch (error) {
          fileErrors++;
          if (error is _UploadIntegrityException) {
            // The server published bytes that differ from the pre-upload
            // hash. Drop the transfer identity so the next run retries.
            final failed = Map<String, dynamic>.from(
              state[file.stateKey] ?? const <String, dynamic>{},
            );
            failed
              ..remove('pendingSha256')
              ..remove('pendingRemotePath')
              ..remove('uploadId');
            state[file.stateKey] = failed;
          }
          onProgress?.call(
            'Could not back up $sourceName/${file.relative}: $error',
          );
        }
      }
    }
    await _saveState(state);
    return (uploaded: uploaded, checked: checked, errors: errors + fileErrors);
  }

  /// Manually backs up every configured folder. Existing files are checked by
  /// content hash; new or modified files upload. Local deletions never delete
  /// their server copies, and cloud files are never downloaded to the phone.
  Future<({int uploaded, int errors, String? error})> sync({
    void Function(String)? onProgress,
    bool forceHash = false,
  }) async {
    final records = await folderRecords();
    if (records.isEmpty) {
      return (
        uploaded: 0,
        errors: 1,
        error: 'Add at least one phone folder to back up first.',
      );
    }
    try {
      final state = await _loadState();
      await _migrateLegacyState(records, state);
      final createdFolders = <String>{};
      var uploaded = 0;
      var errors = 0;
      var checked = 0;
      for (final folder in records) {
        try {
          final result = await _syncOneFolder(
            folder: folder,
            state: state,
            createdFolders: createdFolders,
            onProgress: onProgress,
            forceHash: forceHash,
          );
          uploaded += result.uploaded;
          checked += result.checked;
          errors += result.errors;
          await _saveState(state);
        } catch (error) {
          errors++;
          onProgress?.call('Could not scan ${folder['name']}: $error');
        }
      }
      // "Last synced" means every selected source completed, not merely
      // that an attempt was made. Partial failures remain visible in the
      // result and do not advance this successful-sync timestamp.
      if (errors == 0) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _lastSyncKey,
          DateTime.now().toUtc().toIso8601String(),
        );
      }
      onProgress?.call(
        uploaded == 0
            ? 'Checked $checked file(s); no new or changed files.'
            : 'Uploaded $uploaded file(s); checked $checked file(s).',
      );
      return (
        uploaded: uploaded,
        errors: errors,
        error: errors > 0
            ? 'Checked $checked file(s), uploaded $uploaded, and encountered $errors error(s).'
            : null,
      );
    } on PlatformException catch (error) {
      return (
        uploaded: 0,
        errors: 1,
        error: error.code == 'open_failed' || error.code == 'read_failed'
            ? 'Android could not read a selected folder. Re-select that folder in Sync Center.'
            : (error.message ?? 'The selected folder could not be read.'),
      );
    } catch (error) {
      return (uploaded: 0, errors: 1, error: error.toString());
    }
  }
}
