import 'dart:async';
import 'dart:io';

import 'package:desktop_drop/desktop_drop.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../../../core/design/app_colors.dart';
import '../../../../core/design/app_dimensions.dart';
import '../../../../core/design/app_haptics.dart';
import '../../../../core/design/app_motion.dart';
import '../../../../core/design/app_shape.dart';
import '../../../../core/design/app_typography.dart';
import '../../../../core/models/file_entry.dart';
import '../../../../core/utils/file_sort.dart';
import '../../../../core/utils/file_kind.dart';
import '../../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../../services/download_service.dart';
import '../../../services/folder_source.dart'
    show FolderUploadPicker, SingleFileUploadPicker;
import '../../../services/cache_policy.dart';
import '../../../services/image_pipeline.dart';
import '../../../services/thumbnail_cache.dart';
import '../../../services/timed_flag_set.dart';
import '../../../services/trash_restore.dart';
import '../../../services/upload_manager.dart';
import '../../widgets/folder_picker.dart';
import '../../widgets/nexa_action_menu.dart';
import '../../widgets/nexa_action_bar.dart';
import '../../widgets/nexa_button.dart';
import '../../widgets/nexa_expressive.dart';
import '../../widgets/nexa_file_glyph.dart';
import '../../widgets/nexa_organic_shape.dart';
import '../../widgets/nexa_file_tile.dart';
import '../../widgets/nexa_compositions.dart';
import '../../widgets/nexa_text_field.dart';
import '../../widgets/nexa_grid_layout.dart';
import '../../widgets/nexa_loading_state.dart';
import '../../widgets/nexa_motion.dart';
import '../../widgets/nexa_page.dart';
import '../../widgets/nexa_scroll_aware_header.dart';
import '../../widgets/nexa_sheet.dart';
import '../../widgets/nexa_surface.dart';
import '../../widgets/nexa_undo.dart';
import '../../widgets/upload_progress_dialog.dart';
import '../scanner/scanner_screen.dart';
import '../search/search_screen.dart';
import '../../navigation/file_opener.dart';
import 'file_share_sheet.dart';
import 'file_properties_sheet.dart';

enum _FileFilter { all, folders, files }

enum _UploadChoice { gallery, files }

/// A one-shot action another screen wants My files to perform.
enum FilesIntent { upload, uploadFolder, newFolder }

class FilesScreen extends StatefulWidget {
  final Api api;

  /// Folder to open at. Empty means the browser root.
  final String initialPath;

  /// Set by the shell when another screen asked My files to do something.
  final FilesIntent? intent;

  /// Called once [intent] has been started.
  final VoidCallback? onIntentHandled;
  final VoidCallback? onBackAtRoot;

  /// Lets the shell hide the docked navigation bar while a range is selected.
  final ValueChanged<bool>? onSelectionChanged;

  const FilesScreen({
    super.key,
    required this.api,
    this.initialPath = '',
    this.intent,
    this.onIntentHandled,
    this.onBackAtRoot,
    this.onSelectionChanged,
  });

  @override
  State<FilesScreen> createState() => _FilesScreenState();
}

class _FilesScreenState extends State<FilesScreen>
    with SingleTickerProviderStateMixin {
  late final DownloadService _downloads = DownloadService(widget.api);
  late final ImageRepository _images = ImageRepository(widget.api);
  late String _path = widget.initialPath;
  List<FileEntry> _items = [];
  bool _loading = true;
  bool _grid = false;
  int _gridColumns = 2;

  /// The tile aspect ratio shared by the delegate and the pinch anchor maths.
  /// The width the saved density is calibrated against. A saved column count
  /// describes a phone; the same count on a desktop window would produce
  /// four-hundred-pixel tiles.
  static const double _densityReferenceWidth = 390;

  /// The page column width: the screen up to the desktop content cap. Files,
  /// like every other destination, centres its column on a wide window.
  double _layoutWidth() =>
      MediaQuery.sizeOf(context).width.clamp(0.0, AppDimens.contentMaxWidth);

  double _gridContentWidth() =>
      (_layoutWidth() - AppDimens.pageMargin * 2).clamp(1.0, double.infinity);

  /// Columns actually rendered at [width]: the saved density scaled to the
  /// available room, so tile size stays consistent across screens.
  int _renderColumnsFor(double width) {
    if (width <= _densityReferenceWidth) return _gridColumns;
    final scaled = (_gridColumns * width / _densityReferenceWidth).round();
    return NexaGridLayout.clamp(scaled);
  }

  /// The height of one grid tile: square preview, two filename lines and one
  /// metadata line, scaled with the system text size.
  double _gridTileMainExtent(double contentWidth, int columns) {
    final tileWidth = NexaGridLayout.tileExtent(
      contentWidth: contentWidth,
      columns: columns,
      spacing: AppDimens.space12,
    );
    final scaler = MediaQuery.textScalerOf(context);
    return tileWidth +
        NexaFileGridTile.gridTextGap +
        scaler.scale(NexaFileGridTile.gridNameLineHeight) * 2 +
        NexaFileGridTile.gridMetaGap +
        scaler.scale(NexaFileGridTile.gridMetaLineHeight) +
        2;
  }

  /// Converts a rendered column count back into the saved preference.
  int _preferenceFor(int columns, double width) {
    if (width <= _densityReferenceWidth) return NexaGridLayout.clamp(columns);
    final scaled = (columns * _densityReferenceWidth / width).round();
    return NexaGridLayout.clamp(scaled);
  }

  /// Owned here so a density change can correct the scroll offset without
  /// rebuilding the scroll view.
  final ScrollController _scrollController = ScrollController();

  /// Runs the short tile-resize transition after a density change so the grid
  /// grows or shrinks into its new column count instead of snapping.
  late final AnimationController _densityController = AnimationController(
    vsync: this,
    duration: AppMotion.fast,
  );
  Animation<double>? _densityTileScale;
  bool _selecting = false;
  final Set<String> _selected = <String>{};
  int? _activePointer;
  Offset? _lastPointerPosition;
  bool _dragSelecting = false;
  int? _dragAnchorIndex;

  /// Avoids re-hit-testing and re-hapticking the same cell on every pointer
  /// move and every edge-auto-scroll frame.
  int? _dragLastIndex;
  Set<String> _dragBaseSelection = const <String>{};

  /// Keeps a range drag alive when the pointer reaches the viewport edge.
  /// Flutter owns the frame loop and clamps at both scroll extents, so this is
  /// interruptible the instant the pointer moves away or the drag ends.
  EdgeDraggingAutoScroller? _selectionAutoScroller;
  static const double _autoScrollEdge = AppDimens.space48;
  static const double _autoScrollVelocity = 24;

  int _keyboardAnchorIndex = 0;
  int _keyboardExtentIndex = 0;
  bool _dropHovering = false;
  FileEntry? _hoveredEntry;
  double? _pinchBaseColumns;
  final Map<String, _FileCellRef> _fileCellKeys = <String, _FileCellRef>{};
  String? _error;
  FileSortOrder _sort = FileSortOrder.nameAscending;
  _FileFilter _filter = _FileFilter.all;
  bool _searchExpanded = false;
  List<FileEntry>? _sortedCache;
  List<FileEntry>? _visibleCache;
  final Set<String> _busyDownloads = <String>{};
  final TimedFlagSet<String> _noThumbnail = TimedFlagSet<String>(
    ttlProvider: () => CachePolicy.failureMemoryTtl,
  );
  final Set<String> _loadingThumbs = <String>{};
  final Map<String, ImageKey> _thumbKeys = <String, ImageKey>{};
  bool _thumbRefreshScheduled = false;
  bool _isScrolling = false;

  /// Bumped whenever the loaded folder's thumbnail state is disposed, so
  /// in-flight thumbnail loads for the folder that was left are dropped
  /// instead of being cached for a folder that no longer exists.
  int _thumbGeneration = 0;

  /// Upper bound on concurrent thumbnail requests, so a large folder
  /// never floods the network with simultaneous preview requests.
  static const int maxConcurrentThumbRequests = 4;

  int _thumbRequestsInFlight = 0;
  final List<Completer<void>> _thumbRequestWaiters = <Completer<void>>[];

  /// Waits for a free thumbnail request slot.
  Future<void> _awaitThumbRequestSlot() {
    if (_thumbRequestsInFlight < maxConcurrentThumbRequests) {
      return Future<void>.value();
    }
    final completer = Completer<void>();
    _thumbRequestWaiters.add(completer);
    return completer.future;
  }

  @override
  void initState() {
    super.initState();
    _loadLayoutPreferences();
    _attachDiskCache();
    load();
    final intent = widget.intent;
    if (intent != null) _scheduleIntent(intent);
  }

  @override
  void dispose() {
    _selectionAutoScroller?.stopAutoScroll();
    _densityController.dispose();
    _scrollController.dispose();
    _clearFolderThumbs();
    _busyDownloads.clear();
    _loadingThumbs.clear();
    super.dispose();
  }

  @override
  void didUpdateWidget(covariant FilesScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    final intent = widget.intent;
    if (intent != null && intent != oldWidget.intent) _scheduleIntent(intent);
  }

  void _scheduleIntent(FilesIntent intent) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      switch (intent) {
        case FilesIntent.upload:
          _pickAndUpload();
        case FilesIntent.uploadFolder:
          _pickAndUploadFolder();
        case FilesIntent.newFolder:
          _createFolder();
      }
      widget.onIntentHandled?.call();
    });
  }

  Future<void> _attachDiskCache() async {
    try {
      final cache = await ThumbnailCache.open();
      if (mounted) _images.diskCache = cache;
    } catch (_) {}
  }

  Future<void> load() async {
    setState(() {
      _loading = true;
      _error = null;
      _noThumbnail.clear();
      _loadingThumbs.clear();
    });
    try {
      final items = await widget.api.listFiles(_path);
      if (!mounted) return;
      setState(() {
        _items = items.map(FileEntry.fromJson).toList();
        _invalidateListingCache();
        _thumbKeys.clear();
        _loading = false;
      });
      // Thumbnails load lazily: sliver item builders prime only the items
      // that are visible (plus the sliver cache extent) as they build.
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error =
            e is ApiException ? e.message : 'The folder could not be listed.';
        _loading = false;
      });
    }
  }

  bool _isPreviewable(FileEntry entry) {
    switch (entry.category) {
      case Category.image:
      case Category.video:
      case Category.pdf:
        return true;
      case Category.document:
        // Only DOC and DOCX get a server-side first-page preview
        // (LibreOffice conversion). Spreadsheets, presentations,
        // ODT and RTF use their type-specific icon instead.
        return const {'doc', 'docx'}.contains(FileKind.ext(entry.name));
      default:
        return false;
    }
  }

  /// Asks the pipeline to load [entry]'s preview. Tiles call this for the
  /// entries they build, so scrolling a folder loads every remaining
  /// picture on demand instead of showing a fixed subset.
  void _primeThumbFor(FileEntry entry) {
    if (!_isPreviewable(entry)) return;
    unawaited(_ensureThumb(entry));
  }

  /// Disposes the thumbnail state of the folder currently loaded.
  ///
  /// In-memory preview bytes for the folder we are leaving are dropped
  /// (the disk-backed thumbnail cache still serves them if the folder is
  /// opened again), and in-flight requests for those paths are invalidated
  /// so they cannot repopulate the cache after the folder was left.
  void _clearFolderThumbs() {
    _thumbGeneration++;
    for (final entry in _items) {
      final path = entry.path;
      _images.forgetPath(path);
      _noThumbnail.remove(path);
      _loadingThumbs.remove(path);
      _thumbKeys.remove(path);
    }
    _noThumbnail.clear();
    _loadingThumbs.clear();
    _thumbKeys.clear();
  }

  /// Moves to [path] and loads it. Leaving the previous folder disposes
  /// its thumbnails so the app stays lightweight.
  void _navigateToPath(String path) {
    if (path == _path) return;
    _clearFolderThumbs();
    setState(() => _path = path);
    load();
  }

  ImageKey _thumbKey(FileEntry entry) => _thumbKeys.putIfAbsent(
        entry.path,
        () => ImageRepository.keyFor(
          entry.toJson(),
          namespace: widget.api.session.cacheNamespace,
          rendition: ImageRendition.thumbnail,
        ),
      );

  /// A folder can fetch dozens of previews at once. Rebuilding the whole
  /// listing for each completion is what made entering a folder stutter, so
  /// coalesce every completion in a frame into one rebuild.
  void _scheduleThumbRefresh() {
    if (!mounted || _thumbRefreshScheduled) return;
    _thumbRefreshScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _thumbRefreshScheduled = false;
      if (mounted) setState(() {});
    });
  }

  /// Whether [entry] is still present in the currently loaded folder
  /// listing.
  bool _isEntryInCurrentFolder(FileEntry entry) {
    for (final e in _items) {
      if (e.path == entry.path) return true;
    }
    return false;
  }

  /// Releases a claimed thumbnail request slot: decrements the in-flight
  /// count and wakes the next waiter, mirroring the normal request
  /// completion path.
  void _releaseThumbRequestSlot() {
    _thumbRequestsInFlight--;
    if (_thumbRequestWaiters.isNotEmpty) {
      _thumbRequestWaiters.removeAt(0).complete();
    }
  }

  Future<void> _ensureThumb(FileEntry entry) async {
    if (_noThumbnail.contains(entry.path) ||
        _loadingThumbs.contains(entry.path)) {
      return;
    }
    final key = _thumbKey(entry);
    if (_images.peekThumbnail(key) != null) return;
    // Capture the generation before waiting for a request slot: if the
    // folder changes while we wait, the queued request is dropped.
    final generation = _thumbGeneration;
    _loadingThumbs.add(entry.path);
    await _awaitThumbRequestSlot();
    // Claim the slot, then re-validate: the folder may have been left
    // or reloaded while we waited for the slot.
    _thumbRequestsInFlight++;
    if (generation != _thumbGeneration ||
        !mounted ||
        !_isEntryInCurrentFolder(entry)) {
      // The request is stale: release the claimed slot without
      // touching the pipeline.
      _releaseThumbRequestSlot();
      _loadingThumbs.remove(entry.path);
      return;
    }
    // The path is ours here: duplicates were already rejected above, and
    // the loading marker for this path is the one this request claimed.
    // Re-checking it would reject this very request and deadlock the
    // pipeline (the request that owns the marker must not be rejected).
    try {
      await _images.thumbnail(key);
      if (generation != _thumbGeneration) {
        // The folder was left while this preview was in flight. Drop the
        // orphaned bytes so leaving a folder really disposes its previews.
        _images.forgetPath(entry.path);
        return;
      }
      _scheduleThumbRefresh();
    } on ThumbnailUnavailable {
      if (mounted) {
        _noThumbnail.add(entry.path);
        _scheduleThumbRefresh();
      }
    } catch (_) {
    } finally {
      // Only the request that still owns the folder generation may
      // clear the loading state, so an old request cannot clear a
      // newer request's loading flag.
      if (generation == _thumbGeneration) {
        _loadingThumbs.remove(entry.path);
      }
      _releaseThumbRequestSlot();
    }
  }

  Uint8List? _thumbFor(FileEntry entry) {
    if (_noThumbnail.contains(entry.path)) return null;
    return _images.peekThumbnail(_thumbKey(entry));
  }

  /// Invalidates every derived preview result for paths that changed.
  void _forgetPaths(Iterable<String> paths) {
    for (final path in paths) {
      _noThumbnail.remove(path);
      _loadingThumbs.remove(path);
      _thumbKeys.remove(path);
      _images.forgetPath(path);
    }
  }

  Future<void> _createFolder() async {
    final controller = TextEditingController();
    final name = await showNexaSheet<String>(
      context,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const NexaSheetHeader(
              title: 'New folder',
              subtitle: 'Create a folder in this location',
              icon: Icons.create_new_folder_outlined,
            ),
            const SizedBox(height: AppDimens.space8),
            NexaTextField(
              controller: controller,
              label: 'Folder name',
              autofocus: true,
              prefixIcon: const Icon(Icons.folder_outlined),
              textInputAction: TextInputAction.done,
              onSubmitted: (v) => Navigator.pop(sheetContext, v.trim()),
            ),
            const SizedBox(height: AppDimens.space16),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: AppDimens.touchTargetLarge,
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text('Cancel'),
                    ),
                  ),
                ),
                const SizedBox(width: AppDimens.space12),
                Expanded(
                  child: SizedBox(
                    height: AppDimens.touchTargetLarge,
                    child: FilledButton(
                      onPressed: () =>
                          Navigator.pop(sheetContext, controller.text.trim()),
                      child: const Text('Create'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (name == null || name.isEmpty) return;
    final fullPath = _path.isEmpty ? name : '$_path/$name';
    try {
      await widget.api.createFolder(fullPath);
      await load();
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  Future<void> _pickAndUpload() async {
    final choice = await showNexaSheet<_UploadChoice>(
      context,
      isScrollControlled: false,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NexaSheetHeader(
              title: 'Add to your cloud',
              subtitle: _path.isEmpty
                  ? 'Choose where to pick your files'
                  : 'Destination · $_path',
            ),
            const SizedBox(height: AppDimens.space8),
            NexaSheetActionGroup(
              children: [
                NexaSheetAction(
                  icon: Icons.photo_library_rounded,
                  title: 'Choose from gallery',
                  subtitle: 'Select multiple photos from your device library',
                  iconColor: Theme.of(sheetContext).colorScheme.primary,
                  onTap: () =>
                      Navigator.pop(sheetContext, _UploadChoice.gallery),
                ),
                NexaSheetAction(
                  icon: Icons.folder_open_rounded,
                  title: 'Browse files',
                  subtitle: 'Choose documents, videos, audio and other files',
                  onTap: () => Navigator.pop(sheetContext, _UploadChoice.files),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    if (!mounted || choice == null) return;

    switch (choice) {
      case _UploadChoice.gallery:
        await _pickAndUploadGallery();
      case _UploadChoice.files:
        await _pickAndUploadFiles();
    }
  }

  Future<void> _pickAndUploadFiles() async {
    if (Platform.isAndroid) {
      // Keep the SAF URI path: selected documents stream directly from
      // ContentResolver in bounded chunks instead of being copied to cache.
      final picked = await const SingleFileUploadPicker().pick();
      if (picked == null || picked.isEmpty || !mounted) return;
      final sources = picked
          .map(
            (file) => UploadSource(
              path: file.location,
              sourceUri: file.sourceUri,
              name: file.name,
              size: file.size,
            ),
          )
          .toList(growable: false);
      await UploadProgressDialog.showSources(
        context,
        sources: sources,
        folder: _path,
        api: widget.api,
      );
    } else {
      final picked = await FilePicker.pickFiles();
      if (picked.isEmpty || !mounted) return;
      await UploadProgressDialog.show(context, files: picked, folder: _path);
    }
    if (mounted) await load();
  }

  Future<void> _pickAndUploadGallery() async {
    if (Platform.isAndroid) {
      final picked = await const SingleFileUploadPicker().pickImages();
      if (picked == null || picked.isEmpty || !mounted) return;
      final sources = picked
          .map(
            (file) => UploadSource(
              path: file.location,
              sourceUri: file.sourceUri,
              name: file.name,
              size: file.size,
            ),
          )
          .toList(growable: false);
      await UploadProgressDialog.showSources(
        context,
        sources: sources,
        folder: _path,
        api: widget.api,
      );
    } else {
      final picked = await FilePicker.pickFiles(type: FileType.image);
      if (picked.isEmpty || !mounted) return;
      await UploadProgressDialog.show(context, files: picked, folder: _path);
    }
    if (mounted) await load();
  }

  /// Uploads a whole folder, keeping its nested structure.
  Future<void> _pickAndUploadFolder() async {
    if (!mounted) return;
    final selection = await const FolderUploadPicker().pick();
    if (selection == null) return;
    if (!mounted) return;
    final sources = <UploadSource>[];
    for (final file in selection.files) {
      sources.add(
        UploadSource(
          path: file.location,
          sourceUri: file.sourceUri,
          name: file.name,
          size: file.size,
          relativePath: file.relativePath,
          temporary: selection.root != null,
        ),
      );
    }
    if (sources.isEmpty) return;
    // Keep the selected folder as a visible destination, even when empty.
    try {
      await widget.api.createFolder(selection.destination(_path));
    } catch (e) {
      if (e is ApiException && e.status == 409) {
        // An existing folder is a valid merge target for this folder upload.
      } else {
        if (mounted) _toast(e.toString());
        return;
      }
    }
    if (!mounted) return;
    await UploadProgressDialog.showSources(
      context,
      sources: sources,
      folder: selection.destination(_path),
    );
    if (mounted) await load();
  }

  /// Turns OS file drops into the same upload sources used by the picker, so
  /// dropped folders keep their relative structure.
  Future<void> _handleDroppedFiles(List<DropItem> dropped) async {
    final sources = <UploadSource>[];

    Future<void> add(DropItem item, String relative) async {
      if (item is DropItemDirectory) {
        final prefix = '$relative${item.name}/';
        for (final child in item.children) {
          await add(child, prefix);
        }
        return;
      }
      final size = await item.length();
      sources.add(
        UploadSource(
          path: item.path,
          name: item.name,
          size: size,
          relativePath: relative,
          temporary: item.fromPromise,
        ),
      );
    }

    for (final item in dropped) {
      await add(item, '');
    }
    if (sources.isEmpty || !mounted) return;
    await UploadProgressDialog.showSources(
      context,
      sources: sources,
      folder: _path,
    );
    if (mounted) await load();
  }

  static const _gridColumnsPreference = 'nexadrive.files.grid_columns';
  static const _viewModePreference = 'nexadrive.files.grid';

  /// Loads density and view mode in one pass so neither async read can win a
  /// race against the other or overwrite a fresh user choice.
  Future<void> _loadLayoutPreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted) return;
      final columns = prefs.getInt(_gridColumnsPreference);
      final grid = prefs.getBool(_viewModePreference);
      if (columns == null && grid == null) return;
      setState(() {
        if (columns != null) _gridColumns = NexaGridLayout.clamp(columns);
        if (grid != null) _grid = grid;
      });
    } catch (_) {
      // The listing still works with the defaults.
    }
  }

  Future<void> _saveGridColumns(int columns) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setInt(_gridColumnsPreference, columns);
    } catch (_) {
      // The selected density remains active for this session.
    }
  }

  Future<void> _saveViewMode(bool grid) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(_viewModePreference, grid);
    } catch (_) {
      // The selected view remains active for this session.
    }
  }

  /// Single write path for every list/grid change, including pinch and picker.
  void _setGrid(bool grid) {
    if (_grid == grid) return;
    _selectionAutoScroller?.stopAutoScroll();
    setState(() => _grid = grid);
    WidgetsBinding.instance.addPostFrameCallback((_) => _pruneFileCellKeys());
    unawaited(_saveViewMode(grid));
  }

  /// Changes the density from a menu or shortcut, which has no pinch
  /// midpoint: the change is anchored on the middle of the viewport so the
  /// visible content stays where it was.
  void _setGridColumns(int columns) {
    final next = NexaGridLayout.clamp(columns);
    if (next == _renderColumnsFor(_gridContentWidth())) return;
    _applyGridColumns(next, focalY: MediaQuery.sizeOf(context).height / 2);
    AppHaptics.selection();
    unawaited(_saveGridColumns(next));
  }

  /// Keys are namespaced by view so a state cross-fade can never mix cells
  /// from the two layouts. The ref keeps the real path alongside the key,
  /// which is what range selection needs.
  GlobalKey _keyForFileCell(String path, {required bool grid}) {
    final id = '${grid ? 'grid' : 'list'}:$path';
    return _fileCellKeys
        .putIfAbsent(
          id,
          () => _FileCellRef(path: path, key: GlobalKey()),
        )
        .key;
  }

  void _pruneFileCellKeys() {
    _fileCellKeys.removeWhere((_, ref) => ref.key.currentContext == null);
  }

  void _setHoveredEntry(FileEntry? item) {
    // Content scrolling under a stationary pointer fires enter/exit constantly.
    // Ignore those changes while a gesture is active and skip redundant rebuilds.
    if (_isScrolling) return;
    if (item == null) {
      if (_hoveredEntry == null) return;
      setState(() => _hoveredEntry = null);
      return;
    }
    if (_hoveredEntry?.path == item.path) return;
    setState(() => _hoveredEntry = item);
    _primeThumbFor(item);
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _onPointerDown(PointerDownEvent event) {
    // A second finger (pinch, scroll) must never steal an active range drag.
    if (_dragSelecting && _activePointer != null) return;
    _activePointer = event.pointer;
    _lastPointerPosition = event.position;
  }

  void _onPointerMove(PointerMoveEvent event) {
    if (_dragSelecting && event.pointer != _activePointer) return;
    _lastPointerPosition = event.position;
    if (!_dragSelecting) return;
    _selectAtLastPointer();
    _updateSelectionAutoScroll(event.position);
  }

  void _onPointerUp(PointerEvent event) {
    if (event.pointer != _activePointer) return;
    _activePointer = null;
    _lastPointerPosition = null;
    _dragSelecting = false;
    _dragAnchorIndex = null;
    _dragLastIndex = null;
    _dragBaseSelection = const <String>{};
    _selectionAutoScroller?.stopAutoScroll();
  }

  /// Applies the visible range at the last known pointer position. Reused by
  /// the auto-scroller so content moving under a still finger keeps selecting.
  void _selectAtLastPointer() {
    if (!mounted || !_dragSelecting) return;
    final position = _lastPointerPosition;
    if (position == null) return;
    final path = _pathAtPosition(position);
    if (path == null) return;
    final index = _visibleItems.indexWhere((entry) => entry.path == path);
    if (index < 0 || index == _dragLastIndex) return;
    _dragLastIndex = index;
    _selectRangeTo(index);
  }

  void _updateSelectionAutoScroll(Offset position) {
    if (!_dragSelecting || !mounted) return;
    final scroller = _selectionAutoScroller;
    if (scroller != null && !scroller.scrollable.mounted) {
      _selectionAutoScroller = null;
      return;
    }
    scroller?.startAutoScrollIfNecessary(
      Rect.fromCircle(center: position, radius: _autoScrollEdge),
    );
  }

  void _bindSelectionAutoScroll(String path, Offset position) {
    if (!mounted) return;
    final scrollable = _keyForFileCell(path, grid: _grid)
        .currentContext
        ?.findAncestorStateOfType<ScrollableState>();
    if (scrollable == null || !scrollable.mounted) return;
    final existing = _selectionAutoScroller;
    if (existing?.scrollable == scrollable) {
      _updateSelectionAutoScroll(position);
      return;
    }
    existing?.stopAutoScroll();
    _selectionAutoScroller = EdgeDraggingAutoScroller(
      scrollable,
      velocityScalar: _autoScrollVelocity,
      onScrollViewScrolled: () {
        _selectAtLastPointer();
        // Keep the cached drag target in screen space while the finger rests
        // at the edge; otherwise the helper stops after one increment.
        final position = _lastPointerPosition;
        if (position != null) _updateSelectionAutoScroll(position);
      },
    );
    _updateSelectionAutoScroll(position);
  }

  void _onScaleStart(ScaleStartDetails details) {
    // Cheap early capture when the recognizer happens to accept with two
    // fingers. The common one-finger accept is handled lazily in _onScaleUpdate.
    if (details.pointerCount == 2) {
      // Density is a grid concept; make the pinch visible even when the user
      // is currently in the compact list.
      _setGrid(true);
      _pinchBaseColumns = _renderColumnsFor(_gridContentWidth()).toDouble();
    }
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (details.pointerCount < 2 || _dragSelecting) return;
    var base = _pinchBaseColumns;
    if (base == null) {
      // Density is a grid concept; make the pinch visible even when the user
      // starts from the compact list. Switch before capturing the base so the
      // list -> grid transition is part of the same gesture.
      _setGrid(true);
      base = _renderColumnsFor(_gridContentWidth()).toDouble();
      _pinchBaseColumns = base;
    }
    if (!base.isFinite || base <= 0) return;
    final scale = details.scale;
    // Interactive pinching is inverted relative to layout density: fingers
    // coming together (scale < 1) reveal more columns, spreading shows fewer.
    if (!scale.isFinite || scale <= 0) return;
    final columns = NexaGridLayout.columnsFor(base, scale);
    if (columns == _renderColumnsFor(_gridContentWidth())) return;
    _applyGridColumns(columns, focalY: details.localFocalPoint.dy);
    AppHaptics.selection();
  }

  void _onScaleEnd(ScaleEndDetails details) {
    final base = _pinchBaseColumns;
    _pinchBaseColumns = null;
    if (base == null) return;
    unawaited(_saveGridColumns(_gridColumns));
  }

  /// Changes the grid density while keeping the row under the fingers in
  /// place.
  ///
  /// The tile extent and the grid's top edge are measured before the rebuild.
  /// After the new delegate has laid out, the scroll offset is moved once so
  /// the same row sits under the pinch midpoint again. Nothing else about the
  /// scroll position changes, so the gesture never feels like a jump.
  void _applyGridColumns(int columns, {required double focalY}) {
    final controller = _scrollController;
    final position = controller.hasClients ? controller.position : null;
    final width = _gridContentWidth();
    final previous = _renderColumnsFor(width);
    final oldRowExtent =
        _gridTileMainExtent(width, previous) + AppDimens.space16;
    final newRowExtent =
        _gridTileMainExtent(width, columns) + AppDimens.space16;
    // The header above the grid keeps a fixed extent in content coordinates,
    // so the row index can be derived from the grid's own origin.
    final contentOrigin =
        MediaQuery.paddingOf(context).top + _headerContentExtent(context);
    final oldOffset = position?.pixels ?? 0;

    setState(() {
      _gridColumns = _preferenceFor(columns, width);
      _startDensityResize(previous, columns);
    });

    if (position == null || oldRowExtent <= 0) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !controller.hasClients) return;
      final live = controller.position;
      final target = NexaGridLayout.anchorOffset(
        offset: oldOffset,
        focalOffset: focalY,
        oldRowExtent: oldRowExtent,
        newRowExtent: newRowExtent,
        maxOffset: live.maxScrollExtent,
        contentOrigin: contentOrigin,
      );
      if ((live.pixels - target).abs() <= 0.5) return;
      // Glide to the anchored offset so a column change never reads as a jump.
      final duration = AppMotion.resolve(context, AppMotion.fast);
      if (duration == Duration.zero) {
        live.jumpTo(target);
      } else {
        controller.animateTo(target,
            duration: duration, curve: AppMotion.standard);
      }
    });
  }

  /// Starts the tile-resize transition from the old tile size to the new one.
  ///
  /// The layout has already switched to [next] columns, so each tile starts
  /// scaled by the size ratio and settles to 1.0. Reduced motion leaves the
  /// tiles at their final size with no animation.
  void _startDensityResize(int previous, int next) {
    if (previous == next || !mounted) {
      _densityTileScale = null;
      _densityController.stop();
      return;
    }
    if (AppMotion.reducedMotion(context)) {
      _densityTileScale = null;
      _densityController
        ..stop()
        ..value = 1;
      return;
    }
    final from = (previous / next).clamp(0.5, 2.0).toDouble();
    _densityTileScale = Tween<double>(begin: from, end: 1).animate(
      CurvedAnimation(parent: _densityController, curve: AppMotion.standard),
    );
    _densityController.forward(from: 0);
  }

  String? _pathAtPosition(Offset globalPosition) {
    String? hitPath;
    final stale = <String>[];
    for (final entry in _fileCellKeys.entries) {
      final renderObject = entry.value.key.currentContext?.findRenderObject();
      if (renderObject is! RenderBox ||
          !renderObject.attached ||
          !renderObject.hasSize) {
        stale.add(entry.key);
        continue;
      }
      final rect = renderObject.localToGlobal(Offset.zero) & renderObject.size;
      if (rect.contains(globalPosition)) hitPath = entry.value.path;
    }
    for (final path in stale) {
      _fileCellKeys.remove(path);
    }
    return hitPath;
  }

  void _beginDragSelection(String path) {
    final visible = _visibleItems;
    final anchor = visible.indexWhere((entry) => entry.path == path);
    if (anchor < 0) return;
    if (!_selecting) {
      AppHaptics.impact();
      _dragBaseSelection = <String>{path};
      setState(() {
        _selecting = true;
        _selected
          ..clear()
          ..addAll(_dragBaseSelection);
      });
      widget.onSelectionChanged?.call(true);
    } else {
      _dragBaseSelection = Set<String>.from(_selected);
    }
    _dragAnchorIndex = anchor;
    _dragSelecting = true;
    final pointer = _lastPointerPosition;
    final activePointer = _activePointer;
    if (pointer != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_dragSelecting || _activePointer != activePointer) {
          return;
        }
        _bindSelectionAutoScroll(path, pointer);
      });
    }
    final hit = _pathAtPosition(_lastPointerPosition ?? Offset.zero);
    final target =
        hit == null ? anchor : visible.indexWhere((entry) => entry.path == hit);
    final resolved = target < 0 ? anchor : target;
    _dragLastIndex = resolved;
    _selectRangeTo(resolved);
  }

  void _selectRangeTo(int index) {
    final anchor = _dragAnchorIndex;
    if (anchor == null) return;
    final visible = _visibleItems;
    if (index < 0 || index >= visible.length) return;
    final start = index < anchor ? index : anchor;
    final end = index < anchor ? anchor : index;
    final next = <String>{..._dragBaseSelection};
    for (var i = start; i <= end; i++) {
      next.add(visible[i].path);
    }
    if (next.length == _selected.length && next.every(_selected.contains)) {
      return;
    }
    setState(() {
      _selected
        ..clear()
        ..addAll(next);
    });
    AppHaptics.selection();
  }

  void _toggleSelect(String path) {
    AppHaptics.selection();
    setState(() {
      if (_selected.contains(path)) {
        _selected.remove(path);
      } else {
        _selected.add(path);
      }
    });
  }

  void _exitSelection() {
    setState(() {
      _selecting = false;
      _selected.clear();
      _dragLastIndex = null;
    });
    widget.onSelectionChanged?.call(false);
  }

  void _toggleSelectAll() {
    AppHaptics.selection();
    final visible = _visibleItems;
    setState(() {
      final allVisibleSelected = visible.isNotEmpty &&
          visible.every((entry) => _selected.contains(entry.path));
      if (allVisibleSelected) {
        _selected.removeAll(visible.map((entry) => entry.path));
      } else {
        _selected.addAll(visible.map((entry) => entry.path));
      }
      _selecting = _selected.isNotEmpty;
    });
    widget.onSelectionChanged?.call(_selecting);
  }

  void _ensureSelecting() {
    if (_selecting) return;
    AppHaptics.impact();
    setState(() => _selecting = true);
    widget.onSelectionChanged?.call(true);
  }

  void _selectAllVisible() {
    final visible = _visibleItems;
    if (visible.isEmpty) return;
    _ensureSelecting();
    _dragBaseSelection = const <String>{};
    _dragAnchorIndex = 0;
    _keyboardAnchorIndex = 0;
    _keyboardExtentIndex = visible.length - 1;
    setState(() {
      _selected
        ..clear()
        ..addAll(visible.map((entry) => entry.path));
    });
    AppHaptics.selection();
  }

  void _selectAllFromHere() {
    final visible = _visibleItems;
    if (visible.isEmpty) return;
    final anchor = _dragAnchorIndex ?? _keyboardAnchorIndex;
    final start = anchor.clamp(0, visible.length - 1);
    _ensureSelecting();
    _dragBaseSelection = const <String>{};
    _dragAnchorIndex = start;
    _keyboardAnchorIndex = start;
    _keyboardExtentIndex = visible.length - 1;
    _selectRangeTo(visible.length - 1);
  }

  void _startRangeSelection(int anchor, {Set<String>? base}) {
    if (anchor < 0) return;
    _ensureSelecting();
    _dragAnchorIndex = anchor;
    _keyboardAnchorIndex = anchor;
    _keyboardExtentIndex = anchor;
    _dragBaseSelection =
        base == null ? const <String>{} : Set<String>.from(base);
  }

  /// A grid row is as wide as the rendered grid; a list row is one item.
  int get _verticalStep => _grid ? _renderColumnsFor(_gridContentWidth()) : 1;

  void _moveKeyboardSelection(int delta, {required bool extend}) {
    if (_shortcutsBlocked()) return;
    final visible = _visibleItems;
    if (visible.isEmpty) return;
    if (!_selecting) _startRangeSelection(0);

    final extent = _keyboardExtentIndex.clamp(0, visible.length - 1);
    final next = (extent + delta).clamp(0, visible.length - 1);
    _keyboardExtentIndex = next;
    if (!extend) {
      _dragBaseSelection = const <String>{};
      _dragAnchorIndex = next;
      _keyboardAnchorIndex = next;
    }
    _selectRangeTo(next);
  }

  /// Ctrl/Cmd toggles a single item; Shift extends from the previous anchor.
  /// A plain tap keeps the existing long-press/tap behavior.
  void _handleEntryTap(FileEntry entry) {
    if (_shortcutsBlocked()) return;
    final toggle = HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    final extend = HardwareKeyboard.instance.isShiftPressed;
    if (!_selecting && !toggle && !extend) {
      _openEntry(entry);
      return;
    }
    final visible = _visibleItems;
    final index = visible.indexWhere((item) => item.path == entry.path);
    if (index < 0) return;

    if (extend) {
      final anchor = (_dragAnchorIndex ?? _keyboardAnchorIndex).clamp(
        0,
        visible.length - 1,
      );
      _ensureSelecting();
      _dragBaseSelection = Set<String>.from(_selected);
      _dragAnchorIndex = anchor;
      _keyboardAnchorIndex = anchor;
      _keyboardExtentIndex = index;
      _selectRangeTo(index);
      return;
    }
    _ensureSelecting();
    _dragAnchorIndex = index;
    _keyboardAnchorIndex = index;
    _keyboardExtentIndex = index;
    _toggleSelect(entry.path);
  }

  bool _shortcutsBlocked() {
    final focus = FocusManager.instance.primaryFocus;
    if (focus == null) return false;
    final focused = focus.context?.widget;
    return focused is EditableText || focused is TextField;
  }

  bool _handleBack() {
    if (_selecting) {
      _exitSelection();
      return true;
    }
    if (_path.isNotEmpty) {
      final slash = _path.lastIndexOf('/');
      _navigateToPath(slash < 0 ? '' : _path.substring(0, slash));
      return true;
    }
    widget.onBackAtRoot?.call();
    return true;
  }

  void _openEntry(FileEntry entry) {
    if (_selecting) {
      _toggleSelect(entry.path);
      return;
    }
    if (entry.isFolder) {
      _navigateToPath(entry.path);
      return;
    }
    _openFile(entry);
  }

  void _openFile(FileEntry entry) {
    FileOpener.open(context, api: widget.api, entry: entry, siblings: _items);
  }

  Future<void> _renameItem(FileEntry entry) async {
    final controller = TextEditingController(text: entry.name);
    final newName = await showNexaSheet<String>(
      context,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NexaSheetHeader(
              title: 'Rename',
              subtitle: entry.isFolder ? 'Folder' : 'File',
              icon: Icons.edit_outlined,
            ),
            const SizedBox(height: AppDimens.space8),
            NexaTextField(
              controller: controller,
              label: 'New name',
              autofocus: true,
              prefixIcon: Icon(
                entry.isFolder
                    ? Icons.folder_outlined
                    : Icons.description_outlined,
              ),
              textInputAction: TextInputAction.done,
              onSubmitted: (v) => Navigator.pop(sheetContext, v.trim()),
            ),
            const SizedBox(height: AppDimens.space16),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: AppDimens.touchTargetLarge,
                    child: OutlinedButton(
                      onPressed: () => Navigator.pop(sheetContext),
                      child: const Text('Cancel'),
                    ),
                  ),
                ),
                const SizedBox(width: AppDimens.space12),
                Expanded(
                  child: SizedBox(
                    height: AppDimens.touchTargetLarge,
                    child: FilledButton(
                      onPressed: () =>
                          Navigator.pop(sheetContext, controller.text.trim()),
                      child: const Text('Rename'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
    controller.dispose();
    if (newName == null || newName.isEmpty) return;
    try {
      await widget.api.rename(entry.path, newName);
      _forgetPaths(<String>[entry.path]);
      await load();
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  Future<void> _moveItems({List<String>? paths}) async {
    final sourcePaths = paths ?? _selected.toList();
    if (sourcePaths.isEmpty) return;
    if (!mounted) return;
    final destination = await FolderPicker.pick(
      context,
      api: widget.api,
      title: 'Move to',
    );
    if (destination == null) return;
    try {
      final moved = await widget.api.batch(
        action: 'move',
        paths: sourcePaths,
        destination: destination,
      );
      _exitSelection();
      _forgetPaths(sourcePaths);
      await load();
      if (!mounted) return;
      final origin = _path;
      NexaUndo.show(
        context,
        'Moved ${sourcePaths.length == 1 ? '1 item' : '${sourcePaths.length} items'}',
        onAction: () async {
          try {
            await widget.api.batch(
              action: 'move',
              paths: moved,
              destination: origin,
            );
            if (mounted) await load();
          } catch (e) {
            if (mounted) _toast('Couldn’t undo the move. $e');
          }
        },
      );
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  Future<void> _copyItems({List<String>? paths}) async {
    final sourcePaths = paths ?? _selected.toList();
    if (sourcePaths.isEmpty) return;
    if (!mounted) return;
    final destination = await FolderPicker.pick(
      context,
      api: widget.api,
      title: 'Copy to',
    );
    if (destination == null) return;
    try {
      await widget.api.batch(
        action: 'copy',
        paths: sourcePaths,
        destination: destination,
      );
      _exitSelection();
      await load();
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  Future<void> _deleteItems({List<String>? paths}) async {
    final sourcePaths = paths ?? _selected.toList();
    if (sourcePaths.isEmpty) return;
    final names = sourcePaths.map((p) => p.split('/').last).join(', ');
    final confirm = await showNexaConfirmation(
      context: context,
      title: 'Move to Trash',
      message: sourcePaths.length == 1
          ? 'Move $names to trash?'
          : 'Move ${sourcePaths.length} items to trash?',
      confirmText: 'Trash',
      icon: Icons.delete_outline_rounded,
    );
    if (confirm != true) return;
    try {
      final trashed = await widget.api.batch(
        action: 'delete',
        paths: sourcePaths,
      );
      _exitSelection();
      _forgetPaths(sourcePaths);
      await load();
      if (!mounted) return;
      NexaUndo.show(
        context,
        sourcePaths.length == 1
            ? 'Moved 1 item to Trash'
            : 'Moved ${sourcePaths.length} items to Trash',
        onAction: () async {
          try {
            await TrashRestore.paths(widget.api, trashed);
            _forgetPaths(trashed);
            if (mounted) await load();
          } catch (e) {
            if (mounted) _toast(e.toString());
          }
        },
      );
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  /// One compact sheet for the two decisions that affect a listing: how it is
  /// ordered and which kinds of items are visible.
  Future<void> _pickSort() async {
    var sort = _sort;
    var filter = _filter;
    await showNexaSheet<void>(
      context,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final scheme = Theme.of(sheetContext).colorScheme;
          return NexaSheetBody(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                NexaSheetHeader(
                  title: 'Sort & filter',
                  subtitle: 'Choose how this folder reads.',
                  trailing: TextButton(
                    onPressed: () => Navigator.pop(sheetContext),
                    child: const Text('Done'),
                  ),
                ),
                const SizedBox(height: AppDimens.space8),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.space16,
                  ),
                  child: Text(
                    'SHOW',
                    style: AppTextStyle.sectionHeader.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                Wrap(
                  spacing: AppDimens.space8,
                  children: [
                    for (final (value, label) in [
                      (_FileFilter.all, 'All'),
                      (_FileFilter.folders, 'Folders'),
                      (_FileFilter.files, 'Files'),
                    ])
                      ChoiceChip(
                        label: Text(label),
                        selected: filter == value,
                        onSelected: (_) => setSheetState(() => filter = value),
                      ),
                  ],
                ),
                const SizedBox(height: AppDimens.space20),
                Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.space16,
                  ),
                  child: Text(
                    'SORT BY',
                    style: AppTextStyle.sectionHeader.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                NexaSurface(
                  level: NexaSurfaceLevel.grouped,
                  radius: AppShape.group,
                  padding: const EdgeInsets.all(3),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < FileSortOrder.values.length; i++) ...[
                        if (i > 0) const SizedBox(height: 3),
                        ClipRRect(
                          borderRadius: AppShape.groupedRowRadius(
                            outerRadius: AppShape.group,
                            padding: const EdgeInsets.all(3),
                            isFirst: i == 0,
                            isLast: i == FileSortOrder.values.length - 1,
                          ),
                          child: Material(
                            color: FileSortOrder.values[i] == sort
                                ? scheme.primaryContainer
                                : scheme.surfaceContainerLow,
                            child: InkWell(
                              onTap: () => setSheetState(
                                () => sort = FileSortOrder.values[i],
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: AppDimens.space16,
                                  vertical: AppDimens.space12,
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      FileSortOrder.values[i] == sort
                                          ? Icons.radio_button_checked_rounded
                                          : Icons
                                              .radio_button_unchecked_rounded,
                                      size: AppDimens.iconSmall,
                                      color: FileSortOrder.values[i] == sort
                                          ? scheme.onPrimaryContainer
                                          : scheme.onSurfaceVariant,
                                    ),
                                    const SizedBox(width: AppDimens.space12),
                                    Expanded(
                                      child: Text(
                                        _sortLabel(FileSortOrder.values[i]),
                                        style:
                                            AppTextStyle.expressiveRow.copyWith(
                                          fontSize: 14.5,
                                          color: FileSortOrder.values[i] == sort
                                              ? scheme.onPrimaryContainer
                                              : scheme.onSurface,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: AppDimens.space8),
              ],
            ),
          );
        },
      ),
    );
    if (!mounted) return;
    setState(() {
      _sort = sort;
      _filter = filter;
      _invalidateListingCache();
    });
  }

  static String _sortLabel(FileSortOrder sort) => switch (sort) {
        FileSortOrder.nameAscending => 'Name (A–Z)',
        FileSortOrder.nameDescending => 'Name (Z–A)',
        FileSortOrder.sizeDescending => 'Size (largest first)',
        FileSortOrder.sizeAscending => 'Size (smallest first)',
        FileSortOrder.modifiedNewest => 'Newest first',
        FileSortOrder.modifiedOldest => 'Oldest first',
      };

  Future<void> _downloadItem(FileEntry entry) async {
    if (_busyDownloads.contains(entry.path)) return;
    setState(() => _busyDownloads.add(entry.path));
    try {
      final result = await _downloads.saveAs(
        remotePath: entry.path,
        fileName: entry.name,
        mimeType: FileKind.mimeFor(name: entry.name, type: 'file'),
      );
      if (!mounted) return;
      if (result == null) {
        _toast('Download cancelled');
      } else {
        _toast('Saved to ${result.location}');
      }
    } on SaveCancelled {
      if (mounted) _toast('Download cancelled');
    } catch (e) {
      if (mounted) _toast(e.toString());
    } finally {
      if (mounted) setState(() => _busyDownloads.remove(entry.path));
    }
  }

  List<FileEntry> get _sorted => _sortedCache ??= _computeSorted();

  void _invalidateListingCache() {
    _sortedCache = null;
    _visibleCache = null;
  }

  /// The current folder listing after the user's type filter is applied.
  /// Cached because drag hit-testing reads it on every auto-scroll frame.
  List<FileEntry> get _visibleItems => _visibleCache ??= filterFileEntries(
      _sorted,
      switch (_filter) {
        _FileFilter.all => FileEntryFilter.all,
        _FileFilter.folders => FileEntryFilter.folders,
        _FileFilter.files => FileEntryFilter.files,
      });

  int get _folderCount => _items.where((entry) => entry.isFolder).length;
  int get _fileCount => _items.where((entry) => !entry.isFolder).length;

  List<FileEntry> _computeSorted() => sortFileEntries(_items, _sort);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _handleBack();
      },
      // Track the whole page so a drag that ends over the contextual bar still
      // stops edge auto-scroll.
      child: Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _onPointerDown,
        onPointerMove: _onPointerMove,
        onPointerUp: _onPointerUp,
        onPointerCancel: _onPointerUp,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Builder(
                builder: (context) => Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(
                      child: Focus(
                        autofocus: true,
                        child: CallbackShortcuts(
                          bindings: {
                            SingleActivator(
                              LogicalKeyboardKey.keyA,
                              control: true,
                            ): _selectAllVisible,
                            SingleActivator(
                              LogicalKeyboardKey.keyA,
                              meta: true,
                            ): _selectAllVisible,
                            SingleActivator(LogicalKeyboardKey.escape): () {
                              if (!_shortcutsBlocked() && _selecting) {
                                _exitSelection();
                              }
                            },
                            SingleActivator(LogicalKeyboardKey.arrowDown): () =>
                                _moveKeyboardSelection(_verticalStep,
                                    extend: false),
                            SingleActivator(
                              LogicalKeyboardKey.arrowDown,
                              shift: true,
                            ): () => _moveKeyboardSelection(_verticalStep,
                                extend: true),
                            SingleActivator(LogicalKeyboardKey.arrowUp): () =>
                                _moveKeyboardSelection(-_verticalStep,
                                    extend: false),
                            SingleActivator(
                              LogicalKeyboardKey.arrowUp,
                              shift: true,
                            ): () => _moveKeyboardSelection(-_verticalStep,
                                extend: true),
                            SingleActivator(LogicalKeyboardKey.arrowRight):
                                () => _moveKeyboardSelection(1, extend: false),
                            SingleActivator(
                              LogicalKeyboardKey.arrowRight,
                              shift: true,
                            ): () => _moveKeyboardSelection(1, extend: true),
                            SingleActivator(LogicalKeyboardKey.arrowLeft): () =>
                                _moveKeyboardSelection(-1, extend: false),
                            SingleActivator(
                              LogicalKeyboardKey.arrowLeft,
                              shift: true,
                            ): () => _moveKeyboardSelection(-1, extend: true),
                          },
                          child: DropTarget(
                            enable: !_selecting,
                            onDragEntered: (_) =>
                                setState(() => _dropHovering = true),
                            onDragExited: (_) =>
                                setState(() => _dropHovering = false),
                            onDragDone: (details) {
                              setState(() => _dropHovering = false);
                              unawaited(_handleDroppedFiles(details.files));
                            },
                            child: Stack(
                              children: [
                                Positioned.fill(
                                  child: GestureDetector(
                                    onScaleStart: _onScaleStart,
                                    onScaleUpdate: _onScaleUpdate,
                                    onScaleEnd: _onScaleEnd,
                                    child: NotificationListener<
                                        ScrollNotification>(
                                      onNotification: (notification) {
                                        // Key pruning and hover previews are not
                                        // frame work: do them once per gesture,
                                        // never on every scroll update.
                                        if (notification
                                            is ScrollStartNotification) {
                                          if (_hoveredEntry != null) {
                                            setState(
                                                () => _hoveredEntry = null);
                                          }
                                          _isScrolling = true;
                                        } else if (notification
                                            is ScrollEndNotification) {
                                          _isScrolling = false;
                                          _pruneFileCellKeys();
                                        }
                                        return false;
                                      },
                                      child: _body(),
                                    ),
                                  ),
                                ),
                                if (_hoveredEntry != null &&
                                    !_dropHovering &&
                                    MediaQuery.sizeOf(context).width >= 900)
                                  Positioned(
                                    right: AppDimens.space16,
                                    top: AppDimens.space16,
                                    child: IgnorePointer(
                                      child: _HoverPreview(
                                        entry: _hoveredEntry!,
                                        thumbnail: _thumbFor(_hoveredEntry!),
                                      ),
                                    ),
                                  ),
                                if (_dropHovering)
                                  Positioned.fill(
                                    child: IgnorePointer(
                                      child: Padding(
                                        padding: const EdgeInsets.all(
                                            AppDimens.space16),
                                        child: NexaSurface(
                                          level: NexaSurfaceLevel.floating,
                                          radius: AppDimens.radiusMedium,
                                          child: Center(
                                            child: Semantics(
                                              label: 'Drop files to upload',
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  const Icon(
                                                    Icons.cloud_upload_outlined,
                                                  ),
                                                  const SizedBox(
                                                    width: AppDimens.space12,
                                                  ),
                                                  Flexible(
                                                    child: Text(
                                                      'Drop to upload to ${_path.isEmpty ? 'My files' : _path}',
                                                      style: AppTextStyle
                                                          .titleSmall,
                                                      overflow:
                                                          TextOverflow.ellipsis,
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
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            NexaRevealBar(
              visible: _selecting,
              child: NexaActionBar(
                aboveFloatingNav: true,
                leading: IconButton(
                  tooltip: 'Cancel selection',
                  onPressed: _exitSelection,
                  style: IconButton.styleFrom(
                    backgroundColor: scheme.surfaceContainerHighest,
                    foregroundColor: scheme.onSurface,
                  ),
                  icon: const Icon(Icons.close_rounded),
                ),
                title: Format.count(_selected.length, 'item'),
                titleWidget: AnimatedSwitcher(
                  duration: AppMotion.resolve(context, AppMotion.fast),
                  switchInCurve:
                      AppMotion.curveFor(context, AppMotion.standard),
                  switchOutCurve:
                      AppMotion.curveFor(context, AppMotion.standard),
                  child: Text(
                    Format.count(_selected.length, 'item'),
                    key: ValueKey(_selected.length),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.titleMedium.copyWith(
                      color: Theme.of(context).colorScheme.onSurface,
                    ),
                  ),
                ),
                actions: [
                  NexaActionItem(
                    icon: _visibleItems.isNotEmpty &&
                            _visibleItems.every(
                              (entry) => _selected.contains(entry.path),
                            )
                        ? Icons.deselect_rounded
                        : Icons.select_all_rounded,
                    label: _visibleItems.isNotEmpty &&
                            _visibleItems.every(
                              (entry) => _selected.contains(entry.path),
                            )
                        ? 'Clear'
                        : 'Select all',
                    onTap: _toggleSelectAll,
                  ),
                  NexaActionItem(
                    icon: Icons.playlist_add_rounded,
                    label: 'From here',
                    onTap: _selectAllFromHere,
                  ),
                  NexaActionItem(
                    icon: Icons.delete_outline_rounded,
                    label: 'Trash',
                    color: Theme.of(context).colorScheme.error,
                    onTap: () => _deleteItems(),
                  ),
                  NexaActionItem(
                    icon: Icons.drive_file_move_outlined,
                    label: 'Move',
                    onTap: () => _moveItems(),
                  ),
                  NexaActionItem(
                    icon: Icons.copy_rounded,
                    label: 'Copy',
                    onTap: () => _copyItems(),
                  ),
                  NexaActionItem(
                    icon: Icons.share_outlined,
                    label: 'Share',
                    onTap: () => _shareSelected(),
                  ),
                  NexaActionItem(
                    icon: Icons.download_outlined,
                    label: 'Save',
                    onTap: () => _downloadSelected(),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _downloadSelected() async {
    final entries = _items.where((e) => _selected.contains(e.path)).toList();
    if (entries.isEmpty) return;
    if (entries.length == 1) {
      _exitSelection();
      await _downloadItem(entries.first);
      return;
    }
    final destination = await _downloads.pickBatchDestination();
    if (destination == null) return;
    if (!mounted) return;
    final cancel = CancelToken();
    final outcome = await showDialog<BatchSaveResult>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _BatchDownloadDialog(
        items: [
          for (final e in entries) (remotePath: e.path, fileName: e.name),
        ],
        directory: destination,
        downloads: _downloads,
        cancel: cancel,
      ),
    );
    if (!mounted || outcome == null) return;
    _exitSelection();
    if (outcome.cancelled) {
      _toast('Download stopped after ${outcome.saved} file(s).');
    } else if (outcome.failures.isEmpty) {
      _toast('Saved ${outcome.saved} file(s) to ${outcome.directory}');
    } else {
      _toast(
        'Saved ${outcome.saved} of ${outcome.saved + outcome.failures.length}. '
        '${outcome.failures.length} failed.',
      );
    }
  }

  Future<void> _shareSelected() async {
    final entries = _items.where((e) => _selected.contains(e.path)).toList();
    if (entries.isEmpty) return;
    await showNexaFormSheet<void>(
      context,
      builder: (_) => FileShareSheet(api: widget.api, files: entries),
    );
    if (mounted) _exitSelection();
  }

  /// The exact chrome height for the current folder state. The filter and
  /// breadcrumb rows only exist in some states; reserving the maximum left a
  /// dead band on the root folder and clipped the chrome in subfolders.
  double _headerContentExtent(BuildContext context) {
    if (_selecting) {
      final subtitle = _path.isEmpty
          ? 'Drag across items to select · Tap to refine'
          : 'Back to My files';
      return nexaHeaderContentExtent(
        context,
        title: Format.count(_selected.length, 'item'),
        subtitle: subtitle,
        leading: null,
        action: null,
        actions: null,
        largeTitle: true,
        titleStyle: AppTextStyle.expressiveTitle,
        titleMaxLines: 1,
        subtitleMaxLines: 2,
        trailingExtent: AppDimens.touchTarget,
        textWidth:
            _layoutWidth() - AppDimens.pageMargin * 2 - AppDimens.touchTarget,
        topPadding: AppDimens.space20,
        bottomPadding: AppDimens.space8,
      );
    }
    // _ViewArea: measured title block (title, subtitle and the 48dp action
    // row) with 20 top + 8 bottom. The earlier fixed 56dp title block
    // overflowed as soon as text scale grew.
    final trailingExtent = 2 * AppDimens.touchTarget;
    var extent = nexaHeaderContentExtent(
      context,
      title: _path.isEmpty ? 'My files' : _path.split('/').last,
      subtitle: _path.isEmpty
          ? 'Your private cloud'
          : Format.count(_items.length, 'item'),
      leading: null,
      action: null,
      actions: null,
      largeTitle: true,
      titleStyle: AppTextStyle.expressiveTitle,
      titleMaxLines: 1,
      subtitleMaxLines: 1,
      trailingExtent: trailingExtent,
      textWidth: _layoutWidth() - AppDimens.pageMargin * 2 - trailingExtent,
      topPadding: AppDimens.space20,
      bottomPadding: AppDimens.space8,
    );
    if (!_selecting && _searchExpanded) {
      extent += AppDimens.space8 + AppDimens.touchTargetLarge;
    }
    if (!_selecting && _path.isNotEmpty) {
      extent += AppDimens.touchTarget;
    }
    if (!_selecting && !_loading && _error == null && _items.isNotEmpty) {
      extent += AppDimens.touchTarget;
    }
    return extent;
  }

  Widget _headerSliver() => NexaScrollAwareHeader(
        initialContentExtent: _headerContentExtent(context),
        backgroundColor: Theme.of(context).colorScheme.surface,
        header: Center(
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: AppDimens.contentMaxWidth),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _ViewArea(
                  title: _path.isEmpty ? 'My files' : _path.split('/').last,
                  subtitle: _path.isEmpty
                      ? 'Your private cloud'
                      : Format.count(_items.length, 'item'),
                  selecting: _selecting,
                  selectedCount: _selected.length,
                  accent: Theme.of(context).colorScheme.primary,
                  onBackToRoot:
                      _path.isEmpty ? null : () => _navigateToPath(''),
                  onExitSelection: _exitSelection,
                  onToggleView: () => _setGrid(!_grid),
                  onLargerTiles: _grid &&
                          _renderColumnsFor(_gridContentWidth()) >
                              NexaGridLayout.minColumns
                      ? () => _setGridColumns(
                            _renderColumnsFor(_gridContentWidth()) - 1,
                          )
                      : null,
                  onSmallerTiles: _grid &&
                          _renderColumnsFor(_gridContentWidth()) <
                              NexaGridLayout.maxColumns
                      ? () => _setGridColumns(
                            _renderColumnsFor(_gridContentWidth()) + 1,
                          )
                      : null,
                  isGrid: _grid,
                  onNewFolder: _selecting ? null : _createFolder,
                  onUpload: _selecting ? null : _pickAndUpload,
                  onUploadFolder: _selecting ? null : _pickAndUploadFolder,
                  onSearch: _selecting
                      ? null
                      : (query) => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => SearchScreen(
                                api: widget.api,
                                initialQuery: query,
                              ),
                            ),
                          ),
                  onSort: _selecting ? null : _pickSort,
                  onRefresh: load,
                  searchExpanded: _searchExpanded,
                  onSearchExpandedChanged: (expanded) {
                    setState(() => _searchExpanded = expanded);
                  },
                  onScan: _selecting
                      ? null
                      : () => Navigator.of(context)
                              .push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  ScannerScreen(api: widget.api, folder: _path),
                            ),
                          )
                              .then((saved) {
                            if (saved == true) load();
                          }),
                ),
                // These rows are part of the header's fixed extent. Mounting them
                // only when they apply keeps the chrome height exact; an animated
                // hide would temporarily overlap rows inside the fixed sliver.
                if (!_selecting && _path.isNotEmpty)
                  _Breadcrumb(
                    path: _path,
                    accent: Theme.of(context).colorScheme.primary,
                    onBreadcrumb: (p) => _navigateToPath(p),
                  ),
                if (!_selecting &&
                    !_loading &&
                    _error == null &&
                    _items.isNotEmpty)
                  _FileFilterBar(
                    selected: _filter,
                    folderCount: _folderCount,
                    fileCount: _fileCount,
                    onChanged: (value) {
                      _invalidateListingCache();
                      setState(() => _filter = value);
                    },
                  ),
              ],
            ),
          ),
        ),
      );

  /// The listing and its chrome share one scroll view. The floating header is
  /// its first sliver; content never reserves a separate header slot.
  Widget _body() => NexaStateSwitcher(
        stateKey: ValueKey(_bodyState),
        child: Center(
          child: ConstrainedBox(
            constraints:
                const BoxConstraints(maxWidth: AppDimens.contentMaxWidth),
            child: NexaHeaderSnapScrollView(
              headerExtent: MediaQuery.paddingOf(context).top +
                  _headerContentExtent(context),
              controller: _scrollController,
              onRefresh: load,
              physics: AppMotion.elasticScrollPhysics,
              slivers: [
                _headerSliver(),
                ..._contentSlivers(),
              ],
            ),
          ),
        ),
      );

  /// A stable identity for whichever body state is showing.
  String get _bodyState => _loading
      ? 'loading'
      : _error != null
          ? 'error'
          : _items.isEmpty
              ? 'empty'
              : _visibleItems.isEmpty
                  ? 'filtered-empty:${_filter.name}'
                  : 'content:${_filter.name}';

  List<Widget> _contentSlivers() {
    // The shell already publishes pill-inclusive clearance through MediaQuery.
    // Adding the pill height again left a dead strip between the last row and
    // the navigation. Standalone windows still get a calm minimum gutter.
    final bottomClearance = MediaQuery.paddingOf(context).bottom;
    // Reserve the selection bar's footprint so the last row can always scroll
    // clear of the toolbar; compact phone bars are taller because they wrap.
    final selectionBarExtent = _selecting
        ? (MediaQuery.sizeOf(context).width < 400 ? 172.0 : 124.0)
        : 0.0;
    final bottomPadding = (bottomClearance > AppDimens.space24
            ? bottomClearance
            : AppDimens.space24) +
        selectionBarExtent;

    if (_loading) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(
              AppDimens.pageMargin,
              AppDimens.space16,
              AppDimens.pageMargin,
              0,
            ),
            child: const NexaSkeletonList(
              itemCount: 5,
              height: AppDimens.listHeightHero,
              showLeading: true,
              showTrailing: true,
            ),
          ),
        ),
        SliverToBoxAdapter(child: SizedBox(height: bottomPadding)),
      ];
    }

    if (_error != null) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppDimens.pageMargin,
              AppDimens.space16,
              AppDimens.pageMargin,
              bottomPadding,
            ),
            child: _FilesStatePanel(
              icon: Icons.cloud_off_rounded,
              title: 'That folder didn’t load',
              message:
                  'Can’t reach NexaDrive. Check your connection and try again.',
              primaryLabel: 'Retry',
              primaryIcon: Icons.refresh_rounded,
              onPrimary: load,
            ),
          ),
        ),
      ];
    }

    if (_items.isEmpty) {
      return [
        SliverToBoxAdapter(
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              AppDimens.pageMargin,
              AppDimens.space16,
              AppDimens.pageMargin,
              bottomPadding,
            ),
            child: _FilesStatePanel(
              icon: _path.isEmpty
                  ? Icons.cloud_upload_outlined
                  : Icons.folder_open_rounded,
              title: _path.isEmpty
                  ? 'Your cloud is empty'
                  : 'This folder is empty',
              message: _path.isEmpty
                  ? 'Start by adding files or creating a folder. Your private cloud is ready when you are.'
                  : 'Upload files here, or create a folder to keep this space organised.',
              primaryLabel: 'Upload files',
              primaryIcon: Icons.upload_rounded,
              onPrimary: _pickAndUpload,
              secondaryLabel: 'New folder',
              secondaryIcon: Icons.create_new_folder_outlined,
              onSecondary: _createFolder,
            ),
          ),
        ),
      ];
    }

    final sorted = _visibleItems;
    if (sorted.isEmpty) {
      final noun = _filter == _FileFilter.folders ? 'folders' : 'files';
      return [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Center(
            child: _FilesStatePanel(
              icon: Icons.filter_alt_off_rounded,
              title: 'No $noun in this view',
              message: 'Change the filter to see the rest of this folder.',
              primaryLabel: 'Show all items',
              primaryIcon: Icons.filter_list_rounded,
              onPrimary: () {
                _invalidateListingCache();
                setState(() => _filter = _FileFilter.all);
              },
            ),
          ),
        ),
      ];
    }

    if (_grid) {
      final columns = _renderColumnsFor(_gridContentWidth());
      const crossSpacing = AppDimens.space12;
      final tileExtent = _gridTileMainExtent(_gridContentWidth(), columns);
      return [
        SliverPadding(
          padding: EdgeInsets.fromLTRB(
            AppDimens.pageMargin,
            AppDimens.space8,
            AppDimens.pageMargin,
            bottomPadding,
          ),
          sliver: SliverGrid.builder(
            gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: columns,
              mainAxisSpacing: AppDimens.space16,
              crossAxisSpacing: crossSpacing,
              mainAxisExtent: tileExtent,
            ),
            itemCount: sorted.length,
            itemBuilder: (context, index) {
              final entry = sorted[index];
              // Sliver grids build only visible (and cache-extent) items, so
              // this starts each picture's preview the first time its tile
              // scrolls into view.
              _primeThumbFor(entry);
              final tile = NexaElasticPress(
                child: NexaFileGridTile(
                  key: _keyForFileCell(entry.path, grid: true),
                  entry: entry,
                  thumbnail: _thumbFor(entry),
                  selected: _selected.contains(entry.path),
                  selecting: _selecting,
                  onTap: _handleEntryTap,
                  onLongPress: () => _beginDragSelection(entry.path),
                  onSecondaryTap: (item) => _showFileMenu(context, item),
                  onHoverEnter: _setHoveredEntry,
                  onHoverExit: () => _setHoveredEntry(null),
                ),
              );
              final scale = _densityTileScale;
              return scale == null
                  ? tile
                  : ScaleTransition(scale: scale, child: tile);
            },
          ),
        ),
      ];
    }

    final folders = sorted.where((e) => e.isFolder).toList();
    final files = sorted.where((e) => !e.isFolder).toList();
    final sections = <(String, List<FileEntry>)>[
      if (folders.isNotEmpty) ('Folders', folders),
      if (files.isNotEmpty) ('Files', files),
    ];

    final slivers = <Widget>[
      const SliverToBoxAdapter(child: SizedBox(height: AppDimens.space4)),
    ];
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final folderTint =
        dark ? AppColors.folderOchreDark : AppColors.folderOchreLight;
    for (var sectionIndex = 0; sectionIndex < sections.length; sectionIndex++) {
      final section = sections[sectionIndex];
      final folderSection = section.$1 == 'Folders';
      if (sectionIndex > 0) {
        // A deliberate pause between the folder and file collections keeps
        // the two identities from blurring into one long list.
        slivers.add(
          const SliverToBoxAdapter(child: SizedBox(height: AppDimens.space8)),
        );
      }
      slivers.add(
        SliverPersistentHeader(
          pinned: true,
          delegate: _StickyHeaderDelegate(
            child: Material(
              color: scheme.surface,
              child: _GroupHeader(
                section.$1,
                count: section.$2.length,
                folder: folderSection,
              ),
            ),
          ),
        ),
      );
      // Rows that belong together sit in one continuous surface: a 28 dp
      // outer shape, transparent rows and a quiet 3 dp inset seam between
      // rows. The folder group carries a very light ochre surround so the
      // two collections separate without adding a second card style.
      final surfaceTint = folderSection
          ? folderTint.withValues(alpha: dark ? 0.10 : 0.07)
          : null;
      final outerColor = surfaceTint == null
          ? scheme.surfaceContainer
          : Color.alphaBlend(surfaceTint, scheme.surfaceContainer);
      final seamColor = surfaceTint == null
          ? scheme.surfaceContainerLow
          : Color.alphaBlend(surfaceTint, scheme.surfaceContainerLow);
      slivers.add(
        SliverPadding(
          padding: const EdgeInsets.symmetric(
            horizontal: AppDimens.pageMargin,
          ),
          sliver: DecoratedSliver(
            decoration: BoxDecoration(
              color: outerColor,
              borderRadius: BorderRadius.circular(AppShape.group),
            ),
            sliver: SliverPadding(
              padding: const EdgeInsets.all(3),
              sliver: SliverList.separated(
                itemCount: section.$2.length,
                itemBuilder: (context, index) {
                  final entry = section.$2[index];
                  _primeThumbFor(entry);
                  final selected = _selected.contains(entry.path);
                  return ClipRRect(
                    borderRadius: AppShape.groupedRowRadius(
                      outerRadius: AppShape.group,
                      padding: const EdgeInsets.all(3),
                      isFirst: index == 0,
                      isLast: index == section.$2.length - 1,
                    ),
                    child: NexaElasticPress(
                      scale: false,
                      tintColor: scheme.primaryContainer,
                      child: NexaFileTile(
                        key: _keyForFileCell(entry.path, grid: false),
                        entry: entry,
                        thumbnail: _thumbFor(entry),
                        grouped: true,
                        selected: selected,
                        selecting: _selecting,
                        onTap: _handleEntryTap,
                        onLongPress: () => _beginDragSelection(entry.path),
                        onSecondaryTap: (item) => _showFileMenu(context, item),
                        onHoverEnter: _setHoveredEntry,
                        onHoverExit: () => _setHoveredEntry(null),
                        onSelectToggle: () => _toggleSelect(entry.path),
                        trailing: _selecting
                            ? null
                            : IconButton(
                                tooltip: 'More options',
                                icon: Icon(
                                  Icons.more_horiz_rounded,
                                  color: scheme.onSurfaceVariant,
                                ),
                                onPressed: () => _showFileMenu(context, entry),
                              ),
                      ),
                    ),
                  );
                },
                separatorBuilder: (context, index) => Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: AppDimens.rowInset,
                  ),
                  child: SizedBox(
                    height: 3,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: seamColor,
                        borderRadius: BorderRadius.circular(AppShape.pill),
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
    slivers.add(SliverToBoxAdapter(child: SizedBox(height: bottomPadding)));
    return slivers;
  }

  void _showFileMenu(BuildContext context, FileEntry entry) {
    showNexaSheet<void>(
      context,
      builder: (sheetContext) => NexaSheetBody(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            NexaSheetHeader(
              title: entry.name,
              subtitle: entry.isFolder || entry.size == null
                  ? FileKind.label(entry.category)
                  : '${FileKind.label(entry.category)} · ${Format.bytes(entry.size)}',
            ),
            const SizedBox(height: AppDimens.space8),
            NexaSheetActionGroup(
              children: [
                NexaSheetAction(
                  icon: Icons.info_outline_rounded,
                  title: 'Properties',
                  onTap: () {
                    Navigator.pop(sheetContext);
                    showNexaFormSheet<void>(
                      context,
                      builder: (_) =>
                          FilePropertiesSheet(entry: entry, api: widget.api),
                    );
                  },
                ),
                NexaSheetAction(
                  icon: Icons.share_outlined,
                  title: 'Share',
                  onTap: () {
                    Navigator.pop(sheetContext);
                    showNexaFormSheet<void>(
                      context,
                      builder: (_) =>
                          FileShareSheet(api: widget.api, files: [entry]),
                    );
                  },
                ),
                if (!entry.isFolder)
                  NexaSheetAction(
                    icon: Icons.download_outlined,
                    title: 'Download',
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _downloadItem(entry);
                    },
                  ),
                if (entry.isFolder)
                  NexaSheetAction(
                    icon: Icons.drive_file_move_outlined,
                    title: 'Move',
                    onTap: () {
                      Navigator.pop(sheetContext);
                      _moveItems(paths: [entry.path]);
                    },
                  ),
                NexaSheetAction(
                  icon: Icons.edit_outlined,
                  title: 'Rename',
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _renameItem(entry);
                  },
                ),
                NexaSheetAction(
                  icon: Icons.delete_outline_rounded,
                  title: 'Move to Trash',
                  destructive: true,
                  onTap: () {
                    Navigator.pop(sheetContext);
                    _deleteItems(paths: [entry.path]);
                  },
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

enum _FileHeaderAction {
  refresh,
  newFolder,
  uploadFiles,
  uploadFolder,
  scan,
  sort,
  toggleView,
  largerTiles,
  smallerTiles,
}

/// The compact file-browser toolbar. Upload, search and overflow actions share
/// the title row so the page starts with one coherent control group instead
/// of an oversized upload row floating below a separate header.
/// My files toolbar. The title and overflow stay on their own row; Search
/// and Upload share a single compact action row below it.
class _ViewArea extends StatefulWidget {
  final String title;
  final String subtitle;
  final bool selecting;
  final int selectedCount;
  final Color accent;
  final VoidCallback? onBackToRoot;
  final VoidCallback onExitSelection;
  final VoidCallback onToggleView;
  final VoidCallback? onLargerTiles;
  final VoidCallback? onSmallerTiles;
  final bool isGrid;
  final VoidCallback? onNewFolder;
  final VoidCallback? onUpload;
  final VoidCallback? onUploadFolder;
  final ValueChanged<String>? onSearch;
  final VoidCallback? onScan;
  final VoidCallback? onSort;
  final VoidCallback? onRefresh;
  final bool searchExpanded;
  final ValueChanged<bool> onSearchExpandedChanged;

  const _ViewArea({
    required this.title,
    required this.subtitle,
    required this.selecting,
    required this.selectedCount,
    required this.accent,
    this.onBackToRoot,
    required this.onExitSelection,
    required this.onToggleView,
    this.onLargerTiles,
    this.onSmallerTiles,
    required this.isGrid,
    this.onNewFolder,
    this.onUpload,
    this.onUploadFolder,
    this.onSearch,
    this.onScan,
    this.onSort,
    this.onRefresh,
    required this.searchExpanded,
    required this.onSearchExpandedChanged,
  });

  @override
  State<_ViewArea> createState() => _ViewAreaState();
}

class _ViewAreaState extends State<_ViewArea> {
  final SearchController _searchController = SearchController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  /// The overflow menu uses the shared action-menu presentation: a grouped
  /// sheet on phones and a compact anchored menu on a desktop window.
  Future<void> _openHeaderMenu(BuildContext anchorContext) async {
    final w = widget;
    final groups = <List<NexaMenuEntry<_FileHeaderAction>>>[
      const [
        NexaMenuEntry(
          value: _FileHeaderAction.refresh,
          icon: Icons.refresh_rounded,
          label: 'Refresh folder',
        ),
      ],
      [
        if (w.onNewFolder != null)
          const NexaMenuEntry(
            value: _FileHeaderAction.newFolder,
            icon: Icons.create_new_folder_outlined,
            label: 'New folder',
          ),
        if (w.onUpload != null)
          const NexaMenuEntry(
            value: _FileHeaderAction.uploadFiles,
            icon: Icons.upload_rounded,
            label: 'Upload files',
          ),
        if (w.onUploadFolder != null)
          const NexaMenuEntry(
            value: _FileHeaderAction.uploadFolder,
            icon: Icons.drive_folder_upload_outlined,
            label: 'Upload folder',
          ),
        if (w.onScan != null)
          const NexaMenuEntry(
            value: _FileHeaderAction.scan,
            icon: Icons.document_scanner_outlined,
            label: 'Scan document',
          ),
      ],
      [
        if (w.onSort != null)
          const NexaMenuEntry(
            value: _FileHeaderAction.sort,
            icon: Icons.sort_rounded,
            label: 'Sort & filter…',
          ),
        NexaMenuEntry(
          value: _FileHeaderAction.toggleView,
          icon: w.isGrid ? Icons.view_list_rounded : Icons.grid_view_rounded,
          label: w.isGrid ? 'List view' : 'Grid view',
        ),
        // Accessible density control: pinch has no keyboard or screen-reader
        // equivalent, so the menu offers two commands instead of a picker.
        if (w.isGrid) ...[
          NexaMenuEntry(
            value: _FileHeaderAction.largerTiles,
            icon: Icons.zoom_out_map_rounded,
            label: 'Larger tiles',
            enabled: w.onLargerTiles != null,
          ),
          NexaMenuEntry(
            value: _FileHeaderAction.smallerTiles,
            icon: Icons.grid_view_rounded,
            label: 'Smaller tiles',
            enabled: w.onSmallerTiles != null,
          ),
        ],
      ],
    ];
    final chosen = await showNexaActionMenu<_FileHeaderAction>(
      context,
      anchorContext: anchorContext,
      groups: groups,
      title: w.title,
      subtitle: 'Folder actions',
    );
    if (!mounted || chosen == null) return;
    switch (chosen) {
      case _FileHeaderAction.refresh:
        w.onRefresh?.call();
        break;
      case _FileHeaderAction.newFolder:
        w.onNewFolder?.call();
        break;
      case _FileHeaderAction.uploadFiles:
        w.onUpload?.call();
        break;
      case _FileHeaderAction.uploadFolder:
        w.onUploadFolder?.call();
        break;
      case _FileHeaderAction.scan:
        w.onScan?.call();
        break;
      case _FileHeaderAction.sort:
        w.onSort?.call();
        break;
      case _FileHeaderAction.toggleView:
        w.onToggleView();
        break;
      case _FileHeaderAction.largerTiles:
        w.onLargerTiles?.call();
        break;
      case _FileHeaderAction.smallerTiles:
        w.onSmallerTiles?.call();
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final widget = this.widget;
    final title = widget.title;
    final subtitle = widget.subtitle;
    final selecting = widget.selecting;
    final selectedCount = widget.selectedCount;
    final accent = widget.accent;
    final onBackToRoot = widget.onBackToRoot;
    final onExitSelection = widget.onExitSelection;
    final onSearch = widget.onSearch;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.pageMargin,
        AppDimens.space20,
        AppDimens.pageMargin,
        AppDimens.space8,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    AnimatedSwitcher(
                      duration: AppMotion.resolve(context, AppMotion.fast),
                      child: Text(
                        selecting ? Format.count(selectedCount, 'item') : title,
                        key: ValueKey(
                          selecting ? 'selection:$selectedCount' : title,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        // Expressive page title: the same voice as the app bar
                        // on every other screen, so Files reads as part of the
                        // same product.
                        style: AppTextStyle.expressiveTitle.copyWith(
                          color: selecting ? accent : scheme.onSurface,
                        ),
                      ),
                    ),
                    if (!selecting)
                      Text(
                        subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTextStyle.bodySmall.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else if (onBackToRoot == null)
                      Text(
                        'Drag across items to select · Tap to refine',
                        style: AppTextStyle.bodySmall.copyWith(
                          color: scheme.onSurfaceVariant,
                        ),
                      )
                    else
                      InkWell(
                        onTap: onBackToRoot,
                        borderRadius: BorderRadius.circular(
                          AppDimens.radiusSmall,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: AppDimens.space6,
                            vertical: AppDimens.space2,
                          ),
                          child: Text(
                            'Back to My files',
                            style: AppTextStyle.labelLarge.copyWith(
                              color: accent,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              if (selecting)
                IconButton.filledTonal(
                  tooltip: 'Cancel selection',
                  onPressed: onExitSelection,
                  style: IconButton.styleFrom(
                    backgroundColor: scheme.surfaceContainerHigh,
                    foregroundColor: scheme.onSurface,
                  ),
                  icon: const Icon(Icons.close_rounded),
                )
              else ...[
                IconButton(
                  tooltip: 'Search files',
                  onPressed: () {
                    widget.onSearchExpandedChanged(!widget.searchExpanded);
                    if (widget.searchExpanded) _searchController.clear();
                  },
                  style: IconButton.styleFrom(
                    backgroundColor: scheme.surfaceContainerHigh,
                    foregroundColor: scheme.onSurface,
                    minimumSize: const Size(
                        AppDimens.touchTarget, AppDimens.touchTarget),
                    padding: EdgeInsets.zero,
                    shape: const StadiumBorder(),
                  ),
                  icon: Icon(widget.searchExpanded
                      ? Icons.close_rounded
                      : Icons.search_rounded),
                ),
                Builder(
                  builder: (anchorContext) => IconButton(
                    tooltip: 'More actions',
                    onPressed: () => _openHeaderMenu(anchorContext),
                    style: IconButton.styleFrom(
                      backgroundColor: scheme.surfaceContainerHigh,
                      foregroundColor: scheme.onSurface,
                      minimumSize: const Size(
                        AppDimens.touchTarget,
                        AppDimens.touchTarget,
                      ),
                      padding: EdgeInsets.zero,
                      shape: const StadiumBorder(),
                    ),
                    icon: const Icon(
                      Icons.more_horiz_rounded,
                      size: AppDimens.iconMedium,
                    ),
                  ),
                ),
              ],
            ],
          ),
          if (!selecting && widget.searchExpanded) ...[
            const SizedBox(height: AppDimens.space8),
            SearchBar(
              controller: _searchController,
              autoFocus: true,
              hintText: 'Search files',
              leading: const Padding(
                padding: EdgeInsets.only(left: AppDimens.space4),
                child: Icon(Icons.search_rounded),
              ),
              trailing: [
                IconButton(
                  tooltip: 'Close search',
                  onPressed: () {
                    widget.onSearchExpandedChanged(false);
                    _searchController.clear();
                  },
                  icon: const Icon(Icons.close_rounded),
                ),
              ],
              onSubmitted: (query) {
                final value = query.trim();
                if (value.isNotEmpty) onSearch?.call(value);
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _FilesStatePanel extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;
  final String primaryLabel;
  final IconData primaryIcon;
  final VoidCallback onPrimary;
  final String? secondaryLabel;
  final IconData? secondaryIcon;
  final VoidCallback? onSecondary;

  const _FilesStatePanel({
    required this.icon,
    required this.title,
    required this.message,
    required this.primaryLabel,
    required this.primaryIcon,
    required this.onPrimary,
    this.secondaryLabel,
    this.secondaryIcon,
    this.onSecondary,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final isConnectionIssue = primaryLabel == 'Retry';

    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 520),
        child: NexaSurface(
          level: NexaSurfaceLevel.grouped,
          radius: AppDimens.radiusCard,
          padding: const EdgeInsets.all(AppDimens.space16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  NexaOrganicShape(
                    kind: NexaOrganicKind.deepFlower,
                    color: isConnectionIssue
                        ? scheme.errorContainer
                        : scheme.secondaryContainer,
                    size: AppDimens.iconHero,
                    sides: 10,
                    child: Icon(
                      icon,
                      size: AppDimens.iconLarge,
                      color: isConnectionIssue
                          ? scheme.onErrorContainer
                          : scheme.onSecondaryContainer,
                    ),
                  ),
                  const SizedBox(width: AppDimens.space16),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (isConnectionIssue) ...[
                          Text(
                            'CONNECTION ISSUE',
                            style: AppTextStyle.labelMedium.copyWith(
                              color: scheme.error,
                            ),
                          ),
                          const SizedBox(height: AppDimens.space4),
                        ],
                        Text(
                          title,
                          style: AppTextStyle.titleLarge.copyWith(
                            color: scheme.onSurface,
                          ),
                        ),
                        const SizedBox(height: AppDimens.space4),
                        Text(
                          message,
                          style: AppTextStyle.bodyMedium.copyWith(
                            color: scheme.onSurfaceVariant,
                            height: 1.35,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppDimens.space16),
              Wrap(
                alignment: WrapAlignment.start,
                spacing: AppDimens.space8,
                runSpacing: AppDimens.space8,
                children: [
                  NexaActionButton(
                    variant: NexaActionVariant.primary,
                    onPressed: onPrimary,
                    icon: primaryIcon,
                    label: primaryLabel,
                  ),
                  if (secondaryLabel != null && onSecondary != null)
                    NexaActionButton(
                      variant: NexaActionVariant.dashed,
                      onPressed: onSecondary,
                      icon: secondaryIcon,
                      label: secondaryLabel,
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _Breadcrumb extends StatelessWidget {
  final String path;
  final Color accent;
  final ValueChanged<String> onBreadcrumb;

  const _Breadcrumb({
    required this.path,
    required this.accent,
    required this.onBreadcrumb,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final parts = path.split('/');
    return SizedBox(
      height: AppDimens.touchTarget,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: AppDimens.pageMargin),
        children: [
          _crumb(scheme, 'My files', '', false, icon: Icons.home_outlined),
          for (var i = 0; i < parts.length; i++) ...[
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppDimens.space2),
              child: Icon(
                Icons.chevron_right_rounded,
                size: AppDimens.iconSmall,
                color: scheme.onSurfaceVariant,
              ),
            ),
            _crumb(
              scheme,
              parts[i],
              parts.sublist(0, i + 1).join('/'),
              i == parts.length - 1,
            ),
          ],
        ],
      ),
    );
  }

  Widget _crumb(
    ColorScheme scheme,
    String label,
    String value,
    bool last, {
    IconData? icon,
  }) {
    return Semantics(
      button: !last,
      label: last ? '$label, current folder' : 'Go to $label',
      child: Material(
        color: last ? scheme.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(AppShape.pill),
        child: InkWell(
          onTap: last ? null : () => onBreadcrumb(value),
          borderRadius: BorderRadius.circular(AppDimens.radiusSmall),
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: AppDimens.touchTarget),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: AppDimens.space8),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: AppDimens.iconSmall, color: accent),
                    const SizedBox(width: AppDimens.space4),
                  ],
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 180),
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: AppTextStyle.chipLabel.copyWith(
                        color: last
                            ? scheme.onPrimaryContainer
                            : scheme.onSurfaceVariant,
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
  }
}

/// A hit-test key plus the file path it belongs to. Keeping them together is
/// what lets a drag resolve a touched cell back into a contiguous path range.
class _FileCellRef {
  final String path;
  final GlobalKey key;

  const _FileCellRef({required this.path, required this.key});
}

class _HoverPreview extends StatelessWidget {
  final FileEntry entry;
  final Uint8List? thumbnail;

  const _HoverPreview({required this.entry, required this.thumbnail});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final cacheWidth =
        (AppDimens.iconTileLarge * MediaQuery.devicePixelRatioOf(context))
            .round();
    return NexaSurface(
      level: NexaSurfaceLevel.floating,
      radius: AppDimens.radiusMedium,
      padding: const EdgeInsets.all(AppDimens.space12),
      child: SizedBox(
        width: 220,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(AppDimens.radiusSmall),
              child: SizedBox(
                width: AppDimens.iconTileLarge,
                height: AppDimens.iconTileLarge,
                child: thumbnail != null
                    ? Image.memory(
                        thumbnail!,
                        width: AppDimens.iconTileLarge,
                        height: AppDimens.iconTileLarge,
                        cacheWidth: cacheWidth,
                        fit: BoxFit.cover,
                      )
                    : entry.isFolder
                        ? NexaFileGlyph.folder(size: AppDimens.iconTileLarge)
                        : NexaFileGlyph(
                            name: entry.name,
                            type: entry.type,
                            size: AppDimens.iconTileLarge,
                          ),
              ),
            ),
            const SizedBox(width: AppDimens.space12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTextStyle.titleSmall.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppDimens.space2),
                  Text(
                    '${FileKind.label(entry.category)} · ${Format.bytes(entry.size)}',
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
    );
  }
}

class _StickyHeaderDelegate extends SliverPersistentHeaderDelegate {
  final Widget child;

  const _StickyHeaderDelegate({required this.child});

  @override
  double get minExtent => 56;

  @override
  double get maxExtent => 56;

  @override
  Widget build(
    BuildContext context,
    double shrinkOffset,
    bool overlapsContent,
  ) =>
      SizedBox.expand(child: child);

  @override
  bool shouldRebuild(covariant _StickyHeaderDelegate oldDelegate) =>
      oldDelegate.child != child;
}

class _GroupHeader extends StatelessWidget {
  final String title;
  final int count;
  final bool folder;

  const _GroupHeader(this.title, {required this.count, this.folder = false});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.rowInset,
        AppDimens.space16,
        AppDimens.rowInset,
        AppDimens.space8,
      ),
      child: Row(
        children: [
          NexaExpressiveBadge(
            icon: folder
                ? Icons.folder_rounded
                : Icons.insert_drive_file_outlined,
            tone: folder ? NexaTone.warm : NexaTone.neutral,
            active: folder,
            size: 32,
            iconSize: AppDimens.iconSmall,
            sides: 10,
          ),
          const SizedBox(width: AppDimens.space10),
          Text(
            title,
            style: AppTextStyle.groupTitle.copyWith(color: scheme.onSurface),
          ),
          const SizedBox(width: AppDimens.space10),
          NexaTonalPill(
            '$count',
            tone: folder ? NexaTone.warm : NexaTone.secondary,
          ),
        ],
      ),
    );
  }
}

class _BatchDownloadDialog extends StatefulWidget {
  final List<BatchItem> items;
  final String directory;
  final DownloadService downloads;
  final CancelToken cancel;

  const _BatchDownloadDialog({
    required this.items,
    required this.directory,
    required this.downloads,
    required this.cancel,
  });

  @override
  State<_BatchDownloadDialog> createState() => _BatchDownloadDialogState();
}

class _BatchDownloadDialogState extends State<_BatchDownloadDialog> {
  int _completed = 0;
  String _current = '';

  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final result = await widget.downloads.saveAllToDirectory(
      items: widget.items,
      directory: widget.directory,
      cancel: widget.cancel,
      onProgress: (completed, total, name) {
        if (!mounted) return;
        setState(() {
          _completed = completed;
          _current = name;
        });
      },
    );
    if (!mounted) return;
    Navigator.of(context).pop(result);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = widget.items.length;
    final fraction = total == 0 ? 0.0 : _completed / total;
    return PopScope(
      canPop: false,
      child: Dialog(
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
            child: Padding(
              padding: const EdgeInsets.all(AppDimens.space24),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Align(
                    alignment: Alignment.centerLeft,
                    child: NexaOrganicShape(
                      kind: NexaOrganicKind.softBurst,
                      color: scheme.tertiaryContainer,
                      size: 60,
                      sides: 10,
                      child: Icon(
                        Icons.download_for_offline_rounded,
                        color: scheme.onTertiaryContainer,
                        size: AppDimens.iconLarge,
                      ),
                    ),
                  ),
                  const SizedBox(height: AppDimens.space16),
                  Text(
                    'Saving files',
                    style: AppTextStyle.title2.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppDimens.space6),
                  Text(
                    '$total ${total == 1 ? 'file' : 'files'} to ${widget.directory}',
                    style: AppTextStyle.bodySmall.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: AppDimens.space20),
                  NexaProgressVisual(
                    value: fraction,
                    style: NexaProgressStyle.segmented,
                    segments: 8,
                    height: 12,
                    semanticLabel: 'Save progress',
                  ),
                  const SizedBox(height: AppDimens.space12),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          _current.isEmpty ? 'Preparing…' : _current,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: AppTextStyle.expressiveRow.copyWith(
                            color: scheme.onSurface,
                            fontSize: 14,
                            height: 18 / 14,
                          ),
                        ),
                      ),
                      const SizedBox(width: AppDimens.space8),
                      Text(
                        '$_completed / $total',
                        style: AppTextStyle.numeric.copyWith(
                          color: scheme.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: AppDimens.space20),
                  SizedBox(
                    height: AppDimens.touchTargetLarge,
                    child: OutlinedButton(
                      onPressed: widget.cancel.cancel,
                      child: const Text('Cancel'),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Compact folder/file filters. Counts always reflect the complete folder,
/// not only the currently selected filter.
class _FileFilterBar extends StatelessWidget {
  final _FileFilter selected;
  final int folderCount;
  final int fileCount;
  final ValueChanged<_FileFilter> onChanged;

  const _FileFilterBar({
    required this.selected,
    required this.folderCount,
    required this.fileCount,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppDimens.pageMargin),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  SizedBox(
                    height: AppDimens.touchTarget,
                    child: FilterChip(
                      label: Text('All ${folderCount + fileCount}'),
                      selected: selected == _FileFilter.all,
                      onSelected: (_) => onChanged(_FileFilter.all),
                      showCheckmark: false,
                    ),
                  ),
                  const SizedBox(width: AppDimens.space6),
                  SizedBox(
                    height: AppDimens.touchTarget,
                    child: FilterChip(
                      label: Text('Folders $folderCount'),
                      selected: selected == _FileFilter.folders,
                      onSelected: (_) => onChanged(_FileFilter.folders),
                      showCheckmark: false,
                    ),
                  ),
                  const SizedBox(width: AppDimens.space6),
                  SizedBox(
                    height: AppDimens.touchTarget,
                    child: FilterChip(
                      label: Text('Files $fileCount'),
                      selected: selected == _FileFilter.files,
                      onSelected: (_) => onChanged(_FileFilter.files),
                      showCheckmark: false,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
