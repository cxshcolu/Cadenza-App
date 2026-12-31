import 'dart:convert';
import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import '../providers/account_provider.dart';
import '../providers/audio_lab_provider.dart';
import '../providers/library_provider.dart';
import '../providers/playback_prefs_provider.dart';
import '../providers/player_provider.dart';
import '../providers/prefs_provider.dart';
import '../providers/toast_provider.dart';
import '../services/cadenza_link_service.dart';
import '../services/discord_rpc_service.dart';
import '../services/jam_service.dart';
import '../services/local_music_service.dart';
import '../services/scrobble_service.dart';
import '../services/update_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/account_section.dart';
import '../widgets/audio_lab_pages.dart';
import '../widgets/cadenza_icon.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/glass_surface.dart';
import '../widgets/integrations_pages.dart';
import '../widgets/jam_sheet.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  final bool isActive;
  const SettingsScreen({super.key, this.isActive = true});

  @override
  ConsumerState<SettingsScreen> createState() => SettingsScreenState();
}

class SettingsScreenState extends ConsumerState<SettingsScreen> {
  final _audioLabKey = GlobalKey<AudioLabSectionState>();
  final ScrollController _hubScroll = ScrollController();
  int _group = 0;
  int _sub = 0;
  bool _inSubPage = false;
  String? _integrationSub; // 'discord' | 'spotify' | 'lastfm' | 'listenbrainz'
  double _slideDir = 1.0;
  bool _expUnlocked = false;
  int _expTaps = 0;
  DateTime _lastExpTap = DateTime.fromMillisecondsSinceEpoch(0);
  final TextEditingController _searchCtrl = TextEditingController();
  AppUpdateInfo? _updateInfo;
  bool _checkingUpdate = false;

  bool handleBack() {
    if (_inSubPage && _group == 2 && _sub == 0) {
      if (_audioLabKey.currentState?.handleBack() ?? false) return true;
    }
    if (_integrationSub != null) {
      setState(() {
        _slideDir = -1.0;
        _integrationSub = null;
      });
      return true;
    }
    if (_inSubPage) {
      _backToHub();
      return true;
    }
    return false;
  }

  /// Called when re-tapping the Settings icon in the bottom nav bar.
  void resetToHub() {
    if (_integrationSub != null || _inSubPage) {
      _backToHub();
    } else if (_hubScroll.hasClients && _hubScroll.offset > 0) {
      _hubScroll.animateTo(0, duration: const Duration(milliseconds: 340), curve: CadenzaCurves.ios);
    }
  }

  @override
  void initState() {
    super.initState();
    _loadExpFlag();
  }

  Future<void> _loadExpFlag() async {
    final sp = await SharedPreferences.getInstance();
    final v = sp.getBool('exp_unlocked') ?? false;
    if (mounted && v != _expUnlocked) setState(() => _expUnlocked = v);
  }

  Future<void> _setExpUnlocked(bool v) async {
    setState(() => _expUnlocked = v);
    final sp = await SharedPreferences.getInstance();
    await sp.setBool('exp_unlocked', v);
  }

  @override
  void dispose() {
    _hubScroll.dispose();
    _searchCtrl.dispose();
    super.dispose();
  }

  static const _subTabs = <List<String>>[
    ['Account', 'Integrations', 'App behaviour', 'Advanced'],
    ['Customisation', 'Now playing', 'Performance'],
    ['Sound Deck', 'Playback'],
    ['Local music', 'Storage', 'Telemetry'],
  ];

  void _openSub(int group, int sub) {
    setState(() {
      _slideDir = 1.0;
      _group = group;
      _sub = sub;
      _inSubPage = true;
    });
  }

  void _backToHub() {
    setState(() {
      _slideDir = -1.0;
      _integrationSub = null;
      _inSubPage = false;
    });
  }

  void _openIntegration(String sub) {
    setState(() {
      _slideDir = 1.0;
      _integrationSub = sub;
    });
  }

  void _closeIntegration() {
    setState(() {
      _slideDir = -1.0;
      _integrationSub = null;
    });
  }

  Future<void> _pickWallpaper() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'gif', 'mp4'],
    );
    final path = res?.files.single.path;
    if (path == null || path.isEmpty) return;
    if (path.toLowerCase().endsWith('.mp4')) {
      VideoPlayerController? probe;
      try {
        probe = VideoPlayerController.file(File(path));
        await probe.initialize();
        if (probe.value.duration > const Duration(seconds: 30)) {
          ref.read(toastProvider.notifier).show(
                'Video wallpapers are limited to 30 seconds max.',
                isError: true,
              );
          return;
        }
      } catch (_) {
        ref.read(toastProvider.notifier).show('Could not load that MP4 video.', isError: true);
        return;
      } finally {
        await probe?.dispose();
      }
    }
    ref.read(themeSettingsProvider.notifier).setWallpaper(path);
    ref.read(toastProvider.notifier).show(
          path.toLowerCase().endsWith('.mp4') ? 'Video wallpaper applied' : 'Wallpaper updated',
        );
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeSettingsProvider);
    final prefs = ref.watch(appPrefsProvider);
    final discord = ref.watch(discordRpcProvider);
    final top = MediaQuery.of(context).padding.top;

    final String viewKey;
    final Widget body;
    if (_integrationSub != null) {
      viewKey = 'integ-$_integrationSub';
      body = switch (_integrationSub!) {
        'discord' => DiscordIntegrationPage(onBack: _closeIntegration),
        'spotify' => SpotifyIntegrationPage(onBack: _closeIntegration),
        'lastfm' => LastFmIntegrationPage(onBack: _closeIntegration),
        _ => ListenBrainzIntegrationPage(onBack: _closeIntegration),
      };
    } else if (!_inSubPage) {
      viewKey = 'hub';
      body = _buildMobileSettingsHub(theme, prefs, discord, top);
    } else if (_group == 2 && _sub == 0) {
      viewKey = 'audiolab';
      body = AudioLabSection(
        key: _audioLabKey,
        onBackToSettings: _backToHub,
      );
    } else {
      final currentSubs = _subTabs[_group];
      final safeSub = _sub.clamp(0, currentSubs.length - 1);
      viewKey = 'sub-$_group-$safeSub';
      body = ListView(
        padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 12, CadenzaMetrics.gutter, 150),
        children: [
          Row(
            children: [
              SpringTap(
                pressedScale: 0.92,
                onTap: _backToHub,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.arrow_back_ios_new_rounded, size: 13.5, color: Colors.white),
                      SizedBox(width: 6),
                      Text('Settings', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (currentSubs.length > 1) ...[
            const SizedBox(height: 14),
            SizedBox(
              height: 40,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: currentSubs.length,
                separatorBuilder: (_, _) => const SizedBox(width: 8),
                itemBuilder: (_, idx) {
                  final active = idx == safeSub;
                  return SpringTap(
                    pressedScale: 0.94,
                    onTap: () {
                      if (idx == safeSub) return;
                      setState(() {
                        _slideDir = idx > safeSub ? 1.0 : -1.0;
                        _sub = idx;
                      });
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 200),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                      decoration: BoxDecoration(
                        color: active ? theme.accent.withValues(alpha: 0.20) : Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: active ? theme.accent.withValues(alpha: 0.72) : Colors.white.withValues(alpha: 0.10),
                          width: active ? 1.2 : 0.9,
                        ),
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        currentSubs[idx],
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12.5,
                          fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                          color: active ? Colors.white : CadenzaColors.textSecondary,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 12),
            Container(
              height: 0.6,
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.white.withValues(alpha: 0.03),
                    Colors.white.withValues(alpha: 0.16),
                    Colors.white.withValues(alpha: 0.03),
                  ],
                ),
              ),
            ),
          ],
          const SizedBox(height: 16),
          ..._buildSubContent(_group, safeSub, theme, prefs, discord),
        ],
      );
    }

    final baseTheme = Theme.of(context);
    final redesignedTheme = baseTheme.copyWith(
      textTheme: baseTheme.textTheme.apply(fontFamily: 'PlusJakartaSans'),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: theme.accent,
          foregroundColor: const Color(0xFF0A0D14),
          elevation: 0,
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          textStyle: const TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 13.5, fontWeight: FontWeight.w800, letterSpacing: -0.1),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: Colors.white,
          backgroundColor: Colors.white.withValues(alpha: 0.06),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.15), width: 0.9),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
          textStyle: const TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 13, fontWeight: FontWeight.w700),
        ),
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: theme.accent,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
          textStyle: const TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 13, fontWeight: FontWeight.w700),
        ),
      ),
      chipTheme: baseTheme.chipTheme.copyWith(
        backgroundColor: Colors.white.withValues(alpha: 0.06),
        selectedColor: theme.accent,
        showCheckmark: false,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(13),
          side: BorderSide(color: Colors.white.withValues(alpha: 0.10)),
        ),
        labelStyle: const TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
      ),
      switchTheme: SwitchThemeData(
        thumbColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return theme.accent.computeLuminance() > 0.65 ? const Color(0xFF0A0D14) : Colors.white;
          }
          return Colors.white.withValues(alpha: 0.72);
        }),
        trackColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) return theme.accent;
          return Colors.white.withValues(alpha: 0.14);
        }),
        trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
      ),
      sliderTheme: baseTheme.sliderTheme.copyWith(
        trackHeight: 4.5,
        activeTrackColor: theme.accent,
        inactiveTrackColor: Colors.white.withValues(alpha: 0.14),
        thumbColor: Colors.white,
        overlayColor: theme.accent.withValues(alpha: 0.18),
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7.5),
      ),
    );

    return Theme(
      data: redesignedTheme,
      child: LiquidGlassLayer(
        settings: const LiquidGlassSettings(
          blur: 8.0,
          thickness: 12.0,
          refractiveIndex: 1.15,
          glassColor: Color(0x14FFFFFF),
        ),
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 300),
          reverseDuration: const Duration(milliseconds: 240),
          switchInCurve: const Cubic(0.22, 1.0, 0.36, 1.0),
          switchOutCurve: Curves.easeInCubic,
          layoutBuilder: (currentChild, previousChildren) => Stack(
            alignment: Alignment.topCenter,
            children: [
              ...previousChildren,
              if (currentChild != null) currentChild,
            ],
          ),
          transitionBuilder: (child, anim) {
            final isIncoming = child.key == ValueKey(viewKey);
            if (isIncoming) {
              return SlideTransition(
                position: Tween<Offset>(
                  begin: Offset(0.26 * _slideDir, 0.0),
                  end: Offset.zero,
                ).animate(anim),
                child: ScaleTransition(
                  scale: Tween<double>(begin: 0.965, end: 1.0).animate(anim),
                  child: FadeTransition(
                    opacity: Tween<double>(begin: 0.0, end: 1.0).animate(
                      CurvedAnimation(parent: anim, curve: const Interval(0.0, 0.65)),
                    ),
                    child: child,
                  ),
                ),
              );
            }
            return SlideTransition(
              position: Tween<Offset>(
                begin: Offset(-0.10 * _slideDir, 0.0),
                end: Offset.zero,
              ).animate(anim),
              child: ScaleTransition(
                scale: Tween<double>(begin: 0.95, end: 1.0).animate(anim),
                child: FadeTransition(opacity: anim, child: child),
              ),
            );
          },
          child: KeyedSubtree(key: ValueKey(viewKey), child: body),
        ),
      ),
    );
  }

  Widget _buildMobileSettingsHub(ThemeSettings theme, AppPrefs prefs, DiscordState discord, double top) {
    final acc = ref.watch(accountProvider);
    final rawName = prefs.profileName.trim();
    final hasCustomName = rawName.isNotEmpty &&
        rawName.toLowerCase() != 'listener' &&
        rawName.toLowerCase() != 'cadenza listener';
    final name = hasCustomName
        ? rawName
        : (acc.discordDisplayName ??
            discord.displayName ??
            acc.googleName ??
            acc.discordUsername ??
            discord.username ??
            acc.googleEmail?.split('@').first ??
            'Cadenza Listener');
    final initial = name.isNotEmpty ? name[0].toUpperCase() : 'C';
    final hasCustomAvatar = acc.customAvatarPath != null && File(acc.customAvatarPath!).existsSync();
    final remoteAvatar = acc.discordAvatarUrl ?? discord.avatarUrl ?? acc.googleAvatarUrl;

    return ListView(
      controller: _hubScroll,
      padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 14, CadenzaMetrics.gutter, 150),
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: () {
            final now = DateTime.now();
            if (now.difference(_lastExpTap) > const Duration(seconds: 3)) {
              _expTaps = 0;
            }
            _lastExpTap = now;
            _expTaps++;
            if (_expTaps >= 5) {
              _expTaps = 0;
              final next = !_expUnlocked;
              _setExpUnlocked(next);
              ref.read(toastProvider.notifier).show(
                    next ? 'Experimental unlocked!' : 'Experimental hidden.',
                  );
            } else if (_expTaps >= 2) {
              final left = 5 - _expTaps;
              final verb = _expUnlocked ? 'hide' : 'unlock';
              ref.read(toastProvider.notifier).show(
                    '$left more ${left == 1 ? 'tap' : 'taps'} to $verb Experimental',
                  );
            }
          },
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.75),
                ),
                alignment: Alignment.center,
                child: const CadenzaMark.mono(size: 17, color: Colors.white),
              ),
              const SizedBox(width: 11),
              const Text(
                'Settings',
                style: TextStyle(
                  fontFamily: 'Outfit',
                  fontSize: 27,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Live Settings Search bar
        GlassSurface(
          borderRadius: 14,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 1),
          child: Row(
            children: [
              const Icon(Icons.search_rounded, size: 19, color: CadenzaColors.textSecondary),
              const SizedBox(width: 9),
              Expanded(
                child: TextField(
                  controller: _searchCtrl,
                  style: const TextStyle(fontFamily: 'PlusJakartaSans', color: Colors.white, fontSize: 14),
                  decoration: const InputDecoration(
                    hintText: 'Search settings...',
                    hintStyle: TextStyle(fontFamily: 'PlusJakartaSans', color: CadenzaColors.textTertiary, fontSize: 13.5),
                    border: InputBorder.none,
                  ),
                  onChanged: (_) => setState(() {}),
                ),
              ),
              if (_searchCtrl.text.isNotEmpty)
                GestureDetector(
                  onTap: () => setState(() => _searchCtrl.clear()),
                  child: const Icon(Icons.close_rounded, size: 17, color: CadenzaColors.textSecondary),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        if (_searchCtrl.text.trim().isNotEmpty) ..._buildSearchMatches(_searchCtrl.text.trim(), prefs, discord),
        if (_searchCtrl.text.trim().isEmpty) ...[

        // Hero Profile Card
        GlassSurface(
          borderRadius: 18,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  theme.accent.withValues(alpha: 0.14),
                  Colors.transparent,
                ],
              ),
            ),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              leading: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: theme.accent.withValues(alpha: 0.52), width: 1.3),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(11.5),
                  child: SizedBox(
                    width: 46,
                    height: 46,
                    child: hasCustomAvatar
                        ? Image.file(File(acc.customAvatarPath!), fit: BoxFit.cover)
                        : (remoteAvatar != null
                            ? CachedNetworkImage(imageUrl: remoteAvatar, fit: BoxFit.cover)
                            : Container(
                                color: Colors.white.withValues(alpha: 0.12),
                                alignment: Alignment.center,
                                child: Text(initial, style: const TextStyle(fontFamily: 'Outfit', fontSize: 20, fontWeight: FontWeight.w800)),
                              )),
                  ),
                ),
              ),
              title: Text(
                name,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: const TextStyle(
                  fontFamily: 'Outfit',
                  fontSize: 17.5,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
              subtitle: Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2.5),
                      decoration: BoxDecoration(
                        color: theme.accent.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(7),
                        border: Border.all(color: theme.accent.withValues(alpha: 0.28), width: 0.75),
                      ),
                      child: Text(
                        'ID · ${acc.activeCadenzaId}',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: theme.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              trailing: Container(
                width: 30,
                height: 30,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.10), width: 0.6),
                ),
                child: const Icon(Icons.chevron_right_rounded, size: 18, color: Colors.white),
              ),
              onTap: () => _openSub(0, 0),
            ),
          ),
        ),
        const SizedBox(height: 18),

        _hubSectionTitle('AUDIO & PLAYBACK'),
        GlassSurface(
          borderRadius: 18,
          child: Column(
            children: [
              _hubItem(Icons.volume_up_rounded, 'Sound Deck', 'Equalizer, FLAC, Speed, Reverb & Transition', () => _openSub(2, 0), tint: CadenzaColors.cyan),
              _hubDivider(),
              _hubItem(Icons.play_arrow_rounded, 'Playback', ref.watch(audioLabProvider).transitionMode, () => _openSub(2, 1), tint: const Color(0xFF38BDF8)),
              _hubDivider(),
              _hubItem(
                Icons.chat_bubble_outline_rounded,
                'Now playing',
                switch (theme.playerStyle) {
                  'square' => 'Card',
                  'vinyl' => 'Vinyl',
                  'minimal' => 'Minimal',
                  _ => 'Full',
                },
                () => _openSub(1, 1),
                tint: const Color(0xFFA78BFA),
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        _hubSectionTitle('APPEARANCE & PERFORMANCE'),
        GlassSurface(
          borderRadius: 18,
          child: Column(
            children: [
              _hubItem(Icons.auto_awesome_rounded, 'Customisation', 'Theme, Liquid Glass & wallpaper', () => _openSub(1, 0), tint: theme.accent),
              _hubDivider(),
              _hubItem(
                Icons.speed_rounded,
                'Performance',
                switch (theme.performanceMode) {
                  'performance' => 'Lite · Low-end optimized',
                  'quality' => 'High Quality · Full effects',
                  _ => 'Balanced · Smooth & responsive',
                },
                () => _openSub(1, 2),
                tint: CadenzaColors.emerald,
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        _hubSectionTitle('INTEGRATIONS & LIBRARY'),
        GlassSurface(
          borderRadius: 18,
          child: Column(
            children: [
              Builder(
                builder: (context) {
                  final jam = ref.watch(jamProvider);
                  final subtitle = jam.isActive
                      ? (jam.isHost ? 'Hosting · ${jam.roomCode}' : 'Listening · ${jam.roomCode}')
                      : 'Host or join a live listening room';
                  return _hubItem(
                    Icons.group_rounded,
                    'Listen Together (Jam · Beta)',
                    subtitle,
                    () => showJamSheet(context, ref),
                    tint: jam.isActive ? CadenzaColors.emerald : theme.accent,
                  );
                },
              ),
              _hubDivider(),
              _hubItem(Icons.hub_outlined, 'Integrations', discord.hubSubtitle, () => _openSub(0, 1), tint: const Color(0xFF818CF8)),
              _hubDivider(),
              _hubItem(Icons.folder_open_rounded, 'Local music', '${ref.watch(localMusicProvider).length} device tracks', () => _openSub(3, 0), tint: CadenzaColors.emerald),
              _hubDivider(),
              _hubItem(Icons.sd_storage_outlined, 'Storage & Telemetry', '${ref.watch(libraryProvider).downloads.length} offline tracks', () => _openSub(3, 1), tint: const Color(0xFFFB7185)),
            ],
          ),
        ),
        const SizedBox(height: 18),

        _hubSectionTitle('SYSTEM'),
        GlassSurface(
          borderRadius: 18,
          child: Column(
            children: [
              _hubItem(Icons.tune_rounded, 'App behaviour', 'Explicit filter, Data saver & Language', () => _openSub(0, 2), tint: const Color(0xFFF59E0B)),
              _hubDivider(),
              _hubItem(Icons.settings_outlined, 'Advanced', 'Updates, patch notes & downgrade', () => _openSub(0, 3), tint: const Color(0xFF94A3B8)),
            ],
          ),
        ),
        if (_expUnlocked) ...[
          const SizedBox(height: 18),
          _hubSectionTitle('EXPERIMENTAL'),
          GlassSurface(
            borderRadius: 18,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            child: Column(
              children: [
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _iconBadge(Icons.auto_awesome_rounded, tint: theme.accent),
                  title: const Text('Setup Cadenza', style: TextStyle(fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w700, fontSize: 14.5)),
                  subtitle: const Text(
                    'Re-run the first-time welcome & taste onboarding',
                    style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 12, color: CadenzaColors.textSecondary),
                  ),
                  onTap: () => ref.read(appPrefsProvider.notifier).reopenOnboarding(),
                ),
                _hairlineDivider(),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('SoundCloud public v2 fallback', style: TextStyle(fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w700, fontSize: 14.5)),
                  subtitle: const Text(
                    'Automatically stream progressive MP3 via SoundCloud if YouTube rate-limits.',
                    style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 12, color: CadenzaColors.textSecondary),
                  ),
                  value: ref.watch(playbackPrefsProvider).soundcloudFallback,
                  onChanged: ref.read(playbackPrefsProvider.notifier).setSoundcloudFallback,
                ),
                _hairlineDivider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _iconBadge(Icons.cloud_download_outlined, tint: CadenzaColors.cyan),
                  title: const Text('Force Cloud Library Sync', style: TextStyle(fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w700, fontSize: 14.5)),
                  subtitle: Text(
                    'Pull latest liked songs & playlists for ${acc.activeCadenzaId}',
                    style: const TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 12, color: CadenzaColors.textSecondary),
                  ),
                  onTap: () async {
                    await ref.read(libraryProvider.notifier).pullFromCloud();
                    ref.read(toastProvider.notifier).show('Cloud library synced!');
                  },
                ),
                _hairlineDivider(),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: _iconBadge(Icons.visibility_off_outlined, tint: CadenzaColors.coral),
                  title: const Text('Hide Experimental tab', style: TextStyle(fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w700, fontSize: 14.5, color: CadenzaColors.coral)),
                  subtitle: const Text(
                    'Tap the Settings header 5 times anytime to unlock again',
                    style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 12, color: CadenzaColors.textSecondary),
                  ),
                  onTap: () {
                    _setExpUnlocked(false);
                    ref.read(toastProvider.notifier).show('Experimental hidden.');
                  },
                ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 18),
        _hubSectionTitle('COMMUNITY'),
        GlassSurface(
          borderRadius: 18,
          child: _hubItem(
            Icons.forum_rounded,
            "Join cxshcolu's domain",
            'Discord server · discord.gg/dWdNNYcFbX',
            () => launchUrl(
              Uri.parse('https://discord.gg/dWdNNYcFbX'),
              mode: LaunchMode.externalApplication,
            ),
            tint: const Color(0xFF5865F2),
            customIcon: const CadenzaIcon(CadenzaIcons.discord, size: 18, color: Colors.white),
          ),
        ),
        ],
      ],
    );
  }

  List<Widget> _buildSearchMatches(String q, AppPrefs prefs, DiscordState discord) {
    final lower = q.toLowerCase();
    final entries = <(IconData, String, String, VoidCallback)>[
      (Icons.person_outline_rounded, 'Account & Bindings', 'Cadenza ID, Discord, Google', () => _openSub(0, 0)),
      (Icons.auto_awesome_rounded, 'Customisation', 'Theme, Liquid Glass, Wallpaper, Particles', () => _openSub(1, 0)),
      (Icons.chat_bubble_outline_rounded, 'Now playing', 'Edge to edge, Lyrics blur, Bloom', () => _openSub(1, 1)),
      (Icons.volume_up_rounded, 'Sound Deck', 'Equalizer, Reverb, 8D Audio, Peak Limiter, Quality, Speed & Vibe, Transition', () => _openSub(2, 0)),
      (Icons.play_arrow_rounded, 'Playback', 'Autoplay radio, Crossfade, Smooth Fade, Gapless', () => _openSub(2, 1)),
      (Icons.group_rounded, 'Listen Together (Jam Mode)', 'Host or join a live synced listening room', () => showJamSheet(context, ref)),
      (Icons.hub_outlined, 'Integrations', 'Discord RPC, Spotify Import, Last.fm, ListenBrainz', () => _openSub(0, 1)),
      (Icons.tune_rounded, 'App behaviour', 'Explicit filter, Setup Cadenza', () => _openSub(0, 2)),
      (Icons.folder_open_rounded, 'Local music', 'Scan MP3, FLAC, M4A files on device', () => _openSub(3, 0)),
      (Icons.sd_storage_outlined, 'Storage & Telemetry', 'Offline downloads, cache, telemetry', () => _openSub(3, 1)),
      (Icons.settings_outlined, 'Advanced', 'Updates, recommendations & reset', () => _openSub(0, 3)),
      (Icons.speed_rounded, 'Performance', 'Lite mode, high refresh rate, GPU & RAM', () => _openSub(1, 2)),
      (
        Icons.forum_rounded,
        "Join cxshcolu's domain",
        'Discord server · discord.gg/dWdNNYcFbX',
        () => launchUrl(Uri.parse('https://discord.gg/dWdNNYcFbX'), mode: LaunchMode.externalApplication),
      ),
    ];
    final hits = entries
        .where((e) => e.$2.toLowerCase().contains(lower) || e.$3.toLowerCase().contains(lower))
        .toList();
    if (hits.isEmpty) {
      return [
        const Padding(
          padding: EdgeInsets.only(top: 32),
          child: Center(
            child: Text('No matching settings.', style: TextStyle(color: CadenzaColors.textSecondary)),
          ),
        ),
      ];
    }
    return [
      GlassSurface(
        borderRadius: 18,
        child: Column(
          children: [
            for (var i = 0; i < hits.length; i++) ...[
              if (i > 0) _hubDivider(),
              _hubItem(hits[i].$1, hits[i].$2, hits[i].$3, hits[i].$4),
            ],
          ],
        ),
      ),
    ];
  }

  Widget _pageTitle(String title) => Text(
        title,
        style: const TextStyle(
          fontFamily: 'Outfit',
          fontSize: 23,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.4,
        ),
      );

  Widget _hubDivider() => Divider(
        height: 0.6,
        thickness: 0.6,
        indent: 62,
        endIndent: 14,
        color: Colors.white.withValues(alpha: 0.085),
      );

  Widget _hairlineDivider({double indent = 0, double endIndent = 0}) => Divider(
        height: 0.6,
        thickness: 0.6,
        indent: indent,
        endIndent: endIndent,
        color: Colors.white.withValues(alpha: 0.085),
      );

  Widget _iconBadge(IconData icon, {Color? tint, Widget? customIcon}) {
    final badgeCol = tint ?? Colors.white;
    return Container(
      width: 34,
      height: 34,
      decoration: BoxDecoration(
        color: badgeCol.withValues(alpha: tint != null ? 0.16 : 0.09),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: badgeCol.withValues(alpha: tint != null ? 0.30 : 0.12),
          width: 0.75,
        ),
      ),
      alignment: Alignment.center,
      child: customIcon ??
          Icon(
            icon,
            color: tint != null ? Color.lerp(badgeCol, Colors.white, 0.32) : Colors.white,
            size: 18,
          ),
    );
  }

  Widget _hubSectionTitle(String t) => Padding(
        padding: const EdgeInsets.only(bottom: 8, left: 4),
        child: Text(
          t,
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.15,
            color: Colors.white.withValues(alpha: 0.46),
          ),
        ),
      );

  Widget _hubItem(IconData icon, String title, String sub, VoidCallback onTap, {Color? tint, Widget? customIcon}) {
    return SpringTap(
      pressedScale: 0.975,
      onTap: onTap,
      child: ListTile(
        dense: false,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
        leading: _iconBadge(icon, tint: tint, customIcon: customIcon),
        title: Text(
          title,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.fade,
          style: const TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontWeight: FontWeight.w700,
            fontSize: 14.5,
            letterSpacing: -0.15,
          ),
        ),
        subtitle: Text(
          sub,
          maxLines: 1,
          softWrap: false,
          overflow: TextOverflow.fade,
          style: const TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: 12,
            color: CadenzaColors.textSecondary,
          ),
        ),
        trailing: Icon(Icons.chevron_right_rounded, size: 19, color: Colors.white.withValues(alpha: 0.34)),
      ),
    );
  }

  List<Widget> _buildSubContent(int g, int s, ThemeSettings theme, AppPrefs prefs, DiscordState discord) {
    if (g == 0) {
      return switch (s) {
        0 => const [AccountSection()],
        1 => _integrationsTab(theme, discord),
        2 => _appBehaviourTab(theme),
        _ => _advancedTab(theme),
      };
    }
    if (g == 1) {
      return switch (s) {
        0 => _customisationTab(theme),
        1 => _nowPlayingTab(theme, prefs),
        _ => _performanceTab(theme),
      };
    }
    if (g == 2) {
      return s == 0 ? _audioLabTab(theme) : _playbackTab(theme);
    }
    return switch (s) {
      0 => _localMusicTab(theme),
      1 => _storageTab(theme),
      _ => _telemetryTab(theme, discord),
    };
  }

  // ---------------- PERFORMANCE ----------------

  List<Widget> _performanceTab(ThemeSettings theme) {
    final tCtrl = ref.read(themeSettingsProvider.notifier);
    const presets = [
      ('performance', 'Lite', 'Disables live glass shaders, blur, particles & animated covers for older devices and longer battery life', 'FASTEST'),
      ('balanced', 'Balanced', 'Liquid Glass on floating chrome with ultra-responsive scrolling cards and smooth motion', 'RECOMMENDED'),
      ('quality', 'High Quality', 'Full Liquid Glass styling, live lyrics bloom, distance blur & ambient atmosphere', 'MAX'),
    ];
    return [
      _pageTitle('Performance'),
      const SizedBox(height: 14),
      _sectionHeader('PERFORMANCE PRESET'),
      GlassSurface(
        borderRadius: 20,
        child: Column(
          children: [
            for (var i = 0; i < presets.length; i++) ...[
              if (i > 0) const Divider(height: 1, color: Color(0x16FFFFFF)),
              InkWell(
                onTap: () => tCtrl.applyPerformancePreset(presets[i].$1),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  color: theme.performanceMode == presets[i].$1
                      ? theme.accent.withValues(alpha: 0.10)
                      : Colors.transparent,
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Text(presets[i].$2, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700)),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: theme.performanceMode == presets[i].$1
                                        ? theme.accent.withValues(alpha: 0.24)
                                        : Colors.white.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    presets[i].$4,
                                    style: TextStyle(
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      color: theme.performanceMode == presets[i].$1 ? theme.accent : Colors.white70,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 3),
                            Text(presets[i].$3, style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
                      Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: theme.performanceMode == presets[i].$1 ? theme.accent : CadenzaColors.textTertiary,
                            width: theme.performanceMode == presets[i].$1 ? 6 : 1.6,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('DISPLAY & FRAME RATE'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('High refresh rate', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              subtitle: const Text('Matches your display’s highest refresh rate for fluid scrolling and motion', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: theme.highRefreshRate,
              onChanged: tCtrl.setHighRefreshRate,
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Smooth animations', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              subtitle: const Text('Turn off to reduce motion and speed up page transitions', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: theme.animationsEnabled,
              onChanged: tCtrl.setAnimationsEnabled,
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('GPU EFFECTS'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Liquid Glass on scrolling cards', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              subtitle: const Text('Adds specular glass edges to cards while scrolling', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: theme.liquidCards,
              onChanged: tCtrl.toggleCards,
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Backdrop blur', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              value: theme.blurEnabled,
              onChanged: tCtrl.setBlurEnabled,
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Animated player backdrop', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              value: theme.animatedBackdrop,
              onChanged: tCtrl.setAnimatedBackdrop,
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Animated covers', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              value: theme.animatedCovers,
              onChanged: tCtrl.setAnimatedCovers,
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Lyrics distance blur', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              value: theme.distanceBlur,
              onChanged: tCtrl.setDistanceBlur,
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Lyrics glow bloom', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              value: theme.highBloom,
              onChanged: tCtrl.setHighBloom,
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('MEMORY'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Low-memory image cache', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              subtitle: const Text('Caps artwork RAM to 32 MB for 2–4 GB phones', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: theme.lowMemoryCache,
              onChanged: tCtrl.setLowMemoryCache,
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.cleaning_services_rounded, color: Colors.white),
              title: const Text('Trim image RAM now', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              trailing: const Icon(Icons.chevron_right_rounded, color: CadenzaColors.textTertiary),
              onTap: () {
                tCtrl.trimImageMemoryNow();
                ref.read(toastProvider.notifier).show('Image memory cleared.');
              },
            ),
          ],
        ),
      ),
    ];
  }

  // ---------------- GROUP 0: ACCOUNT & SYSTEM ----------------

  List<Widget> _accountTab(ThemeSettings theme, AppPrefs prefs, DiscordState discord) {
    final discordCtrl = ref.read(discordRpcProvider.notifier);
    final name = prefs.profileName.isNotEmpty
        ? prefs.profileName
        : (discord.displayName ?? 'Cadenza Listener');

    return [
      _pageTitle('Account'),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              height: 82,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [prefs.bannerColor, prefs.bannerColor.withValues(alpha: 0.35)],
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(14),
                        child: SizedBox(
                          width: 54,
                          height: 54,
                          child: discord.avatarUrl != null
                              ? CachedNetworkImage(imageUrl: discord.avatarUrl!, fit: BoxFit.cover)
                              : Container(
                                  color: CadenzaColors.surfaceElevated,
                                  alignment: Alignment.center,
                                  child: CadenzaMark(size: 28, arcColor: theme.accent),
                                ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                            Text(
                              discord.username != null ? '@${discord.username}' : 'Local Cadenza profile',
                              style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                            ),
                          ],
                        ),
                      ),
                      if (discord.hasTokens)
                        OutlinedButton(
                          onPressed: discordCtrl.disconnect,
                          style: OutlinedButton.styleFrom(
                            foregroundColor: CadenzaColors.coral,
                            side: BorderSide(color: CadenzaColors.coral.withValues(alpha: 0.45)),
                          ),
                          child: const Text('Sign out'),
                        ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      if (discord.cadenzaId != null)
                        _pillTag('Cadenza ID · ${discord.cadenzaId}', bold: true),
                      for (final genre in prefs.tasteGenres.take(4)) _pillTag(genre),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      _sectionHeader('Account Bindings'),
      const Text(
        'Bind Discord to sync your Cadenza ID, profile avatar & Discord Rich Presence.',
        style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
      ),
      const SizedBox(height: 10),
      GlassSurface(
        borderRadius: 18,
        child: ListTile(
          leading: const Icon(Icons.forum_rounded, color: Color(0xFF8EA1E1)),
          title: const Text('Discord', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: Text(
            discord.username != null
                ? 'Bound as @${discord.username} · Syncs avatar & Rich Presence'
                : 'Connect through the official Discord app',
            style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
          ),
          trailing: FilledButton(
            onPressed: discord.authorizing
                ? null
                : (discord.hasTokens ? discordCtrl.disconnect : discordCtrl.authorize),
            style: FilledButton.styleFrom(
              backgroundColor: discord.hasTokens ? CadenzaColors.coral.withValues(alpha: 0.2) : Colors.white,
              foregroundColor: discord.hasTokens ? CadenzaColors.coral : Colors.black,
            ),
            child: Text(
              discord.authorizing ? 'Opening…' : (discord.hasTokens ? 'Unbind' : 'Bind'),
              style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5),
            ),
          ),
        ),
      ),
    ];
  }

  List<Widget> _integrationsTab(ThemeSettings theme, DiscordState discord) {
    final integ = ref.watch(integrationsProvider);
    ref.watch(cadenzaLinkProvider);

    return [
      _pageTitle('Integrations'),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 18,
        child: Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: _iconBadge(
                Icons.forum_rounded,
                tint: const Color(0xFF5865F2),
                customIcon: const CadenzaIcon(CadenzaIcons.discord, size: 18, color: Color(0xFFA5B4FC)),
              ),
              title: Row(
                children: [
                  const Text('Discord', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
                  if (discord.isConnected) ...[
                    const SizedBox(width: 7),
                    Container(width: 7, height: 7, decoration: const BoxDecoration(color: CadenzaColors.emerald, shape: BoxShape.circle)),
                  ],
                ],
              ),
              subtitle: Text(
                discord.hubSubtitle,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: TextStyle(
                  fontSize: 12,
                  color: discord.isConnected ? CadenzaColors.emerald : CadenzaColors.textSecondary,
                ),
              ),
              trailing: Icon(Icons.chevron_right_rounded, size: 19, color: Colors.white.withValues(alpha: 0.34)),
              onTap: () => _openIntegration('discord'),
            ),
            _hubDivider(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: _iconBadge(
                Icons.music_note_rounded,
                tint: CadenzaColors.emerald,
                customIcon: const CadenzaIcon(CadenzaIcons.spotify, size: 18, color: CadenzaColors.emerald),
              ),
              title: const Text('Spotify', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              subtitle: Text(
                integ.importingSpotify ? 'Importing playlist...' : 'Import public Spotify playlists by link',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
              ),
              trailing: integ.importingSpotify
                  ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Icon(Icons.chevron_right_rounded, size: 19, color: Colors.white.withValues(alpha: 0.34)),
              onTap: () => _openIntegration('spotify'),
            ),
            _hubDivider(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: _iconBadge(Icons.bar_chart_rounded, tint: CadenzaColors.coral),
              title: const Text('Last.fm', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              subtitle: Text(
                integ.lastFmEnabled ? 'Connected as ${integ.lastFmUsername}' : 'Not connected',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: TextStyle(fontSize: 12, color: integ.lastFmEnabled ? CadenzaColors.emerald : CadenzaColors.textSecondary),
              ),
              trailing: Icon(Icons.chevron_right_rounded, size: 19, color: Colors.white.withValues(alpha: 0.34)),
              onTap: () => _openIntegration('lastfm'),
            ),
            _hubDivider(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: _iconBadge(Icons.headphones_rounded, tint: CadenzaColors.cyan),
              title: const Text('ListenBrainz', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              subtitle: Text(
                integ.listenBrainzEnabled ? 'Scrobbling active' : 'Not connected',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: TextStyle(fontSize: 12, color: integ.listenBrainzEnabled ? CadenzaColors.emerald : CadenzaColors.textSecondary),
              ),
              trailing: Icon(Icons.chevron_right_rounded, size: 19, color: Colors.white.withValues(alpha: 0.34)),
              onTap: () => _openIntegration('listenbrainz'),
            ),
          ],
        ),
      ),
    ];
  }

  void _openSpotifyImportDialog(BuildContext context) {
    final tc = TextEditingController();
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: CadenzaColors.surface,
        title: const Text('Import Spotify / CSV Playlist'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: tc,
              decoration: const InputDecoration(hintText: 'https://open.spotify.com/playlist/...'),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  final res = await FilePicker.platform.pickFiles(
                    type: FileType.custom,
                    allowedExtensions: ['csv'],
                  );
                  final path = res?.files.single.path;
                  if (path == null || path.isEmpty) return;
                  ref.read(toastProvider.notifier).show('Importing Exportify CSV playlist...');
                  final msg = await ref.read(integrationsProvider.notifier).importExportifyCsv(path);
                  ref.read(toastProvider.notifier).show(msg);
                },
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.20)),
                ),
                icon: const Icon(Icons.table_chart_outlined, size: 18),
                label: const Text('Import Exportify .csv file'),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
            onPressed: () async {
              final url = tc.text.trim();
              Navigator.of(ctx).pop();
              if (url.isEmpty) return;
              ref.read(toastProvider.notifier).show('Importing Spotify playlist...');
              final msg = await ref.read(integrationsProvider.notifier).importSpotifyPlaylist(url);
              ref.read(toastProvider.notifier).show(msg);
            },
            child: const Text('Import URL', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  void _openListenBrainzDialog(BuildContext context, IntegrationsState integ) {
    final tc = TextEditingController(text: integ.listenBrainzToken);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: CadenzaColors.surface,
        title: const Text('ListenBrainz Token'),
        content: TextField(
          controller: tc,
          decoration: const InputDecoration(hintText: 'Paste your ListenBrainz user token'),
        ),
        actions: [
          if (integ.listenBrainzEnabled)
            TextButton(
              onPressed: () {
                ref.read(integrationsProvider.notifier).saveListenBrainz('', false);
                Navigator.of(ctx).pop();
              },
              child: const Text('Disconnect', style: TextStyle(color: CadenzaColors.coral)),
            ),
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
            onPressed: () {
              ref.read(integrationsProvider.notifier).saveListenBrainz(tc.text, true);
              ref.read(toastProvider.notifier).show('ListenBrainz scrobbling enabled');
              Navigator.of(ctx).pop();
            },
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  void _openLastFmDialog(BuildContext context, IntegrationsState integ) {
    final userCtrl = TextEditingController(text: integ.lastFmUsername);
    final keyCtrl = TextEditingController(text: integ.lastFmSessionKey);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: CadenzaColors.surface,
        title: const Text('Last.fm Scrobbling'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: userCtrl, decoration: const InputDecoration(hintText: 'Last.fm username')),
            const SizedBox(height: 8),
            TextField(controller: keyCtrl, decoration: const InputDecoration(hintText: 'Session key (optional)')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
            onPressed: () {
              ref.read(integrationsProvider.notifier).saveLastFm(userCtrl.text, keyCtrl.text, true);
              ref.read(toastProvider.notifier).show('Last.fm settings saved');
              Navigator.of(ctx).pop();
            },
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  List<Widget> _appBehaviourTab(ThemeSettings theme) {
    final pb = ref.watch(playbackPrefsProvider);
    final pbCtrl = ref.read(playbackPrefsProvider.notifier);
    return [
      _pageTitle('App behaviour'),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Hide explicit songs on Home & Search', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Off by default so Explicit studio tracks appear first', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.hideExplicit,
              onChanged: pbCtrl.setHideExplicit,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Data saver', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Uses lower audio bitrate and disables animated backdrops', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.dataSaver,
              onChanged: pbCtrl.setDataSaver,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Background restriction', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Trims image & animation memory when app is backgrounded', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.backgroundRestriction,
              onChanged: pbCtrl.setBackgroundRestriction,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pause & resume for other apps', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Pauses when TikTok, YouTube, or videos play and resumes when they stop', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: cadenzaAudioHandler.autoResumeAfterInterruption,
              onChanged: (v) async {
                setState(() => cadenzaAudioHandler.autoResumeAfterInterruption = v);
                final sp = await SharedPreferences.getInstance();
                await sp.setBool('pb_auto_resume_focus', v);
              },
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Language', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                  const SizedBox(height: 2),
                  const Text('App interface language', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                  const SizedBox(height: 10),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final (code, label) in const [('system', 'System'), ('en', 'English'), ('ko', '한국어')])
                        _optionPill(label, pb.language == code, () => pbCtrl.setLanguage(code)),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Future<AppUpdateInfo?> _fetchUpdateCatalog({bool toast = false}) async {
    if (_checkingUpdate) return _updateInfo;
    setState(() => _checkingUpdate = true);
    if (toast) ref.read(toastProvider.notifier).show('Checking for updates...');
    final info = await UpdateService().checkLatest();
    if (mounted) {
      setState(() {
        _updateInfo = info;
        _checkingUpdate = false;
      });
    }
    return info;
  }

  void _showVersionNotesSheet({
    required String badge,
    required String title,
    required String subtitle,
    required String notes,
    required Color accent,
    String? actionLabel,
    String? actionUrl,
  }) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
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
                      border: Border.all(color: accent.withValues(alpha: 0.42)),
                    ),
                    alignment: Alignment.center,
                    child: CadenzaMark(size: 22, arcColor: accent),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            badge,
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: accent, letterSpacing: 0.6),
                          ),
                        ),
                        const SizedBox(height: 4),
                        Text(title, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                        Text(subtitle, style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                constraints: const BoxConstraints(maxHeight: 260),
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.28),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: SingleChildScrollView(
                  child: Text(
                    notes.isNotEmpty ? notes : 'No release notes were published on GitHub for this version yet.',
                    style: const TextStyle(fontSize: 13, height: 1.48, color: CadenzaColors.textSecondary),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  if (actionLabel != null && actionUrl != null) ...[
                    Expanded(
                      child: SpringTap(
                        onTap: () {
                          Navigator.of(ctx).pop();
                          launchUrl(Uri.parse(actionUrl), mode: LaunchMode.externalApplication);
                        },
                        child: Container(
                          height: 44,
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(14),
                          ),
                          alignment: Alignment.center,
                          child: Text(
                            actionLabel,
                            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF0B0D12)),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                  ],
                  Expanded(
                    child: SpringTap(
                      onTap: () => Navigator.of(ctx).pop(),
                      child: Container(
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'Close',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  List<Widget> _advancedTab(ThemeSettings theme) {
    final pb = ref.watch(playbackPrefsProvider);
    final pbCtrl = ref.read(playbackPrefsProvider.notifier);
    if (_updateInfo == null && !_checkingUpdate) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _updateInfo == null && !_checkingUpdate) {
          _fetchUpdateCatalog(toast: false);
        }
      });
    }
    final info = _updateInfo;
    return [
      _pageTitle('Advanced'),
      const SizedBox(height: 14),
      _sectionHeader('Updates'),
      GlassSurface(
        borderRadius: 20,
        child: Column(
          children: [
            ListTile(
              leading: CadenzaMark(size: 30, arcColor: theme.accent, showBadge: true),
              title: const Text('Cadenza ${UpdateService.currentVersion}', style: TextStyle(fontWeight: FontWeight.w700)),
              subtitle: Text(
                info != null && info.hasUpdate
                    ? 'Update ${info.latestTag} available'
                    : 'Open-source (GPL-3.0)',
                style: TextStyle(
                  fontSize: 12.5,
                  color: info != null && info.hasUpdate ? theme.accent : CadenzaColors.textSecondary,
                ),
              ),
              trailing: OutlinedButton(
                onPressed: _checkingUpdate
                    ? null
                    : () async {
                        final res = await _fetchUpdateCatalog(toast: true);
                        if (!mounted) return;
                        if (res == null) {
                          ref.read(toastProvider.notifier).show('You’re on the latest Cadenza (v${UpdateService.currentVersion})');
                        } else if (res.hasUpdate) {
                          _showVersionNotesSheet(
                            badge: 'UPDATE AVAILABLE',
                            title: 'Cadenza ${res.latestTag} is available',
                            subtitle: 'A newer Android build is ready to download',
                            notes: res.notes,
                            accent: theme.accent,
                            actionLabel: 'Update Now',
                            actionUrl: res.apkUrl ?? res.releaseUrl,
                          );
                        } else {
                          ref.read(toastProvider.notifier).show('Cadenza ${res.latestTag} is up to date!');
                        }
                      },
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                child: Text(_checkingUpdate ? '...' : (info != null && info.hasUpdate ? 'Update' : 'Check')),
              ),
            ),
            const Divider(height: 1, indent: 16, endIndent: 16, color: Color(0x18FFFFFF)),
            ListTile(
              title: const Text('Patch notes (v${UpdateService.currentVersion})', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Read what’s new in your installed version', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              trailing: OutlinedButton(
                onPressed: () async {
                  final res = _updateInfo ?? await _fetchUpdateCatalog(toast: false);
                  if (!mounted) return;
                  _showVersionNotesSheet(
                    badge: 'PATCH NOTES',
                    title: 'Cadenza v${UpdateService.currentVersion}',
                    subtitle: 'Installed version release notes',
                    notes: res?.currentNotes ?? '',
                    accent: theme.accent,
                  );
                },
                style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
                child: const Text('Read'),
              ),
            ),
            if (info?.previousTag != null) ...[
              const Divider(height: 1, indent: 16, endIndent: 16, color: Color(0x18FFFFFF)),
              ListTile(
                title: Text('Downgrade to ${info!.previousTag}', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: const Text('Roll back to the previous release if needed', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                trailing: OutlinedButton(
                  onPressed: () => _showVersionNotesSheet(
                    badge: 'DOWNGRADE',
                    title: 'Downgrade to Cadenza ${info.previousTag}',
                    subtitle: 'Download the previous Android APK',
                    notes: info.previousNotes,
                    accent: CadenzaColors.coral,
                    actionLabel: 'Downgrade',
                    actionUrl: info.previousApkUrl ?? info.previousReleaseUrl,
                  ),
                  style: OutlinedButton.styleFrom(foregroundColor: CadenzaColors.coral),
                  child: const Text('Downgrade'),
                ),
              ),
            ],
            const Divider(height: 1, indent: 16, endIndent: 16, color: Color(0x18FFFFFF)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Auto-check updates on launch', style: TextStyle(fontWeight: FontWeight.w600)),
                value: pb.autoCheckUpdates,
                onChanged: pbCtrl.setAutoCheckUpdates,
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('Recommendations Engine'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          children: [
            _sliderRow('Taste decay window', '${pb.recDecayDays} days', pb.recDecayDays.toDouble(), 1, 90, (v) => pbCtrl.setRecDecayDays(v.round())),
            _sliderRow('Like boost', '${pb.recLikeBoost.toStringAsFixed(1)}×', pb.recLikeBoost, 0.5, 3.0, pbCtrl.setRecLikeBoost),
            _sliderRow('Max songs per artist', '${pb.recMaxPerArtist}', pb.recMaxPerArtist.toDouble(), 1, 5, (v) => pbCtrl.setRecMaxPerArtist(v.round())),
            _sliderRow('Skip artist cooldown', '${pb.recSkipArtistLimit} skips', pb.recSkipArtistLimit.toDouble(), 1, 6, (v) => pbCtrl.setRecSkipArtistLimit(v.round())),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('Custom Lyrics Source Order'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Use my source order', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Override automatic word-sync ranking with your custom priority', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.useCustomProviderOrder,
              onChanged: pbCtrl.setUseCustomProviderOrder,
            ),
            if (pb.useCustomProviderOrder) ...[
              const Divider(height: 1, color: Color(0x18FFFFFF)),
              for (var i = 0; i < pb.lyricsProviderOrder.length; i++)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Text('${i + 1}', style: const TextStyle(fontWeight: FontWeight.w800, color: CadenzaColors.textSecondary)),
                  title: Text(pb.lyricsProviderOrder[i], style: const TextStyle(fontWeight: FontWeight.w600)),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_upward_rounded, size: 17),
                        onPressed: i == 0 ? null : () => pbCtrl.moveLyricsProvider(i, i - 1),
                      ),
                      IconButton(
                        icon: const Icon(Icons.arrow_downward_rounded, size: 17),
                        onPressed: i + 1 >= pb.lyricsProviderOrder.length ? null : () => pbCtrl.moveLyricsProvider(i, i + 1),
                      ),
                    ],
                  ),
                ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('Cloud Account Sync'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(14),
        child: ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.cloud_sync_outlined, color: Colors.white),
          title: const Text('Configure Cloud Sync', style: TextStyle(fontWeight: FontWeight.w700)),
          subtitle: const Text('Set backend URL & key for Google / CD-1 binding', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
          trailing: const Icon(Icons.chevron_right_rounded, color: CadenzaColors.textTertiary),
          onTap: () => _openCloudConfigDialog(context),
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('Diagnostics'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(14),
        child: Align(
          alignment: Alignment.centerLeft,
          child: FilledButton(
            onPressed: () {
              ref.read(themeSettingsProvider.notifier).resetAll();
              ref.read(toastProvider.notifier).show('All settings reset to default.');
            },
            style: FilledButton.styleFrom(
              backgroundColor: CadenzaColors.coral.withValues(alpha: 0.22),
              foregroundColor: CadenzaColors.coral,
            ),
            child: const Text('Reset all Settings to Default', style: TextStyle(fontWeight: FontWeight.w700)),
          ),
        ),
      ),
    ];
  }

  void _openCloudConfigDialog(BuildContext context) {
    final acc = ref.read(accountProvider);
    final urlCtrl = TextEditingController(text: acc.supabaseUrl);
    final keyCtrl = TextEditingController(text: acc.supabaseAnonKey);
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: CadenzaColors.surface,
        title: const Text('Cloud Account Sync'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: urlCtrl, decoration: const InputDecoration(hintText: 'Project URL (https://...)')),
            const SizedBox(height: 8),
            TextField(controller: keyCtrl, decoration: const InputDecoration(hintText: 'Anon / Publishable Key')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
            onPressed: () {
              ref.read(accountProvider.notifier).saveSupabaseConfig(urlCtrl.text, keyCtrl.text);
              ref.read(toastProvider.notifier).show('Cloud sync configuration saved');
              Navigator.of(ctx).pop();
            },
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  // ---------------- GROUP 1: APPEARANCE ----------------

  List<Widget> _customisationTab(ThemeSettings theme) {
    final tCtrl = ref.read(themeSettingsProvider.notifier);
    final pCtrl = ref.read(appPrefsProvider.notifier);
    final curSong = ref.watch(playerProvider.select((p) => p.current));
    final wpName = theme.wallpaperPath != null ? p.basename(theme.wallpaperPath!) : 'Default Studio Slate mesh';
    final styleLabel = switch (theme.playerStyle) {
      'vinyl' => 'Vinyl',
      'minimal' => 'Minimal',
      'square' => 'Card',
      _ => 'Full',
    };

    return [
      _pageTitle('Customisation'),
      const SizedBox(height: 14),
      _sectionHeader('Live Preview & Presets'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  'LIVE PREVIEW',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.9,
                    color: Colors.white.withValues(alpha: 0.55),
                  ),
                ),
                Text(
                  '${theme.oledMode ? 'Pure OLED' : 'Studio Slate'} · $styleLabel',
                  style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: theme.accent),
                ),
              ],
            ),
            const SizedBox(height: 10),
            AnimatedContainer(
              duration: const Duration(milliseconds: 240),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: theme.oledMode ? Colors.black : CadenzaColors.bg,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: theme.accent.withValues(alpha: 0.35)),
              ),
              child: Row(
                children: [
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 240),
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: theme.accent.withValues(alpha: 0.20),
                      borderRadius: BorderRadius.circular(
                        theme.playerStyle == 'vinyl' ? 22 : (theme.coverRounding * 0.65).clamp(4.0, 14.0),
                      ),
                      border: Border.all(color: theme.accent.withValues(alpha: 0.55)),
                    ),
                    child: Icon(
                      theme.playerStyle == 'vinyl' ? Icons.album_rounded : Icons.music_note_rounded,
                      color: theme.accent,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          curSong?.title ?? 'Midnight City',
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          curSong?.artist ?? 'Cadenza Live Preview',
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                        ),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(2),
                          child: LinearProgressIndicator(
                            value: 0.58,
                            minHeight: 3.5,
                            backgroundColor: Colors.white.withValues(alpha: 0.14),
                            valueColor: AlwaysStoppedAnimation<Color>(theme.accent),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 10),
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(color: theme.accent, shape: BoxShape.circle),
                    child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 20),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (key, label) in const [
                  ('slate', 'Studio Slate'),
                  ('oled', 'Pure OLED'),
                  ('vinyl', 'Warm Vinyl'),
                  ('glass', 'Midnight Glass'),
                  ('minimal', 'Minimal Mono'),
                ])
                  _optionPill(label, false, () {
                    tCtrl.applyThemePreset(key);
                    pCtrl.setEdgeToEdge(key == 'slate' || key == 'oled' || key == 'glass');
                    ref.read(toastProvider.notifier).show('$label theme applied');
                  }),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pure Black OLED mode', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('True #000000 canvas for zero backlight glow & battery savings', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: theme.oledMode,
              onChanged: tCtrl.setOledMode,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Cover color theming', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Dynamically tint accents to match the playing album cover', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: theme.coverColorTheming,
              onChanged: (v) {
                tCtrl.setCoverColorTheming(v);
                if (v && curSong != null && curSong.thumbnail.isNotEmpty) {
                  tCtrl.syncCoverAccent(curSong.thumbnail);
                }
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('Theme & Wallpaper'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('Accent color', style: TextStyle(fontWeight: FontWeight.w700)),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (name, col) in CadenzaColors.namedAccents)
                  GestureDetector(
                    onTap: () => tCtrl.setAccent(col),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                      decoration: BoxDecoration(
                        color: theme.accent == col ? Colors.white : Colors.white.withValues(alpha: 0.08),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(width: 10, height: 10, decoration: BoxDecoration(color: col, shape: BoxShape.circle)),
                          const SizedBox(width: 6),
                          Text(
                            name,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: theme.accent == col ? Colors.black : CadenzaColors.text,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text('Workspace wallpaper', style: TextStyle(fontWeight: FontWeight.w700)),
                      Text(wpName, maxLines: 1, overflow: TextOverflow.fade, style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                    ],
                  ),
                ),
                FilledButton(
                  onPressed: _pickWallpaper,
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(horizontal: 14)),
                  child: const Text('Change', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                ),
                if (theme.wallpaperPath != null) ...[
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: () => tCtrl.setWallpaper(null),
                    style: FilledButton.styleFrom(backgroundColor: CadenzaColors.coral.withValues(alpha: 0.2), foregroundColor: CadenzaColors.coral, padding: const EdgeInsets.symmetric(horizontal: 12)),
                    child: const Text('Clear', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 12),
            _sliderRow('Wallpaper opacity', '${(theme.wallpaperOpacity * 100).round()}%', theme.wallpaperOpacity, 0.05, 1.0, tCtrl.setWallpaperOpacity),
            _sliderRow('Wallpaper blur', '${theme.wallpaperBlur.round()} px', theme.wallpaperBlur, 0, 40, tCtrl.setWallpaperBlur),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('Liquid Glass'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Liquid Glass', style: TextStyle(fontWeight: FontWeight.w700)),
              value: theme.liquidGlass,
              onChanged: tCtrl.toggleLiquidGlass,
            ),
            if (theme.liquidGlass) ...[
              _sliderRow('Liquid Glass intensity', '${theme.liquidIntensity}%', theme.liquidIntensity.toDouble(), 20, 100, (v) => tCtrl.setIntensity(v.round())),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('Specular glass rim', style: TextStyle(fontWeight: FontWeight.w600)),
                value: theme.liquidRim,
                onChanged: tCtrl.toggleRim,
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('Layout & Motion'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sliderRow('Cover rounding', '${theme.coverRounding.round()} px', theme.coverRounding, 0, 24, tCtrl.setCoverRounding),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Animated ambient backdrop', style: TextStyle(fontWeight: FontWeight.w600)),
              value: theme.animatedBackdrop,
              onChanged: tCtrl.setAnimatedBackdrop,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Blur & frosted chrome', style: TextStyle(fontWeight: FontWeight.w600)),
              value: theme.blurEnabled,
              onChanged: tCtrl.setBlurEnabled,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Motion & spring animations', style: TextStyle(fontWeight: FontWeight.w600)),
              value: theme.animationsEnabled,
              onChanged: tCtrl.setAnimationsEnabled,
            ),
            const SizedBox(height: 6),
            const Text('Blur quality', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (k, lbl) in const [('ultraLow', 'Ultra Low'), ('low', 'Low'), ('high', 'High')])
                  _optionPill(lbl, theme.blurQuality == k, () => tCtrl.setBlurQuality(k)),
              ],
            ),
            const SizedBox(height: 12),
            const Text('Ambient particles', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final (k, lbl) in const [('off', 'Off'), ('stardust', 'Stardust'), ('embers', 'Embers'), ('aurora', 'Aurora')])
                  _optionPill(lbl, theme.ambientParticles == k, () => tCtrl.setAmbientParticles(k)),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _nowPlayingTab(ThemeSettings theme, AppPrefs prefs) {
    final tCtrl = ref.read(themeSettingsProvider.notifier);
    final pCtrl = ref.read(appPrefsProvider.notifier);
    final pb = ref.watch(playbackPrefsProvider);
    final pbCtrl = ref.read(playbackPrefsProvider.notifier);

    return [
      _pageTitle('Now playing'),
      const SizedBox(height: 14),
      _sectionHeader('Player style'),
      Row(
        children: [
          Expanded(
            child: _playerStyleCard('Full', theme.playerStyle == 'edge', () {
              tCtrl.setPlayerStyle('edge');
              pCtrl.setEdgeToEdge(true);
            }),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _playerStyleCard('Card', theme.playerStyle == 'square', () {
              tCtrl.setPlayerStyle('square');
              pCtrl.setEdgeToEdge(false);
            }),
          ),
        ],
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(
            child: _playerStyleCard('Vinyl', theme.playerStyle == 'vinyl', () {
              tCtrl.setPlayerStyle('vinyl');
              pCtrl.setEdgeToEdge(false);
            }),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: _playerStyleCard('Minimal', theme.playerStyle == 'minimal', () {
              tCtrl.setPlayerStyle('minimal');
              pCtrl.setEdgeToEdge(false);
            }),
          ),
        ],
      ),
      const SizedBox(height: 14),
      _sectionHeader('Seekbar style'),
      Row(
        children: [
          for (final (key, label) in const [
            ('wavelength', 'Wavelength'),
            ('wavey', 'Wavey'),
            ('simple', 'Simple'),
          ]) ...[
            Expanded(
              child: _playerStyleCard(label, theme.seekbarStyle == key, () {
                tCtrl.setSeekbarStyle(key);
              }),
            ),
            if (key != 'simple') const SizedBox(width: 8),
          ],
        ],
      ),
      const SizedBox(height: 12),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('High Quality Song Cover', style: TextStyle(fontWeight: FontWeight.w600)),
          subtitle: const Text(
            'Loads crisp 1200px artwork on Now Playing (uses smooth 360px when off)',
            style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
          ),
          value: prefs.highQualityCover,
          onChanged: pCtrl.setHighQualityCover,
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('Lyrics'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const SizedBox(height: 6),
            const Text('Preferred lyrics engine', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5)),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final src in const ['Auto', 'BetterLyrics', 'Unison', 'YouLyPlus', 'SimpMusic', 'LRCLIB', 'Deezer'])
                  _optionPill(src, pb.lyricsSource == src, () => pbCtrl.setLyricsSource(src)),
              ],
            ),
            const SizedBox(height: 6),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Romanise non-Latin lyrics', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Show Hangul & Japanese pronunciation lines', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.romanizeLyrics,
              onChanged: pbCtrl.setRomanizeLyrics,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Readings in Hangul', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Japanese & Chinese readings in Hangul', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.hangulReadings,
              onChanged: pbCtrl.setHangulReadings,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Lyrics translation (Google)', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Show translated lyrics beneath each line', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.lyricsTranslateEnabled,
              onChanged: pbCtrl.setLyricsTranslateEnabled,
            ),
            if (pb.lyricsTranslateEnabled)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final (code, lbl) in const [
                      ('en', 'English'),
                      ('tl', 'Tagalog'),
                      ('ko', 'Korean'),
                      ('ja', 'Japanese'),
                      ('es', 'Spanish'),
                      ('fr', 'French'),
                    ])
                      _optionPill(lbl, pb.lyricsTranslateLang == code, () => pbCtrl.setLyricsTranslateLang(code)),
                  ],
                ),
              ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Distance blur', style: TextStyle(fontWeight: FontWeight.w600)),
              value: theme.distanceBlur,
              onChanged: tCtrl.setDistanceBlur,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('High quality bloom', style: TextStyle(fontWeight: FontWeight.w600)),
              value: theme.highBloom,
              onChanged: tCtrl.setHighBloom,
            ),
            _sliderRow('Lyrics text size', '${(theme.lyricsTextScale * 100).round()}%', theme.lyricsTextScale, 0.75, 1.4, tCtrl.setLyricsTextScale),
            _sliderRow('Lyrics timing offset', '${(theme.lyricsOffsetMs / 1000.0).toStringAsFixed(2)}s', theme.lyricsOffsetMs.toDouble(), -3000, 3000, (v) => tCtrl.setLyricsOffsetMs(v.round())),
          ],
        ),
      ),
      const SizedBox(height: 16),
      _sectionHeader('Visuals & Animated Covers'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Audio visualizer', style: TextStyle(fontWeight: FontWeight.w600)),
              value: theme.audioVisualizer,
              onChanged: tCtrl.setAudioVisualizer,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Animated covers', style: TextStyle(fontWeight: FontWeight.w600)),
              value: theme.animatedCovers,
              onChanged: tCtrl.setAnimatedCovers,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('High quality animated covers', style: TextStyle(fontWeight: FontWeight.w600)),
              value: theme.canvasHighQuality,
              onChanged: tCtrl.setCanvasHighQuality,
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Canvas background wash', style: TextStyle(fontWeight: FontWeight.w600)),
              value: theme.canvasBackground,
              onChanged: tCtrl.setCanvasBackground,
            ),
          ],
        ),
      ),
    ];
  }

  Widget _playerStyleCard(String label, bool active, VoidCallback onTap) {
    final isVinyl = label == 'Vinyl';
    final isMinimal = label == 'Minimal';
    final isSquare = label == 'Card';
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final cover = ref.watch(playerProvider.select((p) => p.current?.thumbnail ?? ''));
    return SpringTap(
      pressedScale: 0.96,
      onTap: onTap,
      child: GlassSurface(
        borderRadius: 18,
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            // Portrait Mobile Phone Mockup Preview (`settings.rs:mobile_style_picture`)
            Container(
              height: 138,
              width: 84,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isMinimal
                      ? const [Color(0xFF0A0C12), Color(0xFF05060A)]
                      : const [Color(0xFF151926), Color(0xFF0B0E15)],
                ),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: active ? accent.withValues(alpha: 0.85) : Colors.white.withValues(alpha: 0.18),
                  width: active ? 1.4 : 1.0,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(13),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (isVinyl)
                      Positioned(
                        top: 16,
                        left: 12,
                        right: 12,
                        child: Container(
                          height: 60,
                          width: 60,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF0A0B0F),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.24), width: 1.0),
                            boxShadow: [
                              BoxShadow(color: accent.withValues(alpha: 0.22), blurRadius: 12),
                            ],
                          ),
                          child: Stack(
                            alignment: Alignment.center,
                            children: [
                              Container(
                                width: 44,
                                height: 44,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.09), width: 0.8),
                                ),
                              ),
                              ClipOval(
                                child: SizedBox(
                                  width: 28,
                                  height: 28,
                                  child: cover.isNotEmpty
                                      ? CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover, memCacheWidth: 120)
                                      : Container(color: accent.withValues(alpha: 0.55)),
                                ),
                              ),
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: const Color(0xFF0A0B0F),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.35), width: 0.8),
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    else if (isMinimal)
                      Positioned(
                        top: 26,
                        left: 24,
                        right: 24,
                        child: Container(
                          height: 36,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(7),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 0.8),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(6),
                            child: cover.isNotEmpty
                                ? CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover, memCacheWidth: 120)
                                : Container(color: accent.withValues(alpha: 0.45)),
                          ),
                        ),
                      )
                    else if (!isSquare)
                      Positioned(
                        top: 0,
                        left: 0,
                        right: 0,
                        height: 84,
                        child: ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (r) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.white, Colors.white, Colors.transparent],
                            stops: [0.0, 0.50, 1.0],
                          ).createShader(r),
                          child: cover.isNotEmpty
                              ? CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover, memCacheWidth: 160)
                              : Container(color: accent.withValues(alpha: 0.45)),
                        ),
                      )
                    else
                      Positioned(
                        top: 16,
                        left: 13,
                        right: 13,
                        child: Container(
                          height: 56,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(8),
                            boxShadow: [
                              BoxShadow(color: accent.withValues(alpha: 0.25), blurRadius: 12),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: cover.isNotEmpty
                                ? CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover, memCacheWidth: 160)
                                : Container(color: accent.withValues(alpha: 0.45)),
                          ),
                        ),
                      ),
                    // Top drag handle pill
                    Positioned(
                      top: 5,
                      left: 28,
                      right: 28,
                      child: Container(
                        height: 2.2,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.45),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    // Mini lyrics line + title + accent seekbar + play dot
                    Positioned(
                      left: 9,
                      right: 9,
                      bottom: 10,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: Container(
                              width: 44,
                              height: 3,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.78),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            width: 38,
                            height: 3.5,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(2),
                            ),
                          ),
                          const SizedBox(height: 6),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(2),
                            child: LinearProgressIndicator(
                              value: 0.58,
                              minHeight: 2.5,
                              backgroundColor: Colors.white.withValues(alpha: 0.18),
                              valueColor: AlwaysStoppedAnimation<Color>(accent),
                            ),
                          ),
                          const SizedBox(height: 6),
                          Center(
                            child: Container(
                              width: 12,
                              height: 10,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.88),
                                borderRadius: BorderRadius.circular(3.5),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 10),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Flexible(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
                  ),
                ),
                Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: active ? Colors.white : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: active
                      ? const Icon(Icons.check_rounded, color: Colors.black, size: 14)
                      : null,
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  // ---------------- GROUP 2: AUDIO ----------------

  List<Widget> _audioLabTab(ThemeSettings theme) {
    final lab = ref.watch(audioLabProvider);
    final labCtrl = ref.read(audioLabProvider.notifier);
    final playing = ref.watch(playerProvider).playing;
    const bandLabels = ['60Hz', '230Hz', '910Hz', '3.6k', '14k'];

    return [
      _pageTitle('Sound Deck'),
      const SizedBox(height: 14),

      // 1. Audio Quality (Auto / High / Low)
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.high_quality_rounded, size: 19, color: Colors.white),
                const SizedBox(width: 8),
                const Text('Audio Quality', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const Spacer(),
                Text(lab.audioQuality, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: theme.accent)),
              ],
            ),
            const SizedBox(height: 4),
            const Text(
              'Auto balances quality and speed; High picks maximum bitrate; Low saves mobile data.',
              style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              children: [
                for (final q in const ['Auto', 'High', 'Low'])
                  ChoiceChip(
                    label: Text(q),
                    selected: lab.audioQuality == q,
                    selectedColor: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    side: BorderSide.none,
                    labelStyle: TextStyle(
                      color: lab.audioQuality == q ? Colors.black : Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                    onSelected: (_) => labCtrl.setAudioQuality(q),
                  ),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),

      // 2. Equalizer (5-Band Android Hardware EQ)
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.equalizer_rounded, size: 19, color: Colors.white),
                const SizedBox(width: 8),
                const Text('Equalizer', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const Spacer(),
                Switch(
                  value: lab.eqEnabled,
                  onChanged: labCtrl.setEqEnabled,
                ),
              ],
            ),
            Wrap(
              spacing: 7,
              runSpacing: 7,
              children: [
                for (final preset in kEqPresets.keys)
                  ChoiceChip(
                    label: Text(preset),
                    selected: lab.eqEnabled && lab.eqPreset == preset,
                    selectedColor: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    side: BorderSide.none,
                    labelStyle: TextStyle(
                      color: (lab.eqEnabled && lab.eqPreset == preset) ? Colors.black : Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                    onSelected: (_) => labCtrl.setEqPreset(preset),
                  ),
              ],
            ),
            if (lab.eqEnabled) ...[
              const SizedBox(height: 12),
              for (var i = 0; i < lab.eqBandsDb.length && i < bandLabels.length; i++)
                _sliderRow(
                  bandLabels[i],
                  '${lab.eqBandsDb[i] >= 0 ? '+' : ''}${lab.eqBandsDb[i].toStringAsFixed(1)} dB',
                  lab.eqBandsDb[i],
                  -10.0,
                  10.0,
                  (v) => labCtrl.setEqBand(i, v),
                ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),

      // 3. 8D Audio
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.surround_sound_rounded, size: 19, color: Colors.white),
                const SizedBox(width: 8),
                const Text('8D Audio', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const Spacer(),
                Switch(
                  value: lab.eightDEnabled,
                  onChanged: (v) => labCtrl.setEightD(enabled: v),
                ),
              ],
            ),
            const Text(
              'Spatial surround orbit around your headphones.',
              style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
            ),
            if (lab.eightDEnabled) ...[
              const SizedBox(height: 10),
              _sliderRow(
                'Orbit speed',
                '${lab.eightDSpeed.toStringAsFixed(2)} Hz',
                lab.eightDSpeed,
                0.08,
                0.80,
                (v) => labCtrl.setEightD(speed: v),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),

      // 4. Peak Limiter & Meters
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.graphic_eq_rounded, size: 19, color: Colors.white),
                const SizedBox(width: 8),
                const Text('Peak Limiter & Meters', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const Spacer(),
                Switch(
                  value: lab.limiterEnabled,
                  onChanged: (v) => labCtrl.setLimiter(enabled: v),
                ),
              ],
            ),
            if (lab.limiterEnabled) ...[
              _sliderRow(
                'Ceiling',
                '${lab.ceilingDb.toStringAsFixed(1)} dB',
                lab.ceilingDb,
                -12.0,
                0.0,
                (v) => labCtrl.setLimiter(ceilingDb: v),
              ),
              const SizedBox(height: 8),
              // Live L/R level meter bars
              Row(
                children: [
                  const Text('L', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: playing ? (0.62 + (lab.ceilingDb / 30.0)).clamp(0.15, 0.94) : 0.04,
                        minHeight: 6,
                        backgroundColor: Colors.white.withValues(alpha: 0.10),
                        valueColor: AlwaysStoppedAnimation<Color>(CadenzaColors.emerald),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  const Text('R', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
                  const SizedBox(width: 8),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: LinearProgressIndicator(
                        value: playing ? (0.58 + (lab.ceilingDb / 30.0)).clamp(0.15, 0.92) : 0.04,
                        minHeight: 6,
                        backgroundColor: Colors.white.withValues(alpha: 0.10),
                        valueColor: AlwaysStoppedAnimation<Color>(CadenzaColors.emerald),
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),

      // 5. Reverb
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.waves_rounded, size: 19, color: Colors.white),
                const SizedBox(width: 8),
                const Text('Reverb', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 15)),
                const Spacer(),
                Switch(
                  value: lab.reverbEnabled,
                  onChanged: (v) => labCtrl.setReverb(enabled: v),
                ),
              ],
            ),
            if (lab.reverbEnabled) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final r in const ['Small Room', 'Studio', 'Concert Hall', 'Cathedral'])
                    ChoiceChip(
                      label: Text(r),
                      selected: lab.reverbPreset == r,
                      selectedColor: Colors.white,
                      backgroundColor: Colors.white.withValues(alpha: 0.08),
                      side: BorderSide.none,
                      labelStyle: TextStyle(
                        color: lab.reverbPreset == r ? Colors.black : Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12,
                      ),
                      onSelected: (_) => labCtrl.setReverb(preset: r),
                    ),
                ],
              ),
              const SizedBox(height: 10),
              _sliderRow(
                'Wet Mix',
                '${(lab.reverbMix * 100).round()}%',
                lab.reverbMix,
                0.05,
                0.85,
                (v) => labCtrl.setReverb(mix: v),
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 12),

      // 6. Speed & Vibe (pure pitch-preserved playback speed)
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _sliderRow(
              'Speed & Vibe',
              '${lab.playbackSpeed.toStringAsFixed(2)}×',
              lab.playbackSpeed,
              0.50,
              2.00,
              labCtrl.setCustomSpeed,
            ),
            const Text(
              'Adjusts playback speed cleanly while keeping the original vocal pitch intact.',
              style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final e in const [
                  ('0.75×', 0.75),
                  ('0.85×', 0.85),
                  ('1.0× Normal', 1.0),
                  ('1.15×', 1.15),
                  ('1.25×', 1.25),
                  ('1.5×', 1.50),
                ])
                  ChoiceChip(
                    label: Text(e.$1),
                    selected: (lab.playbackSpeed - e.$2).abs() < 0.02,
                    selectedColor: Colors.white,
                    backgroundColor: Colors.white.withValues(alpha: 0.08),
                    side: BorderSide.none,
                    labelStyle: TextStyle(
                      color: (lab.playbackSpeed - e.$2).abs() < 0.02 ? Colors.black : Colors.white,
                      fontWeight: FontWeight.w700,
                      fontSize: 12,
                    ),
                    onSelected: (_) => labCtrl.setCustomSpeed(e.$2),
                  ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _playbackTab(ThemeSettings theme) {
    final lab = ref.watch(audioLabProvider);
    final labCtrl = ref.read(audioLabProvider.notifier);
    final pb = ref.watch(playbackPrefsProvider);
    final pbCtrl = ref.read(playbackPrefsProvider.notifier);

    return [
      _pageTitle('Playback'),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Autoplay radio', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text(
                'Automatically queue related studio tracks when your queue ends.',
                style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
              ),
              value: pb.autoplayRadio,
              onChanged: pbCtrl.setAutoplayRadio,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Even out songs', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Keep volume consistent across tracks', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.evenOutSongs,
              onChanged: (v) {
                pbCtrl.setEvenOutSongs(v);
                labCtrl.setLimiter(enabled: v);
              },
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Save last state', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Remember your queue & position across restarts', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.saveLastState,
              onChanged: pbCtrl.setSaveLastState,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Keep shuffle on', style: TextStyle(fontWeight: FontWeight.w600)),
              value: pb.keepShuffleOn,
              onChanged: pbCtrl.setKeepShuffleOn,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Skip silence', style: TextStyle(fontWeight: FontWeight.w600)),
              value: pb.skipSilence,
              onChanged: pbCtrl.setSkipSilence,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Pause when muted', style: TextStyle(fontWeight: FontWeight.w600)),
              value: pb.pauseWhenMuted,
              onChanged: pbCtrl.setPauseWhenMuted,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('SoundCloud fallback', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Stream via SoundCloud if YouTube stream is temporarily blocked', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.soundcloudFallback,
              onChanged: pbCtrl.setSoundcloudFallback,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Smart offline auto-cache', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Automatically keep your Liked & Top 25 tracks cached on Wi-Fi', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              value: pb.smartOfflineCache,
              onChanged: pbCtrl.setSmartOfflineCache,
            ),
            const Divider(height: 1, color: Color(0x18FFFFFF)),
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: _sliderRow(
                'Crossfade',
                pb.crossfadeSecs == 0 ? 'Off' : '${pb.crossfadeSecs}s',
                pb.crossfadeSecs.toDouble(),
                0,
                12,
                (v) => pbCtrl.setCrossfadeSecs(v.round()),
              ),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      _sectionHeader('RECOMMENDATION VIBE'),
      Row(
        children: [
          for (final (key, label) in const [
            ('mainstream', 'Mainstream'),
            ('balanced', 'Balanced'),
            ('deep_cuts', 'Deep Cuts'),
          ]) ...[
            Expanded(
              child: _playerStyleCard(label, pb.recommendationVibe == key, () {
                pbCtrl.setRecommendationVibe(key);
              }),
            ),
            if (key != 'deep_cuts') const SizedBox(width: 8),
          ],
        ],
      ),
      const SizedBox(height: 14),
      _sectionHeader('RELATED'),
      GlassSurface(
        borderRadius: 18,
        child: Column(
          children: [
            _hubItem(
              Icons.compare_arrows_rounded,
              'Transition',
              lab.transitionMode == 'Gapless' ? 'Gapless · Open in Sound Deck' : '${lab.transitionMode} · ${lab.fadeSeconds}s',
              () {
                _openSub(2, 0);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _audioLabKey.currentState?.openPage(AudioLabPage.transition);
                });
              },
              tint: theme.accent,
            ),
            _hubDivider(),
            _hubItem(
              Icons.auto_awesome_rounded,
              'Audio Quality',
              '${lab.audioQuality} · Open in Sound Deck',
              () {
                _openSub(2, 0);
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _audioLabKey.currentState?.openPage(AudioLabPage.quality);
                });
              },
              tint: CadenzaColors.cyan,
            ),
            _hubDivider(),
            _hubItem(
              Icons.chat_bubble_outline_rounded,
              'Now playing',
              'Lyrics, cover layout & visualizer',
              () => _openSub(1, 1),
              tint: const Color(0xFFA78BFA),
            ),
          ],
        ),
      ),
    ];
  }

  // ---------------- GROUP 3: LIBRARY & DATA ----------------

  List<Widget> _localMusicTab(ThemeSettings theme) {
    final localTracks = ref.watch(localMusicProvider);
    final localCtrl = ref.read(localMusicProvider.notifier);
    final playerCtrl = ref.read(playerProvider.notifier);

    return [
      _pageTitle('Local music'),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Import MP3, FLAC, M4A, WAV, or OGG files stored on your phone for offline playback.',
              style: TextStyle(fontSize: 13, color: CadenzaColors.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              onPressed: () async {
                final count = await localCtrl.pickAudioFiles();
                if (count > 0) {
                  ref.read(toastProvider.notifier).show('Added $count local audio file${count == 1 ? '' : 's'}');
                }
              },
              icon: const Icon(Icons.add_rounded),
              label: const Text('Add local audio files', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
      const SizedBox(height: 14),
      if (localTracks.isNotEmpty)
        GlassSurface(
          borderRadius: 20,
          child: Column(
            children: [
              for (var i = 0; i < localTracks.length; i++) ...[
                if (i > 0) const Divider(height: 1, indent: 56, color: Color(0x16FFFFFF)),
                ListTile(
                  leading: const Icon(Icons.audio_file_rounded, color: Colors.white),
                  title: Text(localTracks[i].title, maxLines: 1, overflow: TextOverflow.fade, style: const TextStyle(fontWeight: FontWeight.w700)),
                  subtitle: Text(localTracks[i].artist, maxLines: 1, overflow: TextOverflow.fade, style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                  trailing: IconButton(
                    icon: const Icon(Icons.close_rounded, size: 17, color: CadenzaColors.textTertiary),
                    onPressed: () => localCtrl.removeTrack(localTracks[i].localPath!),
                  ),
                  onTap: () => playerCtrl.playList(localTracks, i),
                ),
              ],
            ],
          ),
        ),
    ];
  }

  List<Widget> _storageTab(ThemeSettings theme) {
    final lib = ref.watch(libraryProvider);
    final acc = ref.watch(accountProvider);

    return [
      _pageTitle('Storage & Telemetry'),
      const SizedBox(height: 14),
      Row(
        children: [
          Expanded(
            child: GlassSurface(
              borderRadius: 16,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Liked Songs', style: TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary)),
                  const SizedBox(height: 6),
                  Text(
                    '${lib.likedSongs.length}',
                    style: const TextStyle(fontFamily: 'Outfit', fontSize: 23, fontWeight: FontWeight.w800, letterSpacing: -0.4),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: GlassSurface(
              borderRadius: 16,
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text('Offline Audio', style: TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary)),
                  const SizedBox(height: 6),
                  Text(
                    '${lib.downloads.length} tracks',
                    style: const TextStyle(fontFamily: 'Outfit', fontSize: 23, fontWeight: FontWeight.w800, letterSpacing: -0.4),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 18,
        child: Column(
          children: [
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: _iconBadge(Icons.cleaning_services_outlined, tint: CadenzaColors.cyan),
              title: const Text('Clear artwork cache', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              subtitle: const Text('Frees temporary cached album covers', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              onTap: () {
                PaintingBinding.instance.imageCache.clear();
                PaintingBinding.instance.imageCache.clearLiveImages();
                ref.read(toastProvider.notifier).show('Artwork cache cleared');
              },
            ),
            _hubDivider(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: _iconBadge(Icons.delete_sweep_outlined, tint: CadenzaColors.coral),
              title: const Text('Clear all offline downloads', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5, color: CadenzaColors.coral)),
              subtitle: Text('${lib.downloads.length} saved audio tracks on device', style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              onTap: lib.downloads.isEmpty
                  ? null
                  : () async {
                      final tracks = List.of(lib.downloads);
                      for (final s in tracks) {
                        await ref.read(libraryProvider.notifier).toggleDownload(s);
                      }
                      ref.read(toastProvider.notifier).show('Cleared ${tracks.length} offline downloads');
                    },
            ),
            _hubDivider(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: _iconBadge(Icons.upload_file_rounded, tint: CadenzaColors.emerald),
              title: const Text('Export library backup (.json)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              subtitle: const Text('Save liked songs & full playlists to device storage', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              onTap: () async {
                try {
                  final dir = await getApplicationDocumentsDirectory();
                  final file = File('${dir.path}/cadenza_backup.json');
                  final payload = {
                    'cadenzaId': acc.activeCadenzaId,
                    'exportedAt': DateTime.now().toIso8601String(),
                    'liked': lib.likedSongs.map((s) => s.toJson()).toList(),
                    'playlists': lib.playlists
                        .map((pl) => {
                              'id': pl.id,
                              'name': pl.name,
                              'description': pl.description,
                              'coverPath': pl.coverPath,
                              'isPinned': pl.isPinned,
                              'songs': pl.songs.map((s) => s.toJson()).toList(),
                            })
                        .toList(),
                  };
                  await file.writeAsString(const JsonEncoder.withIndent('  ').convert(payload));
                  ref.read(toastProvider.notifier).show('Backup saved to ${p.basename(file.path)}');
                } catch (_) {
                  ref.read(toastProvider.notifier).show('Backup export failed', isError: true);
                }
              },
            ),
            _hubDivider(),
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              leading: _iconBadge(Icons.download_for_offline_outlined, tint: theme.accent),
              title: const Text('Import library backup (.json)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              subtitle: const Text('Restore liked songs & playlists from a Cadenza backup', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
              onTap: () async {
                try {
                  final res = await FilePicker.platform.pickFiles(
                    type: FileType.custom,
                    allowedExtensions: ['json'],
                  );
                  final path = res?.files.single.path;
                  if (path == null || path.isEmpty) return;
                  final content = await File(path).readAsString();
                  final msg = await ref.read(libraryProvider.notifier).importBackupJson(content);
                  ref.read(toastProvider.notifier).show(msg);
                } catch (_) {
                  ref.read(toastProvider.notifier).show('Could not import backup file', isError: true);
                }
              },
            ),
          ],
        ),
      ),
      const SizedBox(height: 18),
      _sectionHeader('Telemetry (RA 10173)'),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable anonymized telemetry', style: TextStyle(fontWeight: FontWeight.w700)),
              value: ref.watch(playbackPrefsProvider).telemetryEnabled,
              onChanged: ref.read(playbackPrefsProvider.notifier).setTelemetryEnabled,
            ),
            if (ref.watch(playbackPrefsProvider).telemetryEnabled) ...[
              const Divider(height: 1, color: Color(0x18FFFFFF)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Sync completed plays', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: ref.watch(playbackPrefsProvider).telemetrySyncPlays,
                onChanged: ref.read(playbackPrefsProvider.notifier).setTelemetrySyncPlays,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Sync skip signals', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: ref.watch(playbackPrefsProvider).telemetrySyncSkips,
                onChanged: ref.read(playbackPrefsProvider.notifier).setTelemetrySyncSkips,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Include track title & artist', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: ref.watch(playbackPrefsProvider).telemetrySyncMetadata,
                onChanged: ref.read(playbackPrefsProvider.notifier).setTelemetrySyncMetadata,
              ),
            ],
            const Text(
              'Strictly opt-in (off by default). Only shares your pseudonymous Cadenza ID and playback signals — never your name, email, or account credentials.',
              style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary, height: 1.4),
            ),
            const SizedBox(height: 12),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('ID · ${acc.activeCadenzaId}', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
                TextButton(
                  onPressed: () async {
                    final ok = await ref.read(accountProvider.notifier).deleteMyTelemetry();
                    ref.read(toastProvider.notifier).show(
                          ok ? 'Deleted all synced telemetry data' : 'No cloud telemetry rows found',
                        );
                  },
                  child: const Text('Delete my telemetry', style: TextStyle(color: CadenzaColors.coral, fontWeight: FontWeight.w700)),
                ),
              ],
            ),
          ],
        ),
      ),
    ];
  }

  List<Widget> _telemetryTab(ThemeSettings theme, DiscordState discord) {
    return [
      _pageTitle('Telemetry'),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable anonymized telemetry', style: TextStyle(fontWeight: FontWeight.w700)),
              value: ref.watch(playbackPrefsProvider).telemetryEnabled,
              onChanged: ref.read(playbackPrefsProvider.notifier).setTelemetryEnabled,
            ),
            if (ref.watch(playbackPrefsProvider).telemetryEnabled) ...[
              const Divider(height: 1, color: Color(0x18FFFFFF)),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Sync completed plays', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: ref.watch(playbackPrefsProvider).telemetrySyncPlays,
                onChanged: ref.read(playbackPrefsProvider.notifier).setTelemetrySyncPlays,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Sync skip signals', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: ref.watch(playbackPrefsProvider).telemetrySyncSkips,
                onChanged: ref.read(playbackPrefsProvider.notifier).setTelemetrySyncSkips,
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                title: const Text('Include track title & artist', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                value: ref.watch(playbackPrefsProvider).telemetrySyncMetadata,
                onChanged: ref.read(playbackPrefsProvider.notifier).setTelemetrySyncMetadata,
              ),
            ],
            const Text(
              'Telemetry is strictly opt-in (off by default) and only shares your anonymous Cadenza ID and playback signals — never your name, email, or account details.',
              style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary, height: 1.4),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text('Cadenza ID', style: TextStyle(fontWeight: FontWeight.w700)),
            Text(discord.cadenzaId ?? 'Guest', style: const TextStyle(color: CadenzaColors.textSecondary, fontWeight: FontWeight.w700)),
          ],
        ),
      ),
    ];
  }

  // ---------------- DISCORD DETAIL SUBPAGE ----------------

  Widget _buildDiscordDetail(DiscordState discord, Color accent, double top) {
    final ctrl = ref.read(discordRpcProvider.notifier);
    final player = ref.watch(playerProvider);
    final song = player.current;

    return ListView(
      padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 12, CadenzaMetrics.gutter, 150),
      children: [
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _closeIntegration,
            style: TextButton.styleFrom(
              foregroundColor: CadenzaColors.textSecondary,
              backgroundColor: Colors.white.withValues(alpha: 0.08),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
            ),
            icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 14),
            label: const Text('Integrations', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600)),
          ),
        ),
        const SizedBox(height: 10),
        _pageTitle('Discord Rich Presence'),
        const SizedBox(height: 14),
        // Live Discord Profile Preview Card (#111214)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF111214),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('LISTENING TO CADENZA', style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.8, color: Color(0xFFB5BAC1))),
              const SizedBox(height: 10),
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 64,
                      height: 64,
                      child: (song != null && song.thumbnail.isNotEmpty)
                          ? CachedNetworkImage(imageUrl: song.thumbnail, fit: BoxFit.cover)
                          : Container(color: CadenzaColors.surfaceElevated, alignment: Alignment.center, child: CadenzaMark(size: 28, arcColor: accent)),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(song?.title ?? 'Song name', maxLines: 1, overflow: TextOverflow.fade, style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFFDBDEE1), fontSize: 14.5)),
                        Text(song?.artist ?? 'Artist', maxLines: 1, overflow: TextOverflow.fade, style: const TextStyle(color: Color(0xFFB5BAC1), fontSize: 12.5)),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(2),
                child: LinearProgressIndicator(
                  value: song != null ? player.progress : 0.35,
                  minHeight: 3.5,
                  backgroundColor: Colors.white.withValues(alpha: 0.14),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                discord.isConnected
                    ? 'Discord RPC Connected — showing on your profile.'
                    : discord.hasTokens
                        ? 'Authorized — connecting to Discord…'
                        : 'Authorize Cadenza through the official Discord app to show what you’re listening to on your profile.',
                style: TextStyle(fontSize: 13, color: discord.isConnected ? CadenzaColors.emerald : CadenzaColors.textSecondary, height: 1.4),
              ),
              if (discord.lastError != null && discord.lastError!.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(discord.lastError!, style: const TextStyle(fontSize: 12, color: CadenzaColors.coral)),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  FilledButton(
                    onPressed: discord.authorizing ? null : ctrl.authorize,
                    style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                    child: Text(
                      discord.authorizing ? 'Opening Discord…' : (discord.hasTokens ? 'Re-authorize Discord' : 'Authorize with Discord'),
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                  ),
                  if (discord.hasTokens)
                    OutlinedButton(
                      onPressed: ctrl.disconnect,
                      style: OutlinedButton.styleFrom(foregroundColor: CadenzaColors.coral, side: BorderSide(color: CadenzaColors.coral.withValues(alpha: 0.45))),
                      child: const Text('Disconnect'),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(
            children: [
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Show on my profile', style: TextStyle(fontWeight: FontWeight.w600)), value: discord.enabled, onChanged: ctrl.setEnabled),
              const Divider(height: 1, color: Color(0x18FFFFFF)),
              SwitchListTile(contentPadding: EdgeInsets.zero, title: const Text('Hide while paused', style: TextStyle(fontWeight: FontWeight.w600)), value: discord.hideWhenPaused, onChanged: ctrl.setHideWhenPaused),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionHeader(String text) => Padding(
        padding: const EdgeInsets.only(bottom: 8, left: 4),
        child: Text(
          text.toUpperCase(),
          style: TextStyle(
            fontFamily: 'PlusJakartaSans',
            fontSize: 10.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.15,
            color: Colors.white.withValues(alpha: 0.48),
          ),
        ),
      );

  Widget _optionPill(String label, bool selected, VoidCallback onTap) {
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    return SpringTap(
      pressedScale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 190),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
        decoration: BoxDecoration(
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    accent.withValues(alpha: 0.24),
                    accent.withValues(alpha: 0.11),
                  ],
                )
              : LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: 0.075),
                    Colors.white.withValues(alpha: 0.035),
                  ],
                ),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: selected ? accent.withValues(alpha: 0.78) : Colors.white.withValues(alpha: 0.11),
            width: selected ? 1.25 : 0.9,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.18),
                    blurRadius: 12,
                    offset: const Offset(0, 3),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AnimatedContainer(
              duration: const Duration(milliseconds: 190),
              width: selected ? 6.5 : 0.0,
              height: selected ? 6.5 : 0.0,
              margin: EdgeInsets.only(right: selected ? 7.0 : 0.0),
              decoration: BoxDecoration(
                color: accent,
                shape: BoxShape.circle,
                boxShadow: selected ? [BoxShadow(color: accent.withValues(alpha: 0.7), blurRadius: 6)] : null,
              ),
            ),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? Colors.white : CadenzaColors.textSecondary,
                letterSpacing: -0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pillTag(String label, {bool bold = false}) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4.5),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: bold ? 0.14 : 0.07),
          borderRadius: BorderRadius.circular(9),
          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: Text(label, style: TextStyle(fontSize: 11.5, fontWeight: bold ? FontWeight.w700 : FontWeight.w500)),
      );

  Widget _sliderRow(String label, String valueLabel, double value, double min, double max, ValueChanged<double> onChanged) {
    final accent = ref.read(themeSettingsProvider).accent;
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: accent.withValues(alpha: 0.30)),
              ),
              child: Text(valueLabel, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: accent)),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          onChanged: onChanged,
        ),
      ],
    );
  }
}
