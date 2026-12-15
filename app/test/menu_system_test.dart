import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:nexadrive/core/design/app_theme.dart';
import 'package:nexadrive/core/models/file_entry.dart';
import 'package:nexadrive/services/api.dart';
import 'package:nexadrive/services/session.dart';
import 'package:nexadrive/ui/screens/files/files_screen.dart';
import 'package:nexadrive/ui/widgets/nexa_components.dart';
import 'package:shared_preferences/shared_preferences.dart';

Session _session() => Session()
  ..serverUrl = 'https://example.test'
  ..token = 'token'
  ..username = 'admin'
  ..displayName = 'Grace Hopper'
  ..role = 'admin';

Future<void> _setSize(WidgetTester tester, Size size) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Widget _menuHost(Widget button) => MaterialApp(
      theme: AppTheme.light(),
      home: Scaffold(body: Stack(children: [button])),
    );

List<List<NexaMenuEntry<String>>> _groups(int count) => [
      [
        for (var i = 0; i < count; i++)
          NexaMenuEntry(
            value: 'entry-$i',
            icon: Icons.circle_outlined,
            label: 'Entry $i',
          ),
      ],
    ];

Api _listingApi({List<Map<String, dynamic>>? items}) => Api(
      _session(),
      client: MockClient((request) async {
        if (request.url.path.endsWith('/api/files/thumbnail')) {
          final requested = request.url.queryParameters['path'] ?? '';
          final file = File('test/fixtures/photos/Team offsite.jpg');
          if (file.existsSync() &&
              (requested.endsWith('.jpg') || requested.endsWith('.mp4'))) {
            return http.Response.bytes(
              file.readAsBytesSync(),
              200,
              headers: {'content-type': 'image/jpeg'},
            );
          }
          return http.Response('', 404);
        }
        return http.Response(
          jsonEncode(
            items ??
                [
                  {
                    'name': 'Contracts',
                    'path': 'Contracts',
                    'type': 'folder',
                    'modified_at': '2026-12-03T10:00:00Z',
                  },
                ],
          ),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

void main() {
  testWidgets('desktop menu at the bottom-right stays inside the window',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    String? selected;
    await tester.pumpWidget(
      _menuHost(
        Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: NexaActionMenuButton<String>(
              buttonKey: const Key('menu-button'),
              tooltip: 'Menu',
              sheetTitle: 'Menu',
              groups: _groups(8),
              onSelected: (value) => selected = value,
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();

    expect(find.text('Entry 0'), findsOneWidget);
    for (final label in ['Entry 0', 'Entry 7']) {
      final rect = tester.getRect(find.text(label));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.top, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(1280));
      expect(rect.bottom, lessThanOrEqualTo(800));
    }
    expect(selected, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop menu at the left edge stays inside the window',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      _menuHost(
        Align(
          alignment: Alignment.topLeft,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: NexaActionMenuButton<String>(
              buttonKey: const Key('menu-button'),
              tooltip: 'Menu',
              sheetTitle: 'Menu',
              groups: _groups(4),
              onSelected: (_) {},
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();
    for (final label in ['Entry 0', 'Entry 3']) {
      final rect = tester.getRect(find.text(label));
      expect(rect.left, greaterThanOrEqualTo(0));
      expect(rect.right, lessThanOrEqualTo(1280));
      expect(rect.bottom, lessThanOrEqualTo(800));
    }
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop menu dismisses on scrim tap and Escape', (tester) async {
    await _setSize(tester, const Size(1280, 800));
    String? selected;
    await tester.pumpWidget(
      _menuHost(
        Align(
          alignment: Alignment.topRight,
          child: NexaActionMenuButton<String>(
            buttonKey: const Key('menu-button'),
            tooltip: 'Menu',
            sheetTitle: 'Menu',
            groups: _groups(3),
            onSelected: (value) => selected = value,
          ),
        ),
      ),
    );

    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();
    expect(find.text('Entry 0'), findsOneWidget);
    await tester.tapAt(const Offset(8, 300));
    await tester.pumpAndSettle();
    expect(find.text('Entry 0'), findsNothing);
    expect(selected, isNull);

    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();
    expect(find.text('Entry 0'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Entry 0'), findsNothing);
    expect(selected, isNull);
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop menu keyboard selection invokes the chosen callback',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    String? selected;
    await tester.pumpWidget(
      _menuHost(
        Align(
          alignment: Alignment.topLeft,
          child: NexaActionMenuButton<String>(
            buttonKey: const Key('menu-button'),
            tooltip: 'Menu',
            sheetTitle: 'Menu',
            groups: _groups(3),
            onSelected: (value) => selected = value,
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(selected, isNotNull);
    expect(find.text('Entry 0'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile action sheet is capped and scrolls when content is tall',
      (tester) async {
    await _setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: NexaActionMenuButton<String>(
            buttonKey: const Key('menu-button'),
            tooltip: 'Menu',
            sheetTitle: 'Files',
            sheetSubtitle: 'Folder actions',
            groups: _groups(10),
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();

    final sheet = tester.getRect(find.byType(NexaSheetBody));
    expect(sheet.height, lessThanOrEqualTo(844 * 0.72 + 1));
    expect(sheet.height, lessThan(844));
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(find.byType(SingleChildScrollView), findsWidgets);
    final actions = tester.widgetList<NexaSheetAction>(
      find.byType(NexaSheetAction),
    );
    expect(actions, isNotEmpty);
    expect(actions.every((action) => action.title.isNotEmpty), isTrue);

    await tester.drag(
      find.byType(SingleChildScrollView).last,
      const Offset(0, -400),
    );
    await tester.pumpAndSettle();
    expect(find.text('Entry 9'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('mobile action sheet survives a very short window',
      (tester) async {
    await _setSize(tester, const Size(320, 480));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: NexaActionMenuButton<String>(
            buttonKey: const Key('menu-button'),
            tooltip: 'Menu',
            sheetTitle: 'Files',
            groups: _groups(8),
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();
    final sheet = tester.getRect(find.byType(NexaSheetBody));
    expect(sheet.height, lessThanOrEqualTo(480 * 0.72 + 1));
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long menu labels truncate safely on desktop and phone',
      (tester) async {
    const longLabel =
        'A very long action label that should never push the menu past the window edge';
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      _menuHost(
        Align(
          alignment: Alignment.topLeft,
          child: NexaActionMenuButton<String>(
            buttonKey: const Key('menu-button'),
            tooltip: 'Menu',
            sheetTitle: 'Menu',
            groups: [
              [
                const NexaMenuEntry(
                  value: 'long',
                  icon: Icons.label_outline_rounded,
                  label: longLabel,
                ),
              ],
            ],
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();
    final label = tester.widget<Text>(find.text(longLabel));
    expect(label.maxLines, 1);
    expect(label.overflow, TextOverflow.ellipsis);
    final rect = tester.getRect(find.byType(NexaMenuLabel));
    expect(rect.right, lessThanOrEqualTo(1280));
    expect(rect.width, lessThanOrEqualTo(320));
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await _setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: NexaActionMenuButton<String>(
            buttonKey: const Key('menu-button'),
            tooltip: 'Menu',
            sheetTitle: longLabel,
            groups: [
              [
                const NexaMenuEntry(
                  value: 'long',
                  icon: Icons.label_outline_rounded,
                  label: longLabel,
                ),
              ],
            ],
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();
    expect(find.text(longLabel), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('destructive menu entry keeps its distinct treatment',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      _menuHost(
        Align(
          alignment: Alignment.topLeft,
          child: NexaActionMenuButton<String>(
            buttonKey: const Key('menu-button'),
            tooltip: 'Menu',
            sheetTitle: 'Menu',
            groups: [
              const [
                NexaMenuEntry(
                  value: 'delete',
                  icon: Icons.delete_outline_rounded,
                  label: 'Delete item',
                  destructive: true,
                ),
              ],
            ],
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();
    final label = tester.widget<NexaMenuLabel>(find.byType(NexaMenuLabel));
    expect(label.destructive, isTrue);
    final icon = tester.widget<Icon>(find.byIcon(Icons.delete_outline_rounded));
    expect(icon.color, AppTheme.light().colorScheme.error);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();

    await _setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: NexaActionMenuButton<String>(
            buttonKey: const Key('menu-button'),
            tooltip: 'Menu',
            sheetTitle: 'Menu',
            groups: [
              const [
                NexaMenuEntry(
                  value: 'delete',
                  icon: Icons.delete_outline_rounded,
                  label: 'Delete item',
                  destructive: true,
                ),
              ],
            ],
            onSelected: (_) {},
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('menu-button')));
    await tester.pumpAndSettle();
    final action = tester.widget<NexaSheetAction>(
      find.byWidgetPredicate((widget) =>
          widget is NexaSheetAction && widget.title == 'Delete item'),
    );
    expect(action.destructive, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('image thumbnails get no IMG badge; video keeps a play badge',
      (tester) async {
    final bytes =
        File('test/fixtures/photos/Team offsite.jpg').readAsBytesSync();
    final image = FileEntry.fromJson({
      'name': 'Team offsite.jpg',
      'path': 'Team offsite.jpg',
      'type': 'file',
      'size': bytes.length,
      'modified_at': '2026-12-01T10:00:00Z',
    });
    final video = FileEntry.fromJson({
      'name': 'Launch reel.mp4',
      'path': 'Launch reel.mp4',
      'type': 'file',
      'size': bytes.length,
      'modified_at': '2026-12-01T10:00:00Z',
    });
    await _setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: Scaffold(
          body: Row(
            children: [
              SizedBox(
                width: 140,
                height: 180,
                child: NexaFileGridTile(entry: image, thumbnail: bytes),
              ),
              SizedBox(
                width: 140,
                height: 180,
                child: NexaFileGridTile(entry: video, thumbnail: bytes),
              ),
            ],
          ),
        ),
      ),
    );
    expect(find.text('IMG'), findsNothing);
    final play = find.byIcon(Icons.play_arrow_rounded);
    expect(play, findsOneWidget);
    final playRect = tester.getRect(play);
    final videoTile = tester.getRect(
      find.byWidgetPredicate((widget) =>
          widget is NexaFileGridTile && widget.entry.name == 'Launch reel.mp4'),
    );
    expect(videoTile.contains(playRect.center), isTrue);
    expect(playRect.width, lessThanOrEqualTo(24));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Files More actions sheet fits and keeps actions reachable',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: FilesScreen(api: _listingApi()),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();
    final sheet = tester.getRect(find.byType(NexaSheetBody));
    expect(sheet.height, lessThanOrEqualTo(844 * 0.72 + 1));
    expect(find.byTooltip('Close'), findsOneWidget);
    for (final label in [
      'Refresh folder',
      'New folder',
      'Upload files',
      'Upload folder',
      'Scan document',
      'Sort & filter…',
      'Grid view',
    ]) {
      expect(find.text(label), findsOneWidget, reason: label);
    }
    expect(tester.takeException(), isNull);
  });
}
