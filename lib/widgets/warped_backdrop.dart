import 'dart:math' as math;
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import '../theme/cadenza_theme.dart';

class WarpedBackdrop extends StatefulWidget {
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
  State<WarpedBackdrop> createState() => _WarpedBackdropState();
}

class _WarpedBackdropState extends State<WarpedBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _flow;

  @override
  void initState() {
    super.initState();
    _flow = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 22),
    );
    if (widget.playing) _flow.repeat();
  }

  @override
  void didUpdateWidget(covariant WarpedBackdrop old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_flow.isAnimating) {
      _flow.repeat();
    } else if (!widget.playing && _flow.isAnimating) {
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
    // Cached blurred child inside its own RepaintBoundary -> blurred ONCE per song, not 60x/sec!
    final Widget? blurredArt = widget.imageUrl.isEmpty
        ? null
        : RepaintBoundary(
            child: ImageFiltered(
              imageFilter: ImageFilter.blur(sigmaX: 28, sigmaY: 28),
              child: CachedNetworkImage(
                imageUrl: widget.imageUrl,
                memCacheWidth: 96,
                memCacheHeight: 96,
                fit: BoxFit.cover,
                color: Colors.black.withValues(alpha: 0.12),
                colorBlendMode: BlendMode.darken,
                errorWidget: (_, _, _) => _accentFallback(),
              ),
            ),
          );

    return RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          const ColoredBox(color: CadenzaColors.bg),
          if (blurredArt != null)
            AnimatedBuilder(
              animation: _flow,
              builder: (context, child) {
                final t = _flow.value * math.pi * 2.0;
                final dx = math.sin(t) * 18.0 + math.cos(t * 0.6) * 10.0;
                final dy = math.cos(t * 0.7) * 18.0 + math.sin(t * 0.9) * 10.0;
                final scale = 1.38 + math.sin(t * 0.5) * 0.05;
                return Transform.translate(
                  offset: Offset(dx, dy),
                  child: Transform.scale(scale: scale, child: child),
                );
              },
              child: blurredArt,
            )
          else
            _accentFallback(),
          // Vibrant album-art wash vignette matching Cadenza WARP_SHADE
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
