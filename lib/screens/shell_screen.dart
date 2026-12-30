import 'dart:async';
import 'package:flutter/material.dart';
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
  final _settingsKey = GlobalKey<SettingsScreenState>();
  final _scrollControllers = List<ScrollController>.generate(4, (_) => ScrollController());
  int _tab = 0;
  final List<int> _tabHistory = [];
  bool _checkedUpdate = false;
  Timer? _cloudSyncTimer;

  void _selectTab(int next) {
    if (next == 3) {
      unawaited(ref.read(libraryProvider.notifier).pullFromCloud());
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
  }

  bool _handleBackTab() {
    // 1. Inside Settings (including Audio Lab -> Equalizer -> Hub -> Settings Hub): step back inside Settings first!
    if (_tab == 4 && (_settingsKey.currentState?.handleBack() ?? false)) {
      return true;
    }
    // 2. Otherwise step back to previous tab in history (or Home)
    if (_tabHistory.isNotEmpty) {
      setState(() => _tab = _tabHistory.removeLast());
      return true;
    }
    if (_tab != 0) {
      setState(() => _tab = 0);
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

  @override
  void dispose() {
    _cloudSyncTimer?.cancel();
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
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (ctx) => Padding(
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
    );
  }

  void _openFullPlayer() {
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: false,
        barrierColor: Colors.black.withValues(alpha: 0.25),
        transitionDuration: const Duration(milliseconds: 320),
        reverseTransitionDuration: const Duration(milliseconds: 250),
        pageBuilder: (_, _, _) => const RepaintBoundary(child: FullPlayerScreen()),
        transitionsBuilder: (_, anim, _, child) {
          final curved = CurvedAnimation(parent: anim, curve: CadenzaCurves.ios);
          return SlideTransition(
            position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero).animate(curved),
            child: child,
          );
        },
      ),
    );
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
        if (!isRemoteMirror) {
          if (next.playing) {
            ref.read(integrationsProvider.notifier).onTrackStarted(next.current!);
          }
          // Unified single-timestamp local + cloud play recording (zero double-counting!)
          final playedAtMs = DateTime.now().millisecondsSinceEpoch;
          final playedSong = next.current!;
          unawaited(
            ref.read(libraryDbProvider).recordPlay(playedSong, playedAtMs: playedAtMs).then((_) {
              if (mounted) ref.read(libraryProvider.notifier).reload();
            }),
          );
          final acc = ref.read(accountProvider);
          if (acc.activeCadenzaId.startsWith('CD-')) {
            ref.read(cloudSyncProvider).pushCloudPlay(
                  userid: acc.activeCadenzaId,
                  song: playedSong,
                  playedAtMs: playedAtMs,
                  customUrl: acc.supabaseUrl,
                  customAnonKey: acc.supabaseAnonKey,
                );
          }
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

    final canExitApp = _tab == 0 && _tabHistory.isEmpty;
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
          const Positioned.fill(child: WorkspaceBackdrop()),

          // Preserve every tab's scroll position & state while keeping smooth CadenzaCurves.ios fade + scale
          IndexedStack(
            index: _tab,
            children: [
              _TabTransitionSlot(
                active: _tab == 0,
                child: PrimaryScrollController(
                  controller: _scrollControllers[0],
                  child: const HomeScreen(),
                ),
              ),
              _TabTransitionSlot(
                active: _tab == 1,
                child: PrimaryScrollController(
                  controller: _scrollControllers[1],
                  child: const SearchScreen(),
                ),
              ),
              _TabTransitionSlot(
                active: _tab == 2,
                child: PrimaryScrollController(
                  controller: _scrollControllers[2],
                  child: const LibraryScreen(),
                ),
              ),
              _TabTransitionSlot(
                active: _tab == 3,
                child: PrimaryScrollController(
                  controller: _scrollControllers[3],
                  child: const StatsScreen(),
                ),
              ),
              _TabTransitionSlot(
                active: _tab == 4,
                child: SettingsScreen(key: _settingsKey, isActive: _tab == 4),
              ),
            ],
          ),

          // Floating Liquid Glass Toast Pill above the mini player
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
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: accent),
                                    ),
                                    Text(
                                      '${remote.song!.title} · ${remote.song!.artist}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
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
                      const SizedBox(height: CadenzaMetrics.chromeGap),
                    ] else if (currentSong != null) ...[
                      CadenzaMiniPlayer(
                        song: currentSong,
                        playing: isPlaying,
                        liked: isLiked,
                        onTap: _openFullPlayer,
                        onToggleLike: () => libCtrl.toggleLike(currentSong),
                        onPrev: ctrl.previous,
                        onTogglePlay: ctrl.togglePlay,
                        onNext: ctrl.next,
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
        ],
      ),
    ),
    );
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
        child: child,
      ),
    );
  }
}
