import 'dart:convert';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Age-based janitor for NexaDrive-owned temporary files.
///
/// Viewers and sync normally delete their staging files in `finally`. A crash
/// can still leave one behind. This service records those paths in a tiny
/// bounded journal and removes entries older than [maxAge] on startup. It also
/// sweeps known temp/cache directories for the fixed filename prefixes the app
/// uses, so files created before the journal existed are eventually reclaimed.
///
/// Nothing outside the app's own support/cache/temp directories is scanned by
/// prefix. Arbitrary sibling temp files are only removed when they were
/// explicitly tracked *and* their name matches one of NexaDrive's own temp
/// prefixes, so user documents are never guessed at.
class TempCleanup {
  TempCleanup._();

  /// Paths of files that belong to an operation that is still active.
  /// A file that is still being written by an upload or download is never
  /// considered abandoned just because its age passed the retention
  /// period.
  static final Set<String> _activePaths = <String>{};

  /// Paths a safe deletion has claimed for deletion.
  ///
  /// A cleanup claims a path before deleting it so that a concurrent
  /// operation registering the path as active cancels the pending
  /// deletion instead of deleting a file the operation owns.
  static final Set<String> _deletionClaims = <String>{};

  static const Duration defaultMaxAge = Duration(hours: 24);
  static const int maxEntries = 512;

  /// Exact filename families this app creates. A broad `nexadrive-` match
  /// would be unsafe in the shared system temp directory.
  static const List<String> prefixes = <String>[
    '.nexadrive-stage-',
    '.nexadrive-backup-',
    'nexadrive-finish-update-',
    '.nexadrive-download-',
    '.nexadrive-sync-',
    'nexadrive-text-',
    'nexadrive-pdf-',
  ];

  /// Durable downloads use `.<name>.nexadrive-<uuid>.part`. The UUID makes the
  /// pattern precise enough to sweep safely in shared temp directories.
  static final RegExp _durablePartName = RegExp(
    r'^\..+\.nexadrive-[0-9a-f-]{36}\.part$',
    caseSensitive: false,
  );

  static Future<File> _journalFile({Directory? supportDirectory}) async {
    final directory =
        supportDirectory ?? await getApplicationSupportDirectory();
    await directory.create(recursive: true);
    return File('${directory.path}${Platform.pathSeparator}temp_files.json');
  }

  /// Records [path] so a stale file can be found even when it lives beside a
  /// user document rather than in an app-owned directory.
  static Future<void> track(
    String path, {
    Directory? supportDirectory,
  }) async {
    try {
      if (!isManagedPath(path)) return;
      final file = await _journalFile(supportDirectory: supportDirectory);
      final entries = await _readJournal(file);
      entries.removeWhere((entry) => entry.path == path);
      entries.add(_Entry(path, DateTime.now()));
      while (entries.length > maxEntries) {
        entries.removeAt(0);
      }
      await _writeJournal(file, entries);
    } catch (_) {
      // Cleanup is best-effort and must never break the operation using the
      // temporary file.
    }
  }

  /// Stops tracking [path], normally because the caller deleted it cleanly.
  static Future<void> forget(
    String path, {
    Directory? supportDirectory,
  }) async {
    try {
      final file = await _journalFile(supportDirectory: supportDirectory);
      final entries = await _readJournal(file);
      final before = entries.length;
      entries.removeWhere((entry) => entry.path == path);
      if (entries.length == before) return;
      await _writeJournal(file, entries);
    } catch (_) {}
  }

  /// Removes stale tracked files and sweeps app-owned temp/cache directories.
  static Future<void> sweep({Duration maxAge = defaultMaxAge}) async {
    await sweepJournal(maxAge: maxAge);
    final directories = <Directory?>[
      Directory.systemTemp,
      await _safeDirectory(getApplicationCacheDirectory),
      await _safeDirectory(getApplicationSupportDirectory),
      await _safeDirectory(getTemporaryDirectory),
    ].whereType<Directory>().toList(growable: false);
    await Future.wait(
      directories.map((dir) => sweepPrefixes(dir, maxAge: maxAge)),
    );
  }

  /// Registers [path] as belonging to a still-active operation.
  ///
  /// Registering also cancels a deletion claim for [path]: the
  /// operation now owns the path, so a pending cleanup must not
  /// delete it.
  static void registerActive(String path) {
    _deletionClaims.remove(path);
    _activePaths.add(path);
  }

  /// Stops protecting [path] once its operation finished.
  static void unregisterActive(String path) {
    _activePaths.remove(path);
    _deletionClaims.remove(path);
  }

  /// Tries to claim [path] for deletion. Returns false when the path is
  /// already claimed.
  static bool claimDeletion(String path) => _deletionClaims.add(path);

  /// Releases a deletion claim for [path].
  static void releaseDeletionClaim(String path) {
    _deletionClaims.remove(path);
  }

  /// Whether [path] is currently claimed for deletion.
  static bool isDeletionClaimed(String path) => _deletionClaims.contains(path);

  /// Whether [path] belongs to a still-active operation.
  static bool isActive(String path) {
    return _activePaths.contains(path);
  }

  /// Whether [path] is protected from cleanup because a still-active
  /// operation owns it.
  static bool isProtectedPath(String path) => isActive(path);

  /// Whether any active path lies under [path].
  ///
  /// A directory that contains an active file must never be recursively
  /// deleted.
  static bool containsActiveUnder(String path) {
    final prefix = '$path${Platform.pathSeparator}';
    for (final active in _activePaths) {
      if (active.startsWith(prefix)) return true;
    }
    return false;
  }

  /// Removes stale tracked entries. Exposed with an injectable directory so
  /// the pruning policy can be tested without touching real app data.
  static Future<void> sweepJournal({
    Directory? supportDirectory,
    Duration maxAge = defaultMaxAge,
  }) async {
    try {
      final file = await _journalFile(supportDirectory: supportDirectory);
      if (!await file.exists()) return;
      final entries = await _readJournal(file);
      final kept = <_Entry>[];
      final cutoff = DateTime.now().subtract(maxAge);
      for (final entry in entries) {
        if (entry.createdAt.isAfter(cutoff)) {
          kept.add(entry);
          continue;
        }
        if (!isManagedPath(entry.path)) continue;
        // Only delete when the file is not part of a still-active
        // operation. A protected file stays tracked until its
        // operation finishes and the path is unregistered.
        if (await SafeDeleter.deleteFileIfEligible(File(entry.path))) {
          continue;
        }
        kept.add(entry);
      }
      while (kept.length > maxEntries) {
        kept.removeAt(0);
      }
      await _writeJournal(file, kept);
    } catch (_) {}
  }

  /// Removes old files from one NexaDrive-owned staging directory.
  static Future<void> sweepPrefixes(
    Directory directory, {
    Duration maxAge = defaultMaxAge,
  }) async {
    try {
      if (!await directory.exists()) return;
      await for (final entity in directory.list(followLinks: false)) {
        if (!isManagedPath(entity.path) || isActive(entity.path)) continue;
        final modified = await entity.stat().then((s) => s.modified);
        if (DateTime.now().difference(modified) < maxAge) continue;
        // Recheck eligibility immediately before deletion.
        if (entity is File) {
          if (!await SafeDeleter.deleteFileIfEligible(File(entity.path))) {
            continue;
          }
        } else if (entity is Directory) {
          if (!await SafeDeleter.deleteDirectoryIfEligible(entity)) continue;
        } else {
          continue;
        }
      }
    } catch (_) {}
  }

  /// True only for filenames this app itself generates.
  static bool isManagedPath(String path) {
    final normalized = path.replaceAll('\\', '/');
    final name = normalized.split('/').lastWhere(
          (part) => part.isNotEmpty,
          orElse: () => '',
        );
    return prefixes.any(name.startsWith) || _durablePartName.hasMatch(name);
  }

  static Future<Directory?> _safeDirectory(
    Future<Directory> Function() lookup,
  ) async {
    try {
      return await lookup();
    } catch (_) {
      return null;
    }
  }

  static Future<List<_Entry>> _readJournal(File file) async {
    try {
      if (!await file.exists()) return const <_Entry>[];
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! List) return const <_Entry>[];
      final entries = <_Entry>[];
      for (final item in decoded) {
        if (item is! Map) continue;
        final path = item['path']?.toString();
        final created = DateTime.tryParse(item['createdAt']?.toString() ?? '');
        if (path == null || path.isEmpty || created == null) continue;
        entries.add(_Entry(path, created));
      }
      return entries;
    } catch (_) {
      return const <_Entry>[];
    }
  }

  static Future<void> _writeJournal(File file, List<_Entry> entries) async {
    final temp = File('${file.path}.tmp');
    final payload = jsonEncode(
      entries
          .map(
            (entry) => <String, Object?>{
              'path': entry.path,
              'createdAt': entry.createdAt.toIso8601String(),
            },
          )
          .toList(growable: false),
    );
    await temp.writeAsString(payload, flush: true);
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }
}

class _Entry {
  const _Entry(this.path, this.createdAt);

  final String path;
  final DateTime createdAt;
}

/// Shared safe-deletion policy used by every cleanup entry point.
///
/// Every deletion first rechecks immediately before deleting that the
/// target is not an active operation path and that no ancestor directory
/// contains an active path. A deletion also claims its target, so a
/// concurrent operation registering the target as active cancels the
/// pending deletion instead of deleting a file the operation owns.
class SafeDeleter {
  /// Deletes [file] only when it is not an active operation path.
  ///
  /// The path is claimed for deletion before the delete is awaited, and
  /// rechecked afterward, so a path that becomes active (or is claimed)
  /// between the check and the delete is not removed.
  static Future<bool> deleteFileIfEligible(File file) async {
    try {
      if (!await file.exists()) {
        return false;
      }
      if (TempCleanup.isActive(file.path)) {
        return false;
      }
      if (!TempCleanup.claimDeletion(file.path)) {
        return false;
      }
      // Recheck after the async gap: the path may have become active in
      // the meantime.
      if (TempCleanup.isActive(file.path)) {
        TempCleanup.releaseDeletionClaim(file.path);
        return false;
      }
      if (!await file.exists()) {
        TempCleanup.releaseDeletionClaim(file.path);
        return false;
      }
      if (TempCleanup.isActive(file.path)) {
        TempCleanup.releaseDeletionClaim(file.path);
        return false;
      }
      await file.delete();
      TempCleanup.releaseDeletionClaim(file.path);
      return true;
    } catch (_) {
      TempCleanup.releaseDeletionClaim(file.path);
      return false;
    }
  }

  /// Recursively deletes [dir] only when no active path lies under it.
  ///
  /// The directory is claimed for deletion before the recursive delete
  /// is awaited and rechecked afterward, so a path under it that becomes
  /// active (or is claimed) in the meantime is not removed.
  static Future<bool> deleteDirectoryIfEligible(Directory dir) async {
    try {
      if (!await dir.exists()) {
        return false;
      }
      if (TempCleanup.isActive(dir.path) ||
          TempCleanup.containsActiveUnder(dir.path)) {
        return false;
      }
      if (!TempCleanup.claimDeletion(dir.path)) {
        return false;
      }
      // Recheck children immediately before the recursive delete.
      final children = await dir.list(followLinks: false).toList();
      for (final child in children) {
        if (TempCleanup.isActive(child.path)) {
          TempCleanup.releaseDeletionClaim(dir.path);
          return false;
        }
        if (child is Directory && TempCleanup.containsActiveUnder(child.path)) {
          TempCleanup.releaseDeletionClaim(dir.path);
          return false;
        }
      }
      if (!await dir.exists()) {
        TempCleanup.releaseDeletionClaim(dir.path);
        return false;
      }
      if (TempCleanup.isActive(dir.path) ||
          TempCleanup.containsActiveUnder(dir.path)) {
        TempCleanup.releaseDeletionClaim(dir.path);
        return false;
      }
      await dir.delete(recursive: true);
      TempCleanup.releaseDeletionClaim(dir.path);
      return true;
    } catch (_) {
      TempCleanup.releaseDeletionClaim(dir.path);
      return false;
    }
  }
}
