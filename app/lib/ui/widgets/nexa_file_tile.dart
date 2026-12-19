import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../core/design/app_colors.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_motion.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import '../../core/models/file_entry.dart';
import '../../core/utils/file_kind.dart';
import '../../core/utils/format.dart';
import 'nexa_expressive.dart';
import 'nexa_file_glyph.dart';
import 'nexa_organic_shape.dart';
import 'nexa_thumb_type_badge.dart';

/// Continuous file row and media-library grid item.
///
/// The row leads with the shared format glyph, states the filename in the
/// expressive row face, and keeps metadata quiet. Every surface (Files,
/// Search, Home, Trash, Shared) uses the same glyph artwork so a PDF looks the
/// same everywhere. The grid item is a preview with the name underneath —
/// never a dashboard card.
class NexaFileTile extends StatelessWidget {
  final FileEntry entry;
  final ValueChanged<FileEntry>? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<FileEntry>? onSecondaryTap;
  final ValueChanged<FileEntry>? onHoverEnter;
  final VoidCallback? onHoverExit;
  final bool selected;
  final bool selecting;
  final Widget? trailing;
  final String? subtitle;
  final bool showChevron;
  final Uint8List? thumbnail;

  /// True when the caller already paints one continuous grouped surface
  /// behind the row. The row then stays transparent so it does not read as a
  /// separate card stacked inside the group.
  final bool grouped;

  /// Adds a dedicated select control beside the preview in list rows.
  ///
  /// Callers that do not support selection leave this null and keep the compact
  /// selection badge used by Home and Search.
  final VoidCallback? onSelectToggle;

  const NexaFileTile({
    super.key,
    required this.entry,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.onHoverEnter,
    this.onHoverExit,
    this.selected = false,
    this.selecting = false,
    this.trailing,
    this.subtitle,
    this.showChevron = true,
    this.thumbnail,
    this.grouped = false,
    this.onSelectToggle,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final details = subtitle ?? _metadata(context, entry);

    return Semantics(
      button: true,
      selected: selected,
      label: '${entry.name}, $details',
      hint: selecting
          ? 'Toggles selection'
          : 'Opens ${entry.isFolder ? 'folder' : 'file'}. Long press and drag to select several.',
      child: Material(
        color: selected
            ? scheme.primaryContainer
            : (grouped ? Colors.transparent : scheme.surfaceContainerLow),
        surfaceTintColor: Colors.transparent,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap == null ? null : () => onTap!(entry),
          onLongPress: onLongPress,
          onSecondaryTap:
              onSecondaryTap == null ? null : () => onSecondaryTap!(entry),
          onHover: (hovering) {
            if (hovering) {
              onHoverEnter?.call(entry);
            } else {
              onHoverExit?.call();
            }
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.rowInset,
              vertical: AppDimens.space12,
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                _leading(),
                const SizedBox(width: AppDimens.space16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        entry.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.expressiveRow.copyWith(
                          color: selected
                              ? scheme.onPrimaryContainer
                              : scheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: AppDimens.space2),
                      Text(
                        details,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.bodySmall.copyWith(
                          color: selected
                              ? scheme.onPrimaryContainer.withValues(alpha: 0.8)
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: AppDimens.space8),
                  trailing!,
                ] else if (entry.isFolder && showChevron)
                  Icon(
                    Icons.chevron_right_rounded,
                    color: scheme.onSurfaceVariant,
                    size: AppDimens.iconSmall,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _leading() {
    if (selecting && onSelectToggle != null) {
      return Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _SelectionToggle(
            name: entry.name,
            selected: selected,
            onTap: onSelectToggle!,
          ),
          const SizedBox(width: AppDimens.space2),
          _FileLeading(entry: entry, thumbnail: thumbnail),
        ],
      );
    }
    if (selecting) return _SelectionBadge(selected: selected);
    return _FileLeading(entry: entry, thumbnail: thumbnail);
  }

  static String _metadata(BuildContext context, FileEntry entry) {
    final parts = <String>[];
    if (entry.isFolder) {
      parts.add('Folder');
    } else if (entry.size != null) {
      parts.add(Format.bytes(entry.size));
    }
    final modified = Format.relTime(entry.modified);
    if (modified.isNotEmpty) parts.add(modified);
    return parts.isEmpty
        ? (entry.isFolder ? 'Folder' : 'File')
        : parts.join(' · ');
  }
}

class _FileLeading extends StatelessWidget {
  final FileEntry entry;
  final Uint8List? thumbnail;

  const _FileLeading({required this.entry, this.thumbnail});

  /// Every list row shares one leading box, so folder, preview and document
  /// rows line up at the same height and text baseline.
  static const double _leadingSize = AppDimens.touchTarget;

  @override
  Widget build(BuildContext context) {
    Widget artwork;
    if (thumbnail != null) {
      artwork = ClipRRect(
        borderRadius: BorderRadius.circular(AppDimens.radiusStandard),
        child: Image.memory(
          thumbnail!,
          width: _leadingSize,
          height: _leadingSize,
          fit: BoxFit.cover,
          filterQuality: FilterQuality.medium,
          gaplessPlayback: true,
          cacheWidth:
              (_leadingSize * MediaQuery.devicePixelRatioOf(context)).round(),
          errorBuilder: (_, __, ___) => _badge(context),
        ),
      );
    } else {
      artwork = _badge(context);
    }
    // Crossfade between the badge placeholder and the loaded preview so a
    // lazily loaded thumbnail appears smoothly instead of popping in.
    final content = AnimatedSwitcher(
      duration: AppMotion.fast,
      switchInCurve: AppMotion.enter,
      switchOutCurve: AppMotion.exit,
      child: artwork,
    );
    if (thumbnail != null) {
      return SizedBox(
        width: _leadingSize,
        height: _leadingSize,
        child: Stack(
          children: [
            Positioned.fill(child: content),
            Positioned(
              top: AppDimens.space4,
              left: AppDimens.space4,
              child: NexaThumbTypeBadge(entry: entry),
            ),
          ],
        ),
      );
    }
    return content;
  }

  Widget _badge(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final folderTint =
        dark ? AppColors.folderOchreDark : AppColors.folderOchreLight;
    return SizedBox(
      width: _leadingSize,
      height: _leadingSize,
      child: entry.isFolder
          ? NexaOrganicShape(
              // Folders are the one list identity that gets an organic field;
              // documents stay quiet so rows stay calm.
              kind: NexaOrganicKind.softScallop,
              color: folderTint.withValues(alpha: dark ? 0.20 : 0.16),
              size: _leadingSize,
              sides: 10,
              child: NexaFileGlyph.folder(
                size: 28,
                color: folderTint,
              ),
            )
          : Center(
              child: NexaFileGlyph(
                name: entry.name,
                type: entry.type,
                size: 40,
              ),
            ),
    );
  }
}

class _SelectionBadge extends StatelessWidget {
  final bool selected;

  const _SelectionBadge({required this.selected});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: AppDimens.iconMedium,
      height: AppDimens.iconMedium,
      child: ExcludeSemantics(
        child: NexaStateShape(
          active: selected,
          color: selected ? scheme.primary : scheme.surfaceContainerHighest,
          size: AppDimens.iconMedium,
          child: selected
              ? Icon(Icons.check_rounded, size: 14, color: scheme.onPrimary)
              : const SizedBox.shrink(),
        ),
      ),
    );
  }
}

/// A 48dp selection handle that sits beside, rather than replaces, the preview.
class _SelectionToggle extends StatelessWidget {
  final String name;
  final bool selected;
  final VoidCallback onTap;

  const _SelectionToggle({
    required this.name,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: AppDimens.touchTarget,
      height: AppDimens.touchTarget,
      child: IconButton(
        tooltip: 'Select $name',
        onPressed: onTap,
        icon: Icon(
          selected ? Icons.check_circle_rounded : Icons.circle_outlined,
          color: selected ? scheme.primary : scheme.onSurfaceVariant,
          size: AppDimens.iconMedium,
        ),
      ),
    );
  }
}

/// Grid tile for the Files library view.
///
/// Media gets a large, cropped preview; folders get a tonal identity block with
/// their glyph; documents get a quiet tonal sheet. Selection fills the artwork
/// and shows a scalloped check, so the state is unmistakable in both themes.
class NexaFileGridTile extends StatelessWidget {
  final FileEntry entry;
  final ValueChanged<FileEntry>? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<FileEntry>? onSecondaryTap;
  final ValueChanged<FileEntry>? onHoverEnter;
  final VoidCallback? onHoverExit;
  final bool selected;
  final bool selecting;
  final Uint8List? thumbnail;

  /// Grid text metrics exposed for the grid delegate's row extent so every
  /// preview stays square and every filename row starts on the same line.
  static const double gridTextGap = 8;
  static const double gridNameLineHeight = 18.4;
  static const double gridMetaGap = 2;
  static const double gridMetaLineHeight = 17.0;

  const NexaFileGridTile({
    super.key,
    required this.entry,
    this.onTap,
    this.onLongPress,
    this.onSecondaryTap,
    this.onHoverEnter,
    this.onHoverExit,
    this.selected = false,
    this.selecting = false,
    this.thumbnail,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasPreview = thumbnail != null;
    final details = NexaFileTile._metadata(context, entry);

    return Semantics(
      button: true,
      selected: selected,
      label: '${entry.name}, $details',
      hint: selecting
          ? 'Toggles selection'
          : 'Opens ${entry.isFolder ? 'folder' : 'file'}. Long press and drag to select several.',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onTap == null ? null : () => onTap!(entry),
          onLongPress: onLongPress,
          onSecondaryTap:
              onSecondaryTap == null ? null : () => onSecondaryTap!(entry),
          onHover: (hovering) {
            if (hovering) {
              onHoverEnter?.call(entry);
            } else {
              onHoverExit?.call();
            }
          },
          borderRadius: BorderRadius.circular(AppShape.control),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final artwork = AspectRatio(
                aspectRatio: 1,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(AppShape.control),
                        child: AnimatedSwitcher(
                          duration: AppMotion.fast,
                          switchInCurve: AppMotion.enter,
                          switchOutCurve: AppMotion.exit,
                          // Every preview fills the same square frame. The
                          // default loose AnimatedSwitcher layout sized images
                          // to their natural aspect ratio, so portrait and
                          // landscape photos did not align with other tiles.
                          layoutBuilder: (currentChild, previousChildren) =>
                              Stack(
                            fit: StackFit.expand,
                            alignment: Alignment.center,
                            children: [
                              ...previousChildren,
                              if (currentChild != null) currentChild,
                            ],
                          ),
                          child: hasPreview
                              ? Image.memory(
                                  thumbnail!,
                                  fit: BoxFit.cover,
                                  cacheWidth: _gridDecodeWidth(context).round(),
                                  gaplessPlayback: true,
                                  errorBuilder: (_, __, ___) =>
                                      _previewArtwork(context),
                                )
                              : _previewArtwork(context),
                        ),
                      ),
                    ),
                    if (selected)
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Container(
                            decoration: BoxDecoration(
                              color: scheme.primary.withValues(alpha: 0.16),
                              border: Border.all(
                                color: scheme.primary,
                                width: 2.5,
                              ),
                              borderRadius:
                                  BorderRadius.circular(AppShape.control),
                            ),
                          ),
                        ),
                      ),
                    if (hasPreview)
                      Positioned(
                        top: AppDimens.space6,
                        left: AppDimens.space6,
                        child: NexaThumbTypeBadge(entry: entry),
                      ),
                    if (selecting || selected)
                      Positioned(
                        top: AppDimens.space6,
                        right: AppDimens.space6,
                        child: _SelectionBadge(selected: selected),
                      ),
                  ],
                ),
              );
              final boundedHeight = constraints.hasBoundedHeight;
              final scaler = MediaQuery.textScalerOf(context);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize:
                    boundedHeight ? MainAxisSize.max : MainAxisSize.min,
                children: [
                  if (boundedHeight)
                    Expanded(
                      child: LayoutBuilder(
                        builder: (context, box) {
                          final side = box.maxWidth < box.maxHeight
                              ? box.maxWidth
                              : box.maxHeight;
                          return Align(
                            alignment: Alignment.topLeft,
                            child: SizedBox(
                              width: side,
                              height: side,
                              child: artwork,
                            ),
                          );
                        },
                      ),
                    )
                  else
                    artwork,
                  const SizedBox(height: gridTextGap),
                  SizedBox(
                    height: scaler.scale(gridNameLineHeight) * 2,
                    child: Text(
                      entry.name,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.expressiveRow.copyWith(
                        fontSize: 14,
                        color: scheme.onSurface,
                      ),
                    ),
                  ),
                  const SizedBox(height: gridMetaGap),
                  Text(
                    details,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.bodySmall.copyWith(
                      color: scheme.onSurfaceVariant,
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

  Widget _previewArtwork(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final tint = switch (entry.category) {
      Category.folder =>
        dark ? AppColors.folderOchreDark : AppColors.folderOchreLight,
      Category.image =>
        dark ? AppColors.fileImageDark : AppColors.fileImageLight,
      Category.video =>
        dark ? AppColors.fileVideoDark : AppColors.fileVideoLight,
      Category.audio =>
        dark ? AppColors.fileAudioDark : AppColors.fileAudioLight,
      Category.pdf => dark ? AppColors.filePdfDark : AppColors.filePdfLight,
      Category.document =>
        dark ? AppColors.fileWordDark : AppColors.fileWordLight,
      Category.archive =>
        dark ? AppColors.fileArchiveDark : AppColors.fileArchiveLight,
      Category.text => dark ? AppColors.fileTextDark : AppColors.fileTextLight,
      Category.unknown =>
        dark ? AppColors.fileTextDark : AppColors.fileTextLight,
    };
    // A quiet tonal surface with one expressive ornament and a format-tinted
    // mark, never a flat empty square. Folders get their own cover treatment so
    // they are immediately distinct from documents in the grid.
    if (entry.isFolder) {
      // The folder glyph is the identity. A quiet tinted tile and one compact
      // scalloped halo replace the large decorative background shape so the
      // folder symbol reads first at every grid density.
      return DecoratedBox(
        decoration: BoxDecoration(
          color: Color.alphaBlend(
            tint.withValues(alpha: dark ? 0.16 : 0.11),
            scheme.surfaceContainer,
          ),
          borderRadius: BorderRadius.circular(AppShape.control),
        ),
        child: Center(
          child: NexaOrganicShape(
            kind: NexaOrganicKind.softScallop,
            color: tint.withValues(alpha: dark ? 0.18 : 0.14),
            size: 78,
            sides: 10,
            child: NexaFileGlyph.folder(
              size: AppDimens.iconHero - AppDimens.space12,
              color: tint,
            ),
          ),
        ),
      );
    }
    return DecoratedBox(
      decoration: BoxDecoration(
        color: scheme.surfaceContainer,
        borderRadius: BorderRadius.circular(AppShape.control),
      ),
      child: Stack(
        children: [
          Positioned(
            right: -30,
            bottom: -34,
            child: ExcludeSemantics(
              child: IgnorePointer(
                child: Opacity(
                  opacity: 0.07,
                  child: NexaStateShape(
                    active: true,
                    color: tint,
                    size: 120,
                    sides: 10,
                    child: const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          ),
          Center(
            child: NexaFileGlyph(
              name: entry.name,
              type: entry.type,
              size: AppDimens.iconHero,
            ),
          ),
        ],
      ),
    );
  }
}

double _gridDecodeWidth(BuildContext context) =>
    200 * MediaQuery.devicePixelRatioOf(context);
