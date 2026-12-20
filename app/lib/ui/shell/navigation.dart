import 'package:flutter/material.dart';
import '../../../core/design/app_colors.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_motion.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../widgets/nexa_expressive.dart';
import '../widgets/nexa_organic_shape.dart';

/// Desktop navigation — an ii-tools style grouped rail.
///
/// The rail is a pane (`surfaceContainerLow`). Primary destinations share one
/// grouped shape with 3 dp joints; utilities get their own quieter group; the
/// settings row sits at the bottom, where the reference keeps it. Selection
/// fills the row with the primary container and the row's badge becomes the
/// scalloped state shape.
class SideNavigation extends StatelessWidget {
  final int index;
  final ValueChanged<int> onSelected;
  final VoidCallback onSync;
  final VoidCallback onTransfers;
  final VoidCallback onNotifications;
  final String? accountName;
  final String? accountDetail;

  const SideNavigation({
    super.key,
    required this.index,
    required this.onSelected,
    required this.onSync,
    required this.onTransfers,
    required this.onNotifications,
    this.accountName,
    this.accountDetail,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return SizedBox(
      width: AppDimens.navRailWidth,
      child: ColoredBox(
        color: scheme.surfaceContainerLow,
        child: SafeArea(
          right: false,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _BrandHeader(),
              Expanded(
                child: ListView(
                  padding: const EdgeInsets.fromLTRB(
                    AppDimens.space12,
                    0,
                    AppDimens.space12,
                    AppDimens.space12,
                  ),
                  children: [
                    const _RailLabel('Library'),
                    _RailGroup(
                      children: [
                        SideNavItem(
                          icon: Icons.home_outlined,
                          selectedIcon: Icons.home_rounded,
                          label: 'Home',
                          selected: index == 0,
                          onTap: () => onSelected(0),
                        ),
                        SideNavItem(
                          icon: Icons.folder_outlined,
                          selectedIcon: Icons.folder_rounded,
                          label: 'My files',
                          selected: index == 1,
                          onTap: () => onSelected(1),
                        ),
                        SideNavItem(
                          icon: Icons.people_outline_rounded,
                          selectedIcon: Icons.people_rounded,
                          label: 'Shared',
                          selected: index == 2,
                          onTap: () => onSelected(2),
                        ),
                        SideNavItem(
                          icon: Icons.photo_library_outlined,
                          selectedIcon: Icons.photo_library_rounded,
                          label: 'Photos',
                          selected: index == 3,
                          onTap: () => onSelected(3),
                        ),
                      ],
                    ),
                    const _RailLabel('Housekeeping'),
                    _RailGroup(
                      children: [
                        SideNavItem(
                          icon: Icons.delete_outline_rounded,
                          selectedIcon: Icons.delete_rounded,
                          label: 'Trash',
                          selected: index == 4,
                          onTap: () => onSelected(4),
                        ),
                        SideNavItem(
                          icon: Icons.cloud_upload_outlined,
                          selectedIcon: Icons.cloud_upload_rounded,
                          label: 'Transfers',
                          selected: false,
                          onTap: onTransfers,
                        ),
                        SideNavItem(
                          icon: Icons.sync_rounded,
                          selectedIcon: Icons.sync_rounded,
                          label: 'Sync center',
                          selected: false,
                          onTap: onSync,
                        ),
                        SideNavItem(
                          icon: Icons.notifications_outlined,
                          selectedIcon: Icons.notifications_rounded,
                          label: 'Notifications',
                          selected: false,
                          onTap: onNotifications,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(
                  AppDimens.space12,
                  0,
                  AppDimens.space12,
                  AppDimens.space8,
                ),
                child: _RailGroup(
                  children: [
                    SideNavItem(
                      icon: Icons.settings_outlined,
                      selectedIcon: Icons.settings_rounded,
                      label: 'Settings',
                      selected: index == 5,
                      onTap: () => onSelected(5),
                    ),
                  ],
                ),
              ),
              if (accountName != null && accountName!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppDimens.space12,
                    0,
                    AppDimens.space12,
                    AppDimens.space16,
                  ),
                  child: _RailAccount(
                    name: accountName!,
                    detail: accountDetail,
                    onTap: () => onSelected(5),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _BrandHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space20,
        AppDimens.space24,
        AppDimens.space20,
        AppDimens.space20,
      ),
      child: Row(
        children: [
          NexaOrganicShape(
            kind: NexaOrganicKind.deepFlower,
            color: AppColors.limePanelFor(scheme.brightness),
            size: AppDimens.iconTileLarge,
            sides: 10,
            child: Icon(
              Icons.cloud_rounded,
              color: AppColors.onLimePanelFor(scheme.brightness),
              size: AppDimens.iconMedium,
            ),
          ),
          const SizedBox(width: AppDimens.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'NexaDrive',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.expressiveRow.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
                Text(
                  'Private cloud',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.bodySmall.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _RailLabel extends StatelessWidget {
  final String text;
  const _RailLabel(this.text);

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space12,
        AppDimens.space12,
        AppDimens.space12,
        AppDimens.space8,
      ),
      child: Text(
        text.toUpperCase(),
        style: AppTextStyle.expressiveCaption.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }
}

class _RailGroup extends StatelessWidget {
  final List<Widget> children;
  const _RailGroup({required this.children});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const inset = EdgeInsets.all(3);
    return ClipRRect(
      borderRadius: BorderRadius.circular(AppShape.group),
      child: ColoredBox(
        color: scheme.surfaceContainer,
        child: Padding(
          padding: inset,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (var i = 0; i < children.length; i++) ...[
                if (i > 0) const SizedBox(height: 3),
                ClipRRect(
                  borderRadius: AppShape.groupedRowRadius(
                    outerRadius: AppShape.group,
                    padding: inset,
                    isFirst: i == 0,
                    isLast: i == children.length - 1,
                  ),
                  child: children[i],
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// A single rail row. Selection is carried by the tonal fill and the shape of
/// its badge, not by a line or an underline.
class SideNavItem extends StatelessWidget {
  final IconData icon;
  final IconData? selectedIcon;
  final String label;
  final bool selected;
  final VoidCallback? onTap;

  const SideNavItem({
    super.key,
    required this.icon,
    this.selectedIcon,
    required this.label,
    required this.selected,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fill =
        selected ? scheme.primaryContainer : scheme.surfaceContainerLow;
    final content = selected ? scheme.onPrimaryContainer : scheme.onSurface;

    return Semantics(
      button: true,
      selected: selected,
      label: label,
      child: Material(
        color: fill,
        surfaceTintColor: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          hoverColor: scheme.primary.withValues(alpha: 0.07),
          child: AnimatedContainer(
            duration: AppMotion.resolve(context, AppMotion.fast),
            curve: AppMotion.curveFor(context, AppMotion.standard),
            constraints: const BoxConstraints(minHeight: 52),
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.space12,
              vertical: AppDimens.space6,
            ),
            child: Row(
              children: [
                Icon(
                  selected ? (selectedIcon ?? icon) : icon,
                  size: AppDimens.iconMedium,
                  color: selected ? content : scheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppDimens.space12),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.expressiveRow.copyWith(
                      color: content,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (selected)
                  NexaStateShape(
                    active: true,
                    color: content,
                    size: 22,
                    sides: 8,
                    child: Icon(
                      Icons.check_rounded,
                      size: 13,
                      color: scheme.primaryContainer,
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

/// Signed-in identity footer: the account the rail is acting for, with the
/// server it is connected to. Tapping opens Settings.
class _RailAccount extends StatelessWidget {
  final String name;
  final String? detail;
  final VoidCallback onTap;

  const _RailAccount({
    required this.name,
    required this.detail,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final brightness = scheme.brightness;
    final initial = name.trim().isEmpty
        ? '?'
        : String.fromCharCode(name.trim().runes.first).toUpperCase();
    return Semantics(
      button: true,
      label: 'Account $name${detail == null ? '' : ', $detail'}',
      child: Material(
        color: scheme.surfaceContainer,
        surfaceTintColor: Colors.transparent,
        borderRadius: BorderRadius.circular(AppShape.group),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.space12,
              vertical: AppDimens.space10,
            ),
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: AppColors.limePanelFor(brightness),
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    initial,
                    style: AppTextStyle.expressiveRow.copyWith(
                      color: AppColors.onLimePanelFor(brightness),
                    ),
                  ),
                ),
                const SizedBox(width: AppDimens.space10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.expressiveRow.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                      if (detail != null && detail!.isNotEmpty)
                        Text(
                          detail!,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.bodySmall.copyWith(
                            color: scheme.onSurfaceVariant,
                          ),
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
