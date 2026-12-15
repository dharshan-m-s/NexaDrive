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
import 'package:nexadrive/ui/screens/photos/photos_screen.dart';
import 'package:nexadrive/ui/widgets/nexa_file_tile.dart';
import 'package:nexadrive/ui/widgets/nexa_sheet.dart';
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

Widget _sheetHost({
  double textScale = 1,
  bool disableAnimations = false,
  required void Function(BuildContext) onOpen,
}) {
  return MaterialApp(
    theme: AppTheme.light(),
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(context).copyWith(
        textScaler: TextScaler.linear(textScale),
        disableAnimations: disableAnimations,
      ),
      child: child!,
    ),
    home: Scaffold(
      body: Builder(
        builder: (context) => Center(
          child: TextButton(
            key: const Key('open'),
            onPressed: () => onOpen(context),
            child: const Text('Open'),
          ),
        ),
      ),
    ),
  );
}

Widget _longSheet() => NexaSheetBody(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const NexaSheetHeader(
              title: 'Long sheet', subtitle: 'Scrolls inside'),
          for (var i = 0; i < 30; i++)
            ListTile(
              leading: const Icon(Icons.description_outlined),
              title: Text('Row $i'),
              subtitle: const Text('Supporting text'),
            ),
        ],
      ),
    );

Api _listingApi() => Api(
      _session(),
      client: MockClient((request) async {
        return http.Response(
          jsonEncode([
            {
              'name': 'Contracts',
              'path': 'Contracts',
              'type': 'folder',
              'modified_at': '2026-12-03T10:00:00Z',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

void main() {
  testWidgets('desktop modal honours the caller maxHeight limit',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      _sheetHost(
        onOpen: (context) => showNexaSheet<void>(
          context,
          maxHeight: 240,
          builder: (_) => _longSheet(),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();

    expect(find.byType(NexaSheetBody), findsOneWidget);
    expect(
      tester.getSize(find.byType(NexaSheetBody)).height,
      lessThanOrEqualTo(240.0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('desktop modal handles a small window and live resize',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      _sheetHost(
        onOpen: (context) => showNexaSheet<void>(
          context,
          maxHeight: 900,
          builder: (_) => _longSheet(),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.byType(NexaSheetBody), findsOneWidget);

    await _setSize(tester, const Size(420, 300));
    await tester.pumpAndSettle();
    final size = tester.getSize(find.byType(NexaSheetBody));
    expect(size.height, lessThanOrEqualTo(300));
    expect(size.width, lessThanOrEqualTo(420));
    expect(tester.takeException(), isNull);

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(NexaSheetBody), findsNothing);
  });

  testWidgets('desktop modal survives repeated open and close cycles',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      _sheetHost(
        onOpen: (context) => showNexaSheet<void>(
          context,
          builder: (_) => _longSheet(),
        ),
      ),
    );
    for (var i = 0; i < 5; i++) {
      await tester.tap(find.byKey(const Key('open')));
      await tester.pumpAndSettle();
      expect(find.byType(NexaSheetBody), findsOneWidget);
      await tester.tap(find.byTooltip('Close'));
      await tester.pumpAndSettle();
      expect(find.byType(NexaSheetBody), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('centred sheet appears at once when animations are disabled',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      _sheetHost(
        disableAnimations: true,
        onOpen: (context) => showNexaSheet<void>(
          context,
          builder: (_) => _longSheet(),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pump();
    await tester.pump();
    expect(find.byType(NexaSheetBody), findsOneWidget);

    await tester.tap(find.byTooltip('Close'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(NexaSheetBody), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('long sheet content scrolls inside the bounded panel',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      _sheetHost(
        onOpen: (context) => showNexaSheet<void>(
          context,
          maxHeight: 280,
          builder: (_) => _longSheet(),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    final scrollable = find.byType(SingleChildScrollView);
    expect(scrollable, findsOneWidget);
    await tester.drag(scrollable, const Offset(0, -250));
    await tester.pumpAndSettle();
    expect(find.text('Row 12'), findsWidgets);
    expect(tester.takeException(), isNull);
  });

  testWidgets('sheet action rows hold up at large text scaling',
      (tester) async {
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      _sheetHost(
        textScale: 2,
        onOpen: (context) => showNexaSheet<void>(
          context,
          builder: (_) => const NexaSheetBody(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NexaSheetHeader(
                  title: 'Project brief.pdf',
                  subtitle: 'PDF document',
                ),
                SizedBox(height: 8),
                NexaSheetActionGroup(
                  children: [
                    NexaSheetAction(
                      icon: Icons.info_outline_rounded,
                      title: 'Properties',
                      subtitle: 'Size, type and modified date',
                    ),
                    NexaSheetAction(
                      icon: Icons.delete_outline_rounded,
                      title: 'Move to Trash',
                      destructive: true,
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const Key('open')));
    await tester.pumpAndSettle();
    expect(find.text('Properties'), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Photos renders real thumbnail images from fixture bytes',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final dir = Directory('test/fixtures/photos');
    final fixtures = {
      for (final file in dir.listSync().whereType<File>())
        if (file.path.endsWith('.jpg'))
          file.uri.pathSegments.last: file.readAsBytesSync(),
    };
    expect(fixtures.length, greaterThanOrEqualTo(3));
    final names = fixtures.keys.take(4).toList();

    final api = Api(
      _session(),
      client: MockClient((request) async {
        final path = request.url.path;
        if (path.endsWith('/api/photos')) {
          return http.Response(
            jsonEncode([
              for (final name in names)
                {
                  'name': name,
                  'path': name,
                  'type': 'file',
                  'size': fixtures[name]!.length,
                  'modified_at': '2026-12-01T10:00:00Z',
                },
            ]),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (path.endsWith('/api/files/thumbnail')) {
          final requested = request.url.queryParameters['path'] ?? '';
          final bytes = fixtures[requested.split('/').last];
          if (bytes != null) {
            return http.Response.bytes(
              bytes,
              200,
              headers: {'content-type': 'image/jpeg'},
            );
          }
        }
        return http.Response(
          jsonEncode(const <Object>[]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );

    await _setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: PhotosScreen(api: api, session: _session()),
      ),
    );
    for (var i = 0; i < 24; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 60)),
    );
    for (var i = 0; i < 6; i++) {
      await tester.pump(const Duration(milliseconds: 60));
    }

    final memoryImages = tester
        .widgetList<Image>(find.byType(Image))
        .where(
            (image) => image.image is MemoryImage || image.image is ResizeImage)
        .length;
    expect(memoryImages, greaterThanOrEqualTo(names.length));
    expect(tester.takeException(), isNull);
  });

  testWidgets('Files rows use the continuous grouped surface', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = Api(
      _session(),
      client: MockClient((request) async {
        return http.Response(
          jsonEncode([
            {
              'name': 'Contracts',
              'path': 'Contracts',
              'type': 'folder',
              'modified_at': '2026-12-03T10:00:00Z',
            },
            {
              'name': 'Project brief.pdf',
              'path': 'Project brief.pdf',
              'type': 'file',
              'size': 1048576,
              'modified_at': '2026-12-01T10:00:00Z',
            },
          ]),
          200,
          headers: {'content-type': 'application/json'},
        );
      }),
    );
    await _setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: FilesScreen(api: api)),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));

    final tiles = tester.widgetList<NexaFileTile>(find.byType(NexaFileTile));
    expect(tiles, isNotEmpty);
    expect(tiles.every((tile) => tile.grouped), isTrue);
    expect(
      find.byWidgetPredicate(
        (widget) => widget is Divider && widget.height == 1,
      ),
      findsNothing,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('Files More actions is a grouped sheet on a phone',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _listingApi();
    await _setSize(tester, const Size(390, 844));
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: FilesScreen(api: api)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();

    expect(find.byType(NexaSheetBody), findsOneWidget);
    expect(find.byTooltip('Close'), findsOneWidget);
    final sheet = find.byType(NexaSheetBody);
    expect(
      find.descendant(of: sheet, matching: find.text('Refresh folder')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Upload files')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: sheet, matching: find.text('Grid view')),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('Close'));
    await tester.pumpAndSettle();
    expect(find.byType(NexaSheetBody), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('Files More actions is an anchored menu on desktop',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final api = _listingApi();
    await _setSize(tester, const Size(1280, 800));
    await tester.pumpWidget(
      MaterialApp(theme: AppTheme.light(), home: FilesScreen(api: api)),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('More actions'));
    await tester.pumpAndSettle();

    expect(find.byType(NexaSheetBody), findsNothing);
    expect(find.text('Refresh folder'), findsOneWidget);
    expect(find.text('Grid view'), findsOneWidget);
    await tester.tap(find.text('Grid view'));
    await tester.pumpAndSettle();
    expect(find.byType(SliverGrid), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
