import 'package:flutter/material.dart';

import '../../core/design/app_colors.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_motion.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import '../../core/design/nexa_surfaces.dart';
import 'nexa_organic_shape.dart';

/// Which tonal family tints a badge or a tile.
///
/// The same families are used everywhere: primary/lime is the active and
/// brand identity, secondary/lavender supports settings, tertiary/blue powers
/// upload and connection actions, warm marks attention, error is destructive.
enum NexaTone { primary, secondary, tertiary, error, warm, neutral }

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
      NexaTone.warm => (
          container: AppColors.warmPanelFor(scheme.brightness),
          content: AppColors.onWarmPanelFor(scheme.brightness),
        ),
      NexaTone.neutral => (
          container: scheme.surfaceContainerHighest,
          content: scheme.onSurfaceVariant,
        ),
    };

/// A contrasting feature-panel pair: the expressive, higher-saturation panels
/// used for the one statement card on a screen (lavender, blue, lime, warm).
///
/// These panels carry their own ink pair so contrast holds in both themes and
/// in high-contrast mode.
({Color container, Color content}) nexaPanelColors(
  NexaTone tone,
  Brightness brightness,
) =>
    switch (tone) {
      NexaTone.primary => (
          container: AppColors.limePanelFor(brightness),
          content: AppColors.onLimePanelFor(brightness),
        ),
      NexaTone.secondary => (
          container: AppColors.lavenderPanelFor(brightness),
          content: AppColors.onLavenderPanelFor(brightness),
        ),
      NexaTone.tertiary => (
          container: AppColors.blueFor(brightness),
          content: AppColors.onBlue,
        ),
      NexaTone.warm => (
          container: AppColors.warmPanelFor(brightness),
          content: AppColors.onWarmPanelFor(brightness),
        ),
      NexaTone.error => brightness == Brightness.dark
          ? (
              container: AppColors.errorContainerDark,
              content: AppColors.onErrorContainerDark,
            )
          : (
              container: AppColors.errorContainerLight,
              content: AppColors.onErrorContainerLight,
            ),
      NexaTone.neutral => (
          container: AppColors.scheme(brightness).surfaceContainer,
          content: AppColors.scheme(brightness).onSurface,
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
    const inset = EdgeInsets.all(3);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const SizedBox(height: 3));
      final rowRadius = AppShape.groupedRowRadius(
        outerRadius: radius,
        padding: inset,
        isFirst: i == 0,
        isLast: i == children.length - 1,
      );
      rows.add(
        ClipRRect(
          borderRadius: rowRadius,
          child: NexaGroupedRowShape(
            borderRadius: rowRadius,
            child: children[i],
          ),
        ),
      );
    }
    return NexaSurface(
      level: level,
      radius: radius,
      padding: inset,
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
    final toggle =
        enabled && onChanged != null ? () => onChanged!(!value) : null;
    final rowRadius =
        NexaGroupedRowShape.maybeOf(context) ?? AppShape.joinRadius;
    return Semantics(
      toggled: on,
      enabled: enabled,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: toggle,
          borderRadius: rowRadius,
          child: AnimatedContainer(
            duration: duration,
            curve: AppMotion.curveFor(context, AppMotion.standard),
            decoration: BoxDecoration(
              color: fill,
              borderRadius: rowRadius,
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

/// Expressive icon badge with semantic accent family and state shape.
///
/// Idle badges are circles; active badges morph to a soft scallop. The large
/// decorative form is used for status illustrations and feature icons.
class NexaExpressiveBadge extends StatelessWidget {
  const NexaExpressiveBadge({
    super.key,
    this.icon,
    this.child,
    this.tone = NexaTone.secondary,
    this.active = false,
    this.large = false,
    this.size,
    this.iconSize,
    this.sides = 12,
    this.panel = false,
    this.semanticLabel,
  });

  final IconData? icon;
  final Widget? child;
  final NexaTone tone;
  final bool active;
  final bool large;
  final double? size;
  final double? iconSize;
  final int sides;
  final bool panel;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = scheme.brightness;
    final ({Color container, Color content}) colors;
    if (panel) {
      colors = nexaPanelColors(tone, brightness);
    } else if (tone == NexaTone.secondary && !active && !large) {
      colors = (
        container: scheme.surfaceContainerHighest,
        content: scheme.onSurface,
      );
    } else if (tone == NexaTone.primary && !active && !large) {
      colors = (
        container: scheme.primaryContainer,
        content: scheme.onPrimaryContainer,
      );
    } else {
      colors = nexaToneColors(tone, scheme);
    }
    final resolvedSize =
        size ?? (large ? AppDimens.iconHero : AppDimens.iconTileLarge);
    final resolvedIcon = iconSize ?? (large ? 32 : AppDimens.iconMedium);
    return NexaStateShape(
      active: active || large,
      color: colors.container,
      size: resolvedSize,
      sides: sides,
      semanticLabel: semanticLabel,
      child: child ??
          (icon == null
              ? const SizedBox.shrink()
              : Icon(icon, size: resolvedIcon, color: colors.content)),
    );
  }
}

/// Feature card variants. Each variant is a deliberate composition, never a
/// list tile inside a rounded rectangle.
enum NexaFeatureCardVariant { large, compact, horizontal, panel, split }

/// A feature card that carries a large expressive icon, a contextual status,
/// a title and supporting description, with an optional action.
class NexaFeatureCard extends StatelessWidget {
  const NexaFeatureCard({
    super.key,
    required this.title,
    this.description,
    this.icon,
    this.illustration,
    this.tone = NexaTone.secondary,
    this.contrasting = false,
    this.status,
    this.action,
    this.onTap,
    this.selected = false,
    this.variant = NexaFeatureCardVariant.large,
    this.metric,
    this.metricLabel,
    this.semanticLabel,
  });

  final String title;
  final String? description;
  final IconData? icon;
  final Widget? illustration;
  final NexaTone tone;
  final bool contrasting;
  final String? status;
  final Widget? action;
  final VoidCallback? onTap;
  final bool selected;
  final NexaFeatureCardVariant variant;
  final String? metric;
  final String? metricLabel;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = scheme.brightness;
    final panel = nexaPanelColors(tone, brightness);
    final fill = selected
        ? scheme.primaryContainer
        : contrasting
            ? panel.container
            : scheme.surfaceContainer;
    final ink = selected
        ? scheme.onPrimaryContainer
        : contrasting
            ? panel.content
            : scheme.onSurface;
    final quiet = ink.withValues(alpha: 0.78);
    final accent = nexaToneColors(tone, scheme);

    final iconSize = switch (variant) {
      NexaFeatureCardVariant.large => 64.0,
      NexaFeatureCardVariant.panel => 84.0,
      NexaFeatureCardVariant.split => 56.0,
      _ => 48.0,
    };

    Widget glyph(double size) {
      if (illustration != null) return illustration!;
      final kind = contrasting
          ? NexaOrganicKind.deepFlower
          : (variant == NexaFeatureCardVariant.large
              ? NexaOrganicKind.deepFlower
              : NexaOrganicKind.softScallop);
      return NexaOrganicShape(
        kind: kind,
        color: contrasting ? ink.withValues(alpha: 0.16) : accent.container,
        size: size,
        sides: 10,
        child: Icon(
          icon ?? Icons.auto_awesome_rounded,
          size: size * 0.44,
          color: contrasting ? ink : accent.content,
        ),
      );
    }

    Widget statusPill() {
      if (status == null) return const SizedBox.shrink();
      return Container(
        padding: const EdgeInsets.symmetric(
          horizontal: AppDimens.space10,
          vertical: AppDimens.space4,
        ),
        decoration: BoxDecoration(
          color: contrasting || selected
              ? ink.withValues(alpha: 0.16)
              : accent.container,
          borderRadius: BorderRadius.circular(AppShape.pill),
        ),
        child: Text(
          status!,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.chipLabel.copyWith(
            color: contrasting || selected ? ink : accent.content,
          ),
        ),
      );
    }

    Widget titleBlock({TextAlign align = TextAlign.start}) => Column(
          crossAxisAlignment: align == TextAlign.center
              ? CrossAxisAlignment.center
              : CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              title,
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
              textAlign: align,
              style: (variant == NexaFeatureCardVariant.large
                      ? AppTextStyle.groupTitle
                      : AppTextStyle.expressiveRow)
                  .copyWith(color: ink),
            ),
            if (description != null) ...[
              const SizedBox(height: AppDimens.space4),
              Text(
                description!,
                maxLines: 4,
                overflow: TextOverflow.ellipsis,
                textAlign: align,
                style: (variant == NexaFeatureCardVariant.large
                        ? AppTextStyle.bodyMedium
                        : AppTextStyle.bodySmall)
                    .copyWith(color: quiet),
              ),
            ],
          ],
        );

    final Widget content;
    switch (variant) {
      case NexaFeatureCardVariant.large:
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                glyph(iconSize),
                const Spacer(),
                statusPill(),
              ],
            ),
            const SizedBox(height: AppDimens.space16),
            titleBlock(),
            if (action != null) ...[
              const SizedBox(height: AppDimens.space16),
              action!,
            ],
          ],
        );
      case NexaFeatureCardVariant.compact:
        content = Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            glyph(iconSize),
            const SizedBox(height: AppDimens.space12),
            titleBlock(),
            if (status != null) ...[
              const SizedBox(height: AppDimens.space8),
              statusPill(),
            ],
          ],
        );
      case NexaFeatureCardVariant.horizontal:
        content = Row(
          children: [
            glyph(iconSize),
            const SizedBox(width: AppDimens.space12),
            Expanded(child: titleBlock()),
            if (status != null) ...[
              const SizedBox(width: AppDimens.space8),
              statusPill(),
            ],
            if (action != null) ...[
              const SizedBox(width: AppDimens.space8),
              action!,
            ],
          ],
        );
      case NexaFeatureCardVariant.panel:
        content = LayoutBuilder(
          builder: (context, constraints) {
            final narrow = constraints.maxWidth < 360;
            final text = Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (status != null) ...[
                  statusPill(),
                  const SizedBox(height: AppDimens.space12),
                ],
                titleBlock(),
                if (action != null) ...[
                  const SizedBox(height: AppDimens.space16),
                  action!,
                ],
              ],
            );
            if (narrow) {
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  glyph(iconSize),
                  const SizedBox(height: AppDimens.space12),
                  text,
                ],
              );
            }
            return Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Expanded(child: text),
                const SizedBox(width: AppDimens.space16),
                glyph(iconSize),
              ],
            );
          },
        );
      case NexaFeatureCardVariant.split:
        content = Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            glyph(iconSize),
            const SizedBox(width: AppDimens.space12),
            Expanded(child: titleBlock()),
            if (metric != null) ...[
              const SizedBox(width: AppDimens.space12),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.space12,
                  vertical: AppDimens.space8,
                ),
                decoration: BoxDecoration(
                  color: contrasting
                      ? ink.withValues(alpha: 0.14)
                      : scheme.surfaceContainerHigh,
                  borderRadius: BorderRadius.circular(AppShape.control),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text(
                      metric!,
                      style: AppTextStyle.statValue.copyWith(
                        fontSize: 22,
                        height: 24 / 22,
                        color: contrasting ? ink : scheme.onSurface,
                      ),
                    ),
                    if (metricLabel != null)
                      Text(
                        metricLabel!,
                        style: AppTextStyle.caption.copyWith(
                          color: contrasting ? quiet : scheme.onSurfaceVariant,
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        );
    }

    final padding = switch (variant) {
      NexaFeatureCardVariant.large => const EdgeInsets.all(AppDimens.space20),
      NexaFeatureCardVariant.panel => const EdgeInsets.all(AppDimens.space20),
      _ => const EdgeInsets.all(AppDimens.space16),
    };
    final radius = switch (variant) {
      NexaFeatureCardVariant.large => AppShape.card,
      NexaFeatureCardVariant.panel => AppShape.card,
      _ => AppShape.group,
    };

    final card = Material(
      color: fill,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape:
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            if (contrasting || variant == NexaFeatureCardVariant.large)
              Positioned(
                right: -54,
                bottom: -64,
                child: NexaDecorativeShape(
                  kind: NexaOrganicKind.deepFlower,
                  color: contrasting
                      ? ink
                      : nexaToneColors(tone, scheme).container,
                  size: 190,
                  opacity: contrasting ? 0.10 : 0.35,
                  sides: 10,
                ),
              ),
            Padding(padding: padding, child: content),
          ],
        ),
      ),
    );

    return Semantics(
      container: true,
      button: onTap != null,
      selected: selected,
      label: semanticLabel,
      child: card,
    );
  }
}

/// One labelled fact inside a [NexaStatusHero].
class NexaStatusFact {
  const NexaStatusFact({
    required this.icon,
    required this.label,
    this.value,
  });

  final IconData icon;
  final String label;
  final String? value;
}

/// A dedicated status hero for connection, sync, storage and transfer states.
///
/// It composes a prominent organic state illustration, a large title, a short
/// explanation, a status indicator, relevant device/file facts and up to three
/// action slots (primary, dashed secondary, tertiary).
class NexaStatusHero extends StatelessWidget {
  const NexaStatusHero({
    super.key,
    required this.icon,
    required this.title,
    required this.description,
    this.tone = NexaTone.secondary,
    this.statusLabel,
    this.facts = const <NexaStatusFact>[],
    this.primaryAction,
    this.secondaryAction,
    this.tertiaryAction,
    this.contrasting = false,
    this.semanticLabel,
  });

  final IconData icon;
  final String title;
  final String description;
  final NexaTone tone;
  final String? statusLabel;
  final List<NexaStatusFact> facts;
  final Widget? primaryAction;
  final Widget? secondaryAction;
  final Widget? tertiaryAction;
  final bool contrasting;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = scheme.brightness;
    final panel = nexaPanelColors(tone, brightness);
    final fill = contrasting ? panel.container : scheme.surfaceContainer;
    final ink = contrasting ? panel.content : scheme.onSurface;
    final quiet = ink.withValues(alpha: 0.78);
    final accent = nexaToneColors(tone, scheme);

    final illustration = NexaOrganicShape(
      kind: NexaOrganicKind.deepFlower,
      color: contrasting ? ink.withValues(alpha: 0.16) : accent.container,
      size: 92,
      sides: 10,
      child: Icon(
        icon,
        size: 40,
        color: contrasting ? ink : accent.content,
      ),
    );

    final statusPill = statusLabel == null
        ? const SizedBox.shrink()
        : Container(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.space10,
              vertical: AppDimens.space4,
            ),
            decoration: BoxDecoration(
              color:
                  contrasting ? ink.withValues(alpha: 0.16) : accent.container,
              borderRadius: BorderRadius.circular(AppShape.pill),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 7,
                  height: 7,
                  decoration: BoxDecoration(
                    color: contrasting ? ink : accent.content,
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: AppDimens.space6),
                Flexible(
                  child: Text(
                    statusLabel!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.chipLabel.copyWith(
                      color: contrasting ? ink : accent.content,
                    ),
                  ),
                ),
              ],
            ),
          );

    final factsColumn = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final fact in facts)
          Padding(
            padding: const EdgeInsets.only(top: AppDimens.space6),
            child: Row(
              children: [
                Icon(fact.icon, size: AppDimens.iconSmall, color: quiet),
                const SizedBox(width: AppDimens.space8),
                Expanded(
                  child: Text(
                    fact.label,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.bodySmall.copyWith(color: quiet),
                  ),
                ),
                if (fact.value != null) ...[
                  const SizedBox(width: AppDimens.space8),
                  Flexible(
                    child: Text(
                      fact.value!,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: TextAlign.end,
                      style: AppTextStyle.expressiveRow.copyWith(
                        color: ink,
                        fontSize: 14,
                        height: 18 / 14,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );

    return Semantics(
      container: true,
      label: semanticLabel,
      child: Material(
        color: fill,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppShape.card),
        ),
        child: Stack(
          children: [
            Positioned(
              right: -64,
              top: -72,
              child: NexaDecorativeShape(
                kind: NexaOrganicKind.softScallop,
                color: contrasting ? ink : accent.container,
                size: 210,
                opacity: contrasting ? 0.10 : 0.45,
                sides: 11,
              ),
            ),
            Positioned(
              left: -70,
              bottom: -84,
              child: NexaDecorativeShape(
                kind: NexaOrganicKind.blob,
                color: contrasting ? ink : accent.container,
                size: 180,
                opacity: contrasting ? 0.07 : 0.28,
                phase: 1.2,
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(AppDimens.space20),
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final wide = constraints.maxWidth >= 480;
                  final titleStyle =
                      (wide ? AppTextStyle.title2 : AppTextStyle.title3)
                          .copyWith(color: ink);
                  final textColumn = Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (statusLabel != null) ...[
                        statusPill,
                        const SizedBox(height: AppDimens.space12),
                      ],
                      Text(title, style: titleStyle),
                      const SizedBox(height: AppDimens.space6),
                      Text(
                        description,
                        style: AppTextStyle.bodyMedium.copyWith(color: quiet),
                      ),
                      if (facts.isNotEmpty) ...[
                        const SizedBox(height: AppDimens.space12),
                        factsColumn,
                      ],
                    ],
                  );
                  final actions = Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (primaryAction != null) ...[
                        const SizedBox(height: AppDimens.space16),
                        primaryAction!,
                      ],
                      if (secondaryAction != null) ...[
                        const SizedBox(height: AppDimens.space10),
                        secondaryAction!,
                      ],
                      if (tertiaryAction != null) ...[
                        const SizedBox(height: AppDimens.space6),
                        tertiaryAction!,
                      ],
                    ],
                  );
                  if (wide) {
                    return Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        illustration,
                        const SizedBox(width: AppDimens.space20),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [textColumn, actions],
                          ),
                        ),
                      ],
                    );
                  }
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: illustration,
                      ),
                      const SizedBox(height: AppDimens.space16),
                      textColumn,
                      actions,
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Settings-specific row with an expressive icon badge, title, description and
/// a switch, chevron or trailing state. Rows live inside a [NexaGroupedSurface]
/// so switches are integrated rather than placed in unrelated small cards.
class NexaSettingsRow extends StatelessWidget {
  const NexaSettingsRow({
    super.key,
    required this.icon,
    required this.title,
    this.description,
    this.tone = NexaTone.secondary,
    this.trailing,
    this.switchValue,
    this.onSwitchChanged,
    this.onTap,
    this.selected = false,
    this.emphasized = false,
    this.enabled = true,
    this.showChevron = true,
  });

  final IconData icon;
  final String title;
  final String? description;
  final NexaTone tone;
  final Widget? trailing;
  final bool? switchValue;
  final ValueChanged<bool>? onSwitchChanged;
  final VoidCallback? onTap;
  final bool selected;

  /// Gives the badge the scalloped state shape without tinting the whole row.
  /// Use it only for the few rows that carry a key category or state.
  final bool emphasized;
  final bool enabled;
  final bool showChevron;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = nexaToneColors(tone, scheme);
    final fg = enabled
        ? (selected ? colors.content : scheme.onSurface)
        : scheme.onSurface.withValues(alpha: 0.38);
    final isSwitch = switchValue != null;
    final toggle = isSwitch && enabled
        ? (onSwitchChanged == null
            ? null
            : () => onSwitchChanged!(!switchValue!))
        : null;
    final onRowTap = enabled ? (onTap ?? toggle) : null;

    final content = Row(
      children: [
        NexaExpressiveBadge(
          icon: icon,
          tone: selected ? tone : (enabled ? tone : NexaTone.neutral),
          active: selected || emphasized,
          size: AppDimens.iconTile,
          iconSize: AppDimens.iconMedium,
        ),
        const SizedBox(width: AppDimens.space12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.expressiveRow.copyWith(color: fg),
              ),
              if (description != null) ...[
                const SizedBox(height: 2),
                Text(
                  description!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.bodySmall.copyWith(
                    color: enabled
                        ? (selected
                            ? fg.withValues(alpha: 0.85)
                            : scheme.onSurfaceVariant)
                        : scheme.onSurface.withValues(alpha: 0.32),
                  ),
                ),
              ],
            ],
          ),
        ),
        if (isSwitch) ...[
          const SizedBox(width: AppDimens.space12),
          Semantics(
            toggled: switchValue! && enabled,
            child: Transform.scale(
              scale: 1.08,
              child: Switch(
                value: switchValue!,
                onChanged: enabled ? onSwitchChanged : null,
              ),
            ),
          ),
        ] else if (trailing != null) ...[
          const SizedBox(width: AppDimens.space12),
          trailing!,
        ] else if (showChevron && enabled) ...[
          const SizedBox(width: AppDimens.space8),
          Icon(
            Icons.chevron_right_rounded,
            size: AppDimens.iconMedium,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ],
    );

    final rowRadius =
        NexaGroupedRowShape.maybeOf(context) ?? AppShape.joinRadius;
    return Semantics(
      button: onRowTap != null || isSwitch,
      enabled: enabled,
      selected: selected,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onRowTap,
          borderRadius: rowRadius,
          child: AnimatedContainer(
            duration: AppMotion.resolve(context, AppMotion.fast),
            curve: AppMotion.curveFor(context, AppMotion.standard),
            decoration: BoxDecoration(
              color: selected ? colors.container : Colors.transparent,
              borderRadius: rowRadius,
            ),
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.space16,
              vertical: AppDimens.space12,
            ),
            child: Opacity(opacity: enabled ? 1 : 0.7, child: content),
          ),
        ),
      ),
    );
  }
}

/// Carries the resolved row corner radius from a grouped surface to the row
/// widgets inside it, so selected backgrounds and ink ripples follow the same
/// clipped shape as the row itself.
class NexaGroupedRowShape extends InheritedWidget {
  const NexaGroupedRowShape({
    super.key,
    required this.borderRadius,
    required super.child,
  });

  final BorderRadius borderRadius;

  static BorderRadius? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<NexaGroupedRowShape>()
      ?.borderRadius;

  @override
  bool updateShouldNotify(NexaGroupedRowShape oldWidget) =>
      oldWidget.borderRadius != borderRadius;
}

/// Cohesive grouped surface: one shared outer shape, joined inner rows, subtle
/// internal separation and an optional accent surface family.
///
/// Row corners are derived from the outer radius and the resolved padding, so
/// the exposed outer band keeps an even thickness around the group.
class NexaGroupedSurface extends StatelessWidget {
  const NexaGroupedSurface({
    super.key,
    this.header,
    this.footer,
    required this.children,
    this.tone,
    this.radius = AppShape.group,
    this.padding = const EdgeInsets.all(3),
    this.withDividers = false,
    this.seam = 3,
  });

  final String? header;
  final String? footer;
  final List<Widget> children;
  final NexaTone? tone;
  final double radius;
  final EdgeInsetsGeometry padding;
  final bool withDividers;
  final double seam;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final outer = tone == null
        ? scheme.surfaceContainerLow
        : nexaToneColors(tone!, scheme).container;
    final rowFill = tone == null
        ? scheme.surfaceContainer
        : Color.lerp(nexaToneColors(tone!, scheme).container,
            scheme.surfaceContainer, 0.35)!;

    final resolvedPadding = padding.resolve(Directionality.of(context));
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) {
        rows.add(
          withDividers
              ? Divider(height: 0, thickness: 1, color: scheme.outlineVariant)
              : SizedBox(height: seam),
        );
      }
      if (withDividers) {
        rows.add(children[i]);
      } else {
        final rowRadius = AppShape.groupedRowRadius(
          outerRadius: radius,
          padding: resolvedPadding,
          isFirst: i == 0,
          isLast: i == children.length - 1,
        );
        rows.add(
          ClipRRect(
            borderRadius: rowRadius,
            child: NexaGroupedRowShape(
              borderRadius: rowRadius,
              child: Material(
                color: rowFill,
                surfaceTintColor: Colors.transparent,
                child: children[i],
              ),
            ),
          ),
        );
      }
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (header != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppDimens.space12,
              AppDimens.space12,
              AppDimens.space12,
              AppDimens.space8,
            ),
            child: Text(
              header!.toUpperCase(),
              style: AppTextStyle.expressiveCaption.copyWith(
                // Section headings sit on the page canvas, not on the tonal
                // surface, so they always take the neutral secondary ink.
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
        DecoratedBox(
          decoration: BoxDecoration(
            color: outer,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: Padding(
            padding: resolvedPadding,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: rows,
            ),
          ),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppDimens.space12,
              AppDimens.space8,
              AppDimens.space12,
              0,
            ),
            child: Text(
              footer!,
              style: AppTextStyle.bodySmall.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}
