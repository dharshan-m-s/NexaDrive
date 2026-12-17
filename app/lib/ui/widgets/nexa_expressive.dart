import 'package:flutter/material.dart';

import '../../core/design/app_dimensions.dart';
import '../../core/design/app_motion.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import '../../core/design/nexa_surfaces.dart';

/// Which tonal family tints a badge or a tile.
///
/// The same four families are used everywhere, so "primary means active",
/// "error means destructive" and "tertiary means attention" stay learnable.
enum NexaTone { primary, secondary, tertiary, error, neutral }

/// The container/content pair for a tone, from the Material roles.
({Color container, Color content}) nexaToneColors(
  NexaTone tone,
  ColorScheme scheme,
) =>
    switch (tone) {
      NexaTone.primary => (
          container: scheme.primaryContainer,
          content: scheme.onPrimaryContainer,
        ),
      NexaTone.secondary => (
          container: scheme.secondaryContainer,
          content: scheme.onSecondaryContainer,
        ),
      NexaTone.tertiary => (
          container: scheme.tertiaryContainer,
          content: scheme.onTertiaryContainer,
        ),
      NexaTone.error => (
          container: scheme.errorContainer,
          content: scheme.onErrorContainer,
        ),
      NexaTone.neutral => (
          container: scheme.surfaceContainerHighest,
          content: scheme.onSurfaceVariant,
        ),
    };

/// A shape that *is* the state: a circle while idle, a scalloped cookie while
/// active.
///
/// This is NexaDrive's version of the `StateShape` used by ii-tools. The
/// morph only runs when the state changes and it collapses to an instant change
/// when motion is reduced.
class NexaStateShape extends StatelessWidget {
  const NexaStateShape({
    super.key,
    required this.active,
    required this.color,
    required this.child,
    this.size = AppDimens.iconTile,
    this.sides = 9,
    this.semanticLabel,
  });

  final bool active;
  final Color color;
  final Widget child;
  final double size;
  final int sides;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.resolveStateChange(context, AppMotion.normal);
    final curve = AppMotion.curveFor(context, AppMotion.fluid);
    Widget shape(double progress) => SizedBox(
          width: size,
          height: size,
          child: DecoratedBox(
            decoration: ShapeDecoration(
              color: color,
              shape: NexaStateShapeBorder(sides: sides, progress: progress),
            ),
            child: Center(child: child),
          ),
        );

    final content = duration == Duration.zero
        ? shape(active ? 1 : 0)
        : TweenAnimationBuilder<double>(
            tween: Tween<double>(end: active ? 1 : 0),
            duration: duration,
            curve: curve,
            builder: (context, value, _) => shape(value),
          );

    return Semantics(
      container: true,
      label: semanticLabel,
      child: content,
    );
  }
}

/// A glyph in a tinted shape: the leading mark of every row and tile.
///
/// Primary is the active family, exactly as in the reference: an active badge
/// is scalloped, an inactive one is a plain circle.
class NexaIconBadge extends StatelessWidget {
  const NexaIconBadge({
    super.key,
    required this.icon,
    this.tone = NexaTone.secondary,
    this.active = false,
    this.size = AppDimens.iconTile,
    this.iconSize = AppDimens.iconMedium,
    this.semanticLabel,
  });

  final IconData icon;
  final NexaTone tone;
  final bool active;
  final double size;
  final double iconSize;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The neutral family is the quiet field (ii-tools Tint.SECONDARY =
    // Layer.field with onSurface content). Only a primary/active badge earns
    // the bright container and the scalloped shape, so rows stay calm and the
    // active state stands out.
    final colors = tone == NexaTone.secondary
        ? (
            container: scheme.surfaceContainerHighest,
            content: scheme.onSurface,
          )
        : nexaToneColors(tone, scheme);
    return NexaStateShape(
      active: active,
      color: colors.container,
      size: size,
      semanticLabel: semanticLabel,
      child: Icon(icon, size: iconSize, color: colors.content),
    );
  }
}

/// A standalone expressive card.
///
/// One tonal fill, one radius, no outline. The fill is a Material container
/// role, so the card adapts to light, dark, high contrast and dynamic colour
/// without any screen-level styling.
class NexaExpressiveCard extends StatelessWidget {
  const NexaExpressiveCard({
    super.key,
    required this.child,
    this.tone,
    this.padding = const EdgeInsets.all(AppDimens.space16),
    this.radius = AppShape.card,
    this.onTap,
    this.onLongPress,
    this.selected = false,
    this.semanticLabel,
  });

  final Widget child;
  final NexaTone? tone;
  final EdgeInsetsGeometry padding;
  final double radius;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;

  /// Selected cards use the primary container, matching the rest of the app.
  final bool selected;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final resolvedTone = selected ? NexaTone.primary : tone;
    final fill = resolvedTone == null
        ? scheme.surfaceContainer
        : nexaToneColors(resolvedTone, scheme).container;

    final card = Material(
      color: fill,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
      child: Padding(padding: padding, child: child),
    );

    final interactive = onTap != null || onLongPress != null;
    final content = interactive
        ? InkWell(
            onTap: onTap,
            onLongPress: onLongPress,
            child: card,
          )
        : card;

    return Semantics(
      container: true,
      button: interactive,
      selected: selected,
      label: semanticLabel,
      child: content,
    );
  }
}

/// Related rows in one shape.
///
/// Rows are separated by a 3 dp seam of the group tone and each row keeps the
/// small join radius, so the seams read as rounded joints rather than as
/// dividers. This replaces "one card per setting".
class NexaCardGroup extends StatelessWidget {
  const NexaCardGroup({
    super.key,
    required this.children,
    this.level = NexaSurfaceLevel.grouped,
    this.radius = AppShape.group,
    this.header,
  });

  final List<Widget> children;
  final NexaSurfaceLevel level;
  final double radius;
  final Widget? header;

  @override
  Widget build(BuildContext context) {
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const SizedBox(height: 3));
      rows.add(
        ClipRRect(
          borderRadius: BorderRadius.circular(AppShape.join),
          child: children[i],
        ),
      );
    }
    return NexaSurface(
      level: level,
      radius: radius,
      padding: const EdgeInsets.all(3),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (header != null) header!,
          ...rows,
        ],
      ),
    );
  }
}

/// A quick action: badge plus label, sized for a two-column grid.
class NexaToolBlock extends StatelessWidget {
  const NexaToolBlock({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.tone = NexaTone.secondary,
    this.onTap,
    this.trailing,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final NexaTone tone;
  final VoidCallback? onTap;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = nexaToneColors(tone, scheme);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppShape.control),
        child: Padding(
          padding: const EdgeInsets.all(AppDimens.space12),
          child: Row(
            children: [
              NexaStateShape(
                active: false,
                color: colors.container,
                size: AppDimens.iconTile,
                child: Icon(
                  icon,
                  size: AppDimens.iconMedium,
                  color: colors.content,
                ),
              ),
              const SizedBox(width: AppDimens.space12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.rowTitle.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: AppDimens.space2),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.bodySmall.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) trailing!,
            ],
          ),
        ),
      ),
    );
  }
}

/// A row with a switch, meant to live inside a [NexaCardGroup].
class NexaSwitchRow extends StatelessWidget {
  const NexaSwitchRow({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    required this.value,
    required this.onChanged,
    this.tone = NexaTone.secondary,
    this.enabled = true,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final bool value;
  final ValueChanged<bool>? onChanged;
  final NexaTone tone;
  final bool enabled;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final on = value && enabled;
    final duration = AppMotion.resolve(context, AppMotion.fast);
    final fill = on ? scheme.secondaryContainer : scheme.surfaceContainerLow;
    final content = on ? scheme.onSecondaryContainer : scheme.onSurface;
    final toggle = enabled && onChanged != null
        ? () => onChanged!(!value)
        : null;
    return Semantics(
      toggled: on,
      enabled: enabled,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: toggle,
          borderRadius: BorderRadius.circular(AppShape.join),
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.curveFor(context, AppMotion.standard),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: BorderRadius.circular(AppShape.join),
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.space12,
              vertical: AppDimens.space12,
            ),
            child: Opacity(
              opacity: enabled ? 1 : 0.55,
              child: Row(
                children: [
                  NexaIconBadge(
                    icon: icon,
                    tone: on ? tone : NexaTone.secondary,
                    active: on,
                    size: AppDimens.iconTile,
                    iconSize: AppDimens.iconMedium,
                  ),
                  const SizedBox(width: AppDimens.space12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: AppTextStyle.rowTitle.copyWith(color: content),
                        ),
                        if (subtitle != null) ...[
                          const SizedBox(height: AppDimens.space2),
                          Text(
                            subtitle!,
                            style: AppTextStyle.bodySmall.copyWith(
                              color: on
                                  ? content.withValues(alpha: 0.85)
                                  : scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Switch(
                    value: value,
                    onChanged: enabled ? onChanged : null,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// One segment of a storage breakdown.
class NexaUsageSegment {
  const NexaUsageSegment({
    required this.value,
    required this.color,
    this.label,
  });

  final int value;
  final Color color;
  final String? label;
}

/// A segmented storage bar.
///
/// Segments are rounded and separated by a 3 dp seam, so categories stay
/// readable at a glance without a chart library. The bar is also the
/// semantic summary for screen readers.
class NexaUsageBar extends StatelessWidget {
  const NexaUsageBar({
    super.key,
    required this.segments,
    required this.total,
    this.height = AppDimens.space12,
  });

  final List<NexaUsageSegment> segments;
  final int total;
  final double height;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final safeTotal = total <= 0 ? 1 : total;
    final summary = segments
        .where((segment) => segment.label != null)
        .map((segment) =>
            '${segment.label}: ${((segment.value / safeTotal) * 100).round()}%')
        .join(', ');
    final used = segments.fold<int>(0, (sum, segment) => sum + segment.value);
    final freeFraction = 1 - (used / safeTotal).clamp(0.0, 1.0);

    return Semantics(
      label: 'Storage use',
      value: summary,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(AppShape.join),
        child: SizedBox(
          height: height,
          child: Row(
            children: [
              for (var i = 0; i < segments.length; i++) ...[
                if (i > 0) const SizedBox(width: 3),
                Expanded(
                  flex: (segments[i].value * 1000 / safeTotal).round().clamp(
                        1,
                        1000000,
                      ),
                  child: ColoredBox(color: segments[i].color),
                ),
              ],
              if (freeFraction > 0) ...[
                if (segments.isNotEmpty) const SizedBox(width: 3),
                Expanded(
                  flex: (freeFraction * 1000).round().clamp(1, 1000000),
                  child: ColoredBox(color: scheme.surfaceContainerHighest),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A tonal pill: small, quiet, and used for state words.
class NexaTonalPill extends StatelessWidget {
  const NexaTonalPill(
    this.label, {
    super.key,
    this.tone = NexaTone.neutral,
    this.icon,
  });

  final String label;
  final NexaTone tone;
  final IconData? icon;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = nexaToneColors(tone, scheme);
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space10,
        vertical: AppDimens.space4,
      ),
      decoration: BoxDecoration(
        color: colors.container,
        borderRadius: BorderRadius.circular(AppShape.pill),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: AppDimens.iconSmall, color: colors.content),
            const SizedBox(width: AppDimens.space4),
          ],
          Text(
            label,
            style: AppTextStyle.labelSmall.copyWith(color: colors.content),
          ),
        ],
      ),
    );
  }
}

/// One row inside a Material popup menu: a 32 dp tonal icon badge and a
/// readable label, matching the grouped action sheets. Destructive items tint
/// the icon badge with the error container and the label with the error role.
class NexaMenuLabel extends StatelessWidget {
  const NexaMenuLabel({
    super.key,
    required this.icon,
    required this.label,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: destructive
                ? scheme.errorContainer
                : scheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(AppShape.join),
          ),
          child: Icon(
            icon,
            size: AppDimens.iconSmall,
            color: destructive ? scheme.error : scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: AppDimens.space12),
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.rowTitle.copyWith(
              color: destructive ? scheme.error : scheme.onSurface,
            ),
          ),
        ),
      ],
    );
  }
}
