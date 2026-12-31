import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _displayChannel = MethodChannel('com.cxshcolu.cadenza/audio_fx');

class CadenzaColors {
  static const bg = Color(0xFF0D0F14);
  static const panel = Color(0xFF14171F);
  static const surface = Color(0xFF1B1F2A);
  static const surfaceElevated = Color(0xFF242A38);

  static const text = Color(0xFFF4F6FB);
  static const textSecondary = Color(0xA3F4F6FB); // 64%
  static const textTertiary = Color(0x66F4F6FB); // 40%

  static const defaultAccent = Color(0xFFF5A623);
  static const cyan = Color(0xFF38BDF8);
  static const emerald = Color(0xFF34D399);
  static const coral = Color(0xFFF87171);

  static const glassTint = Color(0xBD14171F);

    static const namedAccents = <(String, Color)>[
    ('Amber', Color(0xFFF5A623)),
    ('Coral', Color(0xFFF87171)),
    ('Mint', Color(0xFF34D399)),
    ('Sky', Color(0xFF38BDF8)),
    ('Violet', Color(0xFFA78BFA)),
    ('Rose', Color(0xFFF472B6)),
    ('White', Color(0xFFF8FAFC)),
  ];

  static List<Color> get accentPresets => namedAccents.map((e) => e.$2).toList();
}

class CadenzaMetrics {
  static const double navHeight = 60.0;
  static const double miniHeight = 58.0;
  static const double chromeGap = 8.0;
  static const double chromeSide = 14.0;
  static const double gutter = 20.0;
}

class ThemeSettings {
  final bool liquidGlass;
  final int liquidIntensity; // 20..100
  final bool liquidRim;
  final bool liquidCards;
  final bool oledMode;
  final bool coverColorTheming;
  final String playerStyle; // 'edge' | 'square' | 'vinyl' | 'minimal'
  final String seekbarStyle; // 'wavelength' | 'wavey' | 'simple'
  final Color accent;
  final double coverRounding; // 0..24
  final String ambientParticles; // 'off' | 'stardust' | 'embers' | 'aurora'
  final String? wallpaperPath;
  final double wallpaperOpacity; // 0.05..1.0
  final double wallpaperBlur; // 0..40
  final String blurQuality; // 'ultraLow' | 'low' | 'high'
  final bool distanceBlur;
  final bool highBloom;
  final double lyricsTextScale; // 0.75..1.4
  final String lyricsFont; // 'sans' | 'serif' | 'mono'
  final int lyricsOffsetMs; // -5000..5000
  final bool animatedBackdrop;
  final bool blurEnabled;
  final bool animationsEnabled;
  final bool audioVisualizer;
  final bool animatedCovers;
  final bool canvasHighQuality;
  final bool canvasBackground;
  final String performanceMode; // 'performance' | 'balanced' | 'quality'
  final bool highRefreshRate;
  final bool lowMemoryCache;

  const ThemeSettings({
    this.liquidGlass = false,
    this.liquidIntensity = 45,
    this.liquidRim = true,
    this.liquidCards = false,
    this.oledMode = false,
    this.coverColorTheming = false,
    this.playerStyle = 'edge',
    this.seekbarStyle = 'wavelength',
    this.accent = CadenzaColors.defaultAccent,
    this.coverRounding = 16.0,
    this.ambientParticles = 'off',
    this.wallpaperPath,
    this.wallpaperOpacity = 0.52,
    this.wallpaperBlur = 0.0,
    this.blurQuality = 'low',
    this.distanceBlur = false,
    this.highBloom = true,
    this.lyricsTextScale = 1.0,
    this.lyricsFont = 'sans',
    this.lyricsOffsetMs = 0,
    this.animatedBackdrop = true,
    this.blurEnabled = true,
    this.animationsEnabled = true,
    this.audioVisualizer = true,
    this.animatedCovers = true,
    this.canvasHighQuality = true,
    this.canvasBackground = true,
    this.performanceMode = 'balanced',
    this.highRefreshRate = true,
    this.lowMemoryCache = false,
  });

  double get liquidStrength => (liquidIntensity.clamp(20, 100)) / 100.0;
  double get liquidBlurSigma => 10.0 + 18.0 * liquidStrength;

  Color get liquidTint {
    final alpha = (0.04 + 0.05 * liquidStrength).clamp(0.03, 0.10);
    return Color.fromRGBO(240, 245, 255, alpha);
  }

  Color get liquidModalTint {
    final alpha = (0.34 - 0.20 * liquidStrength).clamp(0.12, 0.36);
    return Color.fromRGBO(14, 18, 28, alpha);
  }

  Color get liquidRimColor {
    if (!liquidRim) return Colors.white.withValues(alpha: 0.08);
    return Color.fromRGBO(255, 255, 255, 0.22 + 0.24 * liquidStrength);
  }

  Color get liquidSheenColor =>
      Color.fromRGBO(255, 255, 255, 0.09 + 0.12 * liquidStrength);

  ThemeSettings copyWith({
    bool? liquidGlass,
    int? liquidIntensity,
    bool? liquidRim,
    bool? liquidCards,
    bool? oledMode,
    bool? coverColorTheming,
    String? playerStyle,
    String? seekbarStyle,
    Color? accent,
    double? coverRounding,
    String? ambientParticles,
    String? wallpaperPath,
    bool clearWallpaper = false,
    double? wallpaperOpacity,
    double? wallpaperBlur,
    String? blurQuality,
    bool? distanceBlur,
    bool? highBloom,
    double? lyricsTextScale,
    String? lyricsFont,
    int? lyricsOffsetMs,
    bool? animatedBackdrop,
    bool? blurEnabled,
    bool? animationsEnabled,
    bool? audioVisualizer,
    bool? animatedCovers,
    bool? canvasHighQuality,
    bool? canvasBackground,
    String? performanceMode,
    bool? highRefreshRate,
    bool? lowMemoryCache,
  }) =>
      ThemeSettings(
        liquidGlass: liquidGlass ?? this.liquidGlass,
        liquidIntensity: liquidIntensity ?? this.liquidIntensity,
        liquidRim: liquidRim ?? this.liquidRim,
        liquidCards: liquidCards ?? this.liquidCards,
        oledMode: oledMode ?? this.oledMode,
        coverColorTheming: coverColorTheming ?? this.coverColorTheming,
        playerStyle: playerStyle ?? this.playerStyle,
        seekbarStyle: seekbarStyle ?? this.seekbarStyle,
        accent: accent ?? this.accent,
        coverRounding: coverRounding ?? this.coverRounding,
        ambientParticles: ambientParticles ?? this.ambientParticles,
        wallpaperPath: clearWallpaper ? null : (wallpaperPath ?? this.wallpaperPath),
        wallpaperOpacity: wallpaperOpacity ?? this.wallpaperOpacity,
        wallpaperBlur: wallpaperBlur ?? this.wallpaperBlur,
        blurQuality: blurQuality ?? this.blurQuality,
        distanceBlur: distanceBlur ?? this.distanceBlur,
        highBloom: highBloom ?? this.highBloom,
        lyricsTextScale: lyricsTextScale ?? this.lyricsTextScale,
        lyricsFont: lyricsFont ?? this.lyricsFont,
        lyricsOffsetMs: lyricsOffsetMs ?? this.lyricsOffsetMs,
        animatedBackdrop: animatedBackdrop ?? this.animatedBackdrop,
        blurEnabled: blurEnabled ?? this.blurEnabled,
        animationsEnabled: animationsEnabled ?? this.animationsEnabled,
        audioVisualizer: audioVisualizer ?? this.audioVisualizer,
        animatedCovers: animatedCovers ?? this.animatedCovers,
        canvasHighQuality: canvasHighQuality ?? this.canvasHighQuality,
        canvasBackground: canvasBackground ?? this.canvasBackground,
        performanceMode: performanceMode ?? this.performanceMode,
        highRefreshRate: highRefreshRate ?? this.highRefreshRate,
        lowMemoryCache: lowMemoryCache ?? this.lowMemoryCache,
      );
}

class ThemeSettingsNotifier extends Notifier<ThemeSettings> {
  @override
  ThemeSettings build() {
    _load();
    return const ThemeSettings();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    state = ThemeSettings(
      liquidGlass: p.getBool('pref_liquid_glass') ?? false,
      liquidIntensity: p.getInt('pref_liquid_intensity') ?? 45,
      liquidRim: p.getBool('pref_liquid_rim') ?? true,
      liquidCards: p.getBool('pref_liquid_cards') ?? false,
      oledMode: p.getBool('pref_oled_mode') ?? false,
      coverColorTheming: p.getBool('pref_cover_color_theming') ?? false,
      playerStyle: p.getString('pref_player_style') ?? 'edge',
      seekbarStyle: p.getString('pref_seekbar_style') ?? 'wavelength',
      accent: Color(p.getInt('pref_accent') ?? CadenzaColors.defaultAccent.toARGB32()),
      coverRounding: p.getDouble('pref_cover_rounding') ?? 16.0,
      ambientParticles: p.getString('pref_particles') ?? 'off',
      wallpaperPath: p.getString('pref_wallpaper_path'),
      wallpaperOpacity: p.getDouble('pref_wallpaper_opacity') ?? 0.52,
      wallpaperBlur: p.getDouble('pref_wallpaper_blur') ?? 0.0,
      blurQuality: p.getString('pref_blur_quality') ?? 'low',
      distanceBlur: p.getBool('pref_distance_blur') ?? false,
      highBloom: p.getBool('pref_high_bloom') ?? true,
      lyricsTextScale: p.getDouble('pref_lyrics_scale') ?? 1.0,
      lyricsFont: p.getString('pref_lyrics_font') ?? 'sans',
      lyricsOffsetMs: p.getInt('pref_lyrics_offset_ms') ?? 0,
      animatedBackdrop: p.getBool('pref_anim_backdrop') ?? true,
      blurEnabled: p.getBool('pref_blur_enabled') ?? true,
      animationsEnabled: p.getBool('pref_animations') ?? true,
      audioVisualizer: p.getBool('pref_visualizer') ?? true,
      animatedCovers: p.getBool('pref_anim_covers') ?? true,
      canvasHighQuality: p.getBool('pref_canvas_hq') ?? true,
      canvasBackground: p.getBool('pref_canvas_bg') ?? true,
      performanceMode: p.getString('pref_perf_mode') ?? 'balanced',
      highRefreshRate: p.getBool('pref_high_hz') ?? true,
      lowMemoryCache: p.getBool('pref_low_mem') ?? false,
    );
    _applyRuntimePerformance();
  }

  void _applyRuntimePerformance() {
    if (state.lowMemoryCache) {
      PaintingBinding.instance.imageCache.maximumSize = 64;
      PaintingBinding.instance.imageCache.maximumSizeBytes = 32 << 20;
    } else if (state.performanceMode == 'balanced') {
      PaintingBinding.instance.imageCache.maximumSize = 140;
      PaintingBinding.instance.imageCache.maximumSizeBytes = 60 << 20;
    } else {
      PaintingBinding.instance.imageCache.maximumSize = 180;
      PaintingBinding.instance.imageCache.maximumSizeBytes = 75 << 20;
    }
    if (Platform.isAndroid) {
      _displayChannel.invokeMethod('setHighRefreshRate', {'enabled': state.highRefreshRate}).catchError((_) {});
    }
  }

  Future<void> _save() async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('pref_liquid_glass', state.liquidGlass);
    await p.setInt('pref_liquid_intensity', state.liquidIntensity);
    await p.setBool('pref_liquid_rim', state.liquidRim);
    await p.setBool('pref_liquid_cards', state.liquidCards);
    await p.setBool('pref_oled_mode', state.oledMode);
    await p.setBool('pref_cover_color_theming', state.coverColorTheming);
    await p.setString('pref_player_style', state.playerStyle);
    await p.setString('pref_seekbar_style', state.seekbarStyle);
    await p.setInt('pref_accent', state.accent.toARGB32());
    await p.setDouble('pref_cover_rounding', state.coverRounding);
    await p.setString('pref_particles', state.ambientParticles);
    if (state.wallpaperPath != null) {
      await p.setString('pref_wallpaper_path', state.wallpaperPath!);
    } else {
      await p.remove('pref_wallpaper_path');
    }
    await p.setDouble('pref_wallpaper_opacity', state.wallpaperOpacity);
    await p.setDouble('pref_wallpaper_blur', state.wallpaperBlur);
    await p.setString('pref_blur_quality', state.blurQuality);
    await p.setBool('pref_distance_blur', state.distanceBlur);
    await p.setBool('pref_high_bloom', state.highBloom);
    await p.setDouble('pref_lyrics_scale', state.lyricsTextScale);
    await p.setString('pref_lyrics_font', state.lyricsFont);
    await p.setInt('pref_lyrics_offset_ms', state.lyricsOffsetMs);
    await p.setBool('pref_anim_backdrop', state.animatedBackdrop);
    await p.setBool('pref_blur_enabled', state.blurEnabled);
    await p.setBool('pref_animations', state.animationsEnabled);
    await p.setBool('pref_visualizer', state.audioVisualizer);
    await p.setBool('pref_anim_covers', state.animatedCovers);
    await p.setBool('pref_canvas_hq', state.canvasHighQuality);
    await p.setBool('pref_canvas_bg', state.canvasBackground);
    await p.setString('pref_perf_mode', state.performanceMode);
    await p.setBool('pref_high_hz', state.highRefreshRate);
    await p.setBool('pref_low_mem', state.lowMemoryCache);
  }

  void applyPerformancePreset(String mode) {
    if (mode == 'performance') {
      state = state.copyWith(
        performanceMode: 'performance',
        liquidGlass: false,
        liquidCards: false,
        blurEnabled: false,
        animatedBackdrop: false,
        animatedCovers: false,
        distanceBlur: false,
        highBloom: false,
        ambientParticles: 'off',
        audioVisualizer: false,
        lowMemoryCache: true,
      );
    } else if (mode == 'quality') {
      state = state.copyWith(
        performanceMode: 'quality',
        liquidGlass: true,
        liquidCards: true,
        blurEnabled: true,
        animatedBackdrop: true,
        animatedCovers: true,
        distanceBlur: true,
        highBloom: true,
        ambientParticles: 'embers',
        audioVisualizer: true,
        lowMemoryCache: false,
      );
    } else {
      state = state.copyWith(
        performanceMode: 'balanced',
        liquidGlass: true,
        liquidCards: false,
        blurEnabled: true,
        animatedBackdrop: true,
        animatedCovers: true,
        distanceBlur: false,
        highBloom: true,
        ambientParticles: 'off',
        audioVisualizer: true,
        lowMemoryCache: false,
      );
    }
    _applyRuntimePerformance();
    _save();
  }

  void setHighRefreshRate(bool v) {
    state = state.copyWith(highRefreshRate: v);
    _applyRuntimePerformance();
    _save();
  }

  void setLowMemoryCache(bool v) {
    state = state.copyWith(lowMemoryCache: v);
    _applyRuntimePerformance();
    _save();
  }

  void trimImageMemoryNow() {
    PaintingBinding.instance.imageCache.clear();
    PaintingBinding.instance.imageCache.clearLiveImages();
  }

  void toggleLiquidGlass(bool v) { state = state.copyWith(liquidGlass: v); _save(); }
  void setIntensity(int v) { state = state.copyWith(liquidIntensity: v.clamp(20, 100)); _save(); }
  void toggleRim(bool v) { state = state.copyWith(liquidRim: v); _save(); }
  void toggleCards(bool v) { state = state.copyWith(liquidCards: v); _save(); }
  void setAccent(Color c) { state = state.copyWith(accent: c); _save(); }
  void setCoverRounding(double r) { state = state.copyWith(coverRounding: r.clamp(0, 24)); _save(); }
  void setAmbientParticles(String s) { state = state.copyWith(ambientParticles: s); _save(); }
  void setWallpaper(String? path) { state = state.copyWith(wallpaperPath: path, clearWallpaper: path == null); _save(); }
  void setWallpaperOpacity(double v) { state = state.copyWith(wallpaperOpacity: v.clamp(0.05, 1.0)); _save(); }
  void setWallpaperBlur(double v) { state = state.copyWith(wallpaperBlur: v.clamp(0.0, 40.0)); _save(); }
  void setBlurQuality(String q) { state = state.copyWith(blurQuality: q); _save(); }
  void setDistanceBlur(bool v) { state = state.copyWith(distanceBlur: v); _save(); }
  void setHighBloom(bool v) { state = state.copyWith(highBloom: v); _save(); }
  void setLyricsFont(String v) {
    final normalized = (v == 'serif' || v == 'mono') ? v : 'sans';
    state = state.copyWith(lyricsFont: normalized);
    _save();
  }

  void setOledMode(bool v) {
    state = state.copyWith(oledMode: v);
    _save();
  }

  void setCoverColorTheming(bool v) {
    state = state.copyWith(coverColorTheming: v);
    _save();
  }

  void setPlayerStyle(String style) {
    final valid = const {'edge', 'square', 'vinyl', 'minimal'};
    final next = valid.contains(style) ? style : 'edge';
    state = state.copyWith(playerStyle: next);
    _save();
  }

  Future<void> syncCoverAccent(String imageUrl) async {
    if (!state.coverColorTheming || imageUrl.isEmpty) return;
    try {
      final scheme = await ColorScheme.fromImageProvider(
        provider: NetworkImage(imageUrl),
        brightness: Brightness.dark,
      );
      final hsl = HSLColor.fromColor(scheme.primary);
      final vibrant = hsl
          .withSaturation(hsl.saturation.clamp(0.45, 0.88))
          .withLightness(hsl.lightness.clamp(0.56, 0.72))
          .toColor();
      if (state.coverColorTheming) {
        state = state.copyWith(accent: vibrant);
      }
    } catch (_) {}
  }

  void applyThemePreset(String preset) {
    switch (preset) {
      case 'oled':
        state = state.copyWith(
          oledMode: true,
          liquidGlass: false,
          accent: const Color(0xFF38BDF8),
          playerStyle: 'edge',
        );
        break;
      case 'vinyl':
        state = state.copyWith(
          oledMode: false,
          liquidGlass: false,
          accent: const Color(0xFFF5A623),
          playerStyle: 'vinyl',
        );
        break;
      case 'glass':
        state = state.copyWith(
          oledMode: false,
          liquidGlass: true,
          liquidIntensity: 60,
          liquidRim: true,
          accent: const Color(0xFFA78BFA),
          playerStyle: 'edge',
        );
        break;
      case 'minimal':
        state = state.copyWith(
          oledMode: true,
          liquidGlass: false,
          accent: const Color(0xFFF8FAFC),
          playerStyle: 'minimal',
        );
        break;
      default: // 'slate'
        state = state.copyWith(
          oledMode: false,
          liquidGlass: false,
          accent: CadenzaColors.defaultAccent,
          playerStyle: 'edge',
        );
        break;
    }
    _save();
  }
  void setLyricsTextScale(double v) { state = state.copyWith(lyricsTextScale: v.clamp(0.75, 1.4)); _save(); }
  void setSeekbarStyle(String v) { state = state.copyWith(seekbarStyle: v); _save(); }
  void setLyricsOffsetMs(int ms) { state = state.copyWith(lyricsOffsetMs: ms.clamp(-5000, 5000)); _save(); }
  void setAnimatedBackdrop(bool v) { state = state.copyWith(animatedBackdrop: v); _save(); }
  void setBlurEnabled(bool v) { state = state.copyWith(blurEnabled: v); _save(); }
  void setAnimationsEnabled(bool v) { state = state.copyWith(animationsEnabled: v); _save(); }
  void setAudioVisualizer(bool v) { state = state.copyWith(audioVisualizer: v); _save(); }
  void setAnimatedCovers(bool v) { state = state.copyWith(animatedCovers: v); _save(); }
  void setCanvasHighQuality(bool v) { state = state.copyWith(canvasHighQuality: v); _save(); }
  void setCanvasBackground(bool v) { state = state.copyWith(canvasBackground: v); _save(); }
  void resetAll() { state = const ThemeSettings(); _save(); }
}

final themeSettingsProvider =
    NotifierProvider<ThemeSettingsNotifier, ThemeSettings>(
  ThemeSettingsNotifier.new,
);

ThemeData buildCadenzaTheme(ThemeSettings settings) {
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    scaffoldBackgroundColor: CadenzaColors.bg,
    colorScheme: ColorScheme.dark(
      surface: CadenzaColors.panel,
      primary: settings.accent,
      secondary: CadenzaColors.cyan,
      error: CadenzaColors.coral,
      onSurface: CadenzaColors.text,
      onPrimary: Colors.black,
    ),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(color: CadenzaColors.text, fontWeight: FontWeight.w700, letterSpacing: -0.4),
      titleLarge: TextStyle(color: CadenzaColors.text, fontWeight: FontWeight.w700, letterSpacing: -0.2),
      titleMedium: TextStyle(color: CadenzaColors.text, fontWeight: FontWeight.w600),
      bodyMedium: TextStyle(color: CadenzaColors.text),
      bodySmall: TextStyle(color: CadenzaColors.textSecondary),
    ),
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
  );
}
