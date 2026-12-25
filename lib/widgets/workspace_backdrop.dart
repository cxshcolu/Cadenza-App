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

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: CadenzaColors.bg),
          if (hasFile)
            Opacity(
              opacity: theme.wallpaperOpacity,
              child: theme.wallpaperBlur > 0.5
                  ? ImageFiltered(
                      imageFilter: ImageFilter.blur(
                        sigmaX: theme.wallpaperBlur,
                        sigmaY: theme.wallpaperBlur,
                      ),
                      child: buildWallpaperMedia(),
                    )
                  : buildWallpaperMedia(),
            )
          else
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
          if (!hasFile)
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
    final count = style == 'aurora' ? 10 : 18;
    for (var i = 0; i < count; i++) {
      final f = i.toDouble();
      final h1 = _hash(f * 12.9898 + 0.7);
      final h2 = _hash(f * 78.233 + 1.9);
      final h3 = _hash(f * 39.425 + 4.3);
      final h4 = _hash(f * 91.173 + 2.5);

      if (style == 'embers') {
        final speed = 14.0 + h3 * 18.0;
        final py = size.height - ((h2 * size.height + t * speed) % (size.height + 40)) + 20;
        final sway = math.sin(t * (0.9 + h4 * 1.2) + f * 2.1) * (12.0 + h1 * 16.0);
        final px = h1 * size.width + sway;
        final life = (py / size.height).clamp(0.0, 1.0);
        final fade = (life * (1.0 - life) * 4.0).clamp(0.0, 1.0);
        final r = 1.4 + h3 * 1.8;
        final col = i % 3 == 0 ? Color.lerp(accent, Colors.white, 0.4)! : accent;
        canvas.drawCircle(
          Offset(px, py),
          r * 4.5,
          Paint()
            ..color = col.withValues(alpha: 0.14 * fade)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
        );
        canvas.drawCircle(
          Offset(px, py),
          r,
          Paint()..color = col.withValues(alpha: 0.45 * fade),
        );
      } else if (style == 'aurora') {
        final px = ((h1 + t * (0.008 + h3 * 0.01)) % 1.0) * size.width;
        final py = h2 * size.height + math.sin(t * 0.4 + f) * 24.0;
        final r = 24.0 + h3 * 30.0;
        final col = switch (i % 3) {
          0 => accent,
          1 => CadenzaColors.cyan,
          _ => const Color(0xFFA78BFA),
        };
        canvas.drawCircle(
          Offset(px, py),
          r,
          Paint()
            ..color = col.withValues(alpha: 0.065)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 18),
        );
      } else {
        // stardust — soft tiny glowing bokeh stars
        final px = ((h1 + t * (0.004 + h4 * 0.006)) % 1.0) * size.width;
        final py = ((h2 - t * (0.003 + h3 * 0.005)) % 1.0 + 1.0) % 1.0 * size.height;
        final twinkle = 0.28 + 0.72 * math.sin(t * (1.1 + h4 * 1.8) + f * 1.9).abs();
        final r = 1.1 + h3 * 1.3;
        final col = i % 4 == 0 ? accent : Colors.white;
        canvas.drawCircle(
          Offset(px, py),
          r * 3.8,
          Paint()
            ..color = col.withValues(alpha: 0.12 * twinkle)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5),
        );
        canvas.drawCircle(
          Offset(px, py),
          r,
          Paint()..color = col.withValues(alpha: 0.42 * twinkle),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _ParticlesPainter old) =>
      old.t != t || old.style != style || old.accent != accent;
}
