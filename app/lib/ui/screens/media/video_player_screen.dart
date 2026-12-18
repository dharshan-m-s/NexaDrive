import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:video_player/video_player.dart';

import '../../../core/design/app_colors.dart';
import '../../../core/design/app_dimensions.dart';
import '../../../core/design/app_motion.dart';
import '../../../core/design/app_shape.dart';
import '../../../core/design/app_typography.dart';
import '../../../core/models/file_entry.dart';
import '../../../core/utils/format.dart';
import '../../../services/api.dart';
import '../../../services/download_service.dart';
import '../../widgets/nexa_components.dart';
import '../../widgets/nexa_video_transport.dart';

/// Immersive video player with a Material 3 Expressive transport.
///
/// Streams the clip from the server with the session's auth headers, so
/// seeking works through the server's byte-range support (no full download
/// before the first frame) and memory stays flat for long videos. Platforms
/// without a media backend fall back to an honest download flow.
///
/// Interaction model:
/// * tap the frame to reveal or hide the controls;
/// * double-tap the left or right third to skip 10 seconds with a feedback pill;
/// * keyboard: Space/K play-pause, arrows/J/L skip 10 s, M mute, F full-screen,
///   Escape exits full-screen;
/// * moving the mouse over the frame reveals the controls (desktop);
/// * auto-hide is paused while the user scrubs or while paused.
class VideoPlayerScreen extends StatefulWidget {
  final FileEntry file;
  final Api api;

  const VideoPlayerScreen({super.key, required this.file, required this.api});

  @override
  State<VideoPlayerScreen> createState() => _VideoPlayerScreenState();
}

class _VideoPlayerScreenState extends State<VideoPlayerScreen> {
  VideoPlayerController? _controller;
  bool _initializing = true;
  bool _controlsVisible = true;
  bool _fullscreen = false;
  bool _muted = false;
  String? _error;
  Timer? _hideTimer;
  Timer? _feedbackTimer;
  final FocusNode _focusNode = FocusNode();

  double _speed = 1.0;
  double _volume = 1.0;
  bool _seeking = false;

  double? _doubleTapX;
  String? _seekFeedback;
  bool _seekFeedbackLeft = false;

  /// Monotonic guard for initialisation and retry. A stale attempt (a retry
  /// started, or the screen disposed) must never attach a listener, show
  /// controls, or replace a newer controller.
  int _initGeneration = 0;

  static const _speeds = <double>[0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  @override
  void initState() {
    super.initState();
    _init();
  }

  @override
  void dispose() {
    // Invalidate any in-flight initialisation before releasing the controller
    // so a late completion cannot attach a listener after teardown.
    _initGeneration++;
    _hideTimer?.cancel();
    _feedbackTimer?.cancel();
    _focusNode.dispose();
    final controller = _controller;
    _controller = null;
    unawaited(_disposeController(controller));
    _restoreSystemChrome();
    super.dispose();
  }

  /// Removes the listener and releases a controller without letting a platform
  /// teardown error escape (some platforms throw from a failed init's dispose).
  Future<void> _disposeController(VideoPlayerController? controller) async {
    if (controller == null) return;
    controller.removeListener(_onListen);
    try {
      await controller.dispose();
    } catch (_) {
      // Already released or unsupported platform backend.
    }
  }

  Future<void> _init() async {
    final generation = ++_initGeneration;

    // Retrying must release the previous controller (including one whose
    // initialisation failed) before a new attempt starts.
    final previous = _controller;
    _controller = null;
    // Release without awaiting: a controller whose init failed can hang on
    // dispose, and a retry must never wait for the old platform handle.
    unawaited(_disposeController(previous));
    if (!mounted || generation != _initGeneration) return;
    setState(() {
      _initializing = true;
      _error = null;
    });

    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.networkUrl(
        widget.api.fileDownloadUri(widget.file.path),
        httpHeaders: widget.api.authHeaders,
      );
      await controller.initialize();
      if (!mounted || generation != _initGeneration) {
        unawaited(_disposeController(controller));
        return;
      }
      await controller.setVolume(_volume);
      await controller.setPlaybackSpeed(_speed);
      await controller.play();
      if (!mounted || generation != _initGeneration) {
        unawaited(_disposeController(controller));
        return;
      }
      _controller = controller;
      controller.addListener(_onListen);
      setState(() => _initializing = false);
      _scheduleHide();
    } catch (e) {
      // A failed controller is never left behind for a later retry to leak.
      // Disposal is not awaited because a failed platform handle can stall
      // teardown; the error state must appear immediately.
      unawaited(_disposeController(controller));
      if (!mounted || generation != _initGeneration) return;
      setState(() {
        _error = _friendly(e);
        _initializing = false;
      });
    }
  }

  String _friendly(Object e) {
    if (e is ApiException) {
      if (e.status == 401) return 'Your session expired. Sign in again.';
      if (e.status == 404) return 'This video is no longer on the server.';
      return e.message;
    }
    final text = e.toString();
    if (text.contains('Unsupported') || text.contains('format')) {
      return 'This device has no decoder for ${widget.file.name.split('.').last.toUpperCase()} video. '
          'Save it and open it with another player.';
    }
    return 'The video stream could not be started. Check your connection and try again.';
  }

  void _onListen() {
    if (!mounted) return;
    setState(() {});
    if (_controller?.value.isPlaying == true) _scheduleHide();
  }

  /// Arms the auto-hide countdown.
  ///
  /// `restart: false` (the default) is what the controller listener uses. The
  /// listener fires on every playback tick, so restarting the timer there would
  /// push the deadline back forever and the controls would never hide.
  void _scheduleHide({bool restart = false}) {
    if (!restart && (_hideTimer?.isActive ?? false)) return;
    _hideTimer?.cancel();
    if (!mounted) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (!mounted) return;
      if (_controller?.value.isPlaying == true && !_seeking) {
        setState(() => _controlsVisible = false);
      }
    });
  }

  void _toggleControls() {
    _focusNode.requestFocus();
    setState(() => _controlsVisible = !_controlsVisible);
    if (_controlsVisible) _scheduleHide(restart: true);
  }

  void _showControls({bool scheduleHide = true}) {
    if (!_controlsVisible) setState(() => _controlsVisible = true);
    if (scheduleHide) _scheduleHide(restart: true);
  }

  Future<void> _togglePlay() async {
    final controller = _controller;
    if (controller == null) return;
    if (controller.value.isPlaying) {
      await controller.pause();
      setState(() => _controlsVisible = true);
      _hideTimer?.cancel();
    } else {
      await controller.play();
      _scheduleHide(restart: true);
    }
  }

  Future<void> _setMuted(bool mute) async {
    final controller = _controller;
    if (controller == null) return;
    final volume = mute
        ? 0.0
        : _volume > 0
            ? _volume
            : 1.0;
    setState(() {
      _muted = mute;
      _volume = mute ? _volume : (_volume > 0 ? _volume : 1.0);
    });
    await controller.setVolume(volume);
    _scheduleHide(restart: true);
  }

  Future<void> _toggleMute() => _setMuted(!_muted || _volume <= 0);

  Future<void> _setSpeed(double speed) async {
    final controller = _controller;
    if (controller == null) return;
    setState(() => _speed = speed);
    await controller.setPlaybackSpeed(speed);
    _scheduleHide(restart: true);
  }

  Future<void> _showSpeedSheet() async {
    _hideTimer?.cancel();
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
      builder: (sheetContext) => Theme(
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
                  style: AppTextStyle.title3.copyWith(
                    color: hostTheme.colorScheme.onSurface,
                  ),
                ),
                const SizedBox(height: AppDimens.space12),
                Wrap(
                  spacing: AppDimens.space8,
                  runSpacing: AppDimens.space8,
                  children: [
                    for (final option in _speeds)
                      Semantics(
                        button: true,
                        selected: (_speed - option).abs() < 0.001,
                        label: '$option times speed',
                        child: ChoiceChip(
                          label: Text(option == 1.0 ? '1×' : '$option×'),
                          selected: (_speed - option).abs() < 0.001,
                          onSelected: (_) {
                            _setSpeed(option);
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
      ),
    );
    _scheduleHide(restart: true);
  }

  /// Google Photos-style 10-second nudges, clamped to the real duration.
  Future<void> _seekBy(Duration delta) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    var target = controller.value.position + delta;
    if (target < Duration.zero) target = Duration.zero;
    if (target > controller.value.duration) target = controller.value.duration;
    await controller.seekTo(target);
    _scheduleHide(restart: true);
  }

  Future<void> _seekTo(Duration target) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    var clamped = target;
    if (clamped < Duration.zero) clamped = Duration.zero;
    if (clamped > controller.value.duration) {
      clamped = controller.value.duration;
    }
    await controller.seekTo(clamped);
  }

  Future<void> _seekByWithFeedback(Duration delta) async {
    final controller = _controller;
    if (controller == null || !controller.value.isInitialized) return;
    final forward = delta > Duration.zero;
    _showFeedback(forward ? '+10 s' : '−10 s', left: !forward);
    await _seekBy(delta);
  }

  void _showFeedback(String label, {required bool left}) {
    _feedbackTimer?.cancel();
    setState(() {
      _seekFeedback = label;
      _seekFeedbackLeft = left;
    });
    _feedbackTimer = Timer(const Duration(milliseconds: 700), () {
      if (mounted) setState(() => _seekFeedback = null);
    });
  }

  void _onDoubleTap() {
    final x = _doubleTapX;
    if (x == null) return;
    final width = MediaQuery.sizeOf(context).width;
    if (x < width * 0.35) {
      _seekByWithFeedback(const Duration(seconds: -10));
    } else if (x > width * 0.65) {
      _seekByWithFeedback(const Duration(seconds: 10));
    } else {
      _togglePlay();
    }
  }

  Future<void> _toggleFullscreen() async {
    final next = !_fullscreen;
    setState(() {
      _fullscreen = next;
      _controlsVisible = true;
    });
    if (next) {
      await SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
      await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      _restoreSystemChrome();
    }
    _scheduleHide(restart: true);
  }

  void _restoreSystemChrome() {
    SystemChrome.setPreferredOrientations(DeviceOrientation.values);
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  Future<void> _saveToDevice() async {
    try {
      final result = await DownloadService(widget.api).saveAs(
        remotePath: widget.file.path,
        fileName: widget.file.name,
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

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.space || key == LogicalKeyboardKey.keyK) {
      _togglePlay();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft || key == LogicalKeyboardKey.keyJ) {
      _seekByWithFeedback(const Duration(seconds: -10));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.keyL) {
      _seekByWithFeedback(const Duration(seconds: 10));
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyM) {
      _toggleMute();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.keyF) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape && _fullscreen) {
      _toggleFullscreen();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final controller = _controller;
    final value = controller?.value;
    final initialized = value?.isInitialized == true;
    // Video runs on a black canvas: use a complete dark ColorScheme so the
    // page header, empty states and tonal control surfaces resolve together.
    final darkTheme = Theme.of(context).copyWith(
      brightness: Brightness.dark,
      colorScheme: AppColors.scheme(Brightness.dark),
    );

    final body = _initializing
        ? Center(
            child: SizedBox(
              width: 28,
              height: 28,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 2.5,
              ),
            ),
          )
        : _error != null
            ? Center(
                child: SingleChildScrollView(
                  padding: const EdgeInsets.all(AppDimens.pageMargin),
                  child: NexaEmptyState(
                    centered: true,
                    icon: Icons.movie_outlined,
                    title: 'Can\u2019t play this video',
                    hint: _error,
                    actionLabel: 'Retry',
                    actionIcon: Icons.refresh_rounded,
                    onAction: _init,
                    secondary: NexaTextButton(
                      onPressed: _saveToDevice,
                      icon: const Icon(
                        Icons.download_outlined,
                        size: AppDimens.iconSmall,
                      ),
                      child: const Text('Save to device'),
                    ),
                  ),
                ),
              )
            : initialized
                ? _buildPlayer(controller!, value!)
                : const SizedBox.shrink();

    return PopScope(
      canPop: !_fullscreen,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _fullscreen) _toggleFullscreen();
      },
      child: Scaffold(
        backgroundColor: AppColors.canvasDark,
        body: Focus(
          focusNode: _focusNode,
          autofocus: true,
          onKeyEvent: _onKey,
          child: MouseRegion(
            onHover: (_) {
              if (initialized) _showControls();
            },
            onExit: (_) {
              if (_controller?.value.isPlaying == true) {
                _scheduleHide(restart: true);
              }
            },
            child: SafeArea(
              top: !_fullscreen,
              bottom: false,
              child: Theme(
                data: darkTheme,
                child: Stack(
                  children: [
                    Positioned.fill(child: body),
                    // The information bar also covers loading and failure states,
                    // so Back and Save are always reachable on this screen.
                    NexaVideoTopBar(
                      title: widget.file.name,
                      subtitle: widget.file.modified == null
                          ? null
                          : Format.shortDateTime(
                              widget.file.modified!.toLocal(),
                            ),
                      visible: _controlsVisible,
                      onBack: () => Navigator.of(context).maybePop(),
                      trailing: _topMenu(),
                    ),
                    if (initialized) ...[
                      _centerOverlay(controller!, value!),
                      _seekFeedbackPill(),
                      _videoControls(context, controller, value),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _centerOverlay(
    VideoPlayerController controller,
    VideoPlayerValue value,
  ) {
    final showPlay = !value.isPlaying && !value.isBuffering;
    return Center(
      child: Stack(
        alignment: Alignment.center,
        children: [
          if (value.isBuffering)
            Container(
              width: AppDimens.space56 + AppDimens.space8,
              height: AppDimens.space56 + AppDimens.space8,
              decoration: const BoxDecoration(
                color: AppColors.scrim,
                shape: BoxShape.circle,
              ),
              child: const Center(
                child: SizedBox(
                  width: 26,
                  height: 26,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2.5,
                  ),
                ),
              ),
            ),
          NexaVideoCenterPlay(
            visible: showPlay,
            playing: false,
            onTap: _togglePlay,
          ),
        ],
      ),
    );
  }

  Widget _seekFeedbackPill() {
    final left = _seekFeedbackLeft;
    return Positioned(
      left: AppDimens.space24,
      right: AppDimens.space24,
      bottom: MediaQuery.paddingOf(context).bottom + 180,
      child: IgnorePointer(
        child: Center(
          child: AnimatedOpacity(
            opacity: _seekFeedback == null ? 0 : 1,
            duration: AppMotion.resolve(context, AppMotion.fast),
            curve: AppMotion.standard,
            child: Align(
              alignment: left ? Alignment.centerLeft : Alignment.centerRight,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: AppDimens.space16,
                  vertical: AppDimens.space8,
                ),
                decoration: BoxDecoration(
                  color: AppColors.scrim,
                  borderRadius: BorderRadius.circular(AppShape.pill),
                ),
                child: Text(
                  _seekFeedback ?? '',
                  style: AppTextStyle.labelMedium.copyWith(
                    color: Colors.white,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _topMenu() {
    return Material(
      color: AppColors.scrim,
      shape: const CircleBorder(),
      clipBehavior: Clip.antiAlias,
      child: PopupMenuButton<_VideoTopAction>(
        tooltip: 'More controls',
        color: AppColors.scheme(Brightness.dark).surfaceContainerHigh,
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: AppDimens.touchTarget * 4),
        icon: const SizedBox(
          width: AppDimens.touchTarget,
          height: AppDimens.touchTarget,
          child: Icon(
            Icons.more_vert_rounded,
            color: Colors.white,
            size: AppDimens.iconMedium,
          ),
        ),
        onSelected: (action) {
          switch (action) {
            case _VideoTopAction.save:
              _saveToDevice();
            case _VideoTopAction.mute:
              _toggleMute();
            case _VideoTopAction.speed1:
              _showSpeedSheet();
          }
        },
        itemBuilder: (context) => [
          const PopupMenuItem(
            value: _VideoTopAction.save,
            height: 52,
            padding: EdgeInsets.symmetric(horizontal: AppDimens.space12),
            child: NexaMenuLabel(
              icon: Icons.download_outlined,
              label: 'Save to device',
            ),
          ),
          PopupMenuItem(
            value: _VideoTopAction.mute,
            height: 52,
            padding: const EdgeInsets.symmetric(horizontal: AppDimens.space12),
            child: NexaMenuLabel(
              icon: _muted || _volume <= 0
                  ? Icons.volume_up_outlined
                  : Icons.volume_off_outlined,
              label: _muted || _volume <= 0 ? 'Unmute' : 'Mute',
            ),
          ),
          const PopupMenuDivider(height: AppDimens.space8),
          const PopupMenuItem(
            value: _VideoTopAction.speed1,
            height: 52,
            padding: EdgeInsets.symmetric(horizontal: AppDimens.space12),
            child: NexaMenuLabel(
              icon: Icons.speed_rounded,
              label: 'Playback speed…',
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlayer(
    VideoPlayerController controller,
    VideoPlayerValue value,
  ) {
    final aspect = value.aspectRatio > 0 ? value.aspectRatio : 16 / 9;
    final video = Center(
      child: AspectRatio(
        aspectRatio: aspect,
        child: VideoPlayer(controller),
      ),
    );

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      onDoubleTapDown: (details) => _doubleTapX = details.localPosition.dx,
      onDoubleTap: _onDoubleTap,
      child: Stack(children: [Positioned.fill(child: video)]),
    );
  }

  /// Expressive floating transport: custom painted timeline, 10-second
  /// nudges, stateful play control, mute, speed and full-screen. The screen
  /// owns auto-hide; a seek pauses it so controls never vanish mid-drag.
  Widget _videoControls(
    BuildContext context,
    VideoPlayerController controller,
    VideoPlayerValue value,
  ) {
    var buffered = Duration.zero;
    for (final range in value.buffered) {
      if (range.end > buffered) buffered = range.end;
    }
    return NexaVideoTransport(
      position: value.position,
      duration: value.duration,
      buffered: buffered,
      playing: value.isPlaying,
      muted: _muted || _volume <= 0,
      fullscreen: _fullscreen,
      visible: _controlsVisible,
      speed: _speed,
      onTogglePlay: _togglePlay,
      onSeekBy: _seekByWithFeedback,
      onSeek: _seekTo,
      onSeekStart: () {
        _seeking = true;
        _hideTimer?.cancel();
      },
      onSeekEnd: () {
        _seeking = false;
        _scheduleHide(restart: true);
      },
      onToggleMute: _toggleMute,
      onToggleFullscreen: _toggleFullscreen,
      onSpeed: _showSpeedSheet,
    );
  }
}

enum _VideoTopAction { save, mute, speed1 }
