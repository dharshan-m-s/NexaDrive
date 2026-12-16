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
    final muted = onHero.withValues(alpha: 0.84);
    final quiet = onHero.withValues(alpha: 0.72);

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
              // A large tonal shape clipped by the card. It is decorative and
              // excluded from semantics.
              Positioned(
                right: -72,
                top: -88,
                child: ExcludeSemantics(
                  child: IgnorePointer(
                    child: Opacity(
                      opacity: 0.10,
                      child: NexaStateShape(
                        active: true,
                        color: onHero,
                        size: 224,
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
                    _SegmentedUsageBar(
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
