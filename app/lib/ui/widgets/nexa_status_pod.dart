import 'package:flutter/material.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import '../../core/design/nexa_surfaces.dart';
import 'nexa_organic_shape.dart';

/// Compact expressive status panel: a scalloped status illustration, a clear
/// title and supporting line, with optional trailing state or chevron.
class NexaStatusPod extends StatelessWidget {
  final IconData icon;
  final Color tint;
  final String title;
  final String subtitle;
  final String? trailing;
  final VoidCallback? onTap;

  const NexaStatusPod({
    super.key,
    required this.icon,
    required this.tint,
    required this.title,
    required this.subtitle,
    this.trailing,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;

    return NexaSurface(
      level: NexaSurfaceLevel.surface,
      radius: AppShape.group,
      padding: const EdgeInsets.all(AppDimens.space16),
      onTap: onTap,
      child: Row(
        children: [
          NexaOrganicShape(
            kind: NexaOrganicKind.softScallop,
            color: tint.withValues(alpha: dark ? 0.20 : 0.14),
            size: AppDimens.iconTileLarge,
            sides: 10,
            child: Icon(icon, size: AppDimens.iconMedium, color: tint),
          ),
          const SizedBox(width: AppDimens.space16),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.expressiveRow.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: AppDimens.space4),
                Text(
                  subtitle,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.bodySmall.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: AppDimens.space12),
            Text(
              trailing!,
              style: AppTextStyle.chipLabel.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (onTap != null) ...[
            const SizedBox(width: AppDimens.space8),
            Icon(
              Icons.chevron_right_rounded,
              size: AppDimens.iconMedium,
              color: scheme.onSurfaceVariant,
            ),
          ],
        ],
      ),
    );
  }
}
