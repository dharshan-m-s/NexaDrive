import 'dart:async';
import 'dart:io';
import 'package:camera/camera.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import '../../../core/design/app_colors.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_motion.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../services/api.dart';
import '../../../services/content_source.dart';
import '../../../services/folder_source.dart';
import '../../../services/scan_processor.dart';
import '../../widgets/nexa_components.dart';
import 'scan_edit_screen.dart';
import 'scan_pages_screen.dart';

/// Full-featured document scanner — Adobe-Scan style.
///
/// Captures one or more pages; each lands in a filmstrip at the bottom.
/// Tapping a page opens the edit screen; the "done" button opens the pages
/// organizer where pages can be reordered, deleted, and saved as PDF.
/// Loads and initializes the camera used by [ScannerScreen]. Production uses
/// the device cameras; tests can inject a controller without platform plugins.
@visibleForTesting
typedef ScannerCameraLoader = Future<CameraController?> Function();

/// Builds the live preview area. Production uses [CameraPreview]; tests can
/// inject a view so the camera chrome and filmstrip can be captured without a
/// camera device.
@visibleForTesting
typedef ScannerPreviewBuilder = Widget Function(
  BuildContext context,
  CameraController controller,
);

class ScannerScreen extends StatefulWidget {
  final Api api;
  final String folder;
  final ScannerCameraLoader? cameraLoader;
  final ScannerPreviewBuilder? previewBuilder;
  const ScannerScreen({
    super.key,
    required this.api,
    this.folder = '',
    this.cameraLoader,
    this.previewBuilder,
  });

  @override
  State<ScannerScreen> createState() => _ScannerScreenState();
}

class _ScannerScreenState extends State<ScannerScreen>
    with WidgetsBindingObserver {
  CameraController? _controller;
  bool _initializing = true;
  bool _busy = false;
  bool _flashOn = false;
  String? _error;
  String? _notice;
  bool _noticeError = false;
  Timer? _noticeTimer;

  final List<ScanPage> _pages = [];
  int _pageCounter = 0;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _initCamera();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive) _disposeController();
    if (state == AppLifecycleState.resumed && _controller == null) {
      _initCamera();
    }
  }

  Future<void> _initCamera() async {
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _error = null;
    });
    try {
      final loader = widget.cameraLoader;
      final CameraController? ctrl;
      if (loader != null) {
        ctrl = await loader();
      } else {
        final cameras = await availableCameras();
        if (cameras.isEmpty) {
          _setNoCamera();
          return;
        }
        final camera = cameras.firstWhere(
          (c) => c.lensDirection == CameraLensDirection.back,
          orElse: () => cameras.first,
        );
        final created = CameraController(
          camera,
          ResolutionPreset.high,
          enableAudio: false,
        );
        await created.initialize();
        ctrl = created;
      }
      if (ctrl == null) {
        _setNoCamera();
        return;
      }
      if (!ctrl.value.isInitialized) await ctrl.initialize();
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      _controller = ctrl;
      setState(() => _initializing = false);
    } catch (e) {
      if (!mounted) return;
      _setNoCamera(e);
    }
  }

  void _setNoCamera([Object? e]) {
    _error = e is CameraException ? e.description : e?.toString();
    setState(() {
      _initializing = false;
      _controller = null;
    });
  }

  void _disposeController() {
    _controller?.dispose();
    _controller = null;
  }

  Future<void> _capture() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized || _busy) return;
    setState(() => _busy = true);
    try {
      final shot = await ctrl.takePicture();
      final bytes = await shot.readAsBytes();
      if (!mounted) return;
      final prepared = ScanProcessor.prepareOriginal(bytes);
      final page = ScanPage(original: prepared, number: ++_pageCounter);
      setState(() {
        _pages.add(page);
        _busy = false;
      });
      _toast('Page ${page.number} captured');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast(
        (e is CameraException ? e.description : null) ?? 'Capture failed',
        error: true,
      );
      _disposeController();
      _initCamera();
    }
  }

  Future<void> _toggleFlash() async {
    final ctrl = _controller;
    if (ctrl == null || !ctrl.value.isInitialized) return;
    setState(() => _flashOn = !_flashOn);
    try {
      await ctrl.setFlashMode(_flashOn ? FlashMode.torch : FlashMode.off);
    } catch (_) {}
  }

  Future<void> _importGallery() async {
    if (_busy) return;

    if (Platform.isAndroid) {
      // Android Photo Picker returns only document URIs and metadata. The
      // scanner reads bytes directly into memory for image decoding; it never
      // asks FilePicker to create a second file in NexaDrive's cache.
      final picked = await const SingleFileUploadPicker().pickImages();
      if (picked == null || picked.isEmpty || !mounted) return;
      setState(() => _busy = true);
      try {
        for (final file in picked) {
          final uri = file.sourceUri;
          if (uri == null || uri.isEmpty) {
            throw StateError('The selected image has no readable URI');
          }
          final bytes = await ContentSource.readAll(uri, file.size);
          final prepared = ScanProcessor.prepareOriginal(bytes);
          _pages.add(ScanPage(original: prepared, number: ++_pageCounter));
        }
        if (!mounted) return;
        setState(() => _busy = false);
        _toast('${picked.length} page(s) imported');
      } catch (e) {
        if (!mounted) return;
        setState(() => _busy = false);
        _toast('Import failed: $e', error: true);
      }
      return;
    }

    // Desktop fallback: the platform file picker supplies the local source.
    final files = await FilePicker.pickFiles(type: FileType.image);
    if (files.isEmpty) return;
    setState(() => _busy = true);
    try {
      for (final file in files) {
        final bytes = file.path == null
            ? await file.readAsBytes()
            : await File(file.path!).readAsBytes();
        final prepared = ScanProcessor.prepareOriginal(bytes);
        _pages.add(ScanPage(original: prepared, number: ++_pageCounter));
      }
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('${files.length} page(s) imported');
    } catch (e) {
      if (!mounted) return;
      setState(() => _busy = false);
      _toast('Import failed: $e', error: true);
    }
  }

  Future<void> _openPages() async {
    if (_pages.isEmpty) return;
    final changed = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ScanPagesScreen(
          api: widget.api,
          folder: widget.folder,
          pages: _pages,
        ),
      ),
    );
    if (changed == true && mounted) Navigator.of(context).pop(true);
  }

  Future<void> _editPage(int index) async {
    final edited = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ScanEditScreen(
          page: _pages[index],
          totalPages: _pages.length,
        ),
      ),
    );
    if (edited == true && mounted) setState(() {});
  }

  /// Camera capture feedback stays inside the scanner frame. A Snackbar would
  /// overlap the shutter control and cover the filmstrip just after capture.
  void _toast(String message, {bool error = false}) {
    if (!mounted) return;
    _noticeTimer?.cancel();
    setState(() {
      _notice = message;
      _noticeError = error;
    });
    _noticeTimer = Timer(const Duration(milliseconds: 2400), () {
      if (mounted) setState(() => _notice = null);
    });
  }

  Widget _noticeOverlay() {
    final duration = AppMotion.resolve(context, AppMotion.fast);
    return IgnorePointer(
      child: Center(
        child: AnimatedSwitcher(
          duration: duration,
          child: _notice == null
              ? const SizedBox.shrink()
              : Container(
                  key: ValueKey(_notice),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.space12,
                    vertical: AppDimens.space10,
                  ),
                  decoration: BoxDecoration(
                    color: _noticeError
                        ? AppColors.errorContainerDark
                        : AppColors.scrim,
                    borderRadius: BorderRadius.circular(AppShape.pill),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _noticeError
                            ? Icons.error_outline_rounded
                            : Icons.check_circle_outline_rounded,
                        size: AppDimens.iconSmall,
                        color: AppColors.inkDark,
                      ),
                      const SizedBox(width: AppDimens.space8),
                      Flexible(
                        child: Text(
                          _notice!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.labelMedium.copyWith(
                            color: AppColors.inkDark,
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

  @override
  void dispose() {
    _noticeTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Widget screen;
    if (_initializing) {
      screen = Scaffold(
        backgroundColor: Colors.black,
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              NexaOrganicShape(
                kind: NexaOrganicKind.deepFlower,
                color: AppColors.primaryContainerDark,
                size: 88,
                sides: 10,
                child: const Icon(
                  Icons.document_scanner_outlined,
                  color: AppColors.onPrimaryContainerDark,
                  size: 36,
                ),
              ),
              const SizedBox(height: AppDimens.space20),
              Text(
                'Starting camera',
                style: AppTextStyle.title3.copyWith(
                  color: AppColors.inkDark,
                ),
              ),
              const SizedBox(height: AppDimens.space6),
              Text(
                'Preparing the scanner view',
                style: AppTextStyle.bodySmall.copyWith(
                  color: AppColors.inkMutedDark,
                ),
              ),
              const SizedBox(height: AppDimens.space20),
              const SizedBox(
                width: 120,
                child: LinearProgressIndicator(
                  minHeight: 5,
                  color: AppColors.primaryDark,
                  backgroundColor: AppColors.surfaceHighDark,
                ),
              ),
            ],
          ),
        ),
      );
    } else if (_controller == null) {
      screen = _pickerFallback();
    } else {
      screen = _cameraView();
    }
    // The camera canvas and its controls are immersive: one complete dark
    // ColorScheme keeps tonal surfaces, icons and text readable over it.
    return Theme(
      data: Theme.of(context).copyWith(
        brightness: Brightness.dark,
        colorScheme: AppColors.scheme(Brightness.dark),
      ),
      child: screen,
    );
  }

  // ── Camera view ────────────────────────────────────────────────────────

  Widget _cameraView() {
    final ctrl = _controller!;
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: ctrl.value.isInitialized
            ? Stack(
                fit: StackFit.expand,
                children: [
                  FittedBox(
                    fit: BoxFit.cover,
                    child: SizedBox(
                      width: ctrl.value.previewSize!.height,
                      height: ctrl.value.previewSize!.width,
                      child: widget.previewBuilder?.call(context, ctrl) ??
                          CameraPreview(ctrl),
                    ),
                  ),
                  // Soft scrims keep the floating controls readable over any
                  // scene without covering the document preview.
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    height: 150,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.58),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    height: 240,
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.bottomCenter,
                            end: Alignment.topCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.64),
                              Colors.transparent,
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  _captureGuide(),
                  Positioned(
                    top: AppDimens.toolbarHeight + AppDimens.space48,
                    left: AppDimens.space24,
                    right: AppDimens.space24,
                    child: _noticeOverlay(),
                  ),
                  _topBar(),
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_pages.isNotEmpty) _filmstrip(),
                        Padding(
                          padding: const EdgeInsets.only(
                            top: AppDimens.space8,
                            bottom: AppDimens.space16,
                          ),
                          child: _shutterRow(),
                        ),
                      ],
                    ),
                  ),
                ],
              )
            : const Center(child: CircularProgressIndicator()),
      ),
    );
  }

  /// A quiet capture guide that helps frame a page without pretending the
  /// camera runs live edge detection.
  Widget _captureGuide() {
    return Positioned(
      top: AppDimens.toolbarHeight + AppDimens.space8,
      left: 0,
      right: 0,
      child: Center(
        child: NexaSurface(
          level: NexaSurfaceLevel.floating,
          radius: AppShape.pill,
          color: Colors.black.withValues(alpha: 0.46),
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.space12,
            vertical: AppDimens.space6,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(
                Icons.crop_free_rounded,
                size: AppDimens.iconSmall,
                color: AppColors.inkDark,
              ),
              const SizedBox(width: AppDimens.space6),
              Flexible(
                child: Text(
                  _pages.isEmpty
                      ? 'Fill the frame with your document'
                      : 'Add another page or review your scan',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption.copyWith(
                    color: AppColors.inkDark,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _topBar() {
    return Positioned(
      top: AppDimens.space8,
      left: 0,
      right: 0,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: AppDimens.space12),
        child: Theme(
          data: Theme.of(context).copyWith(
            brightness: Brightness.dark,
            colorScheme: AppColors.scheme(Brightness.dark),
          ),
          child: Builder(
            builder: (chromeContext) {
              final chrome = Theme.of(chromeContext).colorScheme;
              return NexaSurface(
                level: NexaSurfaceLevel.floating,
                radius: AppShape.pill,
                color: Colors.black.withValues(alpha: 0.52),
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.space4,
                  vertical: AppDimens.space2,
                ),
                child: Row(
                  children: [
                    _iconBtn(Icons.close_rounded, 'Close',
                        () => Navigator.of(context).pop(),
                        color: chrome.onSurface),
                    const SizedBox(width: AppDimens.space4),
                    NexaExpressiveBadge(
                      icon: Icons.document_scanner_outlined,
                      tone: NexaTone.primary,
                      active: _pages.isNotEmpty,
                      size: 36,
                      iconSize: 19,
                      sides: 10,
                    ),
                    const SizedBox(width: AppDimens.space10),
                    Expanded(
                      child: Text(
                        'Scanner',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.expressiveRow.copyWith(
                          color: chrome.onSurface,
                        ),
                      ),
                    ),
                    if (_pages.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(right: AppDimens.space6),
                        child: NexaTonalPill(
                          '${_pages.length} ${_pages.length == 1 ? 'page' : 'pages'}',
                          tone: NexaTone.primary,
                        ),
                      ),
                    _iconBtn(
                      _flashOn
                          ? Icons.flash_on_rounded
                          : Icons.flash_off_rounded,
                      'Toggle torch',
                      _toggleFlash,
                      color: _flashOn ? chrome.primary : chrome.onSurface,
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Widget _iconBtn(
    IconData icon,
    String label,
    VoidCallback? onTap, {
    Color? color,
  }) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: AppDimens.touchTarget,
          height: AppDimens.touchTarget,
          child: Icon(
            icon,
            color: color ?? Theme.of(context).colorScheme.onSurface,
            size: AppDimens.iconMedium,
          ),
        ),
      ),
    );
  }

  Widget _filmstrip() {
    return SizedBox(
      height: 96,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppDimens.space12),
        itemCount: _pages.length,
        itemBuilder: (context, i) {
          final page = _pages[i];
          return Semantics(
            button: true,
            label: 'Edit page ${page.number}',
            child: GestureDetector(
              onTap: () => _editPage(i),
              child: Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: AppDimens.space4),
                child: Container(
                  width: 72,
                  padding: const EdgeInsets.all(4),
                  decoration: BoxDecoration(
                    color: AppColors.surfaceContainerDark,
                    borderRadius: BorderRadius.circular(AppShape.group),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(AppShape.control),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        ColoredBox(
                          color: Colors.black,
                          child: Image.memory(
                            ScanProcessor.renderThumb(page),
                            fit: BoxFit.contain,
                          ),
                        ),
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            width: 22,
                            height: 22,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: AppColors.scrim,
                              shape: BoxShape.circle,
                            ),
                            child: Text(
                              '${page.number}',
                              style: AppTextStyle.caption.copyWith(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          right: 4,
                          bottom: 4,
                          child: Container(
                            padding: const EdgeInsets.all(4),
                            decoration: BoxDecoration(
                              color: AppColors.primaryDark,
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(
                              Icons.edit_rounded,
                              size: 12,
                              color: AppColors.onPrimaryDark,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _shutterRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _circleBtn(Icons.photo_library_outlined, 'Import', _importGallery),
        Semantics(
          button: true,
          label: _busy ? 'Saving' : 'Take photo',
          child: InkWell(
            onTap: _busy ? null : _capture,
            customBorder: const CircleBorder(),
            child: NexaStateShape(
              active: _busy,
              color: AppColors.primaryDark,
              size: 84,
              sides: 12,
              child: Container(
                width: 62,
                height: 62,
                alignment: Alignment.center,
                decoration: const BoxDecoration(
                  color: AppColors.inkDark,
                  shape: BoxShape.circle,
                ),
                child: _busy
                    ? const SizedBox(
                        width: 26,
                        height: 26,
                        child: CircularProgressIndicator(
                          strokeWidth: 3,
                          color: AppColors.primaryDark,
                        ),
                      )
                    : const Icon(
                        Icons.camera_alt_rounded,
                        color: AppColors.onPrimaryDark,
                        size: 24,
                      ),
              ),
            ),
          ),
        ),
        _reviewBtn(),
      ],
    );
  }

  Widget _circleBtn(IconData icon, String label, VoidCallback onTap) {
    return Semantics(
      button: true,
      label: label,
      child: InkWell(
        onTap: onTap,
        customBorder: const CircleBorder(),
        child: Container(
          width: AppDimens.touchTargetLarge,
          height: AppDimens.touchTargetLarge,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.black.withValues(alpha: 0.48),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
          ),
          child: Icon(
            icon,
            color: AppColors.inkDark,
            size: AppDimens.iconMedium,
          ),
        ),
      ),
    );
  }

  Widget _reviewBtn() {
    final count = _pages.length;
    final enabled = count > 0;
    return Semantics(
      button: true,
      label: count > 0 ? 'Review $count pages' : 'No pages',
      child: InkWell(
        onTap: enabled ? _openPages : null,
        customBorder: const CircleBorder(),
        child: SizedBox(
          width: AppDimens.touchTargetLarge,
          height: AppDimens.touchTargetLarge,
          child: Stack(
            alignment: Alignment.center,
            children: [
              NexaStateShape(
                active: enabled,
                color: enabled
                    ? AppColors.primaryDark
                    : Colors.black.withValues(alpha: 0.48),
                size: AppDimens.touchTargetLarge,
                sides: 10,
                child: Icon(
                  Icons.check_rounded,
                  color: enabled ? AppColors.onPrimaryDark : AppColors.inkDark,
                  size: AppDimens.iconMedium,
                ),
              ),
              if (count > 0)
                Positioned(
                  top: 0,
                  right: 0,
                  child: Container(
                    padding: const EdgeInsets.all(3),
                    constraints:
                        const BoxConstraints(minWidth: 20, minHeight: 20),
                    decoration: const BoxDecoration(
                      color: AppColors.inkDark,
                      shape: BoxShape.circle,
                    ),
                    child: Text(
                      '$count',
                      style: AppTextStyle.caption.copyWith(
                        color: AppColors.canvasDark,
                        fontWeight: FontWeight.w700,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  // ── Fallback (no camera) ─────────────────────────────────────────────

  Widget _pickerFallback() {
    return Scaffold(
      backgroundColor: Colors.black,
      body: SafeArea(
        child: Stack(
          children: [
            Positioned.fill(
              child: Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppDimens.pageMargin),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 440),
                    child: NexaIllustratedPanel(
                      contrasting: true,
                      tone: NexaTone.secondary,
                      icon: Icons.no_photography_outlined,
                      status: 'Scanner',
                      title: 'Camera not available here',
                      description: _error ?? 'Pick images from disk instead.',
                      action: Wrap(
                        spacing: AppDimens.space8,
                        runSpacing: AppDimens.space8,
                        children: [
                          FilledButton.icon(
                            onPressed: _importGallery,
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 52),
                              shape: const StadiumBorder(),
                            ),
                            icon: const Icon(Icons.photo_library_outlined),
                            label: const Text('Choose images'),
                          ),
                          OutlinedButton.icon(
                            onPressed: _initCamera,
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size(0, 52),
                              shape: const StadiumBorder(),
                            ),
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Try camera again'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: AppDimens.toolbarHeight + AppDimens.space28,
              left: AppDimens.space24,
              right: AppDimens.space24,
              child: _noticeOverlay(),
            ),
            _topBar(),
          ],
        ),
      ),
    );
  }
}
