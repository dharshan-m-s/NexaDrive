import 'package:flutter/material.dart';

import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import 'nexa_expressive.dart';
import 'nexa_sheet.dart';

/// One entry in a NexaDrive action menu.
class NexaMenuEntry<T> {
  final T value;
  final IconData icon;
  final String label;
  final bool destructive;
  final bool enabled;

  const NexaMenuEntry({
    required this.value,
    required this.icon,
    required this.label,
    this.destructive = false,
    this.enabled = true,
  });
}

/// Shows related actions in one consistent presentation.
///
/// Touch-first widths get a grouped action sheet with a title and close
/// control. Wide windows get a compact anchored menu next to [anchorContext]
/// (or the pointer position supplied as [position]) that clamps itself inside
/// the window and scrolls when the list is taller than the viewport.
Future<T?> showNexaActionMenu<T>(
  BuildContext context, {
  required List<List<NexaMenuEntry<T>>> groups,
  BuildContext? anchorContext,
  RelativeRect? position,
  String? title,
  String? subtitle,
}) async {
  final visible = groups.where((group) => group.isNotEmpty).toList();
  if (visible.isEmpty) return null;

  final width = MediaQuery.sizeOf(context).width;
  if (width < 900) {
    final viewport = MediaQuery.sizeOf(context);
    return showNexaSheet<T>(
      context,
      maxHeight: viewport.height * 0.72,
      builder: (sheetContext) => NexaSheetBody(
        padding: const EdgeInsets.fromLTRB(
          AppDimens.pageMargin,
          0,
          AppDimens.pageMargin,
          AppDimens.space16,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NexaSheetHeader(
              title: title ?? 'Actions',
              subtitle: subtitle,
            ),
            const SizedBox(height: AppDimens.space8),
            for (var i = 0; i < visible.length; i++) ...[
              if (i > 0) const SizedBox(height: AppDimens.space8),
              NexaSheetActionGroup(
                children: [
                  for (final entry in visible[i])
                    NexaSheetAction(
                      icon: entry.icon,
                      title: entry.label,
                      destructive: entry.destructive,
                      enabled: entry.enabled,
                      onTap: entry.enabled
                          ? () => Navigator.pop(sheetContext, entry.value)
                          : null,
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }

  final scheme = Theme.of(context).colorScheme;
  final viewport = MediaQuery.sizeOf(context);
  final overlay = Overlay.of(context).context.findRenderObject() as RenderBox?;
  RelativeRect? resolvedPosition = position;
  if (resolvedPosition == null && anchorContext != null && overlay != null) {
    final box = anchorContext.findRenderObject() as RenderBox?;
    if (box != null && box.hasSize) {
      final anchor = Rect.fromPoints(
        box.localToGlobal(Offset.zero, ancestor: overlay),
        box.localToGlobal(box.size.bottomRight(Offset.zero), ancestor: overlay),
      );
      resolvedPosition = RelativeRect.fromRect(
        anchor,
        Offset.zero & overlay.size,
      );
    }
  }
  if (resolvedPosition == null) {
    // No anchor: open centred over the window. Used only by callers that
    // cannot supply a widget anchor.
    final centre = Offset(viewport.width / 2, viewport.height / 2);
    resolvedPosition = RelativeRect.fromRect(
      Rect.fromCenter(center: centre, width: 1, height: 1),
      Offset.zero & viewport,
    );
  }

  final items = <PopupMenuEntry<T>>[];
  for (var i = 0; i < visible.length; i++) {
    if (i > 0) {
      items.add(
        PopupMenuDivider(
          height: AppDimens.space8,
          indent: AppDimens.space12,
          endIndent: AppDimens.space12,
          color: scheme.outlineVariant.withValues(alpha: 0.6),
        ),
      );
    }
    for (final entry in visible[i]) {
      items.add(
        PopupMenuItem<T>(
          value: entry.value,
          enabled: entry.enabled,
          height: 52,
          padding: const EdgeInsets.symmetric(horizontal: AppDimens.space12),
          child: NexaMenuLabel(
            icon: entry.icon,
            label: entry.label,
            destructive: entry.destructive,
          ),
        ),
      );
    }
  }

  return showMenu<T>(
    context: context,
    position: resolvedPosition,
    items: items,
    elevation: AppDimens.elevationSubtle,
    shadowColor: scheme.shadow,
    surfaceTintColor: Colors.transparent,
    color: scheme.surfaceContainerHigh,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(AppShape.control),
    ),
    constraints: BoxConstraints(
      minWidth: 220,
      maxWidth: 320,
      maxHeight: viewport.height - AppDimens.space32,
    ),
  );
}

/// An overflow icon button that opens [showNexaActionMenu] anchored to itself.
class NexaActionMenuButton<T> extends StatelessWidget {
  const NexaActionMenuButton({
    super.key,
    required this.tooltip,
    required this.groups,
    required this.onSelected,
    required this.sheetTitle,
    this.sheetSubtitle,
    this.icon = Icons.more_vert_rounded,
    this.iconSize = AppDimens.iconMedium,
    this.style,
    this.padding = EdgeInsets.zero,
    this.buttonKey,
  });

  final String tooltip;
  final List<List<NexaMenuEntry<T>>> groups;
  final ValueChanged<T> onSelected;
  final String sheetTitle;
  final String? sheetSubtitle;
  final IconData icon;
  final double iconSize;
  final ButtonStyle? style;
  final EdgeInsetsGeometry padding;
  final Key? buttonKey;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hasEntries = groups.any((group) => group.isNotEmpty);
    // Header overflow buttons share the tonal circular shape used by back and
    // refresh actions. A caller can still pass its own [style].
    final resolvedStyle = style ??
        IconButton.styleFrom(
          backgroundColor: scheme.surfaceContainerHigh,
          foregroundColor: scheme.onSurface,
          disabledBackgroundColor: scheme.surfaceContainerLow,
          disabledForegroundColor: scheme.onSurface.withValues(alpha: 0.38),
          minimumSize: const Size(AppDimens.touchTarget, AppDimens.touchTarget),
          shape: const CircleBorder(),
        );
    return Builder(
      builder: (anchorContext) => IconButton(
        key: buttonKey,
        tooltip: tooltip,
        onPressed: hasEntries
            ? () async {
                final selected = await showNexaActionMenu<T>(
                  context,
                  anchorContext: anchorContext,
                  groups: groups,
                  title: sheetTitle,
                  subtitle: sheetSubtitle,
                );
                if (selected != null) onSelected(selected);
              }
            : null,
        style: resolvedStyle,
        padding: padding,
        icon: Icon(icon, size: iconSize),
      ),
    );
  }
}
