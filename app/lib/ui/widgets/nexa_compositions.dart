import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/design/app_dimensions.dart';
import '../../core/design/app_motion.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_button.dart';
import 'nexa_expressive.dart';
import 'nexa_organic_shape.dart';

/// One slot inside a [NexaFeatureComposition].
class NexaFeatureSlot {
  final Widget child;
  final int flex;

  const NexaFeatureSlot({required this.child, this.flex = 1});
}

/// Responsive asymmetric feature layout.
///
/// Wide windows place slots side by side with independent flex spans; narrow
/// windows stack them in order. This is the one composition primitive for
/// large-and-small feature combinations, split panels and dashboard modules.
class NexaFeatureComposition extends StatelessWidget {
  const NexaFeatureComposition({
    super.key,
    required this.children,
    this.gap = AppDimens.space12,
    this.stackBelow = 560,
    this.stretch = true,
    this.crossAxisAlignment = CrossAxisAlignment.start,
  });

  final List<NexaFeatureSlot> children;
  final double gap;
  final double stackBelow;
  final bool stretch;
  final CrossAxisAlignment crossAxisAlignment;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    if (children.length == 1) return children.first.child;
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < stackBelow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) SizedBox(height: gap),
                children[i].child,
              ],
            ],
          );
        }
        final row = Row(
          crossAxisAlignment: crossAxisAlignment,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) SizedBox(width: gap),
              Expanded(flex: children[i].flex, child: children[i].child),
            ],
          ],
        );
        return stretch ? IntrinsicHeight(child: row) : row;
      },
    );
  }
}

/// Presentation density for [NexaIllustratedPanel].
enum NexaIllustratedSize { compact, prominent }

/// A feature surface with a deliberate organic illustration composition.
///
/// Unlike a generic card, the panel owns its visual hierarchy: an optional
/// oversized cropped background silhouette, an expressive illustration, status,
/// title, supporting text, an optional metric and an optional action. It works
/// as a contrasting tonal feature or a calm neutral surface.
class NexaIllustratedPanel extends StatelessWidget {
  const NexaIllustratedPanel({
    super.key,
    required this.title,
    this.description,
    this.icon,
    this.illustration,
    this.tone = NexaTone.secondary,
    this.contrasting = false,
    this.status,
    this.metric,
    this.metricUnit,
    this.metricLabel,
    this.action,
    this.onTap,
    this.size = NexaIllustratedSize.prominent,
    this.silhouette = NexaOrganicKind.deepFlower,
    this.showBadge = true,
    this.semanticLabel,
  });

  final String title;
  final String? description;
  final IconData? icon;
  final Widget? illustration;
  final NexaTone tone;
  final bool contrasting;
  final String? status;
  final String? metric;
  final String? metricUnit;
  final String? metricLabel;
  final Widget? action;
  final VoidCallback? onTap;
  final NexaIllustratedSize size;
  final NexaOrganicKind silhouette;
  final bool showBadge;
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
    final compact = size == NexaIllustratedSize.compact;

    final badge = showBadge
        ? NexaOrganicShape(
            kind: compact ? NexaOrganicKind.softScallop : silhouette,
            color: contrasting ? ink.withValues(alpha: 0.16) : accent.container,
            size: compact ? 52 : 76,
            sides: 10,
            child: illustration ??
                Icon(
                  icon ?? Icons.auto_awesome_rounded,
                  size: compact ? 24 : 34,
                  color: contrasting ? ink : accent.content,
                ),
          )
        : (illustration ?? const SizedBox.shrink());

    final statusPill = status == null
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
            child: Text(
              status!,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTextStyle.chipLabel.copyWith(
                color: contrasting ? ink : accent.content,
              ),
            ),
          );

    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          maxLines: 3,
          overflow: TextOverflow.ellipsis,
          style: (compact ? AppTextStyle.expressiveRow : AppTextStyle.title2)
              .copyWith(color: ink),
        ),
        if (description != null) ...[
          const SizedBox(height: AppDimens.space4),
          Text(
            description!,
            maxLines: compact ? 3 : 4,
            overflow: TextOverflow.ellipsis,
            style: (compact ? AppTextStyle.bodySmall : AppTextStyle.bodyMedium)
                .copyWith(color: quiet),
          ),
        ],
      ],
    );

    final metricBlock = metric == null
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.baseline,
                textBaseline: TextBaseline.alphabetic,
                children: [
                  Text(
                    metric!,
                    style: (compact
                            ? AppTextStyle.statValue
                            : AppTextStyle.metricValue)
                        .copyWith(
                      color: ink,
                      fontSize: compact ? 28 : 44,
                      height: compact ? 30 / 28 : 44 / 44,
                    ),
                  ),
                  if (metricUnit != null) ...[
                    const SizedBox(width: AppDimens.space4),
                    Text(
                      metricUnit!,
                      style: AppTextStyle.callout.copyWith(color: quiet),
                    ),
                  ],
                ],
              ),
              if (metricLabel != null)
                Text(
                  metricLabel!,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption.copyWith(color: quiet),
                ),
            ],
          );

    final content = LayoutBuilder(
      builder: (context, constraints) {
        final narrow = constraints.maxWidth < 300;
        if (compact) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (showBadge || illustration != null) ...[
                badge,
                const SizedBox(width: AppDimens.space12),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (status != null) ...[
                      statusPill,
                      const SizedBox(height: AppDimens.space8),
                    ],
                    titleBlock,
                    if (metricBlock != null) ...[
                      const SizedBox(height: AppDimens.space8),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: metricBlock,
                      ),
                    ],
                  ],
                ),
              ),
              if (action != null) ...[
                const SizedBox(width: AppDimens.space8),
                action!,
              ],
            ],
          );
        }
        if (narrow) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              if (showBadge || illustration != null) badge,
              if (status != null) ...[
                const SizedBox(height: AppDimens.space12),
                statusPill,
              ],
              const SizedBox(height: AppDimens.space12),
              titleBlock,
              if (metricBlock != null) ...[
                const SizedBox(height: AppDimens.space12),
                metricBlock,
              ],
              if (action != null) ...[
                const SizedBox(height: AppDimens.space16),
                action!,
              ],
            ],
          );
        }
        return Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (status != null) ...[
                    statusPill,
                    const SizedBox(height: AppDimens.space12),
                  ],
                  titleBlock,
                  if (action != null) ...[
                    const SizedBox(height: AppDimens.space16),
                    action!,
                  ],
                ],
              ),
            ),
            const SizedBox(width: AppDimens.space16),
            if (metricBlock != null) ...[
              metricBlock,
              const SizedBox(width: AppDimens.space16),
            ],
            if (showBadge || illustration != null) badge,
          ],
        );
      },
    );

    final card = Material(
      color: fill,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(
          compact ? AppShape.group : AppShape.card,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: Stack(
          children: [
            if (silhouette != NexaOrganicKind.circle && !compact)
              Positioned(
                right: -58,
                bottom: -72,
                child: NexaDecorativeShape(
                  kind: silhouette,
                  color: contrasting ? ink : accent.container,
                  size: 210,
                  opacity: contrasting ? 0.10 : 0.32,
                  sides: 10,
                ),
              ),
            if (!compact && contrasting)
              Positioned(
                left: -64,
                top: -76,
                child: NexaDecorativeShape(
                  kind: NexaOrganicKind.blob,
                  color: ink,
                  size: 160,
                  opacity: 0.08,
                  phase: 1.1,
                ),
              ),
            Padding(
              padding: EdgeInsets.all(
                compact ? AppDimens.space16 : AppDimens.space20,
              ),
              child: content,
            ),
          ],
        ),
      ),
    );

    return Semantics(
      container: true,
      button: onTap != null,
      label: semanticLabel,
      child: card,
    );
  }
}

/// Size voice for [NexaMetricDisplay].
enum NexaMetricSize { hero, large, medium, compact }

/// Condensed, tabular numerical display used across storage, transfers,
/// account statistics and version surfaces. It never changes the meaning of a
/// number: callers supply the label, unit and optional visualisation.
class NexaMetricDisplay extends StatelessWidget {
  const NexaMetricDisplay({
    super.key,
    required this.value,
    this.unit,
    this.label,
    this.secondary,
    this.icon,
    this.status,
    this.visual,
    this.color,
    this.quietColor,
    this.size = NexaMetricSize.large,
    this.alignment = CrossAxisAlignment.start,
  });

  final String value;
  final String? unit;
  final String? label;
  final String? secondary;
  final IconData? icon;
  final String? status;
  final Widget? visual;
  final Color? color;
  final Color? quietColor;
  final NexaMetricSize size;
  final CrossAxisAlignment alignment;

  TextStyle _valueStyle() {
    return switch (size) {
      NexaMetricSize.hero => AppTextStyle.expressiveMetric,
      NexaMetricSize.large => AppTextStyle.metricValue.copyWith(
          fontSize: 46,
          height: 46 / 46,
        ),
      NexaMetricSize.medium => AppTextStyle.statValue.copyWith(
          fontSize: 34,
          height: 36 / 34,
        ),
      NexaMetricSize.compact => AppTextStyle.statValue.copyWith(
          fontSize: 24,
          height: 26 / 24,
        ),
    };
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final ink = color ?? scheme.onSurface;
    final quiet = quietColor ?? scheme.onSurfaceVariant;

    final valueRow = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Flexible(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            alignment: alignment == CrossAxisAlignment.center
                ? Alignment.center
                : Alignment.centerLeft,
            child: Text(
              value,
              maxLines: 1,
              style: _valueStyle().copyWith(color: ink),
            ),
          ),
        ),
        if (unit != null) ...[
          const SizedBox(width: AppDimens.space4),
          Text(
            unit!,
            style: AppTextStyle.statValue
                .copyWith(fontSize: size == NexaMetricSize.hero ? 26 : 18)
                .copyWith(color: quiet),
          ),
        ],
      ],
    );

    final textColumn = Column(
      crossAxisAlignment: alignment,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (label != null || status != null) ...[
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: AppDimens.iconSmall, color: quiet),
                const SizedBox(width: AppDimens.space6),
              ],
              Flexible(
                child: Text(
                  (label ?? '').toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.expressiveCaption.copyWith(color: quiet),
                ),
              ),
              if (status != null) ...[
                const SizedBox(width: AppDimens.space8),
                NexaTonalPill(status!, tone: NexaTone.primary),
              ],
            ],
          ),
          const SizedBox(height: AppDimens.space4),
        ],
        valueRow,
        if (secondary != null) ...[
          const SizedBox(height: AppDimens.space2),
          Text(
            secondary!,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            textAlign: alignment == CrossAxisAlignment.center
                ? TextAlign.center
                : TextAlign.start,
            style: AppTextStyle.bodySmall.copyWith(color: quiet),
          ),
        ],
      ],
    );

    if (visual == null) return textColumn;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(child: textColumn),
        const SizedBox(width: AppDimens.space12),
        visual!,
      ],
    );
  }
}

/// Visual form for [NexaProgressVisual].
enum NexaProgressStyle { linear, segmented, arc, dots }

/// Expressive progress visualisation. It only displays the supplied fraction.
class NexaProgressVisual extends StatelessWidget {
  const NexaProgressVisual({
    super.key,
    required this.value,
    this.style = NexaProgressStyle.linear,
    this.color,
    this.trackColor,
    this.height = 10,
    this.size = 84,
    this.strokeWidth = 10,
    this.segments = 8,
    this.center,
    this.semanticLabel,
  });

  final double value;
  final NexaProgressStyle style;
  final Color? color;
  final Color? trackColor;
  final double height;
  final double size;
  final double strokeWidth;
  final int segments;
  final Widget? center;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final resolved = value.clamp(0.0, 1.0).toDouble();
    final fg = color ?? scheme.primary;
    final bg = trackColor ?? scheme.surfaceContainerHighest;
    final duration = AppMotion.resolve(context, AppMotion.normal);

    Widget tweened(Widget Function(double) builder) {
      if (duration == Duration.zero) return builder(resolved);
      return TweenAnimationBuilder<double>(
        tween: Tween<double>(end: resolved),
        duration: duration,
        curve: AppMotion.curveFor(context, AppMotion.standard),
        builder: (context, animated, _) => builder(animated),
      );
    }

    final Widget visual;
    switch (style) {
      case NexaProgressStyle.linear:
        visual = tweened(
          (fraction) => SizedBox(
            height: height,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(AppShape.pill),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: bg),
                  FractionallySizedBox(
                    alignment: Alignment.centerLeft,
                    widthFactor: fraction,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: fg,
                        borderRadius: BorderRadius.circular(AppShape.pill),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      case NexaProgressStyle.segmented:
        visual = tweened(
          (fraction) => SizedBox(
            height: height,
            width: double.infinity,
            child: CustomPaint(
              painter: _NexaSegmentedProgressPainter(
                fraction: fraction,
                color: fg,
                track: bg,
                segments: segments,
              ),
            ),
          ),
        );
      case NexaProgressStyle.dots:
        final lit = (resolved * segments).round();
        visual = Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < segments; i++) ...[
              if (i > 0) const SizedBox(width: AppDimens.space6),
              AnimatedContainer(
                duration: duration,
                width: i < lit ? height : height * 0.72,
                height: i < lit ? height : height * 0.72,
                decoration: BoxDecoration(
                  color: i < lit ? fg : bg,
                  shape: BoxShape.circle,
                ),
              ),
            ],
          ],
        );
      case NexaProgressStyle.arc:
        visual = Semantics(
          label: semanticLabel ?? 'Progress',
          value: '${(resolved * 100).round()}%',
          child: SizedBox(
            width: size,
            height: size,
            child: tweened(
              (fraction) => CustomPaint(
                painter: _NexaArcProgressPainter(
                  fraction: fraction,
                  color: fg,
                  track: bg,
                  strokeWidth: strokeWidth,
                ),
                child: Center(child: center),
              ),
            ),
          ),
        );
    }

    if (style == NexaProgressStyle.arc) return visual;
    if (semanticLabel == null) return visual;
    return Semantics(
      label: semanticLabel,
      value: '${(resolved * 100).round()}%',
      child: visual,
    );
  }
}

class _NexaSegmentedProgressPainter extends CustomPainter {
  const _NexaSegmentedProgressPainter({
    required this.fraction,
    required this.color,
    required this.track,
    required this.segments,
  });

  final double fraction;
  final Color color;
  final Color track;
  final int segments;

  @override
  void paint(Canvas canvas, Size size) {
    final count = math.max(2, segments);
    final gap = math.min(4.0, size.width / (count * 4));
    final segmentWidth = (size.width - gap * (count - 1)) / count;
    final radius = Radius.circular(size.height / 2);
    for (var i = 0; i < count; i++) {
      final left = i * (segmentWidth + gap);
      final rect = RRect.fromRectAndRadius(
        Rect.fromLTWH(left, 0, segmentWidth, size.height),
        radius,
      );
      canvas.drawRRect(rect, Paint()..color = track);
      final startFill = i / count;
      final endFill = (i + 1) / count;
      if (fraction <= startFill) continue;
      final local = ((fraction - startFill) / (endFill - startFill))
          .clamp(0.0, 1.0)
          .toDouble();
      if (local <= 0) continue;
      canvas.save();
      canvas.clipRRect(rect);
      canvas.drawRect(
        Rect.fromLTWH(left, 0, segmentWidth * local, size.height),
        Paint()..color = color,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _NexaSegmentedProgressPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.color != color ||
      oldDelegate.track != track ||
      oldDelegate.segments != segments;
}

class _NexaArcProgressPainter extends CustomPainter {
  const _NexaArcProgressPainter({
    required this.fraction,
    required this.color,
    required this.track,
    required this.strokeWidth,
  });

  final double fraction;
  final Color color;
  final Color track;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - strokeWidth / 2;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const start = -math.pi / 2;
    const sweep = math.pi * 2;
    canvas.drawArc(
      rect,
      start,
      sweep,
      false,
      Paint()
        ..color = track
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );
    if (fraction <= 0) return;
    canvas.drawArc(
      rect,
      start,
      sweep * fraction.clamp(0.0, 1.0),
      false,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _NexaArcProgressPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.color != color ||
      oldDelegate.track != track ||
      oldDelegate.strokeWidth != strokeWidth;
}

/// One event in a [NexaActivityTimeline].
class NexaActivityEntry {
  final String title;
  final String? subtitle;
  final String? time;
  final IconData icon;
  final NexaTone tone;
  final bool active;
  final VoidCallback? onTap;
  final Widget? trailing;

  const NexaActivityEntry({
    required this.title,
    this.subtitle,
    this.time,
    required this.icon,
    this.tone = NexaTone.secondary,
    this.active = false,
    this.onTap,
    this.trailing,
  });
}

/// A dated group of activity entries.
class NexaActivityGroup {
  final String label;
  final List<NexaActivityEntry> entries;

  const NexaActivityGroup({required this.label, required this.entries});
}

/// Reusable activity composition for notifications, recent files, sync and
/// transfer history. Groups are rendered as joined tonal surfaces with an
/// explicit date label supplied by the caller.
class NexaActivityTimeline extends StatelessWidget {
  const NexaActivityTimeline({
    super.key,
    required this.groups,
    this.empty,
    this.showConnector = true,
  });

  final List<NexaActivityGroup> groups;
  final Widget? empty;
  final bool showConnector;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (groups.isEmpty) return empty ?? const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var g = 0; g < groups.length; g++) ...[
          if (g > 0) const SizedBox(height: AppDimens.space16),
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppDimens.space4,
              0,
              AppDimens.space4,
              AppDimens.space8,
            ),
            child: Text(
              groups[g].label,
              style: AppTextStyle.expressiveCaption.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          NexaGroupedSurface(
            children: [
              for (final entry in groups[g].entries)
                _TimelineRow(
                  entry: entry,
                  showConnector: showConnector,
                ),
            ],
          ),
        ],
      ],
    );
  }
}

class _TimelineRow extends StatelessWidget {
  const _TimelineRow({required this.entry, required this.showConnector});

  final NexaActivityEntry entry;
  final bool showConnector;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final row = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space16,
        vertical: AppDimens.space12,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NexaExpressiveBadge(
            icon: entry.icon,
            tone: entry.tone,
            active: entry.active,
            size: AppDimens.iconTile,
            iconSize: 20,
          ),
          const SizedBox(width: AppDimens.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  entry.title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.expressiveRow.copyWith(
                    color: scheme.onSurface,
                    fontSize: 15,
                    height: 20 / 15,
                  ),
                ),
                if (entry.subtitle != null) ...[
                  const SizedBox(height: AppDimens.space2),
                  Text(
                    entry.subtitle!,
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.bodySmall.copyWith(
                      color: scheme.onSurfaceVariant,
                      height: 1.35,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (entry.time != null) ...[
            const SizedBox(width: AppDimens.space8),
            Text(
              entry.time!,
              maxLines: 1,
              style: AppTextStyle.caption.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (entry.trailing != null) ...[
            const SizedBox(width: AppDimens.space4),
            entry.trailing!,
          ],
        ],
      ),
    );
    if (entry.onTap == null) return row;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(onTap: entry.onTap, child: row),
    );
  }
}

/// Compact contextual information panel for offline, connection, permission
/// and background-behaviour guidance. A tonal icon badge carries the meaning;
/// the panel itself stays calm instead of looking like a warning banner.
class NexaContextualPanel extends StatelessWidget {
  const NexaContextualPanel({
    super.key,
    required this.icon,
    required this.title,
    required this.message,
    this.tone = NexaTone.secondary,
    this.active = false,
    this.actionLabel,
    this.onAction,
    this.trailing,
    this.compact = false,
  });

  final IconData icon;
  final String title;
  final String message;
  final NexaTone tone;
  final bool active;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? trailing;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = nexaToneColors(tone, scheme);
    return Container(
      padding: EdgeInsets.all(
        compact ? AppDimens.space12 : AppDimens.space16,
      ),
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppShape.group),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NexaExpressiveBadge(
            icon: icon,
            tone: tone,
            active: active,
            size: compact ? AppDimens.iconTile : AppDimens.iconTileLarge,
            iconSize: compact ? 20 : 24,
          ),
          const SizedBox(width: AppDimens.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  title,
                  style: (compact
                          ? AppTextStyle.expressiveRow
                          : AppTextStyle.titleSmall)
                      .copyWith(
                    color: scheme.onSurface,
                    fontSize: compact ? 15 : 16,
                    height: compact ? 20 / 15 : 22 / 16,
                  ),
                ),
                const SizedBox(height: AppDimens.space4),
                Text(
                  message,
                  style: AppTextStyle.bodySmall.copyWith(
                    color: scheme.onSurfaceVariant,
                    height: 1.4,
                  ),
                ),
                if (actionLabel != null && onAction != null) ...[
                  const SizedBox(height: AppDimens.space8),
                  NexaTextButton(
                    onPressed: onAction,
                    child: Text(
                      actionLabel!,
                      style: AppTextStyle.buttonSmall.copyWith(
                        color: colors.content,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: AppDimens.space8),
            trailing!,
          ],
        ],
      ),
    );
  }
}

/// Shared visual foundation for document and file information panels.
///
/// Shows file identity, optional preview/artwork, real metadata supplied by
/// the caller and document-specific actions. It does not invent metadata.
class NexaDocumentSurface extends StatelessWidget {
  const NexaDocumentSurface({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.preview,
    this.badge,
    this.tone = NexaTone.secondary,
    this.metadata = const <NexaStatusFact>[],
    this.actions = const <Widget>[],
    this.child,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Widget? preview;
  final Widget? badge;
  final NexaTone tone;
  final List<NexaStatusFact> metadata;
  final List<Widget> actions;
  final Widget? child;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = nexaToneColors(tone, scheme);
    return Container(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppShape.card),
      ),
      padding: const EdgeInsets.all(AppDimens.space16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (preview != null)
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppShape.control),
                  child: SizedBox(
                    width: 72,
                    height: 72,
                    child: preview,
                  ),
                )
              else
                NexaOrganicShape(
                  kind: NexaOrganicKind.deepFlower,
                  color: colors.container,
                  size: 64,
                  sides: 10,
                  child: Icon(
                    icon ?? Icons.description_outlined,
                    size: 28,
                    color: colors.content,
                  ),
                ),
              const SizedBox(width: AppDimens.space12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (badge != null) ...[
                      badge!,
                      const SizedBox(height: AppDimens.space6),
                    ],
                    Text(
                      title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.title3.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: AppDimens.space2),
                      Text(
                        subtitle!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.bodySmall.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          if (metadata.isNotEmpty) ...[
            const SizedBox(height: AppDimens.space16),
            Container(
              decoration: BoxDecoration(
                color: scheme.surfaceContainerLow,
                borderRadius: BorderRadius.circular(AppShape.group),
              ),
              padding: const EdgeInsets.all(3),
              child: Column(
                children: [
                  for (var i = 0; i < metadata.length; i++) ...[
                    if (i > 0) const SizedBox(height: 3),
                    Container(
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerLow,
                        borderRadius: AppShape.groupedRowRadius(
                          outerRadius: AppShape.group,
                          padding: const EdgeInsets.all(3),
                          isFirst: i == 0,
                          isLast: i == metadata.length - 1,
                        ),
                      ),
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.space12,
                        vertical: AppDimens.space10,
                      ),
                      child: Row(
                        children: [
                          Icon(
                            metadata[i].icon,
                            size: AppDimens.iconSmall,
                            color: scheme.onSurfaceVariant,
                          ),
                          const SizedBox(width: AppDimens.space8),
                          Expanded(
                            child: Text(
                              metadata[i].label,
                              style: AppTextStyle.bodySmall.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          if (metadata[i].value != null) ...[
                            const SizedBox(width: AppDimens.space8),
                            Flexible(
                              child: Text(
                                metadata[i].value!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                textAlign: TextAlign.end,
                                style: AppTextStyle.numeric.copyWith(
                                  color: scheme.onSurface,
                                  fontSize: 13,
                                ),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
          if (child != null) ...[
            const SizedBox(height: AppDimens.space16),
            child!,
          ],
          if (actions.isNotEmpty) ...[
            const SizedBox(height: AppDimens.space16),
            Wrap(
              spacing: AppDimens.space8,
              runSpacing: AppDimens.space8,
              children: actions,
            ),
          ],
        ],
      ),
    );
  }
}

/// One option in a [NexaFilterBar].
class NexaFilterOption<T> {
  final T value;
  final String label;
  final IconData? icon;
  final int? count;

  const NexaFilterOption({
    required this.value,
    required this.label,
    this.icon,
    this.count,
  });
}

/// Expressive filter/segmented choice bar. Uses tonal pills with a morphing
/// selected state rather than unrelated default controls.
class NexaFilterBar<T> extends StatelessWidget {
  const NexaFilterBar({
    super.key,
    required this.options,
    required this.selected,
    required this.onSelected,
    this.semanticsLabel,
  });

  final List<NexaFilterOption<T>> options;
  final T selected;
  final ValueChanged<T> onSelected;
  final String? semanticsLabel;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: semanticsLabel,
      child: Wrap(
        spacing: AppDimens.space8,
        runSpacing: AppDimens.space8,
        children: [
          for (final option in options)
            _FilterPill<T>(
              option: option,
              selected: option.value == selected,
              onTap: () => onSelected(option.value),
            ),
        ],
      ),
    );
  }
}

class _FilterPill<T> extends StatelessWidget {
  const _FilterPill({
    required this.option,
    required this.selected,
    required this.onTap,
  });

  final NexaFilterOption<T> option;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final duration = AppMotion.resolve(context, AppMotion.fast);
    final label =
        option.count == null ? option.label : '${option.label} ${option.count}';
    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: ExcludeSemantics(
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: onTap,
            borderRadius: BorderRadius.circular(AppShape.pill),
            child: AnimatedContainer(
              duration: duration,
              curve: AppMotion.curveFor(context, AppMotion.standard),
              constraints:
                  const BoxConstraints(minHeight: AppDimens.touchTarget),
              padding: const EdgeInsets.symmetric(
                horizontal: AppDimens.space16,
                vertical: AppDimens.space8,
              ),
              decoration: BoxDecoration(
                color: selected
                    ? scheme.primaryContainer
                    : scheme.surfaceContainer,
                borderRadius: BorderRadius.circular(AppShape.pill),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (option.icon != null) ...[
                    Icon(
                      option.icon,
                      size: AppDimens.iconSmall,
                      color: selected
                          ? scheme.onPrimaryContainer
                          : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: AppDimens.space6),
                  ],
                  Text(
                    label,
                    style: AppTextStyle.chipLabel.copyWith(
                      color: selected
                          ? scheme.onPrimaryContainer
                          : scheme.onSurface,
                    ),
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
