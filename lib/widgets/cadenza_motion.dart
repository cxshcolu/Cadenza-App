import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class CadenzaCurves {
  /// Apple / Cadenza push, sheet, playlist flight, and Full Player curve.
  static const Curve ios = Cubic(0.32, 0.72, 0.0, 1.0);

  /// Lyrics scale, opacity, and active-line highlight curve.
  static const Curve fastOutSlowIn = Cubic(0.4, 0.0, 0.2, 1.0);

  /// Smooth lyrics auto-scroll recentering curve.
  static const Curve recenter = Cubic(0.42, 0.0, 0.16, 1.0);
}

class SpringTap extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;
  final bool haptic;

  const SpringTap({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.94,
    this.haptic = true,
  });

  @override
  State<SpringTap> createState() => _SpringTapState();
}

class _SpringTapState extends State<SpringTap>
    with SingleTickerProviderStateMixin {
  late final AnimationController _bounce;
  bool _down = false;

  @override
  void initState() {
    super.initState();
    _bounce = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 280),
    );
  }

  @override
  void dispose() {
    _bounce.dispose();
    super.dispose();
  }

  void _setDown(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null
          ? null
          : (_) {
              _bounce.stop();
              _setDown(true);
            },
      onTapCancel: () => _setDown(false),
      onTapUp: (_) {
        _setDown(false);
        _bounce.forward(from: 0.0);
      },
      onTap: widget.onTap == null
          ? null
          : () {
              if (widget.haptic) HapticFeedback.selectionClick();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              if (widget.haptic) HapticFeedback.mediumImpact();
              widget.onLongPress!();
            },
      child: AnimatedBuilder(
        animation: _bounce,
        builder: (_, child) {
          // Exact Cadenza Desktop bounce: dip to pressedScale on press, then spring overshoot 1.0 -> 1.045 -> 1.0 on release!
          final overshoot = _bounce.isAnimating
              ? (1.0 + 0.045 * math.sin(_bounce.value * math.pi) * (1.0 - _bounce.value * 0.35))
              : 1.0;
          return AnimatedScale(
            scale: _down ? widget.pressedScale : overshoot,
            duration: Duration(milliseconds: _down ? 65 : 160),
            curve: _down ? Curves.easeOut : Curves.easeOutBack,
            child: child,
          );
        },
        child: widget.child,
      ),
    );
  }
}

class PlayingBarsIcon extends StatefulWidget {
  final bool playing;
  final Color color;
  final double size;

  const PlayingBarsIcon({
    super.key,
    required this.playing,
    this.color = Colors.white,
    this.size = 16,
  });

  @override
  State<PlayingBarsIcon> createState() => _PlayingBarsIconState();
}

class _PlayingBarsIconState extends State<PlayingBarsIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    );
    if (widget.playing) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant PlayingBarsIcon old) {
    super.didUpdateWidget(old);
    if (widget.playing && !_ctrl.isAnimating) {
      _ctrl.repeat();
    } else if (!widget.playing && _ctrl.isAnimating) {
      _ctrl.stop();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        width: widget.size,
        height: widget.size,
        child: AnimatedBuilder(
          animation: _ctrl,
          builder: (_, _) {
            final t = _ctrl.value * math.pi * 2.0;
            final h0 = widget.playing ? (0.35 + 0.65 * ((math.sin(t) + 1) * 0.5)) : 0.25;
            final h1 = widget.playing ? (0.35 + 0.65 * ((math.sin(t + 2.1) + 1) * 0.5)) : 0.25;
            final h2 = widget.playing ? (0.35 + 0.65 * ((math.sin(t + 4.2) + 1) * 0.5)) : 0.25;
            return Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                _bar(h0),
                _bar(h1),
                _bar(h2),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _bar(double frac) => Container(
        width: (widget.size * 0.22).clamp(2.2, 4.5),
        height: (widget.size * frac).clamp(3.0, widget.size),
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: BorderRadius.circular(2),
        ),
      );
}

/// Morphing Play <-> Pause animated icon with smooth Material vector interpolation.
class AnimatedPlayPauseIcon extends StatefulWidget {
  final bool playing;
  final double size;
  final Color color;

  const AnimatedPlayPauseIcon({
    super.key,
    required this.playing,
    this.size = 28,
    this.color = Colors.white,
  });

  @override
  State<AnimatedPlayPauseIcon> createState() => _AnimatedPlayPauseIconState();
}

class _AnimatedPlayPauseIconState extends State<AnimatedPlayPauseIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
      value: widget.playing ? 1.0 : 0.0,
    );
  }

  @override
  void didUpdateWidget(covariant AnimatedPlayPauseIcon old) {
    super.didUpdateWidget(old);
    if (widget.playing != old.playing) {
      if (widget.playing) {
        _ctrl.forward();
      } else {
        _ctrl.reverse();
      }
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedIcon(
      icon: AnimatedIcons.play_pause,
      progress: CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic),
      size: widget.size,
      color: widget.color,
    );
  }
}

class AnimatedLikeIcon extends StatefulWidget {
  final bool liked;
  final Color accent;
  final double size;

  const AnimatedLikeIcon({
    super.key,
    required this.liked,
    required this.accent,
    this.size = 20,
  });

  @override
  State<AnimatedLikeIcon> createState() => _AnimatedLikeIconState();
}

class _AnimatedLikeIconState extends State<AnimatedLikeIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pop;

  @override
  void initState() {
    super.initState();
    _pop = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
  }

  @override
  void didUpdateWidget(covariant AnimatedLikeIcon old) {
    super.didUpdateWidget(old);
    if (widget.liked != old.liked) {
      _pop.forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _pop,
      builder: (_, child) {
        final scale = 1.0 + 0.22 * math.sin(_pop.value * math.pi);
        return Transform.scale(scale: scale, child: child);
      },
      child: Icon(
        widget.liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
        size: widget.size,
        color: widget.liked ? widget.accent : Colors.white.withValues(alpha: 0.88),
      ),
    );
  }
}

/// Directional horizontal spring nudge for Previous / Next transport buttons.
class SkipNudgeButton extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final double direction; // -1.0 for prev, +1.0 for next

  const SkipNudgeButton({
    super.key,
    required this.child,
    this.onTap,
    required this.direction,
  });

  @override
  State<SkipNudgeButton> createState() => _SkipNudgeButtonState();
}

class _SkipNudgeButtonState extends State<SkipNudgeButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _nudge;

  @override
  void initState() {
    super.initState();
    _nudge = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 220),
    );
  }

  @override
  void dispose() {
    _nudge.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      pressedScale: 0.88,
      onTap: widget.onTap == null
          ? null
          : () {
              _nudge.forward(from: 0.0);
              widget.onTap!();
            },
      child: AnimatedBuilder(
        animation: _nudge,
        builder: (_, child) {
          final dx = math.sin(_nudge.value * math.pi) * 4.5 * widget.direction;
          return Transform.translate(offset: Offset(dx, 0), child: child);
        },
        child: widget.child,
      ),
    );
  }
}

/// Smooth iOS/Studio slide + fade page route used across Cadenza navigation.
Route<T> cadenzaPageRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    transitionDuration: const Duration(milliseconds: 280),
    reverseTransitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (_, _, _) => page,
    transitionsBuilder: (_, anim, secondaryAnim, child) {
      final curved = CurvedAnimation(parent: anim, curve: CadenzaCurves.ios);
      return FadeTransition(
        opacity: Tween<double>(begin: 0.0, end: 1.0).animate(curved),
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0.06, 0.0),
            end: Offset.zero,
          ).animate(curved),
          child: child,
        ),
      );
    },
  );
}

Route<T> cadenzaCollectionRoute<T>(Widget Function(Animation<double> routeAnim) builder) {
  return PageRouteBuilder<T>(
    opaque: false,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 420),
    reverseTransitionDuration: const Duration(milliseconds: 340),
    pageBuilder: (_, anim, _) => builder(anim),
  );
}

Route<T> cadenzaLiquidRevealRoute<T>(Widget page) {
  return PageRouteBuilder<T>(
    opaque: false,
    barrierColor: Colors.transparent,
    transitionDuration: const Duration(milliseconds: 460),
    reverseTransitionDuration: const Duration(milliseconds: 340),
    pageBuilder: (_, _, _) => page,
    transitionsBuilder: (_, anim, _, child) {
      final curved = CurvedAnimation(parent: anim, curve: CadenzaCurves.ios);
      return AnimatedBuilder(
        animation: curved,
        builder: (_, c) {
          final v = curved.value;
          if (v >= 0.995) return c!;
          return ClipPath(
            clipper: _LiquidFillClipper(progress: v),
            child: Opacity(
              opacity: (v * 1.4).clamp(0.0, 1.0),
              child: c,
            ),
          );
        },
        child: child,
      );
    },
  );
}

class _LiquidFillClipper extends CustomClipper<Path> {
  final double progress;
  _LiquidFillClipper({required this.progress});

  @override
  Path getClip(Size size) {
    final p = Path();
    final topY = size.height * (1.0 - progress);
    final bulge = math.sin(progress * math.pi) * 68.0;
    p.moveTo(0, size.height);
    p.lineTo(0, topY + bulge * 0.45);
    p.quadraticBezierTo(
      size.width * 0.5,
      (topY - bulge).clamp(-60.0, size.height),
      size.width,
      topY + bulge * 0.45,
    );
    p.lineTo(size.width, size.height);
    p.close();
    return p;
  }

  @override
  bool shouldReclip(covariant _LiquidFillClipper old) => old.progress != progress;
}
