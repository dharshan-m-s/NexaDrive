import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/design/app_shape.dart';

/// The organic shape vocabulary used behind expressive icons, illustrations
/// and decorative backgrounds.
enum NexaOrganicKind { circle, softScallop, deepFlower, softBurst, blob }

/// Paints one organic shape from the [AppShape] vocabulary.
///
/// This is a presentation primitive: it draws the path and centres [child].
/// State morphs still use [NexaStateShape]; this widget is for decorative
/// emphasis (feature cards, status heroes, means of illustration).
class NexaOrganicShape extends StatelessWidget {
  const NexaOrganicShape({
    super.key,
    required this.kind,
    required this.color,
    this.size = 64,
    this.child,
    this.rotation = -math.pi / 2,
    this.sides = 10,
    this.depth,
    this.phase = 0,
    this.semanticLabel,
  });

  final NexaOrganicKind kind;
  final Color color;
  final double size;
  final Widget? child;
  final double rotation;
  final int sides;
  final double? depth;
  final double phase;
  final String? semanticLabel;

  Path _path(Rect rect) {
    return switch (kind) {
      NexaOrganicKind.circle => Path()..addOval(rect),
      NexaOrganicKind.softScallop => nexaStateShapePath(
          rect,
          sides: sides,
          depth: depth ?? 0.14,
          rotation: rotation,
        ),
      NexaOrganicKind.deepFlower => nexaFlowerPath(
          rect,
          lobes: sides,
          depth: depth ?? 0.28,
          rotation: rotation,
        ),
      NexaOrganicKind.softBurst => nexaBurstPath(
          rect,
          points: sides,
          depth: depth ?? 0.18,
          rotation: rotation,
        ),
      NexaOrganicKind.blob => nexaOrganicBlobPath(
          rect,
          amount: depth ?? 0.1,
          phase: phase,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final painted = CustomPaint(
      size: Size.square(size),
      painter: _NexaOrganicPainter(pathBuilder: _path, color: color),
      child: child == null
          ? null
          : SizedBox(
              width: size,
              height: size,
              child: Center(child: child),
            ),
    );
    if (semanticLabel == null) {
      return ExcludeSemantics(child: painted);
    }
    return Semantics(label: semanticLabel, child: painted);
  }
}

class _NexaOrganicPainter extends CustomPainter {
  const _NexaOrganicPainter({required this.pathBuilder, required this.color});

  final Path Function(Rect rect) pathBuilder;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill
      ..isAntiAlias = true;
    canvas.drawPath(
      pathBuilder(Offset.zero & size),
      paint,
    );
  }

  @override
  bool shouldRepaint(covariant _NexaOrganicPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.pathBuilder != pathBuilder;
}

/// A large, quiet decorative shape for a feature panel or status hero.
///
/// It never intercepts input and is excluded from semantics.
class NexaDecorativeShape extends StatelessWidget {
  const NexaDecorativeShape({
    super.key,
    required this.kind,
    required this.color,
    this.size = 180,
    this.opacity = 0.16,
    this.rotation = -math.pi / 2,
    this.sides = 10,
    this.depth,
    this.phase = 0,
  });

  final NexaOrganicKind kind;
  final Color color;
  final double size;
  final double opacity;
  final double rotation;
  final int sides;
  final double? depth;
  final double phase;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: ExcludeSemantics(
        child: Opacity(
          opacity: opacity,
          child: NexaOrganicShape(
            kind: kind,
            color: color,
            size: size,
            rotation: rotation,
            sides: sides,
            depth: depth,
            phase: phase,
          ),
        ),
      ),
    );
  }
}
