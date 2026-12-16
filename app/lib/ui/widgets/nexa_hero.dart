import 'dart:math' as math;

import 'package:flutter/material.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_expressive.dart';

/// The dashboard hero: one confident, full-colour card that states how much
/// space the account uses, how full it is and where to look next.
///
/// In light appearance the card is filled with the cobalt primary; in dark
/// appearance it uses the deep cobalt container, so the surface stays a calm
/// dark blue instead of a bright slab. All content inside resolves from the
/// matching `on*` role, so contrast holds in both appearances and in
/// high-contrast mode without screen-level colours.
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
    final background = dark ? scheme.primaryContainer : scheme.primary;
    final onHero = dark ? scheme.onPrimaryContainer : scheme.onPrimary;
    final muted = onHero.withValues(alpha: 0.86);
    final quiet = onHero.withValues(alpha: 0.76);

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
          splashColor: onHero.withValues(alpha: 0.16),
          highlightColor: onHero.withValues(alpha: 0.08),
          child: Stack(
            children: [
              // One large scalloped mark clipped by the top-right corner. It is
              // the same cookie shape as the brand badge and empty states, kept
              // faint so it frames the metric without competing with it.
              Positioned(
                right: -62,
                top: -74,
                child: ExcludeSemantics(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 0.12,
                      child: NexaStateShape(
                        active: true,
                        color: onHero,
                        size: 220,
                        sides: 9,
                        child: const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ),
              // A second, quieter lobe balances the composition at the lower
              // right where the detail line ends.
              Positioned(
                right: -48,
                bottom: -54,
                child: ExcludeSemantics(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 0.07,
                      child: NexaStateShape(
                        active: true,
                        color: onHero,
                        size: 132,
                        sides: 9,
                        child: const SizedBox.shrink(),
                      ),
                    ),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(AppDimens.space20),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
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
                              horizontal: AppDimens.space10,
                              vertical: AppDimens.space4,
                            ),
                            decoration: BoxDecoration(
                              color: onHero,
                              borderRadius: BorderRadius.circular(999),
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
                    const SizedBox(height: AppDimens.space10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        Flexible(
                          child: Text(
                            value,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.expressiveMetric.copyWith(
                              color: onHero,
                            ),
                          ),
                        ),
                        if (unit != null) ...[
                          const SizedBox(width: AppDimens.space6),
                          Padding(
                            padding: const EdgeInsets.only(bottom: 6),
                            child: Text(
                              unit!,
                              style: AppTextStyle.title2.copyWith(
                                color: onHero,
                              ),
                            ),
                          ),
                        ],
                        if (trailing != null) ...[
                          const Spacer(),
                          trailing!,
                        ],
                      ],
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
                    const SizedBox(height: AppDimens.space16),
                    _UsageCapsule(
                      fraction: used,
                      color: onHero,
                      track: onHero.withValues(alpha: 0.22),
                    ),
                    const SizedBox(height: AppDimens.space10),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.bodySmall.copyWith(
                        color: quiet,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Continuous capsule usage bar. One rounded fill over a quiet rounded track
/// reads faster than a row of dashes and keeps the hero card calm.
class _UsageCapsule extends StatelessWidget {
  final double fraction;
  final Color color;
  final Color track;

  const _UsageCapsule({
    required this.fraction,
    required this.color,
    required this.track,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Storage use',
      value: '${(fraction * 100).round()}%',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: SizedBox(
          height: AppDimens.space10,
          child: LayoutBuilder(
            builder: (context, constraints) {
              final width = fraction > 0
                  ? math.max(10.0, constraints.maxWidth * fraction)
                  : 0.0;
              return Stack(
                fit: StackFit.expand,
                children: [
                  ColoredBox(color: track),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: SizedBox(
                      width: width.clamp(0.0, constraints.maxWidth),
                      height: AppDimens.space10,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: BorderRadius.circular(999),
                        ),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
