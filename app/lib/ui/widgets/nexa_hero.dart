import 'package:flutter/material.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_expressive.dart';

/// The dashboard hero: one neutral tonal card that states how much space the
/// account uses, how full it is and where to look next.
///
/// The card uses a neutral surface, not a large green fill. Green is kept for
/// the usage bar, the ornament and the small Insights pill so the data stays
/// prominent while colour means something.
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
    final used = fraction.clamp(0.0, 1.0).toDouble();
    final onHero = scheme.onSurface;
    final muted = scheme.onSurfaceVariant;

    return Semantics(
      button: onTap != null,
      label: '$label, $value${unit == null ? '' : ' $unit'} used',
      hint: onTap == null ? null : 'Opens storage insights',
      child: Material(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(AppShape.card),
        ),
        child: InkWell(
          onTap: onTap,
          child: Stack(
            children: [
              // A big scalloped ornament clipped by the card, as in the
              // reference. It is decorative and excluded from semantics.
              Positioned(
                right: -70,
                top: -86,
                child: ExcludeSemantics(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 0.12,
                      child: NexaStateShape(
                        active: true,
                        color: scheme.primary,
                        size: 220,
                        sides: 12,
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
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.expressiveCaption.copyWith(
                              color: onHero,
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
                              color: scheme.primaryContainer,
                              borderRadius: BorderRadius.circular(999),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  actionLabel,
                                  style: AppTextStyle.chipLabel.copyWith(
                                    color: scheme.onPrimaryContainer,
                                  ),
                                ),
                                const SizedBox(width: AppDimens.space4),
                                Icon(
                                  Icons.arrow_outward_rounded,
                                  size: AppDimens.iconSmall,
                                  color: scheme.onPrimaryContainer,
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
                    _SegmentedUsageBar(
                      fraction: used,
                      color: scheme.primary,
                      track: scheme.surfaceContainerHighest,
                    ),
                    const SizedBox(height: AppDimens.space10),
                    Text(
                      detail,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.bodySmall.copyWith(
                        color: muted,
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

class _SegmentedUsageBar extends StatelessWidget {
  final double fraction;
  final Color color;
  final Color track;

  const _SegmentedUsageBar({
    required this.fraction,
    required this.color,
    required this.track,
  });

  @override
  Widget build(BuildContext context) {
    const segments = 18;
    return Semantics(
      label: 'Storage use',
      value: '${(fraction * 100).round()}%',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(999),
        child: Row(
          children: List.generate(segments, (index) {
            final filled = (index + 1) / segments <= fraction + 0.0001;
            return Expanded(
              child: Container(
                height: AppDimens.space10,
                margin: EdgeInsets.only(
                  right: index == segments - 1 ? 0 : AppDimens.space2,
                ),
                decoration: BoxDecoration(
                  color: filled ? color : track,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            );
          }),
        ),
      ),
    );
  }
}
