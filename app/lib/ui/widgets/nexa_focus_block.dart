import 'package:flutter/material.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_organic_shape.dart';

/// Material 3 quick-action block.
///
/// Evolved from a generic rectangular icon well into an expressive feature
/// block: a scalloped organic icon badge, a clear title and supporting line,
/// on a neutral grouped surface.
class NexaFocusBlock extends StatelessWidget {
  final IconData icon;
  final Color? tint;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool showChevron;
  final NexaFocusBlockLayout layout;

  const NexaFocusBlock({
    super.key,
    required this.icon,
    required this.title,
    this.tint,
    this.subtitle,
    this.onTap,
    this.showChevron = false,
    this.layout = NexaFocusBlockLayout.vertical,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final accent = tint ?? scheme.primary;
    final horizontal = layout == NexaFocusBlockLayout.horizontal;
    final badgeSize = horizontal ? 48.0 : 56.0;

    final badge = NexaOrganicShape(
      kind: NexaOrganicKind.softScallop,
      color: accent.withValues(
        alpha: scheme.brightness == Brightness.dark ? 0.22 : 0.14,
      ),
      size: badgeSize,
      sides: 10,
      child: Icon(
        icon,
        size: horizontal ? AppDimens.iconMedium : 26,
        color: accent,
      ),
    );

    final text = Column(
      crossAxisAlignment:
          horizontal ? CrossAxisAlignment.start : CrossAxisAlignment.center,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          title,
          textAlign: horizontal ? TextAlign.start : TextAlign.center,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.expressiveRow.copyWith(color: scheme.onSurface),
        ),
        if (subtitle != null) ...[
          const SizedBox(height: 2),
          Text(
            subtitle!,
            textAlign: horizontal ? TextAlign.start : TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: AppTextStyle.bodySmall.copyWith(
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );

    final content = horizontal
        ? Row(
            children: [
              badge,
              const SizedBox(width: AppDimens.space12),
              Expanded(child: text),
              if (showChevron && onTap != null)
                Icon(
                  Icons.chevron_right_rounded,
                  size: AppDimens.iconMedium,
                  color: scheme.onSurfaceVariant,
                ),
            ],
          )
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  badge,
                  const Spacer(),
                  if (showChevron && onTap != null)
                    Icon(
                      Icons.arrow_outward_rounded,
                      size: AppDimens.iconSmall,
                      color: scheme.onSurfaceVariant,
                    ),
                ],
              ),
              const SizedBox(height: AppDimens.space12),
              text,
            ],
          );

    return Material(
      color: scheme.surfaceContainer,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(AppShape.group),
      ),
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(AppDimens.space16),
          child: content,
        ),
      ),
    );
  }
}

enum NexaFocusBlockLayout { vertical, horizontal }
