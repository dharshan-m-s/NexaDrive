import 'package:flutter/material.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_button.dart';
import 'nexa_expressive.dart';
import 'nexa_surface.dart';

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
    final base = size < 52 ? 52.0 : size;
    return ExcludeSemantics(
      child: SizedBox(
        width: base + AppDimens.space24,
        height: base + AppDimens.space24,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // A quiet tonal disc behind the scalloped mark: grounded at the
            // lower-left so the two shapes read as one composition instead of
            // a stray decorative ear.
            Positioned(
              left: 0,
              bottom: base * 0.04,
              child: Opacity(
                opacity: 0.75,
                child: Container(
                  width: base * 0.58,
                  height: base * 0.58,
                  decoration: BoxDecoration(
                    color: scheme.secondaryContainer,
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            ),
            NexaStateShape(
              active: true,
              color: scheme.primaryContainer,
              size: base,
              sides: 12,
              child: Icon(
                icon,
                size: base * 0.44,
                color: scheme.onPrimaryContainer,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Standard empty state with illustration, title, hint, and action.
///
/// The state is a composed tonal panel rather than a lone icon on a blank
/// page: a layered scalloped mark, a strong title, a quiet hint and a tonal
/// action sit on one `surfaceContainerLow` surface.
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

    final content = NexaSurface(
      level: NexaSurfaceLevel.surface,
      radius: AppShape.card,
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space24,
        vertical: AppDimens.space24,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _EmptyIllustration(
            icon: icon,
            size: iconSize,
            accent: scheme.primary,
          ),
          const SizedBox(height: AppDimens.space16),
          Text(
            title,
            textAlign: TextAlign.center,
            style: AppTextStyle.title3.copyWith(color: scheme.onSurface),
          ),
          if (hint != null) ...[
            const SizedBox(height: AppDimens.space6),
            Text(
              hint!,
              textAlign: TextAlign.center,
              style: AppTextStyle.bodyMedium.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
          if (actionLabel != null && onAction != null) ...[
            const SizedBox(height: AppDimens.space16),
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
      padding: const EdgeInsets.symmetric(horizontal: AppDimens.pageMargin),
      children: [
        SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.24,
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
