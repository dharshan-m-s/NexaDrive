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
}

/// Builds a rounded polygon: a circle when [depth] is 0, a scalloped
/// "cookie" as [depth] grows.
///
/// Points alternate between the outer and inner radius, and each corner is
/// rounded by curving through the midpoint of its edges. This is the Flutter
/// equivalent of the `Morph` + `MaterialShapes` idea used by ii-tools: the
/// same path is reused for every frame of a state animation.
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
  final center = rect.center;
  final outer = rect.shortestSide / 2;
  final inner = outer * (1 - clampedDepth);
  final count = math.max(6, sides * 2);
  final points = <Offset>[];
  for (var i = 0; i < count; i++) {
    final angle = rotation + i * 2 * math.pi / count;
    final radius = i.isEven ? outer : inner;
    points.add(
      Offset(
        center.dx + math.cos(angle) * radius,
        center.dy + math.sin(angle) * radius,
      ),
    );
  }
  final path = Path();
  Offset midpoint(Offset a, Offset b) =>
      Offset((a.dx + b.dx) / 2, (a.dy + b.dy) / 2);
  final start = midpoint(points.last, points.first);
  path.moveTo(start.dx, start.dy);
  for (var i = 0; i < points.length; i++) {
    final point = points[i];
    final next = points[(i + 1) % points.length];
    final end = midpoint(point, next);
    path.quadraticBezierTo(point.dx, point.dy, end.dx, end.dy);
  }
  path.close();
  return path;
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
