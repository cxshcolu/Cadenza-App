import 'dart:math' as math;
import 'package:flutter/material.dart';

/// Smooth 3-bar animated live audio equalizer shown on the active track row and Now Playing pill.
class LiveEqualizerBars extends StatefulWidget {
  final bool playing;
  final Color color;
  final double size;

  const LiveEqualizerBars({
    super.key,
    required this.playing,
    required this.color,
    this.size = 14,
  });

  @override
  State<LiveEqualizerBars> createState() => _LiveEqualizerBarsState();
}

class _LiveEqualizerBarsState extends State<LiveEqualizerBars>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 950),
    );
    if (widget.playing) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant LiveEqualizerBars oldWidget) {
    super.didUpdateWidget(oldWidget);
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
    final barW = (widget.size * 0.20).clamp(2.0, 3.2);
    final gap = (widget.size * 0.14).clamp(1.5, 2.5);
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _ctrl,
        builder: (_, _) {
          final t = _ctrl.value * math.pi * 2;
          double h(double phase, double speed) {
            if (!widget.playing) return 0.28;
            return 0.26 + 0.72 * (0.5 + 0.5 * math.sin(t * speed + phase));
          }

          return Row(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _bar(barW, widget.size * h(0.0, 1.0)),
              SizedBox(width: gap),
              _bar(barW, widget.size * h(2.1, 1.3)),
              SizedBox(width: gap),
              _bar(barW, widget.size * h(4.0, 0.9)),
            ],
          );
        },
      ),
    );
  }

  Widget _bar(double w, double h) => Container(
        width: w,
        height: h.clamp(3.0, widget.size),
        decoration: BoxDecoration(
          color: widget.color,
          borderRadius: BorderRadius.circular(w),
        ),
      );
}

/// Low-contrast dark shimmer skeleton placeholder for Home, Search, Library, and Artist loading states.
class ShimmerSkeleton extends StatefulWidget {
  final double? width;
  final double height;
  final double borderRadius;

  const ShimmerSkeleton({
    super.key,
    this.width,
    required this.height,
    this.borderRadius = 12,
  });

  @override
  State<ShimmerSkeleton> createState() => _ShimmerSkeletonState();
}

class _ShimmerSkeletonState extends State<ShimmerSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1350),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, _) {
        final v = _ctrl.value * 2.0 - 0.5;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            gradient: LinearGradient(
              begin: Alignment(v - 0.8, -0.2),
              end: Alignment(v + 0.8, 0.2),
              colors: [
                Colors.white.withValues(alpha: 0.045),
                Colors.white.withValues(alpha: 0.115),
                Colors.white.withValues(alpha: 0.045),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Spring-animated sliding glass segmented tab bar (for Library & Search filters).
class SlidingSegmentedBar extends StatelessWidget {
  final List<String> labels;
  final int selectedIndex;
  final ValueChanged<int> onChanged;
  final Color accent;
  final double height;

  const SlidingSegmentedBar({
    super.key,
    required this.labels,
    required this.selectedIndex,
    required this.onChanged,
    required this.accent,
    this.height = 40,
  });

  @override
  Widget build(BuildContext context) {
    if (labels.isEmpty) return const SizedBox.shrink();
    final safeIdx = selectedIndex.clamp(0, labels.length - 1);
    return Container(
      height: height,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: LayoutBuilder(
        builder: (_, constraints) {
          final segW = constraints.maxWidth / labels.length;
          return Stack(
            children: [
              AnimatedPositioned(
                duration: const Duration(milliseconds: 280),
                curve: Curves.easeOutCubic,
                left: segW * safeIdx,
                top: 0,
                bottom: 0,
                width: segW,
                child: Container(
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.22),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: accent.withValues(alpha: 0.50)),
                    boxShadow: [
                      BoxShadow(
                        color: accent.withValues(alpha: 0.18),
                        blurRadius: 12,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                ),
              ),
              Row(
                children: [
                  for (var i = 0; i < labels.length; i++)
                    Expanded(
                      child: GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onTap: () => onChanged(i),
                        child: Center(
                          child: AnimatedDefaultTextStyle(
                            duration: const Duration(milliseconds: 200),
                            style: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 12.5,
                              fontWeight: i == safeIdx ? FontWeight.w800 : FontWeight.w600,
                              color: i == safeIdx
                                  ? Colors.white
                                  : Colors.white.withValues(alpha: 0.58),
                            ),
                            child: Text(
                              labels[i],
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.fade,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Cover-tinted ambient drop shadow wrapper that subtly expands when playing and settles when paused.
class CoverAmbientShadow extends StatelessWidget {
  final Widget child;
  final Color tint;
  final bool playing;
  final double borderRadius;

  const CoverAmbientShadow({
    super.key,
    required this.child,
    required this.tint,
    required this.playing,
    this.borderRadius = 24,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: playing ? 1.0 : 0.945,
      duration: const Duration(milliseconds: 420),
      curve: Curves.easeOutCubic,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 480),
        curve: Curves.easeOutCubic,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(borderRadius),
          boxShadow: [
            BoxShadow(
              color: tint.withValues(alpha: playing ? 0.42 : 0.18),
              blurRadius: playing ? 44 : 20,
              spreadRadius: playing ? 2 : -4,
              offset: Offset(0, playing ? 18 : 10),
            ),
            BoxShadow(
              color: Colors.black.withValues(alpha: playing ? 0.55 : 0.35),
              blurRadius: playing ? 28 : 14,
              offset: const Offset(0, 12),
            ),
          ],
        ),
        child: child,
      ),
    );
  }
}

/// Subtle muted ambient glow bleeding from the currently playing track at the top of the workspace.
class AmbientTrackBleed extends StatelessWidget {
  final Color color;
  final double height;

  const AmbientTrackBleed({
    super.key,
    required this.color,
    this.height = 240,
  });

  @override
  Widget build(BuildContext context) {
    final hsl = HSLColor.fromColor(color);
    final muted = hsl
        .withSaturation((hsl.saturation * 0.65).clamp(0.18, 0.55))
        .withLightness(0.32)
        .toColor();
    return IgnorePointer(
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 650),
        curve: Curves.easeOutCubic,
        height: height,
        decoration: BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0.0, -1.15),
            radius: 1.35,
            colors: [
              muted.withValues(alpha: 0.36),
              muted.withValues(alpha: 0.10),
              Colors.transparent,
            ],
            stops: const [0.0, 0.52, 1.0],
          ),
        ),
      ),
    );
  }
}

/// Breathing 3-dot instrumental interlude indicator shown during >5s vocal gaps in synced lyrics.
class BreathingInterludeDots extends StatefulWidget {
  final double progress; // 0.0 -> 1.0 across the instrumental break
  final Color color;

  const BreathingInterludeDots({
    super.key,
    required this.progress,
    required this.color,
  });

  @override
  State<BreathingInterludeDots> createState() => _BreathingInterludeDotsState();
}

class _BreathingInterludeDotsState extends State<BreathingInterludeDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _pulse;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.progress.clamp(0.0, 1.0);
    return AnimatedBuilder(
      animation: _pulse,
      builder: (_, _) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            final segStart = i / 3.0;
            final segEnd = (i + 1) / 3.0;
            final fill = ((p - segStart) / (segEnd - segStart)).clamp(0.0, 1.0);
            final breathe = 0.85 + 0.22 * math.sin((_pulse.value + i * 0.25) * math.pi);
            final alpha = (0.24 + 0.72 * fill).clamp(0.24, 0.96);
            return Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Transform.scale(
                scale: 0.85 + 0.25 * fill * breathe,
                child: Container(
                  width: 9,
                  height: 9,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: widget.color.withValues(alpha: alpha),
                    boxShadow: fill > 0.2
                        ? [
                            BoxShadow(
                              color: widget.color.withValues(alpha: 0.40 * fill),
                              blurRadius: 8,
                            ),
                          ]
                        : null,
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}
