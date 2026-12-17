import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/design/app_colors.dart';
import '../../core/design/app_dimensions.dart';
import '../../core/design/app_motion.dart';
import '../../core/design/app_typography.dart';
import '../../core/utils/format.dart';

/// Expressive transport surface for the video player.
///
/// The controls float directly over the video with no panel: a custom painted
/// timeline (buffered range, played range, growable thumb and a time bubble
/// while scrubbing), readable elapsed/remaining times, 10-second nudges, a
/// stateful play/pause control, mute, speed and full-screen. Visibility is
/// owned by the screen so auto-hide never interferes with an active seek.
class NexaVideoTransport extends StatefulWidget {
  final Duration position;
  final Duration duration;
  final Duration buffered;
  final bool playing;
  final bool muted;
  final bool fullscreen;
  final bool visible;
  final double speed;
  final VoidCallback onTogglePlay;
  final ValueChanged<Duration> onSeekBy;
  final ValueChanged<Duration> onSeek;
  final VoidCallback onSeekStart;
  final VoidCallback onSeekEnd;
  final VoidCallback onToggleMute;
  final VoidCallback onToggleFullscreen;
  final VoidCallback? onSpeed;

  const NexaVideoTransport({
    super.key,
    required this.position,
    required this.duration,
    required this.buffered,
    required this.playing,
    required this.muted,
    required this.fullscreen,
    required this.visible,
    required this.speed,
    required this.onTogglePlay,
    required this.onSeekBy,
    required this.onSeek,
    required this.onSeekStart,
    required this.onSeekEnd,
    required this.onToggleMute,
    required this.onToggleFullscreen,
    this.onSpeed,
  });

  @override
  State<NexaVideoTransport> createState() => _NexaVideoTransportState();
}

class _NexaVideoTransportState extends State<NexaVideoTransport> {
  bool _dragging = false;
  double _dragFraction = 0;

  double get _durationMs => widget.duration.inMilliseconds.toDouble();

  double get _fraction {
    if (_dragging) return _dragFraction;
    if (_durationMs <= 0) return 0;
    return (widget.position.inMilliseconds / _durationMs)
        .clamp(0.0, 1.0)
        .toDouble();
  }

  Duration _at(double fraction) => Duration(
        milliseconds:
            (fraction.clamp(0.0, 1.0) * widget.duration.inMilliseconds).round(),
      );

  @override
  Widget build(BuildContext context) {
    final duration = widget.duration;
    final shown = _dragging ? _at(_dragFraction) : widget.position;
    final remaining = duration - shown;
    final bufferedFraction = _durationMs <= 0
        ? 0.0
        : (widget.buffered.inMilliseconds / _durationMs)
            .clamp(0.0, 1.0)
            .toDouble();

    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: AnimatedSlide(
        offset: widget.visible ? Offset.zero : const Offset(0, 0.08),
        duration: AppMotion.resolve(context, AppMotion.fast),
        curve: AppMotion.standard,
        child: AnimatedOpacity(
          opacity: widget.visible ? 1 : 0,
          duration: AppMotion.resolve(context, AppMotion.fast),
          curve: AppMotion.standard,
          child: IgnorePointer(
            ignoring: !widget.visible,
            child: DecoratedBox(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x00000000), Color(0xCC020805)],
                ),
              ),
              child: SafeArea(
                top: false,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    AppDimens.space20,
                    AppDimens.space32,
                    AppDimens.space20,
                    AppDimens.space12,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _TimeRow(
                        position: shown,
                        remaining: remaining,
                        scrubbing: _dragging,
                      ),
                      const SizedBox(height: AppDimens.space4),
                      _Scrubber(
                        fraction: _fraction,
                        buffered: bufferedFraction,
                        dragging: _dragging,
                        enabled: duration > Duration.zero,
                        onStart: (f) {
                          widget.onSeekStart();
                          setState(() {
                            _dragging = true;
                            _dragFraction = f;
                          });
                        },
                        onMove: (f) => setState(() => _dragFraction = f),
                        onEnd: (f) {
                          setState(() {
                            _dragging = false;
                            _dragFraction = f;
                          });
                          widget.onSeek(_at(f));
                          widget.onSeekEnd();
                        },
                        onCancel: () {
                          if (!mounted) return;
                          setState(() => _dragging = false);
                          widget.onSeekEnd();
                        },
                      ),
                      const SizedBox(height: AppDimens.space12),
                      Row(
                        children: [
                          _ScrimIcon(
                            icon: Icons.replay_10_rounded,
                            tooltip: 'Back 10 seconds',
                            onTap: () => widget.onSeekBy(
                              const Duration(seconds: -10),
                            ),
                          ),
                          const SizedBox(width: AppDimens.space8),
                          _PlayControl(
                            playing: widget.playing,
                            onTap: widget.onTogglePlay,
                          ),
                          const SizedBox(width: AppDimens.space8),
                          _ScrimIcon(
                            icon: Icons.forward_10_rounded,
                            tooltip: 'Forward 10 seconds',
                            onTap: () => widget.onSeekBy(
                              const Duration(seconds: 10),
                            ),
                          ),
                          const Spacer(),
                          _ScrimIcon(
                            icon: widget.muted
                                ? Icons.volume_off_rounded
                                : Icons.volume_up_rounded,
                            tooltip: widget.muted ? 'Unmute' : 'Mute',
                            onTap: widget.onToggleMute,
                          ),
                          if (widget.onSpeed != null) ...[
                            const SizedBox(width: AppDimens.space8),
                            _SpeedPill(
                              speed: widget.speed,
                              onTap: widget.onSpeed!,
                            ),
                          ],
                          const SizedBox(width: AppDimens.space8),
                          _ScrimIcon(
                            icon: widget.fullscreen
                                ? Icons.fullscreen_exit_rounded
                                : Icons.fullscreen_rounded,
                            tooltip: widget.fullscreen
                                ? 'Exit full screen'
                                : 'Full screen',
                            onTap: widget.onToggleFullscreen,
                          ),
                        ],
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

class _TimeRow extends StatelessWidget {
  final Duration position;
  final Duration remaining;
  final bool scrubbing;
  const _TimeRow({
    required this.position,
    required this.remaining,
    required this.scrubbing,
  });

  @override
  Widget build(BuildContext context) {
    final base = AppTextStyle.numeric.copyWith(
      fontSize: 13,
      color: Colors.white,
      shadows: const [
        Shadow(color: AppColors.scrim, blurRadius: AppDimens.space6),
      ],
    );
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          Format.duration(position),
          style: base.copyWith(
            color: scrubbing ? Colors.white : Colors.white,
          ),
        ),
        Text(
          remaining.isNegative ? '0:00' : '−${Format.duration(remaining)}',
          style: base.copyWith(color: Colors.white70, shadows: const []),
        ),
      ],
    );
  }
}

/// Custom painted scrubber: rounded track, buffered range, played range and a
/// thumb that grows while scrubbing. The hit area is the full 44 dp row.
class _Scrubber extends StatelessWidget {
  final double fraction;
  final double buffered;
  final bool dragging;
  final bool enabled;
  final ValueChanged<double> onStart;
  final ValueChanged<double> onMove;
  final ValueChanged<double> onEnd;
  final VoidCallback onCancel;

  const _Scrubber({
    required this.fraction,
    required this.buffered,
    required this.dragging,
    required this.enabled,
    required this.onStart,
    required this.onMove,
    required this.onEnd,
    required this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        double fractionAt(double dx) =>
            width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0).toDouble();

        return Semantics(
          label: 'Seek video',
          value: '${(fraction * 100).round()}%',
          slider: true,
          child: SizedBox(
            height: 44,
            width: double.infinity,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: enabled
                  ? (d) {
                      onStart(fractionAt(d.localPosition.dx));
                      onEnd(fractionAt(d.localPosition.dx));
                    }
                  : null,
              onHorizontalDragStart: enabled
                  ? (d) => onStart(fractionAt(d.localPosition.dx))
                  : null,
              onHorizontalDragUpdate: enabled
                  ? (d) => onMove(fractionAt(d.localPosition.dx))
                  : null,
              onHorizontalDragEnd: enabled
                  ? (d) => onEnd(fractionAt(d.localPosition.dx))
                  : null,
              onHorizontalDragCancel: enabled ? onCancel : null,
              child: CustomPaint(
                painter: _ScrubberPainter(
                  fraction: fraction,
                  buffered: buffered,
                  dragging: dragging,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ScrubberPainter extends CustomPainter {
  final double fraction;
  final double buffered;
  final bool dragging;
  const _ScrubberPainter({
    required this.fraction,
    required this.buffered,
    required this.dragging,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final centerY = size.height / 2;
    final radius = dragging ? 8.0 : 6.0;
    final left = radius;
    final right = size.width - radius;
    final track = Rect.fromLTWH(left, centerY - 3, math.max(0, right - left), 6);
    final rrect = RRect.fromRectAndRadius(track, const Radius.circular(3));

    canvas.drawRRect(
      rrect,
      Paint()..color = Colors.white.withValues(alpha: 0.24),
    );

    final bufferedWidth = track.width * buffered.clamp(0.0, 1.0);
    if (bufferedWidth > 0) {
      canvas.save();
      canvas.clipRRect(rrect);
      canvas.drawRect(
        Rect.fromLTWH(track.left, track.top, bufferedWidth, track.height),
        Paint()..color = Colors.white.withValues(alpha: 0.38),
      );
      canvas.restore();
    }

    final playedWidth = track.width * fraction.clamp(0.0, 1.0);
    if (playedWidth > 0) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(track.left, track.top, playedWidth, track.height),
          const Radius.circular(3),
        ),
        Paint()..color = Colors.white,
      );
    }

    final thumbX = track.left + playedWidth;
    // Halo while scrubbing gives clear touch feedback without a glow.
    if (dragging) {
      canvas.drawCircle(
        Offset(thumbX, centerY),
        18,
        Paint()..color = Colors.white.withValues(alpha: 0.18),
      );
    }
    canvas.drawCircle(
      Offset(thumbX, centerY + 1),
      radius + 1.5,
      Paint()..color = const Color(0x40000000),
    );
    canvas.drawCircle(
      Offset(thumbX, centerY),
      radius,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant _ScrubberPainter oldDelegate) =>
      oldDelegate.fraction != fraction ||
      oldDelegate.buffered != buffered ||
      oldDelegate.dragging != dragging;
}

class _PlayControl extends StatelessWidget {
  final bool playing;
  final VoidCallback onTap;
  const _PlayControl({required this.playing, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final reduce = AppMotion.reducedMotion(context);
    // Shape is state: the transport control is a filled pill when idle and a
    // rounded square while playing, matching the audio player's play button.
    final radius = playing ? 20.0 : 32.0;
    return Semantics(
      button: true,
      label: playing ? 'Pause' : 'Play',
      child: SizedBox(
        width: 56,
        height: 56,
        child: AnimatedContainer(
          duration: AppMotion.resolve(context, AppMotion.normal),
          curve: reduce ? Curves.linear : AppMotion.fluid,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(radius),
            boxShadow: const [
              BoxShadow(
                color: Color(0x66000000),
                blurRadius: 10,
                offset: Offset(0, 3),
              ),
            ],
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              onTap: onTap,
              borderRadius: BorderRadius.circular(radius),
              child: Center(
                child: AnimatedSwitcher(
                  duration: AppMotion.resolve(context, AppMotion.fast),
                  child: Icon(
                    playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    key: ValueKey(playing),
                    color: AppColors.canvasDark,
                    size: AppDimens.iconLarge,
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

class _ScrimIcon extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;
  const _ScrimIcon({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
      button: true,
      label: tooltip,
      child: Tooltip(
        message: tooltip,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: AppColors.scrim,
            shape: BoxShape.circle,
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.12),
            ),
          ),
          child: SizedBox(
            width: AppDimens.touchTarget,
            height: AppDimens.touchTarget,
            child: InkWell(
              onTap: onTap,
              customBorder: const CircleBorder(),
              child: Icon(icon, color: Colors.white, size: AppDimens.iconMedium),
            ),
          ),
        ),
      ),
    );
  }
}

class _SpeedPill extends StatelessWidget {
  final double speed;
  final VoidCallback onTap;
  const _SpeedPill({required this.speed, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final label = speed == speed.roundToDouble()
        ? '${speed.toInt()}×'
        : '$speed×';
    return Semantics(
      button: true,
      label: 'Playback speed $label',
      child: Material(
        color: AppColors.scrim,
        shape: const StadiumBorder(),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(
              horizontal: AppDimens.space12,
              vertical: AppDimens.space8,
            ),
            child: Text(
              label,
              style: AppTextStyle.labelMedium.copyWith(
                color: Colors.white,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
        ),
      ),
    );
  }
}
