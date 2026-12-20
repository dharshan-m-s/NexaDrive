import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nexadrive/core/design/app_shape.dart';
import 'package:nexadrive/core/design/app_theme.dart';
import 'package:nexadrive/ui/widgets/nexa_expressive.dart';

/// Regression tests for the shared grouped-surface corner geometry: inner row
/// radii are derived from the outer radius and the resolved padding, so the
/// exposed outer band stays even around the whole group.
void main() {
  const defaultPadding = EdgeInsets.all(3);

  BorderRadius expected({
    double outerRadius = AppShape.group,
    EdgeInsets padding = defaultPadding,
    required bool isFirst,
    required bool isLast,
  }) =>
      AppShape.groupedRowRadius(
        outerRadius: outerRadius,
        padding: padding,
        isFirst: isFirst,
        isLast: isLast,
      );

  group('AppShape.groupedRowRadius', () {
    test('single row follows the inset outer contour on all corners', () {
      final radius = expected(isFirst: true, isLast: true);
      expect(radius, BorderRadius.circular(AppShape.group - 3));
      expect(radius.topLeft, const Radius.circular(25));
      expect(radius.topRight, const Radius.circular(25));
      expect(radius.bottomLeft, const Radius.circular(25));
      expect(radius.bottomRight, const Radius.circular(25));
    });

    test('first and last rows split outer and joined corners', () {
      final first = expected(isFirst: true, isLast: false);
      expect(first.topLeft, const Radius.circular(25));
      expect(first.topRight, const Radius.circular(25));
      expect(first.bottomLeft, const Radius.circular(AppShape.join));
      expect(first.bottomRight, const Radius.circular(AppShape.join));

      final last = expected(isFirst: false, isLast: true);
      expect(last.topLeft, const Radius.circular(AppShape.join));
      expect(last.topRight, const Radius.circular(AppShape.join));
      expect(last.bottomLeft, const Radius.circular(25));
      expect(last.bottomRight, const Radius.circular(25));
    });

    test('middle row keeps joined corners on all sides', () {
      final middle = expected(isFirst: false, isLast: false);
      expect(middle, BorderRadius.circular(AppShape.join));
    });

    test('custom outer radius and padding are used, not hardcoded values', () {
      final radius = expected(
        outerRadius: 20,
        padding: const EdgeInsets.all(4),
        isFirst: true,
        isLast: true,
      );
      expect(radius, BorderRadius.circular(16));
    });

    test('asymmetric padding resolves each corner from its adjacent insets',
        () {
      const padding = EdgeInsets.fromLTRB(6, 2, 4, 10);
      final single = expected(
        padding: padding,
        isFirst: true,
        isLast: true,
      );
      // Top-left: max(6, 2)=6 -> 22. Top-right: max(4, 2)=4 -> 24.
      // Bottom-left: max(6, 10)=10 -> 18. Bottom-right: max(4, 10)=10 -> 18.
      expect(single.topLeft, const Radius.circular(22));
      expect(single.topRight, const Radius.circular(24));
      expect(single.bottomLeft, const Radius.circular(18));
      expect(single.bottomRight, const Radius.circular(18));
    });

    test('inner radius never goes below zero when padding exceeds radius', () {
      final radius = expected(
        outerRadius: 6,
        padding: const EdgeInsets.all(10),
        isFirst: true,
        isLast: true,
      );
      expect(radius.topLeft, Radius.zero);
      expect(radius.bottomRight, Radius.zero);
    });
  });

  group('NexaGroupedSurface geometry', () {
    Widget host(Widget child, {TextDirection direction = TextDirection.ltr}) =>
        MaterialApp(
          theme: AppTheme.light(),
          home: Directionality(
            textDirection: direction,
            child: Scaffold(body: child),
          ),
        );

    final rowClip = find.byWidgetPredicate(
      (widget) =>
          widget is ClipRRect && widget.borderRadius != BorderRadius.zero,
    );

    testWidgets('one child gets the inset contour on every corner',
        (tester) async {
      await tester.pumpWidget(
        host(
          const NexaGroupedSurface(
            children: [SizedBox(height: 56)],
          ),
        ),
      );
      final clips = tester.widgetList<ClipRRect>(rowClip).toList();
      expect(
        clips.any(
          (clip) => clip.borderRadius == expected(isFirst: true, isLast: true),
        ),
        isTrue,
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('two children join their touching corners', (tester) async {
      await tester.pumpWidget(
        host(
          const NexaGroupedSurface(
            children: [SizedBox(height: 56), SizedBox(height: 56)],
          ),
        ),
      );
      final clips = tester
          .widgetList<ClipRRect>(rowClip)
          .map((c) => c.borderRadius)
          .toList();
      expect(clips, contains(expected(isFirst: true, isLast: false)));
      expect(clips, contains(expected(isFirst: false, isLast: true)));
      // One 3 dp seam between the two rows.
      expect(
        find.byWidgetPredicate(
          (widget) => widget is SizedBox && widget.height == 3,
        ),
        findsOneWidget,
      );
    });

    testWidgets('three or more children keep middle rows fully joined',
        (tester) async {
      await tester.pumpWidget(
        host(
          const NexaGroupedSurface(
            children: [
              SizedBox(height: 40),
              SizedBox(height: 40),
              SizedBox(height: 40),
            ],
          ),
        ),
      );
      final clips = tester
          .widgetList<ClipRRect>(rowClip)
          .map((c) => c.borderRadius)
          .toList();
      expect(clips, contains(expected(isFirst: true, isLast: false)));
      expect(clips, contains(expected(isFirst: false, isLast: false)));
      expect(clips, contains(expected(isFirst: false, isLast: true)));
    });

    testWidgets('custom radius and padding drive the row radii',
        (tester) async {
      await tester.pumpWidget(
        host(
          const NexaGroupedSurface(
            radius: 20,
            padding: EdgeInsets.all(4),
            children: [SizedBox(height: 40)],
          ),
        ),
      );
      final clips = tester
          .widgetList<ClipRRect>(rowClip)
          .map((c) => c.borderRadius)
          .toList();
      expect(clips, contains(BorderRadius.circular(16)));
    });

    testWidgets('RTL resolves directional padding before deriving radii',
        (tester) async {
      await tester.pumpWidget(
        host(
          const NexaGroupedSurface(
            padding: EdgeInsetsDirectional.fromSTEB(6, 2, 4, 10),
            children: [SizedBox(height: 40)],
          ),
          direction: TextDirection.rtl,
        ),
      );
      // RTL swaps start/end: left=4, right=6, top=2, bottom=10.
      final expectedRadius = AppShape.groupedRowRadius(
        outerRadius: AppShape.group,
        padding: const EdgeInsets.fromLTRB(4, 2, 6, 10),
        isFirst: true,
        isLast: true,
      );
      final clips = tester
          .widgetList<ClipRRect>(rowClip)
          .map((c) => c.borderRadius)
          .toList();
      expect(clips, contains(expectedRadius));
      expect(expectedRadius.topLeft, const Radius.circular(24));
      expect(expectedRadius.topRight, const Radius.circular(22));
    });

    testWidgets('tones keep the same geometry', (tester) async {
      for (final tone in NexaTone.values) {
        await tester.pumpWidget(
          host(
            NexaGroupedSurface(
              tone: tone,
              children: const [SizedBox(height: 40), SizedBox(height: 40)],
            ),
          ),
        );
        final clips = tester
            .widgetList<ClipRRect>(rowClip)
            .map((c) => c.borderRadius)
            .toList();
        expect(clips, contains(expected(isFirst: true, isLast: false)));
        expect(clips, contains(expected(isFirst: false, isLast: true)));
      }
    });

    testWidgets('selected settings row uses the shared row corner radius',
        (tester) async {
      await tester.pumpWidget(
        host(
          NexaGroupedSurface(
            children: [
              NexaSettingsRow(
                icon: Icons.lock_outline_rounded,
                title: 'Security',
                selected: true,
                onTap: () {},
              ),
              const NexaSettingsRow(
                icon: Icons.info_outline_rounded,
                title: 'About',
              ),
            ],
          ),
        ),
      );
      final containers = tester
          .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
          .where((c) => c.decoration is BoxDecoration)
          .toList();
      final decorations = containers
          .map((c) => (c.decoration! as BoxDecoration).borderRadius)
          .toList();
      expect(decorations, contains(expected(isFirst: true, isLast: false)));
      expect(decorations, contains(expected(isFirst: false, isLast: true)));
    });

    testWidgets('interactive rows keep their tap behaviour', (tester) async {
      var taps = 0;
      await tester.pumpWidget(
        host(
          NexaGroupedSurface(
            children: [
              NexaSettingsRow(
                icon: Icons.tune_rounded,
                title: 'Appearance',
                onTap: () => taps++,
              ),
            ],
          ),
        ),
      );
      await tester.tap(find.text('Appearance'));
      expect(taps, 1);
    });

    testWidgets('switch row uses the shared row shape and toggles',
        (tester) async {
      var value = false;
      await tester.pumpWidget(
        host(
          NexaGroupedSurface(
            children: [
              NexaSwitchRow(
                icon: Icons.sync_rounded,
                title: 'Sync',
                value: value,
                onChanged: (next) => value = next,
              ),
            ],
          ),
        ),
      );
      final containers = tester
          .widgetList<AnimatedContainer>(find.byType(AnimatedContainer))
          .where((c) => c.decoration is BoxDecoration)
          .toList();
      expect(
        containers.any(
          (c) =>
              (c.decoration! as BoxDecoration).borderRadius ==
              expected(isFirst: true, isLast: true),
        ),
        isTrue,
      );
      await tester.tap(find.byType(Switch));
      expect(value, isTrue);
    });
  });
}
