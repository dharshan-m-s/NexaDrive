import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexadrive/core/design/app_colors.dart';
import 'package:nexadrive/core/design/app_dimensions.dart';
import 'package:nexadrive/core/design/app_theme.dart';
import 'package:nexadrive/core/models/file_entry.dart';
import 'package:nexadrive/services/api.dart';
import 'package:nexadrive/services/image_pipeline.dart';
import 'package:nexadrive/services/session.dart';
import 'package:nexadrive/services/storage_usage.dart';
import 'package:nexadrive/services/upload_item.dart';
import 'package:nexadrive/services/upload_manager.dart';
import 'package:nexadrive/services/upload_store.dart';
import 'package:nexadrive/ui/widgets/nexa_file_tile.dart';
import 'package:nexadrive/ui/screens/admin/audit_log_screen.dart';
import 'package:nexadrive/ui/screens/admin/users_screen.dart';
import 'package:nexadrive/ui/screens/files/file_share_sheet.dart';
import 'package:nexadrive/ui/screens/files/files_screen.dart';
import 'package:nexadrive/ui/screens/home/home_screen.dart';
import 'package:nexadrive/ui/screens/home/storage_insights_screen.dart';
import 'package:nexadrive/ui/screens/login/login_screen.dart';
import 'package:nexadrive/ui/screens/media/audio_player_screen.dart';
import 'package:nexadrive/ui/screens/media/video_player_screen.dart';
import 'package:nexadrive/ui/screens/viewers/pdf_viewer_screen.dart';
import 'package:nexadrive/ui/screens/viewers/text_viewer_screen.dart';
import 'package:nexadrive/ui/widgets/nexa_video_transport.dart';
import 'package:nexadrive/ui/screens/notifications/notifications_screen.dart';
import 'package:nexadrive/ui/screens/photos/photo_viewer.dart';
import 'package:nexadrive/ui/screens/photos/photos_screen.dart';
import 'package:nexadrive/ui/screens/search/search_screen.dart';
import 'package:nexadrive/ui/screens/scanner/scan_pages_screen.dart';
import 'package:nexadrive/ui/screens/scanner/scan_edit_screen.dart';
import 'package:nexadrive/ui/screens/scanner/scanner_screen.dart';
import 'package:nexadrive/services/scan_processor.dart';
import 'package:nexadrive/ui/screens/settings/security_screen.dart';
import 'package:nexadrive/ui/screens/settings/settings_screen.dart';
import 'package:nexadrive/ui/screens/settings/storage_cache_screen.dart';
import 'package:nexadrive/ui/screens/shared/shared_screen.dart';
import 'package:nexadrive/ui/screens/sync/sync_center_screen.dart';
import 'package:nexadrive/ui/screens/transfers/transfers_screen.dart';
import 'package:nexadrive/ui/screens/trash/trash_screen.dart';
import 'package:nexadrive/update/app_platform.dart';
import 'package:nexadrive/update/update_controller.dart';
import 'package:nexadrive/update/update_downloader.dart';
import 'package:nexadrive/update/update_manifest.dart';
import 'package:nexadrive/update/update_source.dart';
import 'package:nexadrive/ui/widgets/nexa_list_tile.dart';
import 'package:nexadrive/ui/widgets/nexa_sheet.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:nexadrive/ui/screens/files/file_details_sheet.dart';
import 'package:nexadrive/ui/screens/files/file_properties_sheet.dart';
import 'package:nexadrive/ui/screens/shared/shared_browse_screen.dart';
import 'package:nexadrive/ui/screens/settings/update_center_screen.dart';
import 'package:nexadrive/ui/widgets/folder_picker.dart';
import 'package:nexadrive/ui/shell/navigation.dart';
import 'package:nexadrive/ui/widgets/nexa_bottom_nav.dart';

import 'support/real_fonts.dart';

/// Renders real screens to PNG files under `test/captures/` and checks that
/// every one of them lays out without an exception or overflow.
///
/// The screens are always built and pumped, so a normal `flutter test` run
/// (and CI) catches layout faults on these screens at every listed size,
/// theme, text scale and contrast mode. Set `CAPTURE_UI=1` and pass
/// `--update-goldens` to also write the PNGs for visual review.
///
/// The bundled Google Sans Flex variable font and Material Icons are loaded
/// (see `support/real_fonts.dart`), so the PNGs show real type and icons. When
/// those font files are missing, the test font draws block glyphs; the capture
/// is still written and the run does not skip. See
/// `docs/UI_SCREENSHOT_CAPTURE.md` for the workflow.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enabled = Platform.environment['CAPTURE_UI'] == '1';

  // Bundled Google Sans Flex and Material Icons, so the captures show real
  // typography and iconography instead of the block test font.
  var realFonts = false;
  setUpAll(() async {
    realFonts = await loadRealTestFonts();
  });

  // Deterministic local photo fixtures with mixed aspect ratios. The mock
  // API serves these bytes for thumbnails and downloads so Photos and the
  // viewer render real images instead of glyph placeholders.
  final photoFixtures = <String, Uint8List>{
    for (final file
        in Directory('test/fixtures/photos').listSync().whereType<File>())
      if (file.path.endsWith('.jpg'))
        file.uri.pathSegments.last: file.readAsBytesSync(),
  };
  Uint8List? fixtureFor(String path) =>
      photoFixtures[path.split('/').last] ?? photoFixtures[path];

  Session session() {
    final s = Session();
    s.serverUrl = 'https://example.test';
    s.token = 'token';
    s.username = 'admin';
    s.displayName = 'Grace Hopper';
    s.role = 'admin';
    return s;
  }

  /// A 1×1 opaque PNG. The viewer only needs decodable bytes to draw a page.
  final Uint8List photoBytes = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR4'
    '2mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==',
  );

  final files = <Map<String, dynamic>>[
    for (final name in [
      'Project brief.pdf',
      'Team offsite.jpg',
      'Invoice March.pdf',
      'notes.md',
      'backup.zip',
      'Sunset over the bay.jpg',
      'City at night.jpg',
      'Harbour morning.jpg',
      'Studio light.jpg',
      'Weekend hike.jpg',
      'Launch reel.mp4',
    ])
      {
        'name': name,
        'path': name,
        'type': 'file',
        'size': 1048576,
        'modified_at': '2026-12-01T10:00:00Z',
      },
    {
      'name': 'Photos',
      'path': 'Photos',
      'type': 'folder',
      'modified_at': '2026-12-02T10:00:00Z',
    },
    {
      'name': 'Contracts',
      'path': 'Contracts',
      'type': 'folder',
      'modified_at': '2026-12-03T10:00:00Z',
    },
  ];

  Api api() => Api(
        session(),
        client: MockClient((request) async {
          final path = request.url.path;
          Object body;
          if (path.endsWith('/api/storage')) {
            body = {
              'used_bytes': 64000000000,
              'file_count': 1284,
              'quota_bytes': 128000000000,
            };
          } else if (path.endsWith('/api/storage/insights')) {
            body = {
              'used_bytes': 64000000000,
              'file_count': 1284,
              'quota_bytes': 128000000000,
              'categories': [
                {'category': 'image', 'bytes': 26000000000, 'count': 640},
                {'category': 'video', 'bytes': 22000000000, 'count': 120},
                {'category': 'document', 'bytes': 12000000000, 'count': 480},
                {'category': 'archive', 'bytes': 4000000000, 'count': 44},
              ],
              'largest': [
                {'path': 'Team offsite.jpg', 'size': 12000000},
                {'path': 'backup.zip', 'size': 8000000},
              ],
            };
          } else if (path.endsWith('/api/photos')) {
            body = files
                .where((f) =>
                    f['type'] == 'file' &&
                    (f['name'] as String).endsWith('.jpg'))
                .toList();
          } else if (path.endsWith('/api/notifications')) {
            body = [
              {
                'id': '1',
                'kind': 'backup_failed',
                'title': 'Phone backup failed',
                'message': 'The last backup stopped at 62%',
                'read': false,
                'created_at': '2026-12-14T10:12:00Z',
              },
              {
                'id': '2',
                'kind': 'backup_completed',
                'title': 'Backup complete',
                'message': '1,204 files uploaded',
                'read': true,
                'created_at': '2026-12-13T22:00:00Z',
              },
            ];
          } else if (path.endsWith('/api/trash')) {
            body = [
              {
                'id': 'a',
                'name': 'old-report.pdf',
                'type': 'file',
                'size': 2048,
                'deleted_at': '2026-12-12T10:00:00Z',
              },
              {
                'id': 'b',
                'name': 'Archive',
                'type': 'folder',
                'deleted_at': '2026-12-10T10:00:00Z',
              },
            ];
          } else if (path.endsWith('/api/files/search')) {
            final query = request.url.queryParameters['q'] ?? '';
            body = query == 'zzzz'
                ? const <Object>[]
                : files.where((f) => f['type'] == 'file').toList();
          } else if (path.endsWith('/api/files/download')) {
            final requested = request.url.queryParameters['path'] ?? '';
            if (requested == 'notes.md') {
              return http.Response(
                '# Team meeting notes\n\n'
                '- Review the Q4 roadmap\n'
                '- Assign the launch checklist\n'
                '- Confirm the backup schedule\n',
                200,
                headers: {'content-type': 'text/plain; charset=utf-8'},
              );
            }
            final fixture = fixtureFor(requested);
            if (fixture != null) {
              return http.Response.bytes(
                fixture,
                200,
                headers: {'content-type': 'image/jpeg'},
              );
            }
            return http.Response('', 404);
          } else if (path.endsWith('/api/files/thumbnail')) {
            final requested = request.url.queryParameters['path'] ?? '';
            final fixture = fixtureFor(requested);
            if (fixture != null) {
              return http.Response.bytes(
                fixture,
                200,
                headers: {'content-type': 'image/jpeg'},
              );
            }
            return http.Response('', 404);
          } else if (path.endsWith('/api/shares')) {
            body = [
              {
                'id': 's1',
                'path': 'Project brief.pdf',
                'permission': 'view',
                'created_at': '2026-12-04T10:00:00Z',
                'link': 'https://example.test/s/abc123',
              },
            ];
          } else if (path.endsWith('/api/shared')) {
            body = [
              {
                'id': 's2',
                'path': 'Contracts/2026 retainer.pdf',
                'owner': 'ada',
                'permission': 'write',
              },
              {
                'id': 's3',
                'path': 'Shared album',
                'owner': 'lin',
                'permission': 'view',
              },
            ];
          } else if (path.endsWith('/api/auth/sessions')) {
            body = [
              {
                'session_id': 'current',
                'device_name': 'Pixel 8 Pro',
                'platform': 'android',
                'is_current': true,
                'last_activity_at': '2026-12-15T09:30:00Z',
                'created_at': '2026-11-01T09:00:00Z',
                'expires_at': '2027-01-01T09:00:00Z',
              },
              {
                'session_id': 'other',
                'device_name': 'ThinkPad X1',
                'platform': 'linux',
                'is_current': false,
                'last_activity_at': '2026-12-11T18:00:00Z',
                'created_at': '2026-10-20T09:00:00Z',
                'expires_at': '2027-01-01T09:00:00Z',
              },
            ];
          } else if (path.endsWith('/api/admin/users')) {
            body = [
              {
                'id': '1',
                'username': 'admin',
                'display_name': 'Grace Hopper',
                'role': 'admin',
                'created_at': '2026-01-04T10:00:00Z',
              },
              {
                'id': '2',
                'username': 'ada',
                'display_name': 'Ada Lovelace',
                'role': 'user',
                'disabled': true,
                'quota_bytes': 20000000000,
                'created_at': '2026-02-14T10:00:00Z',
              },
            ];
          } else if (path.endsWith('/api/admin/audit')) {
            body = [
              {
                'id': '1',
                'action': 'login',
                'actor': 'admin',
                'outcome': 'success',
                'created_at': '2026-12-14T10:00:00Z',
              },
              {
                'id': '2',
                'action': 'restore',
                'actor': 'ada',
                'target': 'old-report.pdf',
                'outcome': 'success',
                'created_at': '2026-12-13T21:00:00Z',
              },
              {
                'id': '3',
                'action': 'delete_user',
                'actor': 'admin',
                'target': 'lin',
                'outcome': 'denied',
                'created_at': '2026-12-13T18:00:00Z',
              },
            ];
          } else if (path.endsWith('/api/sync/devices')) {
            body = [
              {
                'id': 'dev-1',
                'name': 'Pixel 8 Pro',
                'platform': 'android',
                'last_seen_at': '2026-12-14T09:00:00Z',
              },
              {
                'id': 'dev-2',
                'name': 'ThinkPad X1',
                'platform': 'linux',
                'last_seen_at': '2026-12-12T15:30:00Z',
              },
            ];
          } else if (path.endsWith('/api/files')) {
            body = files;
          } else {
            body = <Object>[];
          }
          return http.Response.bytes(
            utf8.encode(jsonEncode(body)),
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

  Future<void> capture(
    WidgetTester tester,
    Widget child,
    String name, {
    Size size = const Size(390, 844),
    bool dark = false,
    bool highContrast = false,
    double textScale = 1,
    int asyncSettleMs = 40,
    Future<void> Function(WidgetTester tester)? interact,
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    var theme = dark
        ? AppTheme.dark(highContrast: highContrast)
        : AppTheme.light(highContrast: highContrast);
    if (realFonts) theme = withTestFontFamily(theme);
    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MediaQuery(
          data: MediaQueryData(
            size: size,
            platformBrightness: dark ? Brightness.dark : Brightness.light,
            textScaler: TextScaler.linear(textScale),
            highContrast: highContrast,
          ),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: theme,
            home: Scaffold(body: child),
          ),
        ),
      ),
    );
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    // Give Image.memory a real async window to decode fixture bytes before
    // the next frame and before the image is captured.
    await tester.runAsync(
      () => Future<void>.delayed(Duration(milliseconds: asyncSettleMs)),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    if (interact != null) {
      await interact(tester);
      await tester.runAsync(
        () => Future<void>.delayed(Duration(milliseconds: asyncSettleMs)),
      );
      for (var i = 0; i < 8; i++) {
        await tester.pump(const Duration(milliseconds: 60));
      }
    }
    if (enabled) {
      // `matchesGoldenFile` writes the PNG with --update-goldens and is the
      // only image capture path that is reliable inside the test binding.
      await expectLater(
        find.byKey(key),
        matchesGoldenFile('captures/$name.png'),
      );
    } else {
      // Normal runs assert the screen laid out cleanly, so CI never skips it.
      expect(
        tester.takeException(),
        isNull,
        reason: '$name rendered without errors',
      );
    }
    // Clear the tree so the next capture starts from a fresh route.
    await tester.pumpWidget(const SizedBox.shrink());
  }

  Future<UpdateController> updateController() async {
    final prefs = await SharedPreferences.getInstance();
    return UpdateController(
      source: UpdateSource(baseUrl: 'https://example.test/manifest.json'),
      downloader: UpdateDownloader(
        source: UpdateSource(baseUrl: 'https://example.test/manifest.json'),
      ),
      detector: const AppPlatformDetector(),
      selector: const ArtifactSelector(),
      preferences: UpdatePreferences(prefs),
      router: const UpdateRouter(),
      loadCurrentVersion: () async => '1.2.1',
    );
  }

  final photoEntries = [
    for (final file in files.where(
        (f) => f['type'] == 'file' && (f['name'] as String).endsWith('.jpg')))
      Map<String, dynamic>.from(file)..['category'] = 'image',
  ];

  StorageUsage fakeUsage() => const StorageUsage(
        totalBytes: 490733568,
        entries: [
          StorageUsageEntry(
            id: 'thumbnail_cache',
            label: 'Thumbnail and preview cache',
            bytes: 104857600,
            fileCount: 812,
          ),
          StorageUsageEntry(
            id: 'temporary_files',
            label: 'Temporary files',
            bytes: 62914560,
            fileCount: 24,
          ),
          StorageUsageEntry(
            id: 'other_cache',
            label: 'Other cache',
            bytes: 8388608,
            fileCount: 6,
          ),
          StorageUsageEntry(
            id: 'persistent_data',
            label: 'App data (kept)',
            bytes: 314572800,
            fileCount: 38,
          ),
        ],
      );

  testWidgets('render dashboard and files', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final home = HomeScreen(session: session(), api: api(), onNavigate: (_) {});
    await capture(tester, home, 'home-light');
    await capture(tester, home, 'home-dark', dark: true);
    await capture(tester, home, 'home-desktop', size: const Size(1280, 800));
    await capture(tester, home, 'home-wide', size: const Size(1600, 900));
    await capture(tester, home, 'home-high-contrast', highContrast: true);
    await capture(tester, home, 'home-large-text', textScale: 1.3);

    await capture(tester, FilesScreen(api: api()), 'files-list');
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-list-dark',
      dark: true,
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-list-desktop',
      size: const Size(1280, 800),
    );
    SharedPreferences.setMockInitialValues(
      {'nexadrive.files.grid': true, 'nexadrive.files.grid_columns': 3},
    );
    await capture(tester, FilesScreen(api: api()), 'files-grid');
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-grid-desktop',
      size: const Size(1280, 800),
    );
    await capture(
      tester,
      FilesScreen(api: api(), initialPath: 'Photos'),
      'files-folder',
    );

    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('render selection and photos', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-selection',
      interact: (tester) async {
        await tester.longPress(find.byType(NexaFileTile).at(1));
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
    SharedPreferences.setMockInitialValues(
      {'nexadrive.files.grid': true, 'nexadrive.files.grid_columns': 3},
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-grid-selection',
      interact: (tester) async {
        await tester.longPress(find.byType(NexaFileGridTile).first);
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
    SharedPreferences.setMockInitialValues({});

    await capture(
        tester, PhotosScreen(api: api(), session: session()), 'photos');
    await capture(
      tester,
      PhotosScreen(api: api(), session: session()),
      'photos-menu',
      interact: (tester) async {
        await tester.tap(find.byTooltip('Gallery options'));
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
    await capture(
      tester,
      PhotosScreen(api: api(), session: session()),
      'photos-dark',
      dark: true,
    );
    await capture(
      tester,
      PhotosScreen(api: api(), session: session()),
      'photos-desktop',
      size: const Size(1280, 800),
    );

    final images = ImageRepository(api());
    Uint8List? fixtureThumb(String path) => fixtureFor(path) ?? photoBytes;
    // photoEntries order: 0 landscape, 1 panoramic, 2 portrait, 3 square,
    // 4 portrait, 5 landscape.
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 2,
        api: api(),
        images: images,
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer',
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 2,
        api: api(),
        images: images,
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-dark',
      dark: true,
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 2,
        api: api(),
        images: images,
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-320',
      size: const Size(320, 720),
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 3,
        api: api(),
        images: images,
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-square',
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 1,
        api: api(),
        images: images,
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-panoramic',
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 2,
        api: api(),
        images: images,
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-tablet',
      size: const Size(768, 1024),
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 0,
        api: api(),
        images: images,
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-desktop',
      size: const Size(1280, 800),
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 2,
        api: api(),
        images: ImageRepository(api()),
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-chrome-hidden',
      interact: (tester) async {
        await tester.tap(find.byType(InteractiveViewer));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 2,
        api: api(),
        images: ImageRepository(api()),
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-details',
      interact: (tester) async {
        await tester.tap(find.text('Info'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 1,
        api: api(),
        images: ImageRepository(api()),
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-options',
      interact: (tester) async {
        await tester.tap(find.byIcon(Icons.more_vert_rounded));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 1,
        api: api(),
        images: ImageRepository(api()),
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-filmstrip',
      interact: (tester) async {
        await tester.tap(find.byTooltip('Photo options'));
        await tester.pump(const Duration(milliseconds: 600));
        await tester.ensureVisible(find.text('Show filmstrip'));
        await tester.pump(const Duration(milliseconds: 300));
        await tester.tap(find.text('Show filmstrip'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 1,
        api: api(),
        images: ImageRepository(api()),
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-zoom',
      interact: (tester) async {
        await tester.tap(find.byTooltip('Photo options'));
        await tester.pumpAndSettle();
        await tester.ensureVisible(find.text('Zoom in'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Zoom in'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 350));
      },
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 0,
        api: api(),
        images: ImageRepository(api()),
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-landscape',
      size: const Size(844, 390),
    );
    final pendingApi = _PendingImageApi(session());
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 2,
        api: pendingApi,
        images: ImageRepository(pendingApi),
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-loading',
    );
    final failingApi = Api(
      session(),
      client: MockClient((request) async => http.Response('', 500)),
    );
    await capture(
      tester,
      PhotoViewer(
        photos: photoEntries,
        initialIndex: 0,
        api: failingApi,
        images: ImageRepository(failingApi),
        thumbnailLookup: fixtureThumb,
      ),
      'photo-viewer-error',
      asyncSettleMs: 200,
    );
  });

  testWidgets('render search, shared, trash', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await capture(
      tester,
      SearchScreen(api: api(), initialQuery: 'invoice'),
      'search-results',
    );
    await capture(
      tester,
      SearchScreen(api: api(), initialQuery: 'invoice'),
      'search-results-desktop',
      size: const Size(1280, 800),
    );
    await capture(
      tester,
      SearchScreen(api: api(), initialQuery: 'zzzz'),
      'search-results-empty',
      dark: true,
    );
    await capture(tester, SharedScreen(api: api()), 'shared');
    await capture(tester, SharedScreen(api: api()), 'shared-dark', dark: true);
    await capture(tester, TrashScreen(api: api()), 'trash');
    await capture(tester, TrashScreen(api: api()), 'trash-dark', dark: true);
  });

  testWidgets('render transfers, sync and settings', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await capture(tester, const TransfersScreen(), 'transfers');
    await capture(
      tester,
      const TransfersScreen(),
      'transfers-dark',
      dark: true,
    );
    final stamp = DateTime(2026, 12, 15, 10);
    UploadItem transfer(
      String id,
      String name,
      int size,
      int transferred,
      UploadState state, {
      String? error,
    }) =>
        UploadItem(
          id: id,
          localPath: '/tmp/$name',
          name: name,
          folder: 'Backup',
          size: size,
          transferred: transferred,
          state: state,
          error: error,
          attempts: state == UploadState.failed ? 2 : 0,
          temporarySource: false,
          createdAt: stamp,
          updatedAt: stamp,
        );
    UploadManager.forTesting(
      File('unused-upload-queue.jsonl'),
      bootstrap: true,
      store: _SeededUploadStore([
        transfer('1', 'Holiday video.mp4', 240000000, 96000000,
            UploadState.uploading),
        transfer('2', 'Studio photos.zip', 180000000, 0, UploadState.queued),
        transfer('3', 'Field notes.pdf', 2400000, 1200000, UploadState.paused),
        transfer(
          '4',
          'Raw archive.zip',
          320000000,
          64000000,
          UploadState.failed,
          error: 'Connection lost while uploading',
        ),
      ]),
    );
    await capture(
      tester,
      const TransfersScreen(),
      'transfers-active',
      asyncSettleMs: 80,
    );
    await capture(
      tester,
      const TransfersScreen(),
      'transfers-active-dark',
      dark: true,
      asyncSettleMs: 80,
    );
    UploadManager.forTesting(
      File('unused-upload-queue.jsonl'),
      bootstrap: true,
      store: _SeededUploadStore([
        transfer(
          '4',
          'Raw archive.zip',
          320000000,
          64000000,
          UploadState.failed,
          error: 'Connection lost while uploading',
        ),
      ]),
    );
    await capture(
      tester,
      const TransfersScreen(),
      'transfers-failed',
      asyncSettleMs: 80,
    );
    UploadManager.forTesting(
      File('unused-upload-queue.jsonl'),
      bootstrap: false,
      store: _SeededUploadStore(const []),
    );
    await capture(tester, SyncCenterScreen(api: api()), 'sync-center');
    await capture(
      tester,
      SyncCenterScreen(api: api()),
      'sync-center-lower',
      interact: (tester) async {
        await tester.drag(find.byType(ListView).first, const Offset(0, -420));
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
    await capture(
      tester,
      SyncCenterScreen(api: api()),
      'sync-center-dark',
      dark: true,
    );

    final controller = await updateController();
    final settings = SettingsScreen(
      session: session(),
      api: api(),
      updateController: controller,
      onLogout: () {},
      onOpenSync: () {},
      onOpenTransfers: () {},
      onOpenNotifications: () {},
    );
    await capture(tester, settings, 'settings');
    await capture(tester, settings, 'settings-dark', dark: true);
    await capture(
      tester,
      settings,
      'settings-lower',
      interact: (tester) async {
        await tester.drag(
          find.byType(SingleChildScrollView).first,
          const Offset(0, -520),
        );
        await tester.pump(const Duration(milliseconds: 300));
      },
    );
    await capture(
      tester,
      settings,
      'settings-desktop',
      size: const Size(1280, 800),
    );
    await capture(
      tester,
      SecurityScreen(session: session(), api: api()),
      'security',
    );
    await capture(
      tester,
      StorageCacheScreen(measureUsage: () async => fakeUsage()),
      'storage-cache',
    );
  });

  testWidgets('render notifications, admin and login', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await capture(tester, NotificationsScreen(api: api()), 'notifications');
    await capture(
      tester,
      NotificationsScreen(api: api()),
      'notifications-dark',
      dark: true,
    );
    await capture(tester, UsersScreen(api: api()), 'admin-users');
    await capture(tester, AuditLogScreen(api: api()), 'audit-log');
    await capture(
      tester,
      AuditLogScreen(api: api()),
      'audit-log-dark',
      dark: true,
    );
    await capture(
      tester,
      AuditLogScreen(api: api()),
      'audit-log-320',
      size: const Size(320, 720),
    );
    await capture(tester, LoginScreen(session: session()), 'login');
    await capture(
      tester,
      LoginScreen(session: session()),
      'login-dark',
      dark: true,
    );
    await capture(
      tester,
      LoginScreen(session: session()),
      'login-desktop',
      size: const Size(1280, 800),
    );
  });

  /// A screen whose only job is to open a modal sheet, so sheet bodies can be
  /// captured inside their real route instead of as bare widgets.
  Widget sheetHost(WidgetBuilder builder) => Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => showNexaFormSheet<void>(context, builder: builder),
            child: const Text('Open sheet'),
          ),
        ),
      );

  Api shareResultsApi({String failPath = ''}) => Api(
        session(),
        client: MockClient((request) async {
          if (request.method == 'POST' &&
              request.url.path.endsWith('/api/shares')) {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            final path = body['path'] as String? ?? '';
            if (failPath.isNotEmpty && path == failPath) {
              return http.Response(
                jsonEncode({'error': 'Storage quota exceeded for this share'}),
                500,
                headers: {'content-type': 'application/json'},
              );
            }
            final token = path.hashCode.toRadixString(16);
            return http.Response(
              jsonEncode({'id': 'share-$token', 'token': token}),
              200,
              headers: {'content-type': 'application/json'},
            );
          }
          return http.Response(
            '[]',
            200,
            headers: {'content-type': 'application/json'},
          );
        }),
      );

  testWidgets('render share sheet and insights', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final entries = [
      FileEntry.fromJson(files.first),
      FileEntry.fromJson(files[3]),
    ];
    await capture(
      tester,
      sheetHost((_) => FileShareSheet(api: api(), files: entries)),
      'share-sheet',
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      sheetHost(
        (_) => FileShareSheet(
          api: api(),
          files: [
            FileEntry.fromJson(files[10]),
            FileEntry.fromJson(files[11]),
          ],
        ),
      ),
      'share-sheet-folder',
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      sheetHost((_) => FileShareSheet(api: api(), files: entries)),
      'share-sheet-dark',
      dark: true,
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      sheetHost(
        (_) => FileShareSheet(
          api: shareResultsApi(),
          files: entries,
        ),
      ),
      'share-sheet-created',
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.ensureVisible(find.text('Create 2 links'));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.text('Create 2 links'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      sheetHost(
        (_) => FileShareSheet(
          api: shareResultsApi(failPath: 'Invoice March.pdf'),
          files: [
            FileEntry.fromJson(files.first),
            FileEntry.fromJson(files[2]),
            FileEntry.fromJson(files[3]),
          ],
        ),
      ),
      'share-sheet-partial',
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 500));
        await tester.ensureVisible(find.text('Create 3 links'));
        await tester.pump(const Duration(milliseconds: 200));
        await tester.tap(find.text('Create 3 links'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
        tester, StorageInsightsScreen(api: api()), 'storage-insights');
  });

  testWidgets('render a modal sheet on desktop', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await capture(
      tester,
      Builder(
        builder: (context) => Center(
          child: TextButton(
            onPressed: () => showNexaSheet<void>(
              context,
              builder: (_) => const NexaSheetBody(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NexaSheetHeader(title: 'Project brief.pdf'),
                    NexaListTile(
                      icon: Icons.share_outlined,
                      title: 'Share',
                      subtitle: 'Create a link or invite a person',
                    ),
                    NexaListTile(
                      icon: Icons.info_outline_rounded,
                      title: 'Properties',
                      subtitle: 'Size, type and modified date',
                    ),
                    NexaListTile(
                      icon: Icons.delete_outline_rounded,
                      title: 'Move to trash',
                      subtitle: 'You can restore it for 30 days',
                    ),
                  ],
                ),
              ),
            ),
            child: const Text('Open sheet'),
          ),
        ),
      ),
      'sheet-desktop',
      size: const Size(1280, 800),
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
  });

  testWidgets('render file menus and dialogs', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-more-menu',
      interact: (tester) async {
        await tester.tap(find.byTooltip('More actions'));
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-more-menu-desktop',
      size: const Size(1280, 800),
      interact: (tester) async {
        await tester.tap(find.byTooltip('More actions'));
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'new-folder-dialog',
      interact: (tester) async {
        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('New folder'));
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'sort-filter-sheet',
      interact: (tester) async {
        await tester.tap(find.byTooltip('More actions'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Sort & filter…'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'file-actions-sheet',
      interact: (tester) async {
        await tester.tap(find.byTooltip('More options').first);
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'file-actions-sheet-dark',
      dark: true,
      interact: (tester) async {
        await tester.tap(find.byTooltip('More options').first);
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    final entry = FileEntry.fromJson(files.first);
    await capture(
      tester,
      sheetHost(
        (_) => FilePropertiesSheet(entry: entry, api: api()),
      ),
      'properties-sheet',
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      sheetHost((_) => FileDetailsSheet(file: entry, api: api())),
      'details-sheet',
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      sheetHost((_) => FileShareSheet(api: api(), files: [entry])),
      'share-sheet-desktop',
      size: const Size(1280, 800),
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
  });

  testWidgets('render trash confirmation', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await capture(
      tester,
      TrashScreen(api: api()),
      'trash-confirm',
      interact: (tester) async {
        await tester.tap(find.text('Empty'));
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
  });

  testWidgets('render update center, shared browse and folder picker',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final controller = await updateController();
    await capture(
      tester,
      UpdateCenterScreen(controller: controller),
      'update-center',
    );
    controller.status = UpdateStatus.updateAvailable;
    controller.manifest = UpdateManifest.fromJson(const {
      'version': '1.4.0',
      'tag': 'v1.4.0',
      'releaseDate': '2026-12-10T12:00:00Z',
      'prerelease': false,
      'minimumSupportedVersion': '1.0.0',
      'releaseNotes': {
        'New features': ['Faster background sync'],
        'Fixes': ['Uploads retry automatically when the network drops'],
      },
      'artifacts': {
        'linux': {
          'x64': {
            'appimage': {
              'url': 'https://example.com/releases/nexadrive_1.4.0.appimage',
              'sha256':
                  'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
              'size': 52428800,
            },
          },
        },
      },
    });
    controller.selectedArtifact =
        controller.manifest?.artifacts['linux']?['x64']?['appimage'];
    controller.preferences.lastCheckAt = DateTime.utc(2026, 12, 15, 10);
    await capture(
      tester,
      UpdateCenterScreen(controller: controller),
      'update-center-available',
    );
    await capture(
      tester,
      UpdateCenterScreen(controller: controller),
      'update-center-available-dark',
      dark: true,
    );
    controller.status = UpdateStatus.offline;
    await capture(
      tester,
      UpdateCenterScreen(controller: controller),
      'update-center-offline',
    );
    final narrowController = await updateController();
    await capture(
      tester,
      UpdateCenterScreen(controller: narrowController),
      'update-center-320',
      size: const Size(320, 720),
    );
    await capture(
      tester,
      SharedBrowseScreen(
        api: api(),
        shareId: 's3',
        path: 'Shared album/2026',
        title: 'Shared album',
        initialItems: files.take(4).toList(),
      ),
      'shared-browse',
    );
    await capture(
      tester,
      sheetHost(
        (_) => FolderPickerBody(
          api: api(),
          title: 'Move to',
          initialPath: '',
        ),
      ),
      'folder-picker',
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      sheetHost(
        (_) => FolderPickerBody(
          api: api(),
          title: 'Move to',
          initialPath: '',
        ),
      ),
      'folder-picker-desktop',
      size: const Size(1280, 800),
      interact: (tester) async {
        await tester.tap(find.text('Open sheet'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
  });

  testWidgets('render dark files grid and extra dark screens', (tester) async {
    SharedPreferences.setMockInitialValues(
      {'nexadrive.files.grid': true, 'nexadrive.files.grid_columns': 3},
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-grid-dark',
      dark: true,
    );
    await capture(
      tester,
      StorageCacheScreen(measureUsage: () async => fakeUsage()),
      'storage-cache-dark',
      dark: true,
    );
    await capture(
      tester,
      SecurityScreen(session: session(), api: api()),
      'security-dark',
      dark: true,
    );
    await capture(
      tester,
      UsersScreen(api: api()),
      'admin-users-dark',
      dark: true,
    );
  });

  testWidgets('render navigation chrome', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await capture(
      tester,
      Builder(
        builder: (context) => Row(
          children: [
            SideNavigation(
              index: 1,
              onSelected: (_) {},
              onSync: () {},
              onTransfers: () {},
              onNotifications: () {},
              accountName: 'Grace Hopper',
              accountDetail: 'example.test',
            ),
            Expanded(
              child: ColoredBox(
                color: Theme.of(context).colorScheme.surface,
              ),
            ),
          ],
        ),
      ),
      'navigation-desktop',
      size: const Size(1280, 800),
    );
    await capture(
      tester,
      Builder(
        builder: (context) => Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: Theme.of(context).colorScheme.surface),
            Positioned(
              left: 20,
              right: 20,
              bottom: 24,
              child: NexaBottomNav(
                currentIndex: 1,
                onTap: (_) {},
                items: NexaBottomNavItems.primary,
              ),
            ),
          ],
        ),
      ),
      'navigation-phone',
    );
  });

  testWidgets('render scan pages and editor', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final scanBytes =
        photoFixtures.isNotEmpty ? photoFixtures.values.first : photoBytes;
    List<ScanPage> pages() => [
          for (var i = 1; i <= 3; i++) ScanPage(original: scanBytes, number: i),
        ];
    await capture(
      tester,
      ScanPagesScreen(api: api(), folder: 'Scans', pages: pages()),
      'scan-pages',
    );
    await capture(
      tester,
      ScanEditScreen(page: pages().first, totalPages: 3),
      'scan-edit',
      size: const Size(1280, 800),
    );
    await capture(
      tester,
      ScanEditScreen(page: pages().first, totalPages: 3),
      'scan-edit-phone',
    );
  });

  testWidgets('render scanner camera, captured pages and denied state',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final scanBytes =
        photoFixtures.isNotEmpty ? photoFixtures.values.first : photoBytes;
    Widget camera() => ScannerScreen(
          api: api(),
          cameraLoader: () async => _FakeCameraController(scanBytes),
          previewBuilder: (_, __) => Image.memory(scanBytes, fit: BoxFit.cover),
        );
    await capture(tester, camera(), 'scanner-camera');
    await capture(
      tester,
      camera(),
      'scanner-camera-320',
      size: const Size(320, 720),
    );
    await capture(
      tester,
      camera(),
      'scanner-camera-pages',
      interact: (tester) async {
        await tester.tap(find.byIcon(Icons.camera_alt_rounded));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
    await capture(
      tester,
      ScannerScreen(
        api: api(),
        cameraLoader: () async => throw CameraException(
          'cameraPermission',
          'Camera permission was denied. Allow camera access to scan pages.',
        ),
      ),
      'scanner-camera-denied',
      asyncSettleMs: 80,
    );
  });

  testWidgets('render narrow phone and tablet layouts', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await capture(
      tester,
      HomeScreen(session: session(), api: api(), onNavigate: (_) {}),
      'home-narrow',
      size: const Size(360, 800),
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-narrow',
      size: const Size(360, 800),
    );
    await capture(
      tester,
      LoginScreen(session: session()),
      'login-landscape',
      size: const Size(844, 390),
    );
    await capture(
      tester,
      HomeScreen(session: session(), api: api(), onNavigate: (_) {}),
      'home-tablet',
      size: const Size(768, 1024),
    );
    await capture(
      tester,
      PhotosScreen(api: api(), session: session()),
      'photos-tablet',
      size: const Size(768, 1024),
    );
    await capture(
      tester,
      SettingsScreen(
        session: session(),
        api: api(),
        updateController: await updateController(),
        onLogout: () {},
        onOpenSync: () {},
        onOpenTransfers: () {},
        onOpenNotifications: () {},
      ),
      'settings-tablet',
      size: const Size(768, 1024),
    );
    await capture(
      tester,
      SettingsScreen(
        session: session(),
        api: api(),
        updateController: await updateController(),
        onLogout: () {},
        onOpenSync: () {},
        onOpenTransfers: () {},
        onOpenNotifications: () {},
      ),
      'settings-large-text',
      textScale: 1.3,
    );
    await capture(
      tester,
      NexaBottomNav(
        currentIndex: 2,
        onTap: (_) {},
        items: NexaBottomNavItems.primary,
      ),
      'navigation-large-text',
      textScale: 1.8,
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-large-text',
      textScale: 1.3,
    );
  });

  testWidgets('render 320 dp phones and high contrast screens', (tester) async {
    SharedPreferences.setMockInitialValues({});
    const narrow = Size(320, 720);
    await capture(
      tester,
      HomeScreen(session: session(), api: api(), onNavigate: (_) {}),
      'home-320',
      size: narrow,
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-320',
      size: narrow,
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-selection-320',
      size: narrow,
      interact: (tester) async {
        await tester.longPress(find.byType(NexaFileTile).at(1));
        await tester.pump(const Duration(milliseconds: 400));
      },
    );
    await capture(
      tester,
      TrashScreen(api: api()),
      'trash-320',
      size: narrow,
    );
    await capture(
      tester,
      const TransfersScreen(),
      'transfers-320',
      size: narrow,
    );
    await capture(
      tester,
      SyncCenterScreen(api: api()),
      'sync-center-320',
      size: narrow,
    );
    await capture(
      tester,
      SettingsScreen(
        session: session(),
        api: api(),
        updateController: await updateController(),
        onLogout: () {},
        onOpenSync: () {},
        onOpenTransfers: () {},
        onOpenNotifications: () {},
      ),
      'settings-320',
      size: narrow,
    );
    await capture(
      tester,
      LoginScreen(session: session()),
      'login-320',
      size: narrow,
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-high-contrast',
      highContrast: true,
    );
    await capture(
      tester,
      SettingsScreen(
        session: session(),
        api: api(),
        updateController: await updateController(),
        onLogout: () {},
        onOpenSync: () {},
        onOpenTransfers: () {},
        onOpenNotifications: () {},
      ),
      'settings-high-contrast',
      highContrast: true,
    );
  });
  testWidgets('render audio player', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final queue = [
      FileEntry.fromJson({
        'name': 'Midnight Drive - Solar Grove.mp3',
        'path': 'Music/Night Mix/Midnight Drive - Solar Grove.mp3',
        'type': 'file',
        'size': 5242880,
        'modified_at': '2026-12-10T21:00:00Z',
      }),
      FileEntry.fromJson({
        'name': 'Amber Room - Fern & Field.mp3',
        'path': 'Music/Night Mix/Amber Room - Fern & Field.mp3',
        'type': 'file',
        'size': 4194304,
        'modified_at': '2026-12-09T20:00:00Z',
      }),
      FileEntry.fromJson({
        'name': 'Paper Lanterns.mp3',
        'path': 'Music/Night Mix/Paper Lanterns.mp3',
        'type': 'file',
        'size': 3670016,
        'modified_at': '2026-12-08T19:00:00Z',
      }),
    ];

    Widget view({
      bool playing = true,
      bool preparing = false,
      String? error,
      Duration position = const Duration(minutes: 1, seconds: 42),
      Duration duration = const Duration(minutes: 4, seconds: 5),
    }) =>
        AudioPlayerView(
          entry: queue.first,
          queue: queue,
          index: 0,
          preparing: preparing,
          error: error,
          playing: playing,
          position: position,
          duration: duration,
          speed: 1.0,
          speeds: const [0.5, 0.75, 1.0, 1.25, 1.5, 2.0],
          onBack: () {},
          onRetry: () {},
          onTogglePlay: () async {},
          onPrevious: null,
          onNext: () {},
          onSave: () {},
          onSpeedSelected: (_) {},
          onOpenTrack: (_) {},
          onSeekStart: (_) {},
          onSeek: (_) {},
          onSeekEnd: (_) {},
        );

    await capture(tester, view(), 'audio-player-playing', dark: true);
    await capture(
      tester,
      view(
        playing: false,
        position: const Duration(seconds: 48),
      ),
      'audio-player-paused',
      dark: true,
    );
    await capture(
      tester,
      view(),
      'audio-player-desktop',
      size: const Size(1280, 800),
      dark: true,
    );
    await capture(
      tester,
      view(),
      'audio-player-320',
      size: const Size(320, 720),
      dark: true,
    );
    await capture(tester, view(), 'audio-player-light');
    await capture(
      tester,
      view(playing: false, position: const Duration(seconds: 48)),
      'audio-player-light-paused',
    );
    await capture(
      tester,
      view(),
      'audio-player-360',
      size: const Size(360, 800),
    );
    await capture(
      tester,
      view(),
      'audio-player-large-text',
      textScale: 1.6,
      dark: true,
    );
    await capture(
      tester,
      view(),
      'audio-player-queue-sheet',
      interact: (tester) async {
        await tester.tap(find.textContaining('View all'));
        await tester.pump(const Duration(milliseconds: 500));
      },
    );
    await capture(
      tester,
      view(preparing: true, playing: false),
      'audio-player-loading',
      dark: true,
    );
    await capture(
      tester,
      view(
        playing: false,
        error: 'This track is no longer on the server.',
      ),
      'audio-player-error',
      dark: true,
    );
  });

  testWidgets('render video transport and error', (tester) async {
    SharedPreferences.setMockInitialValues({});
    Widget transport({
      bool playing = true,
      bool visible = true,
      bool fullscreen = false,
      bool muted = false,
      Size size = const Size(390, 844),
    }) =>
        Stack(
          children: [
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: const [
                      Color(0xFF163A3A),
                      Color(0xFF0D1F1C),
                      Color(0xFF07100B),
                    ],
                  ),
                ),
              ),
            ),
            NexaVideoTopBar(
              title: 'Launch reel.mp4',
              subtitle: '1 Dec 2026 · 10:00',
              visible: visible,
              onBack: () {},
              trailing: Material(
                color: AppColors.scrim,
                shape: const CircleBorder(),
                clipBehavior: Clip.antiAlias,
                child: const SizedBox(
                  width: AppDimens.touchTarget,
                  height: AppDimens.touchTarget,
                  child: Icon(
                    Icons.more_vert_rounded,
                    color: Colors.white,
                    size: AppDimens.iconMedium,
                  ),
                ),
              ),
            ),
            Center(
              child: NexaVideoCenterPlay(
                visible: !playing,
                playing: false,
                onTap: () {},
              ),
            ),
            NexaVideoTransport(
              position: const Duration(minutes: 1, seconds: 24),
              duration: const Duration(minutes: 3, seconds: 48),
              buffered: const Duration(minutes: 2, seconds: 10),
              playing: playing,
              muted: muted,
              fullscreen: fullscreen,
              visible: visible,
              speed: 1.0,
              onTogglePlay: () {},
              onSeekBy: (_) {},
              onSeek: (_) {},
              onSeekStart: () {},
              onSeekEnd: () {},
              onToggleMute: () {},
              onToggleFullscreen: () {},
              onSpeed: () {},
            ),
          ],
        );

    await capture(tester, transport(), 'video-portrait', dark: true);
    await capture(
      tester,
      transport(playing: false, muted: true),
      'video-portrait-paused',
      dark: true,
    );
    await capture(
      tester,
      transport(),
      'video-landscape',
      size: const Size(844, 390),
      dark: true,
    );
    await capture(
      tester,
      transport(fullscreen: true),
      'video-desktop',
      size: const Size(1280, 800),
      dark: true,
    );
    await capture(
      tester,
      transport(playing: false),
      'video-controls-paused',
      dark: true,
    );
    final clip = FileEntry.fromJson({
      'name': 'Launch reel.mp4',
      'path': 'Launch reel.mp4',
      'type': 'file',
      'size': 24000000,
      'modified_at': '2026-12-01T10:00:00Z',
    });
    await capture(
      tester,
      VideoPlayerScreen(file: clip, api: api()),
      'video-player',
      dark: true,
    );
  });

  testWidgets('render pdf and text viewers', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final pdf = FileEntry.fromJson({
      'name': 'Project brief.pdf',
      'path': 'Project brief.pdf',
      'type': 'file',
      'size': 1048576,
      'modified_at': '2026-12-01T10:00:00Z',
    });
    await capture(
      tester,
      PdfViewerScreen(file: pdf, api: api()),
      'pdf-viewer',
    );
    await capture(
      tester,
      PdfViewerScreen(file: pdf, api: api()),
      'pdf-viewer-dark',
      dark: true,
    );
    await capture(
      tester,
      PdfViewerScreen(file: pdf, api: api()),
      'pdf-viewer-320',
      size: const Size(320, 720),
    );

    const sample = '''# Team meeting notes

- Review the Q4 roadmap
- Assign the launch checklist
- Confirm the backup schedule

## Decisions

The backup window moves to 02:00 local time. Owners were asked to confirm the
new export checklist before Friday so the launch review has final numbers.

## Notes

1. Keep the backup log beside the device for one week.
2. Check that the backup finishes before the morning stand-up.
3. Ask the owner to confirm the restore date.
4. Record the backup result in the shared sheet.

## Follow-up

The next review is on Friday at 15:00. Bring the backup report and the launch
checklist so the group can close the open items together.
''';
    final notes = FileEntry.fromJson({
      'name': 'notes.md',
      'path': 'notes.md',
      'type': 'file',
      'size': 320,
      'modified_at': '2026-12-01T10:00:00Z',
    });
    await capture(
      tester,
      TextViewerView(file: notes, text: sample, error: null, onRetry: () {}),
      'text-viewer',
    );
    await capture(
      tester,
      TextViewerView(file: notes, text: sample, error: null, onRetry: () {}),
      'text-viewer-dark',
      dark: true,
    );
    await capture(
      tester,
      TextViewerView(file: notes, text: sample, error: null, onRetry: () {}),
      'text-viewer-search',
      interact: (tester) async {
        await tester.tap(find.byTooltip('Search in file'));
        await tester.pump(const Duration(milliseconds: 400));
        await tester.enterText(find.byType(TextField).first, 'backup');
        await tester.pump(const Duration(milliseconds: 500));
        await tester.tap(find.byTooltip('Next match'));
        await tester.pump(const Duration(milliseconds: 600));
      },
    );
    await capture(
      tester,
      TextViewerView(file: notes, text: sample, error: null, onRetry: () {}),
      'text-viewer-320',
      size: const Size(320, 720),
    );
    await capture(
      tester,
      TextViewerView(file: notes, text: sample, error: null, onRetry: () {}),
      'text-viewer-large-text',
      textScale: 1.5,
    );
    await capture(
      tester,
      TextViewerView(
        file: notes,
        text: null,
        error: 'This file is larger than the 8 MB in-app text preview limit.',
        onRetry: () {},
      ),
      'text-viewer-error',
    );

    const rich = '''# Field guide

Intro with **bold**, *italic*, `inline code` and a [link](https://example.com/docs).

> A quoted note that wraps across lines and stays readable.

## Checklist

- Top item
  - Nested bullet with ~~old~~ text
  - Second nested item
    1. Nested ordered one
    2. Nested ordered two
- Another top item

1. First step
2. Second step

- [x] Done task
- [ ] Open task

### Code sample

```dart
final link = 'https://example.com/docs';
```

| File | State |
| --- | --- |
| notes.md | Ready |
| empty.md | Missing |

---

Long token: supercalifragilisticexpialidocioussupercalifragilisticexpialidocioussupercalifragilisticexpialidocious

Malformed: **unclosed and [broken](https://example.com
''';
    final guide = FileEntry.fromJson({
      'name': 'field-guide.md',
      'path': 'Docs/field-guide.md',
      'type': 'file',
      'size': 2048,
      'modified_at': '2026-12-01T10:00:00Z',
    });
    await capture(
      tester,
      TextViewerView(file: guide, text: rich, error: null, onRetry: () {}),
      'text-viewer-markdown-rich',
      size: const Size(390, 1100),
    );
    await capture(
      tester,
      TextViewerView(file: guide, text: rich, error: null, onRetry: () {}),
      'text-viewer-markdown-large-text',
      size: const Size(390, 1100),
      textScale: 1.4,
    );
    await capture(
      tester,
      TextViewerView(file: guide, text: rich, error: null, onRetry: () {}),
      'text-viewer-markdown-dark',
      size: const Size(390, 1100),
      dark: true,
    );
    await capture(
      tester,
      TextViewerView(file: guide, text: rich, error: null, onRetry: () {}),
      'text-viewer-markdown-narrow',
      size: const Size(320, 1100),
    );
    await capture(
      tester,
      TextViewerView(
        file: guide,
        text: '> A quoted note that wraps across lines and stays readable.\n\n'
            'A normal paragraph stays plain, without a card.\n',
        error: null,
        onRetry: () {},
      ),
      'text-viewer-markdown-quote',
      size: const Size(390, 520),
    );
    await capture(
      tester,
      TextViewerView(
        file: guide,
        text: '```dart\nfinal link = \'https://example.com/docs\';\n'
            'final title = \'NexaDrive field guide\';\n```\n',
        error: null,
        onRetry: () {},
      ),
      'text-viewer-markdown-code',
      size: const Size(390, 520),
    );
    await capture(
      tester,
      TextViewerView(
        file: guide,
        text: '| File | State | Owner |\n| --- | --- | --- |\n'
            '| notes.md | Ready | Grace |\n'
            '| empty.md | Missing | Ada |\n',
        error: null,
        onRetry: () {},
      ),
      'text-viewer-markdown-table',
      size: const Size(390, 520),
    );
    await capture(
      tester,
      TextViewerView(
        file: guide,
        text: '- Top item\n  - Nested bullet\n  - Second nested item\n'
            '    1. Nested ordered one\n    2. Nested ordered two\n'
            '- Another top item\n',
        error: null,
        onRetry: () {},
      ),
      'text-viewer-markdown-nested-lists',
      size: const Size(390, 620),
    );
    final source = FileEntry.fromJson({
      'name': 'main.dart',
      'path': 'src/main.dart',
      'type': 'file',
      'size': 512,
      'modified_at': '2026-12-01T10:00:00Z',
    });
    await capture(
      tester,
      TextViewerView(
        file: source,
        text:
            '// Raw source stays monospace.\n# Not a heading\nvoid main() {}\n',
        error: null,
        onRetry: () {},
      ),
      'text-viewer-source',
    );
  });
}

/// API whose thumbnail request never resolves, so the photo viewer stays on
/// its loading state for the capture.
class _PendingImageApi extends Api {
  _PendingImageApi(super.session);

  @override
  Future<Uint8List> thumbnail(String path, {int max = 512}) =>
      Completer<Uint8List>().future;
}

/// Test store that boots the upload queue with a fixed set of transfers.
class _SeededUploadStore extends UploadStore {
  _SeededUploadStore(this.seed) : super(File('unused-upload-queue.jsonl'));

  final List<UploadItem> seed;

  @override
  Future<List<UploadItem>> load() async => seed;

  @override
  Future<void> append(UploadItem item) async {}

  @override
  Future<void> appendAll(List<UploadItem> items) async {}

  @override
  Future<void> remove(String id) async {}

  @override
  Future<void> clear() async {}

  @override
  Future<void> compact([List<UploadItem>? items]) async {}

  @override
  Future<void> dispose() async {}
}

class _FakeCameraController extends CameraController {
  _FakeCameraController(this.bytes)
      : super(
          const CameraDescription(
            name: 'test-back',
            lensDirection: CameraLensDirection.back,
            sensorOrientation: 90,
          ),
          ResolutionPreset.high,
          enableAudio: false,
        );

  final Uint8List bytes;

  @override
  Future<void> initialize() async {
    value = value.copyWith(
      isInitialized: true,
      previewSize: const Size(900, 1200),
    );
  }

  @override
  Future<void> setFlashMode(FlashMode mode) async {
    value = value.copyWith(flashMode: mode);
  }

  @override
  Future<XFile> takePicture() async =>
      XFile.fromData(bytes, name: 'scan-page.jpg', mimeType: 'image/jpeg');
}
