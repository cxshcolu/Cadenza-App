import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../models/song.dart';
import '../providers/player_provider.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_icon.dart';
import 'cadenza_mark.dart';
import 'cadenza_motion.dart';
import 'glass_surface.dart';

class CadenzaNavPill extends ConsumerWidget {
  final int currentIndex;
  final ValueChanged<int> onSelect;

  const CadenzaNavPill({
    super.key,
    required this.currentIndex,
    required this.onSelect,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final useLiquid = ref.watch(themeSettingsProvider.select((t) => t.liquidGlass));
    final s = ref.watch(themeSettingsProvider.select((t) => t.liquidStrength)).clamp(0.2, 1.0);
    final rim = ref.watch(themeSettingsProvider.select((t) => t.liquidRim));
    final blurOn = ref.watch(themeSettingsProvider.select((t) => t.blurEnabled));

    if (!useLiquid) {
      const items = [
        (CadenzaIcons.home, CadenzaIcons.homeFilled, 'Home'),
        (CadenzaIcons.search, CadenzaIcons.searchFilled, 'Search'),
        (CadenzaIcons.library, CadenzaIcons.libraryFilled, 'Library'),
        (CadenzaIcons.chart, CadenzaIcons.chart, 'Stats'),
        (CadenzaIcons.cadenza, CadenzaIcons.cadenza, 'Settings'),
      ];
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.chromeSide),
        child: Container(
          height: CadenzaMetrics.navHeight,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            color: CadenzaColors.surfaceElevated,
            borderRadius: BorderRadius.circular(30),
            border: Border.all(color: Colors.white.withValues(alpha: 0.09), width: 0.9),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.35),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: List.generate(items.length, (i) {
              final active = currentIndex == i;
              final item = items[i];
              return Expanded(
                child: SpringTap(
                  pressedScale: 0.90,
                  onTap: () => onSelect(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: CadenzaCurves.ios,
                    margin: const EdgeInsets.symmetric(vertical: 5, horizontal: 2),
                    decoration: BoxDecoration(
                      color: active ? accent.withValues(alpha: 0.16) : Colors.transparent,
                      borderRadius: BorderRadius.circular(24),
                    ),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        CadenzaIcon(
                          active ? item.$2 : item.$1,
                          size: 21,
                          color: active ? accent : CadenzaColors.textSecondary,
                        ),
                        const SizedBox(height: 2),
                        Text(
                          item.$3,
                          maxLines: 1,
                          style: TextStyle(
                            fontSize: 10,
                            fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                            color: active ? accent : CadenzaColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            }),
          ),
        ),
      );
    }

    final platterSettings = LiquidGlassSettings(
      glassColor: const Color(0xFF0E121D).withValues(alpha: 0.16 + 0.08 * (1.0 - s)),
      thickness: 24.0 + 12.0 * s,
      blur: blurOn ? (4.0 + 4.0 * s) : 0.0,
      refractiveIndex: 1.36 + 0.14 * s,
      chromaticAberration: 0.020 + 0.025 * s,
      lightIntensity: rim ? 0.85 : 0.20,
      fresnelStrength: rim ? 1.15 : 0.25,
      rimLight: rim ? 0.45 : 0.0,
      saturation: 1.45,
      glowIntensity: 0.72,
      specularSharpness: GlassSpecularSharpness.sharp,
      lensModel: GlassLensModel.paraxial,
      bodyMode: GlassBodyMode.clear,
    );

    return GlassTabBar.bottom(
      selectedIndex: currentIndex.clamp(0, 4),
      onTabSelected: onSelect,
      barHeight: CadenzaMetrics.navHeight,
      horizontalPadding: CadenzaMetrics.chromeSide,
      verticalPadding: 0,
      barBorderRadius: 30,
      quality: blurOn ? GlassQuality.premium : GlassQuality.standard,
      settings: platterSettings,
      indicatorJelly: IndicatorJellyPhysics.native,
      indicatorLens: IndicatorLensOptics.native,
      magnification: 1.18,
      selectedIconColor: accent,
      unselectedIconColor: CadenzaColors.textSecondary,
      selectedLabelColor: accent,
      unselectedLabelColor: CadenzaColors.textSecondary,
      tabs: const [
        GlassTab(
          icon: CadenzaIcon(CadenzaIcons.home, size: 22),
          activeIcon: CadenzaIcon(CadenzaIcons.homeFilled, size: 22),
          label: 'Home',
        ),
        GlassTab(
          icon: CadenzaIcon(CadenzaIcons.search, size: 22),
          activeIcon: CadenzaIcon(CadenzaIcons.searchFilled, size: 22),
          label: 'Search',
        ),
        GlassTab(
          icon: CadenzaIcon(CadenzaIcons.library, size: 22),
          activeIcon: CadenzaIcon(CadenzaIcons.libraryFilled, size: 22),
          label: 'Library',
        ),
        GlassTab(
          icon: CadenzaIcon(CadenzaIcons.chart, size: 22),
          activeIcon: CadenzaIcon(CadenzaIcons.chart, size: 22),
          label: 'Stats',
        ),
        GlassTab(
          icon: CadenzaIcon(CadenzaIcons.cadenza, size: 22),
          activeIcon: CadenzaIcon(CadenzaIcons.cadenza, size: 22),
          label: 'Settings',
        ),
      ],
    );
  }
}

class CadenzaMiniPlayer extends ConsumerWidget {
  final GlobalKey? pillKey;
  final SongItem song;
  final bool playing;
  final bool liked;
  final VoidCallback onTap;
  final VoidCallback onToggleLike;
  final VoidCallback onPrev;
  final VoidCallback onTogglePlay;
  final VoidCallback onNext;

  const CadenzaMiniPlayer({
    super.key,
    this.pillKey,
    required this.song,
    required this.playing,
    required this.liked,
    required this.onTap,
    required this.onToggleLike,
    required this.onPrev,
    required this.onTogglePlay,
    required this.onNext,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.chromeSide),
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onHorizontalDragEnd: (details) {
          final v = details.primaryVelocity ?? 0;
          if (v < -280) {
            HapticFeedback.mediumImpact();
            onNext();
          } else if (v > 280) {
            HapticFeedback.mediumImpact();
            onPrev();
          }
        },
        child: SpringTap(
          pressedScale: 0.965,
          onTap: onTap,
          child: SizedBox(
            key: pillKey,
            height: CadenzaMetrics.miniHeight,
            child: GlassSurface(
              borderRadius: 20,
              forceBlur: true,
            child: Stack(
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(11),
                        child: SizedBox(
                          width: 40,
                          height: 40,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              song.thumbnail.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: song.thumbnail,
                                      memCacheWidth: 120,
                                      fit: BoxFit.cover,
                                      errorWidget: (_, _, _) => _artFallback(accent),
                                    )
                                  : _artFallback(accent),
                              if (playing)
                                Align(
                                  alignment: Alignment.bottomRight,
                                  child: Container(
                                    margin: const EdgeInsets.all(3),
                                    padding: const EdgeInsets.symmetric(horizontal: 3, vertical: 2),
                                    decoration: BoxDecoration(
                                      color: Colors.black.withValues(alpha: 0.58),
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: PlayingBarsIcon(playing: playing, size: 10, color: accent),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              song.title,
                              maxLines: 1,
                              overflow: TextOverflow.fade,
                              style: const TextStyle(color: Colors.white, fontSize: 13.5, fontWeight: FontWeight.w700),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              song.artist,
                              maxLines: 1,
                              overflow: TextOverflow.fade,
                              style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 12),
                            ),
                          ],
                        ),
                      ),
                      SpringTap(
                        pressedScale: 0.82,
                        onTap: onToggleLike,
                        child: Padding(
                          padding: const EdgeInsets.all(6),
                          child: AnimatedLikeIcon(liked: liked, accent: accent, size: 19),
                        ),
                      ),
                      SkipNudgeButton(
                        direction: -1.0,
                        onTap: onPrev,
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(Icons.fast_rewind_rounded, size: 20, color: Colors.white),
                        ),
                      ),
                      SpringTap(
                        pressedScale: 0.84,
                        onTap: onTogglePlay,
                        child: Padding(
                          padding: const EdgeInsets.all(5),
                          child: AnimatedPlayPauseIcon(playing: playing, size: 24),
                        ),
                      ),
                      SkipNudgeButton(
                        direction: 1.0,
                        onTap: onNext,
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(Icons.fast_forward_rounded, size: 20, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
                Positioned(
                  left: 14,
                  right: 14,
                  bottom: 2,
                  child: _MiniProgressBar(playing: playing),
                ),
              ],
            ),
          ),
        ),
      ),
      ),
    );
  }

  Widget _artFallback(Color accent) => Container(
        color: CadenzaColors.surfaceElevated,
        alignment: Alignment.center,
        child: CadenzaMark(size: 18, arcColor: accent),
      );
}

class _MiniProgressBar extends ConsumerStatefulWidget {
  final bool playing;
  const _MiniProgressBar({required this.playing});

  @override
  ConsumerState<_MiniProgressBar> createState() => _MiniProgressBarState();
}

class _MiniProgressBarState extends ConsumerState<_MiniProgressBar>
    with SingleTickerProviderStateMixin {
  late final AnimationController _wave;

  @override
  void initState() {
    super.initState();
    _wave = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    );
    if (widget.playing) _wave.repeat();
  }

  @override
  void didUpdateWidget(covariant _MiniProgressBar old) {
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

  @override
  Widget build(BuildContext context) {
    final progress = ref.watch(playerProvider.select((p) => p.progress)).clamp(0.0, 1.0);
    return RepaintBoundary(
      child: SizedBox(
        height: 6,
        width: double.infinity,
        child: AnimatedBuilder(
          animation: _wave,
          builder: (_, _) => CustomPaint(
            painter: _MiniWavyBarPainter(
              progress: progress,
              phase: _wave.value * math.pi * 2.0,
              playing: widget.playing,
            ),
          ),
        ),
      ),
    );
  }
}

class _MiniWavyBarPainter extends CustomPainter {
  final double progress;
  final double phase;
  final bool playing;

  _MiniWavyBarPainter({
    required this.progress,
    required this.phase,
    required this.playing,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height * 0.5;
    // Unplayed flat track
    canvas.drawLine(
      Offset(0, cy),
      Offset(size.width, cy),
      Paint()
        ..color = Colors.white.withValues(alpha: 0.14)
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );
    final fillW = size.width * progress;
    if (fillW <= 1.0) return;

    final path = Path();
    const steps = 48;
    final amp = playing ? 1.65 : 0.0;
    for (var i = 0; i <= steps; i++) {
      final t = i / steps;
      final x = fillW * t;
      final y = cy + (amp > 0 ? math.sin(x * 0.22 - phase) * amp : 0.0);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _MiniWavyBarPainter old) =>
      old.progress != progress || old.phase != phase || old.playing != playing;
}
