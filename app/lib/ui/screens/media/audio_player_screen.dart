import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter/material.dart';

import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_motion.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/models/file_entry.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../../services/download_service.dart';
import '../../../services/media_proxy.dart';
import '../../widgets/nexa_audio_waveform.dart';
import '../../widgets/nexa_components.dart';

/// Immersive music player with a Material 3 Expressive waveform.
///
/// ## Large-file behaviour
///
/// Tracks are streamed from the server through a loopback-only proxy
/// ([MediaProxy]) that attaches the session token. The platform audio backend
/// sees an HTTP URL and can seek with range requests, while no track bytes are
/// written to the device: the server remains the only place media is stored.
///
/// ## Metadata and visualisation honesty
///
/// NexaDrive does not ship an audio tag decoder, so title and artist are
/// derived from the filename and folder, and no embedded cover art or measured
/// waveform is available. The artwork is an abstract generated anchor and the
/// waveform is a deterministic graphic derived from the track name; neither
/// pretends to be measured audio data. Both are labelled as such for screen
/// readers and in the design report.
class AudioPlayerScreen extends StatefulWidget {
  final FileEntry file;
  final Api api;

  /// Sibling audio files, so previous/next navigate a real queue.
  final List<FileEntry> playlist;

  const AudioPlayerScreen({
    super.key,
    required this.file,
    required this.api,
    this.playlist = const [],
  });

  @override
  State<AudioPlayerScreen> createState() => _AudioPlayerScreenState();
}

class _AudioPlayerScreenState extends State<AudioPlayerScreen> {
  late final AudioPlayer _player = AudioPlayer();
  late List<FileEntry> _queue;
  late int _index;

  final List<StreamSubscription<Object?>> _subscriptions = [];

  MediaProxy? _proxy;
  bool _ready = false;
  bool _preparing = true;
  String? _error;

  Duration _position = Duration.zero;
  Duration _duration = Duration.zero;
  bool _playing = false;
  double _speed = 1.0;
  bool _dragging = false;

  CancelToken? _cancel;

  /// Bumped for every prepare() call. A slow prepare that finishes after the
  /// user already switched tracks must not touch state or resume playback.
  int _generation = 0;

  static const _speeds = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  void initState() {
    super.initState();
    _queue = widget.playlist.where((e) => !e.isFolder).toList();
    if (_queue.isEmpty) _queue = [widget.file];
    final found = _queue.indexWhere((e) => e.path == widget.file.path);
    if (found < 0) {
      _queue = [widget.file, ..._queue];
      _index = 0;
    } else {
      _index = found;
    }

    _subscriptions.addAll([
      _player.onDurationChanged.listen((d) {
        if (mounted) setState(() => _duration = d);
      }),
      _player.onPositionChanged.listen((p) {
        if (!mounted || _dragging) return;
        setState(() => _position = p);
      }),
      _player.onPlayerStateChanged.listen((s) {
        if (mounted) setState(() => _playing = s == PlayerState.playing);
      }),
      _player.onPlayerComplete.listen((_) {
        if (!mounted) return;
        if (_index + 1 < _queue.length) {
          _openTrack(_index + 1);
        } else {
          setState(() {
            _playing = false;
            _position = Duration.zero;
          });
        }
      }),
    ]);

    _prepare();
  }

  @override
  void dispose() {
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    _cancel?.cancel();
    _player.dispose();
    unawaited(_proxy?.close());
    super.dispose();
  }

  FileEntry get _current => _queue[_index];

  /// Fraction of the track -> absolute position. Zero duration means the
  /// backend has not reported a length yet, so the target stays at the start.
  Duration _positionFor(double fraction) => Duration(
        milliseconds:
            (fraction.clamp(0.0, 1.0) * _duration.inMilliseconds).round(),
      );

  Future<void> _prepare({bool autoplay = true}) async {
    final entry = _current;
    final generation = ++_generation;
    bool stale() => !mounted || generation != _generation;
    setState(() {
      _preparing = true;
      _error = null;
      _ready = false;
      _playing = false;
      _dragging = false;
      _position = Duration.zero;
      _duration = Duration.zero;
    });
    _cancel?.cancel();
    final cancel = CancelToken();
    _cancel = cancel;

    try {
      final proxy = _proxy ??= await MediaProxy.start(widget.api);
      if (!mounted) {
        if (identical(_proxy, proxy)) _proxy = null;
        await proxy.close();
        return;
      }
      if (stale() || cancel.isCancelled) return;
      await _player.setReleaseMode(ReleaseMode.stop);
      if (stale() || cancel.isCancelled) return;
      await _player.setSourceUrl(proxy.urlFor(entry.path));
      if (stale() || cancel.isCancelled) return;
      await _player.setPlaybackRate(_speed);
      if (stale() || cancel.isCancelled) return;
      setState(() {
        _ready = true;
        _preparing = false;
      });
      if (autoplay) await _player.resume();
    } on SaveCancelled {
      // Superseded by another track; the new prepare() owns the state.
    } catch (e) {
      if (stale()) return;
      setState(() {
        _preparing = false;
        _playing = false;
        _ready = false;
        _error = _friendly(e);
      });
    }
  }

  String _friendly(Object e) {
    if (e is SaveException) return e.message;
    if (e is ApiException) {
      if (e.status == 401) return 'Your session expired. Sign in again.';
      if (e.status == 404) return 'This track is no longer on the server.';
      return e.message;
    }
    return 'The track could not be prepared for playback.';
  }

  Future<void> _openTrack(int index) async {
    if (index < 0 || index >= _queue.length) return;
    setState(() => _index = index);
    await _prepare();
  }

  Future<void> _togglePlay() async {
    if (_preparing) return;
    if (!_ready) {
      await _prepare();
      return;
    }
    if (_playing) {
      await _player.pause();
    } else {
      if (_position >= _duration && _duration > Duration.zero) {
        await _player.seek(Duration.zero);
      }
      await _player.resume();
    }
  }

  Future<void> _setSpeed(double speed) async {
    setState(() => _speed = speed);
    try {
      await _player.setPlaybackRate(speed);
    } catch (_) {
      // Some platform backends ignore rate changes; the UI value still shows
      // the request rather than silently reverting.
    }
  }

  Future<void> _saveToDevice() async {
    final entry = _current;
    try {
      final result = await DownloadService(widget.api).saveAs(
        remotePath: entry.path,
        fileName: entry.name,
      );
      if (!mounted) return;
      _toast(result == null
          ? 'Download cancelled'
          : 'Saved to ${result.location}');
    } on SaveCancelled {
      if (mounted) _toast('Download cancelled');
    } catch (e) {
      if (mounted) _toast(e.toString());
    }
  }

  void _toast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..clearSnackBars()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  @override
  Widget build(BuildContext context) {
    return AudioPlayerView(
      entry: _current,
      queue: _queue,
      index: _index,
      preparing: _preparing,
      error: _error,
      playing: _playing,
      position: _position,
      duration: _duration,
      speed: _speed,
      speeds: _speeds,
      onBack: () => Navigator.of(context).maybePop(),
      onRetry: () => _prepare(),
      onTogglePlay: _togglePlay,
      onPrevious: _index > 0 ? () => _openTrack(_index - 1) : null,
      onNext: _index + 1 < _queue.length ? () => _openTrack(_index + 1) : null,
      onSave: _saveToDevice,
      onSpeedSelected: _setSpeed,
      onOpenTrack: _openTrack,
      onSeekStart: (_) => setState(() => _dragging = true),
      onSeek: (v) => setState(() => _position = _positionFor(v)),
      onSeekEnd: (v) async {
        setState(() {
          _dragging = false;
          _position = _positionFor(v);
        });
        await _player.seek(_positionFor(v));
      },
    );
  }
}

/// The audio player visual surface. Separated from [AudioPlayerScreen] so the
/// exact rendered layout can be reviewed in screenshots without a platform
/// audio backend.
class AudioPlayerView extends StatelessWidget {
  final FileEntry entry;
  final List<FileEntry> queue;
  final int index;
  final bool preparing;
  final String? error;
  final bool playing;
  final Duration position;
  final Duration duration;
  final double speed;
  final List<double> speeds;
  final VoidCallback onBack;
  final VoidCallback onRetry;
  final Future<void> Function() onTogglePlay;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final VoidCallback onSave;
  final ValueChanged<double> onSpeedSelected;
  final ValueChanged<int> onOpenTrack;
  final ValueChanged<double> onSeekStart;
  final ValueChanged<double> onSeek;
  final ValueChanged<double> onSeekEnd;

  const AudioPlayerView({
    super.key,
    required this.entry,
    required this.queue,
    required this.index,
    required this.preparing,
    required this.error,
    required this.playing,
    required this.position,
    required this.duration,
    required this.speed,
    required this.speeds,
    required this.onBack,
    required this.onRetry,
    required this.onTogglePlay,
    required this.onPrevious,
    required this.onNext,
    required this.onSave,
    required this.onSpeedSelected,
    required this.onOpenTrack,
    required this.onSeekStart,
    required this.onSeek,
    required this.onSeekEnd,
  });

  /// `Artist - Title.mp3` -> (Artist, Title); otherwise the folder name is
  /// used as the artist so the header still reads like a music player.
  static (String, String) describe(FileEntry entry) {
    final stem = _stem(entry.name);
    final match = RegExp(r'^(.{1,64}?)\s+[-–]\s+(.+)$').firstMatch(stem);
    if (match != null) {
      final artist = match.group(1)!.trim();
      final title = match.group(2)!.trim();
      if (artist.isNotEmpty && title.isNotEmpty) return (artist, title);
    }
    final segments = entry.path.split('/')..removeLast();
    final folder = segments.isNotEmpty && segments.last.isNotEmpty
        ? segments.last
        : 'NexaDrive';
    return (folder, stem);
  }

  static String _stem(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  /// Opens a vertical queue sheet so every track is reachable and legible even
  /// when the horizontal chip strip is hidden or clipped on narrow screens.
  Future<void> _showQueueSheet(BuildContext context) async {
    final hostTheme = Theme.of(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: false,
      isScrollControlled: true,
      backgroundColor: hostTheme.colorScheme.surfaceContainerHigh,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppShape.sheet),
        ),
      ),
      builder: (sheetContext) => Theme(
        data: hostTheme,
        child: ConstrainedBox(
          constraints: BoxConstraints(
            maxHeight: MediaQuery.sizeOf(sheetContext).height * 0.72,
          ),
          child: SafeArea(
            top: false,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppDimens.space20,
                    AppDimens.space20,
                    AppDimens.space12,
                    AppDimens.space8,
                  ),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Queue',
                              style: AppTextStyle.title3.copyWith(
                                color: hostTheme.colorScheme.onSurface,
                              ),
                            ),
                            Text(
                              '${queue.length} tracks in this folder',
                              style: AppTextStyle.caption.copyWith(
                                color: hostTheme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: 'Close queue',
                        onPressed: () => Navigator.pop(sheetContext),
                        icon: const Icon(Icons.close_rounded),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView.separated(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(
                      AppDimens.space12,
                      0,
                      AppDimens.space12,
                      AppDimens.space16,
                    ),
                    itemCount: queue.length,
                    separatorBuilder: (_, __) =>
                        const SizedBox(height: AppDimens.space4),
                    itemBuilder: (context, i) {
                      final selected = i == index;
                      final item = describe(queue[i]);
                      final active = hostTheme.colorScheme;
                      return Material(
                        color: selected
                            ? active.primaryContainer
                            : Colors.transparent,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(AppShape.control),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () {
                            Navigator.pop(sheetContext);
                            onOpenTrack(i);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: AppDimens.space12,
                              vertical: AppDimens.space10,
                            ),
                            child: Row(
                              children: [
                                SizedBox(
                                  width: 32,
                                  child: selected
                                      ? Icon(
                                          Icons.graphic_eq_rounded,
                                          size: AppDimens.iconSmall,
                                          color: active.onPrimaryContainer,
                                        )
                                      : Text(
                                          '${i + 1}',
                                          style: AppTextStyle.numeric.copyWith(
                                            color: active.onSurfaceVariant,
                                          ),
                                        ),
                                ),
                                const SizedBox(width: AppDimens.space8),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.$2,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style:
                                            AppTextStyle.expressiveRow.copyWith(
                                          color: selected
                                              ? active.onPrimaryContainer
                                              : active.onSurface,
                                        ),
                                      ),
                                      Text(
                                        item.$1,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: AppTextStyle.caption.copyWith(
                                          color: selected
                                              ? active.onPrimaryContainer
                                              : active.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (selected)
                                  Padding(
                                    padding: const EdgeInsets.only(
                                      left: AppDimens.space8,
                                    ),
                                    child: Icon(
                                      Icons.check_rounded,
                                      size: AppDimens.iconSmall,
                                      color: active.onPrimaryContainer,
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
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The player follows the app theme and high-contrast preference instead of
    // forcing dark: light mode gets the warm Solar Grove paper canvas, dark
    // keeps the grove ink treatment, and system contrast is never overridden.
    final scheme = Theme.of(context).colorScheme;
    final (artist, title) = describe(entry);

    return Scaffold(
      backgroundColor: scheme.surface,
      body: Stack(
        children: [
          Positioned.fill(child: _AmbientArt(seed: entry.name)),
          SafeArea(
            bottom: false,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final compact = constraints.maxHeight < 760;
                // Cap the art by height as well as width so a short phone
                // never clips the title under the queue strip.
                final artSize = math.min(
                  300.0,
                  math.min(
                    constraints.maxWidth - AppDimens.space48,
                    constraints.maxHeight * 0.32,
                  ),
                );
                final showQueue = queue.length > 1 &&
                    error == null &&
                    !preparing &&
                    !compact &&
                    constraints.maxWidth >= 360;
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 760),
                    child: SizedBox(
                      height: constraints.maxHeight,
                      width: constraints.maxWidth,
                      child: Column(
                        children: [
                          MediaQuery.withClampedTextScaling(
                            maxScaleFactor: 1.5,
                            child: _TopBar(
                              onBack: onBack,
                              queueLength: queue.length,
                              index: index,
                              speed: speed,
                              speeds: speeds,
                              onSpeedSelected: onSpeedSelected,
                              onSave: onSave,
                              onShowQueue: queue.length > 1
                                  ? () => _showQueueSheet(context)
                                  : null,
                            ),
                          ),
                          Expanded(
                            child: error != null
                                ? Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: AppDimens.pageMargin,
                                    ),
                                    child: NexaEmptyState(
                                      centered: true,
                                      icon: Icons.music_off_rounded,
                                      title: 'Can\u2019t play this track',
                                      hint: error,
                                      actionLabel: 'Retry',
                                      onAction: onRetry,
                                    ),
                                  )
                                : preparing
                                    ? _Buffering(title: title)
                                    : Center(
                                        child: SingleChildScrollView(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: AppDimens.space24,
                                            vertical: AppDimens.space8,
                                          ),
                                          child: Column(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              _Artwork(
                                                seed: entry.name,
                                                size: artSize,
                                              ),
                                              SizedBox(
                                                height: compact
                                                    ? AppDimens.space20
                                                    : AppDimens.space28,
                                              ),
                                              Text(
                                                title,
                                                maxLines: 2,
                                                overflow: TextOverflow.ellipsis,
                                                textAlign: TextAlign.center,
                                                style: AppTextStyle.title2
                                                    .copyWith(
                                                  color: scheme.onSurface,
                                                ),
                                              ),
                                              const SizedBox(
                                                  height: AppDimens.space6),
                                              Text(
                                                artist,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                textAlign: TextAlign.center,
                                                style:
                                                    AppTextStyle.live.copyWith(
                                                  color:
                                                      scheme.onSurfaceVariant,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                          ),
                          if (showQueue)
                            MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.5,
                              child: _QueueStrip(
                                queue: queue,
                                current: index,
                                onTap: onOpenTrack,
                                onShowAll: () => _showQueueSheet(context),
                              ),
                            ),
                          if (!preparing && error == null)
                            MediaQuery.withClampedTextScaling(
                              maxScaleFactor: 1.5,
                              child: _Controls(
                                playing: playing,
                                position: position,
                                duration: duration,
                                canPrevious: onPrevious != null,
                                canNext: onNext != null,
                                seed: entry.name,
                                onToggle: onTogglePlay,
                                onPrevious: onPrevious,
                                onNext: onNext,
                                onSeekStart: onSeekStart,
                                onSeek: onSeek,
                                onSeekEnd: onSeekEnd,
                              ),
                            )
                          else
                            const SizedBox(height: AppDimens.space24),
                        ],
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

enum _AudioTopAction {
  queue,
  save,
  speed05,
  speed075,
  speed1,
  speed125,
  speed15,
  speed2
}

class _TopBar extends StatelessWidget {
  final VoidCallback onBack;
  final int queueLength;
  final int index;
  final double speed;
  final List<double> speeds;
  final ValueChanged<double> onSpeedSelected;
  final VoidCallback onSave;
  final VoidCallback? onShowQueue;

  const _TopBar({
    required this.onBack,
    required this.queueLength,
    required this.index,
    required this.speed,
    required this.speeds,
    required this.onSpeedSelected,
    required this.onSave,
    this.onShowQueue,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: AppDimens.space12,
        vertical: AppDimens.space8,
      ),
      child: Row(
        children: [
          _FloatingIcon(
            icon: Icons.arrow_back_rounded,
            tooltip: MaterialLocalizations.of(context).backButtonTooltip,
            onTap: onBack,
          ),
          const SizedBox(width: AppDimens.space8),
          Expanded(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'NOW PLAYING',
                  textAlign: TextAlign.center,
                  style: AppTextStyle.expressiveCaption.copyWith(
                    color: scheme.primary,
                  ),
                ),
                if (queueLength > 1)
                  Text(
                    'Track ${index + 1} of $queueLength',
                    style: AppTextStyle.caption.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
              ],
            ),
          ),
          _SpeedChip(speed: speed, onTap: () => _showSpeedSheet(context)),
          const SizedBox(width: AppDimens.space4),
          Material(
            color: scheme.surfaceContainerHigh,
            shape: const CircleBorder(),
            clipBehavior: Clip.antiAlias,
            child: PopupMenuButton<_AudioTopAction>(
              tooltip: 'More actions',
              color: scheme.surfaceContainerHigh,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(
                minWidth: AppDimens.touchTarget * 4,
              ),
              icon: SizedBox(
                width: AppDimens.touchTarget,
                height: AppDimens.touchTarget,
                child: Icon(
                  Icons.more_vert_rounded,
                  color: scheme.onSurface,
                  size: AppDimens.iconMedium,
                ),
              ),
              onSelected: (action) {
                switch (action) {
                  case _AudioTopAction.queue:
                    onShowQueue?.call();
                  case _AudioTopAction.save:
                    onSave();
                  case _AudioTopAction.speed05:
                    onSpeedSelected(0.5);
                  case _AudioTopAction.speed075:
                    onSpeedSelected(0.75);
                  case _AudioTopAction.speed1:
                    onSpeedSelected(1.0);
                  case _AudioTopAction.speed125:
                    onSpeedSelected(1.25);
                  case _AudioTopAction.speed15:
                    onSpeedSelected(1.5);
                  case _AudioTopAction.speed2:
                    onSpeedSelected(2.0);
                }
              },
              itemBuilder: (context) => [
                if (onShowQueue != null)
                  PopupMenuItem(
                    value: _AudioTopAction.queue,
                    height: 52,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppDimens.space12,
                    ),
                    child: NexaMenuLabel(
                      icon: Icons.queue_music_rounded,
                      label: 'Queue ($queueLength)',
                    ),
                  ),
                const PopupMenuItem(
                  value: _AudioTopAction.save,
                  height: 52,
                  padding: EdgeInsets.symmetric(
                    horizontal: AppDimens.space12,
                  ),
                  child: NexaMenuLabel(
                    icon: Icons.download_outlined,
                    label: 'Save to device',
                  ),
                ),
                const PopupMenuDivider(height: AppDimens.space8),
                for (final option in speeds)
                  PopupMenuItem<_AudioTopAction>(
                    value: switch (option) {
                      0.5 => _AudioTopAction.speed05,
                      0.75 => _AudioTopAction.speed075,
                      1.0 => _AudioTopAction.speed1,
                      1.25 => _AudioTopAction.speed125,
                      1.5 => _AudioTopAction.speed15,
                      _ => _AudioTopAction.speed2,
                    },
                    height: 52,
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppDimens.space12,
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        NexaMenuLabel(
                          icon: Icons.speed_rounded,
                          label: option == 1.0 ? '1× speed' : '$option× speed',
                        ),
                        if ((speed - option).abs() < 0.001)
                          Padding(
                            padding: const EdgeInsets.only(
                              left: AppDimens.space8,
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: AppDimens.iconSmall,
                              color: scheme.primary,
                            ),
                          ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _showSpeedSheet(BuildContext context) async {
    final hostTheme = Theme.of(context);
    await showModalBottomSheet<void>(
      context: context,
      showDragHandle: false,
      backgroundColor: hostTheme.colorScheme.surfaceContainerHigh,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(AppShape.sheet),
        ),
      ),
      builder: (sheetContext) {
        final scheme = hostTheme.colorScheme;
        return Theme(
          data: hostTheme,
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(
                AppDimens.space20,
                AppDimens.space20,
                AppDimens.space20,
                AppDimens.space16,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'Playback speed',
                    style:
                        AppTextStyle.title3.copyWith(color: scheme.onSurface),
                  ),
                  const SizedBox(height: AppDimens.space12),
                  Wrap(
                    spacing: AppDimens.space8,
                    runSpacing: AppDimens.space8,
                    children: [
                      for (final option in speeds)
                        Semantics(
                          button: true,
                          selected: (speed - option).abs() < 0.001,
                          label: '$option times speed',
                          child: ChoiceChip(
                            label: Text(option == 1.0 ? '1×' : '$option×'),
                            selected: (speed - option).abs() < 0.001,
                            onSelected: (_) {
                              onSpeedSelected(option);
                              Navigator.pop(sheetContext);
                            },
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SpeedChip extends StatelessWidget {
  final double speed;
  final VoidCallback onTap;

  const _SpeedChip({required this.speed, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final label =
        speed == speed.roundToDouble() ? '${speed.toInt()}×' : '$speed×';
    return Semantics(
      button: true,
      label: 'Playback speed $label',
      child: Material(
        color: scheme.surfaceContainerHigh,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.space12,
              vertical: AppDimens.space8,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  Icons.speed_rounded,
                  size: AppDimens.iconSmall,
                  color: scheme.onSurfaceVariant,
                ),
                const SizedBox(width: AppDimens.space4),
                Text(
                  label,
                  style: AppTextStyle.labelMedium.copyWith(
                    color: scheme.onSurface,
                    fontFeatures: const [FontFeature.tabularFigures()],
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

/// Faint, out-of-focus tonal shapes. They give the player depth without a
/// banner, card, or a glass material that would compete with the track.
class _AmbientArt extends StatelessWidget {
  final String seed;
  const _AmbientArt({required this.seed});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final tone = [
      scheme.primary,
      scheme.secondary,
      scheme.tertiary,
    ][seed.hashCode.abs() % 3];
    return IgnorePointer(
      child: Stack(
        children: [
          Positioned(
            left: -(AppDimens.space56 + AppDimens.space40),
            top: MediaQuery.sizeOf(context).height * 0.12,
            child: _softCircle(
              AppDimens.space56 * 5 + AppDimens.space8,
              tone.withValues(alpha: 0.10),
            ),
          ),
          Positioned(
            right: -(AppDimens.space56 + AppDimens.space8),
            bottom: MediaQuery.sizeOf(context).height * 0.22,
            child: _softCircle(
              AppDimens.space56 * 4,
              tone.withValues(alpha: 0.07),
            ),
          ),
        ],
      ),
    );
  }

  Widget _softCircle(double size, Color color) {
    return ImageFiltered(
      imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(color: color, shape: BoxShape.circle),
      ),
    );
  }
}

/// Deterministic abstract artwork tile.
///
/// There is no audio tag decoder in the app, so this is explicitly marked as
/// generated artwork: a tonal card with a scalloped state-shape centre, not a
/// fake album cover.
class _Artwork extends StatelessWidget {
  final String seed;
  final double size;
  const _Artwork({required this.seed, required this.size});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final toneIndex = seed.hashCode.abs() % 3;
    final accent = [
      scheme.primary,
      scheme.secondary,
      scheme.tertiary,
    ][toneIndex];
    final second = [
      scheme.secondary,
      scheme.tertiary,
      scheme.primary,
    ][toneIndex];

    return Semantics(
      image: true,
      label: 'Generated abstract artwork',
      child: ExcludeSemantics(
        child: SizedBox(
          width: size,
          height: size,
          child: DecoratedBox(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(AppShape.card),
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  Color.lerp(scheme.surfaceContainerLow, accent, 0.42)!,
                  Color.lerp(scheme.surfaceContainer, second, 0.26)!,
                ],
              ),
            ),
            child: Stack(
              children: [
                Positioned(
                  right: -size * 0.16,
                  top: -size * 0.16,
                  child: Container(
                    width: size * 0.55,
                    height: size * 0.55,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: accent.withValues(alpha: 0.16),
                    ),
                  ),
                ),
                Positioned(
                  left: -size * 0.12,
                  bottom: -size * 0.12,
                  child: Container(
                    width: size * 0.46,
                    height: size * 0.46,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: second.withValues(alpha: 0.14),
                    ),
                  ),
                ),
                Center(
                  child: CustomPaint(
                    size: Size.square(size * 0.62),
                    painter: _ScallopPainter(color: accent, depth: 0.14),
                  ),
                ),
                Center(
                  child: SizedBox(
                    width: size * 0.26,
                    height: size * 0.26,
                    child: Icon(
                      Icons.graphic_eq_rounded,
                      size: size * 0.2,
                      color: scheme.onPrimary,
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
}

/// Paints a filled scalloped disc (the same vocabulary as [NexaStateShape]).
class _ScallopPainter extends CustomPainter {
  final Color color;
  final double depth;
  const _ScallopPainter({required this.color, required this.depth});

  @override
  void paint(Canvas canvas, Size size) {
    final path = nexaStateShapePath(
      Offset.zero & size,
      sides: 10,
      depth: depth,
    );
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _ScallopPainter oldDelegate) =>
      oldDelegate.color != color || oldDelegate.depth != depth;
}

/// Connecting state while the platform backend opens the stream.
class _Buffering extends StatelessWidget {
  final String title;
  const _Buffering({required this.title});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        SizedBox(
          height: AppDimens.touchTargetLarge,
          child: Center(
            child: SizedBox(
              width: AppDimens.iconSmall,
              height: AppDimens.iconSmall,
              child: CircularProgressIndicator(strokeWidth: AppDimens.space2),
            ),
          ),
        ),
        const SizedBox(height: AppDimens.space12),
        Text(
          'Connecting to \u201c$title\u201d\u2026',
          textAlign: TextAlign.center,
          style:
              AppTextStyle.bodySmall.copyWith(color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

/// A quiet queue strip: labels float on the canvas instead of a grouped card.
/// The selected chip is kept visible with an animated scroll, and "View all"
/// opens a full vertical queue so every track stays reachable at any width,
/// height or text scale.
class _QueueStrip extends StatefulWidget {
  final List<FileEntry> queue;
  final int current;
  final ValueChanged<int> onTap;
  final VoidCallback onShowAll;

  const _QueueStrip({
    required this.queue,
    required this.current,
    required this.onTap,
    required this.onShowAll,
  });

  @override
  State<_QueueStrip> createState() => _QueueStripState();
}

class _QueueStripState extends State<_QueueStrip> {
  late final List<GlobalKey> _keys =
      List<GlobalKey>.generate(widget.queue.length, (_) => GlobalKey());

  @override
  void didUpdateWidget(covariant _QueueStrip oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.current != widget.current) _revealCurrent();
  }

  void _revealCurrent() {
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
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final chipHeight =
        (MediaQuery.textScalerOf(context).scale(12.5) + 28).clamp(44.0, 72.0);
    return Padding(
      padding: const EdgeInsets.only(bottom: AppDimens.space8),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.only(
              left: AppDimens.pageMargin,
              right: AppDimens.space12,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    'Queue in this folder',
                    style: AppTextStyle.expressiveCaption.copyWith(
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
                TextButton(
                  onPressed: widget.onShowAll,
                  style: TextButton.styleFrom(
                    minimumSize: const Size(48, 40),
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppDimens.space12,
                    ),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: Text(
                    'View all (${widget.queue.length})',
                    style: AppTextStyle.labelMedium.copyWith(
                      color: scheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: AppDimens.space4),
          SizedBox(
            height: chipHeight,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(
                horizontal: AppDimens.pageMargin,
              ),
              itemCount: widget.queue.length,
              separatorBuilder: (_, __) =>
                  const SizedBox(width: AppDimens.space8),
              itemBuilder: (context, index) {
                final selected = index == widget.current;
                final label = AudioPlayerView.describe(widget.queue[index]).$2;
                return Semantics(
                  button: true,
                  selected: selected,
                  label: label,
                  child: Material(
                    key: _keys[index],
                    color: selected
                        ? scheme.primaryContainer
                        : scheme.surfaceContainerHigh,
                    shape: const StadiumBorder(),
                    clipBehavior: Clip.antiAlias,
                    child: InkWell(
                      onTap: () => widget.onTap(index),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(
                          horizontal: AppDimens.space12,
                          vertical: AppDimens.space6,
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (selected) ...[
                              Icon(
                                Icons.graphic_eq_rounded,
                                size: AppDimens.iconSmall,
                                color: scheme.onPrimaryContainer,
                              ),
                              const SizedBox(width: AppDimens.space6),
                            ],
                            ConstrainedBox(
                              constraints: const BoxConstraints(maxWidth: 168),
                              child: Text(
                                label,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: AppTextStyle.chipLabel.copyWith(
                                  color: selected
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
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

class _Controls extends StatelessWidget {
  final bool playing;
  final Duration position;
  final Duration duration;
  final bool canPrevious;
  final bool canNext;
  final String seed;
  final Future<void> Function() onToggle;
  final VoidCallback? onPrevious;
  final VoidCallback? onNext;
  final ValueChanged<double> onSeekStart;
  final ValueChanged<double> onSeek;
  final ValueChanged<double> onSeekEnd;

  const _Controls({
    required this.playing,
    required this.position,
    required this.duration,
    required this.canPrevious,
    required this.canNext,
    required this.seed,
    required this.onToggle,
    required this.onPrevious,
    required this.onNext,
    required this.onSeekStart,
    required this.onSeek,
    required this.onSeekEnd,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final total = duration.inMilliseconds;
    final value = total > 0
        ? (position.inMilliseconds / total).clamp(0.0, 1.0).toDouble()
        : 0.0;
    final remaining = duration - position;

    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppDimens.space20,
        AppDimens.space8,
        AppDimens.space20,
        AppDimens.space20,
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          NexaAudioWaveform(
            seed: seed,
            progress: value,
            playing: playing,
            activeColor: scheme.primary,
            inactiveColor: scheme.onSurface.withValues(
              alpha: scheme.brightness == Brightness.dark ? 0.24 : 0.30,
            ),
            onSeekStart: onSeekStart,
            onSeek: onSeek,
            onSeekEnd: onSeekEnd,
          ),
          const SizedBox(height: AppDimens.space4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text(
                Format.duration(position),
                style: AppTextStyle.numeric.copyWith(
                  fontSize: 13,
                  color: scheme.onSurface,
                ),
              ),
              Text(
                total > 0
                    ? '−${Format.duration(remaining.isNegative ? Duration.zero : remaining)}'
                    : '--:--',
                style: AppTextStyle.numeric.copyWith(
                  fontSize: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppDimens.space8),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              _FloatingIcon(
                icon: Icons.skip_previous_rounded,
                tooltip: 'Previous track',
                onTap: canPrevious ? onPrevious : null,
              ),
              const SizedBox(width: AppDimens.space24),
              _PlayButton(playing: playing, onPressed: onToggle),
              const SizedBox(width: AppDimens.space24),
              _FloatingIcon(
                icon: Icons.skip_next_rounded,
                tooltip: 'Next track',
                onTap: canNext ? onNext : null,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _FloatingIcon extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  const _FloatingIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Semantics(
      button: true,
      enabled: onTap != null,
      label: tooltip,
      child: Material(
        color: onTap == null
            ? scheme.surfaceContainerHigh.withValues(alpha: 0.4)
            : scheme.surfaceContainerHigh,
        shape: const CircleBorder(),
        clipBehavior: Clip.antiAlias,
        child: IconButton(
          tooltip: tooltip,
          onPressed: onTap,
          color: onTap == null
              ? scheme.onSurface.withValues(alpha: 0.34)
              : scheme.onSurface,
          iconSize: AppDimens.iconMedium,
          icon: Icon(icon),
        ),
      ),
    );
  }
}

class _PlayButton extends StatelessWidget {
  final bool playing;
  final Future<void> Function() onPressed;
  const _PlayButton({required this.playing, required this.onPressed});

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    // Shape is state: a circle when idle, a rounded square while playing, with
    // the same footprint so the control never jumps.
    final radius = playing ? 22.0 : AppDimens.iconHero;
    return Semantics(
      button: true,
      label: playing ? 'Pause' : 'Play',
      child: SizedBox(
        width: AppDimens.iconHero,
        height: AppDimens.iconHero,
        child: AnimatedContainer(
          duration: AppMotion.resolve(context, AppMotion.normal),
          curve: AppMotion.curveFor(context, AppMotion.fluid),
          decoration: BoxDecoration(
            color: scheme.primary,
            borderRadius: BorderRadius.circular(radius),
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onPressed,
              borderRadius: BorderRadius.circular(radius),
              child: Center(
                child: AnimatedSwitcher(
                  duration: AppMotion.resolve(context, AppMotion.fast),
                  switchInCurve: AppMotion.curveFor(context, AppMotion.enter),
                  switchOutCurve: AppMotion.curveFor(context, AppMotion.exit),
                  child: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    key: ValueKey(playing),
                    color: scheme.onPrimary,
                    size: AppDimens.iconTile,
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
