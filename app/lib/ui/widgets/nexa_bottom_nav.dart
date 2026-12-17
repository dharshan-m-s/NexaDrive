import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_haptics.dart';
import '../../core/design/app_motion.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';

/// Full-width Material 3 navigation bar for compact windows.
///
/// The old floating pill is gone. The bar is docked to the bottom edge of the
/// window, uses the `surfaceContainerHigh` tonal role, and marks the active
/// destination with a spring-driven tonal indicator behind the icon. The
/// selected icon is the filled variant; the label stays quiet.
class NexaBottomNav extends StatelessWidget {
  final int currentIndex;
  final ValueChanged<int> onTap;
  final List<NexaBottomNavItem> items;

  const NexaBottomNav({
    super.key,
    required this.currentIndex,
    required this.onTap,
    required this.items,
  });

  /// Navigation labels follow text scale up to 1.3x. Beyond that, five equal
  /// destinations would collide on a narrow phone. Body content still scales
  /// fully; the icon and semantics label carry the destination at large text.
  static const double maxLabelTextScale = 1.3;

  static double labelTextScale(BuildContext context) =>
      MediaQuery.textScalerOf(context).scale(1).clamp(1.0, maxLabelTextScale);

  /// Height the bar needs at the current clamped label scale.
  static double resolveHeight(BuildContext context) {
    final scale = labelTextScale(context);
    final content = AppDimens.space8 * 2 +
        AppDimens.iconMedium +
        AppDimens.space4 +
        16.0 * scale;
    return math.max(AppDimens.bottomNavHeight, content).ceilToDouble();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final height = resolveHeight(context);
    return Material(
      color: scheme.surfaceContainerHigh,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      clipBehavior: Clip.antiAlias,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      child: SizedBox(
        width: double.infinity,
        height: height,
        child: _NavRow(
          items: items,
          currentIndex: currentIndex,
          onTap: onTap,
        ),
      ),
    );
  }
}

class _NavRow extends StatefulWidget {
  final List<NexaBottomNavItem> items;
  final int currentIndex;
  final ValueChanged<int> onTap;

  const _NavRow({
    required this.items,
    required this.currentIndex,
    required this.onTap,
  });

  @override
  State<_NavRow> createState() => _NavRowState();
}

class _NavRowState extends State<_NavRow> with SingleTickerProviderStateMixin {
  late final AnimationController _selection = AnimationController.unbounded(
    vsync: this,
    value: _safeIndex(widget.currentIndex).toDouble(),
    debugLabel: 'NexaBottomNav.selection',
  );

  int _safeIndex(int index) {
    if (widget.items.isEmpty) return 0;
    return index.clamp(0, widget.items.length - 1);
  }

  @override
  void didUpdateWidget(covariant _NavRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.currentIndex != widget.currentIndex ||
        oldWidget.items.length != widget.items.length) {
      _moveSelection();
    }
  }

  void _moveSelection() {
    final target = _safeIndex(widget.currentIndex).toDouble();
    if (AppMotion.reducedMotion(context)) {
      _selection
        ..stop()
        ..value = target;
      return;
    }
    _selection.animateWith(
      SpringSimulation(
        AppMotion.pillSpring,
        _selection.value,
        target,
        _selection.velocity,
      ),
    );
  }

  @override
  void dispose() {
    _selection.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final items = widget.items;
    if (items.isEmpty) return const SizedBox.shrink();

    return LayoutBuilder(
      builder: (context, constraints) {
        final count = items.length;
        final itemWidth = constraints.maxWidth / count;
        final height = NexaBottomNav.resolveHeight(context);
        // The travelling indicator is a wide scalloped pill — the same state
        // shape family as active badges, sized to sit behind the icon and read
        // as a deliberate marker rather than a circular sticker.
        const indicatorWidth = 64.0;
        const indicatorHeight = 34.0;
        final indicatorTop = (height - 28 - indicatorHeight) / 2 + 6;

        return AnimatedBuilder(
          animation: _selection,
          builder: (context, _) {
            final selectedPosition =
                _selection.value.clamp(0.0, (count - 1).toDouble());
            final left = selectedPosition * itemWidth +
                (itemWidth - indicatorWidth) / 2;

            return Stack(
              fit: StackFit.expand,
              children: [
                if (widget.currentIndex >= 0 && widget.currentIndex < count)
                  Positioned(
                    left: left,
                    top: indicatorTop,
                    width: indicatorWidth,
                    height: indicatorHeight,
                    child: DecoratedBox(
                      decoration: ShapeDecoration(
                        color: scheme.primaryContainer,
                        shape: const NexaStateShapeBorder(
                          sides: 12,
                          progress: 1,
                          depth: 0.12,
                        ),
                      ),
                      child: const SizedBox.expand(),
                    ),
                  ),
                Row(
                  children: List.generate(count, (index) {
                    return Expanded(
                      child: _NavItem(
                        item: items[index],
                        height: height,
                        isSelected: index == widget.currentIndex,
                        onTap: () => widget.onTap(index),
                      ),
                    );
                  }),
                ),
              ],
            );
          },
        );
      },
    );
  }
}

class _NavItem extends StatelessWidget {
  final NexaBottomNavItem item;
  final double height;
  final bool isSelected;
  final VoidCallback onTap;

  const _NavItem({
    required this.item,
    required this.height,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final activeColor = scheme.onPrimaryContainer;
    final inactiveColor = scheme.onSurfaceVariant;
    final motion = AppMotion.resolve(context, AppMotion.fast);
    final curves = AppMotion.curveFor(context, AppMotion.enter);

    return Semantics(
      button: true,
      selected: isSelected,
      label: item.label,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () {
            if (!isSelected) AppHaptics.selection();
            onTap();
          },
          child: SizedBox(
            height: height,
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                AnimatedScale(
                  scale: motion == Duration.zero
                      ? 1.0
                      : (isSelected ? 1.04 : 1.0),
                  duration: motion,
                  curve: curves,
                  child: AnimatedSwitcher(
                    duration: motion,
                    switchInCurve:
                        AppMotion.curveFor(context, AppMotion.enter),
                    switchOutCurve: AppMotion.curveFor(context, AppMotion.exit),
                    transitionBuilder: (child, animation) => FadeTransition(
                      opacity: animation,
                      child: child,
                    ),
                    child: Icon(
                      isSelected ? item.selectedIcon : item.icon,
                      key: ValueKey<bool>(isSelected),
                      size: AppDimens.iconMedium,
                      color: isSelected ? activeColor : inactiveColor,
                    ),
                  ),
                ),
                const SizedBox(height: AppDimens.space4),
                AnimatedDefaultTextStyle(
                  duration: motion,
                  curve: AppMotion.curveFor(context, AppMotion.standard),
                  style: AppTextStyle.resolve(
                    context,
                    AppTextStyle.navLabel.copyWith(
                      color: isSelected ? scheme.onSurface : inactiveColor,
                      fontVariations: <FontVariation>[
                        FontVariation('wght', isSelected ? 720 : 560),
                        const FontVariation('wdth', 100),
                        const FontVariation('ROND', 40),
                        const FontVariation('opsz', 14),
                      ],
                    ),
                  ),
                  child: Text(
                    item.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textScaler: TextScaler.linear(
                      NexaBottomNav.labelTextScale(context),
                    ),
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

/// Bottom navigation item definition.
class NexaBottomNavItem {
  final IconData icon;
  final IconData selectedIcon;
  final String label;

  const NexaBottomNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });
}

/// Standard NexaDrive bottom navigation items.
class NexaBottomNavItems {
  static const List<NexaBottomNavItem> primary = [
    NexaBottomNavItem(
      icon: Icons.home_outlined,
      selectedIcon: Icons.home_rounded,
      label: 'Home',
    ),
    NexaBottomNavItem(
      icon: Icons.folder_outlined,
      selectedIcon: Icons.folder_rounded,
      label: 'Files',
    ),
    NexaBottomNavItem(
      icon: Icons.people_outline_rounded,
      selectedIcon: Icons.people_rounded,
      label: 'Shared',
    ),
    NexaBottomNavItem(
      icon: Icons.photo_library_outlined,
      selectedIcon: Icons.photo_library_rounded,
      label: 'Photos',
    ),
    NexaBottomNavItem(
      icon: Icons.more_horiz_rounded,
      selectedIcon: Icons.more_horiz_rounded,
      label: 'More',
    ),
  ];
}
