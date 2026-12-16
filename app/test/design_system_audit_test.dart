import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/core/design/app_colors.dart';
import 'package:nexadrive/core/design/app_dimensions.dart';
import 'package:nexadrive/core/design/app_motion.dart';
import 'package:nexadrive/core/design/app_shadows.dart';
import 'package:nexadrive/core/design/app_theme.dart';
import 'package:nexadrive/core/design/app_typography.dart';
import 'package:nexadrive/core/design/nexa_surfaces.dart';
import 'package:nexadrive/main.dart';
import 'package:nexadrive/services/session.dart';
import 'package:nexadrive/ui/widgets/nexa_bottom_nav.dart';
import 'package:nexadrive/ui/widgets/nexa_page.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Runtime checks that the redesign's material and navigation layers are
/// actually rendered, not merely named. These run through the real layout and
/// paint pipeline in the test harness â they are the closest thing to runtime
/// verification available without a device.
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  Session signedIn() {
    final s = Session();
    s.serverUrl = 'https://example.test';
    s.token = 'tok';
    s.username = 'admin';
    s.displayName = 'Administrator';
    s.role = 'admin';
    return s;
  }

  Future<void> pumpShell(WidgetTester tester, {bool dark = false}) async {
    SharedPreferences.setMockInitialValues({});
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      MediaQuery(
        data: MediaQueryData(
          platformBrightness: dark ? Brightness.dark : Brightness.light,
        ),
        child: NexaDriveApp(session: signedIn(), prefs: prefs),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('NexaSurface floating level renders a tonal Material surface',
      (tester) async {
    final scheme = AppColors.lightScheme;
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: const Scaffold(
          body: Center(
            child: NexaSurface(
              level: NexaSurfaceLevel.floating,
              child: Text('Tonal control'),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.descendant(
        of: find.byType(NexaSurface),
        matching: find.byWidgetPredicate(
          (widget) =>
              widget is Material && widget.color == scheme.surfaceContainerHigh,
        ),
      ),
      findsOneWidget,
      reason: 'floating chrome paints the M3 high container role',
    );
    expect(
      find.byType(BackdropFilter),
      findsNothing,
      reason: 'optical glass is no longer part of the design system',
    );
    expect(tester.takeException(), isNull);
  });

  group('tab bar', () {
    for (final dark in [false, true]) {
      testWidgets('${dark ? 'dark' : 'light'}: renders every destination',
          (tester) async {
        await pumpShell(tester, dark: dark);

        expect(find.byType(NexaBottomNav), findsOneWidget);
        expect(find.text('NexaDrive'), findsOneWidget);
        // The pill is a tonal M3 surface; no optical material remains.
        final scheme = dark ? AppColors.darkScheme : AppColors.lightScheme;
        expect(
          find.descendant(
            of: find.byType(NexaBottomNav),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Material &&
                  widget.color == scheme.surfaceContainerHigh,
            ),
          ),
          findsAtLeastNWidgets(1),
        );
        expect(find.byType(BackdropFilter), findsNothing);
        // Every destination is present and hit-testable. The phone page title
        // is NexaDrive, so Home appears only in the floating pill.
        for (final label in ['Files', 'Shared', 'Photos', 'More']) {
          expect(find.text(label), findsOneWidget);
        }
        expect(find.text('Home'), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }

    testWidgets('high contrast keeps the tonal pill legible', (tester) async {
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(highContrast: true),
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(
              body: NexaBottomNav(
                currentIndex: 0,
                onTap: (_) {},
                items: NexaBottomNavItems.primary,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(BackdropFilter), findsNothing);
      expect(
        find.descendant(
          of: find.byType(NexaBottomNav),
          matching: find.byWidgetPredicate(
            (widget) =>
                widget is Material &&
                widget.color == AppColors.lightScheme.surfaceContainerHigh,
          ),
        ),
        findsAtLeastNWidgets(1),
      );
      expect(find.text('Home'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the tonal pill floats over a full-height page',
        (tester) async {
      await pumpShell(tester);
      // The pill is not Scaffold chrome: it floats over the body.
      final scaffold = tester.widget<Scaffold>(find.byType(Scaffold).first);
      expect(scaffold.bottomNavigationBar, isNull,
          reason: 'the pill must float, not dock in the chrome slot');

      final width =
          tester.view.physicalSize.width / tester.view.devicePixelRatio;
      final height =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      // The pill is a compact centred capsule; transparent page space
      // surrounds it so it never reads as a full-width dock.
      final pill = tester.getRect(find.byType(NexaBottomNav));
      expect(pill.width, lessThanOrEqualTo(AppDimens.bottomNavMaxWidth));
      expect(pill.left, closeTo((width - pill.width) / 2, 1.0));
      expect(pill.right, closeTo(width - pill.left, 1.0));
      expect(pill.bottom, closeTo(height - AppDimens.space10, 1.0),
          reason: 'a clear gap lifts the pill above the bottom edge');
      final capsule = tester.getRect(
        find
            .descendant(
              of: find.byType(NexaBottomNav),
              matching: find.byType(SizedBox),
            )
            .first,
      );
      expect(capsule.left, closeTo(pill.left, 1.0),
          reason: 'the capsule is inset from the screen edge');
      expect(capsule.right, closeTo(pill.right, 1.0));
      expect(capsule.height, closeTo(AppDimens.bottomNavHeight, 1.0));

      // The page host fills the available screen behind the independently
      // positioned pill. Scrollable pages add bottom scroll clearance so their
      // final items can still be read above the pill.
      final page = tester.getRect(
        find
            .descendant(
              of: find.byType(Scaffold).first,
              matching: find.byType(IndexedStack),
            )
            .first,
      );
      expect(page.bottom, closeTo(height, 1.0),
          reason: 'the page must continue behind the floating pill');
      expect(page.bottom, greaterThan(capsule.top),
          reason: 'the pill overlays the page instead of reserving a sheet');
    });

    testWidgets('the tonal pill carries a visible token-backed shadow',
        (tester) async {
      await pumpShell(tester);
      final decorated = tester.widget<DecoratedBox>(
        find
            .descendant(
              of: find.byType(NexaBottomNav),
              matching: find.byType(DecoratedBox),
            )
            .first,
      );
      final decoration = decorated.decoration as BoxDecoration;
      expect(decoration.boxShadow, AppShadows.floatingPill(Brightness.light));
      expect(decoration.boxShadow, isNot(AppShadows.level2(Brightness.light)));
      expect(tester.takeException(), isNull);
    });

    testWidgets('last scroll item can be reached above the floating pill',
        (tester) async {
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      const gestureInset = 34.0;
      const pillInset =
          AppDimens.space10 * 2 + AppDimens.bottomNavHeight + gestureInset;

      await tester.pumpWidget(
        MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(
            body: MediaQuery(
              data: const MediaQueryData(
                padding: EdgeInsets.only(bottom: pillInset),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  NexaPage(
                    title: 'Files',
                    scrollable: true,
                    bottomSafeArea: false,
                    maxWidth: null,
                    body: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (var i = 0; i < 40; i++)
                          SizedBox(height: 56, child: Text('row $i')),
                        const SizedBox(height: 40, child: Text('LAST ITEM')),
                      ],
                    ),
                  ),
                  Positioned(
                    left: AppDimens.pageMargin,
                    right: AppDimens.pageMargin,
                    bottom: AppDimens.space10 + gestureInset,
                    child: NexaBottomNav(
                      currentIndex: 0,
                      onTap: (_) {},
                      items: NexaBottomNavItems.primary,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(SingleChildScrollView),
        const Offset(0, -10000),
      );
      await tester.pumpAndSettle();

      final lastItem = tester.getRect(find.text('LAST ITEM'));
      final pill = tester.getRect(find.byType(NexaBottomNav));
      expect(
        lastItem.bottom,
        lessThanOrEqualTo(pill.top),
        reason: 'scrollable content must finish above the overlay pill',
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('the pill floats above the bottom inset without growing',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = await SharedPreferences.getInstance();
      const inset = 34.0;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(padding: EdgeInsets.only(bottom: inset)),
          child: NexaDriveApp(session: signedIn(), prefs: prefs),
        ),
      );
      await tester.pumpAndSettle();

      final height =
          tester.view.physicalSize.height / tester.view.devicePixelRatio;
      final pill = tester.getRect(find.byType(NexaBottomNav));
      // The capsule keeps its own height: the gesture inset is never absorbed
      // into the pill's surface (which would make it read as bulky).
      final capsule = tester.getRect(
        find
            .descendant(
              of: find.byType(NexaBottomNav),
              matching: find.byType(SizedBox),
            )
            .first,
      );
      expect(capsule.height, closeTo(AppDimens.bottomNavHeight, 1.0));
      // It floats a clear gap above the safe-area inset instead.
      expect(pill.bottom, closeTo(height - AppDimens.space10 - inset, 1.0),
          reason: 'the pill floats above the gesture area');
    });

    testWidgets('page content clears the status-bar inset', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = await SharedPreferences.getInstance();
      const statusBar = 44.0;
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(padding: EdgeInsets.only(top: statusBar)),
          child: NexaDriveApp(session: signedIn(), prefs: prefs),
        ),
      );
      await tester.pumpAndSettle();
      // The shell is full-bleed so the floating chrome can disappear entirely;
      // the header itself owns the top inset and must stay clear of the status
      // bar while it is visible.
      final header = find.byKey(
        const ValueKey<String>('nexa_scroll_aware_header_content'),
      );
      expect(header, findsOneWidget);
      expect(
        tester.getTopLeft(header).dy,
        greaterThanOrEqualTo(statusBar),
        reason: 'header content must clear the status bar',
      );
      final host = tester.getRect(
        find
            .descendant(
              of: find.byType(Scaffold).first,
              matching: find.byType(IndexedStack),
            )
            .first,
      );
      expect(host.top, closeTo(0, 1),
          reason: 'the shell must remain full-bleed behind the chrome');
    });

    testWidgets('reduced motion still renders the shell', (tester) async {
      SharedPreferences.setMockInitialValues({});
      tester.view.physicalSize = const Size(400, 800);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final prefs = await SharedPreferences.getInstance();
      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(disableAnimations: true),
          child: NexaDriveApp(session: signedIn(), prefs: prefs),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('More'), findsOneWidget);
    });
  });

  group('tonal surfaces', () {
    Future<void> pump(WidgetTester tester, Widget child, Brightness b) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: b == Brightness.dark ? AppTheme.dark() : AppTheme.light(),
          home: Scaffold(body: child),
        ),
      );
      await tester.pumpAndSettle();
    }

    for (final b in [Brightness.light, Brightness.dark]) {
      testWidgets('floating surface uses an M3 container role (${b.name})',
          (tester) async {
        final scheme = AppColors.scheme(b);
        await pump(
          tester,
          const NexaSurface(
            level: NexaSurfaceLevel.floating,
            useBlur: true,
            child: SizedBox(height: 40, width: 120),
          ),
          b,
        );
        final material = tester.widget<Material>(
          find.descendant(
            of: find.byType(NexaSurface),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Material &&
                  widget.color == scheme.surfaceContainerHigh,
            ),
          ),
        );
        expect(material.elevation, AppDimens.elevationLevel3);
        // `useBlur` is compatibility-only; M3 separation is tonal.
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);
      });

      testWidgets('grouped surface is flat and tonal (${b.name})',
          (tester) async {
        final scheme = AppColors.scheme(b);
        await pump(
          tester,
          const NexaSurface(
            level: NexaSurfaceLevel.grouped,
            child: SizedBox(height: 40, width: 120),
          ),
          b,
        );
        final material = tester.widget<Material>(
          find.descendant(
            of: find.byType(NexaSurface),
            matching: find.byWidgetPredicate(
              (widget) =>
                  widget is Material && widget.color == scheme.surfaceContainer,
            ),
          ),
        );
        expect(material.elevation, 0);
        expect(find.byType(BackdropFilter), findsNothing);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('design tokens are coherent', () {
    test('touch targets meet the accessibility floor', () {
      expect(AppDimens.touchTarget, greaterThanOrEqualTo(48));
      expect(AppDimens.listHeight, greaterThanOrEqualTo(56));
    });

    test('the warm editorial palette owns the Material roles', () {
      expect(AppColors.seed, AppColors.forestLight);
      expect(AppColors.lightScheme.primary, AppColors.forestLight);
      expect(AppColors.lightScheme.surface, AppColors.canvasLight);
      expect(AppColors.lightScheme.primaryContainer, AppColors.selectionLight);
      expect(AppColors.lightScheme.onSurface, AppColors.inkLight);
      expect(AppColors.darkScheme.primary, AppColors.forestDark);
      expect(AppColors.darkScheme.surface, AppColors.canvasDark);
      expect(AppColors.darkScheme.primaryContainer, AppColors.selectionDark);
      expect(AppColors.darkScheme.onSurface, AppColors.inkDark);
      expect(AppColors.scheme(Brightness.light), AppColors.lightScheme);
      expect(AppColors.scheme(Brightness.dark), AppColors.darkScheme);
    });

    test('compatibility helpers resolve to the authoritative scheme roles', () {
      for (final brightness in Brightness.values) {
        final scheme = AppColors.scheme(brightness);
        expect(AppColors.primaryFor(brightness), scheme.primary);
        expect(AppColors.accentFor(brightness), scheme.primary);
        expect(AppColors.onPrimaryFor(brightness), scheme.onPrimary);
        expect(AppColors.onAccentFor(brightness), scheme.onPrimary);
        expect(
            AppColors.primaryContainerFor(brightness), scheme.primaryContainer);
        expect(AppColors.onPrimaryContainerFor(brightness),
            scheme.onPrimaryContainer);
        expect(AppColors.secondaryFor(brightness), scheme.secondary);
        expect(AppColors.secondaryContainerFor(brightness),
            scheme.secondaryContainer);
        expect(AppColors.tertiaryFor(brightness), scheme.tertiary);
        expect(AppColors.tertiaryContainerFor(brightness),
            scheme.tertiaryContainer);
        expect(AppColors.warningFor(brightness), scheme.tertiary);
        expect(AppColors.errorFor(brightness), scheme.error);
        expect(AppColors.infoFor(brightness), scheme.primary);
        expect(AppColors.backgroundFor(brightness), scheme.surface);
        expect(AppColors.surfaceFor(brightness), scheme.surface);
        expect(AppColors.surfacePressedFor(brightness),
            scheme.surfaceContainerHighest);
        expect(AppColors.textPrimaryFor(brightness), scheme.onSurface);
        expect(AppColors.textSecondaryFor(brightness), scheme.onSurfaceVariant);
        expect(AppColors.outlineFor(brightness), scheme.outline);
        expect(AppColors.inversePrimaryFor(brightness), scheme.inversePrimary);
        expect(AppColors.scrimFor(brightness), scheme.scrim);
      }
      expect(AppColors.accent, AppColors.lightScheme.primary);
      expect(AppColors.accentDark, AppColors.darkScheme.primary);
      expect(AppColors.primary, AppColors.lightScheme.primary);
      expect(AppColors.primaryDark, AppColors.darkScheme.primary);
      expect(AppColors.textOnPrimaryLight, AppColors.lightScheme.onPrimary);
      expect(AppColors.textOnPrimaryDark, AppColors.darkScheme.onPrimary);
      expect(AppColors.surfacePressedLight,
          AppColors.lightScheme.surfaceContainerHighest);
      expect(AppColors.surfacePressedDark,
          AppColors.darkScheme.surfaceContainerHighest);
    });

    test('light and dark define distinct, non-inverted surfaces', () {
      expect(AppColors.backgroundLight, isNot(AppColors.backgroundDark));
      final groupedLight = AppColors.surfaceGroupedFor(Brightness.light);
      final groupedDark = AppColors.surfaceGroupedFor(Brightness.dark);
      // Grouped content must stay distinguishable from the page background in
      // both appearances (tonal separation, not a simple inversion).
      expect(groupedLight, isNot(AppColors.backgroundLight));
      expect(groupedDark, isNot(AppColors.backgroundDark));
      expect(
        AppColors.lightScheme.surfaceContainerLow,
        isNot(AppColors.lightScheme.surface),
      );
    });

    test('shape scale is restrained and editorial', () {
      expect(AppDimens.radiusExtraSmall, 4);
      expect(AppDimens.radiusSmall, 8);
      expect(AppDimens.radiusStandard, 12);
      expect(AppDimens.radiusMedium, 18);
      expect(AppDimens.radiusLarge, 24);
      expect(AppDimens.radiusSheet, 28);
      expect(AppDimens.radiusPill, greaterThanOrEqualTo(999));
    });

    test('typography keeps the editorial hierarchy in Material roles', () {
      expect(AppTextStyle.bodyLarge.fontSize, 14.5);
      expect(AppTextStyle.bodyMedium.fontSize, 13);
      expect(AppTextStyle.labelLarge.fontSize, 14);
      expect(AppTextStyle.labelSmall.fontSize, 11);
      expect(AppTextStyle.titleLarge.fontSize, 21);
      expect(AppTextStyle.display.fontSize, 42);
      expect(AppTextStyle.sectionHeader.letterSpacing, 1.1);
    });

    test('motion uses standard and entering/exiting curves', () {
      expect(AppMotion.standard, isA<Cubic>());
      expect(AppMotion.enter, isA<Cubic>());
      expect(AppMotion.exit, isA<Cubic>());
      expect(AppMotion.navigation, const Duration(milliseconds: 300));
    });
  });
}
