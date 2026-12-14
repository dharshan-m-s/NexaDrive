import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nexadrive/core/design/app_shape.dart';
import 'package:nexadrive/core/design/app_theme.dart';
import 'package:nexadrive/ui/widgets/nexa_expressive.dart';
import 'package:nexadrive/ui/widgets/nexa_grid_layout.dart';

/// Regression tests for the Material 3 Expressive layer: state shapes,
/// grouped surfaces and the pinch density anchor maths.
void main() {
  group('state shape path', () {
    test('progress 0 is a plain circle', () {
      final path = NexaStateShapeBorder(progress: 0)
          .getOuterPath(const Rect.fromLTWH(0, 0, 40, 40));
      final bounds = path.getBounds();
      expect(bounds.width, closeTo(40, 0.01));
      expect(bounds.height, closeTo(40, 0.01));
      // A circle: the corner is empty, the centre is inside.
      expect(path.contains(const Offset(2, 2)), isFalse);
      expect(path.contains(const Offset(20, 20)), isTrue);
    });

    test('progress 1 scallops the edge but never leaves the box', () {
      const rect = Rect.fromLTWH(0, 0, 40, 40);
      final path = NexaStateShapeBorder(progress: 1).getOuterPath(rect);
      final bounds = path.getBounds();
      expect(bounds.left, greaterThanOrEqualTo(-0.01));
      expect(bounds.top, greaterThanOrEqualTo(-0.01));
      expect(bounds.right, lessThanOrEqualTo(40.01));
      expect(bounds.bottom, lessThanOrEqualTo(40.01));
      // The scallop removes material between two points on the rim, so the
      // top-centre area outside the notch is not filled.
      expect(path.contains(const Offset(20, 1)), isFalse);
    });

    test('progress 0 and 1 are different shapes with the same bounds', () {
      const rect = Rect.fromLTWH(0, 0, 32, 32);
      final circle = NexaStateShapeBorder(progress: 0).getOuterPath(rect);
      final cookie = NexaStateShapeBorder(progress: 1).getOuterPath(rect);
      // The scallop only shifts the outline by a fraction of a pixel, so the
      // badge stays optically centred on the same box.
      expect(
        (circle.getBounds().center - cookie.getBounds().center).distance,
        lessThan(1),
      );
      expect(
        circle.contains(const Offset(30, 16)),
        isTrue,
        reason: 'the circle reaches the right edge at mid height',
      );
      // The cookie is notched there, exactly as ii-tools\' StateShape.
      expect(cookie.contains(const Offset(31.5, 16)), isFalse);
    });
  });

  group('grid density maths', () {
    test('tile extent shrinks as columns grow', () {
      final two = NexaGridLayout.tileExtent(
        contentWidth: 360,
        columns: 2,
        spacing: 12,
      );
      final four = NexaGridLayout.tileExtent(
        contentWidth: 360,
        columns: 4,
        spacing: 12,
      );
      expect(two, greaterThan(four));
      expect(four, closeTo((360 - 36) / 4, 0.001));
    });

    test('anchored offset keeps the row under the pinch midpoint', () {
      // Scrolled 300 px into a grid whose origin is 120 px down the content.
      const offset = 300.0;
      const focal = 200.0; // midpoint of the viewport
      const oldRowExtent = 100.0;
      const newRowExtent = 140.0;

      final local = offset + focal - 120;
      final row = local / oldRowExtent;

      final target = NexaGridLayout.anchorOffset(
        offset: offset,
        focalOffset: focal,
        oldRowExtent: oldRowExtent,
        newRowExtent: newRowExtent,
        maxOffset: 5000,
        contentOrigin: 120,
      );

      // The same row sits at the same screen position after the change.
      expect(120 + row * newRowExtent - focal, closeTo(target, 0.001));
    });

    test('anchored offset is clamped to the scrollable range', () {
      expect(
        NexaGridLayout.anchorOffset(
          offset: 0,
          focalOffset: 400,
          oldRowExtent: 100,
          newRowExtent: 60,
          maxOffset: 30,
        ),
        0,
      );
      expect(
        NexaGridLayout.anchorOffset(
          offset: 900,
          focalOffset: 400,
          oldRowExtent: 100,
          newRowExtent: 200,
          maxOffset: 950,
        ),
        950,
      );
    });

    test('a pinch never leaves the readable column range', () {
      for (final scale in [0.1, 0.5, 1.0, 2.0, 10.0, -1.0]) {
        final columns = NexaGridLayout.columnsFor(3, scale);
        expect(columns, greaterThanOrEqualTo(NexaGridLayout.minColumns));
        expect(columns, lessThanOrEqualTo(NexaGridLayout.maxColumns));
      }
    });

    test('scaled offset preserves the relative position', () {
      final target = NexaGridLayout.scaledOffset(
        offset: 500,
        focalOffset: 0,
        oldContentExtent: 2000,
        newContentExtent: 1000,
        maxOffset: 4000,
      );
      expect(target, closeTo(250, 0.001));
    });
  });

  group('NexaStateShape', () {
    Widget host(Widget child, {bool reduce = false}) => MediaQuery(
          data: MediaQueryData(
              disableAnimations: reduce, size: const Size(400, 800)),
          child: MaterialApp(
            theme: AppTheme.light(),
            home: Scaffold(body: Center(child: child)),
          ),
        );

    testWidgets('morphs to the active shape when motion is allowed',
        (tester) async {
      await tester.pumpWidget(
        host(
          const NexaStateShape(
            active: false,
            color: Colors.amber,
            size: 40,
            child: SizedBox.shrink(),
          ),
        ),
      );

      double progress() {
        final box = tester.widget<DecoratedBox>(find.byType(DecoratedBox).last);
        final shape =
            (box.decoration as ShapeDecoration).shape as NexaStateShapeBorder;
        return shape.progress;
      }

      expect(progress(), 0);
      await tester.pumpWidget(
        host(
          const NexaStateShape(
            active: true,
            color: Colors.amber,
            size: 40,
            child: SizedBox.shrink(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(progress(), 1);
    });

    testWidgets('changes shape immediately when motion is reduced',
        (tester) async {
      await tester.pumpWidget(
        host(
          const NexaStateShape(
            active: true,
            color: Colors.amber,
            size: 40,
            child: SizedBox.shrink(),
          ),
          reduce: true,
        ),
      );
      await tester.pump();
      final box = tester.widget<DecoratedBox>(find.byType(DecoratedBox).last);
      final shape =
          (box.decoration as ShapeDecoration).shape as NexaStateShapeBorder;
      expect(shape.progress, 1);
      expect(tester.takeException(), isNull);
    });
  });

  group('grouped surfaces', () {
    Widget host(Widget child) => MaterialApp(
          theme: AppTheme.light(),
          home: Scaffold(body: child),
        );

    testWidgets('rows share one surface and are joined by a 3 dp seam',
        (tester) async {
      await tester.pumpWidget(
        host(
          const NexaCardGroup(
            children: [
              SizedBox(height: 48),
              SizedBox(height: 48),
              SizedBox(height: 48),
            ],
          ),
        ),
      );
      expect(find.byType(NexaCardGroup), findsOneWidget);
      // Two seams for three rows.
      expect(
        find.byWidgetPredicate(
          (widget) => widget is SizedBox && widget.height == 3,
        ),
        findsNWidgets(2),
      );
      expect(tester.takeException(), isNull);
    });

    testWidgets('icon badge exposes its semantic label', (tester) async {
      await tester.pumpWidget(
        host(
          const NexaIconBadge(
            icon: Icons.folder_rounded,
            semanticLabel: 'Folder',
          ),
        ),
      );
      expect(find.bySemanticsLabel('Folder'), findsOneWidget);
    });

    testWidgets('usage bar describes the breakdown for screen readers',
        (tester) async {
      await tester.pumpWidget(
        host(
          const NexaUsageBar(
            total: 100,
            segments: [
              NexaUsageSegment(value: 25, color: Colors.blue, label: 'Photos'),
              NexaUsageSegment(value: 25, color: Colors.green, label: 'Files'),
            ],
          ),
        ),
      );
      expect(find.bySemanticsLabel('Storage use'), findsOneWidget);
      expect(tester.takeException(), isNull);
    });
  });

  test('cookie path stays finite for extreme depths', () {
    final path = nexaStateShapePath(
      const Rect.fromLTWH(0, 0, 24, 24),
      depth: 5,
      rotation: -math.pi / 2,
    );
    expect(path.getBounds().isFinite, isTrue);
  });
}
