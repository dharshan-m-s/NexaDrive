import 'package:flutter/material.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_typography.dart';
import 'nexa_button.dart';
import 'nexa_expressive.dart';

/// Layered tonal artwork for empty states — no optical glass or heavy shadows.
class _EmptyIllustration extends StatelessWidget {
  final IconData icon;
  final double size;
  final Color accent;

  const _EmptyIllustration({
    required this.icon,
    required this.size,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // One confident primary-container shape carries the state. It matches the
    // active state shape used by the navigation and badges, so empty screens
    // still read as the same product.
    final base = size < 52 ? 52.0 : size;
    return ExcludeSemantics(
      child: NexaStateShape(
        active: true,
        color: scheme.primaryContainer,
        size: base + AppDimens.space12,
        sides: 12,
        child: Icon(
          icon,
          size: base * 0.46,
          color: scheme.onPrimaryContainer,
        ),
      ),
    );
  }
}

/// Standard empty state with illustration, title, hint, and action.
class NexaEmptyState extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? hint;
  final String? actionLabel;
  final VoidCallback? onAction;
  final Widget? secondary;
  final bool centered;
  final IconData actionIcon;
  final double iconSize;

  const NexaEmptyState({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.actionLabel,
    this.onAction,
    this.secondary,
    this.centered = false,
    this.actionIcon = Icons.add_rounded,
    this.iconSize = 64,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    final content = Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space32,
        vertical: AppDimens.space16,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _EmptyIllustration(
            icon: icon,
            size: iconSize,
            accent: scheme.primary,
          ),
          const SizedBox(height: AppDimens.space12),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTextStyle.groupTitle.copyWith(color: scheme.onSurface),
          ),
          if (hint != null) ...[
            const SizedBox(height: AppDimens.space4),
            Text(
              hint!,
              textAlign: TextAlign.center,
              style: AppTextStyle.bodyMedium.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: AppDimens.space12),
            NexaTextButton(
              onPressed: onAction,
              icon: Icon(actionIcon, size: AppDimens.iconSmall),
              child: Text(actionLabel!),
            ),
          ],
          if (secondary != null) ...[
            const SizedBox(height: AppDimens.space12),
            secondary!,
          ],
        ],
      ),
    );

    if (!centered) return content;
    return Center(child: content);
  }
}

/// Full-screen empty state for use in scrollable lists.
class NexaEmptyStateFullScreen extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? hint;
  final String? actionLabel;
  final VoidCallback? onAction;

  const NexaEmptyStateFullScreen({
    super.key,
    required this.icon,
    required this.title,
    this.hint,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return ListView(
      physics: const AlwaysScrollableScrollPhysics(),
      children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.3,
        ),
        NexaEmptyState(
          icon: icon,
          title: title,
          hint: hint,
          actionLabel: actionLabel,
          onAction: onAction,
          centered: true,
        ),
      ],
    );
  }
}

/// Pull-to-refresh wrapper with empty state.
class NexaRefreshableEmptyState extends StatelessWidget {
  final Future<void> Function() onRefresh;
  final IconData icon;
  final String title;
  final String? hint;
  final String? actionLabel;
  final VoidCallback? onAction;

  const NexaRefreshableEmptyState({
    super.key,
    required this.onRefresh,
    required this.icon,
    required this.title,
    this.hint,
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return RefreshIndicator(
      onRefresh: onRefresh,
      child: NexaEmptyStateFullScreen(
        icon: icon,
        title: title,
        hint: hint,
        actionLabel: actionLabel,
        onAction: onAction,
      ),
    );
  }
}
