import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../core/design/app_colors.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_organic_shape.dart';

/// The dashboard storage hero: one confident neutral surface that states how
/// much space the account uses, how full it is and where to look next.
///
/// The hero is a charcoal tonal panel (a warm neutral panel in light mode),
/// not a full-colour gradient. Lime is reserved for the usage ring and the
/// active status, so the metric and the dial carry the composition.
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
    final dark = scheme.brightness == Brightness.dark;
    final used = fraction.clamp(0.0, 1.0).toDouble();
    final percent = (used * 100).round();

    final background = dark ? const Color(0xFF2E2E33) : const Color(0xFFF0EBE4);
    final onHero = dark ? AppColors.inkDark : AppColors.inkLight;
    final quiet = onHero.withValues(alpha: 0.68);
    final accent = AppColors.primaryFor(scheme.brightness);
    final gradient = LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [
        Color.lerp(background, onHero, dark ? 0.06 : 0.02)!,
        background,
        Color.lerp(background, Colors.black, dark ? 0.16 : 0.05)!,
      ],
      stops: const [0.0, 0.55, 1.0],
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
          splashColor: accent.withValues(alpha: 0.14),
          highlightColor: accent.withValues(alpha: 0.06),
          child: Ink(
            decoration: BoxDecoration(gradient: gradient),
            child: Stack(
              children: [
                Positioned(
                  right: -74,
                  top: -84,
                  child: NexaDecorativeShape(
                    kind: dark
                        ? NexaOrganicKind.deepFlower
                        : NexaOrganicKind.softScallop,
                    color: accent,
                    size: 250,
                    opacity: dark ? 0.16 : 0.20,
                    sides: 11,
                  ),
                ),
                Positioned(
                  left: -80,
                  bottom: -110,
                  child: NexaDecorativeShape(
                    kind: NexaOrganicKind.blob,
                    color: accent,
                    size: 200,
                    opacity: dark ? 0.07 : 0.10,
                    phase: 0.8,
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
                            width: 8,
                            height: 8,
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
                                color: quiet,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppDimens.space10,
                              vertical: AppDimens.space4,
                            ),
                            decoration: BoxDecoration(
                              color: accent,
                              borderRadius:
                                  BorderRadius.circular(AppShape.pill),
                            ),
                            child: Text(
                              '$percent% used',
                              style: AppTextStyle.chipLabel.copyWith(
                                color: AppColors.onLimePanelFor(
                                  scheme.brightness,
                                ),
                              ),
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
                                        const SizedBox(width: AppDimens.space6),
                                        Text(
                                          unit!,
                                          style:
                                              AppTextStyle.statValue.copyWith(
                                            fontSize: 26,
                                            height: 28 / 26,
                                            color: quiet,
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
                                    style: AppTextStyle.live.copyWith(
                                      color: quiet,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                          const SizedBox(width: AppDimens.space12),
                          _StorageArc(
                            fraction: used,
                            color: accent,
                            track: onHero.withValues(alpha: 0.12),
                            labelColor: onHero,
                          ),
                        ],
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
                          if (onTap != null) ...[
                            const SizedBox(width: AppDimens.space12),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: AppDimens.space12,
                                vertical: AppDimens.space6,
                              ),
                              decoration: BoxDecoration(
                                color: onHero.withValues(alpha: 0.12),
                                borderRadius:
                                    BorderRadius.circular(AppShape.pill),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    actionLabel,
                                    style: AppTextStyle.chipLabel.copyWith(
                                      color: onHero,
                                    ),
                                  ),
                                  const SizedBox(width: AppDimens.space4),
                                  Icon(
                                    Icons.arrow_outward_rounded,
                                    size: AppDimens.iconSmall,
                                    color: onHero,
                                  ),
                                ],
                              ),
                            ),
                          ],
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
        width: 104,
        height: 104,
        child: CustomPaint(
          painter: _StorageArcPainter(
            fraction: fraction,
            color: color,
            track: track,
          ),
          child: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  '$percent',
                  style: AppTextStyle.statValue.copyWith(
                    color: labelColor,
                    fontSize: 26,
                    height: 27 / 26,
                  ),
                ),
                Text(
                  '%',
                  style: AppTextStyle.expressiveCaption.copyWith(
                    color: labelColor.withValues(alpha: 0.72),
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
    final radius = math.min(size.width, size.height) / 2 - 7;
    final rect = Rect.fromCircle(center: center, radius: radius);
    const start = -math.pi / 2;
    const sweep = math.pi * 2;

    final trackPaint = Paint()
      ..color = track
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, start, sweep, false, trackPaint);

    if (fraction <= 0) return;
    final progressPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 12
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(
      rect,
      start,
      sweep * fraction.clamp(0.0, 1.0),
      false,
      progressPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _StorageArcPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.color != color ||
      oldDelegate.track != track;
}
