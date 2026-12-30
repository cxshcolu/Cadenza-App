import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class WavySeekbar extends StatefulWidget {
  final double progress; // 0..1
  final bool playing;
  final Color activeColor;
  final String? songId;
  final ValueChanged<double> onSeek;
  final ValueChanged<double>? onScrub;

  const WavySeekbar({
    super.key,
    required this.progress,
    required this.playing,
    required this.activeColor,
    this.songId,
    required this.onSeek,
    this.onScrub,
  });

  @override
  State<WavySeekbar> createState() => _WavySeekbarState();
}

class _WavySeekbarState extends State<WavySeekbar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave;
  double? _draggingProgress;
  late List<double> _bars;

  static const int _barCount = 48;

  @override
  void initState() {
    super.initState();
    _bars = _generateBars(widget.songId);
    _wave = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    );
    if (widget.playing) _wave.repeat();
  }

  @override
  void didUpdateWidget(covariant WavySeekbar old) {
    super.didUpdateWidget(old);
    if (old.songId != widget.songId) {
      _bars = _generateBars(widget.songId);
    }
    if (widget.playing && !_wave.isAnimating) {
      _wave.repeat();
    } else if (!widget.playing && _wave.isAnimating) {
      _wave.stop();
    }
  }

  @override
  void dispose() {
    _wave.dispose();
    super.dispose();
  }

  /// Deterministic, musical-looking bar envelope seeded per song ID
  static List<double> _generateBars(String? seed) {
    int h = 0x811c9dc5;
    final src = (seed == null || seed.isEmpty) ? 'cadenza-waveform' : seed;
    for (final unit in src.codeUnits) {
      h ^= unit;
      h = (h * 0x01000193) & 0x7fffffff;
    }
    final rng = math.Random(h);
    final raw = List<double>.generate(_barCount, (i) {
      final t = i / (_barCount - 1);
      // Natural song contour: gentle intro/outro taper with chorus energy peaks
      final contour = 0.45 + 0.55 * math.sin(t * math.pi).clamp(0.15, 1.0);
      final phrase = 0.72 + 0.28 * math.sin(t * math.pi * 5.0 + (h % 7));
      final jitter = 0.32 + rng.nextDouble() * 0.68;
      return (contour * phrase * jitter).clamp(0.18, 1.0);
    });
    // Light 3-tap smoothing so adjacent bars feel like an acoustic waveform
    return List<double>.generate(_barCount, (i) {
      final prev = raw[math.max(0, i - 1)];
      final cur = raw[i];
      final next = raw[math.min(_barCount - 1, i + 1)];
      return (prev * 0.20 + cur * 0.60 + next * 0.20).clamp(0.18, 1.0);
    });
  }

  double _fractionFor(double dx, double width) =>
      (dx / width.clamp(1.0, double.infinity)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final value = _draggingProgress ?? widget.progress.clamp(0.0, 1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            HapticFeedback.selectionClick();
            final f = _fractionFor(d.localPosition.dx, w);
            widget.onSeek(f);
          },
          onHorizontalDragStart: (d) {
            HapticFeedback.selectionClick();
            final f = _fractionFor(d.localPosition.dx, w);
            setState(() => _draggingProgress = f);
            widget.onScrub?.call(f);
          },
          onHorizontalDragUpdate: (d) {
            final f = _fractionFor(d.localPosition.dx, w);
            setState(() => _draggingProgress = f);
            widget.onScrub?.call(f);
          },
          onHorizontalDragEnd: (_) {
            final target = _draggingProgress;
            setState(() => _draggingProgress = null);
            if (target != null) widget.onSeek(target);
          },
          child: SizedBox(
            height: 34,
            width: double.infinity,
            child: AnimatedBuilder(
              animation: _wave,
              builder: (context, _) => CustomPaint(
                painter: _WaveformSeekbarPainter(
                  bars: _bars,
                  progress: value,
                  phase: _wave.value * math.pi * 2.0,
                  playing: widget.playing,
                  activeColor: widget.activeColor,
                  scrubbing: _draggingProgress != null,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _WaveformSeekbarPainter extends CustomPainter {
  final List<double> bars;
  final double progress;
  final double phase;
  final bool playing;
  final Color activeColor;
  final bool scrubbing;

  _WaveformSeekbarPainter({
    required this.bars,
    required this.progress,
    required this.phase,
    required this.playing,
    required this.activeColor,
    required this.scrubbing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final n = bars.length;
    if (n == 0 || size.width <= 0) return;

    final cy = size.height * 0.5;
    final maxH = size.height * (scrubbing ? 0.86 : 0.78);
    final minH = 4.0;
    final slotW = size.width / n;
    final barW = (slotW * 0.54).clamp(2.2, 4.2);
    final radius = Radius.circular(barW * 0.5);
    final splitX = (size.width * progress).clamp(0.0, size.width);

    final playedPaint = Paint()..color = activeColor;
    final unplayedPaint = Paint()..color = Colors.white.withValues(alpha: 0.22);

    for (var i = 0; i < n; i++) {
      final cx = slotW * (i + 0.5);
      final frac = (i + 0.5) / n;
      final isPlayed = cx <= splitX;
      final distToHead = (cx - splitX).abs();

      // Subtle living pulse near the active playhead while playing
      double amp = bars[i];
      if (playing) {
        final wavePulse = 1.0 + 0.10 * math.sin(phase + i * 0.45);
        final headBoost = distToHead < slotW * 2.2
            ? 1.0 + 0.16 * (1.0 - distToHead / (slotW * 2.2))
            : 1.0;
        amp = (amp * wavePulse * headBoost).clamp(0.18, 1.0);
      } else {
        amp = (amp * 0.84).clamp(0.18, 1.0);
      }
      if (scrubbing && distToHead < slotW * 2.6) {
        amp = (amp * (1.0 + 0.22 * (1.0 - distToHead / (slotW * 2.6)))).clamp(0.22, 1.0);
      }

      final h = minH + (maxH - minH) * amp;
      final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(cx, cy), width: barW, height: h),
        radius,
      );

      // Smoothly blend the bar straddling the playhead
      if (distToHead < slotW * 0.5 && frac > progress - (0.5 / n) && frac < progress + (0.5 / n)) {
        canvas.drawRRect(
          rect,
          Paint()..color = Color.lerp(activeColor, Colors.white.withValues(alpha: 0.35), 0.35)!,
        );
      } else {
        canvas.drawRRect(rect, isPlayed ? playedPaint : unplayedPaint);
      }
    }

    // Crisp glowing playhead pin when scrubbing
    if (scrubbing) {
      final pinH = size.height * 0.92;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(splitX, cy), width: 3.4, height: pinH),
          const Radius.circular(2),
        ),
        Paint()..color = Colors.white,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WaveformSeekbarPainter old) =>
      old.progress != progress ||
      old.phase != phase ||
      old.playing != playing ||
      old.activeColor != activeColor ||
      old.scrubbing != scrubbing ||
      old.bars != bars;
}
