import 'package:flutter/material.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_shape.dart';
import '../../core/design/app_typography.dart';
import 'nexa_chip.dart';
import 'nexa_expressive.dart';

/// Material 3 grouped section for related settings and actions.
///
/// Rows belong to one shared outer shape with joined inner corners and a
/// subtle 3 dp seam. An optional [tone] gives the group an accent surface
/// family (for example lavender for supporting feature settings).
class NexaGroupedList extends StatelessWidget {
  final String? header;
  final List<Widget> children;
  final EdgeInsetsGeometry? padding;
  final bool withDividers;
  final Widget? footer;
  final NexaTone? tone;

  const NexaGroupedList({
    super.key,
    this.header,
    required this.children,
    this.padding,
    this.withDividers = false,
    this.footer,
    this.tone,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (header != null) NexaSectionHeader(header!, padding: padding),
        NexaGroupedSurface(
          header: null,
          footer: null,
          tone: tone,
          radius: AppShape.group,
          padding: padding ?? const EdgeInsets.all(3),
          withDividers: withDividers,
          children: children,
        ),
        if (footer != null) ...[
          const SizedBox(height: AppDimens.space12),
          footer!,
        ],
        const SizedBox(height: AppDimens.space8),
      ],
    );
  }
}

/// Responsive page container with max content width.
class NexaPageContainer extends StatelessWidget {
  final String? title;
  final String? subtitle;
  final Widget? leading;
  final Widget? headerAction;
  final Widget? bottomBar;
  final Widget body;
  final bool showHeader;
  final bool scrollable;
  final EdgeInsetsGeometry padding;
  final AlignmentGeometry alignment;
  final double? maxWidth;
  final Color? headerForeground;

  const NexaPageContainer({
    super.key,
    this.title,
    this.subtitle,
    this.leading,
    this.headerAction,
    this.bottomBar,
    required this.body,
    this.showHeader = true,
    this.scrollable = false,
    this.padding = const EdgeInsets.fromLTRB(
      AppDimens.pageMargin,
      0,
      AppDimens.pageMargin,
      AppDimens.space24,
    ),
    this.alignment = Alignment.topLeft,
    this.maxWidth = AppDimens.contentMaxWidth,
    this.headerForeground,
  });

  IconData _pageIcon(String value) {
    final title = value.toLowerCase();
    if (title.contains('file') || title.contains('folder')) {
      return Icons.folder_copy_rounded;
    }
    if (title.contains('photo')) return Icons.photo_library_rounded;
    if (title.contains('share')) return Icons.people_alt_rounded;
    if (title.contains('trash')) return Icons.delete_sweep_rounded;
    if (title.contains('sync')) return Icons.sync_rounded;
    if (title.contains('transfer')) return Icons.cloud_upload_rounded;
    if (title.contains('setting')) return Icons.tune_rounded;
    if (title.contains('notification')) {
      return Icons.notifications_active_rounded;
    }
    return Icons.cloud_rounded;
  }

  @override
  Widget build(BuildContext context) {
    final edgeInsets = padding.resolve(Directionality.of(context));
    final effectivePadding =
        scrollable ? EdgeInsets.only(bottom: edgeInsets.bottom) : edgeInsets;
    final scheme = Theme.of(context).colorScheme;
    final headerForegroundColor = headerForeground ?? scheme.onSurface;

    final header =
        showHeader && (title != null || leading != null || headerAction != null)
            ? Padding(
                padding: EdgeInsets.fromLTRB(
                  edgeInsets.left,
                  edgeInsets.top,
                  edgeInsets.right,
                  0,
                ),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (leading != null) leading!,
                    if (leading != null)
                      const SizedBox(width: AppDimens.space12),
                    if (title != null)
                      Container(
                        width: AppDimens.touchTarget,
                        height: AppDimens.touchTarget,
                        decoration: BoxDecoration(
                          color: scheme.primaryContainer,
                          borderRadius: BorderRadius.circular(AppShape.control),
                        ),
                        child: Icon(
                          _pageIcon(title!),
                          size: AppDimens.iconMedium,
                          color: scheme.onPrimaryContainer,
                        ),
                      ),
                    if (title != null) const SizedBox(width: AppDimens.space12),
                    if (title != null || subtitle != null)
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (title != null)
                              Text(
                                title!,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.headlineSmall.copyWith(
                                  color: headerForegroundColor,
                                ),
                              ),
                            if (subtitle != null)
                              Text(
                                subtitle!,
                                style: AppTextStyle.bodySmall.copyWith(
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                          ],
                        ),
                      )
                    else
                      const SizedBox.shrink(),
                    if (headerAction != null) ...[
                      const SizedBox(width: AppDimens.space12),
                      headerAction!,
                    ],
                  ],
                ),
              )
            : const SizedBox.shrink();

    final bodyWidget = Padding(
      padding: EdgeInsets.only(
        left: edgeInsets.left,
        right: edgeInsets.right,
        bottom: edgeInsets.bottom,
        top: showHeader &&
                (title != null || leading != null || headerAction != null)
            ? 0
            : edgeInsets.top,
      ),
      child: body,
    );

    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (showHeader &&
            (title != null || leading != null || headerAction != null))
          header,
        Expanded(child: bodyWidget),
        if (bottomBar != null)
          Padding(
            padding: EdgeInsets.only(
              left: edgeInsets.left,
              right: edgeInsets.right,
              bottom: edgeInsets.bottom,
            ),
            child: bottomBar!,
          ),
      ],
    );

    final contentWidget = maxWidth == null
        ? content
        : Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth!),
              child: content,
            ),
          );

    final padded = Padding(padding: effectivePadding, child: contentWidget);

    if (!scrollable) return padded;
    return SingleChildScrollView(
      padding: EdgeInsets.zero,
      child: padded,
    );
  }
}
