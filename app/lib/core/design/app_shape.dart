import 'dart:math' as math;

import 'package:flutter/material.dart';

/// NexaDrive shape vocabulary — the single authoritative shape scale.
///
/// The reference is Material 3 Expressive as used by ii-tools: related rows
/// join inside one shape, feature surfaces carry a larger radius, and a small
/// "state shape" morphs between a circle and a scalloped cookie when something
/// becomes active. Shape always means something; it is never decoration.
///
/// Every radius in the app resolves from here. `AppDimens.radius*` are kept as
/// aliases over these roles so older widget code still compiles without
/// introducing a second scale.
abstract final class AppShape {
  /// 4 dp — tiny marks and selection dots.
  static const double extraSmall = 4;

  /// 8 dp — compact inner marks and the seam radius inside a group
  /// (ii-tools `Radius.join`).
  static const double join = 8;
  static const double small = join;

  /// 14 dp — document artwork and tight containers.
  static const double standard = 14;

  /// 16 dp — compact controls: badges, chips, thumbnails, grid tiles.
  static const double control = 16;
  static const double tile = control;

  /// 20 dp — grouped surfaces, floating controls and popups.
  static const double medium = 20;
  static const double popup = medium;

  /// 28 dp — outer radius of a grouped card (ii-tools `Radius.row`).
  static const double group = 28;

  /// 32 dp — sheets and modal panels.
  static const double sheet = 32;

  /// 36 dp — standalone expressive feature card (ii-tools `Radius.card`) and
  /// dialogs, hero panels.
  static const double card = 36;
  static const double dialog = group;

  /// 999 dp — a capsule.
  static const double pill = 999;

  /// The corner radius used by grouped rows.
  static BorderRadius get joinRadius => BorderRadius.circular(join);

  /// A rounded rectangle at a named role radius.
  static BorderRadius radius(double value) => BorderRadius.circular(value);

  /// The rounded-rectangle border used by grouped outer surfaces.
  static RoundedRectangleBorder groupedBorder() =>
      RoundedRectangleBorder(borderRadius: BorderRadius.circular(group));

  /// Resolves the corner radii of one inner row inside a grouped surface.
  ///
  /// [outerRadius] is the outer panel radius and [padding] is its resolved
  /// inset. Outer-facing corners follow the inset outer contour, so the band
  /// between the two shapes keeps an even thickness. Internal corners use
  /// [internalRadius] ([join] by default) so stacked rows read as joined.
  static BorderRadius groupedRowRadius({
    required double outerRadius,
    required EdgeInsets padding,
    required bool isFirst,
    required bool isLast,
    double internalRadius = join,
  }) {
    double outerCorner(double insetA, double insetB) {
      final radius = outerRadius - math.max(insetA, insetB);
      return radius.clamp(0.0, outerRadius).toDouble();
    }

    final inner = internalRadius.clamp(0.0, outerRadius).toDouble();
    return BorderRadius.only(
      topLeft: Radius.circular(
        isFirst ? outerCorner(padding.left, padding.top) : inner,
      ),
      topRight: Radius.circular(
        isFirst ? outerCorner(padding.right, padding.top) : inner,
      ),
      bottomLeft: Radius.circular(
        isLast ? outerCorner(padding.left, padding.bottom) : inner,
      ),
      bottomRight: Radius.circular(
        isLast ? outerCorner(padding.right, padding.bottom) : inner,
      ),
    );
  }
}

/// Builds a smooth closed polar path through [radius] samples.
///
/// The polar function returns a radius multiplier (1 = the base radius).
/// Samples are joined with Catmull-Rom cubic segments, so a scalloped contour
/// stays organic and rounded instead of reading as a jagged polygon.
Path _nexaSmoothPolarPath(
  Rect rect,
  double Function(double angle) radius, {
  int samples = 144,
}) {
  final center = rect.center;
  final base = rect.shortestSide / 2;
  final points = <Offset>[];
  for (var i = 0; i < samples; i++) {
    final angle = -math.pi / 2 + i * 2 * math.pi / samples;
    final r = base * radius(angle);
    points.add(
      Offset(
        center.dx + math.cos(angle) * r,
        center.dy + math.sin(angle) * r,
      ),
    );
  }
  final path = Path()..moveTo(points.first.dx, points.first.dy);
  for (var i = 0; i < samples; i++) {
    final p0 = points[(i - 1 + samples) % samples];
    final p1 = points[i];
    final p2 = points[(i + 1) % samples];
    final p3 = points[(i + 2) % samples];
    final c1 = Offset(
      p1.dx + (p2.dx - p0.dx) / 6,
      p1.dy + (p2.dy - p0.dy) / 6,
    );
    final c2 = Offset(
      p2.dx - (p3.dx - p1.dx) / 6,
      p2.dy - (p3.dy - p1.dy) / 6,
    );
    path.cubicTo(c1.dx, c1.dy, c2.dx, c2.dy, p2.dx, p2.dy);
  }
  path.close();
  return path;
}

/// Smooth scallop radius: a circle when [depth] is 0, a rounded cookie as
/// [depth] grows. [lobes] is the number of soft petals.
double _nexaScallopRadius(
  double angle, {
  required int lobes,
  required double depth,
  required double rotation,
}) {
  final wave = 0.5 + 0.5 * math.cos(lobes * (angle - rotation));
  return 1 - depth * wave;
}

/// Builds a rounded scalloped shape: a circle when [depth] is 0, a scalloped
/// "cookie" as [depth] grows.
///
/// The same path is reused for every frame of a state animation, so circle
/// and scallop morph through real intermediate contours.
Path nexaStateShapePath(
  Rect rect, {
  int sides = 9,
  double depth = 0,
  double rotation = -math.pi / 2,
}) {
  final clampedDepth = depth.clamp(0.0, 0.4).toDouble();
  if (clampedDepth == 0) {
    return Path()..addOval(rect);
  }
  final lobes = math.max(6, sides);
  return _nexaSmoothPolarPath(
    rect,
    (angle) => _nexaScallopRadius(
      angle,
      lobes: lobes,
      depth: clampedDepth,
      rotation: rotation,
    ),
    samples: (lobes * 14).clamp(96, 240),
  );
}

/// A deep scalloped flower: 9–12 rounded lobes with a pronounced petal cut.
Path nexaFlowerPath(
  Rect rect, {
  int lobes = 10,
  double depth = 0.28,
  double rotation = -math.pi / 2,
}) {
  final clamped = depth.clamp(0.0, 0.4).toDouble();
  final count = math.max(6, lobes);
  return _nexaSmoothPolarPath(
    rect,
    (angle) => _nexaScallopRadius(
      angle,
      lobes: count,
      depth: clamped,
      rotation: rotation,
    ),
    samples: (count * 16).clamp(112, 260),
  );
}

/// A soft burst: many small rounded rays around a solid core.
Path nexaBurstPath(
  Rect rect, {
  int points = 12,
  double depth = 0.18,
  double rotation = -math.pi / 2,
}) {
  final clamped = depth.clamp(0.0, 0.4).toDouble();
  final count = math.max(8, points);
  return _nexaSmoothPolarPath(
    rect,
    (angle) {
      final wave = 0.5 + 0.5 * math.cos(count * (angle - rotation));
      // A rounded ray tip: the wave is sharpened slightly but stays smooth.
      return 1 - clamped * math.pow(wave, 0.72);
    },
    samples: (count * 12).clamp(120, 240),
  );
}

/// A low-frequency organic blob for decorative backgrounds.
Path nexaOrganicBlobPath(
  Rect rect, {
  double amount = 0.1,
  double phase = 0,
}) {
  final safe = amount.clamp(0.0, 0.2).toDouble();
  return _nexaSmoothPolarPath(
    rect,
    (angle) =>
        1 +
        safe * math.sin(2 * angle + phase) +
        safe * 0.7 * math.cos(3 * angle - phase * 0.6) +
        safe * 0.45 * math.sin(5 * angle + phase * 1.4),
    samples: 160,
  );
}

/// A [ShapeBorder] whose scallop depth can be animated.
///
/// `progress` 0 draws a circle; 1 draws the full cookie. Everything between
/// is a real intermediate shape, so a selected badge grows its notches
/// instead of snapping between two outlines.
@immutable
class NexaStateShapeBorder extends ShapeBorder {
  const NexaStateShapeBorder({
    this.sides = 9,
    this.progress = 0,
    this.depth = 0.16,
    this.rotation = -math.pi / 2,
  });

  final int sides;

  /// 0 = circle, 1 = fully scalloped.
  final double progress;

  /// How deep the notches cut into the circle at [progress] 1.
  final double depth;

  final double rotation;

  @override
  EdgeInsetsGeometry get dimensions => EdgeInsets.zero;

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) =>
      getOuterPath(rect, textDirection: textDirection);

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) =>
      nexaStateShapePath(
        rect,
        sides: sides,
        depth: depth * progress,
        rotation: rotation,
      );

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {}

  @override
  ShapeBorder scale(double t) => NexaStateShapeBorder(
        sides: sides,
        progress: progress,
        depth: depth,
        rotation: rotation,
      );

  @override
  ShapeBorder? lerpFrom(ShapeBorder? a, double t) {
    if (a is NexaStateShapeBorder) {
      return NexaStateShapeBorder(
        sides: sides,
        progress: a.progress + (progress - a.progress) * t,
        depth: a.depth + (depth - a.depth) * t,
        rotation: rotation,
      );
    }
    return super.lerpFrom(a, t);
  }

  @override
  ShapeBorder? lerpTo(ShapeBorder? b, double t) {
    if (b is NexaStateShapeBorder) {
      return NexaStateShapeBorder(
        sides: sides,
        progress: progress + (b.progress - progress) * t,
        depth: depth + (b.depth - depth) * t,
        rotation: rotation,
      );
    }
    return super.lerpTo(b, t);
  }
}
