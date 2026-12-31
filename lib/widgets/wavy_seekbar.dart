import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

/// Three selectable seekbar styles:
/// - `'wavelength'`: calm acoustic bars with a smooth traveling wave from 0 to playhead
/// - `'wavey'`: continuous flowing sine-wave line from 0 to playhead, flat line after
/// - `'simple'`: clean straight progress line with circular thumb
class WavySeekbar extends StatefulWidget {
  final double progress; // 0..1
  final bool playing;
  final Color activeColor;
  final String? songId;
  final String style; // 'wavelength' | 'wavey' | 'simple'
  final ValueChanged<double> onSeek;
  final ValueChanged<double>? onScrub;

  const WavySeekbar({
    super.key,
    required this.progress,
    required this.playing,
    required this.activeColor,
    this.songId,
    this.style = 'wavelength',
    required this.onSeek,
    this.onScrub,
  });

  @override
  State<WavySeekbar> createState() => _WavySeekbarState();
}

class _WavySeekbarState extends State<WavySeekbar>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  double _phase = 0.0;
  double _waveAmp = 0.0; // smoothly ramps 0..1 on play/pause (zero snap!)
  double _smoothProgress = 0.0;
  Duration _lastTick = Duration.zero;
  double? _draggingProgress;
  late List<double> _bars;

  static const int _barCount = 48;

  @override
  void initState() {
    super.initState();
    _bars = _generateBars(widget.songId);
    _smoothProgress = widget.progress.clamp(0.0, 1.0);
    _waveAmp = widget.playing ? 1.0 : 0.0;
    _ticker = createTicker(_onTick);
    if (widget.playing) _ticker.start();
  }

  void _onTick(Duration elapsed) {
    final dt = _lastTick == Duration.zero
        ? 0.016
        : ((elapsed - _lastTick).inMicroseconds / 1e6).clamp(0.001, 0.05);
    _lastTick = elapsed;

    // Smoothly ramp wave amplitude on play/pause so nothing ever twitches or snaps
    final targetAmp = widget.playing ? 1.0 : 0.0;
    _waveAmp += (targetAmp - _waveAmp) * (1.0 - math.exp(-dt * 7.5));
    if (widget.playing || _waveAmp > 0.005) {
      _phase = (_phase + dt * 3.4) % (math.pi * 200.0);
    }

    // Smoothly chase incoming progress so 200ms audio position ticks glide at 60/120fps
    final targetProg = _draggingProgress ?? widget.progress.clamp(0.0, 1.0);
    final diff = targetProg - _smoothProgress;
    if (_draggingProgress != null || diff.abs() > 0.12) {
      _smoothProgress = targetProg;
    } else {
      _smoothProgress += diff * (1.0 - math.exp(-dt * 14.0));
    }

    if (!widget.playing && _waveAmp <= 0.005 && diff.abs() < 0.0004) {
      _waveAmp = 0.0;
      _smoothProgress = targetProg;
      _ticker.stop();
      _lastTick = Duration.zero;
    }
    setState(() {});
  }

  @override
  void didUpdateWidget(covariant WavySeekbar old) {
    super.didUpdateWidget(old);
    if (old.songId != widget.songId) {
      _bars = _generateBars(widget.songId);
      _smoothProgress = widget.progress.clamp(0.0, 1.0);
    }
    final needsTicker = widget.playing ||
        _waveAmp > 0.005 ||
        (widget.progress.clamp(0.0, 1.0) - _smoothProgress).abs() > 0.0005;
    if (needsTicker && !_ticker.isActive) {
      _lastTick = Duration.zero;
      _ticker.start();
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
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
      final contour = 0.46 + 0.54 * math.sin(t * math.pi).clamp(0.18, 1.0);
      final phrase = 0.72 + 0.28 * math.sin(t * math.pi * 5.0 + (h % 7));
      final jitter = 0.34 + rng.nextDouble() * 0.66;
      return (contour * phrase * jitter).clamp(0.20, 1.0);
    });
    return List<double>.generate(_barCount, (i) {
      final prev = raw[math.max(0, i - 1)];
      final cur = raw[i];
      final next = raw[math.min(_barCount - 1, i + 1)];
      return (prev * 0.20 + cur * 0.60 + next * 0.20).clamp(0.20, 1.0);
    });
  }

  double _fractionFor(double dx, double width) =>
      (dx / width.clamp(1.0, double.infinity)).clamp(0.0, 1.0);

  @override
  Widget build(BuildContext context) {
    final value = (_draggingProgress ?? _smoothProgress).clamp(0.0, 1.0);

    return LayoutBuilder(
      builder: (context, constraints) {
        final w = constraints.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (d) {
            HapticFeedback.selectionClick();
            final f = _fractionFor(d.localPosition.dx, w);
            setState(() => _smoothProgress = f);
            widget.onSeek(f);
          },
          onHorizontalDragStart: (d) {
            HapticFeedback.selectionClick();
            final f = _fractionFor(d.localPosition.dx, w);
            setState(() {
              _draggingProgress = f;
              _smoothProgress = f;
            });
            widget.onScrub?.call(f);
          },
          onHorizontalDragUpdate: (d) {
            final f = _fractionFor(d.localPosition.dx, w);
            setState(() {
              _draggingProgress = f;
              _smoothProgress = f;
            });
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
            child: CustomPaint(
              painter: _SeekbarPainter(
                style: widget.style,
                bars: _bars,
                progress: value,
                phase: _phase,
                waveAmp: _waveAmp,
                activeColor: widget.activeColor,
                scrubbing: _draggingProgress != null,
              ),
            ),
          ),
        );
      },
    );
  }
}

class _SeekbarPainter extends CustomPainter {
  final String style;
  final List<double> bars;
  final double progress;
  final double phase;
  final double waveAmp;
  final Color activeColor;
  final bool scrubbing;

  _SeekbarPainter({
    required this.style,
    required this.bars,
    required this.progress,
    required this.phase,
    required this.waveAmp,
    required this.activeColor,
    required this.scrubbing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0) return;
    switch (style) {
      case 'simple':
        _paintSimple(canvas, size);
      case 'wavey':
        _paintWavey(canvas, size);
      default:
        _paintWavelength(canvas, size);
    }
  }

  /// Style 1: Wavelength — acoustic bars with a smooth continuous traveling wave
  /// flowing from start (0) all the way to the current timestamp (splitX).
  void _paintWavelength(Canvas canvas, Size size) {
    final n = bars.length;
    if (n == 0) return;

    final cy = size.height * 0.5;
    final maxH = size.height * (scrubbing ? 0.88 : 0.80);
    const minH = 4.0;
    final slotW = size.width / n;
    final barW = (slotW * 0.54).clamp(2.2, 4.2);
    final radius = Radius.circular(barW * 0.5);
    final splitX = (size.width * progress).clamp(0.0, size.width);

    final playedPaint = Paint()..color = activeColor;
    final unplayedPaint = Paint()..color = Colors.white.withValues(alpha: 0.22);

    // Smooth traveling wave across 0..splitX with soft 22px fade right at playhead (zero twitch!)
    final heights = List<double>.generate(n, (i) {
      final cx = slotW * (i + 0.5);
      final distToHead = (cx - splitX).abs();
      double amp = bars[i];
      if (waveAmp > 0.005 && cx < splitX + 18.0) {
        final edgeFade = ((splitX + 14.0 - cx) / 26.0).clamp(0.0, 1.0);
        final smoothFade = edgeFade * edgeFade * (3.0 - 2.0 * edgeFade);
        final waveVal = 0.74 + 0.26 * math.sin(cx * 0.048 - phase);
        amp = (amp * (1.0 + (waveVal - 1.0) * waveAmp * smoothFade)).clamp(0.16, 1.0);
      }
      if (scrubbing && distToHead < slotW * 2.4) {
        amp = (amp * (1.0 + 0.18 * (1.0 - distToHead / (slotW * 2.4)))).clamp(0.20, 1.0);
      }
      return minH + (maxH - minH) * amp;
    });

    for (var i = 0; i < n; i++) {
      final cx = slotW * (i + 0.5);
      final h = heights[i];
      canvas.drawRRect(
        RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, cy), width: barW, height: h), radius),
        unplayedPaint,
      );
    }

    if (splitX > 0.5) {
      canvas.save();
      canvas.clipRect(Rect.fromLTWH(0, 0, splitX, size.height));
      for (var i = 0; i < n; i++) {
        final cx = slotW * (i + 0.5);
        if (cx - barW * 0.5 > splitX) break;
        final h = heights[i];
        canvas.drawRRect(
          RRect.fromRectAndRadius(Rect.fromCenter(center: Offset(cx, cy), width: barW, height: h), radius),
          playedPaint,
        );
      }
      canvas.restore();
    }

    if (scrubbing) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(splitX, cy), width: 3.4, height: size.height * 0.92),
          const Radius.circular(2),
        ),
        Paint()..color = Colors.white,
      );
    }
  }

  /// Style 2: Wavey — continuous flowing sine-wave line from start (0) to current timestamp,
  /// smooth straight line for the remaining track, and a crisp vertical thumb pill.
  void _paintWavey(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    final splitX = (size.width * progress).clamp(0.0, size.width);
    final strokeW = scrubbing ? 3.8 : 3.2;

    // Unplayed calm straight track
    if (splitX < size.width - 1.0) {
      canvas.drawLine(
        Offset(splitX, cy),
        Offset(size.width, cy),
        Paint()
          ..color = Colors.white.withValues(alpha: 0.24)
          ..strokeWidth = 2.8
          ..strokeCap = StrokeCap.round,
      );
    }

    // Played continuous flowing sine wave from 0..splitX
    if (splitX > 1.0) {
      final amp = (scrubbing ? 2.4 : 4.2) * waveAmp;
      const freq = 0.145;
      final path = Path();
      const step = 2.0;
      for (double x = 0.0; x <= splitX; x += step) {
        final endTaper = ((splitX - x) / 14.0).clamp(0.0, 1.0);
        final startTaper = (x / 10.0).clamp(0.0, 1.0);
        final taper = endTaper * startTaper;
        final y = cy + math.sin(x * freq - phase) * amp * taper;
        if (x == 0.0) {
          path.moveTo(x, y);
        } else {
          path.lineTo(x, y);
        }
      }
      path.lineTo(splitX, cy);

      canvas.drawPath(
        path,
        Paint()
          ..color = activeColor
          ..style = PaintingStyle.stroke
          ..strokeWidth = strokeW
          ..strokeCap = StrokeCap.round
          ..strokeJoin = StrokeJoin.round,
      );
    }

    // Crisp vertical pill playhead thumb
    final thumbH = scrubbing ? 18.0 : 14.0;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(splitX, cy), width: 4.0, height: thumbH),
        const Radius.circular(2.0),
      ),
      Paint()..color = Colors.white,
    );
  }

  /// Style 3: Simple — clean classic rounded progress line with circular thumb.
  void _paintSimple(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    final splitX = (size.width * progress).clamp(0.0, size.width);
    final trackH = scrubbing ? 5.6 : 4.0;
    final r = Radius.circular(trackH * 0.5);

    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromLTWH(0, cy - trackH * 0.5, size.width, trackH),
        r,
      ),
      Paint()..color = Colors.white.withValues(alpha: 0.22),
    );

    if (splitX > 0.5) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(0, cy - trackH * 0.5, splitX, trackH),
          r,
        ),
        Paint()..color = activeColor,
      );
    }

    canvas.drawCircle(
      Offset(splitX, cy),
      scrubbing ? 7.5 : 5.5,
      Paint()..color = Colors.white,
    );
  }

  @override
  bool shouldRepaint(covariant _SeekbarPainter old) =>
      old.style != style ||
      old.progress != progress ||
      old.phase != phase ||
      old.waveAmp != waveAmp ||
      old.activeColor != activeColor ||
      old.scrubbing != scrubbing ||
      old.bars != bars;
}
