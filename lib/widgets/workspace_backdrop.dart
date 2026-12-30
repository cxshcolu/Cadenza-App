import 'dart:io';
import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:video_player/video_player.dart';
import '../theme/cadenza_theme.dart';

class WorkspaceBackdrop extends ConsumerStatefulWidget {
  const WorkspaceBackdrop({super.key});

  @override
  ConsumerState<WorkspaceBackdrop> createState() => _WorkspaceBackdropState();
}

class _WorkspaceBackdropState extends ConsumerState<WorkspaceBackdrop>
    with SingleTickerProviderStateMixin, WidgetsBindingObserver {
  late final AnimationController _ticker;
  bool _inBackground = false;
  VideoPlayerController? _videoCtrl;
  String? _loadedVideoPath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _ticker = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 24),
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _inBackground = state != AppLifecycleState.resumed;
    _syncAnimation(ref.read(themeSettingsProvider).ambientParticles);
    if (_videoCtrl != null && _videoCtrl!.value.isInitialized) {
      if (_inBackground) {
        _videoCtrl!.pause();
      } else {
        _videoCtrl!.play();
      }
    }
  }

  void _syncVideoWallpaper(String? path) {
    final isMp4 = path != null && path.toLowerCase().endsWith('.mp4') && File(path).existsSync();
    if (!isMp4) {
      if (_videoCtrl != null) {
        _videoCtrl!.dispose();
        _videoCtrl = null;
        _loadedVideoPath = null;
      }
      return;
    }
    if (_loadedVideoPath == path && _videoCtrl != null) return;
    _loadedVideoPath = path;
    _videoCtrl?.dispose();
    final ctrl = VideoPlayerController.file(
      File(path),
      videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
    );
    _videoCtrl = ctrl;
    ctrl.initialize().then((_) async {
      if (!mounted || _videoCtrl != ctrl) {
        await ctrl.dispose();
        return;
      }
      await ctrl.setVolume(0.0);
      await ctrl.setLooping(true);
      if (!_inBackground) await ctrl.play();
      if (mounted) setState(() {});
    }).catchError((_) {});
  }

  void _syncAnimation(String style) {
    final want = !_inBackground && style != 'off';
    if (want && !_ticker.isAnimating) {
      _ticker.repeat();
    } else if (!want && _ticker.isAnimating) {
      _ticker.stop();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _videoCtrl?.dispose();
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeSettingsProvider);
    _syncAnimation(theme.ambientParticles);
    _syncVideoWallpaper(theme.wallpaperPath);

    final hasFile = theme.wallpaperPath != null &&
        theme.wallpaperPath!.isNotEmpty &&
        File(theme.wallpaperPath!).existsSync();
    final isVideo = hasFile && theme.wallpaperPath!.toLowerCase().endsWith('.mp4');

    Widget buildWallpaperMedia() {
      if (isVideo) {
        final vc = _videoCtrl;
        if (vc != null && vc.value.isInitialized) {
          return FittedBox(
            fit: BoxFit.cover,
            clipBehavior: Clip.hardEdge,
            child: SizedBox(
              width: vc.value.size.width > 0 ? vc.value.size.width : 16,
              height: vc.value.size.height > 0 ? vc.value.size.height : 9,
              child: VideoPlayer(vc),
            ),
          );
        }
        return const ColoredBox(color: CadenzaColors.bg);
      }
      return Image.file(File(theme.wallpaperPath!), fit: BoxFit.cover);
    }

    final baseBg = theme.oledMode ? Colors.black : CadenzaColors.bg;

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          ColoredBox(color: baseBg),
          if (hasFile)
            Opacity(
              opacity: theme.wallpaperOpacity,
              child: (theme.wallpaperBlur > 0.5 && theme.blurEnabled && theme.performanceMode != 'performance')
                  ? ImageFiltered(
                      imageFilter: ImageFilter.blur(
                        sigmaX: theme.wallpaperBlur,
                        sigmaY: theme.wallpaperBlur,
                      ),
                      child: buildWallpaperMedia(),
                    )
                  : buildWallpaperMedia(),
            )
          else if (!theme.oledMode)
            // Rich default Studio Slate ambient mesh so Liquid Glass always has colorful depth to refract
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.55, -0.65),
                  radius: 1.35,
                  colors: [
                    const Color(0xFF3B358C).withValues(alpha: 0.42),
                    const Color(0xFF1B1F3A).withValues(alpha: 0.25),
                    CadenzaColors.bg,
                  ],
                ),
              ),
            ),
          if (!hasFile && !theme.oledMode)
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0.75, 0.35),
                  radius: 1.15,
                  colors: [
                    theme.accent.withValues(alpha: 0.16),
                    Colors.transparent,
                  ],
                ),
              ),
            ),

          // Ambient particles (Stardust / Embers / Aurora)
          if (theme.ambientParticles != 'off')
            IgnorePointer(
              child: AnimatedBuilder(
                animation: _ticker,
                builder: (_, _) => CustomPaint(
                  painter: _ParticlesPainter(
                    t: _ticker.value * 24.0,
                    style: theme.ambientParticles,
                    accent: theme.accent,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _ParticlesPainter extends CustomPainter {
  final double t;
  final String style;
  final Color accent;

  _ParticlesPainter({required this.t, required this.style, required this.accent});

  double _hash(double n) => ((math.sin(n) * 43758.5453).abs()) % 1.0;

  @override
  void paint(Canvas canvas, Size size) {
    if (style == 'aurora') {
      // Sweeping organic silk-like aurora curtains across the upper canvas
      for (var i = 0; i < 4; i++) {
        final f = i.toDouble();
        final phase = t * (0.14 + f * 0.03) + f * 1.7;
        final cx = size.width * (0.20 + 0.22 * i + 0.12 * math.sin(phase));
        final cy = size.height * (0.14 + 0.08 * i + 0.05 * math.cos(phase * 0.8));
        final rx = size.width * (0.48 + 0.10 * math.sin(phase * 0.6));
        final ry = size.height * (0.14 + 0.04 * math.cos(phase * 0.7));
        final col = switch (i % 3) {
          0 => accent,
          1 => CadenzaColors.cyan,
          _ => const Color(0xFFA78BFA),
        };
        canvas.save();
        canvas.translate(cx, cy);
        canvas.rotate(-0.22 + 0.14 * math.sin(phase * 0.5));
        canvas.scale(1.0, ry / rx);
        final r = rx;
        canvas.drawCircle(
          Offset.zero,
          r,
          Paint()
            ..shader = RadialGradient(
              colors: [
                col.withValues(alpha: 0.11),
                col.withValues(alpha: 0.04),
                col.withValues(alpha: 0.0),
              ],
              stops: const [0.0, 0.50, 1.0],
            ).createShader(Rect.fromCircle(center: Offset.zero, radius: r)),
        );
        canvas.restore();
      }
      return;
    }

    final count = style == 'embers' ? 22 : 28;
    for (var i = 0; i < count; i++) {
      final f = i.toDouble();
      final h1 = _hash(f * 12.9898 + 0.7);
      final h2 = _hash(f * 78.233 + 1.9);
      final h3 = _hash(f * 39.425 + 4.3);
      final h4 = _hash(f * 91.173 + 2.5);

      if (style == 'embers') {
        // Warm drifting micro-sparks with smooth soft-feathered radial glow & delicate motion trail
        final depth = 0.45 + h3 * 0.55;
        final speed = (10.0 + h3 * 22.0) * depth;
        final py = size.height - ((h2 * size.height + t * speed) % (size.height + 50)) + 25;
        final sway = math.sin(t * (0.65 + h4 * 0.9) + f * 2.3) * (14.0 + h1 * 18.0);
        final px = ((h1 * size.width + sway) % size.width + size.width) % size.width;
        final life = (py / size.height).clamp(0.0, 1.0);
        final fade = math.sin(life * math.pi).clamp(0.0, 1.0);
        final flicker = 0.70 + 0.30 * math.sin(t * (2.6 + h4 * 3.0) + f * 3.1);
        final alpha = fade * flicker;
        final col = i % 3 == 0 ? Color.lerp(accent, const Color(0xFFFFF1D6), 0.55)! : accent;
        final glowR = (5.0 + h3 * 7.0) * depth;
        final center = Offset(px, py);

        // Smooth feather radial glow (no hard ring edges!)
        canvas.drawCircle(
          center,
          glowR,
          Paint()
            ..shader = RadialGradient(
              colors: [
                col.withValues(alpha: 0.34 * alpha),
                col.withValues(alpha: 0.08 * alpha),
                col.withValues(alpha: 0.0),
              ],
              stops: const [0.0, 0.42, 1.0],
            ).createShader(Rect.fromCircle(center: center, radius: glowR)),
        );
        // Tiny warm spark streak
        final tailLen = (2.8 + h3 * 4.2) * depth;
        final dx = math.cos(t * (0.65 + h4 * 0.9) + f * 2.3) * 1.4;
        canvas.drawLine(
          center,
          Offset(px - dx, py + tailLen),
          Paint()
            ..color = Color.lerp(col, Colors.white, 0.45)!.withValues(alpha: 0.62 * alpha)
            ..strokeWidth = (1.1 + h3 * 0.8) * depth
            ..strokeCap = StrokeCap.round,
        );
      } else {
        // Stardust — crisp fine 4-point star glints with smooth atmospheric twinkle
        final px = ((h1 + t * (0.002 + h4 * 0.004)) % 1.0) * size.width;
        final py = ((h2 - t * (0.0015 + h3 * 0.0035)) % 1.0 + 1.0) % 1.0 * size.height;
        final twinkle = math.pow(0.5 + 0.5 * math.sin(t * (0.9 + h4 * 1.7) + f * 2.7), 2.0).toDouble();
        final alpha = 0.14 + 0.68 * twinkle;
        final col = i % 5 == 0 ? Color.lerp(accent, Colors.white, 0.55)! : Colors.white;
        final center = Offset(px, py);
        final arm = 1.6 + h3 * 3.0 * (0.5 + 0.5 * twinkle);

        if (h3 > 0.45) {
          // Delicate 4-point star glint
          final glintPaint = Paint()
            ..color = col.withValues(alpha: alpha * 0.72)
            ..strokeWidth = 0.85
            ..strokeCap = StrokeCap.round;
          canvas.drawLine(Offset(px - arm, py), Offset(px + arm, py), glintPaint);
          canvas.drawLine(Offset(px, py - arm), Offset(px, py + arm), glintPaint);
        }
        final haloR = arm * 2.2;
        canvas.drawCircle(
          center,
          haloR,
          Paint()
            ..shader = RadialGradient(
              colors: [
                col.withValues(alpha: 0.45 * alpha),
                col.withValues(alpha: 0.0),
              ],
            ).createShader(Rect.fromCircle(center: center, radius: haloR)),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ParticlesPainter old) =>
      old.t != t || old.style != style || old.accent != accent;
}
