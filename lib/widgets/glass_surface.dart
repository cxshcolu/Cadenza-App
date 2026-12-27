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

    // Never double-refract; in Balanced mode only floating chrome (modals/nav/mini-player) runs live glass shaders so scrolling stays 60-120fps!
    final inheritedSolid =
        !isModal && InheritedGlassSurfaceStyle.maybeOf(context) == GlassSurfaceStyle.solid;
    final allowShader = useLiquid &&
        !inheritedSolid &&
        perfMode != 'performance' &&
        (isModal || forceBlur || liquidCards);

    if (allowShader) {
      final bool usePremium = blurOn && (isModal || forceBlur);
      final LiquidGlassSettings settings = isModal
          ? LiquidGlassSettings(
              glassColor: const Color(0xFF0E121D).withValues(alpha: 0.42 + 0.14 * (1.0 - s)),
              thickness: 24.0 + 14.0 * s,
              blur: blurOn ? (10.0 + 8.0 * s) : 0.0,
              refractiveIndex: 1.38 + 0.14 * s,
              chromaticAberration: 0.020 + 0.025 * s,
              lightIntensity: rim ? (0.72 + 0.28 * s) : 0.18,
              fresnelStrength: rim ? (1.05 + 0.30 * s) : 0.24,
              rimLight: rim ? (0.42 + 0.26 * s) : 0.0,
              saturation: 1.35 + 0.25 * s,
              glowIntensity: 0.58 + 0.24 * s,
              specularSharpness: GlassSpecularSharpness.sharp,
              lensModel: GlassLensModel.paraxial,
              bodyMode: GlassBodyMode.clear,
            )
          : forceBlur
              ? LiquidGlassSettings(
                  glassColor: const Color(0xFF0E121D).withValues(alpha: 0.16 + 0.10 * (1.0 - s)),
                  thickness: 22.0 + 12.0 * s,
                  blur: blurOn ? (4.0 + 4.0 * s) : 0.0,
                  refractiveIndex: 1.34 + 0.14 * s,
                  chromaticAberration: 0.018 + 0.024 * s,
                  lightIntensity: rim ? (0.68 + 0.30 * s) : 0.16,
                  fresnelStrength: rim ? (0.96 + 0.30 * s) : 0.22,
                  rimLight: rim ? (0.38 + 0.24 * s) : 0.0,
                  saturation: 1.38 + 0.30 * s,
                  glowIntensity: 0.62 + 0.26 * s,
                  specularSharpness: GlassSpecularSharpness.sharp,
                  lensModel: GlassLensModel.paraxial,
                  bodyMode: GlassBodyMode.clear,
                )
              : LiquidGlassSettings(
                  glassColor: const Color(0xFF141826).withValues(alpha: 0.36 + 0.14 * (1.0 - s)),
                  thickness: 12.0 + 8.0 * s,
                  blur: 0.0,
                  refractiveIndex: 1.22 + 0.10 * s,
                  chromaticAberration: 0.008 + 0.010 * s,
                  lightIntensity: rim ? (0.54 + 0.24 * s) : 0.14,
                  fresnelStrength: rim ? (0.78 + 0.22 * s) : 0.20,
                  rimLight: rim ? (0.30 + 0.18 * s) : 0.0,
                  saturation: 1.18 + 0.16 * s,
                  glowIntensity: 0.42 + 0.18 * s,
                  specularSharpness: GlassSpecularSharpness.sharp,
                  lensModel: GlassLensModel.paraxial,
                  bodyMode: GlassBodyMode.clear,
                );

      final ownLayer = isModal || forceBlur;
      return RepaintBoundary(
        child: GlassContainer(
          useOwnLayer: ownLayer,
          padding: padding,
          clipBehavior: Clip.antiAlias,
          shape: LiquidRoundedSuperellipse(borderRadius: borderRadius),
          settings: settings,
          quality: usePremium ? GlassQuality.premium : GlassQuality.standard,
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

    return ClipRRect(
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
  }
}
