import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import '../../../../core/design/app_colors.dart';
import '../../../../core/design/app_dimensions.dart';
import '../../../../core/design/app_shape.dart';
import '../../../../core/design/app_typography.dart';
import '../../../../core/models/file_entry.dart';
import '../../../../core/utils/file_kind.dart';
import '../../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../../services/cache_policy.dart';
import '../../../services/image_pipeline.dart';
import '../../../services/session.dart';
import '../../../services/timed_flag_set.dart';
import '../../../services/upload_manager.dart';
import '../../navigation/file_opener.dart';
import '../../widgets/nexa_components.dart';
import '../../widgets/nexa_motion.dart';
import '../files/files_screen.dart' show FilesIntent;
import '../transfers/transfers_screen.dart';
import 'storage_insights_screen.dart';

class HomeScreen extends StatefulWidget {
  final Session session;
  final Api api;
  final ValueChanged<int> onNavigate;

  /// Opens My files and asks it to start an action, so "Upload" and
  /// "New folder" do what they say.
  final ValueChanged<FilesIntent>? onFilesIntent;

  const HomeScreen({
    super.key,
    required this.session,
    required this.api,
    required this.onNavigate,
    this.onFilesIntent,
  });

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  StorageInfo? _storage;
  bool _loading = true;
  String? _error;
  int _pendingUploads = 0;
  List<FileEntry> _recent = const [];
  List<FileEntry> _photos = const [];
  List<Map<String, dynamic>> _shared = const [];
  final TimedFlagSet<String> _failedPhotoThumbs = TimedFlagSet<String>(
    ttlProvider: () => CachePolicy.failureMemoryTtl,
  );
  final Set<String> _loadingPhotoThumbs = <String>{};

  /// Thumbnail cache for the small photo strip on the dashboard.
  late final ImageRepository _images;

  /// The upload queue this screen shows.
  late final UploadManager _manager;

  @override
  void initState() {
    super.initState();
    _manager = UploadManager.current;
    _images = ImageRepository(widget.api);
    _manager.addListener(_onQueueChanged);
    load();
  }

  @override
  void dispose() {
    _manager.removeListener(_onQueueChanged);
    super.dispose();
  }

  /// Keeps the "waiting to upload" pod in step with the queue.
  void _onQueueChanged() {
    if (!mounted) return;
    final pending = _manager.pendingCount;
    if (pending == _pendingUploads) return;
    setState(() => _pendingUploads = pending);
  }

  Future<void> load() async {
    setState(() {
      _loading = true;
      _error = null;
      _failedPhotoThumbs.clear();
      _loadingPhotoThumbs.clear();
    });
    try {
      final results = await Future.wait<Object>([
        widget.api.storage(),
        _readQueue(),
        _readRecent(),
        _readPhotos(),
        _readShared(),
      ]);
      if (!mounted) return;
      setState(() {
        _storage = StorageInfo.fromJson(results[0] as Map<String, dynamic>);
        _pendingUploads = results[1] as int;
        _recent = (results[2] as List<FileEntry>);
        _photos = (results[3] as List<FileEntry>);
        _shared = (results[4] as List<Map<String, dynamic>>);
        _loading = false;
      });
      for (final entry in _photos.take(8)) {
        unawaited(_ensurePhotoThumb(entry));
      }
    } catch (e) {
      if (!mounted) return;
      // A failed load must say so. Silently clearing the spinner leaves the
      // hero area blank, which reads as a broken screen rather than an error.
      setState(() {
        _error = e is ApiException
            ? e.message
            : 'Your storage details could not be loaded.';
        _loading = false;
      });
    }
  }

  Future<int> _readQueue() async => _manager.pendingCount;

  /// Sharing is optional dashboard context. A failed shared listing must never
  /// blank the storage and files overview.
  Future<List<Map<String, dynamic>>> _readShared() async {
    try {
      return await widget.api.shared();
    } catch (_) {
      return const [];
    }
  }

  Future<List<FileEntry>> _readRecent() async {
    // The API root is '' — the server rejects '/' as an absolute path.
    final raw = await widget.api.listFiles('');
    // Keep only the five newest as we scan, rather than materializing a
    // FileEntry for every file in the root and sorting the whole list. On a
    // large root that avoids a transient spike the user would never see.
    final recent = <FileEntry>[];
    for (final json in raw) {
      final entry = FileEntry.fromJson(json);
      final modified = entry.modified;
      if (entry.isFolder || modified == null) continue;
      if (recent.length < 5) {
        recent.add(entry);
        recent.sort(_newestFirst);
      } else if (modified.isAfter(recent.last.modified!)) {
        recent[recent.length - 1] = entry;
        recent.sort(_newestFirst);
      }
    }
    return recent;
  }

  static int _newestFirst(FileEntry a, FileEntry b) =>
      b.modified!.compareTo(a.modified!);

  Future<List<FileEntry>> _readPhotos() async {
    try {
      // Use the same authoritative gallery endpoint as the Photos tab rather
      // than assuming every server keeps images in a folder named "Photos".
      final raw = await widget.api.photos();
      final photos = <FileEntry>[];
      for (final json in raw) {
        final entry =
            FileEntry.fromJson(<String, dynamic>{...json, 'type': 'file'});
        if (entry.category == Category.image ||
            entry.category == Category.video) {
          photos.add(entry);
        }
        if (photos.length == 8) break;
      }
      return photos;
    } catch (_) {
      // The dashboard still works when the photo library is unavailable.
      return const [];
    }
  }

  ImageKey _photoKey(FileEntry entry) => ImageRepository.keyFor(
        entry.toJson(),
        namespace: widget.api.session.cacheNamespace,
        rendition: ImageRendition.thumbnail,
      );

  Future<void> _ensurePhotoThumb(FileEntry entry) async {
    if (_failedPhotoThumbs.contains(entry.path) ||
        _loadingPhotoThumbs.contains(entry.path)) {
      return;
    }
    final key = _photoKey(entry);
    if (_images.peekThumbnail(key) != null) return;
    _loadingPhotoThumbs.add(entry.path);
    try {
      await _images.thumbnail(key);
      if (mounted) setState(() {});
    } on ThumbnailUnavailable {
      if (mounted) setState(() => _failedPhotoThumbs.add(entry.path));
    } catch (_) {
    } finally {
      _loadingPhotoThumbs.remove(entry.path);
    }
  }

  Uint8List? _photoThumb(FileEntry entry) {
    if (_failedPhotoThumbs.contains(entry.path)) return null;
    return _images.peekThumbnail(_photoKey(entry));
  }

  /// A stable identity for whichever storage-hero state is showing.
  String get _heroState {
    if (_storage != null) return 'ready';
    return _loading ? 'loading' : 'error';
  }

  @override
  Widget build(BuildContext context) {
    final storage = _storage;

    final pageTitle =
        MediaQuery.sizeOf(context).width >= 900 ? 'Overview' : 'NexaDrive';

    final colorScheme = Theme.of(context).colorScheme;

    return NexaPage(
      title: pageTitle,
      subtitle: 'Your private cloud, at a glance',
      bottomSafeArea: false,
      scrollable: true,
      headerAction: NexaHeaderIconButton(
        tooltip: 'Refresh overview',
        onPressed: _loading ? null : load,
        icon: Icons.refresh_rounded,
        foreground: colorScheme.primary,
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          // Two columns from tablet-landscape up. The dashboard is a summary,
          // so a wide window shows the whole picture at once instead of one
          // stretched phone column.
          final wide = constraints.maxWidth >= 900;

          final overview = <Widget>[
            NexaStateSwitcher(
              stateKey: ValueKey(_heroState),
              child: storage != null
                  ? _StorageHero(
                      storage: storage,
                      onTap: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              StorageInsightsScreen(api: widget.api),
                        ),
                      ),
                    )
                  : _loading
                      ? const Center(
                          child: Padding(
                            padding: EdgeInsets.only(top: AppDimens.space40),
                            child: NexaCircularProgress(
                              size: AppDimens.iconMedium,
                            ),
                          ),
                        )
                      : _HomeConnectionNotice(
                          message:
                              _error ?? 'Check your connection and try again.',
                          onRetry: load,
                        ),
            ),
          ];

          final activity = <Widget>[
            // ---------------------------------------- active transfer pod
            if (_pendingUploads > 0) ...[
              NexaStatusPod(
                icon: Icons.cloud_upload_outlined,
                tint: AppColors.warningFor(Theme.of(context).brightness),
                title:
                    '${Format.count(_pendingUploads, 'item')} waiting to upload',
                subtitle:
                    'Queued safely; resumes when a connection is available',
                trailing: 'Paused',
                onTap: () {
                  Navigator.of(context).push(
                    MaterialPageRoute(builder: (_) => const TransfersScreen()),
                  );
                },
              ),
              const SizedBox(height: AppDimens.space24),
            ],

            // -------------------------------------------------- recent files
            _RecentSection(
              api: widget.api,
              storage: storage,
              recent: _recent,
              onNavigate: widget.onNavigate,
            ),
          ];

          final library = <Widget>[
            if (_photos.isNotEmpty) ...[
              _PhotoStrip(
                photos: _photos,
                thumbnailFor: _photoThumb,
                api: widget.api,
                onOpenLibrary: () => widget.onNavigate(3),
              ),
              const SizedBox(height: AppDimens.space32),
            ],
            _SharedPreview(
              shares: _shared,
              onNavigate: widget.onNavigate,
            ),
          ];
          // In the wide layout the library starts the right column, so it must
          // not bring a leading gap; both layouts keep a trailing one.
          final withLeadingGap = <Widget>[
            const SizedBox(height: AppDimens.space32),
            ...library,
          ];

          final actions = <Widget>[
            const SizedBox(height: AppDimens.space24),
            const _SectionHeader('Quick actions'),
            const SizedBox(height: AppDimens.space12),
            _QuickActions(
              onNavigate: widget.onNavigate,
              onFilesIntent: widget.onFilesIntent,
            ),
          ];

          if (!wide) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // One bounded, non-repeating stagger on the first screenful.
                NexaStagger(
                  children: [...overview, ...actions],
                ),
                const SizedBox(height: AppDimens.space24),
                ...activity,
                ...withLeadingGap,
                const SizedBox(height: AppDimens.space32),
              ],
            );
          }

          // Wide layout: storage, actions and recent files in the reading
          // column on the left; queue and library previews on the right. The
          // left column carries the page's main task and stays the wider one.
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 5,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    NexaStagger(children: [...overview, ...actions]),
                    const SizedBox(height: AppDimens.space24),
                    ...activity,
                  ],
                ),
              ),
              const SizedBox(width: AppDimens.space32),
              Expanded(
                flex: 4,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    ...library,
                    const SizedBox(height: AppDimens.space32),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _SectionHeader extends StatelessWidget {
  final String title;
  final String? actionLabel;
  final VoidCallback? onAction;

  const _SectionHeader(
    this.title, {
    this.actionLabel,
    this.onAction,
  });

  @override
  Widget build(BuildContext context) {
    return NexaSectionHeader(
      title,
      actionLabel: actionLabel,
      onAction: onAction,
      padding: EdgeInsets.zero,
    );
  }
}

/// Rows that belong together: one tonal surface with rounded joints instead of
/// a card per row and instead of dividers.
Widget _groupedRows(ColorScheme scheme, List<Widget> rows) => NexaCardGroup(
      children: [
        for (final row in rows)
          Material(color: scheme.surfaceContainerLow, child: row),
      ],
    );

/// Storage hero in the viewing area: reads the metric and the remaining space
/// in one glance; the whole card is the interaction target.
class _StorageHero extends StatelessWidget {
  final StorageInfo storage;
  final VoidCallback onTap;
  const _StorageHero({required this.storage, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final usedBytes = storage.usedBytes;
    final quotaBytes = storage.quotaBytes;
    final hasQuota = quotaBytes != null;
    final (value, unit) = _decompose(usedBytes);

    final secondary = hasQuota ? 'of ${Format.bytes(quotaBytes)} used' : null;
    final detail = hasQuota
        ? '${Format.bytes(storage.freeBytes)} free · '
            '${Format.count(storage.fileCount, 'file')}'
        : 'Unlimited storage · ${Format.count(storage.fileCount, 'file')}';

    return NexaHero(
      label: 'Storage used',
      value: value,
      unit: unit,
      secondary: secondary,
      detail: detail,
      fraction: hasQuota ? storage.usageFraction : 0,
      onTap: onTap,
      actionLabel: 'Insights',
    );
  }
}

/// Splits a byte count into a short number and unit for the big metric
/// ("812.4", "GB").
(String, String) _decompose(num? value) {
  if (value == null) return ('0', 'B');
  const units = ['B', 'KB', 'MB', 'GB', 'TB'];
  double n = value.toDouble();
  int i = 0;
  while (n >= 1024 && i < units.length - 1) {
    n /= 1024;
    i++;
  }
  final digits = n >= 10 || i == 0 ? 0 : 1;
  return (n.toStringAsFixed(digits), units[i]);
}

/// Quick actions as an asymmetric two-row feature grid.
///
/// The first row leads with the primary upload action on a filled tonal
/// surface; the second row holds two quieter actions. Width adapts: a narrow
/// window or large text falls back to a single column so labels never collide.
class _QuickActions extends StatelessWidget {
  final ValueChanged<int> onNavigate;
  final ValueChanged<FilesIntent>? onFilesIntent;
  const _QuickActions({required this.onNavigate, this.onFilesIntent});

  /// Falls back to plain navigation if no intent handler was supplied.
  void _request(FilesIntent intent) {
    final handler = onFilesIntent;
    if (handler != null) {
      handler(intent);
    } else {
      onNavigate(1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final upload = _ActionTile(
      icon: Icons.cloud_upload_rounded,
      title: 'Upload files',
      subtitle: 'From this device',
      tone: NexaTone.primary,
      featured: true,
      onTap: () => _request(FilesIntent.upload),
    );
    final newFolder = _ActionTile(
      icon: Icons.create_new_folder_rounded,
      title: 'New folder',
      subtitle: 'Organise your cloud',
      tone: NexaTone.tertiary,
      onTap: () => _request(FilesIntent.newFolder),
    );
    final uploadFolder = _ActionTile(
      icon: Icons.drive_folder_upload_rounded,
      title: 'Upload folder',
      subtitle: 'Keep its structure',
      tone: NexaTone.secondary,
      onTap: () => _request(FilesIntent.uploadFolder),
    );
    final photos = _ActionTile(
      icon: Icons.photo_library_rounded,
      title: 'Photo library',
      subtitle: 'Browse memories',
      tone: NexaTone.secondary,
      onTap: () => onNavigate(3),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final scaled = MediaQuery.textScalerOf(context).scale(1);
        final stacked = constraints.maxWidth < 244 || scaled > 1.4;
        if (stacked) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              upload,
              const SizedBox(height: AppDimens.space8),
              newFolder,
              const SizedBox(height: AppDimens.space8),
              uploadFolder,
              const SizedBox(height: AppDimens.space8),
              photos,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(flex: 5, child: upload),
                  const SizedBox(width: AppDimens.space8),
                  Expanded(flex: 4, child: newFolder),
                ],
              ),
            ),
            const SizedBox(height: AppDimens.space8),
            IntrinsicHeight(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: uploadFolder),
                  const SizedBox(width: AppDimens.space8),
                  Expanded(child: photos),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}

/// A tonal action tile: a scalloped icon badge, a title and a short cue.
class _ActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final NexaTone tone;
  final bool featured;
  final VoidCallback onTap;

  const _ActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.tone,
    required this.onTap,
    this.featured = false,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final colors = nexaToneColors(tone, scheme);
    final radius = BorderRadius.circular(AppDimens.radiusLarge);
    return Semantics(
      button: true,
      label: '$title. $subtitle',
      child: Material(
        color: colors.container,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        borderRadius: radius,
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.all(AppDimens.space12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                NexaStateShape(
                  active: featured,
                  color: featured ? colors.content : scheme.surface,
                  size: AppDimens.iconTile,
                  child: Icon(
                    icon,
                    size: AppDimens.iconMedium,
                    color: featured ? colors.container : colors.content,
                  ),
                ),
                const SizedBox(height: AppDimens.space12),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.expressiveRow.copyWith(
                    color: featured ? scheme.onPrimaryContainer : colors.content,
                  ),
                ),
                const SizedBox(height: AppDimens.space2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTextStyle.caption1.copyWith(
                    color: (featured
                            ? scheme.onPrimaryContainer
                            : colors.content)
                        .withValues(alpha: 0.74),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _HomeConnectionNotice extends StatelessWidget {
  final String message;
  final VoidCallback onRetry;
  const _HomeConnectionNotice({required this.message, required this.onRetry});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return NexaSurface(
      level: NexaSurfaceLevel.grouped,
      child: Padding(
        padding: const EdgeInsets.all(AppDimens.space16),
        child: Row(
          children: [
            Container(
              width: AppDimens.iconTileLarge,
              height: AppDimens.iconTileLarge,
              decoration: BoxDecoration(
                color: scheme.errorContainer,
                borderRadius: BorderRadius.circular(AppDimens.radiusMedium),
              ),
              child: Icon(
                Icons.cloud_off_rounded,
                color: scheme.onErrorContainer,
              ),
            ),
            const SizedBox(width: AppDimens.space12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Server unavailable',
                    style: AppTextStyle.titleLarge.copyWith(
                      color: scheme.onSurface,
                    ),
                  ),
                  const SizedBox(height: AppDimens.space4),
                  Text(
                    message,
                    style: AppTextStyle.bodySmall.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            TextButton(onPressed: onRetry, child: const Text('Retry')),
          ],
        ),
      ),
    );
  }
}

/// A quiet, edge-to-edge photo strip on the dashboard.
class _PhotoStrip extends StatelessWidget {
  final List<FileEntry> photos;
  final Uint8List? Function(FileEntry entry) thumbnailFor;
  final Api api;
  final VoidCallback onOpenLibrary;

  const _PhotoStrip({
    required this.photos,
    required this.thumbnailFor,
    required this.api,
    required this.onOpenLibrary,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(
          'Recent photos',
          actionLabel: 'Open library',
          onAction: onOpenLibrary,
        ),
        const SizedBox(height: AppDimens.space12),
        SizedBox(
          height: AppDimens.photoStripTile,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: photos.length,
            separatorBuilder: (_, __) =>
                const SizedBox(width: AppDimens.space8),
            itemBuilder: (context, index) {
              final entry = photos[index];
              final bytes = thumbnailFor(entry);
              return SizedBox(
                width: AppDimens.photoStripTile,
                child: Material(
                  color: scheme.surfaceContainerLow,
                  borderRadius: BorderRadius.circular(AppShape.control),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    onTap: () => FileOpener.open(
                      context,
                      api: api,
                      entry: entry,
                      siblings: photos,
                    ),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (bytes != null)
                          Image.memory(
                            bytes,
                            fit: BoxFit.cover,
                            gaplessPlayback: true,
                            semanticLabel: 'Preview of ${entry.name}',
                          )
                        else
                          Center(
                            child: NexaFileGlyph(
                              name: entry.name,
                              type: entry.type,
                              size: 36,
                            ),
                          ),
                        if (entry.category == Category.video)
                          Positioned(
                            right: AppDimens.space6,
                            bottom: AppDimens.space6,
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: scheme.scrim,
                                shape: BoxShape.circle,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.all(AppDimens.space4),
                                child: Icon(
                                  Icons.play_arrow_rounded,
                                  color: AppColors.inkDark,
                                  size: AppDimens.iconSmall,
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}

/// Personal, compact shared-with-me preview for the dashboard.
class _SharedPreview extends StatelessWidget {
  final List<Map<String, dynamic>> shares;
  final ValueChanged<int> onNavigate;

  const _SharedPreview({required this.shares, required this.onNavigate});

  String _name(Map<String, dynamic> share) {
    final path = share['path']?.toString() ?? '';
    final name = path.split('/').last;
    return name.isEmpty ? 'Shared item' : name;
  }

  String _subtitle(Map<String, dynamic> share) {
    final owner =
        (share['owner'] ?? share['owner_username'])?.toString().trim() ?? '';
    final permission =
        share['permission']?.toString() == 'write' ? 'Can edit' : 'Can view';
    final from = owner.isEmpty ? 'Shared with you' : 'Shared by $owner';
    return '$from · $permission';
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = shares.take(3).toList(growable: false);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(
          'Shared with me',
          actionLabel: 'See all',
          onAction: () => onNavigate(2),
        ),
        const SizedBox(height: AppDimens.space8),
        if (visible.isEmpty)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: AppDimens.space12),
            child: Text(
              'Files others share with you will appear here.',
              style: AppTextStyle.bodySmall.copyWith(
                color: scheme.onSurfaceVariant,
              ),
            ),
          )
        else
          _groupedRows(scheme, [
            for (final share in visible)
              NexaSharedTile(
                name: _name(share),
                path: share['path']?.toString() ?? '',
                isFolder: FileEntry.kindOf(share) == 'folder',
                person: (share['owner'] ?? share['owner_username'])?.toString(),
                subtitle: _subtitle(share),
                onTap: () => onNavigate(2),
              ),
          ]),
      ],
    );
  }
}

/// Real recently-modified files from the root folder, with a friendly empty
/// state that never pretends data is loading.
class _RecentSection extends StatelessWidget {
  final Api api;
  final StorageInfo? storage;
  final List<FileEntry> recent;
  final ValueChanged<int> onNavigate;
  const _RecentSection({
    required this.api,
    required this.storage,
    required this.recent,
    required this.onNavigate,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _SectionHeader(
          'Recent',
          actionLabel: 'See all',
          onAction: () => onNavigate(1),
        ),
        const SizedBox(height: AppDimens.space8),
        if (storage != null && storage!.fileCount == 0)
          NexaSurface(
            level: NexaSurfaceLevel.grouped,
            radius: AppDimens.radiusCard,
            padding: const EdgeInsets.all(AppDimens.space20),
            child: Column(
              children: [
                Icon(
                  Icons.cloud_done_outlined,
                  size: AppDimens.iconTile,
                  color: scheme.primary,
                ),
                const SizedBox(height: AppDimens.space12),
                Text(
                  'Nothing here yet',
                  style: AppTextStyle.titleMedium.copyWith(
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: AppDimens.space4),
                Text(
                  'Upload your first files to get started.',
                  style: AppTextStyle.bodySmall.copyWith(
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          )
        else if (recent.isEmpty)
          NexaEmptyState(
            icon: Icons.folder_open_rounded,
            title: 'No recent files',
            hint: 'Files you open or update will appear here.',
            actionLabel: 'Browse files',
            onAction: () => onNavigate(1),
          )
        else
          _groupedRows(scheme, [
            for (final entry in recent)
              NexaFileTile(
                entry: entry,
                showChevron: true,
                subtitle: '${Format.relTime(entry.modified)} · '
                    '${Format.bytes(entry.size)}',
                // Open the actual file from Home without making users
                // navigate back through the folder hierarchy.
                onTap: (entry) => FileOpener.open(
                  context,
                  api: api,
                  entry: entry,
                  siblings: recent,
                ),
              ),
          ]),
      ],
    );
  }
}
