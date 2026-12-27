import 'package:audio_service/audio_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'models/song.dart';
import 'providers/library_provider.dart';
import 'providers/music_provider.dart';
import 'providers/player_provider.dart';
import 'providers/prefs_provider.dart';
import 'screens/onboarding_screen.dart';
import 'screens/shell_screen.dart';
import 'screens/splash_screen.dart';
import 'services/audio_handler.dart';
import 'services/download_service.dart';
import 'services/innertube_service.dart';
import 'services/library_db.dart';
import 'services/lossless_service.dart';
import 'services/media_cache_service.dart';
import 'services/soundcloud_service.dart';
import 'services/stream_proxy_service.dart';
import 'services/widget_sync_service.dart';
import 'theme/cadenza_theme.dart';
import 'widgets/glass_surface.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Cap decoded image memory for smoother scrolling and zero GC/OOM jank
  PaintingBinding.instance.imageCache.maximumSize = 180;
  PaintingBinding.instance.imageCache.maximumSizeBytes = 75 << 20;
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  SystemChrome.setSystemUIOverlayStyle(
    const SystemUiOverlayStyle(
      statusBarColor: Colors.transparent,
      statusBarIconBrightness: Brightness.light,
      systemNavigationBarColor: Colors.transparent,
      systemNavigationBarIconBrightness: Brightness.light,
    ),
  );

  final innerTube = InnerTubeService();
  final lossless = LosslessService();
  final soundCloud = SoundCloudService();
  final libraryDb = LibraryDb();
  final downloads = DownloadService(innerTube, libraryDb);
  await LiquidGlassWidgets.initialize();

  Future<ResolvedStream?> resolveTrack(SongItem song, {bool forceRefresh = false}) async {
    final local = await downloads.existingLocalFile(song.id);
    if (local != null) {
      return ResolvedStream(url: local, userAgent: '', isLocalFile: true);
    }
    if (!forceRefresh) {
      final cached = await MediaCacheService.instance.existingCachedAudio(song.id);
      if (cached != null) {
        return ResolvedStream(url: cached, userAgent: '', isLocalFile: true);
      }
    }
    final ytStream = await innerTube.resolveStream(song.id, forceRefresh: forceRefresh);
    if (ytStream != null && ytStream.url.isNotEmpty) {
      MediaCacheService.instance.cacheStreamInBackground(song.id, ytStream);
      return ytStream;
    }
    final scStream = await soundCloud.resolveFallback(song);
    if (scStream != null && scStream.url.isNotEmpty) {
      MediaCacheService.instance.cacheStreamInBackground(song.id, scStream);
    }
    return scStream;
  }

  final streamProxy = LocalStreamProxy(
    (song, {required forceRefresh}) => resolveTrack(song, forceRefresh: forceRefresh),
  );
  await streamProxy.start();

  cadenzaAudioHandler = await AudioService.init(
    builder: () => CadenzaAudioHandler()
      ..streamProxy = streamProxy
      ..losslessUpgrader = lossless.resolveFlac
      ..streamResolver = (song, {forceRefresh = false}) async {
        if (!forceRefresh) {
          libraryDb.recordPlay(song);
        }
        return resolveTrack(song, forceRefresh: forceRefresh);
      },
    config: const AudioServiceConfig(
      androidNotificationChannelId: 'com.cxshcolu.cadenza.playback',
      androidNotificationChannelName: 'Cadenza Playback',
      androidNotificationOngoing: true,
      androidStopForegroundOnPause: true,
    ),
  );
  await cadenzaAudioHandler.restoreSavedSessionIfEnabled();
  WidgetSyncService.start();

  runApp(
    LiquidGlassWidgets.wrap(
      theme: const GlassThemeData.ios27(),
      brightnessResolver: Theme.maybeBrightnessOf,
      child: ProviderScope(
        overrides: [
          innerTubeProvider.overrideWithValue(innerTube),
          libraryDbProvider.overrideWithValue(libraryDb),
          downloadServiceProvider.overrideWithValue(downloads),
        ],
        child: const CadenzaApp(),
      ),
    ),
  );
}

class CadenzaApp extends ConsumerWidget {
  const CadenzaApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(themeSettingsProvider);
    final prefs = ref.watch(appPrefsProvider);
    final baseTheme = buildCadenzaTheme(settings);
    return MaterialApp(
      title: 'Cadenza',
      debugShowCheckedModeBanner: false,
      theme: baseTheme.copyWith(
        pageTransitionsTheme: const PageTransitionsTheme(
          builders: {
            TargetPlatform.android: _SmoothSlideTransitionsBuilder(),
            TargetPlatform.iOS: _SmoothSlideTransitionsBuilder(),
          },
        ),
      ),
      home: !prefs.loaded
          ? const Scaffold(backgroundColor: CadenzaColors.bg)
          : (prefs.onboardingCompleted
              ? const CadenzaSplashOverlay(child: ShellScreen())
              : const OnboardingScreen()),
    );
  }
}

class _SmoothSlideTransitionsBuilder extends PageTransitionsBuilder {
  const _SmoothSlideTransitionsBuilder();

  @override
  Widget buildTransitions<T>(
    PageRoute<T> route,
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0.06, 0.0),
          end: Offset.zero,
        ).animate(curved),
        child: child,
      ),
    );
  }
}
