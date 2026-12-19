import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:path_provider/path_provider.dart';
import 'package:pdfx/pdfx.dart';
import '../../../../core/design/app_colors.dart';
import '../../../../core/design/app_dimensions.dart';
import '../../../../core/design/app_shape.dart';
import '../../../../core/design/app_typography.dart';
import '../../../../core/models/file_entry.dart';
import '../../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../../services/temp_cleanup.dart';
import '../../widgets/download_to_view.dart';
import '../../widgets/nexa_components.dart';

/// Material 3 PDF viewer with tonal viewer chrome.
///
/// A real in-app renderer (pdfium) with pinch to zoom and a page scroller on
/// platforms with native PDF support (Android/iOS/Windows/macOS/web). Where
/// rendering is unavailable (Linux desktop) it degrades to a download-and-open
/// flow so the entry point is never a dead screen.
class PdfViewerScreen extends StatefulWidget {
  final FileEntry file;
  final Api api;
  const PdfViewerScreen({super.key, required this.file, required this.api});

  @override
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<PdfViewerScreen> {
  bool _loading = true;
  String? _error;

  /// Whether the platform can render PDFs at all. Resolved once per load.
  bool _supported = false;

  /// Opened exactly once. Creating these inside `build()` opened a fresh native
  /// pdfium document and a new controller on every frame, and nothing ever
  /// closed them â a slow native-memory leak while the viewer stayed open.
  PdfControllerPinch? _controller;
  Future<PdfDocument>? _document;
  String? _localPdfPath;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _controller?.dispose();
    _closeDocument();
    super.dispose();
  }

  /// Closes the resolved document once. The open future may still be in flight
  /// at dispose time, so closure is chained onto it instead of assumed done.
  void _closeDocument() {
    final pending = _document;
    _document = null;
    if (pending == null) return;
    pending.then((document) async {
      if (!document.isClosed) await document.close();
      await _deleteLocalPdf();
    }).catchError((Object _) async {
      await _deleteLocalPdf();
    });
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    File? localFile;
    try {
      // Probe support before downloading, so unsupported platforms never
      // transfer a document they cannot render.
      final supported = await hasPdfSupport();
      if (!mounted) return;
      if (!supported) {
        setState(() {
          _supported = false;
          _loading = false;
        });
        return;
      }
      final directory = await getTemporaryDirectory();
      localFile = File(
        '${directory.path}/nexadrive-pdf-${DateTime.now().microsecondsSinceEpoch}.pdf',
      );
      _localPdfPath = localFile.path;
      await TempCleanup.track(localFile.path);
      // The HTTP body is streamed to disk. pdfium opens that file directly,
      // avoiding a full Uint8List plus the renderer's native document copy.
      await widget.api.downloadToFile(widget.file.path, localFile.path);
      if (!mounted) {
        await _deleteLocalPdf();
        return;
      }
      final document = PdfDocument.openFile(localFile.path);
      _document = document;
      _controller = PdfControllerPinch(document: document, initialPage: 1);
      setState(() {
        _supported = true;
        _loading = false;
      });
      document.then((opened) {
        if (!mounted && !opened.isClosed) opened.close();
      }).catchError((Object _) {});
    } catch (e) {
      await _deleteLocalPdf();
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  /// Page count is known only after pdfium opens the document. The controller's
  /// page notifier drives the label, and each control is a no-op until the
  /// count resolves.
  static Future<void> _animate(PdfControllerPinch controller, int page) async {
    final total = controller.pagesCount;
    if (total == null || page < 1 || page > total) return;
    try {
      await controller.animateToPage(
        pageNumber: page,
        duration: const Duration(milliseconds: 280),
        curve: Curves.easeOutCubic,
      );
    } catch (_) {
      // The view is not attached yet; ignore until the next frame.
    }
  }

  static Future<void> _fit(PdfControllerPinch controller, int page) async {
    if (controller.pagesCount == null) return;
    try {
      await controller.goTo(
        destination: controller.calculatePageFitMatrix(pageNumber: page),
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    } catch (_) {
      // The view is not attached yet; ignore until the next frame.
    }
  }

  Future<void> _deleteLocalPdf() async {
    final path = _localPdfPath;
    _localPdfPath = null;
    if (path == null) return;
    try {
      await File(path).delete();
    } catch (_) {
      // The OS removes the temporary file later if it is already gone/in use.
    }
    unawaited(TempCleanup.forget(path));
  }

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final scheme = Theme.of(context).colorScheme;
    final showingDocument =
        !_loading && _error == null && _supported && _controller != null;

    return Scaffold(
      backgroundColor: AppColors.backgroundFor(brightness),
      body: Stack(
        children: [
          Positioned.fill(
            child: SafeArea(
              child: Padding(
                padding: const EdgeInsets.only(
                  top: AppDimens.space56 + AppDimens.space8,
                ),
                child: _buildBody(brightness),
              ),
            ),
          ),
          Positioned(
            left: AppDimens.space12,
            right: AppDimens.space12,
            top: 0,
            child: SafeArea(
              bottom: false,
              child: NexaSurface(
                level: NexaSurfaceLevel.floating,
                radius: AppDimens.radiusPill,
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.space4,
                  vertical: AppDimens.space2,
                ),
                child: Row(
                  children: [
                    IconButton(
                      tooltip:
                          MaterialLocalizations.of(context).backButtonTooltip,
                      onPressed: () => Navigator.of(context).maybePop(),
                      icon: const Icon(Icons.arrow_back_rounded),
                    ),
                    const NexaExpressiveBadge(
                      icon: Icons.picture_as_pdf_outlined,
                      tone: NexaTone.secondary,
                      size: 36,
                      iconSize: 18,
                      sides: 10,
                    ),
                    const SizedBox(width: AppDimens.space10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            widget.file.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTextStyle.headline.copyWith(
                              color: scheme.onSurface,
                            ),
                          ),
                          if (widget.file.size != null ||
                              (!_loading && !showingDocument))
                            Text(
                              [
                                if (widget.file.size != null)
                                  Format.bytes(widget.file.size),
                                if (showingDocument)
                                  'Pinch to zoom · Drag to pan'
                                else if (!_loading && !_supported)
                                  'Download to open'
                                else if (!_loading && _error != null)
                                  'Could not open PDF'
                                else
                                  'Preparing PDF',
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: AppTextStyle.caption.copyWith(
                                color: scheme.onSurfaceVariant,
                              ),
                            ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Download',
                      onPressed: () => _fallback(context),
                      icon: const Icon(Icons.download_outlined),
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (showingDocument)
            Positioned(
              left: 0,
              right: 0,
              bottom: MediaQuery.paddingOf(context).bottom + AppDimens.space12,
              child: Center(
                child: _PdfPageChrome(controller: _controller!),
              ),
            ),
        ],
      ),
    );
  }

  Widget _statePanel({
    required IconData icon,
    required String title,
    required String description,
    required String actionLabel,
    required VoidCallback onAction,
    IconData actionIcon = Icons.download_outlined,
    String? secondaryLabel,
    VoidCallback? onSecondary,
    IconData secondaryIcon = Icons.download_outlined,
    NexaTone tone = NexaTone.secondary,
  }) {
    final scheme = Theme.of(context).colorScheme;
    final file = widget.file;
    final panelInk = nexaPanelColors(tone, scheme.brightness).content;
    Widget metaPill(IconData icon, String label) => Container(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.space10,
            vertical: AppDimens.space4,
          ),
          decoration: BoxDecoration(
            color: panelInk.withValues(alpha: 0.10),
            borderRadius: BorderRadius.circular(AppShape.pill),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: panelInk),
              const SizedBox(width: AppDimens.space6),
              Text(
                label,
                style: AppTextStyle.caption.copyWith(
                  color: panelInk,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ),
        );
    final meta = <Widget>[
      if (file.size != null)
        metaPill(Icons.sd_storage_outlined, Format.bytes(file.size)),
      if (file.modified != null)
        metaPill(
          Icons.schedule_rounded,
          Format.shortDateTime(file.modified!.toLocal()),
        ),
    ];
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppDimens.pageMargin),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: NexaIllustratedPanel(
            contrasting: true,
            tone: tone,
            icon: icon,
            status: 'PDF DOCUMENT',
            title: title,
            description: description,
            silhouette: NexaOrganicKind.softScallop,
            action: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (meta.isNotEmpty) ...{
                  Wrap(
                    spacing: AppDimens.space8,
                    runSpacing: AppDimens.space6,
                    children: meta,
                  ),
                  const SizedBox(height: AppDimens.space12),
                },
                Wrap(
                  spacing: AppDimens.space8,
                  runSpacing: AppDimens.space8,
                  children: [
                    FilledButton.icon(
                      onPressed: onAction,
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 52),
                        shape: const StadiumBorder(),
                      ),
                      icon: Icon(actionIcon),
                      label: Text(actionLabel),
                    ),
                    if (secondaryLabel != null && onSecondary != null)
                      OutlinedButton.icon(
                        onPressed: onSecondary,
                        style: OutlinedButton.styleFrom(
                          minimumSize: const Size(0, 52),
                          shape: const StadiumBorder(),
                        ),
                        icon: Icon(secondaryIcon),
                        label: Text(secondaryLabel),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBody(Brightness brightness) {
    if (_loading) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            NexaOrganicShape(
              kind: NexaOrganicKind.deepFlower,
              color: Theme.of(context).colorScheme.secondaryContainer,
              size: 88,
              sides: 10,
              child: Icon(
                Icons.picture_as_pdf_outlined,
                size: 36,
                color: Theme.of(context).colorScheme.onSecondaryContainer,
              ),
            ),
            const SizedBox(height: AppDimens.space20),
            Text(
              'Preparing PDF',
              style: AppTextStyle.title3.copyWith(
                color: Theme.of(context).colorScheme.onSurface,
              ),
            ),
            const SizedBox(height: AppDimens.space6),
            Text(
              'Loading the pages for reading',
              style: AppTextStyle.bodySmall.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: AppDimens.space20),
            SizedBox(
              width: 120,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(AppDimens.radiusPill),
                child: LinearProgressIndicator(
                  minHeight: 7,
                  color: Theme.of(context).colorScheme.secondary,
                  backgroundColor: Theme.of(context)
                      .colorScheme
                      .secondary
                      .withValues(alpha: 0.16),
                ),
              ),
            ),
          ],
        ),
      );
    }
    if (_error != null) {
      return _statePanel(
        icon: Icons.picture_as_pdf_outlined,
        tone: NexaTone.error,
        title: 'Can\'t open this PDF',
        description: _error!,
        actionLabel: 'Retry',
        actionIcon: Icons.refresh_rounded,
        onAction: _load,
        secondaryLabel: 'Download instead',
        onSecondary: () => _fallback(context),
      );
    }
    if (!_supported) {
      return _statePanel(
        icon: Icons.picture_as_pdf_outlined,
        title: 'PDF reader coming to this device',
        description: Platform.isLinux
            ? 'In-app PDF rendering is not available on Linux yet. '
                'Download the file and open it in your PDF app.'
            : 'This device cannot render PDF pages here yet. '
                'Download the file and open it in your PDF app.',
        actionLabel: 'Download & open',
        onAction: () => _fallback(context),
      );
    }
    final controller = _controller;
    if (controller == null) {
      return _statePanel(
        icon: Icons.picture_as_pdf_outlined,
        tone: NexaTone.warm,
        title: 'Can\'t open this PDF',
        description: 'The document could not be prepared for viewing.',
        actionLabel: 'Retry',
        actionIcon: Icons.refresh_rounded,
        onAction: _load,
        secondaryLabel: 'Download instead',
        onSecondary: () => _fallback(context),
      );
    }
    return PdfViewPinch(
      controller: controller,
      padding: AppDimens.space16,
      builders: PdfViewPinchBuilders<DefaultBuilderOptions>(
        options: const DefaultBuilderOptions(),
        documentLoaderBuilder: (_) => const NexaLoadingBlock(),
        pageLoaderBuilder: (_) =>
            const NexaLoadingBlock(inset: AppDimens.space24),
        errorBuilder: (_, error) => NexaEmptyState(
          centered: true,
          icon: Icons.error_outline_rounded,
          title: 'Can\'t render this page',
          hint: error.toString(),
          actionLabel: 'Download instead',
          onAction: () => _fallback(context),
        ),
      ),
    );
  }

  void _fallback(BuildContext context) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => DownloadToViewScreen(
          file: widget.file,
          icon: Icons.picture_as_pdf_rounded,
          subtitle: 'PDF files open best in a dedicated PDF reader.',
          downloader: widget.api.downloadToFile,
        ),
      ),
    );
  }
}

/// Floating page navigation: previous/next page, a tabular page counter and a
/// fit-width reset. Hidden children stay disabled until the document reports
/// its page count.
class _PdfPageChrome extends StatelessWidget {
  final PdfControllerPinch controller;
  const _PdfPageChrome({required this.controller});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: controller.pageListenable,
      builder: (context, page, _) {
        final total = controller.pagesCount;
        final ready = total != null && total > 1;
        final single = total == 1;
        return NexaSurface(
          level: NexaSurfaceLevel.floating,
          radius: AppDimens.radiusPill,
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.space4,
            vertical: AppDimens.space2,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (ready)
                IconButton(
                  tooltip: 'Previous page',
                  onPressed: page > 1
                      ? () => _PdfViewerScreenState._animate(
                            controller,
                            page - 1,
                          )
                      : null,
                  icon: const Icon(Icons.chevron_left_rounded),
                ),
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.space6,
                ),
                child: NexaTonalPill(
                  total == null ? '…' : '$page / $total',
                  icon: Icons.pages_outlined,
                  tone: NexaTone.secondary,
                ),
              ),
              if (ready)
                IconButton(
                  tooltip: 'Next page',
                  onPressed: page < total
                      ? () => _PdfViewerScreenState._animate(
                            controller,
                            page + 1,
                          )
                      : null,
                  icon: const Icon(Icons.chevron_right_rounded),
                ),
              if (!single)
                IconButton(
                  tooltip: 'Fit page width',
                  onPressed: () => _PdfViewerScreenState._fit(controller, page),
                  icon: const Icon(Icons.fit_screen_rounded),
                ),
            ],
          ),
        );
      },
    );
  }
}
