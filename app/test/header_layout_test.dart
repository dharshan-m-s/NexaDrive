import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nexadrive/core/design/app_dimensions.dart';
import 'package:nexadrive/core/design/app_theme.dart';
import 'package:nexadrive/ui/widgets/nexa_bottom_nav.dart';
import 'package:nexadrive/ui/widgets/nexa_button.dart';
import 'package:nexadrive/ui/widgets/nexa_page.dart';

Widget _page({required Size size, double textScale = 1}) => MaterialApp(
      theme: AppTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          textScaler: TextScaler.linear(textScale),
        ),
        child: Scaffold(
          body: NexaPage(
            title: 'Transfers',
            subtitle: 'Queue is empty',
            leading: const NexaBackButton(),
            actions: [
              NexaHeaderIconButton(
                tooltip: 'Select transfers',
                onPressed: () {},
                icon: Icons.checklist_rounded,
              ),
              NexaHeaderIconButton(
                tooltip: 'Queue actions',
                onPressed: () {},
                icon: Icons.more_vert_rounded,
              ),
            ],
            body: const SizedBox.expand(),
          ),
        ),
      ),
    );

void main() {
  testWidgets('narrow masthead stacks actions under the title', (tester) async {
    const size = Size(320, 640);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_page(size: size));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final title = tester.getRect(find.text('Transfers'));
    final select = tester.getRect(find.byTooltip('Select transfers'));
    final more = tester.getRect(find.byTooltip('Queue actions'));
    // Actions move to a second row rather than squeezing the title.
    expect(select.top, greaterThanOrEqualTo(title.bottom - 1));
    expect(more.top, closeTo(select.top, 0.5));
    expect(title.width, greaterThan(110));
  });

  testWidgets('wide masthead keeps two actions beside the title',
      (tester) async {
    const size = Size(720, 640);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_page(size: size));
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    final title = tester.getRect(find.text('Transfers'));
    final select = tester.getRect(find.byTooltip('Select transfers'));
    // Inline layout: the action vertically overlaps the title row.
    expect(select.top, lessThan(title.bottom));
    expect(select.left, greaterThan(title.right));
  });

  testWidgets('large text masthead still fits its measured extent',
      (tester) async {
    const size = Size(390, 640);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    await tester.pumpWidget(_page(size: size, textScale: 1.8));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('bottom navigation clamps labels so five items stay legible',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.light(),
        home: MediaQuery(
          data: const MediaQueryData(textScaler: TextScaler.linear(2)),
          child: Scaffold(
            body: NexaBottomNav(
              currentIndex: 1,
              onTap: (_) {},
              items: NexaBottomNavItems.primary,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    final height = tester.getSize(find.byType(NexaBottomNav)).height;
    expect(height, greaterThanOrEqualTo(AppDimens.bottomNavHeight));
    expect(find.text('Files'), findsOneWidget);
    // The selected and unselected label styles stay bounded to 1.3x.
    final shared = tester.widget<Text>(find.text('Shared'));
    expect(shared.textScaler, const TextScaler.linear(1.3));
  });
}
