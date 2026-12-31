import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_mark.dart';

/// Zero-ellipsis single-line text that scales down gracefully to fit any width.
/// Never shows "..." and never splits a single word onto two lines.
class FitText extends StatelessWidget {
  final String text;
  final TextStyle style;
  final Alignment alignment;
  final TextAlign textAlign;

  const FitText(
    this.text, {
    super.key,
    required this.style,
    this.alignment = Alignment.centerLeft,
    this.textAlign = TextAlign.left,
  });

  @override
  Widget build(BuildContext context) {
    return FittedBox(
      fit: BoxFit.scaleDown,
      alignment: alignment,
      child: Text(
        text,
        maxLines: 1,
        softWrap: false,
        textAlign: textAlign,
        style: style,
      ),
    );
  }
}

/// After Effects / motion-graphics masked slide-up reveal.
/// Clips text cleanly at its baseline so elements emerge seamlessly out of thin air.
class MaskedRise extends StatelessWidget {
  final Animation<double> anim;
  final double start;
  final double end;
  final double distance;
  final Widget child;

  const MaskedRise({
    super.key,
    required this.anim,
    this.start = 0.0,
    this.end = 0.36,
    this.distance = 32.0,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return ClipRect(
      child: AnimatedBuilder(
        animation: anim,
        builder: (_, c) {
          final raw = ((anim.value - start) / (end - start).clamp(0.05, 1.0)).clamp(0.0, 1.0);
          final t = Curves.easeOutCubic.transform(raw);
          return Opacity(
            opacity: t,
            child: Transform.translate(
              offset: Offset(0, (1.0 - t) * distance),
              child: c,
            ),
          );
        },
        child: child,
      ),
    );
  }
}

/// Smoothly rolling numeric display with tabular figures and zero-ellipsis scaling.
class KineticRollingCounter extends StatelessWidget {
  final int value;
  final Animation<double> animation;
  final TextStyle style;
  final String suffix;
  final double startInterval;
  final double endInterval;
  final Alignment alignment;

  const KineticRollingCounter({
    super.key,
    required this.value,
    required this.animation,
    required this.style,
    this.suffix = '',
    this.startInterval = 0.04,
    this.endInterval = 0.50,
    this.alignment = Alignment.centerLeft,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: animation,
      builder: (_, _) {
        final rawT = ((animation.value - startInterval) / (endInterval - startInterval))
            .clamp(0.0, 1.0);
        final curved = Curves.easeOutExpo.transform(rawT);
        final current = (value * curved).round();
        return FitText(
          '$current$suffix',
          alignment: alignment,
          style: style.copyWith(
            fontFeatures: const [ui.FontFeature.tabularFigures()],
          ),
        );
      },
    );
  }
}

/// Safe user avatar for Wrapped header & savable collector cards.
class WrappedAvatar extends StatelessWidget {
  final String? localPath;
  final String? networkUrl;
  final String fallbackLetter;
  final double size;
  final Color accent;
  final Color fg;

  const WrappedAvatar({
    super.key,
    this.localPath,
    this.networkUrl,
    required this.fallbackLetter,
    this.size = 28,
    required this.accent,
    required this.fg,
  });

  Widget _monogram() {
    final letter = fallbackLetter.trim().isNotEmpty
        ? fallbackLetter.trim().substring(0, 1).toUpperCase()
        : 'C';
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: accent.withValues(alpha: 0.24),
      ),
      child: Text(
        letter,
        style: TextStyle(
          fontFamily: 'Outfit',
          fontSize: size * 0.50,
          fontWeight: FontWeight.w800,
          color: fg,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    Widget child = _monogram();
    if (localPath != null && localPath!.isNotEmpty) {
      final f = File(localPath!);
      if (f.existsSync()) {
        child = Image.file(
          f,
          width: size,
          height: size,
          fit: BoxFit.cover,
          errorBuilder: (_, _, _) => _monogram(),
        );
      }
    } else if (networkUrl != null && networkUrl!.isNotEmpty) {
      child = Image.network(
        networkUrl!,
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) => _monogram(),
      );
    }

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(color: fg.withValues(alpha: 0.28), width: 1.0),
      ),
      clipBehavior: Clip.antiAlias,
      child: child,
    );
  }
}

/// Safe album/artist artwork tile with graceful CadenzaMark fallback.
class WrappedCoverTile extends StatelessWidget {
  final String url;
  final double size;
  final double radius;
  final bool circular;
  final Color accent;
  final BoxBorder? border;
  final List<BoxShadow>? shadows;

  const WrappedCoverTile({
    super.key,
    required this.url,
    required this.size,
    this.radius = 16,
    this.circular = false,
    this.accent = CadenzaColors.defaultAccent,
    this.border,
    this.shadows,
  });

  Widget _fallback() {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            Color.alphaBlend(accent.withValues(alpha: 0.30), const Color(0xFF1A1C24)),
            const Color(0xFF0E1016),
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      alignment: Alignment.center,
      child: CadenzaMark(size: size * 0.36, arcColor: accent, barsColor: Colors.white),
    );
  }

  @override
  Widget build(BuildContext context) {
    final img = url.isNotEmpty
        ? Image.network(
            url,
            width: size,
            height: size,
            fit: BoxFit.cover,
            errorBuilder: (_, _, _) => _fallback(),
            loadingBuilder: (_, child, progress) => progress == null ? child : _fallback(),
          )
        : _fallback();

    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: circular ? BoxShape.circle : BoxShape.rectangle,
        borderRadius: circular ? null : BorderRadius.circular(radius),
        border: border,
        boxShadow: shadows,
      ),
      clipBehavior: Clip.antiAlias,
      child: img,
    );
  }
}

/// Continuous, living motion-graphics backdrop with smoothly orbiting color orbs
/// and crossfading album-art glow — never cuts, never flashes, never dips to black.
class CadenzaStudioBackdrop extends StatelessWidget {
  final String? coverUrl;
  final Animation<double> ambient;
  final Color accent;
  final Color secondaryAccent;

  const CadenzaStudioBackdrop({
    super.key,
    required this.coverUrl,
    required this.ambient,
    required this.accent,
    required this.secondaryAccent,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: TweenAnimationBuilder<Color?>(
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeInOutCubic,
        tween: ColorTween(end: accent),
        builder: (_, lerpedAccent, _) {
          final a = lerpedAccent ?? accent;
          return TweenAnimationBuilder<Color?>(
            duration: const Duration(milliseconds: 700),
            curve: Curves.easeInOutCubic,
            tween: ColorTween(end: secondaryAccent),
            builder: (_, lerpedSec, _) {
              final b = lerpedSec ?? secondaryAccent;
              return Stack(
                fit: StackFit.expand,
                children: [
                  const ColoredBox(color: Color(0xFF08090D)),
                  if (coverUrl != null && coverUrl!.isNotEmpty)
                    AnimatedBuilder(
                      animation: ambient,
                      builder: (_, child) {
                        final angle = ambient.value * math.pi * 2.0;
                        return Transform.translate(
                          offset: Offset(math.sin(angle) * 18, math.cos(angle) * 12),
                          child: Transform.scale(scale: 1.28, child: child),
                        );
                      },
                      child: ImageFiltered(
                        imageFilter: ui.ImageFilter.blur(sigmaX: 52, sigmaY: 52),
                        child: Opacity(
                          opacity: 0.36,
                          child: Image.network(
                            coverUrl!,
                            fit: BoxFit.cover,
                            errorBuilder: (_, _, _) => const SizedBox.shrink(),
                          ),
                        ),
                      ),
                    ),
                  // Dual orbiting kinetic aurora glows
                  AnimatedBuilder(
                    animation: ambient,
                    builder: (_, _) {
                      final p = ambient.value * math.pi * 2.0;
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(math.sin(p) * 0.45, -0.42 + math.cos(p) * 0.18),
                                radius: 1.15,
                                colors: [
                                  a.withValues(alpha: 0.34),
                                  a.withValues(alpha: 0.08),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                          DecoratedBox(
                            decoration: BoxDecoration(
                              gradient: RadialGradient(
                                center: Alignment(-math.cos(p) * 0.48, 0.52 + math.sin(p) * 0.16),
                                radius: 1.05,
                                colors: [
                                  b.withValues(alpha: 0.24),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                  // Subtle vignette for razor-sharp foreground typography
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          const Color(0xFF08090D).withValues(alpha: 0.54),
                          const Color(0xFF08090D).withValues(alpha: 0.18),
                          const Color(0xFF08090D).withValues(alpha: 0.78),
                        ],
                        stops: const [0.0, 0.45, 1.0],
                      ),
                    ),
                  ),
                ],
              );
            },
          );
        },
      ),
    );
  }
}

/// Tactile album sleeve with a grooved vinyl disc sliding halfway out and spinning,
/// plus subtle breathing parallax tilt & float driven by [ambient].
class VinylSleeveReveal extends StatelessWidget {
  final String coverUrl;
  final double sleeveSize;
  final Animation<double> ambient;
  final Animation<double> slideAnim;
  final Color accent;
  final double peekFraction;
  final bool enableParallax;

  const VinylSleeveReveal({
    super.key,
    required this.coverUrl,
    required this.sleeveSize,
    required this.ambient,
    required this.slideAnim,
    required this.accent,
    this.peekFraction = 0.42,
    this.enableParallax = true,
  });

  @override
  Widget build(BuildContext context) {
    final discSize = sleeveSize * 0.92;
    final maxPeek = sleeveSize * peekFraction;

    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([ambient, slideAnim]),
        builder: (_, _) {
          final enter = Curves.easeOutCubic.transform((slideAnim.value / 0.36).clamp(0.0, 1.0));
          final discOut = Curves.easeOutBack
              .transform(((slideAnim.value - 0.10) / 0.46).clamp(0.0, 1.0))
              .clamp(0.0, 1.05);
          final spinAngle = ambient.value * math.pi * 2.0 * 1.6;
          final breathPhase = ambient.value * math.pi * 2.0 * 2.0;
          final floatY = enableParallax ? math.sin(breathPhase) * (sleeveSize * 0.022) : 0.0;
          final discParallaxX = enableParallax ? math.cos(breathPhase) * (sleeveSize * 0.014) : 0.0;
          final discParallaxY = enableParallax ? -floatY * 0.45 : 0.0;
          final sleeveMatrix = Matrix4.identity();
          if (enableParallax) {
            sleeveMatrix
              ..setEntry(3, 2, 0.0012)
              ..rotateY(math.cos(breathPhase) * 0.055)
              ..rotateX(math.sin(breathPhase) * 0.035)
              ..rotateZ(math.sin(breathPhase * 0.5) * 0.014);
          }

          return SizedBox(
            width: sleeveSize + maxPeek,
            height: sleeveSize,
            child: Stack(
              clipBehavior: Clip.none,
              alignment: Alignment.centerLeft,
              children: [
                Positioned(
                  left: (sleeveSize - discSize) * 0.5 + maxPeek * discOut + discParallaxX,
                  child: Transform.translate(
                    offset: Offset(0, discParallaxY),
                    child: Transform.rotate(
                      angle: spinAngle,
                      child: Container(
                        width: discSize,
                        height: discSize,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.55),
                              blurRadius: 24,
                              offset: const Offset(4, 10),
                            ),
                          ],
                        ),
                        child: CustomPaint(
                          painter: _VinylDiscPainter(accent: accent),
                          child: Center(
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                WrappedCoverTile(
                                  url: coverUrl,
                                  size: discSize * 0.36,
                                  circular: true,
                                  accent: accent,
                                  border: Border.all(color: accent.withValues(alpha: 0.55), width: 1.5),
                                ),
                                Container(
                                  width: discSize * 0.065,
                                  height: discSize * 0.065,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF0A0B0F),
                                    shape: BoxShape.circle,
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.28), width: 1),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                Transform.translate(
                  offset: Offset(0, floatY),
                  child: Transform(
                    alignment: Alignment.center,
                    transform: sleeveMatrix,
                    child: Transform.scale(
                      scale: 0.90 + 0.10 * enter,
                      child: Opacity(
                        opacity: enter,
                        child: Container(
                          width: sleeveSize,
                          height: sleeveSize,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.62),
                                blurRadius: 32,
                                offset: Offset(6 - discParallaxX * 0.6, 16 + floatY * 0.4),
                              ),
                              BoxShadow(
                                color: accent.withValues(alpha: 0.24),
                                blurRadius: 38,
                                offset: const Offset(-4, 8),
                              ),
                            ],
                          ),
                          child: WrappedCoverTile(
                            url: coverUrl,
                            size: sleeveSize,
                            radius: 14,
                            accent: accent,
                            border: Border.all(color: Colors.white.withValues(alpha: 0.18), width: 0.9),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

/// Concentric soft glowing sound-reactive pulse rings expanding rhythmically
/// behind focal artwork (Mystery Vinyl & #1 Track Sleeve).
class SonicPulseRings extends StatelessWidget {
  final double size;
  final Animation<double> ambient;
  final Color color;
  final int ringCount;
  final double intensity;

  const SonicPulseRings({
    super.key,
    required this.size,
    required this.ambient,
    required this.color,
    this.ringCount = 3,
    this.intensity = 1.0,
  });

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: RepaintBoundary(
        child: SizedBox(
          width: size,
          height: size,
          child: AnimatedBuilder(
            animation: ambient,
            builder: (_, _) => CustomPaint(
              painter: _SonicPulseRingsPainter(
                progress: ambient.value,
                color: color,
                ringCount: ringCount,
                intensity: intensity,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SonicPulseRingsPainter extends CustomPainter {
  final double progress;
  final Color color;
  final int ringCount;
  final double intensity;

  const _SonicPulseRingsPainter({
    required this.progress,
    required this.color,
    required this.ringCount,
    required this.intensity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final maxR = math.min(size.width, size.height) * 0.5;
    final minR = maxR * 0.36;
    const cyclesPerLoop = 5.0;

    // Soft rhythmic core bloom
    final beat = 0.5 + 0.5 * math.sin(progress * math.pi * 2.0 * cyclesPerLoop);
    final bloomR = maxR * (0.56 + 0.12 * beat);
    canvas.drawCircle(
      center,
      bloomR,
      Paint()
        ..shader = ui.Gradient.radial(
          center,
          bloomR,
          [
            color.withValues(alpha: (0.20 * intensity * (0.75 + 0.25 * beat)).clamp(0.0, 1.0)),
            color.withValues(alpha: (0.05 * intensity).clamp(0.0, 1.0)),
            Colors.transparent,
          ],
          const [0.0, 0.58, 1.0],
        ),
    );

    final glowPaint = Paint()..style = PaintingStyle.stroke;
    final corePaint = Paint()..style = PaintingStyle.stroke;

    for (var i = 0; i < ringCount; i++) {
      final raw = (progress * cyclesPerLoop + i / ringCount) % 1.0;
      final eased = Curves.easeOutQuad.transform(raw);
      final radius = minR + (maxR - minR) * eased;
      // Fade in smoothly at birth, dissolve cleanly at outer edge
      final fadeIn = (raw / 0.18).clamp(0.0, 1.0);
      final fadeOut = (1.0 - eased).clamp(0.0, 1.0);
      final alpha = (fadeIn * fadeOut * fadeOut * 0.52 * intensity).clamp(0.0, 1.0);
      if (alpha <= 0.005) continue;

      glowPaint
        ..color = color.withValues(alpha: alpha * 0.45)
        ..strokeWidth = 6.0 - 2.5 * eased;
      canvas.drawCircle(center, radius, glowPaint);

      corePaint
        ..color = color.withValues(alpha: alpha)
        ..strokeWidth = 1.6 - 0.6 * eased;
      canvas.drawCircle(center, radius, corePaint);
    }
  }

  @override
  bool shouldRepaint(covariant _SonicPulseRingsPainter old) =>
      old.progress != progress ||
      old.color != color ||
      old.ringCount != ringCount ||
      old.intensity != intensity;
}

/// Living mystery vinyl teaser for the Build-Up slide (spoiler-free).
class MysteryCoverTeaser extends StatelessWidget {
  final String coverUrl;
  final double size;
  final Animation<double> ambient;
  final Animation<double> slideAnim;
  final Color accent;

  const MysteryCoverTeaser({
    super.key,
    required this.coverUrl,
    required this.size,
    required this.ambient,
    required this.slideAnim,
    required this.accent,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: Listenable.merge([ambient, slideAnim]),
        builder: (_, _) {
        final t = Curves.easeOutCubic.transform((slideAnim.value / 0.50).clamp(0.0, 1.0));
        final pulse = 0.88 + 0.12 * math.sin(ambient.value * math.pi * 2.0 * 3.0);
        final spinAngle = ambient.value * math.pi * 2.0 * 2.4;
        final blurSigma = (18.0 - 5.0 * t).clamp(12.0, 18.0);

        return SizedBox(
          width: size,
          height: size,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Container(
                width: size * (0.94 + 0.08 * pulse),
                height: size * (0.94 + 0.08 * pulse),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  gradient: RadialGradient(
                    colors: [
                      accent.withValues(alpha: 0.36 * pulse),
                      accent.withValues(alpha: 0.08),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
              Transform.scale(
                scale: 0.84 + 0.16 * t,
                child: Transform.rotate(
                  angle: spinAngle,
                  child: Container(
                    width: size * 0.88,
                    height: size * 0.88,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.65),
                          blurRadius: 32,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: CustomPaint(
                      painter: _VinylDiscPainter(accent: accent),
                      child: Center(
                        child: ClipOval(
                          child: SizedBox(
                            width: size * 0.38,
                            height: size * 0.38,
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                if (coverUrl.isNotEmpty)
                                  ImageFiltered(
                                    imageFilter: ui.ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
                                    child: Image.network(
                                      coverUrl,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, _, _) => Container(color: accent.withValues(alpha: 0.3)),
                                    ),
                                  )
                                else
                                  Container(color: accent.withValues(alpha: 0.3)),
                                ColoredBox(color: Colors.black.withValues(alpha: 0.25)),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: const Color(0xFF0A0B0F).withValues(alpha: 0.85),
                  border: Border.all(color: accent.withValues(alpha: 0.78), width: 1.5),
                ),
                alignment: Alignment.center,
                child: Text(
                  '#1',
                  style: TextStyle(
                    fontFamily: 'Outfit',
                    fontSize: 17,
                    fontWeight: FontWeight.w900,
                    color: accent,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    ),
    );
  }
}

class _VinylDiscPainter extends CustomPainter {
  final Color accent;
  const _VinylDiscPainter({required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;

    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = ui.Gradient.radial(
          c,
          r,
          [const Color(0xFF1A1C22), const Color(0xFF0C0D11), const Color(0xFF14161C)],
          [0.0, 0.72, 1.0],
        ),
    );
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = ui.Gradient.sweep(
          c,
          [
            Colors.transparent,
            Colors.white.withValues(alpha: 0.08),
            Colors.transparent,
            Colors.white.withValues(alpha: 0.06),
            Colors.transparent,
          ],
          const [0.0, 0.18, 0.45, 0.68, 1.0],
        ),
    );
    final groovePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 0.6;
    for (var frac = 0.44; frac <= 0.94; frac += 0.045) {
      groovePaint.color = Colors.white.withValues(alpha: frac > 0.88 ? 0.10 : 0.05);
      canvas.drawCircle(c, r * frac, groovePaint);
    }
    canvas.drawCircle(
      c,
      r - 0.6,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2
        ..color = Colors.white.withValues(alpha: 0.15),
    );
  }

  @override
  bool shouldRepaint(covariant _VinylDiscPainter old) => old.accent != accent;
}

/// Multi-segment animated proportional genre spectrum bar (mathematically overflow-proof).
class GenreSpectrumBar extends StatelessWidget {
  final List<(String, int, Color)> genres;
  final Animation<double> slideAnim;
  final double height;

  const GenreSpectrumBar({
    super.key,
    required this.genres,
    required this.slideAnim,
    this.height = 14,
  });

  @override
  Widget build(BuildContext context) {
    if (genres.isEmpty) return const SizedBox.shrink();

    return AnimatedBuilder(
      animation: slideAnim,
      builder: (_, _) {
        final t = Curves.easeOutCubic.transform((slideAnim.value / 0.50).clamp(0.0, 1.0));
        return ClipRRect(
          borderRadius: BorderRadius.circular(999),
          child: SizedBox(
            height: height,
            width: double.infinity,
            child: Align(
              alignment: Alignment.centerLeft,
              child: FractionallySizedBox(
                widthFactor: t.clamp(0.001, 1.0),
                child: Row(
                  children: [
                    for (var i = 0; i < genres.length; i++) ...[
                      Expanded(
                        flex: math.max(1, genres[i].$2),
                        child: Container(
                          height: height,
                          decoration: BoxDecoration(
                            color: genres[i].$3,
                            borderRadius: BorderRadius.horizontal(
                              left: i == 0 ? const Radius.circular(999) : Radius.zero,
                              right: i + 1 == genres.length ? const Radius.circular(999) : Radius.zero,
                            ),
                          ),
                        ),
                      ),
                      if (i + 1 < genres.length) const SizedBox(width: 2),
                    ],
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// 24-hour radial listening clock.
class ListeningClockDial extends StatelessWidget {
  final int peakHour;
  final double size;
  final Animation<double> slideAnim;
  final Animation<double> ambient;
  final Color accent;
  final String centerLabel;
  final String centerSub;

  const ListeningClockDial({
    super.key,
    required this.peakHour,
    required this.size,
    required this.slideAnim,
    required this.ambient,
    required this.accent,
    required this.centerLabel,
    required this.centerSub,
  });

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: AnimatedBuilder(
        animation: Listenable.merge([slideAnim, ambient]),
        builder: (_, _) {
          final reveal = Curves.easeOutCubic.transform((slideAnim.value / 0.56).clamp(0.0, 1.0));
          final pulse = 0.85 + 0.15 * math.sin(ambient.value * math.pi * 2.0 * 3.0);
          return Stack(
            alignment: Alignment.center,
            children: [
              CustomPaint(
                size: Size.square(size),
                painter: _ClockDialPainter(
                  peakHour: peakHour,
                  reveal: reveal,
                  pulse: pulse,
                  accent: accent,
                ),
              ),
              Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    centerLabel,
                    style: const TextStyle(
                      fontFamily: 'Outfit',
                      fontSize: 30,
                      fontWeight: FontWeight.w800,
                      height: 1.0,
                      letterSpacing: -0.8,
                      fontFeatures: [ui.FontFeature.tabularFigures()],
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    centerSub,
                    style: TextStyle(
                      fontFamily: 'PlusJakartaSans',
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.4,
                      color: accent,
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

class _ClockDialPainter extends CustomPainter {
  final int peakHour;
  final double reveal;
  final double pulse;
  final Color accent;

  const _ClockDialPainter({
    required this.peakHour,
    required this.reveal,
    required this.pulse,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2 - 14;

    canvas.drawCircle(
      c,
      r,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0
        ..color = Colors.white.withValues(alpha: 0.14),
    );
    canvas.drawCircle(
      c,
      r * 0.72,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.8
        ..color = Colors.white.withValues(alpha: 0.08),
    );

    for (var h = 0; h < 24; h++) {
      final angle = -math.pi / 2 + (h / 24.0) * math.pi * 2.0;
      final isCardinal = h % 6 == 0;
      final dist = ((h - peakHour + 24) % 24);
      final wrappedDist = math.min(dist, 24 - dist);
      final isHot = wrappedDist <= 2;
      final innerR = r - (isCardinal ? 11.0 : 6.0);
      final p1 = Offset(c.dx + math.cos(angle) * innerR, c.dy + math.sin(angle) * innerR);
      final p2 = Offset(c.dx + math.cos(angle) * r, c.dy + math.sin(angle) * r);
      canvas.drawLine(
        p1,
        p2,
        Paint()
          ..strokeWidth = isCardinal ? 1.8 : 1.0
          ..strokeCap = StrokeCap.round
          ..color = isHot
              ? accent.withValues(alpha: (0.45 + 0.55 * reveal).clamp(0.0, 1.0))
              : Colors.white.withValues(alpha: isCardinal ? 0.42 : 0.16),
      );
    }

    final peakAngle = -math.pi / 2 + ((peakHour % 24) / 24.0) * math.pi * 2.0;
    final sweep = (math.pi * 2.0 * (4.0 / 24.0)) * reveal;
    final startAngle = peakAngle - sweep * 0.5;
    final arcRect = Rect.fromCircle(center: c, radius: r * 0.86);

    canvas.drawArc(
      arcRect,
      startAngle,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 8.0
        ..strokeCap = StrokeCap.round
        ..color = accent.withValues(alpha: 0.24 * pulse),
    );
    canvas.drawArc(
      arcRect,
      startAngle,
      sweep,
      false,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.0
        ..strokeCap = StrokeCap.round
        ..color = accent,
    );

    final animatedPeakAngle = -math.pi / 2 + (peakAngle + math.pi / 2) * reveal;
    final dotPos = Offset(
      c.dx + math.cos(animatedPeakAngle) * (r * 0.86),
      c.dy + math.sin(animatedPeakAngle) * (r * 0.86),
    );
    canvas.drawCircle(dotPos, 7.5 * pulse, Paint()..color = accent.withValues(alpha: 0.28));
    canvas.drawCircle(dotPos, 4.0, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _ClockDialPainter old) =>
      old.peakHour != peakHour || old.reveal != reveal || old.pulse != pulse || old.accent != accent;
}

/// Live-breathing hi-fi studio waveform ribbon.
class AudioPulseRibbon extends StatelessWidget {
  final Animation<double> ambient;
  final Color color;
  final double height;
  final int barCount;

  const AudioPulseRibbon({
    super.key,
    required this.ambient,
    required this.color,
    this.height = 24,
    this.barCount = 42,
  });

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: SizedBox(
        height: height,
        width: double.infinity,
        child: AnimatedBuilder(
          animation: ambient,
          builder: (_, _) => CustomPaint(
            painter: _AudioPulsePainter(
              phase: ambient.value * math.pi * 2.0 * 4.0,
              color: color,
              barCount: barCount,
            ),
          ),
        ),
      ),
    );
  }
}

class _AudioPulsePainter extends CustomPainter {
  final double phase;
  final Color color;
  final int barCount;

  const _AudioPulsePainter({
    required this.phase,
    required this.color,
    required this.barCount,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final step = size.width / barCount;
    final barW = math.max(1.8, step * 0.42);
    final midY = size.height / 2;
    final paint = Paint()..strokeCap = StrokeCap.round;

    for (var i = 0; i < barCount; i++) {
      final norm = i / (barCount - 1);
      final envelope = math.sin(norm * math.pi);
      final wave = 0.5 +
          0.32 * math.sin(phase + i * 0.42) +
          0.18 * math.cos(phase * 1.4 - i * 0.78);
      final h = (size.height * 0.14 + size.height * 0.82 * wave * envelope)
          .clamp(3.0, size.height);
      final x = i * step + step * 0.5;
      paint
        ..color = color.withValues(alpha: (0.20 + 0.65 * envelope).clamp(0.15, 0.90))
        ..strokeWidth = barW;
      canvas.drawLine(Offset(x, midY - h / 2), Offset(x, midY + h / 2), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _AudioPulsePainter old) =>
      old.phase != phase || old.color != color;
}

/// Subtle pre-computed 35mm film grain overlay.
class WrappedFilmGrain extends StatelessWidget {
  const WrappedFilmGrain({super.key});

  @override
  Widget build(BuildContext context) {
    return const IgnorePointer(
      child: RepaintBoundary(
        child: CustomPaint(painter: _WrappedFilmGrainPainter()),
      ),
    );
  }
}

class _WrappedFilmGrainPainter extends CustomPainter {
  const _WrappedFilmGrainPainter();

  static final List<Offset> _normalizedPoints = _generatePoints();
  static final Paint _lightPaint = Paint()..color = const Color(0x08FFFFFF);

  static List<Offset> _generatePoints() {
    final rng = math.Random(42);
    return List<Offset>.generate(
      480,
      (_) => Offset(rng.nextDouble(), rng.nextDouble()),
      growable: false,
    );
  }

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < _normalizedPoints.length; i++) {
      final pt = _normalizedPoints[i];
      canvas.drawRect(
        Rect.fromLTWH(pt.dx * size.width, pt.dy * size.height, 1.2, 1.2),
        _lightPaint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _WrappedFilmGrainPainter old) => false;
}
