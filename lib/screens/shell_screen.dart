import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../models/song.dart';
import '../providers/account_provider.dart';
import '../providers/library_provider.dart';
import '../providers/playback_prefs_provider.dart';
import '../providers/player_provider.dart';
import '../providers/prefs_provider.dart';
import '../providers/toast_provider.dart';
import '../services/animated_cover_service.dart';
import '../services/connect_service.dart';
import '../services/discord_rpc_service.dart';
import '../services/scrobble_service.dart';
import '../services/track_quality_filter.dart';
import '../services/update_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_chrome.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/cadenza_toast.dart';
import '../widgets/cadenza_visuals.dart';
import '../widgets/glass_surface.dart';
import '../widgets/workspace_backdrop.dart';
import 'full_player_screen.dart';
import 'home_screen.dart';
import 'library_screen.dart';
import 'search_screen.dart';
import 'settings_screen.dart';
import 'stats_screen.dart';

class ShellScreen extends ConsumerStatefulWidget {
  const ShellScreen({super.key});

  @override
  ConsumerState<ShellScreen> createState() => _ShellScreenState();
}

class _ShellScreenState extends ConsumerState<ShellScreen>
    with WidgetsBindingObserver {
  final _shellNavKey = GlobalKey<NavigatorState>();
  final _heroController = MaterialApp.createMaterialHeroController();
  late final _ShellNavObserver _nestedNavObserver = _ShellNavObserver(_onNestedNavChanged);
  final _settingsKey = GlobalKey<SettingsScreenState>();
  final _miniPillKey = GlobalKey();
  final _remotePillKey = GlobalKey();
  final _scrollControllers = List<ScrollController>.generate(4, (_) => ScrollController());
  final _tabNotifier = ValueNotifier<int>(0);
  int _tab = 0;
  bool _hasNestedRoutes = false;
  final List<int> _tabHistory = [];
  bool _checkedUpdate = false;
  bool _fullPlayerOpen = false;
  Timer? _cloudSyncTimer;
  Timer? _listenTickTimer;
  SongItem? _activeListenSong;
  int _activeListenStartedMs = 0;
  int _activeListenSecs = 0;
  int _lastFlushedListenSecs = 0;
  bool _activeListenRecorded = false;

  void _onNestedNavChanged(bool hasNested) {
    if (_hasNestedRoutes == hasNested || !mounted) return;
    if (SchedulerBinding.instance.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _hasNestedRoutes != hasNested) {
          setState(() => _hasNestedRoutes = hasNested);
        }
      });
    } else {
      setState(() => _hasNestedRoutes = hasNested);
    }
  }

  void _selectTab(int next) {
    if (next == 3) {
      unawaited(ref.read(libraryProvider.notifier).pullFromCloud());
    }
    if (_shellNavKey.currentState?.canPop() == true) {
      _shellNavKey.currentState!.popUntil((r) => r.isFirst);
      if (next == _tab) return;
    }
    if (next == _tab) {
      // Re-tapping the active tab: Settings returns to main Settings Hub; other tabs scroll smoothly to top!
      if (next == 4) {
        _settingsKey.currentState?.resetToHub();
      } else if (next >= 0 && next < _scrollControllers.length) {
        final sc = _scrollControllers[next];
        if (sc.hasClients && sc.offset > 0) {
          sc.animateTo(0, duration: const Duration(milliseconds: 360), curve: CadenzaCurves.ios);
        }
      }
      return;
    }
    setState(() {
      _tabHistory.remove(next);
      _tabHistory.add(_tab);
      if (_tabHistory.length > 10) _tabHistory.removeAt(0);
      _tab = next;
    });
    _tabNotifier.value = next;
  }

  bool _handleBackTab() {
    // 0. Pop nested Artist / Playlist / Album routes inside the shell first!
    if (_shellNavKey.currentState?.canPop() == true) {
      _shellNavKey.currentState!.pop();
      return true;
    }
    // 1. Inside Settings (including Audio Lab -> Equalizer -> Hub -> Settings Hub): step back inside Settings first!
    if (_tab == 4 && (_settingsKey.currentState?.handleBack() ?? false)) {
      return true;
    }
    // 2. Otherwise step back to previous tab in history (or Home)
    if (_tabHistory.isNotEmpty) {
      final prev = _tabHistory.removeLast();
      setState(() => _tab = prev);
      _tabNotifier.value = prev;
      return true;
    }
    if (_tab != 0) {
      setState(() => _tab = 0);
      _tabNotifier.value = 0;
      return true;
    }
    return false;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    cadenzaAudioHandler.onStatusToast = (msg) {
      if (mounted) ref.read(toastProvider.notifier).show(msg);
    };
    _cloudSyncTimer = Timer.periodic(const Duration(seconds: 60), (_) {
      if (mounted) unawaited(ref.read(libraryProvider.notifier).pullFromCloud());
    });
    // Accurate active-only playtime ticker: ONLY counts seconds while music is actively playing!
    _listenTickTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      final st = ref.read(playerProvider);
      final isRemoteMirror = ref.read(connectProvider).isPlayingRemotely;
      final song = st.current;
      if (!st.playing || song == null || isRemoteMirror) return;
      if (_activeListenSong?.id != song.id) {
        _flushActiveListen(reloadStats: false);
        _activeListenSong = song;
        _activeListenStartedMs = DateTime.now().millisecondsSinceEpoch;
        _activeListenSecs = 0;
        _lastFlushedListenSecs = 0;
        _activeListenRecorded = false;
      }
      _activeListenSecs += 1;
      // Fool-proof anti-spam play threshold: >= 30s active playback (or >= 50% of tracks under 60s, min 15s)
      final minThreshold = _minPlayThresholdSecs(song);
      if (!_activeListenRecorded && _activeListenSecs >= minThreshold) {
        _flushActiveListen(reloadStats: true);
      } else if (_activeListenRecorded && (_activeListenSecs - _lastFlushedListenSecs) >= 15) {
        _flushActiveListen(reloadStats: false);
      }
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(connectProvider);
      _maybeCheckUpdates();
      // Defer animated cover warm-up slightly so first-frame interactive startup stays <400ms
      Future<void>.delayed(const Duration(milliseconds: 250), () {
        if (!mounted) return;
        final st = ref.read(playerProvider);
        final song = st.current;
        final enabled = ref.read(themeSettingsProvider).animatedCovers &&
            !ref.read(playbackPrefsProvider).dataSaver;
        if (song != null && enabled) {
          final edgeToEdge = ref.read(appPrefsProvider).edgeToEdgePlayer;
          AnimatedCoverService.instance.prepareForSong(
            song,
            playing: st.playing,
            enabled: true,
            preferTall: edgeToEdge,
          );
        }
      });
    });
  }

  int _minPlayThresholdSecs(SongItem song) {
    final dur = song.durationSecs ?? 0;
    if (dur > 0 && dur < 60) {
      return (dur * 0.5).round().clamp(15, 30);
    }
    return 30;
  }

  void _flushActiveListen({bool reloadStats = false}) {
    final song = _activeListenSong;
    if (song == null) return;
    final minThreshold = _minPlayThresholdSecs(song);
    if (!_activeListenRecorded && _activeListenSecs < minThreshold) return;
    if (_activeListenSecs < minThreshold) return;
    final startedMs = _activeListenStartedMs > 0
        ? _activeListenStartedMs
        : DateTime.now().millisecondsSinceEpoch;
    final secs = _activeListenSecs;
    _lastFlushedListenSecs = secs;
    final wasRecorded = _activeListenRecorded;
    _activeListenRecorded = true;
    final db = ref.read(libraryDbProvider);
    final future = wasRecorded
        ? db.updatePlayDuration(startedMs, secs)
        : db.recordPlay(song, playedAtMs: startedMs, listenedSecs: secs);
    unawaited(
      future.then((_) {
        if (reloadStats && mounted) {
          ref.read(libraryProvider.notifier).reload();
        }
      }),
    );
    final acc = ref.read(accountProvider);
    if (acc.activeCadenzaId.startsWith('CD-')) {
      unawaited(
        ref.read(cloudSyncProvider).pushCloudPlay(
              userid: acc.activeCadenzaId,
              song: song,
              playedAtMs: startedMs,
              listenedSecs: secs,
              customUrl: acc.supabaseUrl,
              customAnonKey: acc.supabaseAnonKey,
            ),
      );
    }
  }

  @override
  void dispose() {
    _flushActiveListen(reloadStats: false);
    _listenTickTimer?.cancel();
    _cloudSyncTimer?.cancel();
    _tabNotifier.dispose();
    for (final sc in _scrollControllers) {
      sc.dispose();
    }
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    AnimatedCoverService.instance.setAppForeground(resumed);
    ref.read(connectProvider.notifier).setForeground(resumed);
    if (resumed) {
      ref.read(libraryProvider.notifier).pullFromCloud();
    } else if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.detached ||
        state == AppLifecycleState.hidden) {
      cadenzaAudioHandler.persistSessionNow();
    }
  }

  @override
  void didHaveMemoryPressure() {
    PaintingBinding.instance.imageCache.clear();
    AnimatedCoverService.instance.trimMemory();
    ref.read(lyricsServiceProvider).trimMemory();
  }

  Future<void> _maybeCheckUpdates() async {
    if (_checkedUpdate) return;
    _checkedUpdate = true;
    await Future<void>.delayed(const Duration(seconds: 3));
    if (!mounted) return;
    if (!ref.read(playbackPrefsProvider).autoCheckUpdates) return;
    if (await UpdateService.isSnoozed()) return;
    final info = await UpdateService().checkLatest();
    if (mounted && info != null && info.hasUpdate) {
      _showUpdateSheet(info);
    }
  }

  void _showUpdateSheet(AppUpdateInfo info) {
    final accent = ref.read(themeSettingsProvider).accent;
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => RepaintBoundary(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
          child: GlassSurface(
            isModal: true,
            borderRadius: 26,
            padding: const EdgeInsets.fromLTRB(20, 20, 20, 18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 42,
                    height: 42,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: accent.withValues(alpha: 0.45)),
                    ),
                    alignment: Alignment.center,
                    child: CadenzaMark(size: 22, arcColor: accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Cadenza ${info.latestTag} is available',
                          style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                        ),
                        const Text(
                          'A newer Android build is ready to download',
                          style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              if (info.notes.isNotEmpty) ...[
                const SizedBox(height: 14),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 200),
                  child: SingleChildScrollView(
                    child: Text(
                      info.notes,
                      style: const TextStyle(fontSize: 13, height: 1.45, color: CadenzaColors.textSecondary),
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 18),
              Row(
                children: [
                  Expanded(
                    child: SpringTap(
                      onTap: () {
                        Navigator.of(ctx).pop();
                        launchUrl(
                          Uri.parse(info.apkUrl ?? info.releaseUrl),
                          mode: LaunchMode.externalApplication,
                        );
                      },
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: accent,
                          borderRadius: BorderRadius.circular(14),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'Update Now',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0B0D12)),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SpringTap(
                      onTap: () => Navigator.of(ctx).pop(),
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'Update Later',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SpringTap(
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await UpdateService.snooze24Hours();
                  ref.read(toastProvider.notifier).show('We’ll remind you about this update in 24 hours.');
                },
                child: Container(
                  width: double.infinity,
                  height: 42,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.04),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                  ),
                  alignment: Alignment.center,
                  child: const Text(
                    'Not now, remind me after 24 hours',
                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary),
                  ),
                ),
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  Rect? _rectForKey(GlobalKey key) {
    final ctx = key.currentContext;
    if (ctx == null) return null;
    final box = ctx.findRenderObject() as RenderBox?;
    if (box == null || !box.hasSize) return null;
    final topLeft = box.localToGlobal(Offset.zero);
    return topLeft & box.size;
  }

  Rect _measurePillRect(BuildContext context) {
    final measured = _rectForKey(_miniPillKey) ?? _rectForKey(_remotePillKey);
    if (measured != null) return measured;
    final mq = MediaQuery.of(context);
    final safeBottom = mq.padding.bottom > mq.viewPadding.bottom
        ? mq.padding.bottom
        : mq.viewPadding.bottom;
    final bottomPad = safeBottom >= 34.0
        ? safeBottom + 10.0
        : (safeBottom + 4.0).clamp(12.0, 40.0);
    final top = mq.size.height -
        bottomPad -
        CadenzaMetrics.navHeight -
        CadenzaMetrics.chromeGap -
        CadenzaMetrics.miniHeight;
    return Rect.fromLTWH(
      CadenzaMetrics.chromeSide,
      top,
      (mq.size.width - CadenzaMetrics.chromeSide * 2).clamp(120.0, mq.size.width),
      CadenzaMetrics.miniHeight,
    );
  }

  void _openFullPlayer() {
    if (_fullPlayerOpen) return;
    final sourceRect = _measurePillRect(context);
    setState(() => _fullPlayerOpen = true);
    Navigator.of(context, rootNavigator: true).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.transparent,
        transitionDuration: const Duration(milliseconds: 400),
        reverseTransitionDuration: const Duration(milliseconds: 320),
        pageBuilder: (_, _, _) => const RepaintBoundary(child: FullPlayerScreen()),
        transitionsBuilder: (routeCtx, anim, _, child) {
          return AnimatedBuilder(
            animation: anim,
            child: child,
            builder: (ctx, builtChild) {
              final isReverse = anim.status == AnimationStatus.reverse;
              final curved = (isReverse
                      ? CadenzaCurves.ios.flipped.transform(anim.value)
                      : CadenzaCurves.ios.transform(anim.value))
                  .clamp(0.0, 1.0);
              if (anim.status == AnimationStatus.completed && curved >= 0.999) {
                return builtChild!;
              }

              final viewport = MediaQuery.sizeOf(ctx);
              final fullRect = Offset.zero & viewport;
              final rect = Rect.lerp(sourceRect, fullRect, curved) ?? fullRect;
              final radius = 28.0 * (1.0 - curved);
              final contentScale = 0.93 + 0.07 * curved;
              final contentOpacity = ((curved - 0.05) / 0.45).clamp(0.0, 1.0);
              final rimAlpha = (1.0 - curved) * 0.20;
              final shellColor = Color.lerp(
                CadenzaColors.surfaceElevated,
                CadenzaColors.bg,
                curved,
              )!;

              return Stack(
                fit: StackFit.expand,
                children: [
                  Positioned.fill(
                    child: IgnorePointer(
                      child: ColoredBox(
                        color: Colors.black.withValues(alpha: 0.70 * curved),
                      ),
                    ),
                  ),
                  Positioned.fromRect(
                    rect: rect,
                    child: RepaintBoundary(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(radius),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.48 * (1.0 - curved * 0.5)),
                              blurRadius: 28.0 * (1.0 - curved * 0.4),
                              offset: Offset(0, 10.0 * (1.0 - curved)),
                            ),
                          ],
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(radius),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              ColoredBox(color: shellColor),
                              IgnorePointer(
                                child: OverflowBox(
                                  minWidth: viewport.width,
                                  maxWidth: viewport.width,
                                  minHeight: viewport.height,
                                  maxHeight: viewport.height,
                                  alignment: Alignment.topCenter,
                                  child: Transform.scale(
                                    scale: contentScale,
                                    alignment: Alignment.topCenter,
                                    child: Opacity(
                                      opacity: contentOpacity,
                                      child: builtChild,
                                    ),
                                  ),
                                ),
                              ),
                              if (rimAlpha > 0.005)
                                IgnorePointer(
                                  child: DecoratedBox(
                                    decoration: BoxDecoration(
                                      borderRadius: BorderRadius.circular(radius),
                                      border: Border.all(
                                        color: Colors.white.withValues(alpha: rimAlpha),
                                        width: 1.0,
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
                ],
              );
            },
          );
        },
      ),
    ).whenComplete(() {
      if (mounted) setState(() => _fullPlayerOpen = false);
    });
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final safeBottom = mq.padding.bottom > mq.viewPadding.bottom
        ? mq.padding.bottom
        : mq.viewPadding.bottom;
    final bottomPad = safeBottom >= 34.0
        ? safeBottom + 10.0
        : (safeBottom + 4.0).clamp(12.0, 40.0);
    // Select ONLY current song & playing state so ShellScreen NEVER rebuilds on 200ms position ticks!
    final currentSong = ref.watch(playerProvider.select((p) => p.current));
    final isPlaying = ref.watch(playerProvider.select((p) => p.playing));
    final ctrl = ref.read(playerProvider.notifier);
    final isLiked = currentSong != null &&
        ref.watch(libraryProvider.select((l) => l.likedIds.contains(currentSong.id)));
    final libCtrl = ref.read(libraryProvider.notifier);

    // Ensure persistent playback behavior prefs initialize on shell mount & sync Data Saver guard
    final pbPrefs = ref.watch(playbackPrefsProvider);
    cadenzaAudioHandler.dataSaver = pbPrefs.dataSaver;

    // Keep Discord Rich Presence, Scrobbling & Opt-In Anonymized Telemetry synced with active playback
    ref.listen<CadenzaPlayerState>(playerProvider, (prev, next) {
      if (prev?.current?.id != next.current?.id || prev?.playing != next.playing) {
        ref.read(discordRpcProvider.notifier).syncTrack(
              song: next.current,
              playing: next.playing,
              position: next.position,
              duration: next.duration,
            );
      }
      if (next.current != null && prev?.current?.id != next.current?.id) {
        // Record previous track's early-skip (<30s and <30%) for Mobile skip-aware suppression
        final prevSong = prev?.current;
        if (prevSong != null) {
          final listenedSec = prev?.position.inSeconds ?? 0;
          final totalSec = prevSong.durationSecs ?? prev?.duration.inSeconds ?? 0;
          if (listenedSec > 2 && listenedSec < 30 && (totalSec <= 0 || listenedSec < totalSec * 0.30)) {
            unawaited(TrackQualityFilter.recordEarlySkip(prevSong.artist));
          }
        }
        // Record previous track's opt-in anonymized telemetry event if enabled
        final pb = ref.read(playbackPrefsProvider);
        if (prevSong != null && pb.telemetryEnabled) {
          final listenedSec = prev?.position.inSeconds ?? 0;
          final totalSec = prevSong.durationSecs ?? prev?.duration.inSeconds ?? 0;
          final skipped = totalSec > 30 && listenedSec < (totalSec * 0.45);
          final allowed = (skipped && pb.telemetrySyncSkips) || (!skipped && pb.telemetrySyncPlays);
          if (allowed && listenedSec >= 5) {
            final acc = ref.read(accountProvider);
            ref.read(cloudSyncProvider).sendTelemetryEvent(
                  rawUserId: acc.activeCadenzaId,
                  song: pb.telemetrySyncMetadata
                      ? prevSong
                      : SongItem(id: prevSong.id, title: '', artist: '', thumbnail: ''),
                  listenedSec: listenedSec,
                  skipped: skipped,
                  customUrl: acc.supabaseUrl,
                  customAnonKey: acc.supabaseAnonKey,
                );
          }
        }
      }
      if (next.current != null && prev?.current?.id != next.current?.id) {
        final isRemoteMirror = ref.read(connectProvider).isPlayingRemotely;
        // Flush previous track's exact active playing seconds before switching
        _flushActiveListen(reloadStats: true);
        _activeListenSong = isRemoteMirror ? null : next.current;
        _activeListenStartedMs = DateTime.now().millisecondsSinceEpoch;
        _activeListenSecs = 0;
        _lastFlushedListenSecs = 0;
        _activeListenRecorded = false;
        if (!isRemoteMirror && next.playing) {
          ref.read(integrationsProvider.notifier).onTrackStarted(next.current!);
        }
        // Pre-initialize & start animated cover VideoPlayerController immediately so
        // maximizing the Full Player displays motion on frame 0 with zero buffering delay!
        final animEnabled = ref.read(themeSettingsProvider).animatedCovers &&
            !ref.read(playbackPrefsProvider).dataSaver;
        final edgeToEdge = ref.read(appPrefsProvider).edgeToEdgePlayer;
        AnimatedCoverService.instance.prepareForSong(
          next.current!,
          playing: next.playing,
          enabled: animEnabled,
          preferTall: edgeToEdge,
        );
        if (animEnabled && next.index + 1 < next.queue.length) {
          AnimatedCoverService.instance.resolveAnimatedCoverUrl(
            next.queue[next.index + 1],
            preferTall: edgeToEdge,
          );
        }
      } else if (prev?.playing != next.playing) {
        AnimatedCoverService.instance.setPlaying(next.playing);
      }
    });

    // React immediately if user toggles Animated Covers or Data Saver in Settings
    ref.listen<bool>(
      themeSettingsProvider.select((t) => t.animatedCovers),
      (_, animOn) {
        final dataSaver = ref.read(playbackPrefsProvider).dataSaver;
        final st = ref.read(playerProvider);
        if (animOn && !dataSaver && st.current != null) {
          AnimatedCoverService.instance.prepareForSong(
            st.current!,
            playing: st.playing,
            enabled: true,
            preferTall: ref.read(appPrefsProvider).edgeToEdgePlayer,
          );
        } else {
          AnimatedCoverService.instance.releaseActive();
        }
      },
    );
    ref.listen<bool>(
      playbackPrefsProvider.select((p) => p.dataSaver),
      (_, dataSaver) {
        final animOn = ref.read(themeSettingsProvider).animatedCovers;
        final st = ref.read(playerProvider);
        if (animOn && !dataSaver && st.current != null) {
          AnimatedCoverService.instance.prepareForSong(
            st.current!,
            playing: st.playing,
            enabled: true,
            preferTall: ref.read(appPrefsProvider).edgeToEdgePlayer,
          );
        } else {
          AnimatedCoverService.instance.releaseActive();
        }
      },
    );

    final canExitApp = _tab == 0 && _tabHistory.isEmpty && !_hasNestedRoutes;
    return PopScope(
      canPop: canExitApp,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackTab();
        }
      },
      child: Scaffold(
      backgroundColor: CadenzaColors.bg,
      body: Stack(
        children: [
          // Workspace Wallpaper + Ambient Particles (Stardust / Embers / Aurora)
          const Positioned.fill(child: RepaintBoundary(child: WorkspaceBackdrop())),

          // Subtle album-art / accent ambient glow bleeding softly across the top of the workspace
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: Consumer(
              builder: (_, aRef, _) {
                final accent = aRef.watch(themeSettingsProvider.select((t) => t.accent));
                final hasSong = aRef.watch(playerProvider.select((p) => p.current != null));
                return AmbientTrackBleed(
                  color: accent,
                  height: hasSong ? 250 : 190,
                );
              },
            ),
          ),

          // Nested Navigator so pushed Artist / Playlist / Album screens keep the floating Mini Player & Bottom Navbar visible
          Navigator(
            key: _shellNavKey,
            observers: [_heroController, _nestedNavObserver],
            onGenerateRoute: (_) => MaterialPageRoute<void>(
              builder: (_) => ValueListenableBuilder<int>(
                valueListenable: _tabNotifier,
                builder: (_, tab, _) => IndexedStack(
                  index: tab,
                  children: [
                    _TabTransitionSlot(
                      active: tab == 0,
                      child: PrimaryScrollController(
                        controller: _scrollControllers[0],
                        child: const HomeScreen(),
                      ),
                    ),
                    _TabTransitionSlot(
                      active: tab == 1,
                      child: PrimaryScrollController(
                        controller: _scrollControllers[1],
                        child: const SearchScreen(),
                      ),
                    ),
                    _TabTransitionSlot(
                      active: tab == 2,
                      child: PrimaryScrollController(
                        controller: _scrollControllers[2],
                        child: const LibraryScreen(),
                      ),
                    ),
                    _TabTransitionSlot(
                      active: tab == 3,
                      child: PrimaryScrollController(
                        controller: _scrollControllers[3],
                        child: const StatsScreen(),
                      ),
                    ),
                    _TabTransitionSlot(
                      active: tab == 4,
                      child: SettingsScreen(key: _settingsKey, isActive: tab == 4),
                    ),
                  ],
                ),
              ),
            ),
          ),

          // Floating Liquid Glass Toast & Badge Notification pinned at the top
          CadenzaToastOverlay(
            bottomOffset: bottomPad +
                CadenzaMetrics.navHeight +
                (currentSong != null ? CadenzaMetrics.miniHeight + CadenzaMetrics.chromeGap + 12 : 12),
          ),

          // Floating Mini Player (or Remote Cadenza Connect Bar) + 5-tab bottom pill
          Positioned(
            left: 0,
            right: 0,
            bottom: bottomPad,
            child: RepaintBoundary(
              child: Consumer(
              builder: (_, cRef, _) {
                final connect = cRef.watch(connectProvider);
                final accent = cRef.watch(themeSettingsProvider.select((t) => t.accent));
                final remote = connect.isPlayingRemotely ? connect.remoteSession : null;
                return Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (remote != null && remote.song != null) ...[
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                        child: SpringTap(
                          pressedScale: 0.985,
                          onTap: _openFullPlayer,
                          child: KeyedSubtree(
                            key: _remotePillKey,
                            child: GlassSurface(
                            borderRadius: 20,
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                            child: Row(
                            children: [
                              Container(
                                width: 38,
                                height: 38,
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                                ),
                                child: Icon(
                                  remote.activePlatform == 'desktop' ? Icons.computer_rounded : Icons.smartphone_rounded,
                                  color: accent,
                                  size: 20,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'Playing on ${remote.activeDeviceName}',
                                      maxLines: 1,
                                      overflow: TextOverflow.fade,
                                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: accent),
                                    ),
                                    Text(
                                      '${remote.song!.title} · ${remote.song!.artist}',
                                      maxLines: 1,
                                      overflow: TextOverflow.fade,
                                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: () => cRef.read(connectProvider.notifier).sendRemoteCommand(
                                      remote.isPlaying ? 'pause' : 'play',
                                    ),
                                icon: Icon(
                                  remote.isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                              IconButton(
                                visualDensity: VisualDensity.compact,
                                onPressed: () => cRef.read(connectProvider.notifier).sendRemoteCommand('next'),
                                icon: const Icon(Icons.skip_next_rounded, color: Colors.white, size: 22),
                              ),
                              SpringTap(
                                pressedScale: 0.92,
                                onTap: () {
                                  final me = connect.devices.where((d) => d.isMe).firstOrNull ??
                                      OnlineDevice(
                                        deviceId: connect.myDeviceId,
                                        deviceName: connect.myDeviceName,
                                        platform: 'android',
                                        lastSeenAt: DateTime.now().millisecondsSinceEpoch,
                                        isMe: true,
                                      );
                                  cRef.read(connectProvider.notifier).selectOutputDevice(me);
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.20),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: accent.withValues(alpha: 0.45)),
                                  ),
                                  child: Text(
                                    'Here',
                                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: accent),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          ),
                          ),
                        ),
                      ),
                      const SizedBox(height: CadenzaMetrics.chromeGap),
                    ] else if (currentSong != null) ...[
                      AnimatedOpacity(
                        duration: const Duration(milliseconds: 110),
                        opacity: _fullPlayerOpen ? 0.0 : 1.0,
                        child: CadenzaMiniPlayer(
                          pillKey: _miniPillKey,
                          song: currentSong,
                          playing: isPlaying,
                          liked: isLiked,
                          onTap: _openFullPlayer,
                          onToggleLike: () => libCtrl.toggleLike(currentSong),
                          onPrev: ctrl.previous,
                          onTogglePlay: ctrl.togglePlay,
                          onNext: ctrl.next,
                        ),
                      ),
                      const SizedBox(height: CadenzaMetrics.chromeGap),
                    ],
                    CadenzaNavPill(
                      currentIndex: _tab,
                      onSelect: _selectTab,
                    ),
                  ],
                );
              },
            ),
            ),
          ),
        ],
      ),
    ),
    );
  }
}

class _ShellNavObserver extends NavigatorObserver {
  final ValueChanged<bool> onHasNestedRoutesChanged;
  int _depth = 0;

  _ShellNavObserver(this.onHasNestedRoutesChanged);

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null) {
      _depth++;
      onHasNestedRoutesChanged(_depth > 0);
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && _depth > 0) {
      _depth--;
      onHasNestedRoutesChanged(_depth > 0);
    }
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    if (previousRoute != null && _depth > 0) {
      _depth--;
      onHasNestedRoutesChanged(_depth > 0);
    }
  }
}

class _TabTransitionSlot extends StatelessWidget {
  final bool active;
  final Widget child;

  const _TabTransitionSlot({required this.active, required this.child});

  @override
  Widget build(BuildContext context) {
    return AnimatedOpacity(
      opacity: active ? 1.0 : 0.0,
      duration: const Duration(milliseconds: 220),
      curve: CadenzaCurves.ios,
      child: AnimatedScale(
        scale: active ? 1.0 : 0.985,
        duration: const Duration(milliseconds: 220),
        curve: CadenzaCurves.ios,
        child: RepaintBoundary(child: child),
      ),
    );
  }
}
