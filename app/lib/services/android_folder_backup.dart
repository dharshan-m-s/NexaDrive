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

  /// Milliseconds since the epoch, already validated to be positive.
  final int? lastModified;
  final int size;
  final String fileName;
  final String relativeDirectory;
  final String relativePath;
  final String remotePath;
  final String stateKey;
  String? hash;
  bool needsHash = false;
  bool reusedFingerprint = false;
  String? uploadId;
}

/// What the server currently holds for one path.
class _RemoteFile {
  const _RemoteFile(
      {required this.size, required this.sha256, required this.folder});

  final int? size;
  final String? sha256;
  final bool folder;
}

/// Every remote path and what it holds, built from one server manifest call.
typedef _RemoteIndex = Map<String, _RemoteFile>;

/// The verified outcome of one configured folder.
///
/// A folder is [complete] only when the scan finished, every discovered file
/// was either verified unchanged on the server or uploaded and verified, and
/// nothing was skipped or left pending.
class FolderSyncStats {
  const FolderSyncStats({
    required this.uri,
    required this.name,
    required this.remoteName,
    this.scanComplete = false,
    this.discovered = 0,
    this.directories = 0,
    this.validFiles = 0,
    this.unchanged = 0,
    this.uploaded = 0,
    this.reuploads = 0,
    this.failed = 0,
    this.skipped = 0,
    this.pending = 0,
    this.scanErrors = 0,
    this.uploadErrors = 0,
    this.error,
    this.issues = const <String>[],
  });

  /// Stable identity of the configured source.
  final String uri;
  final String name;
  final String remoteName;
  final bool scanComplete;

  /// Every entry the scanner visited (files and directories).
  final int discovered;
  final int directories;

  /// Files with usable metadata.
  final int validFiles;

  /// Files confirmed unchanged on the server.
  final int unchanged;

  /// Files uploaded and verified this run.
  final int uploaded;

  /// Files that needed an upload (changed, new or missing remotely).
  final int reuploads;
  final int failed;
  final int skipped;
  final int pending;
  final int scanErrors;
  final int uploadErrors;

  /// Folder-level failure. A folder with an error is never synced.
  final String? error;

  /// Human-readable reasons for skipped or failed files.
  final List<String> issues;

  bool get complete =>
      scanComplete &&
      error == null &&
      failed == 0 &&
      pending == 0 &&
      skipped == 0 &&
      scanErrors == 0 &&
      uploadErrors == 0;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'uri': uri,
        'name': name,
        'remoteName': remoteName,
        'scanComplete': scanComplete,
        'discovered': discovered,
        'directories': directories,
        'validFiles': validFiles,
        'unchanged': unchanged,
        'uploaded': uploaded,
        'reuploads': reuploads,
        'failed': failed,
        'skipped': skipped,
        'pending': pending,
        'scanErrors': scanErrors,
        'uploadErrors': uploadErrors,
        'error': error,
        'complete': complete,
      };
}

/// The result of one sync run across every configured folder.
class FolderBackupResult {
  const FolderBackupResult({
    this.folders = const <FolderSyncStats>[],
    this.uploaded = 0,
    this.checked = 0,
    this.errors = 0,
    this.error,
  });

  final List<FolderSyncStats> folders;
  final int uploaded;
  final int checked;

  /// Folders that did not finish. Zero means every folder is complete.
  final int errors;
  final String? error;

  bool get allSynced =>
      folders.isNotEmpty && folders.every((FolderSyncStats f) => f.complete);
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
/// unchanged locally: the saved hash equals the file's hash, the size
/// matches and the intended remote destination path matches.
///
/// This is only a local check. A real sync must also compare the server's
/// manifest entry; see [_remoteMatches].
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

/// Whether the server copy at [remote] holds exactly [hash] and [size].
///
/// A saved local fingerprint is never enough on its own: the remote file may
/// have been deleted or replaced since the last upload.
bool _remoteMatches(_RemoteFile? remote, String hash, int size) {
  if (remote == null || remote.folder) return false;
  if (remote.size != null && remote.size != size) return false;
  final sha = remote.sha256;
  if (sha != null && sha.isNotEmpty) return sha == hash;
  // No checksum from the server, so a matching size is the strongest
  // evidence available. A missing size cannot prove anything.
  return remote.size != null;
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
  static const _resultsKey = 'android_sync_folder_results_v1';
  static const _channel = MethodChannel('nexadrive/folder_picker');

  /// The sync currently running, if any.
  ///
  /// Two overlapping runs would each hold their own copy of the fingerprint
  /// map and overwrite one another, so the second caller joins the first.
  static Future<FolderBackupResult>? _inFlight;

  Future<DateTime?> lastSyncAt() async {
    final prefs = await SharedPreferences.getInstance();
    return DateTime.tryParse(prefs.getString(_lastSyncKey) ?? '')?.toLocal();
  }

  /// The per-folder outcomes of the last run, so a restarted app still shows
  /// which folders are incomplete instead of trusting one old timestamp.
  Future<List<FolderSyncStats>> lastFolderResults() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_resultsKey);
    if (raw == null || raw.isEmpty) return const <FolderSyncStats>[];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const <FolderSyncStats>[];
      return decoded.whereType<Map>().map((entry) {
        final map = Map<String, dynamic>.from(entry);
        int read(String key) => (map[key] as num?)?.toInt() ?? 0;
        return FolderSyncStats(
          uri: map['uri']?.toString() ?? '',
          name: map['name']?.toString() ?? 'Phone backup',
          remoteName: map['remoteName']?.toString() ?? 'Phone backup',
          scanComplete: map['scanComplete'] == true,
          discovered: read('discovered'),
          directories: read('directories'),
          validFiles: read('validFiles'),
          unchanged: read('unchanged'),
          uploaded: read('uploaded'),
          reuploads: read('reuploads'),
          failed: read('failed'),
          skipped: read('skipped'),
          pending: read('pending'),
          scanErrors: read('scanErrors'),
          uploadErrors: read('uploadErrors'),
          error: map['error']?.toString(),
        );
      }).toList(growable: false);
    } catch (_) {
      return const <FolderSyncStats>[];
    }
  }

  Future<void> _saveResults(List<FolderSyncStats> stats) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _resultsKey,
        jsonEncode(stats.map((s) => s.toJson()).toList()),
      );
    } catch (_) {
      // A failed result cache must not fail the sync itself.
    }
  }

  /// A copy of the configured sources. URI is the stable identity; labels are
  /// display/remote folder names and can be changed without losing permission.
  ///
  /// Entries are deduplicated by URI, never by display name: two folders with
  /// the same name are different sources and both must sync.
  Future<List<Map<String, String>>> folderRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_foldersKey);
    if (raw != null && raw.isNotEmpty) {
      Object? decoded;
      try {
        decoded = jsonDecode(raw);
      } catch (_) {
        // A corrupt list must be reported, not silently treated as "no
        // folders": that is how a whole backup can appear configured but do
        // nothing.
        throw const FormatException(
          'The saved phone folder list is damaged. Remove and add the folders again.',
        );
      }
      if (decoded is List) {
        final seen = <String>{};
        final records = <Map<String, String>>[];
        for (final entry in decoded.whereType<Map>()) {
          final map = Map<String, dynamic>.from(entry);
          final uri = map['uri']?.toString() ?? '';
          if (uri.isEmpty || !seen.add(uri)) continue;
          final name = map['name']?.toString() ?? 'Phone backup';
          records.add(<String, String>{
            'uri': uri,
            'name': name,
            'remoteName': map['remoteName']?.toString() ?? name,
          });
        }
        return records;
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
      if (payload['scanComplete'] == false) {
        throw StateError(
            'Android could not finish scanning the selected folder.');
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
    await prefs.remove(_resultsKey);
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

  /// Lists a stored folder source, re-asking for access when the stored SAF
  /// tree is no longer readable (the user revoked the grant in settings or
  /// denied the original picker).
  ///
  /// A missing tree used to fail the whole sync. Now the folder is re-picked
  /// through the system picker — which asks for permission again — and the
  /// stored record is updated to the new tree URI. Returns null only when
  /// the re-selection is cancelled.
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
    // The new URI is the same folder only if the user picked it again. Keep
    // the destination name and migrate fingerprints before persisting.
    await _replaceFolderUri(uri, newUri);
    return (uri: newUri, payload: retry);
  }

  /// Replaces a stored folder record's URI after a re-pick, so later syncs
  /// and the Sync Center read the new tree.
  ///
  /// The remote destination name is preserved, and every fingerprint stored
  /// under the old URI is re-keyed to the new one. If migration cannot be
  /// persisted, the URI is not replaced: losing the sync history silently
  /// would force a full re-upload.
  Future<void> _replaceFolderUri(String oldUri, String newUri) async {
    if (oldUri == newUri) return;
    final records = List<Map<String, String>>.of(await folderRecords());
    final index = records.indexWhere((entry) => entry['uri'] == oldUri);
    if (index < 0) return;

    final state = await _loadState();
    final migrated = <String, Map<String, dynamic>>{};
    final oldPrefix = '$oldUri::';
    for (final entry in state.entries) {
      if (!entry.key.startsWith(oldPrefix)) continue;
      final relative = entry.key.substring(oldPrefix.length);
      final target = '$newUri::$relative';
      final existing = state[target];
      if (existing != null) {
        // Another record already owns the destination key. Only drop the old
        // record when it describes exactly the same remote file; otherwise
        // keep both so no valid record is overwritten.
        final sameFile = existing['remotePath'] == entry.value['remotePath'] &&
            existing['sha256'] == entry.value['sha256'] &&
            (existing['size'] as num?)?.toInt() ==
                (entry.value['size'] as num?)?.toInt();
        if (!sameFile) continue;
      }
      migrated[target] = entry.value;
    }
    if (migrated.isNotEmpty) {
      // Persist the migrated fingerprints first. A failed write throws here,
      // and the caller leaves the old URI and history untouched.
      state
        ..removeWhere((key, _) => key.startsWith(oldPrefix))
        ..addAll(migrated);
      await _saveState(state);
    }

    records[index] = {...records[index], 'uri': newUri};
    await _saveFolderRecords(records);
  }

  /// Reads the server's complete file list once per sync.
  ///
  /// One call replaces hundreds of per-file existence checks and gives the
  /// size and checksum needed to prove the remote copy is still correct.
  Future<_RemoteIndex> _fetchRemoteIndex({
    required List<Map<String, String>> roots,
    String? deviceId,
    String? deviceName,
    String? platform,
  }) async {
    try {
      final manifest = await api.syncManifest(
        deviceId: deviceId,
        deviceName: deviceName,
        platform: platform,
      );
      final entries = manifest['entries'];
      if (entries is! List) {
        throw StateError('The server did not return a complete file list.');
      }
      final index = <String, _RemoteFile>{};
      for (final raw in entries) {
        if (raw is! Map) continue;
        final path = raw['path']?.toString();
        if (path == null || path.isEmpty) continue;
        final folder = raw['kind']?.toString() == 'folder';
        index[path.toLowerCase()] = _RemoteFile(
          size: (raw['size'] as num?)?.toInt(),
          sha256: raw['sha256']?.toString(),
          folder: folder,
        );
      }
      return index;
    } catch (_) {
      // Older servers may not expose the manifest endpoint. Fall back to a
      // directory walk: one request per folder, never one per file. Sizes
      // are still compared, so a deleted or resized file is repaired.
      final index = <String, _RemoteFile>{};
      for (final record in roots) {
        await _walkRemote(record['remoteName']!, index);
      }
      return index;
    }
  }

  /// Adds every entry below [path] to [index] by walking the file list API.
  Future<void> _walkRemote(String path, _RemoteIndex index) async {
    final visited = <String>{};
    final queue = <String>[path];
    while (queue.isNotEmpty) {
      final current = queue.removeAt(0);
      if (!visited.add(current)) continue;
      if (visited.length > 20000) {
        throw StateError('The server file list is too large to verify.');
      }
      List<Map<String, dynamic>> entries;
      try {
        entries = await api.listFiles(current);
      } on ApiException catch (error) {
        // A folder that does not exist holds no files: every expected file
        // below it must be uploaded again.
        if (error.status == 404) continue;
        rethrow;
      }
      for (final entry in entries) {
        final entryPath = entry['path']?.toString();
        if (entryPath == null || entryPath.isEmpty) continue;
        final folder = entry['kind']?.toString() == 'folder';
        index[entryPath.toLowerCase()] = _RemoteFile(
          size: (entry['size'] as num?)?.toInt(),
          sha256: entry['sha256']?.toString(),
          folder: folder,
        );
        if (folder) queue.add(entryPath);
      }
    }
  }

  /// Resolves a size the provider did not report, or null when the provider
  /// cannot establish one. A document with an unknown size must be reported
  /// as a failure instead of being uploaded with wrong metadata.
  Future<int?> _resolveUnknownSize(String uri) async {
    try {
      final size = await _channel.invokeMethod<int>(
        'documentSize',
        <String, Object>{'uri': uri},
      );
      if (size != null && size >= 0) return size;
    } catch (_) {
      // The provider refused; the caller reports the file.
    }
    return null;
  }

  Future<FolderSyncStats> _syncOneFolder({
    required Map<String, String> folder,
    required Map<String, Map<String, dynamic>> state,
    required Set<String> createdFolders,
    required _RemoteIndex remoteIndex,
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
    final payload = source.payload;
    if (uri != folderUri) {
      // The re-pick migrated the fingerprint keys on disk. Reload so this run
      // reuses them instead of hashing everything and overwriting the
      // migrated state with the stale in-memory copy.
      final reloaded = await _loadState();
      state
        ..clear()
        ..addAll(reloaded);
    }
    final rawFiles = payload['files'];
    if (rawFiles is! List) {
      throw StateError('Android did not return a file list for “$sourceName”.');
    }
    if (payload['scanComplete'] != true) {
      throw StateError(
        'Android could not finish scanning “$sourceName”. Nothing was uploaded.',
      );
    }
    final counts = payload['counts'] is Map
        ? Map<String, dynamic>.from(payload['counts'] as Map)
        : const <String, dynamic>{};
    final discovered =
        (counts['discovered'] as num?)?.toInt() ?? rawFiles.length;
    final directories = (counts['directories'] as num?)?.toInt() ?? 0;
    final reportedValid =
        (counts['validFiles'] as num?)?.toInt() ?? rawFiles.length;
    if (reportedValid != rawFiles.length) {
      throw StateError(
        'The scan of “$sourceName” is inconsistent '
        '($reportedValid reported, ${rawFiles.length} received).',
      );
    }
    final scanIssues = <String>[];
    final nativeErrors = payload['scanErrors'];
    if (nativeErrors is List) {
      for (final raw in nativeErrors) {
        if (raw is Map) {
          final path = raw['path']?.toString() ?? 'unknown';
          final reason = raw['reason']?.toString() ?? 'could not be read';
          scanIssues.add('$path: $reason');
        }
      }
    }
    final scanErrors = scanIssues.length;
    var skipped = (counts['skipped'] as num?)?.toInt() ?? 0;
    final duplicateIds = (counts['duplicateIds'] as num?)?.toInt() ?? 0;

    await _ensureRemoteFolder(rootName, createdFolders);
    var uploaded = 0;
    var unchanged = 0;
    var metadataFailures = 0;
    var uploadErrors = 0;
    var pending = 0;
    var reuploads = 0;
    final issues = <String>[...scanIssues];
    final seenRemotePaths = <String>{};
    final seenIds = <String>{};

    // Phase 1: parse the metadata the native scanner already collected.
    // No file is opened here unless its size is unknown.
    final files = <_FolderFile>[];
    for (final item in rawFiles) {
      if (item is! Map) {
        metadataFailures++;
        issues.add('A scan entry was not a document.');
        continue;
      }
      final file = Map<String, dynamic>.from(item);
      final sourceUri = file['sourceUri']?.toString();
      final relative = file['path']?.toString() ?? '';
      final name = file['name']?.toString().trim() ?? '';
      final id = file['id']?.toString();
      final rawModified = (file['lastModified'] as num?)?.toInt();
      final lastModified =
          rawModified != null && rawModified > 0 ? rawModified : null;
      var size = (file['size'] as num?)?.toInt();
      if (sourceUri == null || sourceUri.isEmpty || name.isEmpty) {
        metadataFailures++;
        issues.add(
          '${relative.isEmpty ? name : relative}: the document has no usable '
          'URI or name.',
        );
        continue;
      }
      if (size == null || size < 0) {
        size = await _resolveUnknownSize(sourceUri);
      }
      if (size == null || size < 0) {
        metadataFailures++;
        issues.add('$name: the file size could not be determined.');
        continue;
      }
      final segments = relative
          .split('/')
          .where((part) => part.isNotEmpty)
          .map(_safePathSegment)
          .toList(growable: false);
      if (segments.isEmpty) {
        metadataFailures++;
        issues.add('$name: the file has no relative path.');
        continue;
      }
      if (id != null && id.isNotEmpty && !seenIds.add(id)) {
        skipped++;
        issues.add('$name: the provider returned this document twice.');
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
        skipped++;
        issues.add(
          'Two source items map to the same backup path: $remotePath',
        );
        continue;
      }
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
        stateKey: '$uri::$relative',
      ));
    }

    onProgress?.call('Checked ${files.length} file(s) in $sourceName');

    // Phase 2: decide which files can reuse a saved fingerprint.
    // A reuse needs a saved hash, the same document identity, the same
    // size, a known, unchanged last-modified timestamp and the same
    // remote destination path.
    for (final file in files) {
      if (forceHash) {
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
        file.reusedFingerprint = true;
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
        metadataFailures++;
        issues.add('${file.relative}: the file could not be read.');
        continue;
      }
      file.hash = hash;
    }

    // Phase 4: compare every file with the server's own manifest. A local
    // fingerprint alone is never proof: the remote file may have been
    // deleted or replaced since the last upload.
    final uploadFiles = <_FolderFile>[];
    for (final file in files) {
      final hash = file.hash;
      if (hash == null) continue;
      final remote = remoteIndex[file.remotePath.toLowerCase()];
      if (_remoteMatches(remote, hash, file.size)) {
        unchanged++;
        state[file.stateKey] = {
          'sha256': hash,
          'size': file.size,
          'remotePath': file.remotePath,
          'id': file.id,
          'lastModified': file.lastModified,
        };
        continue;
      }
      reuploads++;
      final previous = state[file.stateKey];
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

    // Phase 5: enqueue every upload candidate without waiting for the
    // first one. The UploadManager owns the bounded upload workers
    // (initial concurrency 3).
    var queueFailures = 0;
    if (uploadFiles.isNotEmpty) {
      onProgress?.call('Preparing uploads in $sourceName');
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
          queueFailures++;
          issues.add('${file.relative}: could not queue the upload ($error).');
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
            if (transfer.state == UploadState.paused) {
              pending++;
              issues.add(
                '${file.relative}: the upload is paused, so it is not backed up.',
              );
              continue;
            }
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
          onProgress?.call(
            'Uploaded ${file.relative} ($uploaded of ${uploadFiles.length}) '
            'from $sourceName',
          );
        } catch (error) {
          uploadErrors++;
          issues.add('${file.relative}: $error');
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

    final failed = metadataFailures + uploadErrors + queueFailures;
    return FolderSyncStats(
      uri: uri,
      name: sourceName,
      remoteName: rootName,
      scanComplete: true,
      discovered: discovered,
      directories: directories,
      validFiles: files.length,
      unchanged: unchanged,
      uploaded: uploaded,
      reuploads: reuploads,
      failed: failed,
      skipped: skipped + duplicateIds,
      pending: pending,
      scanErrors: scanErrors,
      uploadErrors: uploadErrors + queueFailures,
      issues: issues,
    );
  }

  /// Manually backs up every configured folder. Existing files are checked by
  /// content hash; new or modified files upload. Local deletions never delete
  /// their server copies, and cloud files are never downloaded to the phone.
  ///
  /// Every configured folder is processed independently, even when an earlier
  /// one fails. The result carries one entry per folder.
  Future<FolderBackupResult> sync({
    void Function(String)? onProgress,
    bool forceHash = false,
    String? deviceId,
    String? deviceName,
    String? platform,
  }) {
    final running = _inFlight;
    if (running != null) {
      onProgress?.call('A sync is already running…');
      return running;
    }
    final started = _syncAll(
      onProgress: onProgress,
      forceHash: forceHash,
      deviceId: deviceId,
      deviceName: deviceName,
      platform: platform,
    );
    _inFlight = started;
    return started.whenComplete(() {
      if (identical(_inFlight, started)) _inFlight = null;
    });
  }

  Future<FolderBackupResult> _syncAll({
    required void Function(String)? onProgress,
    required bool forceHash,
    String? deviceId,
    String? deviceName,
    String? platform,
  }) async {
    List<Map<String, String>> records;
    try {
      records = await folderRecords();
    } catch (error) {
      return FolderBackupResult(
        errors: 1,
        error: error is FormatException ? error.message : error.toString(),
      );
    }
    if (records.isEmpty) {
      return const FolderBackupResult(
        errors: 1,
        error: 'Add at least one phone folder to back up first.',
      );
    }

    final stats = <FolderSyncStats>[];
    var uploaded = 0;
    var checked = 0;
    try {
      final state = await _loadState();
      await _migrateLegacyState(records, state);

      // Acquire the remote list once. Without it the run cannot prove that a
      // saved fingerprint still matches the server, so it must not claim
      // success.
      _RemoteIndex? remoteIndex;
      String? remoteError;
      try {
        remoteIndex = await _fetchRemoteIndex(
          roots: records,
          deviceId: deviceId,
          deviceName: deviceName,
          platform: platform,
        );
      } catch (error) {
        remoteError = error.toString();
        onProgress?.call('Could not verify the server copy: $error');
      }

      final createdFolders = <String>{};
      for (final folder in records) {
        FolderSyncStats folderStats;
        if (remoteIndex == null) {
          // The remote list is unavailable, so nothing may be reported as
          // synced. Still list the folder: a revoked grant gets repaired on
          // the spot, and a broken tree is surfaced instead of hidden.
          try {
            await _listFolderSource(folder['uri']!);
          } catch (_) {
            // The verification error below already explains the failure.
          }
          folderStats = FolderSyncStats(
            uri: folder['uri']!,
            name: folder['name']!,
            remoteName: folder['remoteName']!,
            error: 'Could not verify the server copy: $remoteError',
          );
        } else {
          try {
            folderStats = await _syncOneFolder(
              folder: folder,
              state: state,
              createdFolders: createdFolders,
              remoteIndex: remoteIndex,
              onProgress: onProgress,
              forceHash: forceHash,
            );
          } catch (error) {
            folderStats = FolderSyncStats(
              uri: folder['uri']!,
              name: folder['name']!,
              remoteName: folder['remoteName']!,
              error: error.toString(),
            );
            onProgress?.call(
              'Could not back up ${folder['name']}: $error',
            );
          }
        }
        stats.add(folderStats);
        uploaded += folderStats.uploaded;
        checked += folderStats.validFiles;
        // Persist after every folder so one failure cannot lose another
        // folder's progress.
        try {
          await _saveState(state);
        } catch (error) {
          folderStats = FolderSyncStats(
            uri: folderStats.uri,
            name: folderStats.name,
            remoteName: folderStats.remoteName,
            scanComplete: folderStats.scanComplete,
            discovered: folderStats.discovered,
            directories: folderStats.directories,
            validFiles: folderStats.validFiles,
            unchanged: folderStats.unchanged,
            uploaded: folderStats.uploaded,
            reuploads: folderStats.reuploads,
            failed: folderStats.failed,
            skipped: folderStats.skipped,
            pending: folderStats.pending,
            scanErrors: folderStats.scanErrors,
            uploadErrors: folderStats.uploadErrors,
            error: 'Could not save the backup state: $error',
            issues: folderStats.issues,
          );
          stats[stats.length - 1] = folderStats;
        }
        onProgress?.call(_folderSummary(folderStats));
      }

      await _saveResults(stats);
      final failedFolders =
          stats.where((FolderSyncStats s) => !s.complete).length;
      final allSynced = stats.every((FolderSyncStats s) => s.complete);
      // "Last synced" means every selected source completed, not merely
      // that an attempt was made. Partial failures remain visible in the
      // result and do not advance this successful-sync timestamp.
      if (allSynced) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          _lastSyncKey,
          DateTime.now().toUtc().toIso8601String(),
        );
      }
      return FolderBackupResult(
        folders: stats,
        uploaded: uploaded,
        checked: checked,
        errors: failedFolders,
        error: allSynced
            ? null
            : failedFolders == 1
                ? 'One selected folder is not completely backed up.'
                : '$failedFolders selected folders are not completely '
                    'backed up.',
      );
    } on PlatformException catch (error) {
      return FolderBackupResult(
        folders: stats,
        errors: 1,
        error: error.code == 'open_failed' || error.code == 'read_failed'
            ? 'Android could not read a selected folder. Re-select that folder in Sync Center.'
            : (error.message ?? 'The selected folder could not be read.'),
      );
    } catch (error) {
      return FolderBackupResult(
        folders: stats,
        uploaded: uploaded,
        checked: checked,
        errors: 1,
        error: error.toString(),
      );
    }
  }

  String _folderSummary(FolderSyncStats stats) {
    if (!stats.complete) {
      final reason = stats.error ??
          '${stats.failed} failed, ${stats.skipped} skipped, '
              '${stats.pending} pending';
      return '${stats.name}: incomplete ($reason)';
    }
    if (stats.validFiles == 0) {
      return '${stats.name}: empty and verified';
    }
    return '${stats.name}: ${stats.unchanged} unchanged, '
        '${stats.uploaded} uploaded';
  }
}
