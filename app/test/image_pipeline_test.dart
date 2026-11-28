import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:image/image.dart' as img;
import 'package:nexadrive/services/api.dart';
import 'package:nexadrive/services/image_pipeline.dart';
import 'package:nexadrive/services/session.dart';
import 'package:nexadrive/ui/screens/photos/photo_viewer.dart';

/// NexaDrive image-quality regression suite.
///
/// This file exists because the application once displayed blurred photos:
/// the viewer rendered the grid thumbnail (or a downscaled decode) instead of
/// a proper display rendition. Every assertion below pins one link of the
/// chain UPLOAD -> STORAGE -> PREVIEW -> GRID -> VIEWER -> DECODE -> RENDER.
///
/// The viewer now asks the server for a large bounded preview (2048 px) so a
/// 12 MP photo is not held as a 48 MB RGBA frame. It must never reuse the
/// 512 px grid thumbnail, and it still falls back to the original for formats
/// the server cannot preview.
const int kOriginalWidth = 1600;
const int kOriginalHeight = 1200;
const int kThumbnailMaxEdge = 512;
const int kPreviewMaxEdge = 2048;

/// Account namespace the test session signs in as: the API keys caches by
/// server URL **and** account, so the assertion keys must match.
const String kNamespace = 'https://cloud.example.test#tester';

/// A deterministic, high-entropy image. Real pixel variance matters: a flat
/// colour would make a "blurry" bug invisible.
img.Image buildTestImage(
    {int width = kOriginalWidth, int height = kOriginalHeight}) {
  final image = img.Image(width: width, height: height);
  for (var y = 0; y < height; y++) {
    for (var x = 0; x < width; x++) {
      final r = (x * 255 ~/ width);
      final g = (y * 255 ~/ height);
      final b = ((x ~/ 16 + y ~/ 16).isEven) ? 200 : 60;
      image.setPixelRgb(x, y, r, g, b);
    }
  }
  return image;
}

/// Mimics the server's thumbnail endpoint: longest edge clamped to 512,
/// re-encoded as JPEG. Deliberately lossy and small so the test can prove the
/// viewer never gets these bytes.
Uint8List serverThumbnail(Uint8List originalBytes) {
  final decoded = img.decodeImage(originalBytes);
  if (decoded == null) throw StateError('test fixture is not decodable');
  final thumb = decoded.width >= decoded.height
      ? img.copyResize(decoded,
          width: kThumbnailMaxEdge, interpolation: img.Interpolation.average)
      : img.copyResize(decoded,
          height: kThumbnailMaxEdge, interpolation: img.Interpolation.average);
  return img.encodeJpg(thumb, quality: 84);
}

/// The larger rendition the photo viewer requests.
Uint8List serverPreview(Uint8List originalBytes) {
  final decoded = img.decodeImage(originalBytes);
  if (decoded == null) throw StateError('test fixture is not decodable');
  final preview = decoded.width >= decoded.height
      ? img.copyResize(decoded,
          width: kPreviewMaxEdge, interpolation: img.Interpolation.average)
      : img.copyResize(decoded,
          height: kPreviewMaxEdge, interpolation: img.Interpolation.average);
  return img.encodeJpg(preview, quality: 90);
}

/// Records which endpoints were hit so a test can assert the viewer never
/// touched the grid-thumbnail rendition (and vice versa).
class _RecordingApi {
  final List<String> hits = <String>[];
  final List<int> thumbnailMaxes = <int>[];

  int get downloadCount => hits.where((h) => h == 'download').length;
  int get thumbnailCount => hits.where((h) => h == 'thumbnail').length;

  Api build({
    required Uint8List originalBytes,
    Uint8List? thumbnailBytes,
    int thumbnailStatus = 200,
    Map<String, dynamic>? entryOverride,
  }) {
    final session = Session()
      ..serverUrl = 'https://cloud.example.test'
      ..username = 'tester'
      ..token = 'test-token';

    final client = MockClient((request) async {
      final path = request.url.path;
      if (path.endsWith('/api/files/download')) {
        hits.add('download');
        return http.Response.bytes(
          originalBytes,
          200,
          headers: {'content-type': 'application/octet-stream'},
        );
      }
      if (path.endsWith('/api/files/thumbnail')) {
        hits.add('thumbnail');
        thumbnailMaxes.add(
          int.tryParse(request.url.queryParameters['max'] ?? '') ?? 512,
        );
        if (thumbnailStatus != 200 || thumbnailBytes == null) {
          return http.Response(
            '{"error":"Thumbnail not available"}',
            thumbnailStatus,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response.bytes(
          thumbnailBytes,
          200,
          headers: {'content-type': 'image/jpeg'},
        );
      }
      return http.Response('{"error":"not found"}', 404);
    });

    return Api(session, client: client);
  }
}

Map<String, dynamic> photoEntry(
        {int size = 500000, String modified = '2026-09-16T10:00:00Z'}) =>
    {
      'name': 'photo.jpg',
      'path': 'Camera/photo.jpg',
      'type': 'file',
      'size': size,
      'modified_at': modified,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late img.Image source;
  late Uint8List jpegBytes;
  late Uint8List pngBytes;
  late Uint8List webpBytes;
  late Uint8List jpegThumbBytes;
  late Uint8List jpegPreviewBytes;

  setUpAll(() {
    source = buildTestImage();
    jpegBytes = img.encodeJpg(source, quality: 95);
    pngBytes = Uint8List.fromList(img.encodePng(source));
    webpBytes = Uint8List.fromList(img.encodeWebP(source));
    jpegThumbBytes = serverThumbnail(jpegBytes);
    jpegPreviewBytes = serverPreview(jpegBytes);
  });

  group('fixtures are genuinely high resolution', () {
    test('the encoded original decodes at full size', () {
      for (final bytes in [jpegBytes, pngBytes, webpBytes]) {
        final decoded = img.decodeImage(bytes);
        expect(decoded, isNotNull);
        expect(decoded!.width, kOriginalWidth);
        expect(decoded.height, kOriginalHeight);
      }
    });

    test('the server thumbnail is strictly smaller than the original', () {
      final thumb = img.decodeImage(jpegThumbBytes);
      expect(thumb, isNotNull);
      expect(thumb!.width, lessThan(kOriginalWidth));
      expect(thumb.height, lessThan(kOriginalHeight));
      expect(thumb.width, lessThanOrEqualTo(kThumbnailMaxEdge));
      expect(jpegThumbBytes.length, lessThan(jpegBytes.length));
    });
  });

  group('ImageKey keeps the two renditions in disjoint key spaces', () {
    test('thumbnail and original keys are never equal', () {
      final original = ImageRepository.keyFor(
        photoEntry(),
        namespace: 'https://a',
        rendition: ImageRendition.original,
      );
      final thumb = ImageRepository.keyFor(
        photoEntry(),
        namespace: 'https://a',
        rendition: ImageRendition.thumbnail,
      );
      expect(original, isNot(equals(thumb)));
      expect(original.hashCode, isNot(equals(thumb.hashCode)));
    });

    test('a different file fingerprint is a different key', () {
      final a = ImageRepository.keyFor(
        photoEntry(modified: '2026-09-16T10:00:00Z'),
        namespace: 'https://a',
        rendition: ImageRendition.original,
      );
      final b = ImageRepository.keyFor(
        photoEntry(modified: '2026-09-17T10:00:00Z'),
        namespace: 'https://a',
        rendition: ImageRendition.original,
      );
      expect(a, isNot(equals(b)));
    });

    test('a different server is a different key', () {
      final a = ImageRepository.keyFor(
        photoEntry(),
        namespace: 'https://a',
        rendition: ImageRendition.original,
      );
      final b = ImageRepository.keyFor(
        photoEntry(),
        namespace: 'https://b',
        rendition: ImageRendition.original,
      );
      expect(a, isNot(equals(b)));
    });
  });

  group('original bytes are preserved exactly', () {
    for (final format in const ['JPEG', 'PNG', 'WebP']) {
      test('$format survives the pipeline byte-for-byte', () async {
        final bytes = switch (format) {
          'JPEG' => jpegBytes,
          'PNG' => pngBytes,
          _ => webpBytes,
        };
        final recorder = _RecordingApi();
        final api = recorder.build(originalBytes: bytes);
        final repo = ImageRepository(api);

        final key = ImageRepository.keyFor(
          photoEntry(size: bytes.length),
          namespace: kNamespace,
          rendition: ImageRendition.original,
        );
        final data = await repo.original(key);

        // Byte-for-byte identical: no recompression, no downscale.
        expect(data.bytes.length, bytes.length);
        expect(data.bytes, equals(bytes));

        // And it still decodes at the original resolution.
        final decoded = img.decodeImage(data.bytes);
        expect(decoded!.width, kOriginalWidth);
        expect(decoded.height, kOriginalHeight);

        // Only the download endpoint was consulted.
        expect(recorder.downloadCount, 1);
        expect(recorder.thumbnailCount, 0);
      });
    }

    test('a re-fetch after cache eviction still returns the original',
        () async {
      final recorder = _RecordingApi();
      final api = recorder.build(originalBytes: jpegBytes);
      final repo = ImageRepository(api, maxOriginalEntries: 1);
      final key = ImageRepository.keyFor(
        photoEntry(size: jpegBytes.length),
        namespace: kNamespace,
        rendition: ImageRendition.original,
      );
      await repo.original(key);
      // Push the entry out of the bounded cache, then reload it.
      await repo.original(key.copyWithPath('Camera/other.jpg'));
      expect(repo.peekOriginal(key), isNull);
      final again = await repo.original(key);
      expect(again.bytes, equals(jpegBytes));
      expect(recorder.thumbnailCount, 0);
    });
  });

  group('an explicit retry re-downloads instead of re-decoding stale bytes',
      () {
    test('forget drops the cached bytes and the failure record', () async {
      final recorder = _RecordingApi();
      final api = recorder.build(originalBytes: jpegBytes);
      final repo = ImageRepository(api);
      final key = ImageRepository.keyFor(
        photoEntry(size: jpegBytes.length),
        namespace: kNamespace,
        rendition: ImageRendition.original,
      );

      await repo.original(key);
      expect(repo.peekOriginal(key), isNotNull);
      expect(recorder.downloadCount, 1);

      repo.forget(key);
      expect(repo.peekOriginal(key), isNull);
      expect(repo.hasFailed(key), isFalse);
      expect(repo.memoryBytes, 0, reason: 'eviction must return the bytes');

      await repo.original(key);
      expect(recorder.downloadCount, 2,
          reason: 'the bytes came from the server again');
      expect(repo.peekOriginal(key), equals(jpegBytes));
    });
  });

  group('a reused path never serves a stale rendition', () {
    test('forgetPath clears every fingerprint for that path', () async {
      final recorder = _RecordingApi();
      final api = recorder.build(
        originalBytes: jpegBytes,
        thumbnailBytes: jpegThumbBytes,
      );
      final repo = ImageRepository(api);
      final before = photoEntry(
        size: jpegBytes.length,
        modified: '2026-11-28T10:00:00Z',
      );
      final after = photoEntry(
        size: jpegBytes.length,
        modified: '2026-11-28T11:00:00Z',
      );
      final oldThumb = ImageRepository.keyFor(
        before,
        namespace: kNamespace,
        rendition: ImageRendition.thumbnail,
        maxEdge: kThumbnailMaxEdge,
      );
      final newThumb = ImageRepository.keyFor(
        after,
        namespace: kNamespace,
        rendition: ImageRendition.thumbnail,
        maxEdge: kThumbnailMaxEdge,
      );
      final oldOriginal = ImageRepository.keyFor(
        before,
        namespace: kNamespace,
        rendition: ImageRendition.original,
      );

      await repo.thumbnail(oldThumb, max: kThumbnailMaxEdge);
      await repo.original(oldOriginal);
      expect(repo.peekThumbnail(oldThumb), isNotNull);
      expect(repo.peekOriginal(oldOriginal), isNotNull);

      repo.forgetPath('Camera/photo.jpg');

      expect(repo.peekThumbnail(oldThumb), isNull);
      expect(repo.peekOriginal(oldOriginal), isNull);
      expect(repo.memoryBytes, 0);

      final reloaded = await repo.thumbnail(newThumb, max: kThumbnailMaxEdge);
      expect(reloaded.bytes, equals(jpegThumbBytes));
      expect(recorder.thumbnailCount, 2,
          reason: 'the new fingerprint must make a real request');
    });
  });

  group('thumbnails and originals never cross over', () {
    test('the thumbnail comes from the thumbnail endpoint only', () async {
      final recorder = _RecordingApi();
      final api = recorder.build(
        originalBytes: jpegBytes,
        thumbnailBytes: jpegThumbBytes,
      );
      final repo = ImageRepository(api);
      final key = ImageRepository.keyFor(
        photoEntry(size: jpegBytes.length),
        namespace: kNamespace,
        rendition: ImageRendition.thumbnail,
        maxEdge: kThumbnailMaxEdge,
      );

      final data = await repo.thumbnail(key, max: kThumbnailMaxEdge);
      expect(data.bytes, equals(jpegThumbBytes));
      expect(data.isOriginal, isFalse);
      expect(recorder.thumbnailCount, 1);
      expect(recorder.downloadCount, 0);
    });

    test(
        'with BOTH renditions cached, the original request returns the '
        'original bytes (the exact blur regression)', () async {
      final recorder = _RecordingApi();
      final api = recorder.build(
        originalBytes: jpegBytes,
        thumbnailBytes: jpegThumbBytes,
      );
      final repo = ImageRepository(api);
      final originalKey = ImageRepository.keyFor(
        photoEntry(size: jpegBytes.length),
        namespace: kNamespace,
        rendition: ImageRendition.original,
      );
      final thumbKey = ImageRepository.keyFor(
        photoEntry(size: jpegBytes.length),
        namespace: kNamespace,
        rendition: ImageRendition.thumbnail,
        maxEdge: kThumbnailMaxEdge,
      );

      // Warm the thumbnail cache FIRST, exactly like scrolling the grid does.
      await repo.thumbnail(thumbKey, max: kThumbnailMaxEdge);
      expect(repo.peekThumbnail(thumbKey), equals(jpegThumbBytes));

      final original = await repo.original(originalKey);
      expect(original.bytes, equals(jpegBytes));
      expect(original.bytes, isNot(equals(jpegThumbBytes)));
      expect(original.isOriginal, isTrue);

      // The original cache never holds the thumbnail, and vice versa.
      expect(repo.peekOriginal(originalKey), equals(jpegBytes));
      expect(repo.peekOriginal(originalKey), isNot(equals(jpegThumbBytes)));
      expect(repo.peekThumbnail(thumbKey), isNot(equals(jpegBytes)));
    });

    test('an unsupported format fails gracefully instead of substituting',
        () async {
      final recorder = _RecordingApi();
      final api =
          recorder.build(originalBytes: jpegBytes, thumbnailStatus: 415);
      final repo = ImageRepository(api);
      final key = ImageRepository.keyFor(
        photoEntry(),
        namespace: kNamespace,
        rendition: ImageRendition.thumbnail,
      );
      await expectLater(
        repo.thumbnail(key),
        throwsA(isA<ThumbnailUnavailable>()),
      );
      // No silent fallback to the original download.
      expect(recorder.downloadCount, 0);
      expect(repo.hasFailed(key), isTrue);
    });
  });

  group('caches are bounded', () {
    ImageKey originalKeyFor(String path) => ImageKey(
          namespace: kNamespace,
          path: path,
          rendition: ImageRendition.original,
        );

    ImageKey thumbKeyFor(String path) => ImageKey(
          namespace: kNamespace,
          path: path,
          rendition: ImageRendition.thumbnail,
          maxEdge: kThumbnailMaxEdge,
        );

    test('originals respect the byte budget', () async {
      final recorder = _RecordingApi();
      final api = recorder.build(originalBytes: jpegBytes);
      final repo = ImageRepository(
        api,
        maxOriginalBytes: jpegBytes.length,
        maxOriginalEntries: 64,
      );

      for (var i = 0; i < 6; i++) {
        await repo.original(originalKeyFor('Camera/$i.jpg'));
      }
      // Never more than a couple of images' worth once the budget is exceeded.
      expect(repo.memoryBytes, lessThanOrEqualTo(jpegBytes.length * 2));
      expect(repo.peekOriginal(originalKeyFor('Camera/0.jpg')), isNull);
      expect(
        repo.peekOriginal(originalKeyFor('Camera/5.jpg')),
        isNotNull,
        reason: 'the most recently used entry must survive eviction',
      );
    });

    test('thumbnails respect the entry ceiling', () async {
      final recorder = _RecordingApi();
      final api = recorder.build(
        originalBytes: jpegBytes,
        thumbnailBytes: jpegThumbBytes,
      );
      final repo = ImageRepository(
        api,
        maxThumbEntries: 4,
        maxThumbBytes: 64 * 1024 * 1024,
      );
      for (var i = 0; i < 10; i++) {
        await repo.thumbnail(thumbKeyFor('Camera/$i.jpg'),
            max: kThumbnailMaxEdge);
      }
      var hits = 0;
      for (var i = 0; i < 10; i++) {
        if (repo.peekThumbnail(thumbKeyFor('Camera/$i.jpg')) != null) hits++;
      }
      expect(hits, lessThanOrEqualTo(4));
    });

    test('the failure records are bounded (a broken folder cannot grow them)',
        () async {
      final session = Session()
        ..serverUrl = 'https://cloud.example.test'
        ..username = 'tester'
        ..token = 'test-token';
      final api = Api(
        session,
        client: MockClient((request) async => http.Response(
              jsonEncode({'error': 'boom'}),
              500,
              headers: {'content-type': 'application/json'},
            )),
      );
      final repo = ImageRepository(api);

      ImageKey keyFor(int i) => ImageKey(
            namespace: kNamespace,
            path: 'Broken/$i.jpg',
            rendition: ImageRendition.original,
          );

      // 513 distinct failures — one past the 512-entry bound.
      for (var i = 0; i < 513; i++) {
        await expectLater(
          repo.original(keyFor(i)),
          throwsA(isA<ApiException>()),
        );
      }

      expect(
        repo.hasFailed(keyFor(0)),
        isFalse,
        reason: 'the oldest failure is evicted once the bound is exceeded',
      );
      expect(
        repo.hasFailed(keyFor(512)),
        isTrue,
        reason: 'the most recent failure is retained',
      );
    });
  });

  group('time-based cache expiry', () {
    test('pruneExpired drops cached bytes without touching durable state',
        () async {
      final recorder = _RecordingApi();
      final api = recorder.build(
        originalBytes: jpegBytes,
        thumbnailBytes: jpegThumbBytes,
      );
      final repo = ImageRepository(
        api,
        thumbnailTtl: Duration.zero,
        originalTtl: Duration.zero,
      );
      final original = ImageRepository.keyFor(
        photoEntry(size: jpegBytes.length),
        namespace: kNamespace,
        rendition: ImageRendition.original,
      );
      final thumb = ImageRepository.keyFor(
        photoEntry(size: jpegBytes.length),
        namespace: kNamespace,
        rendition: ImageRendition.thumbnail,
        maxEdge: kThumbnailMaxEdge,
      );
      await repo.original(original);
      await repo.thumbnail(thumb, max: kThumbnailMaxEdge);
      expect(repo.memoryBytes, greaterThan(0));
      await Future<void>.delayed(const Duration(milliseconds: 2));

      repo.pruneExpired();

      expect(repo.peekOriginal(original), isNull);
      expect(repo.peekThumbnail(thumb), isNull);
      expect(repo.memoryBytes, 0);

      // Expiry is a cache policy, not data loss: the next read refetches.
      expect((await repo.original(original)).bytes, equals(jpegBytes));
      expect(recorder.downloadCount, 2);
    });

    test('failure records expire so transient errors retry automatically',
        () async {
      final recorder = _RecordingApi();
      final api = recorder.build(
        originalBytes: jpegBytes,
        thumbnailStatus: 500,
      );
      final repo =
          ImageRepository(api, failureTtl: const Duration(milliseconds: 50));
      final key = ImageRepository.keyFor(
        photoEntry(),
        namespace: kNamespace,
        rendition: ImageRendition.thumbnail,
        maxEdge: kThumbnailMaxEdge,
      );
      await expectLater(
        repo.thumbnail(key, max: kThumbnailMaxEdge),
        throwsA(isA<ApiException>()),
      );
      expect(repo.hasFailed(key), isTrue);
      await Future<void>.delayed(const Duration(milliseconds: 60));

      repo.pruneExpired();

      expect(repo.hasFailed(key), isFalse);
    });
  });

  group('the photo viewer requests a bounded preview, never the grid thumbnail',
      () {
    testWidgets(
        'viewer asks the thumbnail endpoint for a 2048 px preview and never '
        'downloads the full original', (tester) async {
      final recorder = _RecordingApi();
      final api = recorder.build(
        originalBytes: jpegBytes,
        thumbnailBytes: jpegPreviewBytes,
      );
      final repo = ImageRepository(api);
      final entry = photoEntry(size: jpegBytes.length);

      await tester.pumpWidget(
        MaterialApp(
          home: PhotoViewer(
            photos: [entry],
            initialIndex: 0,
            api: api,
            images: repo,
            // The grid thumbnail is the loading backdrop only.
            thumbnailLookup: (_) => jpegThumbBytes,
          ),
        ),
      );

      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(recorder.downloadCount, 0,
          reason: 'the full original must not be loaded for the viewer');
      expect(recorder.thumbnailCount, greaterThanOrEqualTo(1));
      expect(recorder.thumbnailMaxes, everyElement(kPreviewMaxEdge));

      final previewKey = ImageRepository.keyFor(
        entry,
        namespace: kNamespace,
        rendition: ImageRendition.thumbnail,
        maxEdge: kPreviewMaxEdge,
      );
      expect(repo.peekThumbnail(previewKey), equals(jpegPreviewBytes));
      expect(find.text('1 of 1'), findsOneWidget);
    });

    testWidgets('viewer falls back to the original when no preview exists',
        (tester) async {
      final recorder = _RecordingApi();
      final api =
          recorder.build(originalBytes: jpegBytes, thumbnailStatus: 415);
      final repo = ImageRepository(api);
      final entry = photoEntry(size: jpegBytes.length);

      await tester.pumpWidget(
        MaterialApp(
          home: PhotoViewer(
            photos: [entry],
            initialIndex: 0,
            api: api,
            images: repo,
          ),
        ),
      );
      for (var i = 0; i < 12; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(recorder.thumbnailMaxes, everyElement(kPreviewMaxEdge));
      expect(recorder.downloadCount, greaterThanOrEqualTo(1),
          reason: 'unsupported previews use the original, never a 512 blur');
      expect(find.text('1 of 1'), findsOneWidget);
    });

    testWidgets('viewer surfaces a retryable error instead of a blank frame',
        (tester) async {
      final session = Session()
        ..serverUrl = 'https://cloud.example.test'
        ..token = 't';
      var attempts = 0;
      final api = Api(
        session,
        client: MockClient((request) async {
          attempts++;
          return http.Response(
            jsonEncode({'error': 'The file is gone'}),
            404,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: PhotoViewer(
            photos: [photoEntry()],
            initialIndex: 0,
            api: api,
            images: ImageRepository(api),
          ),
        ),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 50));
      }

      expect(find.text('Can\u2019t open this photo'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);
      expect(attempts, greaterThanOrEqualTo(1));
    });
  });
}
