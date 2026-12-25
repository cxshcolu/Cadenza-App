import 'dart:math' as math;
import 'package:flutter/material.dart';

class WavySeekbar extends StatefulWidget {
  final double progress; // 0..1
  final bool playing;
  final Color activeColor;
  final ValueChanged<double> onSeek;
  final ValueChanged<double>? onScrub;

  const WavySeekbar({
    super.key,
    required this.progress,
    required this.playing,
    required this.activeColor,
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

  @override
  void initState() {
    super.initState();
    _wave = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );
    if (widget.playing) _wave.repeat();
  }

  @override
  void didUpdateWidget(covariant WavySeekbar old) {
    super.didUpdateWidget(old);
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
            final f = _fractionFor(d.localPosition.dx, w);
            widget.onSeek(f);
          },
          onHorizontalDragStart: (d) {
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
            height: 30,
            width: double.infinity,
            child: AnimatedBuilder(
              animation: _wave,
              builder: (context, _) => CustomPaint(
                painter: _WavySeekbarPainter(
                  progress: value,
                  phase: _wave.value * math.pi * 2.0,
                  amplitude: widget.playing ? 2.6 : 0.0,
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

class _WavySeekbarPainter extends CustomPainter {
  final double progress;
  final double phase;
  final double amplitude;
  final Color activeColor;
  final bool scrubbing;

  _WavySeekbarPainter({
    required this.progress,
    required this.phase,
    required this.amplitude,
    required this.activeColor,
    required this.scrubbing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    final splitX = (size.width * progress).clamp(0.0, size.width);

    // Inactive straight track
    final bgPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.18)
      ..strokeWidth = 3.2
      ..strokeCap = StrokeCap.round;
    if (splitX < size.width) {
      canvas.drawLine(Offset(splitX, cy), Offset(size.width, cy), bgPaint);
    }

    // Active wavy snake track
    final activePaint = Paint()
      ..color = activeColor
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3.4
      ..strokeCap = StrokeCap.round;

    if (splitX > 1.0) {
      if (amplitude <= 0.05) {
        canvas.drawLine(Offset(0, cy), Offset(splitX, cy), activePaint);
      } else {
        final path = Path();
        const step = 3.0;
        const freq = 0.16;
        for (double x = 0; x <= splitX; x += step) {
          final edgeTaper = ((splitX - x) / 14.0).clamp(0.0, 1.0);
          final y = cy + math.sin(x * freq - phase) * amplitude * edgeTaper;
          if (x == 0) {
            path.moveTo(x, y);
          } else {
            path.lineTo(x, y);
          }
        }
        path.lineTo(splitX, cy);
        canvas.drawPath(path, activePaint);
      }
    }

    // Glowing thumb
    final r = scrubbing ? 7.5 : 5.5;
    canvas.drawCircle(
      Offset(splitX, cy),
      r + 3.0,
      Paint()..color = activeColor.withValues(alpha: 0.25),
    );
    canvas.drawCircle(
      Offset(splitX, cy),
      r,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant _WavySeekbarPainter old) =>
      old.progress != progress ||
      old.phase != phase ||
      old.amplitude != amplitude ||
      old.activeColor != activeColor ||
      old.scrubbing != scrubbing;
}
