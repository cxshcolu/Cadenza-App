import 'dart:math' as math;
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../theme/cadenza_theme.dart';

class WarpedBackdrop extends ConsumerStatefulWidget {
  final String imageUrl;
  final bool playing;
  final Color fallbackAccent;

  const WarpedBackdrop({
    super.key,
    required this.imageUrl,
    required this.playing,
    required this.fallbackAccent,
  });

  @override
  ConsumerState<WarpedBackdrop> createState() => _WarpedBackdropState();
}

class _WarpedBackdropState extends ConsumerState<WarpedBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flow;

  @override
  void initState() {
    super.initState();
    _flow = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 22),
    );
  }

  void _syncFlow(bool allowAnim) {
    final want = widget.playing && allowAnim;
    if (want && !_flow.isAnimating) {
      _flow.repeat();
    } else if (!want && _flow.isAnimating) {
      _flow.stop();
    }
  }

  @override
  void dispose() {
    _flow.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final animOn = ref.watch(themeSettingsProvider.select((t) => t.animatedBackdrop && t.performanceMode != 'performance'));
    final blurOn = ref.watch(themeSettingsProvider.select((t) => t.blurEnabled && t.performanceMode != 'performance'));
    _syncFlow(animOn);

    final Widget? artLayer = widget.imageUrl.isEmpty
        ? null
        : RepaintBoundary(
            child: blurOn
                ? ImageFiltered(
                    imageFilter: ImageFilter.blur(sigmaX: 18, sigmaY: 18),
                    child: CachedNetworkImage(
                      imageUrl: widget.imageUrl,
                      memCacheWidth: 72,
                      memCacheHeight: 72,
                      fit: BoxFit.cover,
                      color: Colors.black.withValues(alpha: 0.14),
                      colorBlendMode: BlendMode.darken,
                      errorWidget: (_, _, _) => _accentFallback(),
                    ),
                  )
                : CachedNetworkImage(
                    imageUrl: widget.imageUrl,
                    memCacheWidth: 48,
                    memCacheHeight: 48,
                    fit: BoxFit.cover,
                    color: Colors.black.withValues(alpha: 0.42),
                    colorBlendMode: BlendMode.darken,
                    errorWidget: (_, _, _) => _accentFallback(),
                  ),
          );

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: CadenzaColors.bg),
          if (artLayer != null)
            animOn
                ? AnimatedBuilder(
                    animation: _flow,
                    builder: (context, child) {
                      final t = _flow.value * math.pi * 2.0;
                      final dx = math.sin(t) * 16.0 + math.cos(t * 0.6) * 8.0;
                      final dy = math.cos(t * 0.7) * 16.0 + math.sin(t * 0.9) * 8.0;
                      final scale = 1.36 + math.sin(t * 0.5) * 0.04;
                      return Transform.translate(
                        offset: Offset(dx, dy),
                        child: Transform.scale(scale: scale, child: child),
                      );
                    },
                    child: artLayer,
                  )
                : Transform.scale(scale: 1.25, child: artLayer)
          else
            _accentFallback(),
          const DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Color(0x280D0F14),
                  Color(0x4A0D0F14),
                  Color(0xCC0D0F14),
                ],
                stops: [0.0, 0.55, 1.0],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _accentFallback() => DecoratedBox(
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0.0, -0.35),
            radius: 1.15,
            colors: [
              widget.fallbackAccent.withValues(alpha: 0.32),
              CadenzaColors.bg,
            ],
          ),
        ),
      );
}
