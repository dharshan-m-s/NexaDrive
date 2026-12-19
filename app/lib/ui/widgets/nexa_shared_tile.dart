import 'package:flutter/material.dart';

import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_avatar.dart';
import 'nexa_expressive.dart';
import 'nexa_file_glyph.dart';

/// Shared-file row used by the Shared tab and the dashboard.
///
/// The file itself is the primary artwork; a small collaborator avatar sits on
/// the edge so ownership is personal without competing with the filename.
class NexaSharedTile extends StatelessWidget {
  final String name;
  final String path;
  final bool isFolder;
  final String? person;
  final String subtitle;
  final Widget? badge;
  final Widget? trailing;
  final bool loading;
  final VoidCallback? onTap;

  /// True for items shared by the current user, which carry a lime outgoing
  /// identity mark instead of a collaborator avatar.
  final bool sent;

  const NexaSharedTile({
    super.key,
    required this.name,
    required this.path,
    required this.subtitle,
    this.badge,
    this.isFolder = false,
    this.person,
    this.trailing,
    this.loading = false,
    this.onTap,
    this.sent = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final personName = (person ?? '').trim();
    final avatarName = personName.isEmpty ? 'Shared' : personName;

    return Semantics(
      label: sent
          ? '${isFolder ? 'Folder' : 'File'} $path, shared by you'
          : '${isFolder ? 'Folder' : 'File'} $path, shared by $avatarName',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.rowInset,
              vertical: AppDimens.space10,
            ),
            child: Row(
              children: [
                // The file sits in its own tonal badge; the owner's small
                // avatar is a deliberate corner seal with a ring the colour of
                // the row, never a large disc over the glyph.
                SizedBox(
                  width: AppDimens.iconTileLarge + AppDimens.space4,
                  height: AppDimens.iconTileLarge + AppDimens.space4,
                  child: Stack(
                    clipBehavior: Clip.none,
                    children: [
                      Positioned(
                        left: 0,
                        top: 2,
                        child: Container(
                          width: AppDimens.iconTileLarge,
                          height: AppDimens.iconTileLarge,
                          alignment: Alignment.center,
                          decoration: BoxDecoration(
                            color: Color.alphaBlend(
                              (sent ? scheme.primary : scheme.secondary)
                                  .withValues(
                                alpha: scheme.brightness == Brightness.dark
                                    ? 0.12
                                    : 0.08,
                              ),
                              scheme.surfaceContainer,
                            ),
                            borderRadius:
                                BorderRadius.circular(AppShape.control),
                          ),
                          child: isFolder
                              ? const NexaFileGlyph.folder(size: 28)
                              : NexaFileGlyph(name: name, size: 28),
                        ),
                      ),
                      Positioned(
                        right: 0,
                        bottom: 0,
                        child: sent
                            ? Semantics(
                                label: 'Shared by you',
                                child: NexaExpressiveBadge(
                                  icon: Icons.north_east_rounded,
                                  tone: NexaTone.primary,
                                  active: true,
                                  size: 24,
                                  iconSize: 13,
                                  sides: 8,
                                ),
                              )
                            : Container(
                                padding: const EdgeInsets.all(2),
                                decoration: BoxDecoration(
                                  color: scheme.surfaceContainerLow,
                                  shape: BoxShape.circle,
                                ),
                                child: NexaAvatar(name: avatarName, radius: 12),
                              ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppDimens.space16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.rowTitle.copyWith(
                          color: scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: AppDimens.space4),
                      Text(
                        subtitle,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.bodySmall.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      if (badge != null) ...[
                        const SizedBox(height: AppDimens.space6),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: badge!,
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: AppDimens.space8),
                if (loading)
                  SizedBox(
                    width: AppDimens.iconSmall,
                    height: AppDimens.iconSmall,
                    child: CircularProgressIndicator(
                      strokeWidth: 2,
                      color: scheme.primary,
                    ),
                  )
                else
                  trailing ?? const SizedBox.shrink(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
