import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:flutter/services.dart';

/// Raised when a document provider does not answer within its deadline.
///
/// A provider that stops responding must not hold the whole backup forever.
/// The caller treats this as a retryable failure for that one file.
class ContentSourceTimeout implements Exception {
  const ContentSourceTimeout(this.operation);

  final String operation;

  @override
  String toString() =>
      'The document provider did not answer ($operation) within the deadline.';
}

/// The metadata of one document, used to prove that the source did not change
/// while it was hashed or uploaded.
class DocumentMetadata {
  const DocumentMetadata({this.size, this.lastModified, this.documentId});

  /// Byte size, or null when the provider cannot report one.
  final int? size;

  /// Milliseconds since the epoch, or null when unknown.
  final int? lastModified;

  /// The provider's own document id, when it exposes one.
  final String? documentId;

  /// Whether two snapshots describe the same state of the document.
  ///
  /// An unknown value is never treated as "unchanged": a provider that does
  /// not report a field cannot prove that the file stayed the same.
  bool sameAs(DocumentMetadata other) =>
      size != null &&
      size == other.size &&
      lastModified != null &&
      lastModified == other.lastModified;

  @override
  String toString() =>
      'DocumentMetadata(size: $size, lastModified: $lastModified, id: $documentId)';
}

/// Reads bytes directly from an Android Storage Access Framework document.
///
/// Folder uploads store the document URI in the queue instead of copying the
/// tree into app storage. The Android host opens the provider stream on demand
/// and returns exactly one chunk, so a multi-gigabyte folder never occupies
/// cache space.
///
/// The channel is served by `MainActivity`, which is available while the app
/// is in the foreground. The background worker deliberately leaves URI-backed
/// items queued for the next foreground run rather than failing them.
///
/// Every call has a deadline. A provider that hangs cannot stall the backup
/// queue: the call throws [ContentSourceTimeout], the native session is closed
/// so its file descriptor is released, and the caller reports that one file as
/// failed. A platform channel call cannot be aborted from Dart, so
/// cancellation is expressed by closing the session, which the native host
/// observes and stops reading.
class ContentSource {
  const ContentSource._();

  static const MethodChannel _channel =
      MethodChannel('nexadrive/folder_picker');

  /// Largest range the host will read in one call.
  static const int maxRange = 4 * 1024 * 1024;

  /// How long a provider may take to open a document.
  static Duration openTimeout = const Duration(seconds: 30);

  /// How long a provider may take to return one chunk.
  static Duration readTimeout = const Duration(seconds: 30);

  /// How long closing a session may take. Closing is best effort.
  static Duration closeTimeout = const Duration(seconds: 5);

  /// Reads an entire selected document into memory without creating a
  /// local file. Used by the scanner because image decoding and editing
  /// require random access to the compressed image bytes.
  /// Restores the production deadlines. Tests shorten them.
  static void resetTimeouts() {
    openTimeout = const Duration(seconds: 30);
    readTimeout = const Duration(seconds: 30);
    closeTimeout = const Duration(seconds: 5);
  }

  static Future<Uint8List> readAll(String uri, int size) async {
    if (size < 0) {
      throw ArgumentError.value(size, 'size', 'Must be non-negative');
    }
    final builder = BytesBuilder(copy: false);
    var offset = 0;
    while (offset < size) {
      final length = math.min(maxRange, size - offset);
      final chunk = await readRange(uri, offset, length);
      if (chunk.length != length) {
        throw const FormatException(
          'The document ended before all image bytes were read',
        );
      }
      builder.add(chunk);
      offset += length;
    }
    return builder.takeBytes();
  }

  /// Opens a provider stream at [offset]. Native code retains non-seekable
  /// provider pipes so subsequent reads continue sequentially.
  static Future<String> openStream(String uri, int offset) async {
    if (offset < 0) throw ArgumentError.value(offset, 'offset');
    final String? sessionId;
    try {
      sessionId = await _channel.invokeMethod<String>(
        'openSource',
        <String, Object>{'uri': uri, 'offset': offset},
      ).timeout(openTimeout);
    } on TimeoutException {
      throw const ContentSourceTimeout('opening the document');
    }
    if (sessionId == null || sessionId.isEmpty) {
      throw const FormatException('The source could not be opened');
    }
    return sessionId;
  }

  /// Reads the next sequential bytes from an open provider stream.
  ///
  /// On timeout the session is closed, which releases the provider descriptor.
  static Future<Uint8List> readNext(String sessionId, int length) async {
    if (length < 0 || length > maxRange) {
      throw ArgumentError('Invalid content range');
    }
    try {
      final data = await _channel.invokeMethod<Uint8List>(
        'readSourceChunk',
        <String, Object>{'sessionId': sessionId, 'length': length},
      ).timeout(readTimeout);
      if (data == null) {
        throw const FormatException('The source returned no data');
      }
      return data;
    } on TimeoutException {
      await closeStream(sessionId);
      throw const ContentSourceTimeout('reading the document');
    }
  }

  /// Releases the native provider stream, including on cancellation/failure.
  static Future<void> closeStream(String sessionId) async {
    try {
      await _channel.invokeMethod<void>(
        'closeSource',
        <String, Object>{'sessionId': sessionId},
      ).timeout(closeTimeout);
    } catch (_) {
      // Closing is best effort: the native host also drops sessions that were
      // opened long ago, so a lost close cannot leak the descriptor forever.
    }
  }

  /// Reads [length] bytes starting at [offset] from [uri].
  ///
  /// Throws a [PlatformException] when the document moved, the grant was
  /// revoked, or the provider cannot serve the range.
  static Future<Uint8List> readRange(
    String uri,
    int offset,
    int length,
  ) async {
    if (offset < 0 || length < 0 || length > maxRange) {
      throw ArgumentError('Invalid content range');
    }
    try {
      final data = await _channel.invokeMethod<Uint8List>(
        'readSourceRange',
        <String, Object>{
          'uri': uri,
          'offset': offset,
          'length': length,
        },
      ).timeout(readTimeout);
      if (data == null) {
        throw const FormatException('The source returned no data');
      }
      return data;
    } on TimeoutException {
      throw const ContentSourceTimeout('reading the document');
    }
  }

  /// Reads the current metadata of one document.
  ///
  /// Returns null when the platform host does not implement the call (an older
  /// build) so the caller can fall back to the scanning metadata instead of
  /// failing every file.
  static Future<DocumentMetadata?> documentMetadata(String uri) async {
    try {
      final value = await _channel.invokeMapMethod<String, dynamic>(
        'documentMetadata',
        <String, Object>{'uri': uri},
      ).timeout(openTimeout);
      if (value == null) return null;
      return DocumentMetadata(
        size: (value['size'] as num?)?.toInt(),
        lastModified: (value['lastModified'] as num?)?.toInt(),
        documentId: value['id']?.toString(),
      );
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    } on TimeoutException {
      return null;
    }
  }
}
