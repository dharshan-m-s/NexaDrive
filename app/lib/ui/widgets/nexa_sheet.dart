import 'package:flutter/material.dart';
import '../../core/design/app_colors.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_motion.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_expressive.dart';
import 'nexa_motion.dart';
import 'nexa_organic_shape.dart';
import 'nexa_surface.dart';

/// Below this width a sheet is a bottom sheet, where the thumb reaches it and
/// the swipe-to-dismiss edge matters. At or above it a sheet becomes a centred
/// modal panel, because a phone-shaped strip anchored to the bottom of a wide
/// window leaves the content far from the pointer and the eye.
const double _wideSheetBreakpoint = 900;

bool _usesCenteredSheet(BuildContext context) =>
    MediaQuery.sizeOf(context).width >= _wideSheetBreakpoint;

/// A wide window gets a centred, bounded sheet instead of a full-width strip
/// that stretches a phone layout across a desktop.
BoxConstraints? _sheetConstraints(
  BuildContext context, {
  required double? maxHeight,
}) {
  final wide = MediaQuery.sizeOf(context).width >= _wideSheetBreakpoint;
  if (!wide && maxHeight == null) return null;
  return BoxConstraints(
    maxWidth: wide ? 640 : double.infinity,
    maxHeight: maxHeight ?? double.infinity,
  );
}

/// Centred modal panel for wide windows: a 32 dp rounded surface with a
/// bounded width and height, the same tonal modal colour as a bottom sheet.
/// The entrance is a short fade and scale that collapses to no animation when
/// motion is reduced.
Future<T?> _showCenteredSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  required bool isDismissible,
  required Color? barrierColor,
  required double maxWidth,
  double? maxHeight,
}) {
  final scheme = Theme.of(context).colorScheme;
  final duration = AppMotion.resolve(context, AppMotion.normal);
  final curve = AppMotion.curveFor(context, AppMotion.enter);
  final exitCurve = AppMotion.curveFor(context, AppMotion.exit);
  final barrier = barrierColor ?? AppColors.scrimFor(scheme.brightness);
  final reduceMotion = duration == Duration.zero;

  return showGeneralDialog<T>(
    context: context,
    barrierDismissible: isDismissible,
    barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
    barrierColor: barrier,
    transitionDuration: duration,
    pageBuilder: (dialogContext, _, __) {
      final viewport = MediaQuery.sizeOf(dialogContext);
      final insets = MediaQuery.viewInsetsOf(dialogContext).bottom;
      final safe = MediaQuery.paddingOf(dialogContext);
      final available = (viewport.height - safe.vertical - insets)
          .clamp(0.0, double.infinity)
          .toDouble();
      // A caller-supplied maxHeight is a hard limit. Without one, the sheet
      // uses 82% of the space above the keyboard. Both shrink with the window
      // so a small or resized window never pushes the sheet off screen.
      final effectiveMaxHeight = maxHeight == null
          ? available * 0.82
          : (maxHeight < available ? maxHeight : available);
      return SafeArea(
        child: Padding(
          padding: EdgeInsets.only(bottom: insets),
          child: Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: maxWidth,
                maxHeight: effectiveMaxHeight,
              ),
              child: Material(
                color: scheme.surfaceContainerHigh,
                surfaceTintColor: Colors.transparent,
                elevation: 0,
                shadowColor: Colors.transparent,
                clipBehavior: Clip.antiAlias,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(AppShape.sheet),
                ),
                child: Builder(builder: builder),
              ),
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondary, child) =>
        _CenteredSheetTransition(
      animation: animation,
      curve: curve,
      reverseCurve: exitCurve,
      reduceMotion: reduceMotion,
      child: child,
    ),
  );
}

/// Owns the [CurvedAnimation] for one centred sheet route so it is disposed
/// with the route instead of created again on every transition rebuild.
class _CenteredSheetTransition extends StatefulWidget {
  const _CenteredSheetTransition({
    required this.animation,
    required this.curve,
    required this.reverseCurve,
    required this.reduceMotion,
    required this.child,
  });

  final Animation<double> animation;
  final Curve curve;
  final Curve reverseCurve;
  final bool reduceMotion;
  final Widget child;

  @override
  State<_CenteredSheetTransition> createState() =>
      _CenteredSheetTransitionState();
}

class _CenteredSheetTransitionState extends State<_CenteredSheetTransition> {
  CurvedAnimation? _curved;
  Animation<double>? _scale;

  @override
  void initState() {
    super.initState();
    _attach();
  }

  @override
  void didUpdateWidget(covariant _CenteredSheetTransition oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.animation != widget.animation ||
        oldWidget.curve != widget.curve ||
        oldWidget.reverseCurve != widget.reverseCurve ||
        oldWidget.reduceMotion != widget.reduceMotion) {
      _detach();
      _attach();
    }
  }

  void _attach() {
    if (widget.reduceMotion) return;
    final curved = CurvedAnimation(
      parent: widget.animation,
      curve: widget.curve,
      reverseCurve: widget.reverseCurve,
    );
    _curved = curved;
    _scale = Tween<double>(begin: 0.96, end: 1.0).animate(curved);
  }

  void _detach() {
    _curved?.dispose();
    _curved = null;
    _scale = null;
  }

  @override
  void dispose() {
    _detach();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved = _curved;
    final scale = _scale;
    if (widget.reduceMotion || curved == null || scale == null) {
      return widget.child;
    }
    return FadeTransition(
      opacity: curved,
      child: ScaleTransition(scale: scale, child: widget.child),
    );
  }
}

/// Opens a Material 3 modal sheet.
///
/// On a phone the sheet is a bottom sheet using the theme's
/// `bottomSheetTheme` (tonal surface, 28dp top corners, elevation 3). On a
/// desktop window it becomes a centred modal panel (see [_showCenteredSheet]).
/// Callers whose content is a menu wrap it in a [NexaSheetBody] so it paints
/// its own modal surface over the transparent sheet background.
///
/// Entrance/exit uses [AppMotion.sheetAnimationStyle], a controlled near-critical
/// settle. Drag-to-dismiss and its velocity snap stay with the framework's
/// bottom-sheet recogniser; app-level reduce motion shortens the entrance but
/// leaves the essential content fully visible throughout.
Future<T?> showNexaSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool isDismissible = true,
  bool enableDrag = true,
  Color? barrierColor,
  double? maxHeight,
  double? width,
}) {
  if (_usesCenteredSheet(context)) {
    return _showCenteredSheet<T>(
      context,
      builder: builder,
      isDismissible: isDismissible,
      barrierColor: barrierColor,
      maxWidth: width ?? 480,
      maxHeight: maxHeight,
    );
  }
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    barrierColor:
        barrierColor ?? AppColors.scrimFor(Theme.of(context).brightness),
    backgroundColor: Colors.transparent,
    useSafeArea: true,
    sheetAnimationStyle: AppMotion.sheetAnimationStyle,
    constraints: _sheetConstraints(context, maxHeight: maxHeight),
    builder: (context) => builder(context),
  );
}

/// Opens a sheet whose content owns its own layout — a form or multi-section
/// sheet that already provides its own [SafeArea], padding and scrolling — and
/// relies on the host surface for its background.
///
/// Use this for self-contained bodies such as [FileShareSheet] or [FolderPicker].
/// Use [showNexaSheet] with a [NexaSheetBody] instead for menu/action sheets.
Future<T?> showNexaFormSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool isScrollControlled = true,
  bool isDismissible = true,
  bool enableDrag = true,
  Color? barrierColor,
  double? maxHeight,
  double? width,
}) {
  if (_usesCenteredSheet(context)) {
    return _showCenteredSheet<T>(
      context,
      builder: builder,
      isDismissible: isDismissible,
      barrierColor: barrierColor,
      maxWidth: width ?? 540,
      maxHeight: maxHeight,
    );
  }
  final scheme = Theme.of(context).colorScheme;
  final darkEdge = scheme.brightness == Brightness.dark
      ? BorderSide(
          color: scheme.outlineVariant.withValues(alpha: 0.5), width: 1)
      : BorderSide.none;
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: isScrollControlled,
    isDismissible: isDismissible,
    enableDrag: enableDrag,
    useSafeArea: true,
    barrierColor:
        barrierColor ?? AppColors.scrimFor(Theme.of(context).brightness),
    backgroundColor: scheme.surfaceContainerHigh,
    elevation: 0,
    shape: RoundedRectangleBorder(
      borderRadius: const BorderRadius.vertical(
        top: Radius.circular(AppShape.sheet),
      ),
      side: darkEdge,
    ),
    clipBehavior: Clip.antiAlias,
    sheetAnimationStyle: AppMotion.sheetAnimationStyle,
    constraints: _sheetConstraints(context, maxHeight: maxHeight),
    builder: builder,
  );
}

/// Sheet header with title and optional subtitle.
class NexaSheetHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? trailing;
  final VoidCallback? onClose;
  final IconData? icon;

  const NexaSheetHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.onClose,
    this.icon,
  });

  IconData _iconForTitle(String value) {
    final normalized = value.toLowerCase();
    if (normalized.contains('share')) {
      return Icons.share_outlined;
    }
    if (normalized.contains('propert') || normalized.contains('detail')) {
      return Icons.info_outline_rounded;
    }
    if (normalized.contains('folder') ||
        normalized.contains('move') ||
        normalized.contains('copy')) {
      return Icons.folder_open_rounded;
    }
    if (normalized.contains('user') || normalized.contains('member')) {
      return Icons.person_outline_rounded;
    }
    if (normalized.contains('upload')) {
      return Icons.cloud_upload_rounded;
    }
    if (normalized.contains('download')) {
      return Icons.download_rounded;
    }
    if (normalized.contains('delete') || normalized.contains('trash')) {
      return Icons.delete_outline_rounded;
    }
    if (normalized.contains('rename') || normalized.contains('edit')) {
      return Icons.edit_rounded;
    }
    return Icons.tune_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Every sheet keeps a visible close control: a sheet that only closes by
    // scrim tap or swipe is hard to leave with a pointer or a switch control.
    final trailingWidget = trailing ??
        NexaElasticPress(
          child: IconButton(
            onPressed: onClose ?? () => Navigator.pop(context),
            icon: Icon(
              Icons.close_rounded,
              size: AppDimens.iconMedium,
              color: scheme.onSurfaceVariant,
            ),
            tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
          ),
        );

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.pageMargin,
        AppDimens.space16,
        AppDimens.pageMargin,
        AppDimens.space8,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          NexaStateShape(
            active: true,
            color: scheme.primaryContainer,
            size: AppDimens.iconTile,
            child: Icon(
              icon ?? _iconForTitle(title),
              size: AppDimens.iconMedium,
              color: scheme.onPrimaryContainer,
            ),
          ),
          const SizedBox(width: AppDimens.space12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.expressiveRow.copyWith(
                    fontSize: 20,
                    color: scheme.onSurface,
                  ),
                ),
                if (subtitle != null) ...[
                  const SizedBox(height: AppDimens.space4),
                  Text(
                    subtitle!,
                    style: AppTextStyle.bodySmall.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(width: AppDimens.space8),
          trailingWidget,
        ],
      ),
    );
  }
}

/// Sheet content wrapper with a modal Material surface.
class NexaSheetBody extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;

  const NexaSheetBody({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.fromLTRB(
      AppDimens.pageMargin,
      0,
      AppDimens.pageMargin,
      AppDimens.space24,
    ),
  });

  @override
  Widget build(BuildContext context) {
    return NexaSurface(
      level: NexaSurfaceLevel.modal,
      radius: AppDimens.radiusSheet,
      child: SafeArea(
        top: false,
        child: Padding(
          // Keep text fields above the on-screen keyboard: stop the sheet's
          // scroll viewport where the keyboard begins.
          padding:
              EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
          child: SingleChildScrollView(
            padding: padding,
            child: child,
          ),
        ),
      ),
    );
  }
}

/// A run of related [NexaSheetAction] rows in one grouped shape: 3 dp tonal
/// seams between rows, one shared outer radius and inner corners derived from
/// it, so the inset band is even all around.
class NexaSheetActionGroup extends StatelessWidget {
  final List<Widget> children;

  const NexaSheetActionGroup({super.key, required this.children});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const inset = EdgeInsets.all(3);
    final rows = <Widget>[];
    for (var i = 0; i < children.length; i++) {
      if (i > 0) rows.add(const SizedBox(height: 3));
      final rowRadius = AppShape.groupedRowRadius(
        outerRadius: AppShape.group,
        padding: inset,
        isFirst: i == 0,
        isLast: i == children.length - 1,
      );
      rows.add(
        ClipRRect(
          borderRadius: rowRadius,
          child: NexaGroupedRowShape(
            borderRadius: rowRadius,
            child: Material(
              color: scheme.surfaceContainerLow,
              child: children[i],
            ),
          ),
        ),
      );
    }
    return NexaSurface(
      level: NexaSurfaceLevel.grouped,
      radius: AppShape.group,
      padding: inset,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: rows,
      ),
    );
  }
}

/// Sheet action row — icon + label, rendered as a Material 3 list row.
///
/// Inside a [NexaSheetActionGroup] the row reads as one pane row: a 40 dp
/// tonal icon shape, a 16 dp semibold title, quiet supporting text and a
/// chevron only when the action leads somewhere. Destructive actions carry
/// the error container on the icon and never get a chevron.
class NexaSheetAction extends StatefulWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback? onTap;
  final bool destructive;
  final bool enabled;
  final Color? iconColor;
  final Color? backgroundColor;

  const NexaSheetAction({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.onTap,
    this.destructive = false,
    this.enabled = true,
    this.iconColor,
    this.backgroundColor,
  });

  @override
  State<NexaSheetAction> createState() => _NexaSheetActionState();
}

class _NexaSheetActionState extends State<NexaSheetAction> {
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    // Full-width rows keep their geometry; a tonal press state carries the
    // feedback instead of shrinking the row and exposing the sheet behind it.
    final rowRadius =
        NexaGroupedRowShape.maybeOf(context) ?? AppShape.joinRadius;
    return NexaElasticPress(
      enabled: widget.enabled,
      scale: false,
      tintColor: scheme.onSurface.withValues(alpha: 0.05),
      borderRadius: rowRadius,
      child: ListTile(
        enabled: widget.enabled,
        onTap: widget.enabled ? widget.onTap : null,
        leading: Opacity(
          opacity: widget.enabled ? 1 : 0.45,
          child: NexaExpressiveBadge(
            icon: widget.icon,
            tone: widget.destructive ? NexaTone.error : NexaTone.primary,
            active: widget.destructive,
            size: AppDimens.iconTile,
            iconSize: AppDimens.iconMedium,
            sides: 10,
          ),
        ),
        title: Text(
          widget.title,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: AppTextStyle.expressiveRow.copyWith(
            color: scheme.onSurface,
            fontSize: 15.5,
          ),
        ),
        subtitle: widget.subtitle == null
            ? null
            : Text(
                widget.subtitle!,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: AppTextStyle.bodySmall.copyWith(
                  color: scheme.onSurfaceVariant,
                ),
              ),
        trailing: widget.onTap != null && !widget.destructive
            ? Icon(
                Icons.chevron_right_rounded,
                size: AppDimens.iconMedium,
                color: scheme.onSurfaceVariant,
              )
            : null,
        shape: RoundedRectangleBorder(borderRadius: rowRadius),
        contentPadding: const EdgeInsets.symmetric(
          horizontal: AppDimens.space12,
          vertical: AppDimens.space4,
        ),
        minTileHeight: widget.subtitle == null ? 60 : 68,
      ),
    );
  }
}

/// Action sheet (share sheet style) — full width buttons.
Future<T?> showNexaActionSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  String? title,
  String? message,
}) {
  return showNexaSheet<T>(
    context,
    isScrollControlled: false,
    builder: (context) => _ActionSheetWrapper(
      title: title,
      message: message,
      child: builder(context),
    ),
  );
}

class _ActionSheetWrapper extends StatelessWidget {
  final String? title;
  final String? message;
  final Widget child;

  const _ActionSheetWrapper({
    required this.title,
    required this.message,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Drag handle — the Material bottom-sheet grabber.
        Container(
          width: AppDimens.space32,
          height: AppDimens.space4,
          margin: const EdgeInsets.only(top: AppDimens.space12),
          decoration: BoxDecoration(
            color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(AppDimens.radiusExtraSmall),
          ),
        ),
        if (title != null || message != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(
              AppDimens.pageMargin,
              AppDimens.space16,
              AppDimens.pageMargin,
              AppDimens.space8,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (title != null)
                  Text(
                    title!,
                    style: AppTextStyle.titleMedium.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                if (message != null) ...[
                  const SizedBox(height: AppDimens.space4),
                  Text(
                    message!,
                    style: AppTextStyle.bodySmall.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ],
            ),
          ),
        ],
        Flexible(child: child),
        const SizedBox(height: AppDimens.space8),
      ],
    );
  }
}

/// Material 3 confirmation dialog.
Future<bool?> showNexaConfirmation({
  required BuildContext context,
  required String title,
  required String message,
  String confirmText = 'Confirm',
  String cancelText = 'Cancel',
  bool isDestructive = false,
  IconData? icon,
}) {
  return showDialog<bool>(
    context: context,
    builder: (context) => NexaConfirmationDialog(
      title: title,
      message: message,
      confirmText: confirmText,
      cancelText: cancelText,
      isDestructive: isDestructive,
      icon: icon,
    ),
  );
}

class NexaConfirmationDialog extends StatelessWidget {
  final String title;
  final String message;
  final String confirmText;
  final String cancelText;
  final bool isDestructive;
  final IconData? icon;

  const NexaConfirmationDialog({
    super.key,
    required this.title,
    required this.message,
    required this.confirmText,
    required this.cancelText,
    this.isDestructive = false,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tone = isDestructive ? NexaTone.error : NexaTone.primary;
    final accent = nexaToneColors(tone, scheme);

    return Dialog(
      backgroundColor: Colors.transparent,
      elevation: 0,
      insetPadding: const EdgeInsets.symmetric(
        horizontal: AppDimens.pageMargin,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 420),
        child: Material(
          color: scheme.surfaceContainerHigh,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          clipBehavior: Clip.antiAlias,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(AppShape.card),
          ),
          child: Stack(
            children: [
              Positioned(
                right: -52,
                top: -58,
                child: NexaDecorativeShape(
                  kind: isDestructive
                      ? NexaOrganicKind.deepFlower
                      : NexaOrganicKind.softScallop,
                  color: accent.container,
                  size: 160,
                  opacity: 0.5,
                  sides: 10,
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(AppDimens.space24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Align(
                      alignment: Alignment.centerLeft,
                      child: NexaOrganicShape(
                        kind: isDestructive
                            ? NexaOrganicKind.deepFlower
                            : NexaOrganicKind.softScallop,
                        color: accent.container,
                        size: 64,
                        sides: 10,
                        child: Icon(
                          icon ??
                              (isDestructive
                                  ? Icons.delete_outline_rounded
                                  : Icons.help_outline_rounded),
                          color: accent.content,
                          size: AppDimens.iconLarge,
                        ),
                      ),
                    ),
                    const SizedBox(height: AppDimens.space16),
                    Text(
                      title,
                      style: AppTextStyle.title2.copyWith(
                        color: scheme.onSurface,
                      ),
                    ),
                    const SizedBox(height: AppDimens.space8),
                    Text(
                      message,
                      style: AppTextStyle.bodyMedium.copyWith(
                        color: scheme.onSurfaceVariant,
                        height: 1.45,
                      ),
                    ),
                    const SizedBox(height: AppDimens.space20),
                    FilledButton(
                      onPressed: () => Navigator.pop(context, true),
                      style: FilledButton.styleFrom(
                        backgroundColor:
                            isDestructive ? scheme.error : scheme.primary,
                        foregroundColor:
                            isDestructive ? scheme.onError : scheme.onPrimary,
                        minimumSize: const Size.fromHeight(52),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(confirmText),
                    ),
                    const SizedBox(height: AppDimens.space6),
                    TextButton(
                      onPressed: () => Navigator.pop(context, false),
                      style: TextButton.styleFrom(
                        foregroundColor: scheme.onSurfaceVariant,
                        minimumSize: const Size.fromHeight(48),
                        shape: const StadiumBorder(),
                      ),
                      child: Text(cancelText),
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
