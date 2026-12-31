import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../theme/cadenza_theme.dart';

Future<void> initVitroGlassShader() async {}

class GlassSurface extends ConsumerWidget {
  final Widget child;
  final double borderRadius;
  final EdgeInsetsGeometry? padding;
  final bool isModal;
  final bool forceBlur;
  final Color? fallbackColor;

  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = 22.0,
    this.padding,
    this.isModal = false,
    this.forceBlur = false,
    this.fallbackColor,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final useLiquid = ref.watch(themeSettingsProvider.select((t) => t.liquidGlass));
    final liquidCards = ref.watch(themeSettingsProvider.select((t) => t.liquidCards));
    final perfMode = ref.watch(themeSettingsProvider.select((t) => t.performanceMode));
    final s = ref.watch(themeSettingsProvider.select((t) => t.liquidStrength)).clamp(0.2, 1.0);
    final rim = ref.watch(themeSettingsProvider.select((t) => t.liquidRim));
    final blurOn = ref.watch(themeSettingsProvider.select((t) => t.blurEnabled));
    final radius = BorderRadius.circular(borderRadius);

    // Never double-refract; keep modal & card shaders ultra-fast so High Quality stays smooth even on low-end devices!
    final inheritedSolid =
        !isModal && InheritedGlassSurfaceStyle.maybeOf(context) == GlassSurfaceStyle.solid;
    final allowShader = useLiquid &&
        !inheritedSolid &&
        perfMode != 'performance' &&
        (isModal || forceBlur || liquidCards);

    if (allowShader) {
      // Cap live GPU blur tightly (especially on modal sheets) and always use GlassQuality.standard
      // on mobile so opening 3-dot menus, sheets & lists stay silky 60/120fps with zero GPU stalls!
      final bool allowLiveBlur = blurOn && perfMode == 'quality' && (isModal || forceBlur);
      final double rawSigma = isModal
          ? (2.5 + 2.0 * s).clamp(0.0, 4.5)
          : forceBlur
              ? (3.0 + 2.5 * s).clamp(0.0, 5.5)
              : 0.0;
      final double blurSigma = (allowLiveBlur && rawSigma > 0.5) ? rawSigma : 0.0;
      final bool ownLayer = blurSigma > 0.5;

      final LiquidGlassSettings settings = isModal
          ? LiquidGlassSettings(
              glassColor: const Color(0xFF0E121D).withValues(alpha: 0.72 + 0.14 * (1.0 - s)),
              thickness: 14.0 + 8.0 * s,
              blur: blurSigma,
              refractiveIndex: 1.22 + 0.08 * s,
              chromaticAberration: 0.008 + 0.010 * s,
              lightIntensity: rim ? (0.62 + 0.24 * s) : 0.16,
              fresnelStrength: rim ? (0.88 + 0.24 * s) : 0.20,
              rimLight: rim ? (0.36 + 0.22 * s) : 0.0,
              saturation: 1.20 + 0.18 * s,
              glowIntensity: 0.45 + 0.20 * s,
              specularSharpness: GlassSpecularSharpness.sharp,
              lensModel: GlassLensModel.paraxial,
              bodyMode: GlassBodyMode.clear,
            )
          : forceBlur
              ? LiquidGlassSettings(
                  glassColor: const Color(0xFF0E121D).withValues(alpha: 0.34 + 0.12 * (1.0 - s)),
                  thickness: 14.0 + 8.0 * s,
                  blur: blurSigma,
                  refractiveIndex: 1.22 + 0.08 * s,
                  chromaticAberration: 0.008 + 0.010 * s,
                  lightIntensity: rim ? (0.58 + 0.22 * s) : 0.14,
                  fresnelStrength: rim ? (0.82 + 0.20 * s) : 0.18,
                  rimLight: rim ? (0.32 + 0.18 * s) : 0.0,
                  saturation: 1.18 + 0.18 * s,
                  glowIntensity: 0.44 + 0.18 * s,
                  specularSharpness: GlassSpecularSharpness.sharp,
                  lensModel: GlassLensModel.paraxial,
                  bodyMode: GlassBodyMode.clear,
                )
              : LiquidGlassSettings(
                  glassColor: const Color(0xFF141826).withValues(alpha: 0.46 + 0.14 * (1.0 - s)),
                  thickness: 10.0 + 6.0 * s,
                  blur: 0.0,
                  refractiveIndex: 1.18 + 0.08 * s,
                  chromaticAberration: 0.006 + 0.008 * s,
                  lightIntensity: rim ? (0.48 + 0.20 * s) : 0.12,
                  fresnelStrength: rim ? (0.68 + 0.18 * s) : 0.16,
                  rimLight: rim ? (0.26 + 0.16 * s) : 0.0,
                  saturation: 1.12 + 0.12 * s,
                  glowIntensity: 0.36 + 0.14 * s,
                  specularSharpness: GlassSpecularSharpness.sharp,
                  lensModel: GlassLensModel.paraxial,
                  bodyMode: GlassBodyMode.clear,
                );

      return RepaintBoundary(
        child: GlassContainer(
          useOwnLayer: ownLayer,
          padding: padding,
          clipBehavior: Clip.antiAlias,
          shape: LiquidRoundedSuperellipse(borderRadius: borderRadius),
          settings: settings,
          quality: GlassQuality.standard,
          child: InheritedGlassSurfaceStyle(
            surfaceStyle: GlassSurfaceStyle.solid,
            child: child,
          ),
        ),
      );
    }

    // Clean flat solid surface when Liquid Glass is disabled (or when nested inside another glass layer)
    final Color solidBg = fallbackColor ??
        (isModal
            ? CadenzaColors.surfaceElevated
            : (inheritedSolid
                ? Colors.white.withValues(alpha: 0.07)
                : CadenzaColors.surface));

    final surface = ClipRRect(
      borderRadius: radius,
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          color: solidBg,
          borderRadius: radius,
          border: Border.all(
            color: Colors.white.withValues(alpha: isModal ? 0.12 : 0.08),
            width: 0.9,
          ),
          boxShadow: isModal
              ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.45),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ]
              : null,
        ),
        child: child,
      ),
    );
    return isModal ? RepaintBoundary(child: surface) : surface;
  }
}
