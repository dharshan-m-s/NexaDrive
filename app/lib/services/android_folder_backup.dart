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
        // Kept short so a failed file stays discoverable after a restart
        // without growing the saved value without bound.
        'issues': issues.take(20).toList(growable: false),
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

/// Whether the server copy at [remote] provably holds exactly [hash] and
/// [size].
///
/// A saved local fingerprint is never enough on its own: the remote file may
/// have been deleted or replaced since the last upload. A matching size is
/// never enough either, because two different files can have the same length.
/// Only a server-reported SHA-256 that equals [hash] proves the remote copy is
/// the same content. When the server reports no checksum the file is an upload
/// candidate: slower, but never wrong.
bool _remoteMatches(_RemoteFile? remote, String hash, int size) {
  if (remote == null || remote.folder) return false;
  if (remote.size != null && remote.size != size) return false;
  final sha = remote.sha256;
  if (sha == null || sha.isEmpty) return false;
  return sha.toLowerCase() == hash.toLowerCase();
}

/// The saved folder configuration cannot be used as it stands.
///
/// The raw value is left untouched so a user (or a later repair) can recover
/// the valid records. The message is safe to show in the UI.
class FolderConfigurationException implements Exception {
  const FolderConfigurationException(
    this.message, {
    this.issues = const <String>[],
  });

  final String message;
  final List<String> issues;

  @override
  String toString() =>
      issues.isEmpty ? message : '$message (${issues.take(3).join('; ')})';
}

/// A remote backup folder is already owned by a different configured source.
///
/// Two phone folders must never write into the same backup folder: one would
/// silently overwrite the other. The conflict is reported instead of guessed
/// away.
class RemoteDestinationConflict implements Exception {
  const RemoteDestinationConflict(this.message);

  final String message;

  @override
  String toString() => message;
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
  static const _destinationsKey = 'android_sync_destinations_v1';

  /// Highest folder-list schema this build understands.
  static const int _folderFormatVersion = 3;
  static const _channel = MethodChannel('nexadrive/folder_picker');

  /// Whole-folder enumeration deadline. A provider that stops answering must
  /// not hold the remaining folders.
  static Duration scanPageTimeout = const Duration(seconds: 120);

  /// Minimum time an upload of any size is allowed to take.
  static const Duration minimumUploadTimeout = Duration(minutes: 5);

  /// Additional upload time granted per 256 KiB of file content, so a slow
  /// link gets a larger budget without letting a dead transfer hang forever.
  static Duration uploadTimeoutFor(int size) {
    final extra = Duration(seconds: size ~/ (256 * 1024));
    final total = minimumUploadTimeout + extra;
    return total > const Duration(minutes: 30)
        ? const Duration(minutes: 30)
        : total;
  }

  /// Folders removed while a sync is running. Their uploads must stop and
  /// their state must never be written again.
  static final Set<String> _removedDuringSync = <String>{};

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
          issues: (map['issues'] as List?) != null
              ? (map['issues'] as List)
                  .map((issue) => issue.toString())
                  .take(20)
                  .toList(growable: false)
              : const <String>[],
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
        // nothing. The stored value is left in place for recovery.
        throw const FolderConfigurationException(
          'The saved phone folder list is damaged. Remove and add the folders again.',
          issues: <String>['the saved value is not valid JSON'],
        );
      }
      final List<dynamic> entries;
      if (decoded is List) {
        entries = decoded;
      } else if (decoded is Map) {
        // A versioned envelope is accepted so the format can change without
        // guessing what an unknown shape means.
        final version = (decoded['version'] as num?)?.toInt();
        if (version == null || version > _folderFormatVersion) {
          throw FolderConfigurationException(
            'The saved phone folder list uses a newer format than this build supports. Update NexaDrive.',
            issues: <String>['schema version $version'],
          );
        }
        final folders = decoded['folders'];
        if (folders is! List) {
          throw const FolderConfigurationException(
            'The saved phone folder list is damaged. Remove and add the folders again.',
            issues: <String>['the folder list is missing'],
          );
        }
        entries = folders;
      } else {
        throw FolderConfigurationException(
          'The saved phone folder list is damaged. Remove and add the folders again.',
          issues: <String>['unexpected saved value: ${decoded.runtimeType}'],
        );
      }

      final seenUris = <String>{};
      final seenIds = <String>{};
      final records = <Map<String, String>>[];
      final issues = <String>[];
      for (var index = 0; index < entries.length; index++) {
        final entry = entries[index];
        final label = 'folder #${index + 1}';
        if (entry is! Map) {
          issues.add('$label is not a folder record');
          continue;
        }
        final map = Map<String, dynamic>.from(entry);
        final uri = map['uri']?.toString().trim() ?? '';
        if (uri.isEmpty) {
          issues.add('$label has no folder URI');
          continue;
        }
        if (!uri.startsWith('content://')) {
          issues.add('$label has an invalid folder URI');
          continue;
        }
        if (!seenUris.add(uri)) {
          issues.add('$label repeats another folder URI');
          continue;
        }
        final id = map['id']?.toString().trim() ?? '';
        if (id.isNotEmpty && !seenIds.add(id)) {
          issues.add('$label repeats another folder id');
          continue;
        }
        final name = map['name']?.toString().trim() ?? '';
        if (name.isEmpty) {
          issues.add('$label has no name');
          continue;
        }
        final remoteName = map['remoteName']?.toString().trim() ?? '';
        if (remoteName.isEmpty) {
          issues.add('$label has no backup folder name');
          continue;
        }
        records.add(<String, String>{
          'uri': uri,
          'name': name,
          'remoteName': remoteName,
        });
      }
      if (issues.isNotEmpty) {
        // A modern list exists, so a legacy single-folder setting must not be
        // used instead: that would sync a subset of folders without telling
        // anyone. Nothing is dropped from storage either.
        throw FolderConfigurationException(
          'The saved phone folder list has ${issues.length} damaged record(s). Repair or remove them.',
          issues: issues,
        );
      }
      return records;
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

  /// Drops invalid folder records while keeping every valid one.
  ///
  /// This is the explicit recovery path: the user is told which records were
  /// discarded, and no valid configuration disappears silently.
  Future<List<String>> repairFolderRecords() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_foldersKey);
    if (raw == null || raw.isEmpty) return const <String>[];
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } catch (_) {
      return const <String>['the saved value is not valid JSON'];
    }
    final List<dynamic> entries = decoded is Map && decoded['folders'] is List
        ? (decoded['folders'] as List)
        : decoded is List
            ? decoded
            : const <dynamic>[];
    final kept = <Map<String, String>>[];
    final dropped = <String>[];
    final seen = <String>{};
    for (var index = 0; index < entries.length; index++) {
      final entry = entries[index];
      final label = 'folder #${index + 1}';
      if (entry is! Map) {
        dropped.add(label);
        continue;
      }
      final map = Map<String, dynamic>.from(entry);
      final uri = map['uri']?.toString().trim() ?? '';
      final name = map['name']?.toString().trim() ?? '';
      final remoteName = map['remoteName']?.toString().trim() ?? '';
      if (uri.isEmpty ||
          !uri.startsWith('content://') ||
          name.isEmpty ||
          remoteName.isEmpty ||
          !seen.add(uri)) {
        dropped.add(label);
        continue;
      }
      kept.add(<String, String>{
        'uri': uri,
        'name': name,
        'remoteName': remoteName,
      });
    }
    await _saveFolderRecords(kept);
    return dropped;
  }

  /// Which configured source owns each backup folder on the server.
  ///
  /// The mapping is stored as `{name: {uri, confirmed}}`. `confirmed` is true
  /// only when a server listing proved that the name was free (or already ours)
  /// at the time the folder was added.
  Future<Map<String, Map<String, String>>> _loadDestinations() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_destinationsKey);
    if (raw == null || raw.isEmpty) return <String, Map<String, String>>{};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return <String, Map<String, String>>{};
      final result = <String, Map<String, String>>{};
      decoded.forEach((key, value) {
        if (value is Map) {
          final confirmed = value['confirmed'];
          result[key.toString()] = <String, String>{
            'uri': value['uri']?.toString() ?? '',
            'confirmed':
                (confirmed == true || confirmed == 'true') ? 'true' : 'false',
          };
        }
      });
      return result;
    } catch (_) {
      return <String, Map<String, String>>{};
    }
  }

  Future<void> _saveDestinations(
    Map<String, Map<String, String>> destinations,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_destinationsKey, jsonEncode(destinations));
  }

  /// Whether any remote path lives at or below [name].
  bool _remoteFolderExists(_RemoteIndex index, String name) {
    final prefix = '$name/';
    for (final path in index.keys) {
      if (path == name || path.startsWith(prefix)) return true;
    }
    return false;
  }

  /// Returns the backup folder this source may write into.
  ///
  /// A name is only used when this source owns it and the server agrees. A
  /// pre-existing folder that this install never created is never merged
  /// into: the source gets a fresh, unused name instead, and the change is
  /// reported. Two configured sources can therefore never overwrite each
  /// other.
  Future<String> _resolveDestination({
    required Map<String, String> folder,
    required _RemoteIndex remoteIndex,
    required Map<String, Map<String, String>> destinations,
    required bool hasSavedState,
  }) async {
    final uri = folder['uri']!;
    var remoteName = folder['remoteName']!;
    final owner = destinations[remoteName];
    if (owner != null &&
        (owner['uri'] ?? '').isNotEmpty &&
        owner['uri'] != uri) {
      throw RemoteDestinationConflict(
        'Two phone folders are set to back up into “$remoteName”. Change or '
        'remove one of them before syncing.',
      );
    }
    final exists = _remoteFolderExists(remoteIndex, remoteName);
    final confirmed = owner?['confirmed'] == 'true';
    if (owner == null && (!exists || hasSavedState)) {
      // A record from an older build has no registry entry. If the folder
      // already holds files that this source backed up, its saved
      // fingerprints prove the folder is ours and it is adopted. Otherwise the
      // folder (if any) belongs to something else and is not merged into.
      destinations[remoteName] = <String, String>{
        'uri': uri,
        'confirmed': 'true',
      };
      await _saveDestinations(destinations);
      return remoteName;
    }
    if (!exists || confirmed) {
      if (!confirmed) {
        destinations[remoteName] = <String, String>{
          'uri': uri,
          'confirmed': 'true',
        };
        await _saveDestinations(destinations);
      }
      return remoteName;
    }

    // The name was never proved free at add time and a folder with it already
    // exists. It may belong to something else, so use a new name.
    final replacement =
        _unusedDestinationName(remoteName, remoteIndex, destinations);
    final records = List<Map<String, String>>.of(await folderRecords());
    final index = records.indexWhere((entry) => entry['uri'] == uri);
    if (index >= 0) {
      records[index] = <String, String>{
        ...records[index],
        'remoteName': replacement,
      };
      await _saveFolderRecords(records);
    }
    folder['remoteName'] = replacement;
    destinations[replacement] = <String, String>{
      'uri': uri,
      'confirmed': 'true',
    };
    await _saveDestinations(destinations);
    return replacement;
  }

  /// A backup folder name that neither the server nor another configured
  /// source uses.
  String _unusedDestinationName(
    String base,
    _RemoteIndex index,
    Map<String, Map<String, String>> destinations,
  ) {
    final used = <String>{
      ...destinations.keys.map((name) => name.toLowerCase()),
      ...index.keys.map((path) => path.split('/').first.toLowerCase()),
    };
    if (!used.contains(base.toLowerCase())) return base;
    var suffix = 2;
    while (used.contains('$base (Phone Backup $suffix)'.toLowerCase())) {
      suffix++;
    }
    return '$base (Phone Backup $suffix)';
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
      payload = await _scanFolder(uri);
      if (payload['files'] is! List) {
        throw StateError('Android could not read the selected folder.');
      }
      if (payload['scanComplete'] != true) {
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
    final localNames =
        records.map((entry) => entry['remoteName']!.toLowerCase()).toSet();
    // Do not silently merge a phone backup into an unrelated folder that
    // already exists in My Files. When the listing fails the destination is
    // recorded as unconfirmed: the next sync re-checks it against the server's
    // manifest and picks a free name before uploading anything.
    var listingWorked = true;
    final serverNames = <String>{};
    try {
      final existing = await api.listFiles('');
      serverNames.addAll(
        existing
            .map((entry) => entry['name']?.toString().toLowerCase() ?? '')
            .where((name) => name.isNotEmpty),
      );
    } catch (_) {
      listingWorked = false;
    }
    final used = <String>{...localNames, ...serverNames};
    var remoteName = base;
    var suffix = 2;
    while (used.contains(remoteName.toLowerCase())) {
      remoteName = '$base (Phone Backup $suffix)';
      suffix++;
    }
    final destinations = await _loadDestinations();
    destinations[remoteName] = <String, String>{
      'uri': uri,
      'confirmed': listingWorked.toString(),
    };
    await _saveDestinations(destinations);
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
    // Tell a running sync about the removal *before* the record disappears, so
    // it stops scheduling uploads for this source immediately.
    _removedDuringSync.add(uri);
    final records = List<Map<String, String>>.of(await folderRecords());
    final removed = records.any((entry) => entry['uri'] == uri);
    records.removeWhere((entry) => entry['uri'] == uri);
    await _saveFolderRecords(records);
    // Release any backup folder this source owned, so a later re-add does not
    // inherit the old destination.
    final destinations = await _loadDestinations();
    final hadDestination = destinations.length;
    destinations.removeWhere((_, value) => value['uri'] == uri);
    if (destinations.length != hadDestination) {
      await _saveDestinations(destinations);
    }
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
    await prefs.remove(_destinationsKey);
    for (final record in records) {
      await _releaseTreePermission(record['uri']!);
    }
  }

  Future<Map<String, Map<String, dynamic>>> _loadState() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_stateKey);
    if (raw == null || raw.isEmpty) return {};
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) {
        throw const FolderConfigurationException(
          'The saved backup fingerprints are damaged. Run a fresh folder check.',
          issues: <String>['the saved value is not an object'],
        );
      }
      return decoded.map(
        (key, value) => MapEntry(key, Map<String, dynamic>.from(value as Map)),
      );
    } on FolderConfigurationException {
      rethrow;
    } catch (_) {
      // A damaged fingerprint store must not silently become "nothing is
      // backed up" either. Preserve the raw value and say so.
      throw const FolderConfigurationException(
        'The saved backup fingerprints are damaged. Run a fresh folder check.',
        issues: <String>['the saved value is not a fingerprint map'],
      );
    }
  }

  /// Persists fingerprints, never for a folder that is no longer configured.
  ///
  /// A folder removed while a sync was running would otherwise be written back
  /// into the saved state by that run, and later be restored at the next
  /// start-up.
  Future<void> _saveState(
    Map<String, Map<String, dynamic>> state,
  ) async {
    final prefs = await SharedPreferences.getInstance();
    Map<String, Map<String, dynamic>> payload = state;
    try {
      final configured =
          (await folderRecords()).map((record) => '${record['uri']}::').toSet();
      payload = <String, Map<String, dynamic>>{};
      for (final entry in state.entries) {
        final separator = entry.key.indexOf('::');
        if (separator < 0) continue;
        final prefix = entry.key.substring(0, separator + 2);
        if (configured.contains(prefix)) payload[entry.key] = entry.value;
      }
    } catch (_) {
      // A damaged configuration must not discard valid fingerprints: write
      // what this run holds and let the configuration error surface.
    }
    await prefs.setString(_stateKey, jsonEncode(payload));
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
  /// hashed. The reason travels to [onError] so the folder result says why a
  /// file failed instead of only that it did.
  Future<String?> _hashFileForPipeline(
    String uri,
    int size, {
    void Function(Object error)? onError,
  }) async {
    try {
      return await _hashUri(uri, size);
    } catch (error) {
      onError?.call(error);
      return null;
    }
  }

  /// Compares the document with the metadata the scan captured.
  ///
  /// Returns null when the provider does not report enough to compare, which
  /// is handled explicitly by the callers instead of being assumed safe.
  Future<bool?> _documentMatchesScan(_FolderFile file) async {
    final meta = await ContentSource.documentMetadata(file.sourceUri);
    if (meta == null || meta.size == null || meta.lastModified == null) {
      return null;
    }
    if (meta.size != file.size) return false;
    if (file.lastModified != null && meta.lastModified != file.lastModified) {
      return false;
    }
    return true;
  }

  /// Re-hashes a file once when it changed while it was read, and reports
  /// whether [file].hash still describes the document on disk.
  Future<bool> _hashStable(_FolderFile file) async {
    final first = await _documentMatchesScan(file);
    if (first != false) return true;
    try {
      file.hash = await _hashUri(file.sourceUri, file.size);
    } catch (_) {
      return false;
    }
    return (await _documentMatchesScan(file)) != false;
  }

  /// Proves that the document still holds the bytes that were uploaded.
  ///
  /// Metadata alone cannot prove this: a write can keep both the size and the
  /// modification time. The bytes are read once more and compared with the
  /// hash that was uploaded, so a file that changes during the transfer is
  /// never recorded as backed up. Only uploaded files pay for this read.
  Future<bool> _sourceUnchangedAfterUpload(_FolderFile file) async {
    final matches = await _documentMatchesScan(file);
    if (matches == false) return false;
    try {
      final current = await _hashUri(file.sourceUri, file.size);
      return current == file.hash;
    } catch (_) {
      // The source is unreadable now, so the current state cannot be proved
      // to be backed up. The upload itself is still verified on the server.
      return false;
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

  /// Scans one tree in bounded pages and returns one folder payload.
  ///
  /// The native host keeps the walk on its side and returns a few hundred
  /// entries per call, so a 100,000-entry folder is never one giant platform
  /// message. Every page that the host cannot produce marks the scan
  /// incomplete: a partial listing is never reported as a full scan.
  Future<Map<String, dynamic>> _scanFolder(String uri) async {
    const batch = 500;
    Map<String, dynamic>? first;
    try {
      first = await _channel.invokeMapMethod<String, dynamic>(
        'startFolderScan',
        <String, Object>{'uri': uri, 'batch': batch},
      ).timeout(scanPageTimeout);
    } on MissingPluginException {
      first = null;
    } on PlatformException catch (error) {
      if (error.code == 'not_implemented' || error.code == 'no_scan_support') {
        first = null;
      } else {
        rethrow;
      }
    } on TimeoutException {
      throw const ContentSourceTimeout('scanning the folder');
    }

    if (first == null || first['scanId'] == null) {
      // An older native host only offers the one-shot listing.
      final legacy = await _channel.invokeMapMethod<String, dynamic>(
        'listFolder',
        <String, Object>{'uri': uri},
      ).timeout(scanPageTimeout);
      if (legacy == null) {
        throw StateError('Android could not read the selected folder.');
      }
      return legacy;
    }

    final name = first['name']?.toString() ?? 'Phone backup';
    final entries = <Map<String, dynamic>>[];
    final issues = <dynamic>[];
    final counts = <String, dynamic>{};
    var page = first;
    var pages = 0;
    var complete = true;
    String? scanError;
    while (true) {
      final pageEntries = page['entries'];
      if (pageEntries is List) {
        for (final entry in pageEntries) {
          if (entry is Map) {
            entries.add(Map<String, dynamic>.from(entry));
          }
        }
      }
      final pageCounts = page['counts'];
      if (pageCounts is Map) {
        counts.addAll(Map<String, dynamic>.from(pageCounts));
      }
      final pageIssues = page['scanErrors'];
      if (pageIssues is List) issues.addAll(pageIssues);
      if (page['complete'] == false) complete = false;
      scanError ??= page['error']?.toString();
      if (page['done'] == true) break;
      final scanId = page['scanId']?.toString();
      if (scanId == null || scanId.isEmpty) {
        complete = false;
        break;
      }
      try {
        page = await _channel.invokeMapMethod<String, dynamic>(
              'nextFolderScanPage',
              <String, Object>{'scanId': scanId, 'batch': batch},
            ).timeout(scanPageTimeout) ??
            const <String, dynamic>{'done': true, 'complete': false};
      } on TimeoutException {
        await _cancelScan(scanId);
        throw const ContentSourceTimeout('scanning the folder');
      }
      pages++;
      if (pages > 200000) {
        await _cancelScan(scanId);
        throw StateError('The folder scan did not finish.');
      }
    }

    final duplicateIds = (counts['duplicateIds'] as num?)?.toInt() ?? 0;
    return <String, dynamic>{
      'name': name,
      'files': entries,
      'scanComplete': complete,
      'counts': <String, dynamic>{
        ...counts,
        'validFiles': entries.length,
        'duplicateIds': duplicateIds,
      },
      'scanErrors': issues,
      'error': scanError,
    };
  }

  /// Releases a native scan that is still running, best effort.
  Future<void> _cancelScan(String scanId) async {
    try {
      await _channel.invokeMethod<void>(
        'cancelFolderScan',
        <String, Object>{'scanId': scanId},
      ).timeout(const Duration(seconds: 5));
    } catch (_) {
      // The native host also drops scans that were left idle.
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
  Future<({String uri, Map<String, dynamic> payload})?> _listFolderSource(
    String uri,
  ) async {
    Map<String, dynamic>? payload;
    Object? error;
    try {
      payload = await _scanFolder(uri);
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
      retry = await _scanFolder(newUri);
    } catch (_) {
      if (mode == FolderAccessMode.ongoing) {
        await _releaseTreePermission(newUri);
      }
      return null;
    }
    if (retry['files'] is! List) {
      if (mode == FolderAccessMode.ongoing) {
        await _releaseTreePermission(newUri);
      }
      return null;
    }
    // The new URI is the same folder only if the user picked it again. Keep
    // the destination name and migrate fingerprints before persisting.
    final migrated = await _replaceFolderUri(uri, newUri);
    if (!migrated) {
      if (mode == FolderAccessMode.ongoing) {
        await _releaseTreePermission(newUri);
      }
      throw const RemoteDestinationConflict(
        'The folder you selected is already used by another configured folder. '
        'Both folders were kept. Pick a different folder.',
      );
    }
    return (uri: newUri, payload: retry);
  }

  /// Replaces a stored folder record's URI after a re-pick, so later syncs
  /// and the Sync Center read the new tree.
  ///
  /// The remote destination name is preserved, and every fingerprint stored
  /// under the old URI is re-keyed to the new one. If migration cannot be
  /// persisted, the URI is not replaced: losing the sync history silently
  /// would force a full re-upload.
  ///
  /// Returns false, without changing anything, when [newUri] already belongs
  /// to another configured folder. Adopting it would leave two records with
  /// one identity, and the next de-duplication would silently drop one of
  /// them.
  Future<bool> _replaceFolderUri(String oldUri, String newUri) async {
    if (oldUri == newUri) return true;
    final records = List<Map<String, String>>.of(await folderRecords());
    final index = records.indexWhere((entry) => entry['uri'] == oldUri);
    if (index < 0) return false;
    if (records.any((entry) => entry['uri'] == newUri)) return false;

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
    // The backup folder now belongs to the new identity.
    final destinations = await _loadDestinations();
    var changed = false;
    for (final entry in destinations.entries) {
      if (entry.value['uri'] == oldUri) {
        destinations[entry.key] = <String, String>{
          'uri': newUri,
          'confirmed': entry.value['confirmed'] ?? 'false',
        };
        changed = true;
      }
    }
    if (changed) await _saveDestinations(destinations);
    return true;
  }

  /// Reads the server's complete file list once per sync.
  ///
  /// One call replaces hundreds of per-file existence checks and gives the
  /// size and checksum needed to prove the remote copy is still correct.
  /// Reads the server's complete file list once per sync.
  ///
  /// One call replaces hundreds of per-file existence checks and gives the
  /// size and checksum needed to prove the remote copy is still correct.
  ///
  /// Paths are kept exactly as the server reports them: on Linux `img.jpg`
  /// and `IMG.jpg` are different files, and folding case would make one of
  /// them look like the other and be skipped.
  ///
  /// When the manifest endpoint is missing (an older server) the file list is
  /// walked instead. Any other failure — network, authentication, server
  /// error — is rethrown: a sync that cannot verify the remote copy must not
  /// continue as if it could.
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
        index[path] = _RemoteFile(
          size: (raw['size'] as num?)?.toInt(),
          sha256: raw['sha256']?.toString(),
          folder: folder,
        );
      }
      return index;
    } on ApiException catch (error) {
      if (!_manifestEndpointMissing(error)) rethrow;
      // The server does not offer the manifest endpoint at all. The file
      // list reports the same checksums, so the walk is a real verification,
      // not a weaker one.
      final index = <String, _RemoteFile>{};
      for (final record in roots) {
        await _walkRemote(record['remoteName']!, index);
      }
      return index;
    }
  }

  /// Whether an API error means "this server has no manifest endpoint".
  ///
  /// Only a clean "not found / not allowed / not implemented" answer
  /// qualifies. A timeout, an authentication failure or a 5xx is a real
  /// failure and must never be turned into a weaker check.
  static bool _manifestEndpointMissing(ApiException error) {
    return error.status == 404 || error.status == 405 || error.status == 501;
  }

  /// Adds every entry below [path] to [index] by walking the file list API.
  Future<void> _walkRemote(String path, _RemoteIndex index) async {
    const maxFolders = 200000;
    final visited = <String>{};
    final queue = <String>[path];
    while (queue.isNotEmpty) {
      final current = queue.removeAt(0);
      if (!visited.add(current)) continue;
      if (visited.length > maxFolders) {
        throw StateError(
          'The server folder list is too large to verify ($maxFolders folders).',
        );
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
        index[entryPath] = _RemoteFile(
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
    required Map<String, Map<String, String>> destinations,
    required void Function(String)? onProgress,
    bool forceHash = false,
  }) async {
    final folderUri = folder['uri']!;
    final sourceName = folder['name']!;
    var rootName = folder['remoteName']!;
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

    // Phase 0: prove that this source owns its backup folder before anything
    // is uploaded. Two local folders must never share one destination, and a
    // folder that existed before this install must never be merged into.
    rootName = await _resolveDestination(
      folder: folder,
      remoteIndex: remoteIndex,
      destinations: destinations,
      hasSavedState: state.keys.any((key) => key.startsWith('$uri::')),
    );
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
      if (!seenRemotePaths.add(remotePath)) {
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
    final hashErrors = <String, Object>{};
    for (final file in files) {
      if (file.needsHash) {
        hashTasks.add(() => _hashFileForPipeline(
              file.sourceUri,
              file.size,
              onError: (error) => hashErrors[file.relative] = error,
            ));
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
        final reason = hashErrors[file.relative];
        issues.add(
          '${file.relative}: the file could not be read'
          '${reason == null ? '.' : ' ($reason).'}',
        );
        continue;
      }
      file.hash = hash;
      // The source may have changed while it was being read. A hash of bytes
      // that are no longer the file must never become a saved fingerprint.
      if (!await _hashStable(file)) {
        metadataFailures++;
        file.hash = null;
        issues.add(
          '${file.relative}: the file changed while it was being read. It was '
          'not backed up in this run.',
        );
      }
    }

    // Phase 4: compare every file with the server's own manifest. A local
    // fingerprint alone is never proof: the remote file may have been
    // deleted or replaced since the last upload.
    final uploadFiles = <_FolderFile>[];
    for (final file in files) {
      final hash = file.hash;
      if (hash == null) continue;
      final remote = remoteIndex[file.remotePath];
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
      final heldUploads = <String>{};
      var removed = false;
      for (final file in uploadFiles) {
        // A folder removed while this run is in progress must stop producing
        // new uploads immediately, not at the end of the batch.
        if (_removedDuringSync.contains(uri)) {
          removed = true;
          break;
        }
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
          // Keep the finished transfer until it has been verified below; the
          // queue prunes completed items after a short beat otherwise.
          manager.hold(queuedId);
          heldUploads.add(queuedId);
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

      if (removed) {
        // Release the transfers that were already running for this source.
        for (final file in uploadFiles) {
          final uploadId = file.uploadId;
          if (uploadId != null && uploadId.isNotEmpty) {
            manager.release(uploadId);
            await manager.cancel(uploadId);
          }
        }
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
          failed: metadataFailures,
          skipped: skipped + duplicateIds,
          pending: 0,
          scanErrors: scanErrors,
          uploadErrors: 0,
          error: 'This folder was removed while it was syncing.',
          issues: issues,
        );
      }

      // Phase 6: wait for the enqueued uploads to settle, then verify
      // each completed upload against its source hash and destination.
      final verifiedFiles = <_FolderFile>[];
      for (final file in uploadFiles) {
        final uploadId = file.uploadId;
        if (uploadId == null || uploadId.isEmpty) continue;
        try {
          final transfer = await manager.waitForCompletion(
            uploadId,
            timeout: uploadTimeoutFor(file.size),
          );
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
          verifiedFiles.add(file);
          uploaded++;
          onProgress?.call(
            'Uploaded ${file.relative} ($uploaded of ${uploadFiles.length}) '
            'from $sourceName',
          );
        } catch (error) {
          uploadErrors++;
          issues.add('${file.relative}: $error');
          if (error is _UploadIntegrityException) {
            // Either the server published bytes that differ from the
            // pre-upload hash, or the local file changed during the transfer.
            // Drop the transfer identity so the next run starts fresh.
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

      // Phase 7: prove that each uploaded file still holds the bytes that
      // were sent. This runs after the transfers so the number of open
      // provider streams stays bounded.
      for (final file in verifiedFiles) {
        if (await _sourceUnchangedAfterUpload(file)) {
          state[file.stateKey] = {
            'sha256': file.hash,
            'size': file.size,
            'remotePath': file.remotePath,
            'id': file.id,
            'lastModified': file.lastModified,
          };
          continue;
        }
        uploaded--;
        uploadErrors++;
        issues.add(
          '${file.relative}: the file changed while it was uploading, so the '
          'backed-up copy is out of date. It will be retried on the next sync.',
        );
        final changed = Map<String, dynamic>.from(
          state[file.stateKey] ?? const <String, dynamic>{},
        );
        changed
          ..remove('pendingSha256')
          ..remove('pendingRemotePath')
          ..remove('uploadId');
        state[file.stateKey] = changed;
      }

      // Every transfer has now been checked; the queue may prune them.
      for (final id in heldUploads) {
        manager.release(id);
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
    } on FolderConfigurationException catch (error) {
      return FolderBackupResult(errors: 1, error: error.toString());
    } catch (error) {
      return FolderBackupResult(errors: 1, error: error.toString());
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
    // Removals from a previous run no longer apply; the set only carries
    // folders removed while this run is active.
    _removedDuringSync.clear();
    try {
      final state = await _loadState();
      await _migrateLegacyState(records, state);
      final destinations = await _loadDestinations();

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
        if (_removedDuringSync.contains(folder['uri'])) {
          // Removed earlier in this run: do not sync it and do not save its
          // statistics as if it were still configured.
          continue;
        }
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
              destinations: destinations,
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
        // A folder removed while its own run was active must not be reported
        // or persisted, even though its partial result exists.
        if (_removedDuringSync.contains(folder['uri'])) continue;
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
