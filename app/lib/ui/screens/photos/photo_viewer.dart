import 'dart:async';
import 'dart:math' as math;
import '../../widgets/nexa_components.dart';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/design/app_colors.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_motion.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/models/file_entry.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../../services/download_service.dart';
import '../../../services/image_decode_policy.dart';
import '../../../services/image_decoder.dart';
import '../../../services/image_pipeline.dart';
import '../files/file_share_sheet.dart';

/// Opens the full-screen viewer with the connected NexaDrive route transition:
/// a short fade with a gentle scale-in, and instant under system reduced
/// motion. Both the gallery and the file opener use this route so opening and
/// closing a photo feels the same everywhere.
Route<void> nexaPhotoViewerRoute(
  BuildContext context,
  WidgetBuilder builder,
) {
  final reduce = AppMotion.systemReducedMotion(context);
  return PageRouteBuilder<void>(
    opaque: true,
    barrierColor: Colors.black,
    transitionDuration:
        reduce ? Duration.zero : AppMotion.resolve(context, AppMotion.normal),
    reverseTransitionDuration:
        reduce ? Duration.zero : AppMotion.resolve(context, AppMotion.fast),
    pageBuilder: (context, _, __) => builder(context),
    transitionsBuilder: (context, animation, _, child) {
      if (reduce) return child;
      final curved = CurvedAnimation(
        parent: animation,
        curve: AppMotion.enter,
        reverseCurve: AppMotion.exit,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// Full-screen photo viewer.
///
/// ## Image quality and memory contract
/// (regression-tested in `test/image_pipeline_test.dart` and
/// `test/image_decode_policy_test.dart`)
///
/// 1. The viewer displays a bounded server preview (longest edge
///    [_previewMaxEdge]) rather than downloading the full original into
///    memory. A 12 MP photo is not held as a 48 MB RGBA frame just to fill a
///    phone screen.
/// 2. Preview and grid-thumbnail requests use disjoint cache keys
///    ([ImageRendition] plus `maxEdge` is part of [ImageKey]), so warming the
///    grid can never substitute its 512 px thumbnail for the viewer image.
/// 3. For formats the server cannot preview (HEIC/AVIF without a codec), the
///    viewer falls back to [ImageRepository.original] and never shows a
///    blurry grid thumbnail in place of the photo.
/// 4. Decoding goes through [ImageDecoder]. The preview is already bounded;
///    a fallback original uses the natural/bounded policy.
/// 5. Filter quality follows the current scale: mipmapped while minifying and
///    bicubic once the image is at or above 1:1.
/// 6. A failure is reported with a retry action. It is never swallowed,
///    because a swallowed failure leaves the viewer sitting on the loading
///    placeholder.
/// 7. The grid thumbnail is used ONLY as a blurred, dimmed ambient backdrop
///    behind the loading indicator.
class PhotoViewer extends StatefulWidget {
  final List<Map<String, dynamic>> photos;
  final int initialIndex;
  final Api api;

  /// Shared image pipeline. Callers pass their screen's repository so grids
  /// and the viewer reuse one bounded cache.
  final ImageRepository images;

  /// Optional low-res placeholder for a page, shown while the viewer preview
  /// downloads. Grid thumbnails flow in here; viewer previews never do.
  final Uint8List? Function(String path)? thumbnailLookup;

  /// Called after a photo is moved to Trash so the grid can refresh.
  final ValueChanged<String>? onDeleted;

  const PhotoViewer({
    super.key,
    required this.photos,
    required this.initialIndex,
    required this.api,
    required this.images,
    this.thumbnailLookup,
    this.onDeleted,
  });

  @override
  State<PhotoViewer> createState() => _PhotoViewerState();
}

class _PhotoViewerState extends State<PhotoViewer> {
  static const _decoder = ImageDecoder();

  /// How many pages either side of the current one may stay decoded.
  static const _decodeWindow = 1;

  /// Longest edge requested for the displayed rendition. Large enough to stay
  /// sharp on a phone or laptop, small enough that a square image is ~16 MB
  /// of RGBA instead of the original's 48 MB (or more).
  static const int _previewMaxEdge = 2048;

  late PageController _controller;
  late List<Map<String, dynamic>> _photos;
  late int _current;

  /// The destination of an in-flight page animation. Raw swipes add to this
  /// instead of the last settled page, so two quick flicks do not reset each
  /// other or get dropped while the first animation is still running.
  int? _pendingPage;

  /// Decoded preview frames. The visible page always stays; speculative
  /// neighbours are dropped once the pixel budget is reached.
  final Map<String, ui.Image> _decoded = {};
  final Set<String> _inFlight = {};
  final Set<String> _warming = <String>{};
  final Map<String, String> _errors = {};

  late final DownloadService _downloads = DownloadService(widget.api);

  /// Mirrors Google Photos' tap-to-reveal chrome: one tap hides both bars, one
  /// tap anywhere brings them back.
  bool _chromeVisible = true;
  Timer? _chromeHideTimer;
  bool _zoomed = false;

  /// Google Photos keeps the photo itself unobstructed. The filmstrip is an
  /// optional browse layer, opened from the overflow instead of a permanent
  /// band of thumbnails at the bottom of every photo.
  bool _filmstripVisible = false;

  /// Bumped when the zoom button is pressed; the active page listens for it.
  final ValueNotifier<int> _zoomSignal = ValueNotifier<int>(0);

  /// Live zoom multiplier relative to "fit", used only by the transient chip.
  final ValueNotifier<double> _zoomLevel = ValueNotifier<double>(1);

  /// The zoom chip appears on a zoom change, then fades on its own timer.
  bool _zoomHintVisible = false;
  Timer? _zoomHintTimer;

  @override
  void initState() {
    super.initState();
    _photos = List<Map<String, dynamic>>.of(widget.photos);
    _current = widget.initialIndex.clamp(0, math.max(0, _photos.length - 1));
    _controller = PageController(initialPage: _current);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _prefetchAround(_current);
        _scheduleChromeHide();
      }
    });
  }

  @override
  void dispose() {
    _chromeHideTimer?.cancel();
    _zoomHintTimer?.cancel();
    _zoomSignal.dispose();
    _zoomLevel.dispose();
    _controller.dispose();
    for (final image in _decoded.values) {
      image.dispose();
    }
    _decoded.clear();
    _inFlight.clear();
    _warming.clear();
    _errors.clear();
    super.dispose();
  }

  String _pathAt(int index) => (_photos[index]['path'] ?? '').toString();

  ImageKey _previewKey(int index) => ImageRepository.keyFor(
        _photos[index],
        namespace: widget.api.session.cacheNamespace,
        rendition: ImageRendition.thumbnail,
        maxEdge: _previewMaxEdge,
      );

  /// Full original, only used when the server cannot generate a preview.
  ImageKey _originalKey(int index) => ImageRepository.keyFor(
        _photos[index],
        namespace: widget.api.session.cacheNamespace,
        rendition: ImageRendition.original,
      );

  /// Loads the visible page, warms the byte cache for its neighbours, and
  /// releases frames that no longer belong to the window.
  void _prefetchAround(int index) {
    _ensureDecoded(index);
    for (final offset in const [-1, 1]) {
      final neighbour = index + offset;
      if (neighbour < 0 || neighbour >= _photos.length) continue;
      // Warm the bytes (bounded) without necessarily holding the pixels.
      _warmBytes(neighbour);
      _ensureDecoded(neighbour, speculative: true);
    }
    _evictOutsideWindow(index);
    _enforcePixelBudget(index);
  }

  void _warmBytes(int index) {
    if (index < 0 || index >= _photos.length) return;
    final key = _previewKey(index);
    if (widget.images.peekThumbnail(key) != null) return;
    // Rapid swipes can ask for the same neighbour many times before the first
    // byte request resolves. Dedupe so only one bounded fetch is in flight.
    if (_warming.contains(key.path) || _inFlight.contains(key.path)) return;
    _warming.add(key.path);
    widget.images
        .thumbnail(key, max: _previewMaxEdge)
        .catchError((Object _) => ImageData(Uint8List(0), key: key))
        .whenComplete(() => _warming.remove(key.path));
  }

  /// Loads the displayed bytes: a bounded preview, or the original when the
  /// server cannot make one for this format.
  Future<ImageData> _viewerBytes(int index) async {
    try {
      return await widget.images.thumbnail(
        _previewKey(index),
        max: _previewMaxEdge,
      );
    } on ThumbnailUnavailable {
      return widget.images.original(_originalKey(index));
    }
  }

  Future<void> _ensureDecoded(int index, {bool speculative = false}) async {
    if (index < 0 || index >= _photos.length) return;
    final path = _pathAt(index);
    if (_decoded.containsKey(path) || _inFlight.contains(path)) return;
    _inFlight.add(path);
    try {
      // A large bounded preview, never the grid thumbnail.
      final data = await _viewerBytes(index);
      if (!mounted) return;
      final size = MediaQuery.sizeOf(context);
      final image = await _decoder.decode(
        data.bytes,
        path: path,
        viewportLongestEdge: math.max(size.width, size.height).round(),
        devicePixelRatio: MediaQuery.devicePixelRatioOf(context),
      );
      if (!mounted) {
        image.dispose();
        return;
      }
      setState(() {
        _errors.remove(path);
        _decoded[path] = image;
      });
      _enforcePixelBudget(_current);
    } on ImageDecodeException catch (e) {
      // Report it. Swallowing this is what leaves the viewer stuck on the
      // placeholder and looking blurry.
      if (mounted) {
        setState(() => _recordError(path, _decodeMessage(path, e)));
      }
    } catch (e) {
      if (mounted) {
        setState(() => _recordError(path, _friendly(e)));
      }
    } finally {
      _inFlight.remove(path);
    }
  }

  /// Keeps error state to the active decode window. A library with thousands
  /// of unreadable files must not grow an unbounded path->message map.
  String _recordError(String path, String message) {
    _evictStaleErrors(_current);
    _errors[path] = message;
    return message;
  }

  void _evictStaleErrors(int index) {
    final keep = <String>{
      for (var i = index - _decodeWindow; i <= index + _decodeWindow; i++)
        if (i >= 0 && i < _photos.length) _pathAt(i),
    };
    _errors.removeWhere((path, _) => !keep.contains(path));
  }

  String _decodeMessage(String path, ImageDecodeException e) {
    return 'This image could not be decoded on this device. '
        'It may use a format or size this platform cannot render.';
  }

  /// Drops frames outside the `current Â± _decodeWindow` range.
  void _evictOutsideWindow(int index) {
    final keep = <String>{
      for (var i = index - _decodeWindow; i <= index + _decodeWindow; i++)
        if (i >= 0 && i < _photos.length) _pathAt(i),
    };
    final stale = _decoded.keys.where((p) => !keep.contains(p)).toList();
    for (final path in stale) {
      _decoded.remove(path)?.dispose();
    }
    final errorCount = _errors.length;
    _errors.removeWhere((path, _) => !keep.contains(path));
    if (stale.isNotEmpty || _errors.length != errorCount) {
      if (mounted) setState(() {});
    }
  }

  /// Keeps decoded RGBA frames within [ImageDecodePolicy.decodedFramePixelBudget]
  /// by releasing the neighbour furthest from the visible page.
  void _enforcePixelBudget(int index) {
    final currentPath = _pathAt(index);
    var held = _decoded.values.fold<int>(
      0,
      (sum, image) => sum + image.width * image.height,
    );
    if (held <= ImageDecodePolicy.decodedFramePixelBudget) return;

    final candidates = _decoded.keys.where((p) => p != currentPath).toList()
      ..sort(
          (a, b) => _distanceFrom(b, index).compareTo(_distanceFrom(a, index)));
    for (final path in candidates) {
      if (held <= ImageDecodePolicy.decodedFramePixelBudget) break;
      final image = _decoded.remove(path);
      if (image != null) {
        held -= image.width * image.height;
        image.dispose();
      }
    }
    if (mounted) setState(() {});
  }

  int _distanceFrom(String path, int index) {
    final at = _photos.indexWhere((p) => (p['path'] ?? '').toString() == path);
    return at < 0 ? 1 << 30 : (at - index).abs();
  }

  void _retry(int index) {
    final path = _pathAt(index);
    // Drop the cached bytes too: re-decoding what we already hold would fail
    // exactly the same way, so a Retry that only reset the error flag would be
    // a button that can never succeed.
    widget.images
      ..forget(_previewKey(index))
      ..forget(_originalKey(index));
    setState(() {
      _errors.remove(path);
      _decoded.remove(path)?.dispose();
    });
    _ensureDecoded(index);
  }

  String _friendly(Object e) {
    if (e is ApiException) {
      if (e.status == 404) return 'This photo is no longer on the server.';
      if (e.status == 401) return 'Your session expired. Sign in again.';
      return e.message;
    }
    if (e is SaveException) return e.message;
    return 'The photo could not be loaded. Check your connection.';
  }

  void _onPageChanged(int index) {
    setState(() {
      _current = index;
      _zoomed = false;
      if (_pendingPage == index) _pendingPage = null;
    });
    _zoomHintTimer?.cancel();
    _zoomHintVisible = false;
    _zoomLevel.value = 1;
    _showChrome();
    _prefetchAround(index);
  }

  /// Browsing is programmatic only: raw pointer events decide when a swipe is
  /// a single finger page change, so a pinch can never be stolen mid-gesture.
  void _changePage(int index) {
    if (index < 0 || index >= _photos.length) return;
    final live = _pendingPage ?? _controller.page ?? _current.toDouble();
    if ((live - index).abs() < 0.01) return;
    if (AppMotion.reducedMotion(context)) {
      _pendingPage = null;
      _controller.jumpToPage(index);
      return;
    }
    _pendingPage = index;
    _controller.animateToPage(
      index,
      duration: AppMotion.resolve(context, AppMotion.normal),
      curve: AppMotion.standard,
    );
  }

  /// Steps from the in-flight destination so two quick swipes accumulate even
  /// while the first page animation is still running.
  void _stepPage(int delta) {
    final base =
        _pendingPage ?? (_controller.page ?? _current.toDouble()).round();
    _changePage(base + delta);
  }

  /// Keeps the transient zoom chip in sync with the active page only.
  void _onZoomChanged(int index, bool zoomed, double level) {
    if (index != _current) return;
    setState(() {
      _zoomed = zoomed;
      if (!zoomed) _chromeVisible = true;
      _zoomHintVisible = true;
    });
    _zoomLevel.value = level;
    _zoomHintTimer?.cancel();
    _zoomHintTimer = Timer(AppMotion.slow + AppMotion.normal, () {
      if (!mounted) return;
      setState(() => _zoomHintVisible = false);
    });
  }

  void _toggleChrome() {
    setState(() => _chromeVisible = !_chromeVisible);
    if (_chromeVisible) _scheduleChromeHide();
  }

  void _showChrome() {
    if (!mounted) return;
    setState(() => _chromeVisible = true);
    _scheduleChromeHide();
  }

  void _scheduleChromeHide() {
    _chromeHideTimer?.cancel();
    _chromeHideTimer = Timer(const Duration(seconds: 4), () {
      if (!mounted || _zoomed) return;
      setState(() => _chromeVisible = false);
    });
  }

  void _toggleZoom() {
    _zoomSignal.value++;
    _showChrome();
  }

  Future<void> _downloadCurrent() async {
    final p = _photos[_current];
    final name = p['name'] as String? ?? _pathAt(_current).split('/').last;
    try {
      final result = await _downloads.saveAs(
        remotePath: _pathAt(_current),
        fileName: name,
      );
      if (!mounted) return;
      if (result == null) {
        _toast('Download cancelled');
      } else {
        _toast('Saved to ${result.location}');
      }
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  void _shareCurrent() {
    final p = _photos[_current];
    showNexaFormSheet<void>(
      context,
      builder: (_) => FileShareSheet(
        api: widget.api,
        files: [FileEntry.fromJson(Map<String, dynamic>.from(p))],
      ),
    );
  }

  Future<void> _deleteCurrent() async {
    final index = _current;
    final name =
        _photos[index]['name']?.toString() ?? _pathAt(index).split('/').last;
    final confirmed = await showNexaConfirmation(
      context: context,
      title: 'Move to Trash',
      message: 'Move "$name" to trash?',
      confirmText: 'Trash',
      icon: Icons.delete_outline_rounded,
    );
    if (confirmed != true) return;
    try {
      await widget.api.batch(action: 'delete', paths: [_pathAt(index)]);
    } catch (e) {
      if (mounted) _toast(e.toString());
      return;
    }
    final removed = _pathAt(index);
    widget.images.forgetPath(removed);
    _warming.remove(removed);
    _inFlight.remove(removed);
    widget.onDeleted?.call(removed);
    if (!mounted) return;
    if (_photos.length == 1) {
      Navigator.of(context).pop();
      return;
    }
    _decoded.remove(removed)?.dispose();
    setState(() {
      _photos.removeAt(index);
      _errors.remove(removed);
      _current = index.clamp(0, _photos.length - 1);
      _pendingPage = null;
    });
    _toast('Moved to Trash');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_controller.hasClients) _controller.jumpToPage(_current);
    });
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Map<String, dynamic> get _currentEntry => _photos[_current];

  /// Google Photos shows time and place above the image, not a filename. This
  /// library has no location field, so the server's modified time is the
  /// glanceable metadata and the full name stays in the details sheet.
  String _dateLabel(BuildContext context) {
    final modified = DateTime.tryParse(
      _currentEntry['modified_at']?.toString() ?? '',
    );
    if (modified == null) return 'Photo';
    final local = modified.toLocal();
    const months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(local),
      alwaysUse24HourFormat: true,
    );
    return '${local.day} ${months[local.month - 1]} ${local.year} · $time';
  }

  /// Swipe-up details mirror Google Photos: a compact identification header
  /// with the real thumbnail, then metadata rows in one grouped surface. The
  /// photo itself stays unobstructed behind the sheet.
  Future<void> _showDetails() async {
    // Snapshot the entry: the page can change while the sheet is open.
    final entry = Map<String, dynamic>.from(_currentEntry);
    final path = _pathAt(_current);
    final position = '${_current + 1} of ${_photos.length}';
    final modified = DateTime.tryParse(entry['modified_at']?.toString() ?? '');
    final image = _decoded[path];
    final thumbnail = widget.thumbnailLookup?.call(path);
    final name = path.split('/').last;
    final dot = name.lastIndexOf('.');
    final extension = dot > 0 && dot < name.length - 1
        ? name.substring(dot + 1).toUpperCase()
        : null;
    final folderSegments = path.split('/')..removeLast();
    final folder = folderSegments.where((s) => s.isNotEmpty).join('/');

    final rows = <(String, String)>[
      if (modified != null)
        ('Modified', Format.shortDateTime(modified.toLocal())),
      if (entry['size'] != null) ('Size', Format.bytes(entry['size'])),
      if (image != null) ('Dimensions', '${image.width} × ${image.height} px'),
      if (extension != null) ('Format', extension),
      ('Position', position),
      if (folder.isNotEmpty) ('Folder', folder),
    ];

    await showNexaSheet<void>(
      context,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NexaSheetHeader(
              title: 'Details',
              subtitle: position,
              onClose: () => Navigator.pop(sheetContext),
            ),
            const SizedBox(height: AppDimens.space12),
            Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(AppShape.control),
                  child: SizedBox(
                    width: 64,
                    height: 64,
                    child: ColoredBox(
                      color: Theme.of(sheetContext)
                          .colorScheme
                          .surfaceContainerLow,
                      child: thumbnail != null
                          ? Image.memory(
                              thumbnail,
                              fit: BoxFit.cover,
                              cacheWidth: 192,
                              excludeFromSemantics: true,
                            )
                          : Icon(
                              Icons.image_outlined,
                              color: Theme.of(sheetContext)
                                  .colorScheme
                                  .onSurfaceVariant,
                            ),
                    ),
                  ),
                ),
                const SizedBox(width: AppDimens.space12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        name,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.expressiveRow.copyWith(
                          color: Theme.of(sheetContext).colorScheme.onSurface,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        [
                          if (extension != null) extension,
                          if (entry['size'] != null)
                            Format.bytes(entry['size']),
                        ].join(' · '),
                        style: AppTextStyle.caption.copyWith(
                          color: Theme.of(sheetContext)
                              .colorScheme
                              .onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: AppDimens.space16),
            NexaSurface(
              level: NexaSurfaceLevel.grouped,
              radius: AppShape.group,
              padding: const EdgeInsets.all(3),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  for (var i = 0; i < rows.length; i++) ...[
                    if (i > 0) const SizedBox(height: 3),
                    ClipRRect(
                      borderRadius: AppShape.groupedRowRadius(
                        outerRadius: AppShape.group,
                        padding: const EdgeInsets.all(3),
                        isFirst: i == 0,
                        isLast: i == rows.length - 1,
                      ),
                      child: ColoredBox(
                        color: Theme.of(sheetContext)
                            .colorScheme
                            .surfaceContainerLow,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppDimens.space16,
                          ),
                          child: _DetailRow(
                            label: rows[i].$1,
                            value: rows[i].$2,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _showActions() {
    showNexaSheet<void>(
      context,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NexaSheetHeader(
              title: _pathAt(_current).split('/').last,
              subtitle: '${_current + 1} of ${_photos.length}',
            ),
            const SizedBox(height: AppDimens.space8),
            NexaSheetActionGroup(
              children: [
                NexaSheetAction(
                  icon: Icons.info_outline_rounded,
                  title: 'Details',
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _showDetails();
                  },
                ),
                NexaSheetAction(
                  icon:
                      _zoomed ? Icons.zoom_out_rounded : Icons.zoom_in_rounded,
                  title: _zoomed ? 'Zoom out' : 'Zoom in',
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _toggleZoom();
                  },
                ),
                if (_photos.length > 1)
                  NexaSheetAction(
                    icon: _filmstripVisible
                        ? Icons.view_stream_outlined
                        : Icons.view_module_outlined,
                    title:
                        _filmstripVisible ? 'Hide filmstrip' : 'Show filmstrip',
                    onTap: () {
                      Navigator.pop(sheetContext);
                      setState(() => _filmstripVisible = !_filmstripVisible);
                      _showChrome();
                    },
                  ),
                NexaSheetAction(
                  icon: Icons.download_outlined,
                  title: 'Save to device',
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _downloadCurrent();
                  },
                ),
                NexaSheetAction(
                  icon: Icons.share_outlined,
                  title: 'Share',
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _shareCurrent();
                  },
                ),
                NexaSheetAction(
                  icon: Icons.delete_outline_rounded,
                  title: 'Move to Trash',
                  destructive: true,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _deleteCurrent();
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // There is deliberately no Hero shuttle here. The grid cell is cover-cropped
  // while the viewer photo is fitted; a shared-element flight has to land in
  // the full viewport and would stretch the thumbnail before swapping in the
  // correctly sized photo. The route transition owns the entrance instead.

  @override
  Widget build(BuildContext context) {
    final compact =
        MediaQuery.sizeOf(context).width < AppDimens.breakpointCompactMax;
    final canDismiss = compact && !_zoomed && !_filmstripVisible;
    final topInset = MediaQuery.paddingOf(context).top;
    final bottomInset = MediaQuery.paddingOf(context).bottom;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: AppColors.canvasDark,
        body: Stack(
          children: [
            Positioned.fill(
              child: _SwipeDismissLayer(
                canDismiss: canDismiss,
                canShowDetails: !_zoomed && !_filmstripVisible,
                canPage: !_zoomed && !_filmstripVisible,
                onDismiss: () {
                  if (mounted) Navigator.of(context).maybePop();
                },
                onDetails: _showDetails,
                onPageDelta: _stepPage,
                child: PageView.builder(
                  controller: _controller,
                  // Browsing is owned by the raw-pointer layer above. This keeps
                  // scroll recognizers out of every pinch, including the first
                  // moments when only one finger has landed.
                  physics: const NeverScrollableScrollPhysics(),
                  onPageChanged: _onPageChanged,
                  itemCount: _photos.length,
                  itemBuilder: (context, i) {
                    final path = _pathAt(i);
                    final error = _errors[path];
                    final image = _decoded[path];
                    final Widget imageLayer;
                    if (error != null) {
                      imageLayer = _ViewerError(
                        key: ValueKey('error:$path'),
                        message: error,
                        onRetry: () => _retry(i),
                      );
                    } else if (image == null) {
                      imageLayer = _LoadingPage(
                        key: ValueKey('loading:$path'),
                        thumbnail: widget.thumbnailLookup?.call(path),
                      );
                    } else {
                      imageLayer = _ZoomablePhoto(
                        key: ValueKey('original:$path'),
                        image: image,
                        active: i == _current,
                        zoomSignal: _zoomSignal,
                        onTap: _toggleChrome,
                        onZoomedChanged: (zoomed) =>
                            _onZoomChanged(i, zoomed, _zoomLevel.value),
                        onScaleChanged: (level) {
                          if (i == _current) _zoomLevel.value = level;
                        },
                      );
                    }
                    // No Hero: the grid cell is cover-cropped while this page is
                    // fitted. Sharing them would stretch the thumbnail to the
                    // full viewport, then rescale it when the photo decodes.
                    return KeyedSubtree(
                      key: ValueKey('photoPage:$path'),
                      child: imageLayer,
                    );
                  },
                ),
              ),
            ),
            // Top contrast scrim behind the edge-aligned toolbar.
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              height: topInset + _kViewerToolbarHeight + AppDimens.space28,
              child: const IgnorePointer(
                child: _ViewerScrim(edge: AxisDirection.down),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: SafeArea(
                bottom: false,
                child: IgnorePointer(
                  ignoring: !_chromeVisible,
                  child: AnimatedOpacity(
                    opacity: _chromeVisible ? 1 : 0,
                    duration: AppMotion.resolve(context, AppMotion.fast),
                    curve: AppMotion.standard,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(
                        AppDimens.space8,
                        AppDimens.space4,
                        AppDimens.space8,
                        AppDimens.space4,
                      ),
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 720),
                          child: SizedBox(
                            height: AppDimens.touchTarget,
                            child: Row(
                              children: [
                                _ChromeIcon(
                                  icon: Icons.arrow_back_rounded,
                                  tooltip: MaterialLocalizations.of(context)
                                      .backButtonTooltip,
                                  onTap: () => Navigator.of(context).maybePop(),
                                ),
                                const SizedBox(width: AppDimens.space4),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Text(
                                        _dateLabel(context),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            AppTextStyle.expressiveRow.copyWith(
                                          fontSize: compact ? 14 : 15.5,
                                          color: AppColors.inkDark,
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Semantics(
                                        label:
                                            'Photo ${_current + 1} of ${_photos.length}',
                                        child: ExcludeSemantics(
                                          child: Text(
                                            '${_current + 1} / ${_photos.length}',
                                            maxLines: 1,
                                            style:
                                                AppTextStyle.caption.copyWith(
                                              color: AppColors.inkMutedDark,
                                              fontFeatures: const [
                                                FontFeature.tabularFigures(),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: AppDimens.space4),
                                _ChromeIcon(
                                  icon: Icons.more_vert_rounded,
                                  tooltip: 'Photo options',
                                  onTap: _showActions,
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              left: 0,
              right: 0,
              top: topInset + _kViewerToolbarHeight + AppDimens.space8,
              child: _ZoomIndicator(
                visible: _zoomHintVisible,
                zoomLevel: _zoomLevel,
              ),
            ),
            // Bottom contrast scrim behind the filmstrip and action row.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: bottomInset + _kViewerBottomBarHeight + AppDimens.space24,
              child: const IgnorePointer(
                child: _ViewerScrim(edge: AxisDirection.up),
              ),
            ),
            if (_photos.length > 1 && _filmstripVisible)
              _Filmstrip(
                visible: _chromeVisible && !_zoomed,
                count: _photos.length,
                current: _current,
                pathFor: _pathAt,
                thumbnailFor: widget.thumbnailLookup,
                onJump: (index) {
                  _changePage(index);
                  _showChrome();
                },
              ),
            _BottomBar(
              visible: _chromeVisible,
              onDownload: _downloadCurrent,
              onShare: _shareCurrent,
              onDetails: _showDetails,
              onDelete: _deleteCurrent,
            ),
          ],
        ),
      ),
    );
  }
}

/// Height of the edge-aligned bottom action row. The filmstrip sits directly
/// above it, and both share the bottom safe-area inset.
const double _kViewerBottomBarHeight = 60;

/// Height of the edge-aligned top toolbar row (without the status-bar inset).
const double _kViewerToolbarHeight = 56;

/// Restrained gradient scrim for the edge-aligned chrome. It keeps light
/// controls legible over bright photos without putting a card around them.
class _ViewerScrim extends StatelessWidget {
  final AxisDirection edge;

  const _ViewerScrim({required this.edge});

  @override
  Widget build(BuildContext context) {
    final down = edge == AxisDirection.down;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: down ? Alignment.topCenter : Alignment.bottomCenter,
          end: down ? Alignment.bottomCenter : Alignment.topCenter,
          colors: [
            AppColors.canvasDark.withValues(alpha: 0.78),
            AppColors.canvasDark.withValues(alpha: 0.34),
            AppColors.canvasDark.withValues(alpha: 0),
          ],
          stops: const [0, 0.55, 1],
        ),
      ),
    );
  }
}

/// Placeholder shown while the viewer preview downloads.
///
/// The grid thumbnail, when available, is drawn strongly blurred and dimmed
/// behind the spinner. It is deliberately `contain`-fitted inside the viewport:
/// a `cover`-fit full-screen preview made a 3:4 photo look full-screen for a
/// frame before the decoded image snapped back to its real proportions.
class _LoadingPage extends StatelessWidget {
  final Uint8List? thumbnail;
  const _LoadingPage({super.key, this.thumbnail});

  @override
  Widget build(BuildContext context) {
    final preview = thumbnail;
    return Stack(
      fit: StackFit.expand,
      children: [
        if (preview != null)
          Center(
            child: ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: Opacity(
                opacity: 0.42,
                child: FittedBox(
                  fit: BoxFit.contain,
                  child: Image.memory(
                    preview,
                    filterQuality: FilterQuality.medium,
                    gaplessPlayback: true,
                    cacheWidth: 1024,
                    excludeFromSemantics: true,
                  ),
                ),
              ),
            ),
          ),
        ColoredBox(
          color: AppColors.canvasDark.withValues(alpha: 0.72),
        ),
        Semantics(
          label: 'Loading photo',
          child: Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                color: AppColors.limeDark,
                backgroundColor: AppColors.inkDark.withValues(alpha: 0.16),
                strokeWidth: 2.6,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Graceful failure with a clear cause and a retry affordance, drawn directly
/// on the immersive media canvas so it matches the viewer instead of importing
/// a decorative empty-state illustration.
class _ViewerError extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _ViewerError({
    super.key,
    required this.message,
    required this.onRetry,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(AppDimens.pageMargin),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  color: AppColors.inkDark.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(
                  Icons.broken_image_outlined,
                  size: AppDimens.iconLarge,
                  color: AppColors.inkMutedDark,
                ),
              ),
              const SizedBox(height: AppDimens.space16),
              Text(
                'Can\u2019t open this photo',
                textAlign: TextAlign.center,
                style: AppTextStyle.title3.copyWith(
                  color: AppColors.inkDark,
                ),
              ),
              const SizedBox(height: AppDimens.space6),
              Text(
                message,
                textAlign: TextAlign.center,
                style: AppTextStyle.bodyMedium.copyWith(
                  color: AppColors.inkMutedDark,
                ),
              ),
              const SizedBox(height: AppDimens.space20),
              FilledButton.icon(
                onPressed: onRetry,
                style: FilledButton.styleFrom(
                  backgroundColor: AppColors.primaryDark,
                  foregroundColor: AppColors.onPrimaryDark,
                  minimumSize: const Size(0, AppDimens.touchTarget),
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.space20,
                  ),
                  textStyle: AppTextStyle.button,
                ),
                icon: const Icon(
                  Icons.refresh_rounded,
                  size: AppDimens.iconSmall,
                ),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Transient zoom feedback. It is deliberately not a control surface or a
/// floating pill: it only reports the multiplier and fades away with the
/// chrome's timing, using a small translucent label that cannot obstruct the
/// photo for long.
class _ZoomIndicator extends StatelessWidget {
  final bool visible;
  final ValueNotifier<double> zoomLevel;

  const _ZoomIndicator({
    required this.visible,
    required this.zoomLevel,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      ignoring: true,
      child: Center(
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: AppMotion.resolve(context, AppMotion.fast),
          curve: AppMotion.curveFor(context, AppMotion.fade),
          child: ValueListenableBuilder<double>(
            valueListenable: zoomLevel,
            builder: (context, level, _) {
              final label = '${level.toStringAsFixed(1)}×';
              return Semantics(
                label: 'Zoom $label',
                container: true,
                child: ExcludeSemantics(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: AppColors.canvasDark.withValues(alpha: 0.52),
                      borderRadius: BorderRadius.circular(AppShape.small),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.space10,
                        vertical: AppDimens.space4,
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(
                            Icons.zoom_in_rounded,
                            size: 16,
                            color: AppColors.inkMutedDark,
                          ),
                          const SizedBox(width: AppDimens.space4),
                          Text(
                            label,
                            style: AppTextStyle.caption.copyWith(
                              color: AppColors.inkDark,
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

/// Owns the mobile swipe gestures around the page view.
///
/// The `PageView` itself is never scrollable: raw pointer events decide whether
/// a gesture is a single-finger page swipe or a two-finger photo zoom. This is
/// deliberate — a real pinch often lands its second finger after the first has
/// already moved far enough for a scroll recognizer to claim the arena, which
/// made zoom feel intermittent. `Listener` does not compete for that arena, so
/// `InteractiveViewer` always receives pinch/scale events.
class _SwipeDismissLayer extends StatefulWidget {
  final bool canDismiss;
  final bool canShowDetails;
  final bool canPage;
  final VoidCallback onDismiss;
  final VoidCallback onDetails;
  final ValueChanged<int> onPageDelta;
  final Widget child;

  const _SwipeDismissLayer({
    required this.canDismiss,
    required this.canShowDetails,
    required this.canPage,
    required this.onDismiss,
    required this.onDetails,
    required this.onPageDelta,
    required this.child,
  });

  @override
  State<_SwipeDismissLayer> createState() => _SwipeDismissLayerState();
}

class _SwipeDismissLayerState extends State<_SwipeDismissLayer>
    with TickerProviderStateMixin {
  double _drag = 0;
  double _settleFrom = 0;
  AnimationController? _settle;

  /// Raw pointer IDs seen by [Listener]. A second finger means the user is
  /// pinching the photo, so page swipes and vertical dismissal yield to the
  /// viewer's scale recognizer until every finger is lifted.
  final Set<int> _activePointers = <int>{};
  bool _pinchSuspended = false;

  /// Single-pointer horizontal tracking. This lives on [Listener] instead of a
  /// [GestureDetector] so it can never win a gesture arena from a pinch.
  int? _swipePointer;
  Offset _swipeStart = Offset.zero;
  Offset _swipeLast = Offset.zero;
  Duration _swipeLastTime = Duration.zero;
  Axis? _swipeAxis;
  double _swipeDx = 0;
  double _swipeVelocity = 0;

  /// Once horizontal paging owns a gesture, vertical drag/dismiss must not
  /// interpret the same downward drift as a swipe-up or dismissal. Latched
  /// until the next pointer down so the vertical recognizer's late `onEnd`
  /// cannot pop the viewer after the page has already changed.
  bool _pageSwipeClaimed = false;

  /// Animates the finger-following page offset back to zero while `PageView`
  /// performs its own page animation, so there is no visible snap-back.
  AnimationController? _swipeSettle;
  CurvedAnimation? _swipeSettleCurve;
  double _swipeSettleFrom = 0;

  @override
  void didUpdateWidget(covariant _SwipeDismissLayer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_drag != 0 && !widget.canDismiss) {
      _resetDismissDrag(notify: false);
    }
    if (_swipeDx != 0 && !widget.canPage) {
      _resetSwipe(notify: false);
    }
  }

  @override
  void dispose() {
    _stopSwipeSettle();
    _settle?.dispose();
    super.dispose();
  }

  void _stopSwipeSettle() {
    _swipeSettleCurve?.dispose();
    _swipeSettleCurve = null;
    _swipeSettle?.stop();
    _swipeSettle?.dispose();
    _swipeSettle = null;
  }

  /// Cancels any visual offset from a dismissal drag without playing a settle
  /// animation. A pinch is a different gesture and must not inherit that
  /// motion.
  void _resetDismissDrag({bool notify = true}) {
    _settle?.stop();
    _settle?.dispose();
    _settle = null;
    if (_drag == 0) return;
    _drag = 0;
    if (notify && mounted) setState(() {});
  }

  void _clearSwipeTracking() {
    _swipePointer = null;
    _swipeAxis = null;
    _swipeVelocity = 0;
  }

  void _resetSwipe({bool notify = true}) {
    final hadOffset = _swipeDx != 0 || _swipeSettle != null;
    _stopSwipeSettle();
    _clearSwipeTracking();
    _swipeDx = 0;
    if (hadOffset && notify && mounted) setState(() {});
  }

  /// Eases the finger-following offset out over the same interval as the page
  /// animation. Keeping the offset during that animation is what removes the
  /// jump back to the old page before paging begins.
  void _settleSwipeOffset() {
    final from = _swipeDx;
    if (from == 0) return;
    if (AppMotion.reducedMotion(context)) {
      _swipeDx = 0;
      if (mounted) setState(() {});
      return;
    }
    _stopSwipeSettle();
    _swipeSettleFrom = from;
    _swipeSettle = AnimationController(
      vsync: this,
      duration: AppMotion.resolve(context, AppMotion.normal),
    );
    _swipeSettleCurve = CurvedAnimation(
      parent: _swipeSettle!,
      curve: AppMotion.standard,
    );
    _swipeSettle!.addListener(() {
      if (!mounted) return;
      setState(() {
        _swipeDx = _swipeSettleFrom * (1 - _swipeSettleCurve!.value);
      });
    });
    _swipeSettle!.addStatusListener((status) {
      if (status.isCompleted || status.isDismissed) {
        _swipeDx = 0;
        _swipeSettleCurve?.dispose();
        _swipeSettleCurve = null;
        _swipeSettle?.dispose();
        _swipeSettle = null;
      }
    });
    _swipeSettle!.forward(from: 0);
  }

  void _onPointerDown(PointerDownEvent event) {
    final starting = _activePointers.isEmpty;
    final wasSuspended = _pinchSuspended;
    _activePointers.add(event.pointer);
    if (starting) {
      // A fresh gesture must not inherit dismissal offset, swipe offset or the
      // horizontal claim that suppressed vertical drag on the previous one.
      _resetDismissDrag(notify: false);
      _resetSwipe(notify: false);
      _pageSwipeClaimed = false;
    }
    if (_activePointers.length > 1) {
      _resetDismissDrag(notify: false);
      _resetSwipe(notify: false);
      _pinchSuspended = true;
    } else {
      _swipePointer = event.pointer;
      _swipeStart = event.position;
      _swipeLast = event.position;
      _swipeLastTime = event.timeStamp;
    }
    if ((starting || wasSuspended != _pinchSuspended) && mounted) {
      setState(() {});
    }
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_swipePointer != event.pointer) return;
    if (!widget.canPage || _pinchSuspended || _activePointers.length != 1) {
      _resetSwipe();
      return;
    }

    final dx = event.position.dx - _swipeStart.dx;
    final dy = event.position.dy - _swipeStart.dy;
    final slop = AppMotion.pressTouchSlop;
    _swipeAxis ??= dx.abs() > slop && dx.abs() > dy.abs()
        ? Axis.horizontal
        : dy.abs() > slop
            ? Axis.vertical
            : null;
    if (_swipeAxis != Axis.horizontal) {
      _swipeLast = event.position;
      _swipeLastTime = event.timeStamp;
      return;
    }

    // Horizontal paging now owns this gesture. Drop any vertical drag the
    // parallel recognizer accumulated from the same downward drift and keep
    // vertical callbacks disabled until the next pointer down.
    final claimedNow = !_pageSwipeClaimed;
    if (claimedNow) {
      _settle?.stop();
      _settle?.dispose();
      _settle = null;
      _drag = 0;
      _pageSwipeClaimed = true;
    }

    final elapsed = (event.timeStamp - _swipeLastTime).inMilliseconds;
    if (elapsed > 0) {
      _swipeVelocity = (event.position.dx - _swipeLast.dx) * 1000 / elapsed;
    }
    _swipeLast = event.position;
    _swipeLastTime = event.timeStamp;

    final width = MediaQuery.sizeOf(context).width;
    final next = dx.clamp(-width * 0.6, width * 0.6);
    if ((claimedNow || (next - _swipeDx).abs() > 0.5) && mounted) {
      setState(() => _swipeDx = next);
    }
  }

  void _onPointerUpOrCancel(PointerEvent event) {
    final wasSwipe = _swipePointer == event.pointer;
    final wasUp = event is PointerUpEvent;
    _activePointers.remove(event.pointer);
    if (wasSwipe) _finishSwipe(wasUp: wasUp);
    if (_activePointers.isEmpty && _pinchSuspended) {
      _pinchSuspended = false;
      if (mounted) setState(() {});
    }
  }

  void _finishSwipe({required bool wasUp}) {
    final axis = _swipeAxis;
    final dx = _swipeDx;
    final velocity = _swipeVelocity;
    final tracked = _swipePointer != null;
    _clearSwipeTracking();

    if (!tracked || !wasUp || !widget.canPage || axis != Axis.horizontal) {
      // Cancels and pinch suspensions must never leave the content translated.
      _resetSwipe();
      return;
    }

    final width = MediaQuery.sizeOf(context).width;
    final threshold = width * 0.16;
    final delta = dx <= -threshold || (velocity < -600 && dx < -20)
        ? 1
        : dx >= threshold || (velocity > 600 && dx > 20)
            ? -1
            : 0;

    if (delta == 0) {
      // Below the threshold, ease back to rest instead of snapping.
      _settleSwipeOffset();
      return;
    }

    // The horizontal claim stays latched until the next pointer down, so a
    // late vertical-drag-end from the same diagonal swipe cannot dismiss.
    _resetDismissDrag(notify: false);
    _settleSwipeOffset();
    widget.onPageDelta(delta);
  }

  void _settleBack() {
    if (_drag <= 0) return;
    if (AppMotion.reducedMotion(context)) {
      _settle?.stop();
      setState(() => _drag = 0);
      return;
    }
    _settleFrom = _drag;
    _settle?.dispose();
    _settle = AnimationController(vsync: this, duration: AppMotion.normal);
    _settle!.addListener(() {
      if (!mounted) return;
      setState(() => _drag = _settleFrom * (1 - _settle!.value));
    });
    _settle!.addStatusListener((status) {
      if (status.isCompleted || status.isDismissed) {
        _settle?.dispose();
        _settle = null;
      }
    });
    _settle!.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    final height = MediaQuery.sizeOf(context).height;
    final maxDrag = height * 0.65;
    // Two fingers belong to InteractiveViewer's pinch recognizer. Removing the
    // vertical recognizers avoids an arena race at fit scale, where the photo
    // is not yet zoomed enough for panning to win on its own.
    final gesturesEnabled =
        (widget.canDismiss || widget.canShowDetails) && !_pinchSuspended;

    // Keep this wrapper in the tree at all times. Conditionally inserting or
    // removing it makes Flutter replace the PageView element, which recreates
    // its PagePosition at the initial page and silently undoes a swipe.
    final reduce = AppMotion.reducedMotion(context);
    final progress = (_drag / height).clamp(0.0, 1.0);
    final content = Opacity(
      opacity: reduce ? 1.0 : (1 - progress * 0.5).clamp(0.35, 1.0),
      child: Transform.translate(
        offset: reduce ? Offset.zero : Offset(_swipeDx, _drag),
        child: widget.child,
      ),
    );

    return Listener(
      onPointerDown: _onPointerDown,
      onPointerMove: _onPointerMove,
      onPointerUp: _onPointerUpOrCancel,
      onPointerCancel: _onPointerUpOrCancel,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragStart: gesturesEnabled
            ? (_) {
                if (_pageSwipeClaimed) return;
                _settle?.stop();
                if (_drag != 0) setState(() => _drag = 0);
              }
            : null,
        onVerticalDragUpdate: gesturesEnabled && widget.canDismiss
            ? (details) {
                if (_pageSwipeClaimed) return;
                if (details.delta.dy <= 0 && _drag <= 0) return;
                setState(() {
                  _drag = (_drag + details.delta.dy).clamp(0.0, maxDrag);
                });
              }
            : null,
        onVerticalDragEnd: gesturesEnabled
            ? (details) {
                if (_pageSwipeClaimed) return;
                final velocity = details.primaryVelocity ?? 0;
                if (widget.canDismiss && _drag > 0) {
                  if (_drag > height * 0.16 || (velocity > 650 && _drag > 20)) {
                    setState(() => _drag = 0);
                    widget.onDismiss();
                  } else {
                    _settleBack();
                  }
                  return;
                }
                // Google Photos reveals metadata with an upward swipe.
                if (widget.canShowDetails && velocity < -500) {
                  widget.onDetails();
                }
              }
            : null,
        onVerticalDragCancel: gesturesEnabled
            ? () {
                if (_pageSwipeClaimed) return;
                _settleBack();
              }
            : null,
        child: content,
      ),
    );
  }
}

/// Horizontal filmstrip over the whole current set. Every photo is reachable
/// by scrolling, the active frame stays centred with an animated scroll, and
/// the selected frame carries the primary outline while the rest recede.
class _Filmstrip extends StatefulWidget {
  final bool visible;
  final int count;
  final int current;
  final String Function(int index) pathFor;
  final Uint8List? Function(String path)? thumbnailFor;
  final ValueChanged<int> onJump;

  const _Filmstrip({
    required this.visible,
    required this.count,
    required this.current,
    required this.pathFor,
    required this.thumbnailFor,
    required this.onJump,
  });

  @override
  State<_Filmstrip> createState() => _FilmstripState();
}

class _FilmstripState extends State<_Filmstrip> {
  late final ScrollController _controller = ScrollController(
    initialScrollOffset: _offsetFor(widget.current),
  );
  late final List<GlobalKey> _keys =
      List<GlobalKey>.generate(widget.count, (_) => GlobalKey());

  static const double _itemExtent = 56;
  static const double _gap = 8;

  double _offsetFor(int index) =>
      math.max(0, index * (_itemExtent + _gap) - 120);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _reveal();
    });
  }

  @override
  void didUpdateWidget(covariant _Filmstrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.current != widget.current) _reveal();
  }

  void _reveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final context = _keys[widget.current].currentContext;
      if (context == null) return;
      Scrollable.ensureVisible(
        context,
        alignment: 0.5,
        duration: AppMotion.resolve(context, AppMotion.normal),
        curve: AppMotion.curveFor(context, AppMotion.standard),
      );
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final duration = AppMotion.resolve(context, AppMotion.fast);
    final thumbCacheWidth =
        (_itemExtent * MediaQuery.devicePixelRatioOf(context)).round();

    return Positioned(
      left: 0,
      right: 0,
      bottom: MediaQuery.paddingOf(context).bottom +
          _kViewerBottomBarHeight +
          AppDimens.space12,
      child: IgnorePointer(
        ignoring: !widget.visible,
        child: AnimatedOpacity(
          opacity: widget.visible ? 1 : 0,
          duration: duration,
          curve: AppMotion.standard,
          // An edge-aligned translucent band provides contrast for the
          // thumbnails without enclosing them in a floating capsule.
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: AppColors.canvasDark.withValues(alpha: 0.62),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(
                vertical: AppDimens.space8,
              ),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: SizedBox(
                    height: _itemExtent,
                    child: ListView.separated(
                      controller: _controller,
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(
                        horizontal: AppDimens.space12,
                      ),
                      itemCount: widget.count,
                      separatorBuilder: (_, __) => const SizedBox(width: _gap),
                      itemBuilder: (context, index) {
                        final bytes =
                            widget.thumbnailFor?.call(widget.pathFor(index));
                        final selected = index == widget.current;
                        return Semantics(
                          button: true,
                          selected: selected,
                          label: 'Photo ${index + 1} of ${widget.count}',
                          child: SizedBox(
                            key: _keys[index],
                            width: _itemExtent,
                            height: _itemExtent,
                            child: AnimatedOpacity(
                              opacity: selected ? 1 : 0.72,
                              duration: duration,
                              child: Material(
                                color: AppColors.surfaceLowDark,
                                clipBehavior: Clip.antiAlias,
                                shape: RoundedRectangleBorder(
                                  borderRadius:
                                      BorderRadius.circular(AppShape.standard),
                                  side: BorderSide(
                                    color: selected
                                        ? AppColors.limeDark
                                        : AppColors.inkDark
                                            .withValues(alpha: 0.18),
                                    width: selected ? 2 : 1,
                                  ),
                                ),
                                child: InkWell(
                                  onTap: () => widget.onJump(index),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (bytes != null)
                                        Image.memory(
                                          bytes,
                                          width: _itemExtent,
                                          height: _itemExtent,
                                          cacheWidth: thumbCacheWidth,
                                          fit: BoxFit.cover,
                                          gaplessPlayback: true,
                                        )
                                      else
                                        Icon(
                                          Icons.image_outlined,
                                          color: AppColors.inkMutedDark,
                                          size: AppDimens.iconMedium,
                                        ),
                                      if (!selected)
                                        ColoredBox(
                                          color: AppColors.canvasDark
                                              .withValues(alpha: 0.22),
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
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Restrained circular control on the dark media canvas. The visual disc is
/// 40 dp inside a full 48 dp touch target, and the toolbar itself has no
/// enclosing surface.
class _ChromeIcon extends StatefulWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  const _ChromeIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  State<_ChromeIcon> createState() => _ChromeIconState();
}

class _ChromeIconState extends State<_ChromeIcon> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        child: MouseRegion(
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: SizedBox(
            width: AppDimens.touchTarget,
            height: AppDimens.touchTarget,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: widget.onTap,
                customBorder: const CircleBorder(),
                hoverColor: AppColors.inkDark.withValues(alpha: 0.1),
                splashColor: AppColors.inkDark.withValues(alpha: 0.16),
                child: Center(
                  child: AnimatedContainer(
                    duration: AppMotion.resolve(context, AppMotion.micro),
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: _hovering
                          ? AppColors.inkDark.withValues(alpha: 0.24)
                          : AppColors.canvasDark.withValues(alpha: 0.46),
                      shape: BoxShape.circle,
                    ),
                    child: Icon(
                      widget.icon,
                      color: AppColors.inkDark,
                      size: AppDimens.iconMedium,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _DetailRow extends StatelessWidget {
  final String label;
  final String value;

  const _DetailRow({required this.label, required this.value});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppDimens.space8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: AppDimens.space48 + AppDimens.space32,
            child: Text(
              label,
              style: AppTextStyle.caption.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          ),
          const SizedBox(width: AppDimens.space8),
          Expanded(
            child: Text(
              value,
              textAlign: TextAlign.right,
              style: AppTextStyle.bodySmall.copyWith(color: scheme.onSurface),
            ),
          ),
        ],
      ),
    );
  }
}

/// Edge-aligned bottom action row. Each action is its own Material control on a
/// subtle bottom scrim, so the photograph stays the only large surface.
class _BottomBar extends StatelessWidget {
  final bool visible;
  final VoidCallback onDownload;
  final VoidCallback onShare;
  final VoidCallback onDetails;
  final VoidCallback onDelete;

  const _BottomBar({
    required this.visible,
    required this.onDownload,
    required this.onShare,
    required this.onDetails,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: IgnorePointer(
        ignoring: !visible,
        child: AnimatedOpacity(
          opacity: visible ? 1 : 0,
          duration: AppMotion.resolve(context, AppMotion.fast),
          curve: AppMotion.standard,
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppDimens.space8,
              AppDimens.space4,
              AppDimens.space8,
              MediaQuery.paddingOf(context).bottom + AppDimens.space6,
            ),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: SizedBox(
                  height: _kViewerBottomBarHeight,
                  child: Row(
                    children: [
                      Expanded(
                        child: _MediaAction(
                          icon: Icons.share_outlined,
                          label: 'Share',
                          tooltip: 'Share',
                          onTap: onShare,
                        ),
                      ),
                      Expanded(
                        child: _MediaAction(
                          icon: Icons.download_outlined,
                          label: 'Save',
                          tooltip: 'Save to device',
                          onTap: onDownload,
                        ),
                      ),
                      Expanded(
                        child: _MediaAction(
                          icon: Icons.info_outline_rounded,
                          label: 'Info',
                          tooltip: 'Details',
                          onTap: onDetails,
                        ),
                      ),
                      Expanded(
                        child: _MediaAction(
                          icon: Icons.delete_outline_rounded,
                          label: 'Trash',
                          tooltip: 'Move to Trash',
                          onTap: onDelete,
                          destructive: true,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _MediaAction extends StatelessWidget {
  final IconData icon;
  final String label;
  final String tooltip;
  final VoidCallback onTap;
  final bool destructive;

  const _MediaAction({
    required this.icon,
    required this.label,
    required this.tooltip,
    required this.onTap,
    this.destructive = false,
  });

  @override
  Widget build(BuildContext context) {
    final content = destructive ? AppColors.errorDark : AppColors.inkDark;
    final well = destructive
        ? AppColors.errorContainerDark.withValues(alpha: 0.88)
        : AppColors.inkDark.withValues(alpha: 0.14);
    final iconColor =
        destructive ? AppColors.onErrorContainerDark : AppColors.inkDark;
    return Semantics(
      button: true,
      label: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(AppShape.medium),
        hoverColor: AppColors.inkDark.withValues(alpha: 0.08),
        splashColor: AppColors.inkDark.withValues(alpha: 0.14),
        child: Padding(
          padding: const EdgeInsets.symmetric(
            vertical: AppDimens.space4,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: AppDimens.space48,
                height: 32,
                decoration: BoxDecoration(
                  color: well,
                  borderRadius: BorderRadius.circular(AppShape.standard),
                ),
                child: Icon(
                  icon,
                  color: iconColor,
                  size: AppDimens.iconMedium,
                ),
              ),
              const SizedBox(height: AppDimens.space4),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    label,
                    maxLines: 1,
                    style: AppTextStyle.chipLabel.copyWith(color: content),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Pure, side-effect-free zoom policy for the full-screen photo viewer.
///
/// Kept at library scope with a public name so `test/photo_zoom_test.dart` can
/// assert the exact bounds and matrices the viewer configures without pumping
/// a network-backed image pipeline. `_ZoomablePhotoState` is the only consumer.
abstract final class PhotoZoomPolicy {
  /// Photos never shrink below their fitted display size.
  static double minScale(double fit) => fit;

  /// The ceiling is always relative to fit.
  static double maxScale(double fit) => fit * 8;

  /// Relative slack for floating-point pinch noise. A photo is "zoomed" as
  /// soon as it is genuinely larger than fit, not at the old 1.25x threshold.
  static const double zoomEpsilon = 1e-3;

  static bool isZoomed(double currentScale, double fit) =>
      currentScale > fit * (1 + zoomEpsilon);

  static bool canPan(double currentScale, double fit) =>
      isZoomed(currentScale, fit);

  /// Double tap always returns to fit once there is any real zoom.
  static double toggleTarget(double currentScale, double fit) =>
      isZoomed(currentScale, fit) ? fit : fit * 3;

  /// `InteractiveViewer` normally refuses to scale its child below the size
  /// needed to *cover* the viewport. For a slightly taller photo that hidden
  /// floor is ~1.2x fit, which both blocked zoom-out and enabled panning.
  /// Infinite boundaries remove that hidden floor so [minScale] is the real
  /// one; [settle] then applies our own centring and edge clamping.
  static const EdgeInsets boundaryMargin = EdgeInsets.all(double.infinity);

  static double fitFor(Size viewport, Size photo) {
    if (photo.width <= 0 || photo.height <= 0) return 1;
    return math
        .min(viewport.width / photo.width, viewport.height / photo.height)
        .clamp(0.02, 4.0);
  }

  /// Maps the image centre onto the viewport centre at [scale].
  static Matrix4 matrixFor(double scale, Size viewport, Size photo) {
    return Matrix4.identity()
      ..translateByDouble(viewport.width / 2, viewport.height / 2, 0, 1)
      ..scaleByDouble(scale, scale, scale, 1)
      ..translateByDouble(-photo.width / 2, -photo.height / 2, 0, 1);
  }

  /// Applies the viewer's real bounds after every matrix change.
  ///
  /// At (or within floating-point noise of) fit this restores the exact
  /// centred matrix, so a pinch can never strand the photo to one side. Once
  /// zoomed, panning is clamped so the photo still covers the viewport.
  static Matrix4 settle(Matrix4 matrix, Size viewport, Size photo, double fit) {
    final scale = matrix.getMaxScaleOnAxis();
    if (!isZoomed(scale, fit)) {
      return matrixFor(fit, viewport, photo);
    }
    return clampTranslation(matrix, viewport, photo);
  }

  /// Clamps only the translation of [matrix]; its scale is left untouched.
  static Matrix4 clampTranslation(Matrix4 matrix, Size viewport, Size photo) {
    final scaledWidth = photo.width * matrix.getMaxScaleOnAxis();
    final scaledHeight = photo.height * matrix.getMaxScaleOnAxis();
    final translation = matrix.getTranslation();
    final x = _clampAxis(translation.x, scaledWidth, viewport.width);
    final y = _clampAxis(translation.y, scaledHeight, viewport.height);
    if ((x - translation.x).abs() < 1e-9 && (y - translation.y).abs() < 1e-9) {
      return matrix;
    }
    return matrix.clone()
      ..setTranslation(translation
        ..x = x
        ..y = y);
  }

  static double _clampAxis(double offset, double scaled, double viewport) {
    // Letterboxing is allowed: if the photo is still smaller than the
    // viewport in this axis, keep it centred instead of pinning an edge.
    if (scaled <= viewport) return (viewport - scaled) / 2;
    return offset.clamp(viewport - scaled, 0.0);
  }
}

class _ZoomablePhoto extends StatefulWidget {
  final ui.Image image;
  final bool active;
  final ValueNotifier<int> zoomSignal;
  final VoidCallback onTap;
  final ValueChanged<bool> onZoomedChanged;
  final ValueChanged<double> onScaleChanged;

  const _ZoomablePhoto({
    super.key,
    required this.image,
    required this.active,
    required this.zoomSignal,
    required this.onTap,
    required this.onZoomedChanged,
    required this.onScaleChanged,
  });

  @override
  State<_ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<_ZoomablePhoto>
    with SingleTickerProviderStateMixin {
  final TransformationController _transform = TransformationController();
  Size? _viewport;
  double _fit = 1;
  bool _fitted = false;

  /// Live sampler choice, so minifying a large photo uses mipmaps.
  ui.FilterQuality _quality = ui.FilterQuality.medium;

  late final AnimationController _zoomAnim;
  Matrix4Tween? _zoomTween;
  bool _zoomed = false;

  /// One flag for panning, page swipes and swipe dismissal. It becomes true
  /// as soon as the photo is genuinely larger than fit.
  bool _canPan = false;

  /// Guards the re-entrant listener fired when we write the corrected matrix.
  bool _applyingBounds = false;

  /// The first fit is written during [build], before the image paints. The
  /// listener must not call `setState` from inside that same build.
  bool _applyingFit = false;
  late final VoidCallback _zoomListener;

  @override
  void initState() {
    super.initState();
    _transform.addListener(_onTransformChanged);
    _zoomListener = () {
      if (widget.active && mounted) _toggleZoom();
    };
    widget.zoomSignal.addListener(_zoomListener);
    _zoomAnim = AnimationController(
      vsync: this,
      duration: AppMotion.fast,
    );
    _zoomAnim.addListener(() {
      final tween = _zoomTween;
      if (tween != null) _transform.value = tween.transform(_zoomAnim.value);
    });
    _zoomAnim.addStatusListener((status) {
      if (status == AnimationStatus.completed) _zoomTween = null;
    });
  }

  @override
  void didUpdateWidget(covariant _ZoomablePhoto oldWidget) {
    super.didUpdateWidget(oldWidget);
    final leftActive = oldWidget.active && !widget.active;
    if (oldWidget.image != widget.image || leftActive) {
      _zoomAnim.stop();
      _zoomTween = null;
      _fitted = false;
      _transform.value = Matrix4.identity();
    }
  }

  @override
  void dispose() {
    widget.zoomSignal.removeListener(_zoomListener);
    _transform.removeListener(_onTransformChanged);
    _zoomAnim.dispose();
    _transform.dispose();
    super.dispose();
  }

  void _onTransformChanged() {
    if (_applyingBounds || _applyingFit) return;
    final vp = _viewport;
    final settled = vp == null
        ? _transform.value
        : PhotoZoomPolicy.settle(_transform.value, vp, _photo, _fit);
    if (!_sameMatrix(settled, _transform.value)) {
      _applyingBounds = true;
      _transform.value = settled;
      _applyingBounds = false;
    }
    final scale = settled.getMaxScaleOnAxis();
    final next = ImageDecodePolicy.filterQualityForScale(scale);
    final zoomed = PhotoZoomPolicy.isZoomed(scale, _fit);
    if (_fit > 0) {
      widget.onScaleChanged.call((scale / _fit).clamp(0.1, 20.0));
    }
    if (zoomed != _zoomed) {
      _zoomed = zoomed;
      if (mounted) widget.onZoomedChanged.call(zoomed);
    }
    if (next != _quality || zoomed != _canPan) {
      if (!mounted) return;
      setState(() {
        _quality = next;
        _canPan = zoomed;
      });
    }
  }

  static bool _sameMatrix(Matrix4 a, Matrix4 b) {
    final left = a.storage;
    final right = b.storage;
    if (left.length != right.length) return false;
    for (var i = 0; i < left.length; i++) {
      if ((left[i] - right[i]).abs() > 1e-9) return false;
    }
    return true;
  }

  Size get _photo =>
      Size(widget.image.width.toDouble(), widget.image.height.toDouble());

  double _fitFor(Size viewport, Size photo) =>
      PhotoZoomPolicy.fitFor(viewport, photo);

  /// Maps the image centre onto the viewport centre at [scale].
  Matrix4 _matrixFor(double scale, Size viewport, Size photo) =>
      PhotoZoomPolicy.matrixFor(scale, viewport, photo);

  /// Writes the orientation-correct matrix before the first paint.
  ///
  /// The old version deferred this to a post-frame `setState`, so a portrait
  /// photo's first frame was the untransformed source at its natural size —
  /// full-screen and wrong — before it snapped to fit one frame later.
  void _applyFit() {
    final vp = _viewport;
    if (vp == null || _fitted) return;
    final matrix = _matrixFor(_fit, vp, _photo);
    final scale = matrix.getMaxScaleOnAxis();
    _applyingFit = true;
    _transform.value = matrix;
    _applyingFit = false;
    _quality = ImageDecodePolicy.filterQualityForScale(scale);
    _zoomed = PhotoZoomPolicy.isZoomed(scale, _fit);
    _canPan = _zoomed;
    _fitted = true;
  }

  void _toggleZoom() {
    final vp = _viewport;
    if (vp == null) return;
    final nowScale = _transform.value.getMaxScaleOnAxis();
    final target = PhotoZoomPolicy.toggleTarget(nowScale, _fit);
    // Both targets go through the same matrix builder so returning to fit is
    // exactly centred, not the inverse of a stale pinch focal translation.
    final end = _matrixFor(target, vp, _photo);
    if (AppMotion.reducedMotion(context)) {
      _transform.value = end;
      _zoomTween = null;
      return;
    }
    _zoomTween = Matrix4Tween(begin: _transform.value.clone(), end: end);
    _zoomAnim.forward(from: 0);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final viewport = Size(constraints.maxWidth, constraints.maxHeight);
        _viewport = viewport;
        final photo = _photo;
        final fit = _fitFor(viewport, photo);
        if ((_fit - fit).abs() > 0.0001) {
          _fit = fit;
          _fitted = false;
        }
        // Apply during this build so the first painted frame already has the
        // photo's real orientation and fit. No post-frame correction, no flash.
        _applyFit();

        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onDoubleTap: _toggleZoom,
          child: InteractiveViewer(
            transformationController: _transform,
            constrained: false,
            // Infinite boundaries remove InteractiveViewer's hidden cover-scale
            // floor. settle() is the single source of truth for centring and
            // edge clamping, so fit really means fit.
            boundaryMargin: PhotoZoomPolicy.boundaryMargin,
            scaleEnabled: true,
            // Panning, page swipes, filmstrip jumps and swipe dismissal all
            // follow this same real-zoom flag.
            panEnabled: _canPan,
            minScale: PhotoZoomPolicy.minScale(fit),
            maxScale: PhotoZoomPolicy.maxScale(fit),
            clipBehavior: Clip.none,
            child: RawImage(
              image: widget.image,
              fit: BoxFit.none,
              filterQuality: _quality,
              isAntiAlias: true,
            ),
          ),
        );
      },
    );
  }
}
