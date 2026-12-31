import 'dart:async';
import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../models/song.dart';
import '../providers/audio_lab_provider.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/playback_prefs_provider.dart';
import '../providers/player_provider.dart';
import '../providers/prefs_provider.dart';
import '../providers/toast_provider.dart';
import '../services/animated_cover_service.dart';
import '../services/audio_handler.dart';
import '../services/connect_service.dart';
import '../services/jam_service.dart';
import '../services/lyrics_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/audio_lab_pages.dart';
import '../widgets/cadenza_icon.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/cadenza_visuals.dart';
import '../widgets/glass_surface.dart';
import '../widgets/jam_sheet.dart';
import '../widgets/sound_deck_sheet.dart';
import '../widgets/synced_lyrics_view.dart';
import '../widgets/warped_backdrop.dart';
import '../widgets/wavy_seekbar.dart';
import '../widgets/workspace_backdrop.dart';
import 'artist_screen.dart';
import 'collection_screen.dart';

enum _PlayerView { cover, lyrics, queue }

class FullPlayerScreen extends ConsumerStatefulWidget {
  const FullPlayerScreen({super.key});

  @override
  ConsumerState<FullPlayerScreen> createState() => _FullPlayerScreenState();
}

class _FullPlayerScreenState extends ConsumerState<FullPlayerScreen>
    with TickerProviderStateMixin {
  _PlayerView _view = _PlayerView.cover;
  bool _zenLyrics = false;
  bool _showLyricsSyncBar = false;
  bool _modalSheetOpen = false;
  bool _heartBurstVisible = false;
  Timer? _heartBurstTimer;
  String? _lastAccentThumb;
  final ValueNotifier<double> _pullOffset = ValueNotifier<double>(0.0);
  late final AnimationController _springBackCtrl;
  late final AnimationController _coverMorphCtrl;
  late final AnimationController _vinylSpinCtrl;
  double _springStartDy = 0.0;

  final GlobalKey _compactCoverKey = GlobalKey();
  final GlobalKey _studioCoverKey = GlobalKey();
  Rect? _lastStudioRect;
  Rect? _morphFromRect;
  Rect? _morphToRect;
  double _morphFromRadius = 10.0;
  double _morphToRadius = 0.0;
  bool _morphToEdge = false;
  bool _morphingCover = false;
  bool _routeSettled = false;
  bool _routeListenerAttached = false;
  bool _popped = false;
  Timer? _settleFallbackTimer;

  @override
  void initState() {
    super.initState();
    _springBackCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    )..addListener(() {
        final t = CadenzaCurves.ios.transform(_springBackCtrl.value);
        _pullOffset.value = _springStartDy * (1.0 - t);
      });
    _coverMorphCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 380),
    )..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted) {
          setState(() => _morphingCover = false);
        }
      });
    _vinylSpinCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    );
    _settleFallbackTimer = Timer(const Duration(milliseconds: 280), _markRouteSettled);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_routeListenerAttached) return;
    _routeListenerAttached = true;
    final anim = ModalRoute.of(context)?.animation;
    if (anim == null || anim.status == AnimationStatus.completed) {
      _markRouteSettled();
    } else {
      void onStatus(AnimationStatus status) {
        if (status == AnimationStatus.completed) {
          anim.removeStatusListener(onStatus);
          _markRouteSettled();
        }
      }
      anim.addStatusListener(onStatus);
    }
  }

  void _markRouteSettled() {
    if (_routeSettled || !mounted) return;
    _settleFallbackTimer?.cancel();
    setState(() => _routeSettled = true);
  }

  void _safePop() {
    if (_popped || !mounted) return;
    _popped = true;
    Navigator.of(context).maybePop();
  }

  Rect? _rectForKey(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

  void _switchView(_PlayerView next) {
    if (next == _view) return;
    if (next != _PlayerView.lyrics) {
      if (_zenLyrics) _zenLyrics = false;
      if (_showLyricsSyncBar) _showLyricsSyncBar = false;
    }
    final mq = MediaQuery.of(context);
    final screenW = mq.size.width;
    final screenH = mq.size.height;
    final padTop = mq.padding.top;
    final playerStyle = ref.read(themeSettingsProvider).playerStyle;
    final edgeToEdge = playerStyle == 'edge' && ref.read(appPrefsProvider).edgeToEdgePlayer;
    final edgeRect = Rect.fromLTWH(0, 0, screenW, (screenH * 0.64).clamp(340.0, 620.0));
    final fallbackStudioSide = (screenW - 48).clamp(220.0, 300.0);
    final fallbackStudioRect = Rect.fromCenter(
      center: Offset(screenW * 0.5, padTop + 56 + fallbackStudioSide * 0.56),
      width: fallbackStudioSide,
      height: fallbackStudioSide,
    );
    final compactFallback = Rect.fromLTWH(24, padTop + 56, 44, 44);

    if (_view == _PlayerView.cover && next != _PlayerView.cover) {
      final studioRect = _rectForKey(_studioCoverKey);
      if (studioRect != null) _lastStudioRect = studioRect;
      final srcRect = edgeToEdge ? edgeRect : (studioRect ?? _lastStudioRect ?? fallbackStudioRect);
      _morphFromRect = srcRect;
      _morphToRect = compactFallback;
      _morphFromRadius = edgeToEdge
          ? 0.0
          : (playerStyle == 'vinyl' ? srcRect.width * 0.5 : (playerStyle == 'minimal' ? 20.0 : 22.0));
      _morphToRadius = 10.0;
      _morphToEdge = edgeToEdge;
      setState(() {
        _view = next;
        _morphingCover = true;
      });
      _coverMorphCtrl.forward(from: 0.0);
    } else if (_view != _PlayerView.cover && next == _PlayerView.cover) {
      final compactRect = _rectForKey(_compactCoverKey) ?? compactFallback;
      final dstRect = edgeToEdge ? edgeRect : (_lastStudioRect ?? fallbackStudioRect);
      _morphFromRect = compactRect;
      _morphToRect = dstRect;
      _morphFromRadius = 10.0;
      _morphToRadius = edgeToEdge
          ? 0.0
          : (playerStyle == 'vinyl' ? dstRect.width * 0.5 : (playerStyle == 'minimal' ? 20.0 : 22.0));
      _morphToEdge = edgeToEdge;
      setState(() {
        _view = next;
        _morphingCover = true;
      });
      _coverMorphCtrl.forward(from: 0.0);
    } else {
      setState(() => _view = next);
    }
  }

  void _animatePullSpringBack() {
    _springStartDy = _pullOffset.value;
    if (_springStartDy <= 0.5) {
      _pullOffset.value = 0.0;
      return;
    }
    _springBackCtrl.forward(from: 0.0);
  }

  @override
  void dispose() {
    _settleFallbackTimer?.cancel();
    _heartBurstTimer?.cancel();
    _vinylSpinCtrl.dispose();
    _coverMorphCtrl.dispose();
    _springBackCtrl.dispose();
    _pullOffset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // Select ONLY discrete metadata so FullPlayerScreen NEVER rebuilds on 200ms position ticks!
    final song = ref.watch(playerProvider.select((p) => p.current));
    final isPlaying = ref.watch(playerProvider.select((p) => p.playing));
    final isBuffering = ref.watch(playerProvider.select((p) => p.buffering));
    final shuffle = ref.watch(playerProvider.select((p) => p.shuffle));
    final repeat = ref.watch(playerProvider.select((p) => p.repeat));
    final nextSong = ref.watch(playerProvider.select(
      (p) => (p.index + 1 < p.queue.length) ? p.queue[p.index + 1] : null,
    ));
    final ctrl = ref.read(playerProvider.notifier);
    final libCtrl = ref.read(libraryProvider.notifier);
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));

    if (song == null) {
      return const Scaffold(
        backgroundColor: CadenzaColors.bg,
        body: SizedBox.shrink(),
      );
    }

    final liked = ref.watch(libraryProvider.select((l) => l.likedIds.contains(song.id)));
    final downloaded = ref.watch(libraryProvider.select((l) => l.downloadedIds.contains(song.id)));
    final downloading = ref.watch(libraryProvider.select((l) => l.downloadingIds.contains(song.id)));

    final pad = MediaQuery.of(context).padding;
    final screenH = MediaQuery.of(context).size.height;
    final playerStyle = ref.watch(themeSettingsProvider.select((t) => t.playerStyle));
    final oledMode = ref.watch(themeSettingsProvider.select((t) => t.oledMode));
    final coverColorTheming = ref.watch(themeSettingsProvider.select((t) => t.coverColorTheming));
    final edgeToEdge = playerStyle == 'edge' && ref.watch(appPrefsProvider.select((p) => p.edgeToEdgePlayer));

    if (_routeSettled && coverColorTheming && song.thumbnail.isNotEmpty && _lastAccentThumb != song.thumbnail) {
      _lastAccentThumb = song.thumbnail;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          ref.read(themeSettingsProvider.notifier).syncCoverAccent(song.thumbnail);
        }
      });
    }

    if (_routeSettled && playerStyle == 'vinyl' && isPlaying && _view == _PlayerView.cover) {
      if (!_vinylSpinCtrl.isAnimating) _vinylSpinCtrl.repeat();
    } else if (_vinylSpinCtrl.isAnimating) {
      _vinylSpinCtrl.stop();
    }

    final animBackdrop = ref.watch(themeSettingsProvider.select((t) => t.animatedBackdrop));
    final animCovers = ref.watch(themeSettingsProvider.select((t) => t.animatedCovers));
    final dataSaver = ref.watch(playbackPrefsProvider.select((p) => p.dataSaver));
    final showAnimCover = _routeSettled && animCovers && !dataSaver && _view == _PlayerView.cover;
    final Widget playerContent = RepaintBoundary(
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (playerStyle == 'minimal' && oledMode)
            const ColoredBox(color: Colors.black)
          else
            RepaintBoundary(
              child: WarpedBackdrop(
                imageUrl: song.thumbnail,
                playing: _routeSettled && !_modalSheetOpen && _view == _PlayerView.cover && isPlaying && animBackdrop && !dataSaver,
                fallbackAccent: accent,
              ),
            ),
          if (playerStyle == 'minimal')
            ColoredBox(color: Colors.black.withValues(alpha: oledMode ? 0.65 : 0.45)),
          // True Edge-to-Edge full-bleed artwork (exact port of phone_player.rs:255):
          // Razor-sharp from y=0 behind the status bar down to 54%, then smoothly melts out to 0% alpha!
          if (edgeToEdge && _view == _PlayerView.cover) ...[
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: (screenH * 0.64).clamp(340.0, 620.0),
              child: RepaintBoundary(
                child: Opacity(
                  opacity: _morphingCover ? 0.0 : 1.0,
                  child: ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) => const LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.white, Colors.white, Colors.transparent],
                      stops: [0.0, 0.54, 1.0],
                    ).createShader(bounds),
                    child: AnimatedScale(
                      scale: isPlaying ? 1.02 : 1.0,
                      duration: const Duration(milliseconds: 480),
                      curve: Curves.easeOutCubic,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _coverImage(song.thumbnail, accent),
                          if (showAnimCover)
                            AnimatedCoverOverlay(
                              key: ValueKey('edge-anim-${song.id}'),
                              song: song,
                              enabled: true,
                              playing: isPlaying,
                              preferTall: true,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // Light top scrim only under status bar icons so artwork stays vivid & crisp
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: pad.top + 56,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.42),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ],
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                // Top pull-down handle bar + 3-dot glass button (hidden in Zen Lyrics mode)
                if (!_zenLyrics)
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onVerticalDragUpdate: (d) {
                    if (_springBackCtrl.isAnimating) _springBackCtrl.stop();
                    _pullOffset.value = (_pullOffset.value + d.delta.dy).clamp(0.0, 360.0);
                  },
                  onVerticalDragEnd: (d) {
                    if (_pullOffset.value > 110 || (d.primaryVelocity ?? 0) > 600) {
                      _animatePullSpringBack();
                      _safePop();
                    } else {
                      _animatePullSpringBack();
                    }
                  },
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 6, 16, 8),
                        child: Row(
                          children: [
                            if (_view != _PlayerView.cover)
                              SpringTap(
                                pressedScale: 0.86,
                                onTap: () => _switchView(_PlayerView.cover),
                                child: const SizedBox(
                                  width: 42,
                                  height: 42,
                                  child: Center(
                                    child: Icon(Icons.keyboard_arrow_down_rounded, size: 28, color: Colors.white),
                                  ),
                                ),
                              )
                            else
                              const SizedBox(width: 42),
                            Expanded(
                              child: Center(
                                child: Container(
                                  width: 42,
                                  height: 4.5,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.48),
                                    borderRadius: BorderRadius.circular(3),
                                  ),
                                ),
                              ),
                            ),
                            GlassMorphTrigger(
                              builder: (ctx, anchor) => SpringTap(
                                pressedScale: 0.86,
                                onTap: () => _openSongMenuSheet(
                                  ctx,
                                  song,
                                  downloaded,
                                  downloading,
                                  accent,
                                  ctrl,
                                  libCtrl,
                                  morphAnchor: anchor,
                                ),
                                child: const SizedBox(
                                  width: 42,
                                  height: 42,
                                  child: Center(
                                    child: Icon(Icons.more_horiz_rounded, size: 24, color: Colors.white),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),

                    // Compact header when Lyrics or Queue is open (tapping cover smoothly morphs back to full cover!)
                    if (_view != _PlayerView.cover && !_zenLyrics)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
                        child: Row(
                          children: [
                            SpringTap(
                              pressedScale: 0.90,
                              onTap: () => _switchView(_PlayerView.cover),
                              child: Opacity(
                                opacity: _morphingCover ? 0.0 : 1.0,
                                child: ClipRRect(
                                  key: _compactCoverKey,
                                  borderRadius: BorderRadius.circular(10),
                                  child: SizedBox(
                                    width: 44,
                                    height: 44,
                                    child: _coverImage(song.thumbnail, accent, memCacheSize: 144),
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    song.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.fade,
                                    style: const TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: CadenzaColors.text,
                                    ),
                                  ),
                                  Text(
                                    song.artist,
                                    maxLines: 1,
                                    overflow: TextOverflow.fade,
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      color: CadenzaColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (_view == _PlayerView.lyrics) ...[
                              const SizedBox(width: 8),
                              Consumer(
                                builder: (_, sRef, _) {
                                  final pbOff = sRef.watch(
                                    playbackPrefsProvider.select((p) => p.effectiveLyricsOffsetMs(song.id)),
                                  );
                                  final thOff = sRef.watch(
                                    themeSettingsProvider.select((t) => t.lyricsOffsetMs),
                                  );
                                  final totalOff = pbOff + thOff;
                                  final subMode = sRef.watch(
                                    playbackPrefsProvider.select((p) => p.lyricsSubMode),
                                  );
                                  final active = _showLyricsSyncBar || totalOff != 0 || subMode != 'auto';
                                  final pillText = totalOff != 0
                                      ? '${totalOff > 0 ? '+' : ''}${totalOff}ms'
                                      : 'Sync';
                                  return SpringTap(
                                    pressedScale: 0.90,
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      setState(() => _showLyricsSyncBar = !_showLyricsSyncBar);
                                    },
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 200),
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: active
                                            ? accent.withValues(alpha: 0.22)
                                            : Colors.white.withValues(alpha: 0.10),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: active
                                              ? accent.withValues(alpha: 0.55)
                                              : Colors.white.withValues(alpha: 0.14),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(
                                            Icons.tune_rounded,
                                            size: 13,
                                            color: active ? accent : Colors.white,
                                          ),
                                          const SizedBox(width: 4),
                                          Text(
                                            pillText,
                                            style: TextStyle(
                                              fontSize: 11,
                                              fontWeight: FontWeight.w700,
                                              color: active ? accent : Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(width: 6),
                              Consumer(
                                builder: (_, fRef, _) {
                                  final font = fRef.watch(themeSettingsProvider.select((t) => t.lyricsFont));
                                  final label = switch (font) {
                                    'serif' => 'Serif',
                                    'mono' => 'Mono',
                                    _ => 'Sans',
                                  };
                                  return SpringTap(
                                    pressedScale: 0.90,
                                    onTap: () {
                                      HapticFeedback.selectionClick();
                                      final next = switch (font) {
                                        'sans' => 'serif',
                                        'serif' => 'mono',
                                        _ => 'sans',
                                      };
                                      fRef.read(themeSettingsProvider.notifier).setLyricsFont(next);
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.10),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                      ),
                                      child: Text(
                                        label,
                                        style: const TextStyle(
                                          fontSize: 11,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              const SizedBox(width: 6),
                              SpringTap(
                                pressedScale: 0.90,
                                onTap: () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _zenLyrics = true;
                                    _showLyricsSyncBar = false;
                                  });
                                },
                                child: Container(
                                  padding: const EdgeInsets.all(7),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.10),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                  ),
                                  child: const Icon(Icons.center_focus_weak_rounded, size: 16, color: Colors.white),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    if (_view == _PlayerView.lyrics && !_zenLyrics)
                      AnimatedSize(
                        duration: const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        child: _showLyricsSyncBar
                            ? Padding(
                                padding: const EdgeInsets.fromLTRB(24, 0, 24, 10),
                                child: Consumer(
                                  builder: (_, sRef, _) {
                                    final pbCtrl = sRef.read(playbackPrefsProvider.notifier);
                                    final tCtrl = sRef.read(themeSettingsProvider.notifier);
                                    final pbOff = sRef.watch(
                                      playbackPrefsProvider.select((p) => p.effectiveLyricsOffsetMs(song.id)),
                                    );
                                    final thOff = sRef.watch(
                                      themeSettingsProvider.select((t) => t.lyricsOffsetMs),
                                    );
                                    final totalOff = (pbOff + thOff).clamp(-5000, 5000);
                                    final subMode = sRef.watch(
                                      playbackPrefsProvider.select((p) => p.lyricsSubMode),
                                    );
                                    final offsetText = totalOff >= 0 ? '+${totalOff}ms' : '${totalOff}ms';
                                    final (subLabel, subIcon) = switch (subMode) {
                                      'translation' => ('Translate', Icons.translate_rounded),
                                      'romanize' => ('Romanize', Icons.abc_rounded),
                                      'off' => ('Off', Icons.subtitles_off_outlined),
                                      _ => ('Auto', Icons.subtitles_outlined),
                                    };
                                    final nextSubMode = switch (subMode) {
                                      'auto' => 'translation',
                                      'translation' => 'off',
                                      _ => 'auto',
                                    };
                                    return Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(alpha: 0.09),
                                        borderRadius: BorderRadius.circular(14),
                                        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                      ),
                                      child: Row(
                                        children: [
                                          SpringTap(
                                            pressedScale: 0.90,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              if (thOff != 0) tCtrl.setLyricsOffsetMs(0);
                                              pbCtrl.setLyricsOffsetMs(totalOff - 250, songId: song.id);
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                              decoration: BoxDecoration(
                                                color: Colors.white.withValues(alpha: 0.08),
                                                borderRadius: BorderRadius.circular(9),
                                              ),
                                              child: const Text(
                                                '-250ms',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          SpringTap(
                                            pressedScale: 0.92,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              if (thOff != 0) tCtrl.setLyricsOffsetMs(0);
                                              pbCtrl.setLyricsOffsetMs(0, songId: song.id);
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                              decoration: BoxDecoration(
                                                color: totalOff != 0
                                                    ? accent.withValues(alpha: 0.24)
                                                    : Colors.white.withValues(alpha: 0.06),
                                                borderRadius: BorderRadius.circular(9),
                                                border: Border.all(
                                                  color: totalOff != 0
                                                      ? accent.withValues(alpha: 0.55)
                                                      : Colors.white.withValues(alpha: 0.10),
                                                ),
                                              ),
                                              child: Text(
                                                offsetText,
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w800,
                                                  color: totalOff != 0 ? accent : Colors.white.withValues(alpha: 0.85),
                                                ),
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          SpringTap(
                                            pressedScale: 0.90,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              if (thOff != 0) tCtrl.setLyricsOffsetMs(0);
                                              pbCtrl.setLyricsOffsetMs(totalOff + 250, songId: song.id);
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                                              decoration: BoxDecoration(
                                                color: Colors.white.withValues(alpha: 0.08),
                                                borderRadius: BorderRadius.circular(9),
                                              ),
                                              child: const Text(
                                                '+250ms',
                                                style: TextStyle(
                                                  fontSize: 11,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ),
                                          const Spacer(),
                                          SpringTap(
                                            pressedScale: 0.92,
                                            onTap: () {
                                              HapticFeedback.selectionClick();
                                              pbCtrl.setLyricsSubMode(nextSubMode);
                                            },
                                            child: Container(
                                              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                                              decoration: BoxDecoration(
                                                color: subMode != 'off'
                                                    ? accent.withValues(alpha: 0.20)
                                                    : Colors.white.withValues(alpha: 0.07),
                                                borderRadius: BorderRadius.circular(9),
                                                border: Border.all(
                                                  color: subMode != 'off'
                                                      ? accent.withValues(alpha: 0.50)
                                                      : Colors.white.withValues(alpha: 0.12),
                                                ),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    subIcon,
                                                    size: 13,
                                                    color: subMode != 'off' ? accent : Colors.white.withValues(alpha: 0.72),
                                                  ),
                                                  const SizedBox(width: 5),
                                                  Text(
                                                    subLabel,
                                                    style: TextStyle(
                                                      fontSize: 11,
                                                      fontWeight: FontWeight.w700,
                                                      color: subMode != 'off' ? accent : Colors.white.withValues(alpha: 0.78),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    );
                                  },
                                ),
                              )
                            : const SizedBox.shrink(),
                      ),
                    if (_zenLyrics)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 8, 20, 4),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            SpringTap(
                              pressedScale: 0.90,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                setState(() => _zenLyrics = false);
                              },
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                                ),
                                child: const Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(Icons.close_fullscreen_rounded, size: 13, color: Colors.white),
                                    SizedBox(width: 5),
                                    Text(
                                      'Exit Zen',
                                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                    // Main center stage: Cover / Lyrics / Queue (isolated RepaintBoundary for locked 60/120fps)
                    Expanded(
                      child: AnimatedSwitcher(
                        duration: const Duration(milliseconds: 220),
                        switchInCurve: Curves.easeOutCubic,
                        switchOutCurve: Curves.easeInCubic,
                        child: switch (_view) {
                          _PlayerView.cover => RepaintBoundary(
                              key: const ValueKey('stage-cover'),
                              child: _buildCoverStage(song, liked, downloaded, downloading, accent, libCtrl),
                            ),
                          _PlayerView.lyrics => RepaintBoundary(
                              key: const ValueKey('stage-lyrics'),
                              child: _buildLyricsStage(song, accent, ctrl),
                            ),
                          _PlayerView.queue => RepaintBoundary(
                              key: const ValueKey('stage-queue'),
                              child: _buildQueueStage(ctrl, accent),
                            ),
                        },
                      ),
                    ),

                    // Seekbar (isolated Consumer) + Rounded-Square Glass Transport Controls (hidden in Zen Lyrics mode)
                    if (!_zenLyrics)
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 24),
                      child: Column(
                        children: [
                          _IsolatedPlayerSeekbar(
                            songId: song.id,
                            playing: isPlaying,
                            onSeek: ctrl.seek,
                          ),
                          const SizedBox(height: 14),
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              SpringTap(
                                pressedScale: 0.84,
                                onTap: ctrl.toggleShuffle,
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Icon(
                                    Icons.shuffle_rounded,
                                    size: 22,
                                    color: shuffle ? accent : CadenzaColors.textSecondary,
                                  ),
                                ),
                              ),
                              SkipNudgeButton(
                                direction: -1.0,
                                onTap: ctrl.previous,
                                child: const SizedBox(
                                  width: 54,
                                  height: 54,
                                  child: Center(
                                    child: Icon(Icons.fast_rewind_rounded, size: 34, color: Colors.white),
                                  ),
                                ),
                              ),
                              SpringTap(
                                pressedScale: 0.86,
                                onTap: ctrl.togglePlay,
                                child: SizedBox(
                                  width: 66,
                                  height: 66,
                                  child: Center(
                                    child: isBuffering
                                        ? const SizedBox(
                                            width: 28,
                                            height: 28,
                                            child: CircularProgressIndicator(strokeWidth: 2.6, color: Colors.white),
                                          )
                                        : Icon(
                                            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                            size: 46,
                                            color: Colors.white,
                                          ),
                                  ),
                                ),
                              ),
                              SkipNudgeButton(
                                direction: 1.0,
                                onTap: ctrl.next,
                                child: const SizedBox(
                                  width: 54,
                                  height: 54,
                                  child: Center(
                                    child: Icon(Icons.fast_forward_rounded, size: 34, color: Colors.white),
                                  ),
                                ),
                              ),
                              SpringTap(
                                pressedScale: 0.84,
                                onTap: ctrl.cycleRepeat,
                                child: Padding(
                                  padding: const EdgeInsets.all(10),
                                  child: Icon(
                                    repeat == RepeatKind.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                                    size: 22,
                                    color: repeat != RepeatKind.off ? accent : CadenzaColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),

                    // Exact Mobile Bottom Row: swipe up anywhere here for Lyrics, swipe down to return to Main Player
                    if (!_zenLyrics)
                    GestureDetector(
                      behavior: HitTestBehavior.translucent,
                      onVerticalDragEnd: (d) {
                        final v = d.primaryVelocity ?? 0;
                        if (v < -300 && _view != _PlayerView.lyrics) {
                          HapticFeedback.selectionClick();
                          _switchView(_PlayerView.lyrics);
                        } else if (v > 300 && _view != _PlayerView.cover) {
                          HapticFeedback.selectionClick();
                          _switchView(_PlayerView.cover);
                        }
                      },
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(22, 18, 22, (pad.bottom + 14).clamp(24.0, 44.0)),
                        child: Row(
                          children: [
                            Expanded(
                              child: SpringTap(
                                pressedScale: 0.96,
                                onTap: () => _switchView(
                                  _view == _PlayerView.queue ? _PlayerView.cover : _PlayerView.queue,
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 10),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.queue_music_rounded,
                                        size: 18,
                                        color: _view == _PlayerView.queue
                                            ? accent
                                            : Colors.white.withValues(alpha: 0.72),
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: Text(
                                          nextSong != null
                                              ? 'Next: ${nextSong.title} · ${nextSong.artist}'
                                              : 'Up next · Queue',
                                          maxLines: 1,
                                          overflow: TextOverflow.fade,
                                          style: TextStyle(
                                            fontSize: 13,
                                            fontWeight: FontWeight.w600,
                                            color: _view == _PlayerView.queue
                                                ? accent
                                                : Colors.white.withValues(alpha: 0.80),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Consumer(
                              builder: (_, cRef, _) {
                                final isRemote = cRef.watch(connectProvider.select((c) => c.isPlayingRemotely));
                                return GlassMorphTrigger(
                                  builder: (ctx, anchor) => SpringTap(
                                    pressedScale: 0.86,
                                    onTap: () => _openConnectDevicesSheet(ctx, accent, morphAnchor: anchor),
                                    child: SizedBox(
                                      width: 42,
                                      height: 42,
                                      child: Center(
                                        child: Icon(
                                          Icons.devices_rounded,
                                          size: 21,
                                          color: isRemote ? accent : Colors.white.withValues(alpha: 0.84),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              },
                            ),
                            const SizedBox(width: 2),
                            SpringTap(
                              pressedScale: 0.86,
                              onTap: () => _switchView(
                                _view == _PlayerView.lyrics ? _PlayerView.cover : _PlayerView.lyrics,
                              ),
                              onLongPress: () => _openLyricsEngineSheet(context, song, accent),
                              child: SizedBox(
                                width: 44,
                                height: 44,
                                child: Center(
                                  child: CadenzaIcon(
                                    CadenzaIcons.lyrics,
                                    size: 22,
                                    color: _view == _PlayerView.lyrics ? accent : Colors.white.withValues(alpha: 0.86),
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
              ],
            ),
          ),
          if (_morphingCover && _morphFromRect != null && _morphToRect != null)
            AnimatedBuilder(
              animation: _coverMorphCtrl,
              builder: (_, _) {
                final t = CadenzaCurves.ios.transform(_coverMorphCtrl.value);
                final rect = Rect.lerp(_morphFromRect!, _morphToRect!, t)!;
                final r = _morphFromRadius + (_morphToRadius - _morphFromRadius) * t;
                final expandingToCover = _view == _PlayerView.cover;
                final edgeMelt = _morphToEdge ? (expandingToCover ? t : (1.0 - t)) : 0.0;

                if (playerStyle == 'vinyl') {
                  // Full vinyl platter smoothly glides and settles onto the center turntable (like placing a real LP)
                  final vinylVis = expandingToCover ? t : (1.0 - t);
                  final dropLift = expandingToCover ? (1.0 + 0.07 * math.sin(t * math.pi)) : 1.0;
                  final labelFrac = 1.0 - 0.56 * vinylVis; // 1.0 at compact header -> 0.44 label on full platter
                  final side = rect.width;
                  return Positioned.fromRect(
                    rect: rect,
                    child: IgnorePointer(
                      child: Transform.scale(
                        scale: dropLift,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            if (vinylVis > 0.02)
                              Opacity(
                                opacity: vinylVis.clamp(0.0, 1.0),
                                child: Container(
                                  width: side,
                                  height: side,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    boxShadow: [
                                      BoxShadow(
                                        color: Colors.black.withValues(alpha: 0.65 * vinylVis),
                                        blurRadius: 34 * dropLift,
                                        offset: Offset(0, 16 * dropLift),
                                      ),
                                    ],
                                  ),
                                  child: CustomPaint(
                                    size: Size(side, side),
                                    painter: const _RealisticVinylPainter(staticSheenOnly: false),
                                  ),
                                ),
                              ),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(r.clamp(0.0, side * 0.5)),
                              child: SizedBox(
                                width: side * labelFrac,
                                height: side * labelFrac,
                                child: _coverImage(song.thumbnail, accent),
                              ),
                            ),
                            if (vinylVis > 0.02)
                              Opacity(
                                opacity: vinylVis.clamp(0.0, 1.0),
                                child: CustomPaint(
                                  size: Size(side, side),
                                  painter: const _RealisticVinylPainter(staticSheenOnly: true),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  );
                }

                Widget art = ClipRRect(
                  borderRadius: BorderRadius.circular(r.clamp(0.0, 40.0)),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _coverImage(song.thumbnail, accent),
                      if (animCovers && !dataSaver)
                        AnimatedCoverOverlay(
                          key: ValueKey('morph-anim-${song.id}'),
                          song: song,
                          enabled: true,
                          playing: isPlaying,
                          preferTall: edgeToEdge,
                        ),
                    ],
                  ),
                );
                if (edgeMelt > 0.01) {
                  art = ShaderMask(
                    blendMode: BlendMode.dstIn,
                    shaderCallback: (bounds) => LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        Colors.white,
                        Colors.white,
                        Colors.white.withValues(alpha: (1.0 - edgeMelt).clamp(0.0, 1.0)),
                      ],
                      stops: const [0.0, 0.54, 1.0],
                    ).createShader(bounds),
                    child: art,
                  );
                }
                return Positioned.fromRect(
                  rect: rect,
                  child: IgnorePointer(child: art),
                );
              },
            ),
        ],
      ),
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ValueListenableBuilder<double>(
        valueListenable: _pullOffset,
        child: playerContent,
        builder: (_, dy, child) => Transform.translate(
          offset: Offset(0, dy),
          child: ClipRRect(
            borderRadius: BorderRadius.vertical(
              top: Radius.circular(dy > 0.5 ? (dy * 0.35).clamp(0.0, 32.0) : 0.0),
            ),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _buildCoverStage(
    SongItem song,
    bool liked,
    bool downloaded,
    bool downloading,
    Color accent,
    LibraryController libCtrl,
  ) {
    final playerStyle = ref.watch(themeSettingsProvider.select((t) => t.playerStyle));
    final edgeToEdge = playerStyle == 'edge' && ref.watch(appPrefsProvider.select((p) => p.edgeToEdgePlayer));
    final isPlaying = ref.watch(playerProvider.select((p) => p.playing));
    final playerCtrl = ref.read(playerProvider.notifier);

    return GestureDetector(
      key: const ValueKey('cover'),
      behavior: HitTestBehavior.translucent,
      onDoubleTap: () {
        HapticFeedback.mediumImpact();
        if (!liked) {
          libCtrl.toggleLike(song);
        }
        _heartBurstTimer?.cancel();
        setState(() => _heartBurstVisible = true);
        _heartBurstTimer = Timer(const Duration(milliseconds: 680), () {
          if (mounted) setState(() => _heartBurstVisible = false);
        });
      },
      onHorizontalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (v < -340) {
          HapticFeedback.mediumImpact();
          playerCtrl.next();
        } else if (v > 340) {
          HapticFeedback.mediumImpact();
          playerCtrl.previous();
        }
      },
      onVerticalDragStart: (_) {
        if (_springBackCtrl.isAnimating) _springBackCtrl.stop();
      },
      onVerticalDragUpdate: (d) {
        final next = _pullOffset.value + d.delta.dy;
        if (next > 0 || _pullOffset.value > 0) {
          _pullOffset.value = next.clamp(0.0, 420.0);
        }
      },
      onVerticalDragEnd: (d) {
        final v = d.primaryVelocity ?? 0;
        if (_pullOffset.value > 110 || (_pullOffset.value > 20 && v > 520)) {
          _animatePullSpringBack();
          _safePop();
        } else if (_pullOffset.value <= 4 && v < -300) {
          HapticFeedback.selectionClick();
          _switchView(_PlayerView.lyrics);
        } else {
          _animatePullSpringBack();
        }
      },
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 24),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
          if (playerStyle == 'vinyl') ...[
            Expanded(
              child: LayoutBuilder(
                builder: (ctx, box) {
                  final maxSide = (box.maxHeight - 14).clamp(180.0, 300.0);
                  final side = maxSide < box.maxWidth ? maxSide : box.maxWidth;
                  final labelSide = side * 0.44;
                  return Center(
                    child: Opacity(
                      opacity: _morphingCover ? 0.0 : 1.0,
                      child: AnimatedScale(
                        scale: isPlaying ? 1.0 : 0.92,
                        duration: const Duration(milliseconds: 380),
                        curve: Curves.easeOutCubic,
                        child: SizedBox(
                          key: _studioCoverKey,
                          width: side,
                          height: side,
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              // Deep physical drop shadow under the 180g platter
                              Container(
                                width: side,
                                height: side,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: Colors.black.withValues(alpha: isPlaying ? 0.72 : 0.45),
                                      blurRadius: isPlaying ? 40 : 22,
                                      offset: Offset(0, isPlaying ? 16 : 9),
                                    ),
                                  ],
                                ),
                              ),
                              // Rotating grooved vinyl + center album label
                              RepaintBoundary(
                                child: AnimatedBuilder(
                                  animation: _vinylSpinCtrl,
                                  builder: (_, child) => Transform.rotate(
                                    angle: _vinylSpinCtrl.value * math.pi * 2.0,
                                    child: child,
                                  ),
                                  child: SizedBox(
                                    width: side,
                                    height: side,
                                    child: Stack(
                                      alignment: Alignment.center,
                                      children: [
                                        CustomPaint(
                                          size: Size(side, side),
                                          painter: const _RealisticVinylPainter(staticSheenOnly: false),
                                        ),
                                        ClipOval(
                                          child: SizedBox(
                                            width: labelSide,
                                            height: labelSide,
                                            child: _coverImage(song.thumbnail, accent, memCacheSize: 360),
                                          ),
                                        ),
                                        Container(
                                          width: labelSide,
                                          height: labelSide,
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            border: Border.all(
                                              color: Colors.black.withValues(alpha: 0.45),
                                              width: 1.5,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                              // Fixed anisotropic studio light reflection over the spinning grooves
                              IgnorePointer(
                                child: CustomPaint(
                                  size: Size(side, side),
                                  painter: const _RealisticVinylPainter(staticSheenOnly: true),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ] else if (playerStyle == 'minimal') ...[
            Expanded(
              child: Center(
                child: Opacity(
                  opacity: _morphingCover ? 0.0 : 1.0,
                  child: AnimatedScale(
                    scale: isPlaying ? 1.0 : 0.92,
                    duration: const Duration(milliseconds: 340),
                    curve: Curves.easeOutCubic,
                    child: Container(
                      key: _studioCoverKey,
                      width: 124,
                      height: 124,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.48),
                            blurRadius: 28,
                            offset: const Offset(0, 12),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(20),
                        child: _coverImage(song.thumbnail, accent),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(height: 8),
          ] else if (!edgeToEdge) ...[
            Expanded(
              child: LayoutBuilder(
                builder: (ctx, box) {
                  final maxSide = (box.maxHeight - 16).clamp(160.0, 300.0);
                  final side = maxSide < box.maxWidth ? maxSide : box.maxWidth;
                  return Center(
                    child: Opacity(
                      opacity: _morphingCover ? 0.0 : 1.0,
                      child: AnimatedScale(
                        scale: isPlaying ? 1.0 : 0.90,
                        duration: const Duration(milliseconds: 360),
                        curve: Curves.easeOutCubic,
                        child: AnimatedContainer(
                          key: _studioCoverKey,
                          duration: const Duration(milliseconds: 360),
                          curve: Curves.easeOutCubic,
                          width: side,
                          height: side,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: isPlaying ? 0.52 : 0.28),
                                blurRadius: isPlaying ? 34 : 18,
                                offset: Offset(0, isPlaying ? 14 : 8),
                              ),
                            ],
                          ),
                          child: CoverAmbientShadow(
                            tint: accent,
                            playing: isPlaying,
                            borderRadius: 22,
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(22),
                              child: Stack(
                                fit: StackFit.expand,
                                children: [
                                  _coverImage(song.thumbnail, accent),
                                  if (_routeSettled &&
                                      ref.watch(themeSettingsProvider.select((t) => t.animatedCovers)) &&
                                      !ref.watch(playbackPrefsProvider.select((p) => p.dataSaver)))
                                    AnimatedCoverOverlay(
                                      key: ValueKey('sq-anim-${song.id}'),
                                      song: song,
                                      enabled: true,
                                      playing: isPlaying,
                                      preferTall: false,
                                    ),
                                  IgnorePointer(
                                    child: Center(
                                      child: AnimatedScale(
                                        scale: _heartBurstVisible ? 1.12 : 0.4,
                                        duration: const Duration(milliseconds: 260),
                                        curve: Curves.easeOutBack,
                                        child: AnimatedOpacity(
                                          opacity: _heartBurstVisible ? 1.0 : 0.0,
                                          duration: const Duration(milliseconds: 220),
                                          child: Container(
                                            padding: const EdgeInsets.all(20),
                                            decoration: BoxDecoration(
                                              shape: BoxShape.circle,
                                              color: Colors.black.withValues(alpha: 0.45),
                                              border: Border.all(color: Colors.white.withValues(alpha: 0.25)),
                                            ),
                                            child: Icon(Icons.favorite_rounded, size: 46, color: accent),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 8),
          ] else
            const Spacer(),

          // Live 60fps smooth-filling 2-line karaoke lyric ticker (fully isolated Consumer -> zero parent rebuilds)
          Consumer(
            builder: (_, cRef, _) {
              final lyricsRes = cRef.watch(songLyricsProvider(song)).asData?.value;
              if (lyricsRes == null || !lyricsRes.synced || lyricsRes.lines.isEmpty) {
                return const SizedBox.shrink();
              }
              final pos = cRef.watch(playerProvider.select((p) => p.position));
              final playing = cRef.watch(playerProvider.select((p) => p.playing));
              final speed = cRef.watch(audioLabProvider.select((a) => a.playbackSpeed));
              final pbOffsetMs = cRef.watch(
                playbackPrefsProvider.select((p) => p.effectiveLyricsOffsetMs(song.id)),
              );
              final themeOffsetMs = cRef.watch(
                themeSettingsProvider.select((t) => t.lyricsOffsetMs),
              );
              final int offsetMs = pbOffsetMs + themeOffsetMs;
              final highBloom = cRef.watch(themeSettingsProvider.select((t) => t.highBloom));
              return RepaintBoundary(
                child: SpringTap(
                  pressedScale: 0.98,
                  onTap: () => _switchView(_PlayerView.lyrics),
                  child: Padding(
                    padding: const EdgeInsets.only(bottom: 16),
                    child: _InlineKaraokeTicker(
                      lyrics: lyricsRes,
                      position: pos,
                      playing: _routeSettled && playing,
                      speed: speed,
                      offsetMs: offsetMs,
                      bloom: highBloom,
                      accent: accent,
                    ),
                  ),
                ),
              );
            },
          ),

          // Tappable Title (opens Album/Single) + tappable Artist (opens Artist Profile) + Glass Heart
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      SpringTap(
                        pressedScale: 0.985,
                        onTap: () => _navigateToAlbum(context, song),
                        child: _MarqueeText(
                          text: song.title,
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.w800,
                            color: CadenzaColors.text,
                            letterSpacing: -0.45,
                          ),
                        ),
                      ),
                      const SizedBox(height: 3),
                      Row(
                        children: [
                          Flexible(
                            child: SpringTap(
                              pressedScale: 0.985,
                              onTap: () => _navigateToArtist(context, song),
                              child: Text(
                                song.artist,
                                maxLines: 1,
                                overflow: TextOverflow.fade,
                                style: TextStyle(
                                  fontSize: 15.5,
                                  color: Colors.white.withValues(alpha: 0.68),
                                ),
                              ),
                            ),
                          ),
                          Consumer(
                            builder: (_, cRef, _) {
                              final codec = cRef.watch(playerProvider.select((p) => p.codec));
                              if (codec == null || codec.isEmpty) return const SizedBox.shrink();
                              final isLossless = codec.contains('FLAC') || codec == 'ALAC' || codec == 'WAV';
                              final fg = isLossless ? accent : Colors.white.withValues(alpha: 0.84);
                              final bg = isLossless
                                  ? accent.withValues(alpha: 0.22)
                                  : Colors.white.withValues(alpha: 0.10);
                              final border = isLossless
                                  ? accent.withValues(alpha: 0.55)
                                  : Colors.white.withValues(alpha: 0.26);
                              return Padding(
                                padding: const EdgeInsets.only(left: 8),
                                child: SpringTap(
                                  pressedScale: 0.90,
                                  onTap: () => _openAudioQualitySheet(context, codec, accent),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                    decoration: BoxDecoration(
                                      color: bg,
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(color: border, width: 1),
                                    ),
                                    child: Text(
                                      codec,
                                      style: TextStyle(
                                        fontSize: 9.5,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.6,
                                        color: fg,
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                          Consumer(
                            builder: (_, jRef, _) {
                              final jam = jRef.watch(jamProvider);
                              if (!jam.isActive) return const SizedBox.shrink();
                              return Padding(
                                padding: const EdgeInsets.only(left: 6),
                                child: SpringTap(
                                  pressedScale: 0.90,
                                  onTap: () => showJamSheet(context, ref),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                                    decoration: BoxDecoration(
                                      color: CadenzaColors.emerald.withValues(alpha: 0.18),
                                      borderRadius: BorderRadius.circular(6),
                                      border: Border.all(
                                        color: CadenzaColors.emerald.withValues(alpha: 0.48),
                                        width: 1,
                                      ),
                                    ),
                                    child: Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(Icons.circle, size: 6, color: CadenzaColors.emerald),
                                        const SizedBox(width: 4),
                                        Text(
                                          'JAM · ${jam.listenerCount}',
                                          style: const TextStyle(
                                            fontSize: 9.5,
                                            fontWeight: FontWeight.w800,
                                            letterSpacing: 0.5,
                                            color: CadenzaColors.emerald,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ],
                      ),
                      // Up Next translucent peek pill (tapping slides open Queue)
                      Consumer(
                        builder: (_, qRef, _) {
                          final next = qRef.watch(
                            playerProvider.select((p) => (p.index + 1 < p.queue.length) ? p.queue[p.index + 1] : null),
                          );
                          if (next == null) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 8),
                            child: SpringTap(
                              pressedScale: 0.98,
                              onTap: () => _switchView(_PlayerView.queue),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Text(
                                      'UP NEXT',
                                      style: TextStyle(
                                        fontSize: 9.0,
                                        fontWeight: FontWeight.w800,
                                        letterSpacing: 0.7,
                                        color: accent,
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Flexible(
                                      child: Text(
                                        next.title,
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.fade,
                                        style: TextStyle(
                                          fontSize: 11.0,
                                          fontWeight: FontWeight.w600,
                                          color: Colors.white.withValues(alpha: 0.80),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 3),
                                    Icon(Icons.chevron_right_rounded, size: 13, color: Colors.white.withValues(alpha: 0.45)),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                SpringTap(
                  pressedScale: 0.84,
                  onTap: () => libCtrl.toggleLike(song),
                  child: SizedBox(
                    width: 44,
                    height: 44,
                    child: Center(child: AnimatedLikeIcon(liked: liked, accent: accent, size: 24)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
      ),
    );
  }

  void _openAudioQualitySheet(BuildContext context, String codec, Color accent) {
    HapticFeedback.selectionClick();
    final upper = codec.toUpperCase();
    final isLossless = upper.contains('FLAC') || upper == 'ALAC' || upper == 'WAV';
    final specLine = isLossless
        ? 'Lossless PCM · Up to 24-bit / 96 kHz'
        : upper.contains('OPUS')
            ? 'Opus Audio · 160–256 kbps · 48 kHz'
            : 'AAC-LC Stream · 256 kbps · 44.1 kHz';

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Consumer(
        builder: (_, sRef, _) {
          final lab = sRef.watch(audioLabProvider);
          final labCtrl = sRef.read(audioLabProvider.notifier);
          final options = const <(String, String, String)>[
            ('auto', 'Auto', 'Fast start, adapts to network'),
            ('high', 'High', '256 kbps AAC / Opus'),
            ('lossless', 'Lossless', 'FLAC Hi-Res when available'),
          ];
          return Padding(
            padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
            child: GlassSurface(
              borderRadius: 24,
              forceBlur: true,
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: SafeArea(
                top: false,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 38,
                        height: 4,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.30),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: isLossless ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: isLossless ? accent.withValues(alpha: 0.55) : Colors.white.withValues(alpha: 0.24),
                            ),
                          ),
                          child: Text(
                            upper,
                            style: TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 0.6,
                              color: isLossless ? accent : Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            specLine,
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    // Mini Audiophile Signal Path card
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                      ),
                      child: Row(
                        children: [
                          Icon(Icons.graphic_eq_rounded, size: 15, color: isLossless ? accent : Colors.white70),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              'Signal: $upper → ${lab.eightDEnabled ? '8D Spatial' : (lab.playbackSpeed != 1.0 ? '${lab.playbackSpeed.toStringAsFixed(2)}x' : 'Direct DSP')} → Device Output',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.fade,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white.withValues(alpha: 0.80),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'STREAM QUALITY',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 0.9,
                        color: Colors.white.withValues(alpha: 0.55),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        for (var i = 0; i < options.length; i++) ...[
                          if (i > 0) const SizedBox(width: 8),
                          Expanded(
                            child: SpringTap(
                              pressedScale: 0.94,
                              onTap: () {
                                HapticFeedback.selectionClick();
                                labCtrl.setAudioQuality(options[i].$1);
                              },
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 200),
                                padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 8),
                                decoration: BoxDecoration(
                                  color: lab.audioQuality == options[i].$1
                                      ? accent.withValues(alpha: 0.22)
                                      : Colors.white.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(13),
                                  border: Border.all(
                                    color: lab.audioQuality == options[i].$1
                                        ? accent.withValues(alpha: 0.65)
                                        : Colors.white.withValues(alpha: 0.10),
                                  ),
                                ),
                                child: Column(
                                  children: [
                                    Text(
                                      options[i].$2,
                                      style: TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.w700,
                                        color: lab.audioQuality == options[i].$1 ? accent : Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      options[i].$3,
                                      maxLines: 1,
                                      overflow: TextOverflow.fade,
                                      textAlign: TextAlign.center,
                                      style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.white.withValues(alpha: 0.58),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildLyricsStage(SongItem song, Color accent, PlayerController ctrl) {
    final asyncLyrics = ref.watch(songLyricsProvider(song));
    return asyncLyrics.when(
      loading: () => Center(
        key: const ValueKey('lyrics-load'),
        child: CircularProgressIndicator(color: accent, strokeWidth: 2.4),
      ),
      error: (_, _) => const Center(
        key: ValueKey('lyrics-err'),
        child: Text('Couldn’t load lyrics.', style: TextStyle(color: CadenzaColors.textSecondary)),
      ),
      data: (res) {
        if (res == null || res.lines.isEmpty) {
          return const Center(
            key: ValueKey('lyrics-none'),
            child: Text('No lyrics found for this track.', style: TextStyle(color: CadenzaColors.textSecondary)),
          );
        }
        return Consumer(
          key: ValueKey('lyrics-${song.id}'),
          builder: (_, cRef, _) {
            final pos = cRef.watch(playerProvider.select((p) => p.position));
            final playing = cRef.watch(playerProvider.select((p) => p.playing));
            final speed = cRef.watch(audioLabProvider.select((a) => a.playbackSpeed));
            return SyncedLyricsView(
              song: song,
              lyrics: res,
              position: pos,
              playing: playing,
              speed: speed,
              accent: accent,
              onSeek: ctrl.seek,
            );
          },
        );
      },
    );
  }

  Future<void> _openSaveQueueDialog(List<SongItem> queue, Color accent) async {
    if (queue.isEmpty) return;
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final nameCtrl = TextEditingController(text: 'Queue · ${months[now.month - 1]} ${now.day}');
    final savedName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF141824),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Save Queue as Playlist', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Saves ${queue.length} track${queue.length == 1 ? '' : 's'} to your library and syncs across devices.',
              style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: nameCtrl,
              autofocus: true,
              style: const TextStyle(color: Colors.white),
              decoration: InputDecoration(
                hintText: 'Playlist name',
                filled: true,
                fillColor: Colors.white.withValues(alpha: 0.07),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide.none,
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel', style: TextStyle(color: CadenzaColors.textSecondary)),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: const Color(0xFF0B0D12)),
            onPressed: () => Navigator.of(ctx).pop(nameCtrl.text.trim()),
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
    nameCtrl.dispose();
    if (savedName == null || savedName.isEmpty || !mounted) return;
    await ref.read(libraryProvider.notifier).saveQueueAsPlaylist(savedName, queue);
    ref.read(toastProvider.notifier).show('Saved "$savedName" (${queue.length} tracks)');
  }

  Widget _buildQueueStage(PlayerController ctrl, Color accent) {
    final current = ref.watch(playerProvider.select((p) => p.current));
    final playing = ref.watch(playerProvider.select((p) => p.playing));
    final queue = ref.watch(playerProvider.select((p) => p.queue));
    final index = ref.watch(playerProvider.select((p) => p.index));
    final shuffle = ref.watch(playerProvider.select((p) => p.shuffle));
    final repeat = ref.watch(playerProvider.select((p) => p.repeat));
    final upNext = index + 1 < queue.length ? queue.sublist(index + 1) : const <SongItem>[];
    final upNextSecs = upNext.fold<int>(0, (sum, s) => sum + (s.durationSecs ?? 0));
    final upNextMeta = upNext.isEmpty
        ? ''
        : () {
            final mins = upNextSecs ~/ 60;
            final hrs = mins ~/ 60;
            final remM = mins % 60;
            final durStr = upNextSecs <= 0
                ? ''
                : (hrs > 0 ? ' · ${hrs}h ${remM}m' : ' · ${mins}m');
            return '${upNext.length} ${upNext.length == 1 ? 'track' : 'tracks'}$durStr';
          }();
    return ReorderableListView.builder(
      key: const ValueKey('queue'),
      cacheExtent: 600,
      padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
      header: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (current != null) ...[
            Row(
              children: [
                const Text(
                  'NOW PLAYING',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 1.0,
                    color: CadenzaColors.textSecondary,
                  ),
                ),
                const SizedBox(width: 6),
                Container(
                  width: 6,
                  height: 6,
                  decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                ),
                const SizedBox(width: 5),
                Text(
                  playing ? 'Playing' : 'Paused',
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white),
                ),
              ],
            ),
            const SizedBox(height: 10),
            GlassSurface(
              borderRadius: 14,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 3,
                    height: 30,
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)),
                  ),
                  const SizedBox(width: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: SizedBox(
                      width: 44,
                      height: 44,
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          _coverImage(current.thumbnail, accent, memCacheSize: 144),
                          ColoredBox(color: Colors.black.withValues(alpha: 0.36)),
                          Center(child: PlayingBarsIcon(playing: playing, size: 16, color: accent)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          current.title,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          current.artist,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
          ],
          Row(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'UP NEXT',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 1.0,
                      color: CadenzaColors.textSecondary,
                    ),
                  ),
                  if (upNextMeta.isNotEmpty)
                    Text(
                      upNextMeta,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: accent.withValues(alpha: 0.90),
                      ),
                    ),
                ],
              ),
              const Spacer(),
              if (queue.isNotEmpty) ...[
                SpringTap(
                  pressedScale: 0.90,
                  onTap: () => _openSaveQueueDialog(queue, accent),
                  child: GlassSurface(
                    borderRadius: 10,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.playlist_add_rounded, size: 16, color: accent),
                        const SizedBox(width: 5),
                        Text(
                          'Save',
                          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
              ],
              SpringTap(
                pressedScale: 0.86,
                onTap: ctrl.toggleShuffle,
                child: GlassSurface(
                  borderRadius: 10,
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    Icons.shuffle_rounded,
                    size: 16,
                    color: shuffle ? accent : Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              SpringTap(
                pressedScale: 0.86,
                onTap: ctrl.cycleRepeat,
                child: GlassSurface(
                  borderRadius: 10,
                  padding: const EdgeInsets.all(8),
                  child: Icon(
                    repeat == RepeatKind.one ? Icons.repeat_one_rounded : Icons.repeat_rounded,
                    size: 16,
                    color: repeat != RepeatKind.off ? accent : Colors.white,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
        ],
      ),
      itemCount: upNext.length,
      onReorder: (oldIdx, newIdx) {
        ctrl.reorderQueue(index + 1 + oldIdx, index + 1 + newIdx);
      },
      itemBuilder: (_, offset) {
        final item = upNext[offset];
        return RepaintBoundary(
          key: ValueKey('q-${item.id}-$offset'),
          child: ListTile(
            contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(width: 44, height: 44, child: _coverImage(item.thumbnail, accent, memCacheSize: 144)),
            ),
            title: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.fade,
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: CadenzaColors.text),
            ),
            subtitle: Text(
              item.artist,
              maxLines: 1,
              overflow: TextOverflow.fade,
              style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 12.5),
            ),
            trailing: const Icon(Icons.drag_handle_rounded, size: 18, color: CadenzaColors.textTertiary),
            onTap: () => ctrl.jumpTo(index + 1 + offset),
          ),
        );
      },
    );
  }

  Widget _glassTransportBtn({
    required double size,
    required double radius,
    required IconData icon,
    required double iconSize,
    bool loading = false,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.88,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: GlassSurface(
          borderRadius: radius,
          child: Center(
            child: loading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.3, color: Colors.white),
                  )
                : Icon(icon, size: iconSize, color: Colors.white),
          ),
        ),
      ),
    );
  }

  Widget _glassPlayPauseBtn({
    required double size,
    required double radius,
    required bool playing,
    required bool loading,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.88,
      onTap: onTap,
      child: SizedBox(
        width: size,
        height: size,
        child: GlassSurface(
          borderRadius: radius,
          child: Center(
            child: loading
                ? const SizedBox(
                    width: 24,
                    height: 24,
                    child: CircularProgressIndicator(strokeWidth: 2.3, color: Colors.white),
                  )
                : AnimatedPlayPauseIcon(playing: playing, size: 34),
          ),
        ),
      ),
    );
  }

  Widget _bottomChip({
    required IconData icon,
    required String label,
    required bool active,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(20),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: active ? accent.withValues(alpha: 0.5) : Colors.white.withValues(alpha: 0.10),
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 17, color: active ? accent : CadenzaColors.text),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: active ? accent : CadenzaColors.text,
              ),
            ),
          ],
        ),
      ),
    );
  }

  void _openLyricsEngineSheet(BuildContext context, SongItem song, Color accent) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => Consumer(
        builder: (ctx, cRef, _) {
          final theme = cRef.watch(themeSettingsProvider);
          final tCtrl = cRef.read(themeSettingsProvider.notifier);
          final pbPrefs = cRef.watch(playbackPrefsProvider);
          final pbCtrl = cRef.read(playbackPrefsProvider.notifier);
          final overrideSrc = cRef.watch(songLyricsOverrideProvider(song.id));
          final activeLyrics = cRef.watch(songLyricsProvider(song));
          final scanAsync = cRef.watch(songLyricsScanProvider(song));
          final autoOn = overrideSrc == null && pbPrefs.lyricsSource == 'Auto';
          final totalOffsetMs = (pbPrefs.effectiveLyricsOffsetMs(song.id) + theme.lyricsOffsetMs).clamp(-5000, 5000);
          final secStr = totalOffsetMs == 0
              ? '0.0s'
              : '${totalOffsetMs > 0 ? '+' : ''}${(totalOffsetMs / 1000.0).toStringAsFixed(2)}s';
          final currentProviderLabel = activeLyrics.when(
            loading: () => 'Looking...',
            error: (_, _) => 'None found',
            data: (res) => res?.source ?? 'None found',
          );

          return Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 14, 18),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.of(ctx).size.height * 0.78,
              ),
              child: GlassSurface(
                borderRadius: 24,
                isModal: true,
                forceBlur: true,
                padding: const EdgeInsets.all(18),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Desktop-matched Header: vertical accent bar + LYRICS ENGINE + active source
                    Row(
                      children: [
                        Container(
                          width: 3.5,
                          height: 30,
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                        const SizedBox(width: 11),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'LYRICS ENGINE',
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.0,
                                  color: accent,
                                ),
                              ),
                              Text(
                                currentProviderLabel,
                                maxLines: 1,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    // TIMING OFFSET card with tap-to-reset pill & 4 step buttons
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Text(
                          'TIMING OFFSET',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.9,
                            color: CadenzaColors.textTertiary,
                          ),
                        ),
                        SpringTap(
                          pressedScale: 0.92,
                          onTap: () {
                            if (theme.lyricsOffsetMs != 0) tCtrl.setLyricsOffsetMs(0);
                            pbCtrl.setLyricsOffsetMs(0, songId: song.id);
                          },
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                            decoration: BoxDecoration(
                              color: totalOffsetMs != 0
                                  ? accent
                                  : Colors.white.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              secStr,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                color: totalOffsetMs != 0 ? Colors.black : Colors.white,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        for (final delta in const [-500, -100, 100, 500])
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(horizontal: 3),
                              child: SpringTap(
                                pressedScale: 0.93,
                                onTap: () {
                                  if (theme.lyricsOffsetMs != 0) tCtrl.setLyricsOffsetMs(0);
                                  pbCtrl.setLyricsOffsetMs(totalOffsetMs + delta, songId: song.id);
                                },
                                child: Container(
                                  height: 34,
                                  alignment: Alignment.center,
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(9),
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                                  ),
                                  child: Text(
                                    '${delta > 0 ? '+' : ''}${delta / 1000}s',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700),
                                  ),
                                ),
                              ),
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Automatic (Best match) row
                    SpringTap(
                      pressedScale: 0.97,
                      onTap: () {
                        cRef.read(songLyricsOverrideProvider(song.id).notifier).state = null;
                        pbCtrl.setLyricsSource('Auto');
                      },
                      child: Container(
                        height: 42,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: autoOn ? accent.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: autoOn ? accent.withValues(alpha: 0.55) : Colors.transparent,
                          ),
                        ),
                        child: Row(
                          children: [
                            CadenzaIcon(
                              CadenzaIcons.sparkles,
                              size: 16,
                              color: autoOn ? accent : CadenzaColors.textSecondary,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                'Automatic (Best match)',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                  color: autoOn ? accent : Colors.white,
                                ),
                              ),
                            ),
                            if (autoOn) Icon(Icons.check_rounded, size: 17, color: accent),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),

                    // Scrollable list of ALL Desktop lyrics providers with live Word / Line / Plain / None badges
                    Flexible(
                      child: ListView.separated(
                        shrinkWrap: true,
                        itemCount: kLyricsProviderOrder.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 3),
                        itemBuilder: (_, idx) {
                          final prov = kLyricsProviderOrder[idx];
                          final picked = overrideSrc == prov || (overrideSrc == null && pbPrefs.lyricsSource == prov);
                          final scanning = scanAsync.isLoading;
                          final foundRes = scanAsync.asData?.value[prov];
                          final hasLyrics = foundRes != null && foundRes.lines.isNotEmpty;
                          final badge = scanning
                              ? '...'
                              : (hasLyrics ? foundRes.badgeLabel : 'None');
                          final strong = hasLyrics && foundRes.synced;

                          return SpringTap(
                            pressedScale: 0.97,
                            onTap: () {
                              cRef.read(songLyricsOverrideProvider(song.id).notifier).state = prov;
                            },
                            child: Container(
                              height: 40,
                              padding: const EdgeInsets.symmetric(horizontal: 12),
                              decoration: BoxDecoration(
                                color: picked
                                    ? accent.withValues(alpha: 0.16)
                                    : Colors.white.withValues(alpha: 0.035),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      prov,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: picked ? FontWeight.w700 : FontWeight.w500,
                                        color: picked
                                            ? accent
                                            : (hasLyrics || scanning
                                                ? Colors.white
                                                : CadenzaColors.textTertiary),
                                      ),
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                    decoration: BoxDecoration(
                                      color: strong
                                          ? accent.withValues(alpha: 0.16)
                                          : Colors.white.withValues(alpha: 0.07),
                                      borderRadius: BorderRadius.circular(7),
                                    ),
                                    child: Text(
                                      badge,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w800,
                                        color: strong ? accent : CadenzaColors.textSecondary,
                                      ),
                                    ),
                                  ),
                                  if (picked) ...[
                                    const SizedBox(width: 8),
                                    Icon(Icons.check_rounded, size: 15, color: accent),
                                  ],
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 10),
                    const Divider(height: 1, color: Color(0x18FFFFFF)),
                    Row(
                      children: [
                        Expanded(
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: const Text('Romanise', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            value: pbPrefs.romanizeLyrics,
                            activeThumbColor: accent,
                            onChanged: pbCtrl.setRomanizeLyrics,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: SwitchListTile(
                            contentPadding: EdgeInsets.zero,
                            dense: true,
                            title: const Text('Translate', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                            value: pbPrefs.lyricsTranslateEnabled,
                            activeThumbColor: accent,
                            onChanged: pbCtrl.setLyricsTranslateEnabled,
                          ),
                        ),
                      ],
                    ),
                    SwitchListTile(
                      contentPadding: EdgeInsets.zero,
                      dense: true,
                      title: const Text('Distance blur', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
                      value: theme.distanceBlur,
                      activeThumbColor: accent,
                      onChanged: tCtrl.setDistanceBlur,
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _navigateToArtist(BuildContext context, SongItem song) async {
    String? artistId = song.artistId;
    String thumb = song.thumbnail;
    if (artistId == null || artistId.isEmpty) {
      try {
        final items = await ref
            .read(innerTubeProvider)
            .search(song.artist, filter: 'artists');
        final hit = items.where((i) => i.kind == 'artist').firstOrNull;
        if (hit != null) {
          artistId = hit.id;
          if (hit.thumbnail.isNotEmpty) thumb = hit.thumbnail;
        }
      } catch (_) {}
    }
    if (!context.mounted) return;
    if (artistId == null || artistId.isEmpty) {
      ref.read(toastProvider.notifier).show('Could not find artist page for ${song.artist}');
      return;
    }
    Navigator.of(context).push(
      cadenzaLiquidRevealRoute<void>(
        ArtistScreen(
          browseId: artistId,
          initialName: song.artist,
          initialThumb: thumb,
        ),
      ),
    );
  }

  Future<void> _navigateToAlbum(BuildContext context, SongItem song) async {
    String? albumId = song.albumId;
    String albumTitle = song.album ?? song.title;
    String thumb = song.thumbnail;
    if (albumId == null || albumId.isEmpty) {
      try {
        final q = song.album != null && song.album!.isNotEmpty
            ? '${song.artist} ${song.album}'
            : '${song.artist} ${song.title}';
        final items = await ref.read(innerTubeProvider).search(q, filter: 'albums');
        final hit = items.where((i) => i.kind == 'album').firstOrNull;
        if (hit != null) {
          albumId = hit.id;
          albumTitle = hit.title;
          if (hit.thumbnail.isNotEmpty) thumb = hit.thumbnail;
        }
      } catch (_) {}
    }
    if (!context.mounted) return;
    if (albumId == null || albumId.isEmpty) {
      ref.read(toastProvider.notifier).show('No album found for "${song.title}"');
      return;
    }
    Navigator.of(context).push(
      cadenzaCollectionRoute<void>(
        (routeAnim) => CollectionScreen(
          browseId: albumId!,
          initialTitle: albumTitle,
          initialThumb: thumb,
          heroTag: 'collection-art-${albumId}',
          routeAnimation: routeAnim,
        ),
      ),
    );
  }

  void _openAudioLabModal(BuildContext context) {
    if (mounted) setState(() => _modalSheetOpen = true);
    showSoundDeckSheet(context).whenComplete(() {
      if (mounted) setState(() => _modalSheetOpen = false);
    });
  }

  void _openSongMenuSheet(
    BuildContext context,
    SongItem song,
    bool downloaded,
    bool downloading,
    Color accent,
    PlayerController ctrl,
    LibraryController libCtrl, {
    GlassMorphAnchor? morphAnchor,
  }) {
    final sleep = ref.read(playerProvider);
    final sleepLabel = sleep.sleepAfterTrack
        ? 'End of track'
        : (sleep.sleepUntil != null
            ? '${sleep.sleepUntil!.difference(DateTime.now()).inMinutes.clamp(1, 180)}m left'
            : 'Off');

    if (mounted) setState(() => _modalSheetOpen = true);
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      barrierColor: Colors.black.withValues(alpha: 0.58),
      builder: (_) => SafeArea(
        top: false,
        child: Container(
          margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 16),
          decoration: BoxDecoration(
            color: const Color(0xF5121622),
            borderRadius: BorderRadius.circular(28),
            border: Border.all(color: Colors.white.withValues(alpha: 0.13)),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 28,
                offset: const Offset(0, -4),
              ),
            ],
          ),
          child: SingleChildScrollView(
            child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 12),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: downloading
                          ? null
                          : () {
                              libCtrl.toggleDownload(song);
                              ref.read(toastProvider.notifier).show(
                                    downloaded ? 'Removed offline download' : 'Downloading ${song.title}...',
                                  );
                              Navigator.of(context).pop();
                            },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      icon: Icon(downloaded ? Icons.download_done_rounded : Icons.download_rounded, size: 18),
                      label: Text(downloaded ? 'Downloaded' : 'Download', style: const TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        ctrl.playNext(song);
                        ref.read(toastProvider.notifier).show('Playing "${song.title}" next');
                        Navigator.of(context).pop();
                      },
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: Colors.white.withValues(alpha: 0.16)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                      ),
                      icon: const Icon(Icons.playlist_play_rounded, size: 18),
                      label: const Text('Play next', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              ListTile(
                dense: true,
                leading: const Icon(Icons.playlist_add_rounded),
                title: const Text('Add to a playlist'),
                onTap: () {
                  Navigator.of(context).pop();
                  _openAddToPlaylist(context, song, libCtrl);
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.ios_share_rounded),
                title: const Text('Share'),
                onTap: () {
                  final link = 'https://music.youtube.com/watch?v=${song.id}';
                  Clipboard.setData(ClipboardData(text: link));
                  ref.read(toastProvider.notifier).show('Copied link to "${song.title}"');
                  Navigator.of(context).pop();
                },
              ),
              if (!song.isLocal) ...[
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.album_outlined),
                  title: const Text('View album'),
                  onTap: () {
                    Navigator.of(context).pop();
                    _navigateToAlbum(context, song);
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.person_outline_rounded),
                  title: const Text('View artist'),
                  onTap: () {
                    Navigator.of(context).pop();
                    _navigateToArtist(context, song);
                  },
                ),
                ListTile(
                  dense: true,
                  leading: const Icon(Icons.sensors_rounded),
                  title: const Text('Start radio'),
                  onTap: () async {
                    Navigator.of(context).pop();
                    ref.read(toastProvider.notifier).show('Starting "${song.title}" radio...');
                    try {
                      final radio = await ref.read(innerTubeProvider).fetchRadio(song.id);
                      final list = [song, ...radio.where((r) => r.id != song.id).take(30)];
                      await ctrl.playList(list, 0);
                    } catch (_) {}
                  },
                ),
              ],
              ListTile(
                dense: true,
                leading: const Icon(Icons.queue_music_rounded),
                title: const Text('Add to queue'),
                onTap: () {
                  ctrl.addToQueue(song);
                  ref.read(toastProvider.notifier).show('Added "${song.title}" to queue');
                  Navigator.of(context).pop();
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.info_outline_rounded),
                title: const Text('Song details'),
                onTap: () {
                  Navigator.of(context).pop();
                  _openSongDetailsSheet(context, song, downloaded);
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.tune_rounded),
                title: const Text('Sound Deck'),
                onTap: () {
                  Navigator.of(context).pop();
                  _openAudioLabModal(context);
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.lyrics_outlined),
                title: const Text('Lyrics Engine & Sync'),
                onTap: () {
                  Navigator.of(context).pop();
                  _openLyricsEngineSheet(context, song, accent);
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.bedtime_outlined),
                title: const Text('Sleep timer'),
                trailing: Text(sleepLabel, style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                onTap: () {
                  Navigator.of(context).pop();
                  _openSleepTimerSheet(context, ctrl, accent);
                },
              ),
            ],
          ),
        ),
      ),
    ),
    ).whenComplete(() {
      if (mounted) setState(() => _modalSheetOpen = false);
    });
  }

  void _openConnectDevicesSheet(BuildContext context, Color accent, {GlassMorphAnchor? morphAnchor}) {
    final theme = ref.read(themeSettingsProvider);
    final useGlass = theme.liquidGlass && theme.performanceMode != 'performance';
    unawaited(ref.read(connectProvider.notifier).refreshDevices());

    GlassModalSheet.show<void>(
      context: context,
      morphFrom: morphAnchor,
      detents: const {GlassSheetDetent.fitted},
      surfaceStyle: useGlass ? GlassSurfaceStyle.glass : GlassSurfaceStyle.solid,
      quality: GlassQuality.standard,
      topBorderRadius: 28,
      bottomBorderRadius: 28,
      horizontalMargin: 12,
      bottomMargin: 12,
      showDragIndicator: true,
      padding: const EdgeInsets.fromLTRB(18, 10, 18, 18),
      builder: (ctx) => Material(
        type: MaterialType.transparency,
        child: Consumer(
          builder: (_, cRef, _) {
            final connect = cRef.watch(connectProvider);
            final devices = connect.devices.isNotEmpty
                ? connect.devices
                : [
                    OnlineDevice(
                      deviceId: connect.myDeviceId,
                      deviceName: connect.myDeviceName,
                      platform: 'android',
                      lastSeenAt: DateTime.now().millisecondsSinceEpoch,
                      isMe: true,
                    ),
                  ];
            final activeId = connect.activeDeviceId;

            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Icon(Icons.devices_rounded, color: accent, size: 22),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text(
                                'Cadenza Connect',
                                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                              ),
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(6),
                                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                                ),
                                child: Text(
                                  'BETA',
                                  style: TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6,
                                    color: accent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Beta: may cause desync, delays, or unexpected bugs.',
                            style: TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      onPressed: () => cRef.read(connectProvider.notifier).refreshDevices(),
                      icon: const Icon(Icons.refresh_rounded, size: 20, color: CadenzaColors.textSecondary),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                for (final dev in devices) ...[
                  SpringTap(
                    pressedScale: 0.97,
                    onTap: () async {
                      Navigator.of(ctx).pop();
                      await cRef.read(connectProvider.notifier).selectOutputDevice(dev);
                      ref.read(toastProvider.notifier).show(
                            dev.isMe
                                ? 'Playing audio on this phone'
                                : 'Switched audio output to ${dev.deviceName}',
                          );
                    },
                    child: Container(
                      margin: const EdgeInsets.only(bottom: 8),
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                      decoration: BoxDecoration(
                        color: dev.deviceId == activeId
                            ? accent.withValues(alpha: 0.16)
                            : Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: dev.deviceId == activeId
                              ? accent.withValues(alpha: 0.65)
                              : Colors.white.withValues(alpha: 0.10),
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            dev.platform == 'desktop' ? Icons.computer_rounded : Icons.smartphone_rounded,
                            color: dev.deviceId == activeId ? accent : Colors.white,
                            size: 22,
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  dev.isMe ? '${dev.deviceName} (This device)' : dev.deviceName,
                                  style: TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w700,
                                    color: dev.deviceId == activeId ? accent : Colors.white,
                                  ),
                                ),
                                Text(
                                  dev.deviceId == activeId ? 'Active audio output' : 'Tap to switch audio here',
                                  style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                                ),
                              ],
                            ),
                          ),
                          if (dev.deviceId == activeId)
                            Icon(Icons.volume_up_rounded, color: accent, size: 20),
                        ],
                      ),
                    ),
                  ),
                ],
                if (connect.isPlayingRemotely && connect.remoteSession != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.fromLTRB(14, 10, 14, 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              '${connect.remoteSession!.activeDeviceName} volume',
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                            ),
                            Text(
                              '${(connect.remoteSession!.volume * 100).round()}%',
                              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary),
                            ),
                          ],
                        ),
                        SliderTheme(
                          data: SliderTheme.of(ctx).copyWith(
                            trackHeight: 4,
                            activeTrackColor: accent,
                            inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
                            thumbColor: Colors.white,
                            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                          ),
                          child: Slider(
                            value: connect.remoteSession!.volume.clamp(0.0, 1.0),
                            onChanged: (v) => cRef.read(connectProvider.notifier).sendRemoteCommand('volume', volume: v),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                if (devices.length <= 1)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      'Open Cadenza Desktop signed into the same Cadenza ID to switch audio between PC & Phone.',
                      style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.50), height: 1.35),
                    ),
                  ),
                const SizedBox(height: 12),
                // Listen Together (Jam Mode) — wired to real jamProvider + JamSheet
                Builder(
                  builder: (_) {
                    final jam = cRef.watch(jamProvider);
                    return Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: jam.isActive
                            ? accent.withValues(alpha: 0.14)
                            : Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                          color: jam.isActive
                              ? accent.withValues(alpha: 0.55)
                              : Colors.white.withValues(alpha: 0.10),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(Icons.group_rounded, size: 17, color: jam.isActive ? accent : Colors.white70),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  jam.isActive
                                      ? (jam.isHost
                                          ? 'Hosting Jam · ${jam.listenerCount} listening'
                                          : 'Joined Jam · ${jam.listenerCount} listening')
                                      : 'Listen Together (Jam)',
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.fade,
                                  style: TextStyle(
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                    color: jam.isActive ? accent : Colors.white,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.18),
                                  borderRadius: BorderRadius.circular(5),
                                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                                ),
                                child: Text(
                                  'BETA',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.6,
                                    color: accent,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 2),
                          Text(
                            'Beta: may have slight sync delay on pause or seek.',
                            style: TextStyle(fontSize: 11, color: Colors.white.withValues(alpha: 0.50)),
                          ),
                          const SizedBox(height: 8),
                          if (jam.isActive) ...[
                            GestureDetector(
                              onTap: () {
                                final code = jam.roomCode ?? '';
                                Clipboard.setData(ClipboardData(text: code));
                                ref.read(toastProvider.notifier).show('Copied Jam code $code');
                              },
                              child: Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                margin: const EdgeInsets.only(bottom: 8),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.28),
                                  borderRadius: BorderRadius.circular(12),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                                ),
                                child: Row(
                                  mainAxisAlignment: MainAxisAlignment.center,
                                  children: [
                                    Text(
                                      jam.roomCode ?? '',
                                      style: TextStyle(
                                        fontFamily: 'Outfit',
                                        fontSize: 22,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 4.0,
                                        color: accent,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Icon(Icons.copy_rounded, size: 16, color: Colors.white.withValues(alpha: 0.72)),
                                  ],
                                ),
                              ),
                            ),
                            Row(
                              children: [
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () {
                                      final code = jam.roomCode ?? '';
                                      Clipboard.setData(ClipboardData(text: code));
                                      ref.read(toastProvider.notifier).show('Copied Jam code $code');
                                    },
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                    ),
                                    child: const Text('Copy Code', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                OutlinedButton(
                                  onPressed: () {
                                    cRef.read(jamProvider.notifier).leaveJam();
                                    ref.read(toastProvider.notifier).show(jam.isHost ? 'Ended Jam' : 'Left Jam');
                                  },
                                  style: OutlinedButton.styleFrom(
                                    foregroundColor: CadenzaColors.coral,
                                    side: BorderSide(color: CadenzaColors.coral.withValues(alpha: 0.45)),
                                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                  ),
                                  child: Text(jam.isHost ? 'End' : 'Leave', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                ),
                              ],
                            ),
                          ]
                          else
                            Row(
                              children: [
                                Expanded(
                                  child: FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: accent,
                                      foregroundColor: Colors.black,
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                    ),
                                    onPressed: () async {
                                      final code = await cRef.read(jamProvider.notifier).hostJam();
                                      if (code != null) {
                                        await Clipboard.setData(ClipboardData(text: code));
                                        ref.read(toastProvider.notifier).show('Hosting Jam · $code (copied)');
                                      }
                                    },
                                    child: const Text('Host Jam', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Expanded(
                                  child: OutlinedButton(
                                    onPressed: () {
                                      Navigator.of(ctx).pop();
                                      Future<void>.delayed(const Duration(milliseconds: 120), () {
                                        if (mounted) {
                                          showJamSheet(context, ref);
                                        }
                                      });
                                    },
                                    style: OutlinedButton.styleFrom(
                                      foregroundColor: Colors.white,
                                      side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
                                      padding: const EdgeInsets.symmetric(vertical: 8),
                                    ),
                                    child: const Text('Join Jam', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                                  ),
                                ),
                              ],
                            ),
                        ],
                      ),
                    );
                  },
                ),
              ],
            );
          },
        ),
      ),
    );
  }

  void _openSleepTimerSheet(BuildContext context, PlayerController ctrl, Color accent) {
    final theme = ref.read(themeSettingsProvider);
    final useGlass = theme.liquidGlass && theme.performanceMode != 'performance';
    GlassModalSheet.show<void>(
      context: context,
      detents: const {GlassSheetDetent.fitted},
      surfaceStyle: useGlass ? GlassSurfaceStyle.glass : GlassSurfaceStyle.solid,
      quality: GlassQuality.standard,
      topBorderRadius: 28,
      bottomBorderRadius: 28,
      horizontalMargin: 12,
      bottomMargin: 12,
      showDragIndicator: true,
      padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
      builder: (_) => Material(
        type: MaterialType.transparency,
        child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Sleep timer', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final m in const [15, 30, 45, 60])
                    ChoiceChip(
                      label: Text('$m min'),
                      selected: false,
                      backgroundColor: Colors.white.withValues(alpha: 0.08),
                      side: BorderSide.none,
                      labelStyle: const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                      onSelected: (_) {
                        ctrl.setSleepTimer(Duration(minutes: m));
                        ref.read(toastProvider.notifier).show('Sleep timer set for $m minutes');
                        Navigator.of(context).pop();
                      },
                    ),
                  ChoiceChip(
                    label: const Text('End of track'),
                    selected: ref.read(playerProvider).sleepAfterTrack,
                    selectedColor: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    side: BorderSide.none,
                    labelStyle: TextStyle(
                      color: ref.read(playerProvider).sleepAfterTrack ? Colors.black : Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: (_) {
                      ctrl.setSleepTimer(null, afterTrack: true);
                      ref.read(toastProvider.notifier).show('Playback will pause after this track');
                      Navigator.of(context).pop();
                    },
                  ),
                  ChoiceChip(
                    label: const Text('Turn off'),
                    selected: false,
                    backgroundColor: const Color(0x33EF4444),
                    side: BorderSide.none,
                    labelStyle: const TextStyle(color: Color(0xFFFCA5A5), fontWeight: FontWeight.w700),
                    onSelected: (_) {
                      ctrl.setSleepTimer(null, afterTrack: false);
                      ref.read(toastProvider.notifier).show('Sleep timer turned off');
                      Navigator.of(context).pop();
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
    );
  }

  void _openSongDetailsSheet(BuildContext context, SongItem song, bool downloaded) {
    final quality = ref.read(audioLabProvider).audioQuality;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(14),
        child: GlassSurface(
          borderRadius: 24,
          isModal: true,
          forceBlur: true,
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Song details', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              _detailRow('Title', song.title),
              _detailRow('Artist', song.artist),
              if (song.album != null && song.album!.isNotEmpty) _detailRow('Album', song.album!),
              _detailRow('Duration', song.formattedDuration.isNotEmpty ? song.formattedDuration : 'Unknown'),
              _detailRow('Audio Quality', quality),
              _detailRow('Storage', downloaded ? 'Saved on device' : (song.isLocal ? 'Local file' : 'Streaming')),
              _detailRow('Track ID', song.id),
            ],
          ),
        ),
      ),
    );
  }

  Widget _detailRow(String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 5),
        child: Row(
          children: [
            SizedBox(
              width: 108,
              child: Text(k, style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary)),
            ),
            Expanded(
              child: Text(
                v,
                maxLines: 2,
                overflow: TextOverflow.fade,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
              ),
            ),
          ],
        ),
      );

  void _openAddToPlaylist(BuildContext context, SongItem song, LibraryController libCtrl) {
    final playlists = ref.read(libraryProvider).playlists;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(14),
        child: GlassSurface(
          borderRadius: 24,
          isModal: true,
          forceBlur: true,
          padding: const EdgeInsets.all(16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Add to a playlist', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
              const SizedBox(height: 10),
              if (playlists.isEmpty)
                const Text('Create a playlist in the Library tab first.', style: TextStyle(color: CadenzaColors.textSecondary))
              else
                for (final pl in playlists)
                  ListTile(
                    dense: true,
                    title: Text(pl.name, style: const TextStyle(fontWeight: FontWeight.w600)),
                    subtitle: Text('${pl.songs.length} songs', style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                    onTap: () {
                      libCtrl.addSongToPlaylist(pl.id, song);
                      Navigator.of(context).pop();
                    },
                  ),
            ],
          ),
        ),
      ),
    );
  }

  void _openSpeedSheet(BuildContext context, double current, PlayerController ctrl, Color accent) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => Padding(
        padding: const EdgeInsets.all(14),
        child: GlassSurface(
          borderRadius: 24,
          isModal: true,
          forceBlur: true,
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('SPEED & VIBE', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, letterSpacing: 1.0, color: CadenzaColors.textSecondary)),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.12), borderRadius: BorderRadius.circular(8)),
                    child: Text('${current.toStringAsFixed(2)}×', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GridView.count(
                crossAxisCount: 2,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                mainAxisSpacing: 8,
                crossAxisSpacing: 8,
                childAspectRatio: 3.1,
                children: [
                  for (final entry in const [
                    ('Normal', 1.0),
                    ('Slowed', 0.85),
                    ('Slowed + Reverb', 0.82),
                    ('Deep Slowed', 0.74),
                    ('Sped Up', 1.15),
                    ('Nightcore', 1.24),
                  ])
                    OutlinedButton(
                      onPressed: () {
                        ctrl.setSpeed(entry.$2);
                        Navigator.of(context).pop();
                      },
                      style: OutlinedButton.styleFrom(
                        backgroundColor: (current - entry.$2).abs() < 0.02
                            ? Colors.white.withValues(alpha: 0.16)
                            : Colors.white.withValues(alpha: 0.05),
                        foregroundColor: Colors.white,
                        side: BorderSide(
                          color: (current - entry.$2).abs() < 0.02
                              ? Colors.white.withValues(alpha: 0.55)
                              : Colors.white.withValues(alpha: 0.12),
                        ),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                      ),
                      child: Text(entry.$1, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: () {
                    ctrl.setSpeed(1.0);
                    Navigator.of(context).pop();
                  },
                  style: OutlinedButton.styleFrom(
                    foregroundColor: CadenzaColors.textSecondary,
                    side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                  ),
                  child: const Text('Reset to Normal (1.00×)'),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _resolveCoverUrl(String rawUrl, bool highQuality) {
    final url = rawUrl.trim();
    if (url.isEmpty) return url;
    final targetSize = highQuality ? 1200 : 360;
    // Upgrade Google / YouTube Music thumbnails (w60-h60 / w120-h120 / s120) so they never look pixelated!
    if (url.contains('googleusercontent.com') || url.contains('ggpht.com')) {
      final replaced = url.replaceAllMapped(
        RegExp(r'=(?:w\d+-h\d+|s\d+)[^&\s]*'),
        (_) => '=w$targetSize-h$targetSize-l90-rj',
      );
      if (replaced != url) return replaced;
      if (!url.contains('=')) return '$url=w$targetSize-h$targetSize-l90-rj';
    }
    if (url.contains('i.ytimg.com/vi/')) {
      if (highQuality) {
        return url.replaceAll(RegExp(r'/(?:mq|hq|sd)?default\.jpg'), '/maxresdefault.jpg');
      }
      return url.replaceAll(RegExp(r'/(?:mq)?default\.jpg'), '/hqdefault.jpg');
    }
    return url;
  }

  Widget _coverImage(String url, Color accent, {int? memCacheSize}) {
    if (url.isEmpty) {
      return Container(
        color: CadenzaColors.surfaceElevated,
        alignment: Alignment.center,
        child: CadenzaMark(size: 56, arcColor: accent),
      );
    }
    final isThumb = memCacheSize != null && memCacheSize <= 256;
    final hq = !isThumb && ref.watch(appPrefsProvider.select((p) => p.highQualityCover));
    final resolvedUrl = _resolveCoverUrl(url, hq);
    final cachePx = memCacheSize ?? 720;
    return CachedNetworkImage(
      imageUrl: resolvedUrl,
      fit: BoxFit.cover,
      memCacheWidth: cachePx,
      memCacheHeight: cachePx,
      filterQuality: isThumb ? FilterQuality.low : FilterQuality.medium,
      errorWidget: (_, _, _) => CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        memCacheWidth: cachePx,
        memCacheHeight: cachePx,
        filterQuality: isThumb ? FilterQuality.low : FilterQuality.medium,
        errorWidget: (_, _, _) => Container(
          color: CadenzaColors.surfaceElevated,
          alignment: Alignment.center,
          child: CadenzaMark(size: 56, arcColor: accent),
        ),
      ),
    );
  }

  String _fmt(Duration d) {
    final s = d.inSeconds.clamp(0, 86400);
    final m = s ~/ 60;
    final r = s % 60;
    return '$m:${r.toString().padLeft(2, '0')}';
  }
}

class _InlineKaraokeTicker extends StatefulWidget {
  final LyricsResult lyrics;
  final Duration position;
  final bool playing;
  final double speed;
  final int offsetMs;
  final bool bloom;
  final Color accent;

  const _InlineKaraokeTicker({
    required this.lyrics,
    required this.position,
    required this.playing,
    this.speed = 1.0,
    required this.offsetMs,
    required this.bloom,
    required this.accent,
  });

  @override
  State<_InlineKaraokeTicker> createState() => _InlineKaraokeTickerState();
}

class _InlineKaraokeTickerState extends State<_InlineKaraokeTicker>
    with TickerProviderStateMixin {
  late final Ticker _ticker;
  late final AnimationController _glideCtrl;
  Duration _anchorPos = Duration.zero;
  DateTime _anchorTime = DateTime.now();
  Duration _smoothPos = Duration.zero;
  int _activeIdx = -1;
  int _leavingIdx = -1;

  @override
  void initState() {
    super.initState();
    _anchorPos = widget.position;
    _smoothPos = widget.position;
    _anchorTime = DateTime.now();
    _activeIdx = _computeActiveIdx();
    _glideCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 440),
      value: 1.0,
    );
    _ticker = createTicker(_onTick);
    if (widget.playing) _ticker.start();
  }

  void _onTick(Duration _) {
    if (!mounted || !widget.playing) return;
    final elapsedUs = DateTime.now().difference(_anchorTime).inMicroseconds;
    final scaledUs = (elapsedUs * widget.speed).round();
    final next = _anchorPos + Duration(microseconds: scaledUs);
    if ((next - _smoothPos).inMilliseconds.abs() >= 14) {
      final newIdx = _computeActiveIdxFor(next);
      if (newIdx != _activeIdx) {
        _leavingIdx = _activeIdx;
        _activeIdx = newIdx;
        _glideCtrl.forward(from: 0.0);
      }
      setState(() => _smoothPos = next);
    }
  }

  @override
  void didUpdateWidget(covariant _InlineKaraokeTicker old) {
    super.didUpdateWidget(old);
    if (old.speed != widget.speed) {
      _anchorPos = _smoothPos;
      _anchorTime = DateTime.now();
    }
    if (old.lyrics != widget.lyrics) {
      _anchorPos = widget.position;
      _anchorTime = DateTime.now();
      _smoothPos = widget.position;
      _leavingIdx = -1;
      _activeIdx = _computeActiveIdx();
      _glideCtrl.value = 1.0;
    } else if (old.position != widget.position) {
      final deltaMs = widget.position.inMilliseconds - _smoothPos.inMilliseconds;
      final jumpedFar = deltaMs.abs() > 2200;
      // Ignore only tiny backward ExoPlayer jitter (< 90ms); re-anchor immediately on real clock shifts (e.g. FLAC swap)
      if (jumpedFar || !widget.playing || deltaMs >= -15 || deltaMs < -90) {
        _anchorPos = widget.position;
        _anchorTime = DateTime.now();
        _smoothPos = widget.position;
        final newIdx = _computeActiveIdx();
        if (newIdx != _activeIdx) {
          if (jumpedFar) {
            _leavingIdx = -1;
            _activeIdx = newIdx;
            _glideCtrl.value = 1.0;
          } else {
            _leavingIdx = _activeIdx;
            _activeIdx = newIdx;
            _glideCtrl.forward(from: 0.0);
          }
        }
      }
    }
    if (widget.playing && !_ticker.isActive) {
      _anchorTime = DateTime.now();
      _ticker.start();
    } else if (!widget.playing && _ticker.isActive) {
      _ticker.stop();
    }
  }

  int _computeActiveIdx() => _computeActiveIdxFor(_smoothPos);

  int _computeActiveIdxFor(Duration basePos) {
    final pos = basePos + Duration(milliseconds: widget.offsetMs);
    final lines = widget.lyrics.lines;
    int idx = -1;
    for (var i = 0; i < lines.length; i++) {
      if (lines[i].time <= pos) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }

  @override
  void dispose() {
    _ticker.dispose();
    _glideCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pos = _smoothPos + Duration(milliseconds: widget.offsetMs);
    final lines = widget.lyrics.lines;
    final activeIdx = _activeIdx;

    final distinctAgents = lines
        .where((l) => !l.isBackground && l.agent != null && l.agent!.isNotEmpty)
        .map((l) => l.agent!)
        .toSet()
        .toList();

    final bool inIntro = activeIdx == -1 &&
        lines.isNotEmpty &&
        lines.first.time > const Duration(milliseconds: 1600);
    bool inLongPause = false;
    double pauseProgress = 0.0;
    if (inIntro) {
      pauseProgress = (pos.inMilliseconds / lines.first.time.inMilliseconds.clamp(1, 999999)).clamp(0.0, 1.0);
    } else if (activeIdx >= 0 && activeIdx + 1 < lines.length) {
      final cur = lines[activeIdx];
      final next = lines[activeIdx + 1];
      final curEnd = cur.end ?? (cur.time + const Duration(seconds: 3));
      final gapMs = next.time.inMilliseconds - curEnd.inMilliseconds;
      final pauseStart = curEnd + const Duration(milliseconds: 550);
      final pauseEnd = next.time - const Duration(milliseconds: 300);
      if (gapMs >= 4000 && pos >= pauseStart && pos <= pauseEnd) {
        inLongPause = true;
        pauseProgress = ((pos.inMilliseconds - pauseStart.inMilliseconds) /
                (pauseEnd.inMilliseconds - pauseStart.inMilliseconds).clamp(1, 999999))
            .clamp(0.0, 1.0);
      }
    }

    if (inIntro || inLongPause) {
      return SizedBox(
        height: 102,
        width: double.infinity,
        child: Center(
          child: WavyPauseDots(
            progress: pauseProgress,
            timeSec: pos.inMilliseconds / 1000.0,
            playing: widget.playing,
            dotSize: 8.5,
            alignment: MainAxisAlignment.center,
          ),
        ),
      );
    }

    if (activeIdx < 0 || activeIdx >= lines.length) {
      return const SizedBox(height: 102);
    }

    final cur = lines[activeIdx];
    final nextLine = activeIdx + 1 < lines.length ? lines[activeIdx + 1] : null;
    final leavingLine = (_leavingIdx >= 0 && _leavingIdx < lines.length && _leavingIdx != activeIdx)
        ? lines[_leavingIdx]
        : null;
    final lineEnd = cur.end ?? (nextLine?.time ?? cur.time + const Duration(seconds: 4));

    final (displayCur, backingLine) = splitLineBacking(cur, lineEnd);
    final double bPres = backingLine != null
        ? backingPresence(backingLine.time, backingLine.end ?? lineEnd, pos)
        : 0.0;

    TextAlign alignFor(LyricLine l) => lyricAlignFor(l, distinctAgents, centerSolo: true);
    CrossAxisAlignment crossFor(LyricLine l) => lyricCrossAlignFor(alignFor(l));

    final curAlign = alignFor(cur);
    final curCross = crossFor(cur);
    final bgScale = cur.isBackground ? 0.86 : 1.0;

    // Continuous upward-gliding 2-line track:
    // Outgoing finished line glides UP and fades out; upcoming line glides UP into active slot!
    return SizedBox(
      height: 104,
      width: double.infinity,
      child: ClipRect(
        child: AnimatedBuilder(
          animation: _glideCtrl,
          builder: (_, _) {
            final t = CadenzaCurves.ios.transform(_glideCtrl.value);
            return Stack(
              alignment: Alignment.center,
              children: [
                // 1. Outgoing finished line gliding upward & fading out (only while t < 1)
                if (leavingLine != null && t < 0.99)
                  Positioned(
                    top: 6 - 30 * t,
                    left: 0,
                    right: 0,
                    child: Opacity(
                      opacity: (1.0 - t).clamp(0.0, 1.0) * 0.75,
                      child: Text(
                        splitLineBacking(leavingLine, leavingLine.time + const Duration(seconds: 3)).$1.text,
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        textAlign: alignFor(leavingLine),
                        style: const TextStyle(
                          fontSize: 15.0,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),

                // 2. Active line gliding smoothly upward from the bottom slot + upcoming next line below
                Transform.translate(
                  offset: Offset(0, 24.0 * (1.0 - t)),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Opacity(
                        opacity: (0.48 + 0.52 * t).clamp(0.0, 1.0),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: curCross,
                          children: [
                            SmoothKaraokeLine(
                              key: ValueKey('inline-$activeIdx'),
                              line: displayCur,
                              lineEnd: lineEnd,
                              position: pos,
                              fontSize: (displayCur.text.length > 46 ? 14.8 : 16.6) * bgScale,
                              textAlign: curAlign,
                              bloom: widget.bloom && !cur.isBackground,
                              accent: widget.accent,
                              maxLines: 2,
                            ),
                            AnimatedSize(
                              duration: const Duration(milliseconds: 240),
                              curve: Curves.easeOutCubic,
                              child: bPres > 0.01 && backingLine != null
                                  ? Padding(
                                      padding: EdgeInsets.only(top: 3 * bPres),
                                      child: Opacity(
                                        opacity: bPres.clamp(0.0, 1.0),
                                        child: SmoothKaraokeLine(
                                          key: ValueKey('inline-bg-$activeIdx'),
                                          line: backingLine,
                                          lineEnd: backingLine.end ?? lineEnd,
                                          position: pos,
                                          fontSize: 12.6,
                                          textAlign: curAlign,
                                          bloom: false,
                                          accent: widget.accent,
                                          maxLines: 1,
                                        ),
                                      ),
                                    )
                                  : const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                      if (nextLine != null)
                        Padding(
                          padding: const EdgeInsets.only(top: 6),
                          child: Opacity(
                            opacity: (t * 0.38).clamp(0.0, 0.38),
                            child: Text(
                              splitLineBacking(nextLine, nextLine.time + const Duration(seconds: 3)).$1.text,
                              maxLines: 1,
                              overflow: TextOverflow.fade,
                              textAlign: alignFor(nextLine),
                              style: const TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

class _MarqueeText extends StatefulWidget {
  final String text;
  final TextStyle style;

  const _MarqueeText({required this.text, required this.style});

  @override
  State<_MarqueeText> createState() => _MarqueeTextState();
}

class _MarqueeTextState extends State<_MarqueeText> {
  final ScrollController _ctrl = ScrollController();
  bool _running = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _startLoop());
  }

  @override
  void didUpdateWidget(covariant _MarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.text != widget.text) {
      if (_ctrl.hasClients) _ctrl.jumpTo(0);
      WidgetsBinding.instance.addPostFrameCallback((_) => _startLoop());
    }
  }

  Future<void> _startLoop() async {
    if (_running || !mounted) return;
    _running = true;
    while (mounted) {
      await Future<void>.delayed(const Duration(milliseconds: 2200));
      if (!mounted || !_ctrl.hasClients) break;
      final max = _ctrl.position.maxScrollExtent;
      if (max <= 2) {
        _running = false;
        return;
      }
      final durMs = (max * 28).round().clamp(2000, 12000);
      await _ctrl.animateTo(
        max,
        duration: Duration(milliseconds: durMs),
        curve: Curves.linear,
      );
      await Future<void>.delayed(const Duration(milliseconds: 1400));
      if (!mounted || !_ctrl.hasClients) break;
      await _ctrl.animateTo(
        0,
        duration: const Duration(milliseconds: 700),
        curve: Curves.easeOutCubic,
      );
    }
    _running = false;
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      controller: _ctrl,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Text(widget.text, maxLines: 1, style: widget.style),
    );
  }
}

class _IsolatedPlayerSeekbar extends ConsumerStatefulWidget {
  final String songId;
  final bool playing;
  final ValueChanged<Duration> onSeek;

  const _IsolatedPlayerSeekbar({
    required this.songId,
    required this.playing,
    required this.onSeek,
  });

  @override
  ConsumerState<_IsolatedPlayerSeekbar> createState() => _IsolatedPlayerSeekbarState();
}

class _IsolatedPlayerSeekbarState extends ConsumerState<_IsolatedPlayerSeekbar> {
  double? _scrubFrac;

  String _fmt(Duration d) {
    final s = d.inSeconds.clamp(0, 86400);
    final m = s ~/ 60;
    final r = s % 60;
    return '$m:${r.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    final position = ref.watch(playerProvider.select((p) => p.position));
    final duration = ref.watch(playerProvider.select((p) => p.duration));
    final totalMs = duration.inMilliseconds;
    final progress = totalMs > 0 ? (position.inMilliseconds / totalMs).clamp(0.0, 1.0) : 0.0;
    final shownPos = _scrubFrac != null && totalMs > 0
        ? Duration(milliseconds: (_scrubFrac! * totalMs).round())
        : position;

    final seekbarStyle = ref.watch(themeSettingsProvider.select((t) => t.seekbarStyle));

    return RepaintBoundary(
      child: Column(
        children: [
          WavySeekbar(
            songId: widget.songId,
            progress: progress,
            playing: widget.playing,
            style: seekbarStyle,
            activeColor: Colors.white,
            onScrub: (f) => setState(() => _scrubFrac = f),
            onSeek: (f) {
              setState(() => _scrubFrac = null);
              if (totalMs > 0) {
                widget.onSeek(Duration(milliseconds: (f * totalMs).round()));
              }
            },
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 2),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(_fmt(shownPos), style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                Text(_fmt(duration), style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// Photorealistic 180g vinyl platter with micro-grooves + fixed anisotropic conical studio sheen.
class _RealisticVinylPainter extends CustomPainter {
  final bool staticSheenOnly;
  const _RealisticVinylPainter({required this.staticSheenOnly});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * 0.5, size.height * 0.5);
    final r = size.width * 0.5;
    final rect = Rect.fromCircle(center: c, radius: r);

    if (staticSheenOnly) {
      // Anisotropic conical studio light reflection (opposing diagonal wedges, just like real pressed vinyl)
      final sheenPaint = Paint()
        ..shader = const SweepGradient(
          colors: [
            Color(0x00FFFFFF),
            Color(0x20FFFFFF),
            Color(0x06FFFFFF),
            Color(0x00FFFFFF),
            Color(0x00FFFFFF),
            Color(0x1EFFFFFF),
            Color(0x05FFFFFF),
            Color(0x00FFFFFF),
          ],
          stops: [0.0, 0.12, 0.22, 0.34, 0.50, 0.62, 0.72, 0.86],
          transform: GradientRotation(-0.65),
        ).createShader(rect);
      canvas.save();
      canvas.clipPath(Path()..addOval(rect));
      canvas.drawCircle(c, r, sheenPaint);
      // Mask out the center paper label so the vinyl sheen only catches the grooved wax
      canvas.restore();
      return;
    }

    // Deep charcoal-black 180g vinyl base
    canvas.drawCircle(
      c,
      r,
      Paint()
        ..shader = const RadialGradient(
          colors: [Color(0xFF14161D), Color(0xFF0A0B0F), Color(0xFF0E1016), Color(0xFF07080B)],
          stops: [0.0, 0.52, 0.84, 1.0],
        ).createShader(rect),
    );

    // 28 ultra-fine pressed micro-grooves with realistic track-band contrast
    for (var i = 0; i < 28; i++) {
      final frac = 0.965 - i * 0.017;
      final isTrackGap = i == 7 || i == 15 || i == 22;
      final alpha = isTrackGap ? 0.075 : (i.isEven ? 0.032 : 0.016);
      canvas.drawCircle(
        c,
        r * frac,
        Paint()
          ..color = Colors.white.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = isTrackGap ? 1.1 : 0.6,
      );
    }

    // Deadwax inner run-out ring
    canvas.drawCircle(c, r * 0.495, Paint()..color = const Color(0xFF0B0C10));
    canvas.drawCircle(
      c,
      r * 0.495,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.08)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.9,
    );

    // Raised outer rim bevel
    canvas.drawCircle(
      c,
      r - 0.8,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );
  }

  @override
  bool shouldRepaint(covariant _RealisticVinylPainter old) => old.staticSheenOnly != staticSheenOnly;
}
