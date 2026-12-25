import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/music_provider.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';

class CadenzaSplashOverlay extends ConsumerStatefulWidget {
  final Widget child;

  const CadenzaSplashOverlay({super.key, required this.child});

  @override
  ConsumerState<CadenzaSplashOverlay> createState() => _CadenzaSplashOverlayState();
}

class _CadenzaSplashOverlayState extends ConsumerState<CadenzaSplashOverlay>
    with SingleTickerProviderStateMixin {
  static const double _minShowSecs = 1.75;
  static const double _maxWaitSecs = 3.80;
  static const double _fadeOutSecs = 0.52;

  late final AnimationController _ticker;
  final Stopwatch _sw = Stopwatch();
  double? _exitAtSecs;
  bool _done = false;
  double _smoothProgress = 0.20;

  @override
  void initState() {
    super.initState();
    _sw.start();
    _ticker = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 10),
    )..addListener(_onTick);
    _ticker.repeat();
  }

  void _onTick() {
    if (_done || !mounted) return;
    final elapsed = _sw.elapsedMilliseconds / 1000.0;
    final homeState = ref.read(homeFeedProvider);
    final feedReady = !homeState.isLoading;
    final target = feedReady ? 1.0 : (elapsed > 0.5 ? 0.76 : 0.45);
    _smoothProgress += (target - _smoothProgress) * 0.10;

    if (_exitAtSecs == null &&
        ((feedReady && elapsed >= _minShowSecs) || elapsed >= _maxWaitSecs)) {
      _exitAtSecs = elapsed;
      _smoothProgress = 1.0;
    }

    if (_exitAtSecs != null) {
      final exitT = ((elapsed - _exitAtSecs!) / _fadeOutSecs).clamp(0.0, 1.0);
      if (exitT >= 0.999) {
        _done = true;
        _ticker.stop();
        _sw.stop();
      }
    }
    setState(() {});
  }

  void _skip() {
    final elapsed = _sw.elapsedMilliseconds / 1000.0;
    if (elapsed > 0.72 && _exitAtSecs == null) {
      _exitAtSecs = elapsed;
      _smoothProgress = 1.0;
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _sw.stop();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return widget.child;

    final elapsed = _sw.elapsedMilliseconds / 1000.0;
    final exitT = _exitAtSecs == null
        ? 0.0
        : ((elapsed - _exitAtSecs!) / _fadeOutSecs).clamp(0.0, 1.0);
    final exitE = CadenzaCurves.fastOutSlowIn.transform(exitT);
    final masterAlpha = (1.0 - exitE).clamp(0.0, 1.0);
    final masterScale = 1.0 + 0.08 * exitE;

    final accent = ref.watch(themeSettingsProvider).accent;
    final homeReady = !ref.watch(homeFeedProvider).isLoading;

    final beamIn = CadenzaCurves.fastOutSlowIn.transform((elapsed / 0.58).clamp(0.0, 1.0));
    final barsIn = CadenzaCurves.fastOutSlowIn.transform(((elapsed - 0.14) / 0.72).clamp(0.0, 1.0));
    final badgeIn = CadenzaCurves.ios.transform(((elapsed - 0.12) / 0.62).clamp(0.0, 1.0));
    final sheenT = ((elapsed - 0.58) / 0.72).clamp(0.0, 1.0);
    final wordIn = CadenzaCurves.fastOutSlowIn.transform(((elapsed - 0.40) / 0.52).clamp(0.0, 1.0));
    final railIn = CadenzaCurves.fastOutSlowIn.transform(((elapsed - 0.62) / 0.45).clamp(0.0, 1.0));

    final statusText = (_exitAtSecs != null || homeReady)
        ? 'Ready'
        : (elapsed < 0.6 ? 'Starting audio engine...' : 'Preparing your feed...');

    return Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        IgnorePointer(
          ignoring: _exitAtSecs != null,
          child: GestureDetector(
            onTap: _skip,
            child: Opacity(
              opacity: masterAlpha,
              child: Transform.scale(
                scale: masterScale,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    RepaintBoundary(
                      child: CustomPaint(
                        painter: _SplashBackdropPainter(
                          accent: accent,
                          elapsed: elapsed,
                          beamIn: beamIn,
                          barsIn: barsIn,
                          badgeIn: badgeIn,
                          exitE: exitE,
                        ),
                      ),
                    ),
                    // Center Frosted Emblem + Wordmark + Loading Rail
                    Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Transform.scale(
                            scale: 0.86 + 0.14 * badgeIn,
                            child: Opacity(
                              opacity: badgeIn,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(26),
                                child: Container(
                                  width: 84,
                                  height: 84,
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topLeft,
                                      end: Alignment.bottomRight,
                                      colors: [
                                        Colors.white.withValues(alpha: 0.18),
                                        const Color(0xFF141824).withValues(alpha: 0.86),
                                      ],
                                    ),
                                    borderRadius: BorderRadius.circular(26),
                                    border: Border.all(
                                      color: Colors.white.withValues(alpha: 0.28),
                                      width: 1.15,
                                    ),
                                    boxShadow: [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.28 * badgeIn),
                                        blurRadius: 34,
                                        spreadRadius: 2,
                                      ),
                                    ],
                                  ),
                                  child: Stack(
                                    alignment: Alignment.center,
                                    children: [
                                      CadenzaMark(size: 46, arcColor: accent),
                                      if (sheenT > 0.0 && sheenT < 1.0)
                                        Transform.translate(
                                          offset: Offset((sheenT * 2.2 - 1.1) * 90, 0),
                                          child: Transform.rotate(
                                            angle: -0.45,
                                            child: Container(
                                              width: 24,
                                              height: 120,
                                              decoration: BoxDecoration(
                                                gradient: LinearGradient(
                                                  colors: [
                                                    Colors.transparent,
                                                    Colors.white.withValues(alpha: 0.34),
                                                    Colors.transparent,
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
                            ),
                          ),
                          const SizedBox(height: 20),
                          Opacity(
                            opacity: wordIn,
                            child: Transform.translate(
                              offset: Offset(0, 10 * (1.0 - wordIn)),
                              child: const Text(
                                'Cadenza',
                                style: TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.6,
                                  color: CadenzaColors.text,
                                  decoration: TextDecoration.none,
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 22),
                          Opacity(
                            opacity: railIn,
                            child: Column(
                              children: [
                                Container(
                                  width: 148,
                                  height: 3.5,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.12),
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                  alignment: Alignment.centerLeft,
                                  child: FractionallySizedBox(
                                    widthFactor: _smoothProgress.clamp(0.05, 1.0),
                                    child: Container(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          colors: [accent, Colors.white],
                                        ),
                                        borderRadius: BorderRadius.circular(2),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Text(
                                  statusText,
                                  style: const TextStyle(
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                    color: CadenzaColors.textSecondary,
                                    decoration: TextDecoration.none,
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
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _SplashBackdropPainter extends CustomPainter {
  final Color accent;
  final double elapsed;
  final double beamIn;
  final double barsIn;
  final double badgeIn;
  final double exitE;

  _SplashBackdropPainter({
    required this.accent,
    required this.elapsed,
    required this.beamIn,
    required this.barsIn,
    required this.badgeIn,
    required this.exitE,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final cx = size.width * 0.5;
    final cy = size.height * 0.44;

    // 1. Deep layered obsidian canvas
    canvas.drawRect(
      rect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Color(0xFF090C14), Color(0xFF05070B)],
        ).createShader(rect),
    );

    // 2. Wide elliptical soundstage aura
    final auraR = (size.width * 0.48).clamp(180.0, 380.0) * (0.65 + 0.35 * beamIn);
    canvas.drawCircle(
      Offset(cx, cy),
      auraR,
      Paint()
        ..shader = RadialGradient(
          colors: [accent.withValues(alpha: 0.24 * beamIn), Colors.transparent],
        ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: auraR)),
    );

    // 3. Razor-thin luminous horizon beam slicing outward from center
    final halfBeam = (size.width * 0.42) * beamIn * (1.0 + 0.35 * exitE);
    if (halfBeam > 2) {
      final beamRect = Rect.fromCenter(center: Offset(cx, cy), width: halfBeam * 2, height: 2.0);
      canvas.drawRect(
        beamRect,
        Paint()
          ..shader = LinearGradient(
            colors: [
              Colors.transparent,
              Color.lerp(accent, Colors.white, 0.55)!.withValues(alpha: 0.72 * beamIn),
              Colors.transparent,
            ],
          ).createShader(beamRect),
      );
    }

    // 4. Symmetrical kinetic acoustic light-bars
    if (barsIn > 0.01) {
      const barCount = 14;
      for (var i = 0; i < barCount; i++) {
        final dist = 62.0 + i * 11.5;
        if (cx - dist < 12) break;
        final falloff = (1.0 - (i / barCount)).clamp(0.12, 1.0);
        final wave = 0.45 + 0.55 * math.sin(elapsed * 3.8 - i * 0.48).abs();
        final h = (8.0 + 34.0 * falloff * wave) * barsIn;
        final paint = Paint()
          ..color = Color.lerp(accent, Colors.white, falloff * 0.45)!
              .withValues(alpha: 0.34 * falloff * barsIn);
        final rLeft = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx - dist, cy), width: 2.6, height: h),
          const Radius.circular(2),
        );
        final rRight = RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(cx + dist, cy), width: 2.6, height: h),
          const Radius.circular(2),
        );
        canvas.drawRRect(rLeft, paint);
        canvas.drawRRect(rRight, paint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SplashBackdropPainter old) =>
      old.elapsed != elapsed || old.accent != accent || old.exitE != exitE;
}
