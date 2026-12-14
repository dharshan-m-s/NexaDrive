import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexadrive/core/design/app_theme.dart';
import 'package:nexadrive/services/api.dart';
import 'package:nexadrive/services/session.dart';
import 'package:nexadrive/ui/screens/files/files_screen.dart';
import 'package:nexadrive/ui/screens/home/home_screen.dart';
import 'package:nexadrive/ui/screens/notifications/notifications_screen.dart';
import 'package:nexadrive/ui/screens/photos/photos_screen.dart';
import 'package:nexadrive/ui/screens/search/search_screen.dart';
import 'package:nexadrive/ui/screens/trash/trash_screen.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Renders real screens to PNG files under `screenshots/`.
///
/// This is a manual review aid, not an assertion suite: there is no golden
/// comparison. It is skipped unless `CAPTURE_UI=1` so `flutter test` stays
/// deterministic and fast.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final enabled = Platform.environment['CAPTURE_UI'] == '1';

  Session session() {
    final s = Session();
    s.serverUrl = 'https://example.test';
    s.token = 'token';
    s.username = 'admin';
    s.displayName = 'Grace Hopper';
    s.role = 'admin';
    return s;
  }

  final files = <Map<String, dynamic>>[
    for (final name in [
      'Project brief.pdf',
      'Team offsite.jpg',
      'Invoice March.pdf',
      'notes.md',
      'backup.zip',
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
              'categories': <Object>[],
              'largest': <Object>[],
            };
          } else if (path.endsWith('/api/photos')) {
            body = files.where((f) => f['type'] == 'file').toList();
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
            body = files.where((f) => f['type'] == 'file').toList();
          } else if (path.endsWith('/api/files/thumbnail')) {
            return http.Response('', 404);
          } else if (path.endsWith('/api/shares') ||
              path.endsWith('/api/shared')) {
            body = <Object>[];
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
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final key = GlobalKey();
    await tester.pumpWidget(
      RepaintBoundary(
        key: key,
        child: MediaQuery(
          data: MediaQueryData(
            size: size,
            platformBrightness: dark ? Brightness.dark : Brightness.light,
          ),
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: dark ? AppTheme.dark() : AppTheme.light(),
            home: Scaffold(body: child),
          ),
        ),
      ),
    );
    for (var i = 0; i < 8; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    // `matchesGoldenFile` writes the PNG with --update-goldens and is the
    // only image capture path that is reliable inside the test binding.
    await expectLater(
      find.byKey(key),
      matchesGoldenFile('captures/$name.png'),
    );
  }

  testWidgets('capture redesigned screens', (tester) async {
    if (!enabled) return;
    SharedPreferences.setMockInitialValues({});

    await capture(
      tester,
      HomeScreen(session: session(), api: api(), onNavigate: (_) {}),
      'home-light',
    );
    await capture(
      tester,
      HomeScreen(session: session(), api: api(), onNavigate: (_) {}),
      'home-dark',
      dark: true,
    );
    await capture(
      tester,
      HomeScreen(session: session(), api: api(), onNavigate: (_) {}),
      'home-desktop',
      size: const Size(1280, 800),
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-light',
    );
    await capture(
      tester,
      FilesScreen(api: api()),
      'files-desktop',
      size: const Size(1280, 800),
    );
    await capture(
      tester,
      PhotosScreen(api: api(), session: session()),
      'photos-light',
    );
    await capture(
      tester,
      NotificationsScreen(api: api()),
      'notifications-light',
    );
    await capture(
      tester,
      TrashScreen(api: api()),
      'trash-light',
    );
    await capture(
      tester,
      SearchScreen(api: api(), initialQuery: 'invoice'),
      'search-light',
    );
  });
}
