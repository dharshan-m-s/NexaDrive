import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/design/app_motion.dart';

/// Expressive playback waveform for the audio player.
///
/// This is a deterministic visualisation derived from the track seed. It is
/// NOT measured amplitude data: NexaDrive does not decode audio frames on the
/// client, so the shape is a designed graphic (documented in the audio player
/// and the design report) rather than a false claim about the recording.
///
/// The widget still tells the truth about playback:
///
/// * Bars before [progress] are drawn in [activeColor] and bars after it in
///   [inactiveColor], so played and unplayed portions are distinct.
/// * While [playing] and motion is allowed, bars breathe with a restrained
///   organic phase (no rigid equaliser bounce). Pausing freezes them back to
///   their resting shape, giving a clear paused state.
/// * Under reduced motion (system or app preference) the bars stay still.
/// * The waveform seeks: tap or drag scrubs [progress] and reports the target
///   fraction through [onSeekStart], [onSeek] and [onSeekEnd].
class NexaAudioWaveform extends StatefulWidget {
  final String seed;
  final double progress;
  final bool playing;
  final Color activeColor;
  final Color inactiveColor;
  final ValueChanged<double>? onSeekStart;
  final ValueChanged<double>? onSeek;
  final ValueChanged<double>? onSeekEnd;
  final double height;

  const NexaAudioWaveform({
    super.key,
    required this.seed,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    this.playing = false,
    this.onSeekStart,
    this.onSeek,
    this.onSeekEnd,
    this.height = 132,
  });

  @override
  State<NexaAudioWaveform> createState() => _NexaAudioWaveformState();
}

class _NexaAudioWaveformState extends State<NexaAudioWaveform>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: AppMotion.ambient,
  );

  double _dragFraction = 0;
  bool _dragging = false;

  bool get _interactive => widget.onSeek != null;

  @override
  void didUpdateWidget(covariant NexaAudioWaveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.playing != widget.playing ||
        oldWidget.seed != widget.seed) {
      _syncAnimation();
    }
  }

  bool _motionAllowed() {
    if (!mounted) return false;
    return !AppMotion.reducedMotion(context);
  }

  void _syncAnimation() {
    if (widget.playing && _motionAllowed()) {
      if (!_controller.isAnimating) _controller.repeat();
    } else {
      _controller.stop();
      _controller.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // The reduce-motion preference can change live while the player is open.
    _syncAnimation();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  double _fractionAt(double width, double dx) =>
      width <= 0 ? 0 : (dx / width).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final shown = _dragging
        ? _dragFraction
        : widget.progress.clamp(0.0, 1.0).toDouble();
    final reduce = AppMotion.reducedMotion(context);

    return Semantics(
      label: 'Playback position',
      value: '${(shown * 100).round()}%',
      slider: true,
      child: SizedBox(
        height: widget.height,
        width: double.infinity,
        child: LayoutBuilder(
          builder: (context, constraints) {
            final width = constraints.maxWidth;
            void report(double dx, {bool start = false, bool end = false}) {
              final fraction = _fractionAt(width, dx);
              setState(() {
                _dragging = !end;
                _dragFraction = fraction;
              });
              if (start) widget.onSeekStart?.call(fraction);
              widget.onSeek?.call(fraction);
              if (end) widget.onSeekEnd?.call(fraction);
            }

            final painter = _WaveformPainter(
              seed: widget.seed,
              progress: shown,
              activeColor: widget.activeColor,
              inactiveColor: widget.inactiveColor,
              knobColor: scheme.onPrimary,
              animation: widget.playing && !reduce
                  ? _controller
                  : const AlwaysStoppedAnimation<double>(0),
              animate: widget.playing && !reduce,
              showCursor: _dragging || _interactive,
            );

            final content = RepaintBoundary(
              child: CustomPaint(
                size: Size(width, widget.height),
                painter: painter,
                isComplex: true,
                willChange: widget.playing && !reduce,
              ),
            );

            if (!_interactive) return content;

            return GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTapDown: (details) =>
                  report(details.localPosition.dx, start: true, end: true),
              onHorizontalDragStart: (details) => report(
                details.localPosition.dx,
                start: true,
              ),
              onHorizontalDragUpdate: (details) =>
                  report(details.localPosition.dx),
              onHorizontalDragEnd: (details) =>
                  report(details.localPosition.dx, end: true),
              onHorizontalDragCancel: () {
                if (!mounted) return;
                setState(() => _dragging = false);
              },
              child: content,
            );
          },
        ),
      ),
    );
  }
}

class _WaveformPainter extends CustomPainter {
  final String seed;
  final double progress;
  final Color activeColor;
  final Color inactiveColor;
  final Color knobColor;
  final Animation<double> animation;
  final bool animate;
  final bool showCursor;

  _WaveformPainter({
    required this.seed,
    required this.progress,
    required this.activeColor,
    required this.inactiveColor,
    required this.knobColor,
    required this.animation,
    required this.animate,
    required this.showCursor,
  }) : super(repaint: animation);

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    const spacing = 7.0;
    final count = math.max(12, (size.width / spacing).floor());
    final step = size.width / count;
    final barWidth = (step * 0.46).clamp(2.2, 4.6);
    final centerY = size.height / 2;
    final maxHalf = size.height / 2 - 2;
    final phase = animation.value * 2 * math.pi;

    // Deterministic organic profile: two slow envelopes plus a hashed wobble,
    // all derived from the seed so each track has a stable, unique shape.
    final h1 = _hash(seed);
    final h2 = _hash('$seed#2');
    double profile(int i) {
      final t = i / (count - 1);
      final envelope =
          0.62 + 0.26 * math.sin(t * math.pi * 1.7 + h1 * 0.0001) +
          0.10 * math.sin(t * math.pi * 4.3 + h2 * 0.0001);
      final wobble = 0.26 * math.sin(t * 31.0 + h1 * 0.00007) +
          0.16 * math.sin(t * 67.0 + h2 * 0.00009);
      return (envelope + wobble * 0.7).clamp(0.16, 1.0);
    }

    final activeRect = Rect.fromLTWH(0, 0, size.width * progress, size.height);
    final activePaint = Paint()
      ..color = activeColor
      ..strokeCap = StrokeCap.round
      ..strokeWidth = barWidth
      ..style = PaintingStyle.stroke;
    final inactivePaint = Paint()
      ..color = inactiveColor
      ..strokeCap = StrokeCap.round
      ..strokeWidth = barWidth
      ..style = PaintingStyle.stroke;

    void drawBars(Paint paint, {Rect? clip}) {
      canvas.save();
      if (clip != null) canvas.clipRect(clip);
      for (var i = 0; i < count; i++) {
        final base = profile(i);
        // Restrained breathing: a small per-bar phase offset keeps it organic
        // without becoming a dancing equaliser.
        final breath = animate
            ? 1 + 0.14 * math.sin(phase + i * 0.55 + h1 * 0.001)
            : 1.0;
        final half = (base * maxHalf * breath).clamp(3.0, maxHalf);
        final x = step * (i + 0.5);
        // A slight S-bend makes the bar feel drawn rather than a rigid box.
        final bend = (base - 0.5) * barWidth * 0.9;
        final path = Path()
          ..moveTo(x, centerY - half)
          ..quadraticBezierTo(x + bend, centerY, x, centerY + half);
        canvas.drawPath(path, paint);
      }
      canvas.restore();
    }

    drawBars(inactivePaint);
    drawBars(activePaint, clip: activeRect);

    if (showCursor) {
      final x = (size.width * progress).clamp(1.0, size.width - 1.0);
      final cursor = Paint()
        ..color = activeColor.withValues(alpha: 0.30)
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(x, 4), Offset(x, size.height - 4), cursor);
      canvas.drawCircle(
        Offset(x, centerY),
        4.5,
        Paint()..color = activeColor,
      );
      canvas.drawCircle(
        Offset(x, centerY),
        2.2,
        Paint()..color = knobColor,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformPainter oldDelegate) =>
      oldDelegate.seed != seed ||
      oldDelegate.progress != progress ||
      oldDelegate.activeColor != activeColor ||
      oldDelegate.inactiveColor != inactiveColor ||
      oldDelegate.knobColor != knobColor ||
      oldDelegate.animate != animate ||
      oldDelegate.showCursor != showCursor;

  static int _hash(String value) {
    var h = 7;
    for (final unit in value.codeUnits) {
      h = (h * 31 + unit) & 0x7fffffff;
    }
    return h;
  }
}
