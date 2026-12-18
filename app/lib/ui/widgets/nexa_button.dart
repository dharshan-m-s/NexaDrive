import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../core/design/app_colors.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_expressive.dart';

/// Central action variants used by every NexaDrive screen.
enum NexaActionVariant { primary, tonal, dashed, text, destructive, icon }

/// Action button families:
///
/// 1. Primary filled pill — blue, 56 dp high for major actions.
/// 2. Secondary tonal pill — neutral raised surface.
/// 3. Dashed-outline pill — real dashed painter, no solid border.
/// 4. Text action — quiet blue text.
/// 5. Destructive filled pill — strong red.
/// 6. Icon-only circular action.
class NexaActionButton extends StatelessWidget {
  const NexaActionButton({
    super.key,
    required this.variant,
    required this.onPressed,
    this.label,
    this.child,
    this.icon,
    this.fullWidth = false,
    this.isLoading = false,
    this.tooltip,
    this.tone,
    this.foregroundColor,
    this.backgroundColor,
    this.padding,
  });

  final NexaActionVariant variant;
  final VoidCallback? onPressed;
  final String? label;
  final Widget? child;
  final IconData? icon;
  final bool fullWidth;
  final bool isLoading;
  final String? tooltip;
  final NexaTone? tone;
  final Color? foregroundColor;
  final Color? backgroundColor;
  final EdgeInsetsGeometry? padding;

  Widget _content(Color color) {
    if (isLoading) {
      return SizedBox(
        width: AppDimens.iconSmall,
        height: AppDimens.iconSmall,
        child: CircularProgressIndicator(strokeWidth: 2, color: color),
      );
    }
    final text = child ??
        (label == null
            ? null
            : Text(
                label!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                textAlign: TextAlign.center,
              ));
    if (icon == null) return text ?? const SizedBox.shrink();
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Icon(icon, size: AppDimens.iconSmall),
        if (text != null) ...[
          const SizedBox(width: AppDimens.space8),
          Flexible(child: text),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final brightness = scheme.brightness;
    final height = AppDimens.touchTargetLarge;
    final minSize = Size(fullWidth ? double.infinity : 64, height);
    final styleText = AppTextStyle.resolve(context, AppTextStyle.labelLarge);

    switch (variant) {
      case NexaActionVariant.primary:
        final bg = backgroundColor ?? AppColors.blueFor(brightness);
        final fg = foregroundColor ?? AppColors.onBlue;
        final button = FilledButton(
          onPressed: isLoading ? null : onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: fg,
            disabledBackgroundColor: bg.withValues(alpha: 0.32),
            disabledForegroundColor: fg.withValues(alpha: 0.72),
            minimumSize: minSize,
            padding: padding ??
                const EdgeInsets.symmetric(horizontal: AppDimens.space24),
            shape: const StadiumBorder(),
            textStyle: styleText,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: _content(fg),
        );
        return fullWidth
            ? SizedBox(width: double.infinity, child: button)
            : button;

      case NexaActionVariant.tonal:
        final bg = backgroundColor ??
            (tone == null
                ? scheme.surfaceContainerHigh
                : nexaToneColors(tone!, scheme).container);
        final fg = foregroundColor ??
            (tone == null
                ? scheme.onSurface
                : nexaToneColors(tone!, scheme).content);
        final button = FilledButton(
          onPressed: isLoading ? null : onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: fg,
            disabledBackgroundColor: bg.withValues(alpha: 0.4),
            disabledForegroundColor: fg.withValues(alpha: 0.55),
            minimumSize: minSize,
            padding: padding ??
                const EdgeInsets.symmetric(horizontal: AppDimens.space24),
            shape: const StadiumBorder(),
            textStyle: styleText,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: _content(fg),
        );
        return fullWidth
            ? SizedBox(width: double.infinity, child: button)
            : button;

      case NexaActionVariant.dashed:
        final fg = foregroundColor ?? scheme.onSurface;
        final dashColor = backgroundColor == null && tone == null
            ? scheme.outline
            : (backgroundColor ?? nexaToneColors(tone!, scheme).container);
        final control = _NexaDashedAction(
          onPressed: isLoading ? null : onPressed,
          foreground: fg,
          dashColor: dashColor,
          minHeight: height,
          padding: padding ??
              const EdgeInsets.symmetric(horizontal: AppDimens.space24),
          child: _content(fg),
        );
        return fullWidth
            ? SizedBox(width: double.infinity, child: control)
            : control;

      case NexaActionVariant.text:
        final fg = foregroundColor ??
            (tone == null
                ? AppColors.blueFor(brightness)
                : nexaToneColors(tone!, scheme).content);
        final button = TextButton(
          onPressed: isLoading ? null : onPressed,
          style: TextButton.styleFrom(
            foregroundColor: fg,
            minimumSize:
                Size(fullWidth ? double.infinity : 48, AppDimens.touchTarget),
            padding: padding ??
                const EdgeInsets.symmetric(
                  horizontal: AppDimens.space16,
                  vertical: AppDimens.space8,
                ),
            shape: const StadiumBorder(),
            textStyle: styleText,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: _content(fg),
        );
        return fullWidth
            ? SizedBox(width: double.infinity, child: button)
            : button;

      case NexaActionVariant.destructive:
        final bg = backgroundColor ?? AppColors.destructiveFor(brightness);
        final fg = foregroundColor ?? AppColors.onDestructive;
        final button = FilledButton(
          onPressed: isLoading ? null : onPressed,
          style: FilledButton.styleFrom(
            backgroundColor: bg,
            foregroundColor: fg,
            disabledBackgroundColor: bg.withValues(alpha: 0.38),
            disabledForegroundColor: fg.withValues(alpha: 0.72),
            minimumSize: minSize,
            padding: padding ??
                const EdgeInsets.symmetric(horizontal: AppDimens.space24),
            shape: const StadiumBorder(),
            textStyle: styleText,
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          ),
          child: _content(fg),
        );
        return fullWidth
            ? SizedBox(width: double.infinity, child: button)
            : button;

      case NexaActionVariant.icon:
        return IconButton(
          onPressed: onPressed,
          tooltip: tooltip,
          icon: Icon(icon, size: AppDimens.iconMedium),
          style: IconButton.styleFrom(
            backgroundColor: backgroundColor ??
                (tone == null
                    ? scheme.surfaceContainerHigh
                    : nexaToneColors(tone!, scheme).container),
            foregroundColor: foregroundColor ??
                (tone == null
                    ? scheme.onSurface
                    : nexaToneColors(tone!, scheme).content),
            disabledBackgroundColor: scheme.surfaceContainerLow,
            disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
            minimumSize:
                const Size(AppDimens.touchTarget, AppDimens.touchTarget),
            shape: const CircleBorder(),
          ),
        );
    }
  }
}

/// A custom pill button that draws a real dashed outline.
class _NexaDashedAction extends StatelessWidget {
  const _NexaDashedAction({
    required this.onPressed,
    required this.foreground,
    required this.dashColor,
    required this.minHeight,
    required this.padding,
    required this.child,
  });

  final VoidCallback? onPressed;
  final Color foreground;
  final Color dashColor;
  final double minHeight;
  final EdgeInsetsGeometry padding;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    final fg = enabled ? foreground : foreground.withValues(alpha: 0.45);
    final edge = enabled ? dashColor : dashColor.withValues(alpha: 0.45);
    final radius = minHeight / 2;

    return Semantics(
      button: true,
      enabled: enabled,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          customBorder: const StadiumBorder(),
          child: ConstrainedBox(
            constraints: BoxConstraints(minHeight: minHeight),
            child: CustomPaint(
              painter: NexaDashedBorderPainter(
                color: edge,
                radius: radius,
                strokeWidth: 1.4,
              ),
              child: DefaultTextStyle.merge(
                style: AppTextStyle.resolve(context, AppTextStyle.labelLarge)
                    .copyWith(color: fg),
                child: Padding(
                  padding: padding,
                  child: Center(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: IconTheme.merge(
                      data: IconThemeData(color: fg),
                      child: DefaultTextStyle.merge(
                        style: TextStyle(color: fg),
                        child: child,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Paints a dashed rounded-rectangle outline using real path metrics.
class NexaDashedBorderPainter extends CustomPainter {
  const NexaDashedBorderPainter({
    required this.color,
    this.radius = AppShape.pill,
    this.strokeWidth = 1.4,
    this.dashLength = 7,
    this.gapLength = 5,
  });

  final Color color;
  final double radius;
  final double strokeWidth;
  final double dashLength;
  final double gapLength;

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = strokeWidth
      ..strokeCap = StrokeCap.round;
    final rrect = RRect.fromRectAndRadius(
      Offset.zero & size,
      Radius.circular(math.min(radius, size.shortestSide / 2)),
    );
    final path = Path()..addRRect(rrect);
    for (final metric in path.computeMetrics()) {
      var distance = 0.0;
      while (distance < metric.length) {
        final end = math.min(distance + dashLength, metric.length);
        canvas.drawPath(metric.extractPath(distance, end), paint);
        distance = end + gapLength;
      }
    }
  }

  @override
  bool shouldRepaint(covariant NexaDashedBorderPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.radius != radius ||
      oldDelegate.strokeWidth != strokeWidth ||
      oldDelegate.dashLength != dashLength ||
      oldDelegate.gapLength != gapLength;
}

/// Primary filled button — most prominent action (blue pill, 56 dp).
class NexaFilledButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  final bool isLoading;
  final bool fullWidth;
  final EdgeInsetsGeometry? padding;

  const NexaFilledButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.isLoading = false,
    this.fullWidth = false,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = scheme.brightness;
    final fg = AppColors.onBlue;

    Widget buttonChild = isLoading
        ? SizedBox(
            width: AppDimens.iconSmall,
            height: AppDimens.iconSmall,
            child: CircularProgressIndicator(strokeWidth: 2, color: fg),
          )
        : (icon != null
            ? Row(
                mainAxisSize: MainAxisSize.min,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  IconTheme.merge(
                    data: IconThemeData(color: fg),
                    child: icon!,
                  ),
                  const SizedBox(width: AppDimens.space8),
                  Flexible(child: child),
                ],
              )
            : child);

    final button = FilledButton(
      onPressed: isLoading ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: AppColors.blueFor(brightness),
        foregroundColor: fg,
        disabledBackgroundColor:
            AppColors.blueFor(brightness).withValues(alpha: 0.32),
        disabledForegroundColor: fg.withValues(alpha: 0.72),
        minimumSize:
            Size(fullWidth ? double.infinity : 64, AppDimens.touchTargetLarge),
        padding: padding ??
            const EdgeInsets.symmetric(horizontal: AppDimens.space24),
        shape: const StadiumBorder(),
        textStyle: AppTextStyle.resolve(context, AppTextStyle.labelLarge),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: buttonChild,
    );

    return fullWidth ? SizedBox(width: double.infinity, child: button) : button;
  }
}

/// Secondary dashed-outline pill button.
class NexaOutlinedButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  final bool fullWidth;
  final Color? borderColor;
  final Color? foregroundColor;
  final EdgeInsetsGeometry? padding;

  const NexaOutlinedButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.fullWidth = false,
    this.borderColor,
    this.foregroundColor,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = foregroundColor ?? scheme.onSurface;
    final dash = borderColor ?? scheme.outline;

    Widget buttonChild = icon != null
        ? Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              IconTheme.merge(data: IconThemeData(color: fg), child: icon!),
              const SizedBox(width: AppDimens.space8),
              Flexible(child: child),
            ],
          )
        : child;

    final control = _NexaDashedAction(
      onPressed: onPressed,
      foreground: fg,
      dashColor: dash,
      minHeight: AppDimens.touchTargetLarge,
      padding:
          padding ?? const EdgeInsets.symmetric(horizontal: AppDimens.space24),
      child: buttonChild,
    );

    return fullWidth
        ? SizedBox(width: double.infinity, child: control)
        : control;
  }
}

/// Tertiary text button. Follows the central blue action colour.
class NexaTextButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget child;
  final Widget? icon;
  final Color? foregroundColor;
  final EdgeInsetsGeometry? padding;

  const NexaTextButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.icon,
    this.foregroundColor,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = foregroundColor ?? AppColors.blueFor(scheme.brightness);

    Widget buttonChild = icon != null
        ? Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              icon!,
              const SizedBox(width: AppDimens.space8),
              Flexible(child: child),
            ],
          )
        : child;

    return TextButton(
      onPressed: onPressed,
      style: TextButton.styleFrom(
        foregroundColor: fg,
        padding: padding ??
            const EdgeInsets.symmetric(
              horizontal: AppDimens.space16,
              vertical: AppDimens.space8,
            ),
        minimumSize: const Size(48, AppDimens.touchTarget),
        shape: const StadiumBorder(),
        textStyle: AppTextStyle.resolve(context, AppTextStyle.labelLarge),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: buttonChild,
    );
  }
}

/// Destructive filled button (strong red surface, white ink).
class NexaDestructiveButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final Widget child;
  final bool isLoading;
  final bool fullWidth;

  const NexaDestructiveButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.isLoading = false,
    this.fullWidth = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = AppColors.destructiveFor(scheme.brightness);

    final button = FilledButton(
      onPressed: isLoading ? null : onPressed,
      style: FilledButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: AppColors.onDestructive,
        disabledBackgroundColor: bg.withValues(alpha: 0.38),
        disabledForegroundColor:
            AppColors.onDestructive.withValues(alpha: 0.72),
        minimumSize:
            Size(fullWidth ? double.infinity : 64, AppDimens.touchTargetLarge),
        padding: const EdgeInsets.symmetric(horizontal: AppDimens.space24),
        shape: const StadiumBorder(),
        textStyle: AppTextStyle.resolve(context, AppTextStyle.labelLarge),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
      child: isLoading
          ? SizedBox(
              width: AppDimens.iconSmall,
              height: AppDimens.iconSmall,
              child: CircularProgressIndicator(
                strokeWidth: 2,
                color: AppColors.onDestructive,
              ),
            )
          : child,
    );

    return fullWidth ? SizedBox(width: double.infinity, child: button) : button;
  }
}

/// Icon button with proper touch target.
class NexaIconButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final IconData icon;
  final String? tooltip;
  final Color? color;
  final Color? backgroundColor;
  final double size;
  final bool isSelected;

  const NexaIconButton({
    super.key,
    required this.onPressed,
    required this.icon,
    this.tooltip,
    this.color,
    this.backgroundColor,
    this.size = AppDimens.iconMedium,
    this.isSelected = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = color ?? scheme.onSurfaceVariant;
    final bg = backgroundColor ??
        (isSelected ? scheme.primaryContainer : Colors.transparent);

    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: size, color: fg),
      style: IconButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        minimumSize: const Size(AppDimens.touchTarget, AppDimens.touchTarget),
        padding: const EdgeInsets.all(AppDimens.space8),
        shape: const CircleBorder(),
      ),
    );
  }
}

/// Standard back affordance for a pushed NexaDrive page.
class NexaBackButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final IconData icon;

  const NexaBackButton({
    super.key,
    this.onPressed,
    this.icon = Icons.arrow_back_rounded,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return IconButton(
      tooltip: MaterialLocalizations.of(context).backButtonTooltip,
      onPressed: onPressed ?? () => Navigator.of(context).maybePop(),
      icon: Icon(icon, color: scheme.onSurface),
      style: IconButton.styleFrom(
        backgroundColor: scheme.surfaceContainerHigh,
        foregroundColor: scheme.onSurface,
        iconSize: AppDimens.iconMedium,
        minimumSize: const Size(AppDimens.touchTarget, AppDimens.touchTarget),
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
      ),
    );
  }
}

/// Filled icon button (for primary actions in toolbars).
class NexaFilledIconButton extends StatelessWidget {
  final VoidCallback? onPressed;
  final IconData icon;
  final String? tooltip;
  final Color? backgroundColor;
  final Color? foregroundColor;

  const NexaFilledIconButton({
    super.key,
    required this.onPressed,
    required this.icon,
    this.tooltip,
    this.backgroundColor,
    this.foregroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final bg = backgroundColor ?? AppColors.blueFor(scheme.brightness);
    final fg = foregroundColor ?? AppColors.onBlue;

    return IconButton.filled(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: AppDimens.iconMedium, color: fg),
      style: IconButton.styleFrom(
        backgroundColor: bg,
        foregroundColor: fg,
        minimumSize: const Size(AppDimens.touchTarget, AppDimens.touchTarget),
        padding: const EdgeInsets.all(AppDimens.space8),
        shape: const CircleBorder(),
      ),
    );
  }
}

/// Material 3 segmented button, themed with the seeded secondary container.
class NexaSegmentedControl<T> extends StatelessWidget {
  final Map<T, Widget> children;
  final T selected;
  final ValueChanged<T> onChanged;
  final Color? selectedColor;
  final Color? unselectedColor;

  const NexaSegmentedControl({
    super.key,
    required this.children,
    required this.selected,
    required this.onChanged,
    this.selectedColor,
    this.unselectedColor,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SegmentedButton<T>(
      segments: children.entries.map((entry) {
        return ButtonSegment<T>(
          value: entry.key,
          label: entry.value,
          icon: entry.value is! Icon ? null : entry.value as Icon?,
        );
      }).toList(),
      selected: {selected},
      onSelectionChanged: (Set<T> newSelection) {
        onChanged(newSelection.first);
      },
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return selectedColor ?? scheme.primaryContainer;
          }
          return Colors.transparent;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return scheme.onPrimaryContainer;
          }
          return unselectedColor ?? scheme.onSurfaceVariant;
        }),
        side: const WidgetStatePropertyAll(BorderSide.none),
        shape: const WidgetStatePropertyAll(StadiumBorder()),
        minimumSize: const WidgetStatePropertyAll(
          Size(64, AppDimens.touchTarget),
        ),
        textStyle: const WidgetStatePropertyAll(AppTextStyle.labelLarge),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(
            horizontal: AppDimens.space16,
            vertical: AppDimens.space8,
          ),
        ),
      ),
      showSelectedIcon: false,
    );
  }
}

/// A header action button in the NexaDrive masthead style: a quiet circular
/// `surfaceContainerHigh` tonal button.
class NexaHeaderIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color? foreground;

  const NexaHeaderIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    this.onPressed,
    this.foreground,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      icon: Icon(icon, size: AppDimens.iconMedium),
      style: IconButton.styleFrom(
        backgroundColor: scheme.surfaceContainerHigh,
        foregroundColor: foreground ?? scheme.onSurface,
        disabledBackgroundColor: scheme.surfaceContainerLow,
        disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
        minimumSize: const Size(AppDimens.touchTarget, AppDimens.touchTarget),
        padding: EdgeInsets.zero,
        shape: const CircleBorder(),
      ),
    );
  }
}
