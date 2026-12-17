import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../core/design/app_colors.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_expressive.dart';

/// The dashboard hero: one confident, full-colour surface that states how much
/// space the account uses, how full it is and where to look next.
///
/// Solar Grove composition: a deep grove gradient in both appearances — lime
/// light in dark mode, dark moss in light mode — with a large condensed
/// metric, a radial storage arc and a chunky linear capacity bar. All content
/// resolves from explicit on-hero tokens so contrast holds in both themes and
/// in high-contrast mode.
class NexaHero extends StatelessWidget {
  final String label;
  final String value;

  /// The unit of [value] ("GB"), set smaller beside the number.
  final String? unit;
  final String? secondary;
  final String detail;
  final double fraction;
  final VoidCallback? onTap;
  final String actionLabel;
  final Widget? trailing;

  const NexaHero({
    super.key,
    required this.label,
    required this.value,
    required this.detail,
    required this.fraction,
    this.unit,
    this.secondary,
    this.onTap,
    this.actionLabel = 'Insights',
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final used = fraction.clamp(0.0, 1.0).toDouble();

    // Light mode is deep grove ink with lime type; dark mode is a luminous
    // chartreuse field with grove ink type. Both are full-colour statements,
    // never a tinted neutral card.
    final background =
        dark ? scheme.primary : AppColors.heroLightSurface;
    final onHero = dark ? scheme.onPrimary : AppColors.heroOnLight;
    final accent = dark ? AppColors.heroDarkAccent : scheme.primary;
    final muted = onHero.withValues(alpha: 0.78);
    final quiet = onHero.withValues(alpha: 0.68);
    final gradient = dark
        ? LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              scheme.primary,
              Color.lerp(scheme.primary, AppColors.heroDarkMid, 0.55)!,
              Color.lerp(scheme.primary, AppColors.heroDarkEnd, 0.7)!,
            ],
            stops: const [0.0, 0.55, 1.0],
          )
        : const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppColors.heroLightStart,
              AppColors.heroLightSurface,
              AppColors.heroLightEnd,
            ],
          );

    return Semantics(
      button: onTap != null,
      label: '$label, $value${unit == null ? '' : ' $unit'} used',
      hint: onTap == null ? null : 'Opens storage insights',
      child: Material(
        color: background,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppShape.card),
        ),
        child: InkWell(
          onTap: onTap,
          splashColor: accent.withValues(alpha: 0.16),
          highlightColor: accent.withValues(alpha: 0.08),
          child: Ink(
            decoration: BoxDecoration(gradient: gradient),
            child: Stack(
              children: [
                // A large scalloped bloom clipped by the top-right corner. It
                // echoes the brand badge and empty states without competing
                // with the metric.
                Positioned(
                  right: -74,
                  top: -92,
                  child: ExcludeSemantics(
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: 0.12,
                        child: NexaStateShape(
                          active: true,
                          color: accent,
                          size: 260,
                          sides: 12,
                          child: const SizedBox.shrink(),
                        ),
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppDimens.space20,
                    AppDimens.space16,
                    AppDimens.space20,
                    AppDimens.space16,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Row(
                        children: [
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                          const SizedBox(width: AppDimens.space8),
                          Expanded(
                            child: Text(
                              label.toUpperCase(),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.expressiveCaption.copyWith(
                                color: muted,
                              ),
                            ),
                          ),
                          if (onTap != null)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppDimens.space12,
                                vertical: AppDimens.space6,
                              ),
                              decoration: BoxDecoration(
                                color: onHero,
                                borderRadius:
                                    BorderRadius.circular(AppShape.pill),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    actionLabel,
                                    style: AppTextStyle.chipLabel.copyWith(
                                      color: background,
                                    ),
                                  ),
                                  const SizedBox(width: AppDimens.space4),
                                  Icon(
                                    Icons.arrow_outward_rounded,
                                    size: AppDimens.iconSmall,
                                    color: background,
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                      const SizedBox(height: AppDimens.space16),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.baseline,
                                    textBaseline: TextBaseline.alphabetic,
                                    children: [
                                      Text(
                                        value,
                                        style: AppTextStyle.expressiveMetric
                                            .copyWith(color: onHero),
                                      ),
                                      if (unit != null) ...[
                                        const SizedBox(
                                            width: AppDimens.space6),
                                        Text(
                                          unit!,
                                          style: AppTextStyle.statValue.copyWith(
                                            fontSize: 26,
                                            height: 28 / 26,
                                            color: muted,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                                if (secondary != null) ...[
                                  const SizedBox(height: AppDimens.space2),
                                  Text(
                                    secondary!,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: AppTextStyle.bodyMedium.copyWith(
                                      color: muted,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: AppDimens.space12),
                          _StorageArc(
                            fraction: used,
                            color: onHero,
                            track: onHero.withValues(alpha: 0.18),
                            labelColor: onHero,
                          ),
                        ],
                      ),
                      const SizedBox(height: AppDimens.space16),
                      _CapacityBar(
                        fraction: used,
                        fill: onHero,
                        track: onHero.withValues(alpha: 0.16),
                      ),
                      const SizedBox(height: AppDimens.space12),
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              detail,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.bodySmall.copyWith(
                                color: quiet,
                              ),
                            ),
                          ),
                          if (trailing != null) ...[
                            const SizedBox(width: AppDimens.space12),
                            trailing!,
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Chunky rounded capacity bar: the at-a-glance fill reading under the metric.
class _CapacityBar extends StatelessWidget {
  final double fraction;
  final Color fill;
  final Color track;

  const _CapacityBar({
    required this.fraction,
    required this.fill,
    required this.track,
  });

  @override
  Widget build(BuildContext context) {
    final value = fraction.clamp(0.0, 1.0).toDouble();
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppShape.pill),
      child: SizedBox(
        height: 10,
        child: Stack(
          fit: StackFit.expand,
          children: [
            ColoredBox(color: track),
            FractionallySizedBox(
              alignment: Alignment.centerLeft,
              widthFactor: value,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: fill,
                  borderRadius: BorderRadius.circular(AppShape.pill),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Radial storage gauge with the percentage in the centre.
class _StorageArc extends StatelessWidget {
  final double fraction;
  final Color color;
  final Color track;
  final Color labelColor;

  const _StorageArc({
    required this.fraction,
    required this.color,
    required this.track,
    required this.labelColor,
  });

  @override
  Widget build(BuildContext context) {
    final percent = (fraction * 100).round();
    return Semantics(
      label: 'Storage use',
      value: '$percent%',
      child: SizedBox(
        width: 96,
        height: 96,
        child: CustomPaint(
          painter: _StorageArcPainter(
            fraction: fraction,
            color: color,
            track: track,
          ),
          child: Center(
            child: Text(
              '$percent%',
              style: AppTextStyle.statValue.copyWith(
                color: labelColor,
                fontSize: 23,
                height: 25 / 23,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _StorageArcPainter extends CustomPainter {
  final double fraction;
  final Color color;
  final Color track;

  const _StorageArcPainter({
    required this.fraction,
    required this.color,
    required this.track,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = math.min(size.width, size.height) / 2 - 6;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const start = -math.pi / 2;
    const sweep = math.pi * 2;

    final trackPaint = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, start, sweep, false, trackPaint);

    if (fraction <= 0) return;
    final progressPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 10
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, start, sweep * fraction.clamp(0.0, 1.0), false,
        progressPaint);
  }

  @override
  bool shouldRepaint(covariant _StorageArcPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.color != color ||
      oldDelegate.track != track;
}
