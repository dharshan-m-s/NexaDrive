import 'package:flutter/material.dart';
import 'app_colors.dart';
import 'app_dimensions.dart';
import 'app_motion.dart';
import 'app_shape.dart';
import 'app_shadows.dart';

/// Material 3 surface levels.
///   L0: canvas (`surface`)
///   L1: content cards (`surfaceContainerLow`)
///   L2: grouped panels (`surfaceContainer`)
///   L3: floating controls (`surfaceContainerHigh`)
///   L4: modal surfaces (`surfaceContainerHigh`, higher elevation)
enum NexaSurfaceLevel { background, surface, grouped, floating, modal }

/// The single NexaDrive surface primitive.
///
/// Material 3 separates surfaces with tonal roles, not translucency. Only
/// floating and modal levels carry elevation; interactive surfaces use the
/// Material state layer through [InkWell].
class NexaSurface extends StatelessWidget {
  final NexaSurfaceLevel level;
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double? radius;
  final Color? color;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry margin;

  /// Retained for source compatibility; tonal surfaces ignore it.
  final bool useBlur;

  const NexaSurface({
    super.key,
    this.level = NexaSurfaceLevel.surface,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius,
    this.color,
    this.onTap,
    this.onLongPress,
    this.margin = EdgeInsets.zero,
    this.useBlur = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final fill = color ?? _resolveColor(level, scheme);
    final edge = radius ?? _radiusFor(level);
    final interactive = onTap != null || onLongPress != null;

    final shape = RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(edge),
    );

    // Surfaces are separated by tonal roles, not heavy shadows. Material
    // elevation with a dark shadow color painted a hard perimeter around light
    // sheets, so modal and floating surfaces use elevation 0 and no shadow.
    // Dark modal surfaces receive a quiet hairline edge in _borderFor so they
    // stay distinct from the scrim.
    Widget content = Material(
      color: fill,
      surfaceTintColor: Colors.transparent,
      elevation: _elevationFor(level),
      shadowColor: Colors.transparent,
      shape: shape,
      clipBehavior: Clip.antiAlias,
      child: AnimatedContainer(
        duration: AppMotion.resolve(context, AppMotion.fast),
        curve: AppMotion.curveFor(context, AppMotion.standard),
        padding: padding,
        decoration: BoxDecoration(
          border: _borderFor(
            level,
            scheme,
            MediaQuery.maybeHighContrastOf(context) ?? false,
          ),
        ),
        child: child,
      ),
    );

    if (interactive) {
      content = InkWell(
        borderRadius: BorderRadius.circular(edge),
        onTap: onTap,
        onLongPress: onLongPress,
        child: content,
      );
    }

    return Padding(padding: margin, child: content);
  }

  static Color _resolveColor(NexaSurfaceLevel level, ColorScheme scheme) =>
      switch (level) {
        NexaSurfaceLevel.background => scheme.surface,
        NexaSurfaceLevel.surface => scheme.surfaceContainerLow,
        NexaSurfaceLevel.grouped => scheme.surfaceContainer,
        NexaSurfaceLevel.floating => scheme.surfaceContainerHigh,
        NexaSurfaceLevel.modal => scheme.surfaceContainerHigh,
      };

  /// Radius comes from the single [AppShape] scale, never a local number.
  static double _radiusFor(NexaSurfaceLevel level) => switch (level) {
        NexaSurfaceLevel.background => 0,
        NexaSurfaceLevel.surface => AppShape.group,
        NexaSurfaceLevel.grouped => AppShape.group,
        NexaSurfaceLevel.floating => AppShape.medium,
        NexaSurfaceLevel.modal => AppShape.sheet,
      };

  static double _elevationFor(NexaSurfaceLevel level) => switch (level) {
        NexaSurfaceLevel.background ||
        NexaSurfaceLevel.surface ||
        NexaSurfaceLevel.grouped ||
        NexaSurfaceLevel.modal =>
          0,
        NexaSurfaceLevel.floating => AppDimens.elevationLevel3,
      };

  /// Content surfaces are separated by tone, not by outlines.
  ///
  /// A low-contrast edge is kept only when the system asks for high contrast,
  /// where tone alone is not reliably perceivable.
  static Border? _borderFor(
    NexaSurfaceLevel level,
    ColorScheme scheme,
    bool highContrast,
  ) {
    if (highContrast &&
        (level == NexaSurfaceLevel.grouped ||
            level == NexaSurfaceLevel.surface)) {
      return Border.all(color: scheme.outline);
    }
    // A light sheet separates from the scrim with tone alone. Dark sheets need
    // a subtle edge because black scrim and dark surfaces are close in value.
    if (level == NexaSurfaceLevel.modal &&
        scheme.brightness == Brightness.dark) {
      return Border.all(
        color: highContrast
            ? scheme.outline
            : scheme.outlineVariant.withValues(alpha: 0.5),
        width: 1,
      );
    }
    return null;
  }

  /// Exposed for tests that need the resolved tonal fill.
  static List<BoxShadow> shadowFor(
    NexaSurfaceLevel level,
    Brightness brightness,
  ) =>
      switch (level) {
        NexaSurfaceLevel.floating ||
        NexaSurfaceLevel.modal =>
          AppShadows.level3(brightness),
        _ => AppShadows.none,
      };
}

/// Resolves the surface fill color for a level and brightness.
Color nexaSurfaceColor(NexaSurfaceLevel level, Brightness brightness) {
  final scheme = AppColors.scheme(brightness);
  return switch (level) {
    NexaSurfaceLevel.background => scheme.surface,
    NexaSurfaceLevel.surface => scheme.surfaceContainerLow,
    NexaSurfaceLevel.grouped => scheme.surfaceContainer,
    NexaSurfaceLevel.floating => scheme.surfaceContainerHigh,
    NexaSurfaceLevel.modal => scheme.surfaceContainerHigh,
  };
}
