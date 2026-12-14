import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexadrive/services/api.dart';
import 'package:nexadrive/services/session.dart';
import 'package:nexadrive/services/upload_manager.dart';

/// One document the fake provider exposes.
class FakeDoc {
  FakeDoc(
    this.path, {
    required this.bytes,
    this.id,
    this.lastModified,
    this.reportedSize,
    this.sizeResolvable = true,
    this.readFails = false,
  });

  final String path;
  final List<int> bytes;
  final String? id;
  final int? lastModified;

  /// An explicit size, used to simulate a provider that reports a wrong or
  /// unknown size in the listing.
  final int? reportedSize;

  /// Whether `documentSize` can resolve a size the listing did not report.
  final bool sizeResolvable;

  /// When true, opening the document fails like a revoked or broken provider.
  bool readFails;
}

/// One SAF tree the fake picker can list.
class FakeTree {
  FakeTree(
    this.uri,
    this.name,
    this.docs, {
    this.scanComplete = true,
    this.extraDirectories = 0,
    this.extraSkipped = 0,
    this.duplicateIds = 0,
    this.scanErrors = const <Map<String, String>>[],
  });

  final String uri;
  final String name;
  final List<FakeDoc> docs;
  final bool scanComplete;
  final int extraDirectories;
  final int extraSkipped;
  final int duplicateIds;
  final List<Map<String, String>> scanErrors;
}

class _SourceSession {
  _SourceSession(this.uri, this.bytes, this.position);

  final String uri;
  final List<int> bytes;
  int position;
}

/// One paged walk over a fake tree.
class _FakeScan {
  _FakeScan(this.tree, this.files, this.batch);

  final FakeTree tree;
  final List<Map<String, dynamic>> files;
  final int batch;
  int index = 0;
  bool done = false;
}

/// Serves the `nexadrive/folder_picker` channel from in-memory trees.
///
/// It mirrors the real Android bridge closely enough to exercise the real
/// Flutter pipeline: metadata listing, size resolution, streaming reads and
/// permission checks.
class FakeFolderChannel {
  FakeFolderChannel() {
    _install();
  }

  final Map<String, FakeTree> trees = <String, FakeTree>{};

  /// URIs whose `listFolder` fails with a PlatformException code.
  final Map<String, String> listErrors = <String, String>{};

  /// URIs that still hold a persisted grant.
  final Set<String> deniedPermission = <String>{};

  /// Folder URIs the next `pickFolder` calls return, in order.
  final List<String> pickQueue = <String>[];

  final List<MethodCall> calls = <MethodCall>[];

  /// When true the paged scan methods are served. Set to false to exercise the
  /// one-shot `listFolder` fallback of an older host.
  bool paged = true;

  /// Upper bound on entries per page, whatever batch the client asks for.
  /// Kept small so the paging path is exercised by ordinary folders.
  int pageSize = 50;

  /// Document URIs whose provider never answers an open request.
  final Set<String> hangingUris = <String>{};

  /// Document URIs whose provider accepts a stream but never returns a read.
  final Set<String> hangingReads = <String>{};

  /// Runs before a document stream is opened. Tests use it to change or remove
  /// a file while a sync is in flight.
  Future<void> Function(String uri)? beforeOpen;

  final Map<String, _FakeScan> _scans = <String, _FakeScan>{};
  int _nextScan = 0;

  /// Streaming sessions: uri to bytes, so a document can be streamed without
  /// a separate FakeDoc lookup.
  final Map<String, List<int>> _documents = <String, List<int>>{};
  final Set<String> _unreadable = <String>{};
  final Map<String, _SourceSession> _sessions = <String, _SourceSession>{};

  int _nextSession = 0;
  int openSessions = 0;
  int maxOpenSessions = 0;
  int maxReads = 0;

  static const _channelName = 'nexadrive/folder_picker';

  void _install() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(_channelName),
            (MethodCall call) async {
      calls.add(call);
      final args = call.arguments is Map
          ? Map<String, dynamic>.from(call.arguments as Map)
          : <String, dynamic>{};
      final uri = args['uri']?.toString();
      switch (call.method) {
        case 'pickFolder':
          return pickQueue.isEmpty ? null : pickQueue.removeAt(0);
        case 'takeFolderPermission':
          return true;
        case 'releaseFolderPermission':
          return null;
        case 'hasFolderPermission':
          return !deniedPermission.contains(uri);
        case 'listFolder':
          return _listFolder(uri!);
        case 'startFolderScan':
          if (!paged) throw MissingPluginException();
          return _startScan(uri!, (args['batch'] as num?)?.toInt() ?? pageSize);
        case 'nextFolderScanPage':
          if (!paged) throw MissingPluginException();
          return _nextPage(args['scanId']!.toString());
        case 'cancelFolderScan':
          _scans.remove(args['scanId']?.toString());
          return null;
        case 'documentMetadata':
          return _metadata(uri!);
        case 'documentSize':
          return _documentSize(uri!);
        case 'openSource':
          return _openSource(uri!, (args['offset'] as num?)?.toInt() ?? 0);
        case 'readSourceChunk':
          return _readSession(
            args['sessionId']!.toString(),
            (args['length'] as num).toInt(),
          );
        case 'closeSource':
          final sessionId = args['sessionId']!.toString();
          _sessions.remove(sessionId);
          openSessions = math.max(0, openSessions - 1);
          return null;
        default:
          return null;
      }
    });
  }

  void addTree(FakeTree tree) {
    trees[tree.uri] = tree;
    for (final doc in tree.docs) {
      final docUri = _docUri(tree.uri, doc);
      _documents[docUri] = doc.bytes;
      if (doc.readFails) _unreadable.add(docUri);
    }
  }

  String _docUri(String treeUri, FakeDoc doc) =>
      '$treeUri/doc/${doc.id ?? doc.path}';

  Map<String, dynamic> _listFolder(String uri) {
    final error = listErrors[uri];
    if (error != null) {
      throw PlatformException(code: error, message: 'The provider failed');
    }
    final tree = trees[uri];
    if (tree == null) {
      throw PlatformException(
        code: 'permission_denied',
        message: 'The folder is no longer accessible',
      );
    }
    final files = _filesFor(tree, uri);
    return <String, dynamic>{
      'name': tree.name,
      'files': files,
      'scanComplete': tree.scanComplete,
      'counts': <String, dynamic>{
        'discovered': files.length + tree.extraDirectories + tree.extraSkipped,
        'directories': tree.extraDirectories,
        'files': files.length,
        'validFiles': files.length,
        'skipped': tree.extraSkipped,
        'duplicateIds': tree.duplicateIds,
      },
      'scanErrors': tree.scanErrors,
    };
  }

  List<Map<String, dynamic>> _filesFor(FakeTree tree, String uri) {
    final files = <Map<String, dynamic>>[];
    for (final doc in tree.docs) {
      final basename = doc.path.split('/').last;
      files.add(<String, dynamic>{
        'path': doc.path,
        'name': basename,
        'size': doc.reportedSize ?? doc.bytes.length,
        'sourceUri': _docUri(uri, doc),
        'id': doc.id ?? doc.path,
        'lastModified': doc.lastModified ?? 1000,
      });
    }
    return files;
  }

  Map<String, dynamic> _scanPayload(
      _FakeScan scan, String scanId, List<Map<String, dynamic>> entries) {
    return <String, dynamic>{
      'scanId': scanId,
      'name': scan.tree.name,
      'entries': entries,
      'counts': <String, dynamic>{
        'discovered': scan.files.length +
            scan.tree.extraDirectories +
            scan.tree.extraSkipped,
        'directories': scan.tree.extraDirectories,
        'files': scan.files.length,
        'validFiles': scan.files.length,
        'skipped': scan.tree.extraSkipped,
        'duplicateIds': scan.tree.duplicateIds,
      },
      'scanErrors': scan.tree.scanErrors,
      'done': scan.done,
      'complete': scan.tree.scanComplete,
      'error': scan.tree.scanComplete ? null : 'The provider stopped',
    };
  }

  Map<String, dynamic> _startScan(String uri, int batch) {
    final error = listErrors[uri];
    if (error != null) {
      throw PlatformException(code: error, message: 'The provider failed');
    }
    final tree = trees[uri];
    if (tree == null) {
      throw PlatformException(
        code: 'permission_denied',
        message: 'The folder is no longer accessible',
      );
    }
    final scanId = 'scan-${_nextScan++}';
    final bounded = batch <= 0 ? pageSize : math.min(batch, pageSize);
    final scan = _FakeScan(tree, _filesFor(tree, uri), bounded);
    _scans[scanId] = scan;
    return _nextPage(scanId);
  }

  Map<String, dynamic> _nextPage(String scanId) {
    final scan = _scans[scanId];
    if (scan == null) {
      throw PlatformException(code: 'scan_expired', message: 'expired');
    }
    final entries = <Map<String, dynamic>>[];
    while (entries.length < scan.batch && scan.index < scan.files.length) {
      entries.add(scan.files[scan.index++]);
    }
    if (scan.index >= scan.files.length) scan.done = true;
    if (scan.done) _scans.remove(scanId);
    return _scanPayload(scan, scanId, entries);
  }

  Map<String, dynamic> _metadata(String uri) {
    for (final tree in trees.values) {
      for (final doc in tree.docs) {
        if (_docUri(tree.uri, doc) != uri) continue;
        return <String, dynamic>{
          'size': doc.bytes.length,
          'lastModified': doc.lastModified ?? 1000,
          'id': doc.id ?? doc.path,
        };
      }
    }
    return <String, dynamic>{'size': null, 'lastModified': null, 'id': null};
  }

  int _documentSize(String uri) {
    for (final tree in trees.values) {
      for (final doc in tree.docs) {
        if (_docUri(tree.uri, doc) == uri) {
          return doc.sizeResolvable ? doc.bytes.length : -1;
        }
      }
    }
    return -1;
  }

  ({List<int>? bytes, bool unreadable}) _resolveDocument(String uri) {
    for (final tree in trees.values) {
      for (final doc in tree.docs) {
        if (_docUri(tree.uri, doc) == uri) {
          return (bytes: doc.bytes, unreadable: doc.readFails);
        }
      }
    }
    return (bytes: _documents[uri], unreadable: _unreadable.contains(uri));
  }

  Future<String> _openSource(String uri, int offset) async {
    await beforeOpen?.call(uri);
    if (hangingUris.contains(uri)) {
      // A provider that never answers. Nothing completes this future, so the
      // client's deadline is the only way out.
      return Completer<String>().future;
    }
    final resolved = _resolveDocument(uri);
    final bytes = resolved.bytes;
    if (bytes == null || resolved.unreadable) {
      throw PlatformException(
        code: 'open_failed',
        message: 'The document is no longer available',
      );
    }
    final sessionId = 'session-${_nextSession++}';
    _sessions[sessionId] = _SourceSession(uri, bytes, offset);
    openSessions++;
    maxOpenSessions = math.max(maxOpenSessions, openSessions);
    maxReads = math.max(maxReads, _sessions.length);
    return sessionId;
  }

  Future<Uint8List> _readSession(String sessionId, int length) async {
    final session = _sessions[sessionId];
    if (session == null) {
      throw PlatformException(code: 'read_failed', message: 'Session expired');
    }
    if (hangingReads.contains(session.uri)) {
      // A provider that accepts the stream but never produces bytes.
      return Completer<Uint8List>().future;
    }
    final end = math.min(session.position + length, session.bytes.length);
    final chunk = session.bytes.sublist(session.position, end);
    session.position = end;
    return Uint8List.fromList(chunk);
  }

  /// Clears every mocked handler. Call from tearDown.
  void dispose() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel(_channelName), null);
  }
}

class _OpenUpload {
  _OpenUpload(this.path);

  final String path;
  final List<int> bytes = <int>[];
}

/// In-process stand-in for the upload, folder, file-list and manifest
/// endpoints. It computes real SHA-256 checksums so the client's integrity
/// verification is exercised rather than bypassed.
class FakeBackupServer {
  FakeBackupServer();

  final Map<String, List<int>> files = <String, List<int>>{};
  final Set<String> folders = <String>{};
  final Map<String, _OpenUpload> _uploads = <String, _OpenUpload>{};
  final List<int> chunkOffsets = <int>[];
  final List<String> uploadOrder = <String>[];

  int manifestCalls = 0;
  int listFilesCalls = 0;

  /// Forces a non-200 answer from the manifest endpoint, to simulate an older
  /// server (404/405/501) or a real failure (500).
  int? manifestStatus;
  int createFolderCalls = 0;
  int chunkCalls = 0;

  /// File names (remote basename) whose next chunk is rejected with 400.
  final Map<String, int> rejectChunkFor = <String, int>{};

  /// File names whose next chunk fails with a transient 500.
  final Map<String, int> transientChunkFor = <String, int>{};

  /// Byte offsets whose next chunk fails with a transient 500.
  final Map<int, int> transientOffsets = <int, int>{};

  static String sha(List<int> bytes) => sha256.convert(bytes).toString();

  String remotePath(String folder, String name) =>
      folder.isEmpty ? name : '$folder/$name';

  void put(String path, List<int> bytes) {
    files[path] = List<int>.from(bytes);
    final parts = path.split('/');
    for (var i = 1; i < parts.length; i++) {
      folders.add(parts.take(i).join('/'));
    }
  }

  void remoteDelete(String path) => files.remove(path);

  void mkdir(String path) {
    if (path.isEmpty) return;
    folders.add(path);
    final parts = path.split('/');
    for (var i = 1; i < parts.length; i++) {
      folders.add(parts.take(i).join('/'));
    }
  }

  http.Response _json(Object body, [int status = 200]) => http.Response(
        jsonEncode(body),
        status,
        headers: <String, String>{'content-type': 'application/json'},
      );

  http.Response _manifest() {
    manifestCalls++;
    if (manifestStatus != null) {
      return _json(
          <String, dynamic>{'error': 'manifest unavailable'}, manifestStatus!);
    }
    final entries = <Map<String, dynamic>>[];
    for (final path in folders) {
      entries.add(<String, dynamic>{
        'path': path,
        'kind': 'folder',
        'size': 0,
        'sha256': null,
      });
    }
    files.forEach((path, bytes) {
      entries.add(<String, dynamic>{
        'path': path,
        'kind': 'file',
        'size': bytes.length,
        'sha256': sha(bytes),
      });
    });
    entries
        .sort((a, b) => (a['path'] as String).compareTo(b['path'] as String));
    return _json(<String, dynamic>{
      'device_id': 'device-1',
      'server_time': DateTime.utc(2026).toIso8601String(),
      'entries': entries,
      'tombstones': <String>[],
    });
  }

  http.Response _listFiles(String path) {
    listFilesCalls++;
    if (path.isNotEmpty && !folders.contains(path)) {
      return _json(<String, dynamic>{'error': 'not found'}, 404);
    }
    final prefix = path.isEmpty ? '' : '$path/';
    final children = <Map<String, dynamic>>[];
    final seen = <String>{};
    for (final folder in folders) {
      if (!folder.startsWith(prefix) || folder == path) continue;
      final rest = folder.substring(prefix.length);
      if (rest.isEmpty || rest.contains('/')) continue;
      if (!seen.add(rest)) continue;
      children.add(<String, dynamic>{
        'name': rest,
        'path': folder,
        'kind': 'folder',
        'size': 0,
      });
    }
    files.forEach((filePath, bytes) {
      if (!filePath.startsWith(prefix)) return;
      final rest = filePath.substring(prefix.length);
      if (rest.isEmpty || rest.contains('/')) return;
      children.add(<String, dynamic>{
        'name': rest,
        'path': filePath,
        'kind': 'file',
        'size': bytes.length,
        'sha256': sha(bytes),
      });
    });
    return _json(children);
  }

  http.Response _chunk(Map<String, String> query, List<int> body) {
    chunkCalls++;
    final id = query['upload_id']!;
    final offset = int.parse(query['offset']!);
    final total = int.parse(query['total']!);
    final name = query['name']!;
    final folder = query['path'] ?? '';
    final path = remotePath(folder, name);
    final reject = rejectChunkFor[name] ?? 0;
    if (reject > 0) {
      rejectChunkFor[name] = reject - 1;
      return _json(<String, dynamic>{'error': 'rejected by test'}, 400);
    }
    final transient = transientChunkFor[name] ?? 0;
    if (transient > 0) {
      transientChunkFor[name] = transient - 1;
      return _json(<String, dynamic>{'error': 'try again'}, 500);
    }
    final transientAt = transientOffsets[offset] ?? 0;
    if (transientAt > 0) {
      transientOffsets[offset] = transientAt - 1;
      return _json(<String, dynamic>{'error': 'try again'}, 500);
    }
    final open = _uploads.putIfAbsent(id, () => _OpenUpload(path));
    if (offset == 0) open.bytes.clear();
    if (open.bytes.length != offset) {
      return _json(<String, dynamic>{
        'error': 'offset mismatch',
        'code': 'offset_mismatch',
      }, 409);
    }
    chunkOffsets.add(offset);
    open.bytes.addAll(body);
    if (open.bytes.length > total) {
      return _json(<String, dynamic>{'error': 'too many bytes'}, 400);
    }
    if (open.bytes.length >= total) {
      files[path] = List<int>.from(open.bytes);
      mkdir(folder);
      _uploads.remove(id);
      return _json(<String, dynamic>{
        'upload_id': id,
        'status': 'completed',
        'offset': open.bytes.length,
        'total': open.bytes.length,
        'path': path,
        'checksum_sha256': sha(open.bytes),
      });
    }
    return _json(<String, dynamic>{
      'upload_id': id,
      'status': 'receiving',
      'offset': open.bytes.length,
      'total': total,
    });
  }

  http.Response _status(String id) {
    final open = _uploads[id];
    if (open == null) {
      // The upload may have completed in this server. Find it by path when a
      // single completed upload matches, else report a new session at zero.
      return _json(<String, dynamic>{
        'upload_id': id,
        'status': 'uploading',
        'bytes_received': 0,
      });
    }
    return _json(<String, dynamic>{
      'upload_id': id,
      'status': 'uploading',
      'bytes_received': open.bytes.length,
    });
  }

  /// Status for a completed upload. The client calls this after the manager
  /// reports completion, so the server records the finished file by id.
  final Map<String, String> _completedPaths = <String, String>{};

  http.Response _completedStatus(String id) {
    final path = _completedPaths[id];
    if (path == null) return _json(<String, dynamic>{'status': 'unknown'}, 404);
    final bytes = files[path]!;
    return _json(<String, dynamic>{
      'upload_id': id,
      'status': 'completed',
      'path': path,
      'size': bytes.length,
      'bytes_received': bytes.length,
      'total_bytes': bytes.length,
      'checksum_sha256': sha(bytes),
    });
  }

  http.Client client() => MockClient((http.Request request) async {
        final path = request.url.path;
        final query = request.url.queryParameters;
        if (request.method == 'GET' && path == '/api/sync/manifest') {
          return _manifest();
        }
        if (request.method == 'GET' && path == '/api/files') {
          return _listFiles(query['path'] ?? '');
        }
        if (request.method == 'POST' && path == '/api/folders') {
          createFolderCalls++;
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          final folder = body['path'] as String;
          if (folders.contains(folder)) {
            return _json(<String, dynamic>{'error': 'exists'}, 409);
          }
          mkdir(folder);
          return _json(<String, dynamic>{'ok': true});
        }
        if (request.method == 'POST' && path == '/api/uploads/chunk') {
          final response = _chunk(query, request.bodyBytes);
          if (response.statusCode == 200) {
            final decoded = jsonDecode(response.body) as Map<String, dynamic>;
            if (decoded['status'] == 'completed') {
              _completedPaths[query['upload_id']!] = decoded['path'] as String;
              uploadOrder.add(decoded['path'] as String);
            }
          }
          return response;
        }
        if (request.method == 'GET' && path == '/api/uploads/status') {
          final id = query['upload_id']!;
          if (_completedPaths.containsKey(id)) return _completedStatus(id);
          return _status(id);
        }
        if (request.method == 'POST' && path == '/api/uploads/cancel') {
          final id = query['upload_id']!;
          _uploads.remove(id);
          _completedPaths.remove(id);
          return _json(<String, dynamic>{'ok': true});
        }
        return _json(
          <String, dynamic>{'error': 'unexpected ${request.method} $path'},
          500,
        );
      });

  Api api() {
    final session = Session()
      ..serverUrl = 'https://example.com'
      ..token = 'test-token';
    return Api(session, client: client());
  }
}

/// Creates an upload manager whose journal lives in [folder].
Future<UploadManager> installTestUploadManager(Directory folder) async {
  final manager = UploadManager.forTesting(
    File('${folder.path}/upload-queue.jsonl'),
  );
  await manager.ready;
  return manager;
}

/// Encodes configured folder records the way the app persists them.
String folderRecordsJson(List<Map<String, String>> records) =>
    jsonEncode(records);
