import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_motion.dart';
import '../../core/design/app_typography.dart';
import 'nexa_expressive.dart';
import 'nexa_scroll_aware_header.dart';

/// Measured masthead geometry. [extent] is the exact height of the rendered
/// header, [textWidth] is the width the title column really receives, and
/// [stackActions] says whether trailing actions moved to their own row so the
/// title is not squeezed.
class _HeaderLayout {
  const _HeaderLayout({
    required this.extent,
    required this.textWidth,
    required this.stackActions,
  });

  final double extent;
  final double textWidth;
  final bool stackActions;
}

/// Responsive page-title voice.
///
/// Large titles stay expressive, but a leading back control or a narrow
/// window reduces the size so a long title never wraps to a single orphaned
/// letter. The same style is used by measurement and paint.
TextStyle _pageTitleStyle(
  BuildContext context, {
  required bool largeTitle,
  required bool hasLeading,
}) {
  if (!largeTitle) return AppTextStyle.title2;
  final width = MediaQuery.sizeOf(context).width;
  if (hasLeading) {
    return AppTextStyle.expressiveTitle.copyWith(
      fontSize: 24,
      height: 28 / 24,
      letterSpacing: -0.3,
      fontVariations: const <FontVariation>[
        FontVariation('wght', 840),
        FontVariation('wdth', 128),
        FontVariation('ROND', 100),
        FontVariation('opsz', 64),
      ],
    );
  }
  if (width < 380) {
    return AppTextStyle.expressiveTitle.copyWith(
      fontSize: 28,
      height: 32 / 28,
      letterSpacing: -0.5,
      fontVariations: const <FontVariation>[
        FontVariation('wght', 840),
        FontVariation('wdth', 118),
        FontVariation('ROND', 100),
        FontVariation('opsz', 64),
      ],
    );
  }
  return AppTextStyle.expressiveTitle;
}

/// Computes the masthead layout from the real width, title, subtitle, text
/// scale and trailing actions. Both the fixed sliver extent and the rendered
/// header use this one result, so the measured height can never drift from
/// the painted header.
_HeaderLayout _measureHeader(
  BuildContext context, {
  required double width,
  required String title,
  required String? subtitle,
  required Widget? leading,
  required Widget? action,
  required List<Widget>? actions,
  required bool largeTitle,
  double? maxWidth,
  IconData? icon,
  TextStyle? titleStyle,
  int titleMaxLines = 2,
  int subtitleMaxLines = 2,
  double? topPadding,
  double? bottomPadding,
}) {
  final textScaler = MediaQuery.textScalerOf(context);
  final direction = Directionality.of(context);
  final pageMargin = AppDimens.pageMargin;
  final cap =
      maxWidth == null ? width : math.min(width, maxWidth + pageMargin * 2);
  final innerWidth = math.max(0.0, cap - pageMargin * 2);
  final leadingExtent =
      leading == null ? 0.0 : AppDimens.touchTarget + AppDimens.space8;
  final iconExtent =
      icon == null ? 0.0 : AppDimens.iconTile + AppDimens.space12;
  final trailingCount = (action == null ? 0 : 1) + (actions?.length ?? 0);
  final trailing = trailingCount == 0
      ? 0.0
      : trailingCount * (AppDimens.touchTarget + AppDimens.space8);
  // Two or more trailing actions must not squeeze the title into a cramped
  // column. The wide page-title face needs roughly 190 dp for a word like
  // "Transfers"; below that the actions move to their own end-aligned row.
  final minTitleWidth = 190.0 * textScaler.scale(1).clamp(1.0, 1.6).toDouble();
  final inlineTitleWidth = innerWidth - leadingExtent - iconExtent - trailing;
  final stackActions = trailingCount >= 2 && inlineTitleWidth < minTitleWidth;
  final textWidth = (stackActions
          ? innerWidth - leadingExtent - iconExtent
          : inlineTitleWidth)
      .clamp(48.0, double.infinity);

  double lineHeight(String value, TextStyle style, int maxLines) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        // Resolve through the ambient text style so the measurement uses the
        // same font family and fallback as the rendered Text widget.
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      maxLines: maxLines,
      ellipsis: '…',
      textDirection: direction,
      textScaler: textScaler,
    )..layout(maxWidth: textWidth);
    return painter.height;
  }

  final titleHeight = lineHeight(
    title,
    titleStyle ??
        _pageTitleStyle(context,
            largeTitle: largeTitle, hasLeading: leading != null),
    titleMaxLines,
  );
  var textHeight = titleHeight;
  final sub = subtitle;
  if (sub != null && sub.isNotEmpty) {
    textHeight +=
        AppDimens.space2 + lineHeight(sub, AppTextStyle.live, subtitleMaxLines);
  }
  // The leading control (back button) sits inline with the title row, so it
  // takes horizontal room but adds no extra vertical band.
  var rowHeight = math.max(AppDimens.touchTarget, textHeight);
  if (stackActions) {
    rowHeight += AppDimens.space8 + AppDimens.touchTarget;
  }
  return _HeaderLayout(
    extent: ((topPadding ?? AppDimens.space20) +
            rowHeight +
            (bottomPadding ?? AppDimens.space16))
        .ceilToDouble(),
    textWidth: textWidth,
    stackActions: stackActions,
  );
}

/// Measures a custom header height from the live text scale and viewport.
///
/// Used by screens that own their own header instead of [NexaPage] (Files,
/// Photos). The formula mirrors [_measureHeader], including the spacing before
/// each trailing action.
double nexaHeaderContentExtent(
  BuildContext context, {
  required String title,
  required String? subtitle,
  required Widget? leading,
  required Widget? action,
  required List<Widget>? actions,
  required bool largeTitle,
  double? trailingExtent,
  TextStyle? titleStyle,
  int titleMaxLines = 2,
  int subtitleMaxLines = 2,
  double? textWidth,
  double? topPadding,
  double? bottomPadding,
}) {
  final textScaler = MediaQuery.textScalerOf(context);
  final direction = Directionality.of(context);
  final trailingCount = (action == null ? 0 : 1) + (actions?.length ?? 0);
  final trailing = trailingExtent ??
      (trailingCount == 0
          ? 0.0
          : trailingCount * (AppDimens.touchTarget + AppDimens.space8));
  final leadingExtent =
      leading == null ? 0.0 : AppDimens.touchTarget + AppDimens.space8;
  final availableWidth = textWidth ??
      (MediaQuery.sizeOf(context).width -
          AppDimens.pageMargin * 2 -
          leadingExtent -
          trailing);
  final lineWidth = availableWidth.clamp(48.0, double.infinity);

  double lineHeight(String value, TextStyle style, int maxLines) {
    final painter = TextPainter(
      text: TextSpan(
        text: value,
        style: DefaultTextStyle.of(context).style.merge(style),
      ),
      maxLines: maxLines,
      ellipsis: '…',
      textDirection: direction,
      textScaler: textScaler,
    )..layout(maxWidth: lineWidth);
    return painter.height;
  }

  final titleHeight = lineHeight(
    title,
    titleStyle ??
        _pageTitleStyle(context,
            largeTitle: largeTitle, hasLeading: leading != null),
    titleMaxLines,
  );
  var textHeight = titleHeight;
  final sub = subtitle;
  if (sub != null && sub.isNotEmpty) {
    textHeight +=
        AppDimens.space2 + lineHeight(sub, AppTextStyle.live, subtitleMaxLines);
  }
  // The leading control (back button) sits inline with the title row, so it
  // takes horizontal room but adds no extra vertical band.
  final rowHeight = math.max(AppDimens.touchTarget, textHeight);
  return ((topPadding ?? AppDimens.space20) +
          rowHeight +
          (bottomPadding ?? AppDimens.space16))
      .ceilToDouble();
}

/// The single NexaDrive page shell — Material 3 tonal scaffold with a
/// large-title header and optional bottom action bar.
class NexaPage extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? leading;
  final Widget? headerAction;
  final List<Widget>? actions;
  final bool largeTitle;
  final bool scrollable;

  /// Whether this page should consume the device bottom safe area. The main
  /// tab pages disable it because the shell already reserves the docked
  /// navigation bar; standalone routes keep the default safe-area behavior.
  final bool bottomSafeArea;
  final Widget? body;

  /// Pages that already render slivers can supply them here. The scroll-aware
  /// header is added as the first sliver of the same scroll view, which keeps
  /// its hide/reveal geometry and the content in one coordinated layout.
  final List<Widget> Function(BuildContext context)? sliverBuilder;

  /// Optional edge feel for sliver pages. Media libraries use elastic physics
  /// so reaching either end has the same responsive rubber band as Files.
  final ScrollPhysics? scrollPhysics;
  final RefreshCallback? onRefresh;

  /// Optional scroll controller for pages that correct their own offset, such
  /// as the photo gallery's density pinch.
  final ScrollController? scrollController;
  final Widget? bottomBar;
  final EdgeInsetsGeometry padding;
  final double? maxWidth;

  /// Override the header's content extent when a screen knows its chrome is
  /// shorter than the shell's conservative default.
  final double? headerContentExtent;
  final Color? backgroundColor;
  final Color? headerForeground;
  final IconData? headerIcon;

  const NexaPage({
    super.key,
    required this.title,
    this.subtitle,
    this.leading,
    this.actions,
    this.headerAction,
    this.largeTitle = true,
    this.scrollable = false,
    this.bottomSafeArea = true,
    this.body,
    this.sliverBuilder,
    this.scrollPhysics,
    this.onRefresh,
    this.scrollController,
    this.bottomBar,
    this.padding = const EdgeInsets.fromLTRB(
      AppDimens.pageMargin,
      0,
      AppDimens.pageMargin,
      0,
    ),
    this.maxWidth = AppDimens.contentMaxWidth,
    this.headerContentExtent,
    this.backgroundColor,
    this.headerForeground,
    this.headerIcon,
  });

  @override
  Widget build(BuildContext context) {
    assert(
      body != null || sliverBuilder != null,
      'NexaPage needs either body or sliverBuilder.',
    );
    final scheme = Theme.of(context).colorScheme;
    final bg = backgroundColor ?? scheme.surface;
    final fg = headerForeground ?? scheme.onSurface;
    final pagePadding = padding.resolve(Directionality.of(context));
    final viewPadding = MediaQuery.paddingOf(context);
    final topInset = viewPadding.top;
    final bottomClearance = viewPadding.bottom;
    final scrollPadding = bottomSafeArea
        ? pagePadding
        : pagePadding.copyWith(
            bottom: pagePadding.bottom > bottomClearance
                ? pagePadding.bottom
                : bottomClearance,
          );
    // The extent is measured from the live title and text scale, so large
    // text does not overflow the fixed header. Screens with known chrome can
    // still override it through [headerContentExtent]. The width comes from
    // the layout constraints, not MediaQuery: a window that is narrower than
    // the media describes is common (side panes, embedded views, tests), and
    // a wrong width under-measures a wrapped title.
    Widget buildHeader(double headerExtent, _HeaderLayout layout) =>
        NexaScrollAwareHeader(
          header: _Header(
            title: title,
            subtitle: subtitle,
            leading: leading,
            action: headerAction,
            actions: actions,
            largeTitle: largeTitle,
            foreground: fg,
            icon: headerIcon,
            maxWidth: maxWidth,
            stackActions: layout.stackActions,
          ),
          backgroundColor: bg,
          initialContentExtent: headerExtent,
        );

    return LayoutBuilder(
      builder: (context, constraints) {
        final layout = _measureHeader(
          context,
          width: constraints.maxWidth,
          title: title,
          subtitle: subtitle,
          leading: leading,
          action: headerAction,
          actions: actions,
          largeTitle: largeTitle,
          maxWidth: maxWidth,
          icon: headerIcon,
        );
        final headerExtent = headerContentExtent ?? layout.extent;

        final Widget scrollView;
        if (sliverBuilder != null) {
          // Pages that own their content slivers share one scroll position
          // with the header. Nothing below changes size when it snaps away.
          scrollView = NexaHeaderSnapScrollView(
            headerExtent: topInset + headerExtent,
            slivers: [
              buildHeader(headerExtent, layout),
              ...sliverBuilder!(context),
            ],
            controller: scrollController,
            onRefresh: onRefresh,
            physics: scrollPhysics,
          );
        } else {
          // Generic pages keep the old body contract: the body receives
          // bounded height and may bring its own ListView/Expanded.
          // NestedScrollView coordinates the floating header with such a body,
          // so scrolling the inner list still drives the outer header.
          Widget content = _constrain(body!);
          content = scrollable
              ? SingleChildScrollView(padding: scrollPadding, child: content)
              : Padding(padding: pagePadding, child: content);
          scrollView = _NestedPageScrollView(
            headerExtent: topInset + headerExtent,
            headerBuilder: (_) => buildHeader(headerExtent, layout),
            body: onRefresh == null
                ? content
                : RefreshIndicator(onRefresh: onRefresh!, child: content),
          );
        }

        return SafeArea(
          top: false,
          bottom: bottomSafeArea,
          child: Material(
            type: MaterialType.transparency,
            child: DecoratedBox(
              decoration: BoxDecoration(color: bg),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: scrollView),
                  if (bottomBar != null)
                    _BottomBar(
                      bottomBar: bottomBar!,
                      applyBottomInset: bottomSafeArea,
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _constrain(Widget child) => maxWidth == null
      ? child
      : Center(
          child: ConstrainedBox(
            constraints: BoxConstraints(maxWidth: maxWidth!),
            child: child,
          ),
        );
}

/// Coordinates a floating header with a body that owns its own scroll view.
///
/// NestedScrollView moves its outer header programmatically from inner scroll
/// events, so Flutter's built-in floating-header snap listener never sees a
/// scroll gesture on the outer position. This listens to the inner body and
/// performs the same settle once the gesture ends.
class _NestedPageScrollView extends StatefulWidget {
  const _NestedPageScrollView({
    required this.headerExtent,
    required this.headerBuilder,
    required this.body,
  });

  final double headerExtent;
  final Widget Function(BuildContext context) headerBuilder;
  final Widget body;

  @override
  State<_NestedPageScrollView> createState() => _NestedPageScrollViewState();
}

class _NestedPageScrollViewState extends State<_NestedPageScrollView> {
  final GlobalKey<NestedScrollViewState> _nestedKey =
      GlobalKey<NestedScrollViewState>();

  /// NestedScrollView mirrors outer settles onto the inner position. Those
  /// programmatic notifications are not new gestures and must not re-snap the
  /// header in the opposite direction.
  bool _settling = false;

  bool _onBodyNotification(ScrollNotification notification) {
    final outer = _nestedKey.currentState?.outerController;

    if (notification is ScrollStartNotification) {
      if (_settling && notification.dragDetails == null) return false;
      _settling = false;
      return false;
    }

    if (notification is ScrollEndNotification && outer?.hasClients == true) {
      if (_settling) {
        _settling = false;
        return false;
      }
      final hidden = outer!.position.maxScrollExtent;
      // NestedScrollView's inner body can stay at offset zero while its outer
      // header position follows the gesture. The outer position therefore owns
      // the authoritative direction at release; the inner direction can be idle
      // even after a long drag.
      final direction = outer.position.userScrollDirection;
      final target = direction == ScrollDirection.reverse ||
              (direction == ScrollDirection.idle &&
                  outer.position.pixels > hidden / 2)
          ? hidden
          : 0.0;
      if ((outer.position.pixels - target).abs() > 1) {
        _settling = true;
        final duration = AppMotion.resolve(context, AppMotion.headerSettle);
        // The outer position is driven programmatically by NestedScrollView;
        // defer one frame so the inner drag's final update cannot cancel this
        // settle.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final nested = _nestedKey.currentState;
          if (!mounted ||
              nested == null ||
              !nested.outerController.hasClients) {
            return;
          }
          nested.outerController.animateTo(
            target,
            duration: duration,
            curve: AppMotion.headerRevealCurve,
          );
        });
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return NestedScrollView(
      key: _nestedKey,
      headerSliverBuilder: (context, _) => [widget.headerBuilder(context)],
      body: NotificationListener<ScrollNotification>(
        onNotification: _onBodyNotification,
        child: widget.body,
      ),
    );
  }
}

class _Header extends StatelessWidget {
  final String title;
  final String? subtitle;
  final Widget? leading;
  final List<Widget>? actions;
  final Widget? action;
  final bool largeTitle;
  final Color foreground;
  final IconData? icon;

  /// Keeps the title aligned with the centred content column on wide windows.
  final double? maxWidth;

  /// Moved from [_HeaderLayout]: when true, trailing actions render in their
  /// own end-aligned row under the title instead of squeezing it.
  final bool stackActions;

  const _Header({
    required this.title,
    this.subtitle,
    this.leading,
    this.action,
    this.actions,
    required this.largeTitle,
    required this.foreground,
    this.icon,
    this.maxWidth,
    this.stackActions = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // The app bar carries hierarchy through type, exactly as the reference
    // does: one large, heavy title, then a quiet live subtitle.
    final titleStyle = _pageTitleStyle(
      context,
      largeTitle: largeTitle,
      hasLeading: leading != null,
    ).copyWith(color: foreground);

    final trailing = <Widget>[
      if (action != null) action!,
      ...?actions,
    ];

    // One editorial masthead: optional back control inline on the left, the
    // large title and quiet subtitle, then the trailing actions. Each trailing
    // action gets the same 8 dp gap so multiple buttons read as one row.
    final titleRow = Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (leading != null) ...[
          leading!,
          const SizedBox(width: AppDimens.space8),
        ],
        // A badge is shown only when a screen names one explicitly (for
        // example a document viewer); page headers stay typographic.
        if (icon != null) ...[
          ExcludeSemantics(
            child: NexaStateShape(
              active: true,
              color: scheme.primaryContainer,
              size: AppDimens.iconTile,
              child: Icon(
                icon,
                color: scheme.onPrimaryContainer,
                size: AppDimens.iconMedium,
              ),
            ),
          ),
          const SizedBox(width: AppDimens.space12),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                // Display titles are already large; clamping their own scale
                // keeps a long word from breaking mid-word at 200% text while
                // body copy still scales fully.
                textScaler: MediaQuery.textScalerOf(context)
                    .clamp(maxScaleFactor: 1.05),
                style: titleStyle,
              ),
              if (subtitle != null) ...[
                const SizedBox(height: AppDimens.space2),
                Text(
                  subtitle!,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.live.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        if (!stackActions)
          for (final widget in trailing) ...[
            const SizedBox(width: AppDimens.space8),
            widget,
          ],
      ],
    );

    final headerRow = stackActions
        ? Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              titleRow,
              const SizedBox(height: AppDimens.space8),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  for (var i = 0; i < trailing.length; i++) ...[
                    if (i > 0) const SizedBox(width: AppDimens.space8),
                    trailing[i],
                  ],
                ],
              ),
            ],
          )
        : titleRow;

    final content = Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.pageMargin,
        AppDimens.space20,
        AppDimens.pageMargin,
        AppDimens.space16,
      ),
      child: headerRow,
    );

    final width = maxWidth;
    if (width == null) return content;
    return Center(
      child: ConstrainedBox(
        // The body is padded by the page margins *outside* its width cap, so
        // the header adds the same margins to line its title up with content.
        constraints: BoxConstraints(
          maxWidth: width + AppDimens.pageMargin * 2,
        ),
        child: content,
      ),
    );
  }
}

class _BottomBar extends StatelessWidget {
  final Widget bottomBar;
  final bool applyBottomInset;

  const _BottomBar({
    required this.bottomBar,
    required this.applyBottomInset,
  });

  @override
  Widget build(BuildContext context) {
    final child =
        applyBottomInset ? SafeArea(top: false, child: bottomBar) : bottomBar;
    return Container(
      width: double.infinity,
      // A full-bleed page already lets its bar publish its own bottom clearance;
      // adding another SafeArea here produced a strip below the docked bar.
      padding: const EdgeInsets.fromLTRB(
        AppDimens.pageMargin,
        AppDimens.space8,
        AppDimens.pageMargin,
        AppDimens.space8,
      ),
      child: child,
    );
  }
}

/// Body wrapper that constrains width on large screens.
class NexaPageBody extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double? maxWidth;

  const NexaPageBody({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: AppDimens.pageMargin),
    this.maxWidth = AppDimens.contentMaxWidth,
  });

  @override
  Widget build(BuildContext context) {
    final content = maxWidth == null
        ? child
        : Center(
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: maxWidth!),
              child: child,
            ),
          );
    return Padding(padding: padding, child: content);
  }
}

/// Immersive page (for viewers, camera, etc.) — no header.
class NexaImmersivePage extends StatelessWidget {
  final Widget body;
  final Widget? bottomBar;
  final Color? backgroundColor;

  const NexaImmersivePage({
    super.key,
    required this.body,
    this.bottomBar,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    final bg = backgroundColor ?? Theme.of(context).colorScheme.surface;

    return Material(
      color: bg,
      child: Column(
        children: [
          Expanded(child: body),
          if (bottomBar != null)
            _BottomBar(bottomBar: bottomBar!, applyBottomInset: true),
        ],
      ),
    );
  }
}
