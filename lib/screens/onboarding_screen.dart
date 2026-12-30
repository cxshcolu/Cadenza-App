import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/account_provider.dart';
import '../providers/audio_lab_provider.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/playback_prefs_provider.dart';
import '../providers/prefs_provider.dart';
import '../services/discord_rpc_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen>
    with TickerProviderStateMixin {
  int _step = 0; // 0: Splash, 1: Preferences, 2: Genres, 3: Artists, 4: Tuning, 5: Profile, 6: Ready
  bool _guestMode = false;
  bool _edgeToEdge = true;
  bool _evenOutSongs = true;
  final Set<String> _pickedGenres = {};
  final Set<String> _pickedArtists = {};
  final Map<String, String> _artistThumbs = {};
  final Map<String, String> _genreThumbs = {};
  final _artistSearch = TextEditingController();
  final _nameCtrl = TextEditingController();
  List<String> _searchResults = const [];
  bool _searchingArtists = false;
  Color _bannerColor = const Color(0xFFF5A623);
  String? _avatarPath;
  String? _bannerPath;
  Timer? _autoTimer;
  Timer? _artistDebounce;
  late final AnimationController _orbit;
  late final AnimationController _splashBar;

  static const _genres = <(String, Color, Color)>[
    ('Pop', Color(0xFFC03E7B), Color(0xFF4B1A3B)),
    ('Hip-Hop', Color(0xFFC97B12), Color(0xFF4B2908)),
    ('R&B', Color(0xFF6B46C1), Color(0xFF28174E)),
    ('Rock', Color(0xFFB83232), Color(0xFF471212)),
    ('Indie', Color(0xFF0F8A62), Color(0xFF073B2B)),
    ('Electronic', Color(0xFF0B879D), Color(0xFF0B3442)),
    ('Lo-Fi', Color(0xFF4F52B8), Color(0xFF202154)),
    ('Jazz', Color(0xFFA85F10), Color(0xFF3B1E06)),
    ('K-Pop', Color(0xFFC94F8A), Color(0xFF4F1735)),
    ('J-Pop', Color(0xFF2487B8), Color(0xFF123254)),
    ('OPM', Color(0xFFC26527), Color(0xFF4A210C)),
    ('Classical', Color(0xFF5C6B7E), Color(0xFF222934)),
    ('Acoustic', Color(0xFF5D8C18), Color(0xFF23380B)),
    ('Metal', Color(0xFF475569), Color(0xFF19202B)),
    ('Chill', Color(0xFF1B9687), Color(0xFF0D3A36)),
  ];

  static const _starterArtists = <String>[
    'The Weeknd', 'Taylor Swift', 'Drake', 'SZA', 'Billie Eilish', 'Kendrick Lamar',
    'Bruno Mars', 'Sabrina Carpenter', 'Lil Tecca', 'Frank Ocean', 'NewJeans', 'Coldplay',
  ];

  static const _bannerSwatches = <Color>[
    Color(0xFFF5A623),
    Color(0xFF5865F2),
    Color(0xFF34D399),
    Color(0xFF38BDF8),
    Color(0xFFA78BFA),
    Color(0xFFF43F5E),
  ];

  static const _genreRepArtists = <String, String>{
    'Pop': 'Sabrina Carpenter',
    'Hip-Hop': 'Kendrick Lamar',
    'R&B': 'SZA',
    'Rock': 'Coldplay',
    'Indie': 'Clairo',
    'Electronic': 'Daft Punk',
    'Lo-Fi': 'Joji',
    'Jazz': 'Laufey',
    'K-Pop': 'NewJeans',
    'J-Pop': 'YOASOBI',
    'OPM': 'Cup of Joe',
    'Classical': 'Ludovico Einaudi',
    'Acoustic': 'Ed Sheeran',
    'Metal': 'Deftones',
    'Chill': 'Frank Ocean',
  };

  @override
  void initState() {
    super.initState();
    _orbit = AnimationController(vsync: this, duration: const Duration(seconds: 9))..repeat();
    _splashBar = AnimationController(vsync: this, duration: const Duration(milliseconds: 2600))..forward();
    _autoTimer = Timer(const Duration(milliseconds: 2800), () {
      if (mounted && _step == 0) setState(() => _step = 1);
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final prefs = ref.read(appPrefsProvider);
      final acc = ref.read(accountProvider);
      setState(() {
        _edgeToEdge = prefs.edgeToEdgePlayer;
        _bannerColor = prefs.bannerColor;
        _avatarPath = acc.customAvatarPath;
        _bannerPath = acc.customBannerPath;
        if (prefs.profileName.isNotEmpty && prefs.profileName != 'Listener') {
          _nameCtrl.text = prefs.profileName;
        }
      });
      _prefetchOnboardingArtwork();
    });
  }

  Future<void> _prefetchOnboardingArtwork() async {
    final yt = ref.read(innerTubeProvider);
    for (final name in _starterArtists) {
      if (!mounted) return;
      try {
        final hits = await yt.search(name, filter: 'artists');
        final thumb = hits.where((h) => h.thumbnail.isNotEmpty).firstOrNull?.thumbnail;
        if (thumb != null && mounted) {
          setState(() => _artistThumbs[name] = thumb);
        }
      } catch (_) {}
    }
    for (final entry in _genreRepArtists.entries) {
      if (!mounted) return;
      if (_artistThumbs.containsKey(entry.value)) {
        setState(() => _genreThumbs[entry.key] = _artistThumbs[entry.value]!);
        continue;
      }
      try {
        final hits = await yt.search(entry.value, filter: 'artists');
        final thumb = hits.where((h) => h.thumbnail.isNotEmpty).firstOrNull?.thumbnail;
        if (thumb != null && mounted) {
          setState(() {
            _artistThumbs[entry.value] = thumb;
            _genreThumbs[entry.key] = thumb;
          });
        }
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    _artistDebounce?.cancel();
    _orbit.dispose();
    _splashBar.dispose();
    _artistSearch.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  void _goTo(int next) {
    _autoTimer?.cancel();
    setState(() {
      _step = next;
      if (next != 5) _guestMode = false;
    });
    if (next == 4) {
      _autoTimer = Timer(const Duration(milliseconds: 2600), () {
        if (mounted && _step == 4) setState(() => _step = 5);
      });
    }
  }

  Future<void> _searchYouTubeArtists(String q) async {
    final trimmed = q.trim();
    if (trimmed.isEmpty) {
      setState(() => _searchResults = const []);
      return;
    }
    setState(() => _searchingArtists = true);
    try {
      final list = await ref.read(innerTubeProvider).search(trimmed, filter: 'artists');
      if (!mounted) return;
      setState(() {
        for (final item in list) {
          if (item.title.isNotEmpty && item.thumbnail.isNotEmpty) {
            _artistThumbs[item.title] = item.thumbnail;
          }
        }
        _searchResults = list.map((e) => e.title).where((e) => e.isNotEmpty).take(12).toList();
        _searchingArtists = false;
      });
    } catch (_) {
      if (mounted) setState(() => _searchingArtists = false);
    }
  }

  Future<void> _pickImage({required bool isBanner}) async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = res?.files.single.path;
    if (path == null || path.isEmpty || !mounted) return;
    if (isBanner) {
      setState(() => _bannerPath = path);
      await ref.read(accountProvider.notifier).setCustomBanner(path);
    } else {
      setState(() => _avatarPath = path);
      await ref.read(accountProvider.notifier).setCustomAvatar(path);
    }
  }

  Future<void> _finish() async {
    final discord = ref.read(discordRpcProvider);
    final acc = ref.read(accountProvider);
    final chosenName = _nameCtrl.text.trim().isNotEmpty
        ? _nameCtrl.text.trim()
        : (acc.discordDisplayName ?? discord.displayName ?? acc.googleName ?? 'Listener');
    await ref.read(appPrefsProvider.notifier).completeOnboarding(
          name: chosenName,
          bannerColor: _bannerColor,
          edgeToEdge: _edgeToEdge,
          genres: _pickedGenres.toList(),
          artists: _pickedArtists.toList(),
        );
    unawaited(ref.read(libraryProvider.notifier).pullFromCloud());
  }

  String _stepBreadcrumb() => switch (_step) {
        1 => 'Player Preferences',
        2 => 'Preferred Genres',
        3 => 'Preferred Artists',
        5 => _guestMode ? 'Guest Profile' : 'Profile',
        6 => 'Ready',
        _ => '',
      };

  int _progressDotIndex() => switch (_step) {
        1 => 0,
        2 => 1,
        3 => 2,
        5 => 3,
        6 => 4,
        _ => -1,
      };

  @override
  Widget build(BuildContext context) {
    final pad = MediaQuery.of(context).padding;
    return Scaffold(
      backgroundColor: const Color(0xFF0A0C12),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Subtle Desktop-matched dotted studio backdrop
          CustomPaint(painter: _DotGridPainter()),
          SafeArea(
            child: Column(
              children: [
                if (_step != 0 && _step != 4) _buildTopBar(),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 280),
                    switchInCurve: CadenzaCurves.ios,
                    switchOutCurve: Curves.easeIn,
                    child: switch (_step) {
                      0 => _buildSplash(),
                      1 => _buildPreferences(),
                      2 => _buildGenres(),
                      3 => _buildArtists(),
                      4 => _buildTuning(),
                      5 => _guestMode ? _buildGuestProfile() : _buildProfileChoice(),
                      _ => _buildReady(),
                    },
                  ),
                ),
                SizedBox(height: pad.bottom > 0 ? 4 : 8),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    final activeDot = _progressDotIndex();
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 6),
      child: Row(
        children: [
          const CadenzaMark(size: 18, arcColor: Colors.white),
          const SizedBox(width: 8),
          Text(
            'cadenza setup',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w500,
              color: Colors.white.withValues(alpha: 0.48),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 7),
            child: Text(
              '/',
              style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.25)),
            ),
          ),
          Expanded(
            child: Text(
              _stepBreadcrumb(),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          Row(
            mainAxisSize: MainAxisSize.min,
            children: List.generate(5, (i) {
              final active = i == activeDot;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 260),
                curve: CadenzaCurves.ios,
                margin: const EdgeInsets.only(left: 5),
                width: active ? 20 : 5,
                height: 5,
                decoration: BoxDecoration(
                  color: active ? Colors.white : Colors.white.withValues(alpha: 0.22),
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  // ===================== STEP 0: SPLASH =====================

  Widget _buildSplash() {
    return Padding(
      key: const ValueKey('ob-splash'),
      padding: const EdgeInsets.symmetric(horizontal: 28),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          SizedBox(
            width: 240,
            height: 240,
            child: AnimatedBuilder(
              animation: _orbit,
              builder: (_, child) => CustomPaint(
                painter: _OrbitalSplashPainter(phase: _orbit.value * math.pi * 2),
                child: Center(child: child),
              ),
              child: Container(
                width: 82,
                height: 82,
                decoration: BoxDecoration(
                  color: const Color(0xFF141824),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.14),
                      blurRadius: 34,
                      spreadRadius: 2,
                    ),
                  ],
                ),
                child: const Center(
                  child: CadenzaMark(size: 40, arcColor: Colors.white),
                ),
              ),
            ),
          ),
          const SizedBox(height: 28),
          const Text(
            'Hey, how are you doing?',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 27,
              fontWeight: FontWeight.w800,
              letterSpacing: -0.6,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'Tuning acoustics & visual workspace...',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13.5,
              color: Colors.white.withValues(alpha: 0.52),
            ),
          ),
          const SizedBox(height: 22),
          SizedBox(
            width: 180,
            child: AnimatedBuilder(
              animation: _splashBar,
              builder: (_, _) => ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: CadenzaCurves.ios.transform(_splashBar.value),
                  minHeight: 4,
                  backgroundColor: Colors.white.withValues(alpha: 0.12),
                  valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  // ===================== STEP 1: PLAYER PREFERENCES =====================

  Widget _buildPreferences() {
    final theme = ref.watch(themeSettingsProvider);
    final tCtrl = ref.read(themeSettingsProvider.notifier);
    final lab = ref.watch(audioLabProvider);
    final labCtrl = ref.read(audioLabProvider.notifier);
    final pb = ref.watch(playbackPrefsProvider);
    final pbCtrl = ref.read(playbackPrefsProvider.notifier);

    const transitions = <(String, int)>[
      ('Gapless', 0),
      ('Crossfade', 6),
      ('Quick Mix', 3),
      ('Smooth Fade', 8),
      ('Vinyl Cut', 1),
    ];

    return Column(
      key: const ValueKey('ob-prefs'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            children: [
              const Text(
                'Set up your player',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5),
              ),
              const SizedBox(height: 6),
              Text(
                'Pick how Cadenza looks and transitions between tracks. Everything can be changed later in Settings.',
                style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.55), height: 1.4),
              ),
              const SizedBox(height: 20),
              _sectionLabel('FULL-SCREEN PLAYER'),
              const SizedBox(height: 8),
              _playerStyleCard(
                title: 'Edge-to-Edge',
                subtitle: 'Full-bleed artwork melting into lyrics',
                selected: _edgeToEdge,
                isEdge: true,
                onTap: () => setState(() => _edgeToEdge = true),
              ),
              const SizedBox(height: 10),
              _playerStyleCard(
                title: 'Square Card',
                subtitle: 'Centered album cover with clean lyrics',
                selected: !_edgeToEdge,
                isEdge: false,
                onTap: () => setState(() => _edgeToEdge = false),
              ),
              const SizedBox(height: 20),
              _sectionLabel('TRACK TRANSITIONS'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: const Color(0xFF151923),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: Row(
                    children: [
                      for (final tr in transitions)
                        SpringTap(
                          pressedScale: 0.94,
                          onTap: () => labCtrl.setTransition(mode: tr.$1, fadeSeconds: tr.$2),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                            decoration: BoxDecoration(
                              color: lab.transitionMode == tr.$1 ? Colors.white : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Text(
                              tr.$1,
                              style: TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: lab.transitionMode == tr.$1 ? Colors.black : Colors.white.withValues(alpha: 0.72),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 20),
              _sectionLabel('VISUAL THEME PRESET'),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final preset in const [
                    ('slate', 'Studio Slate', Color(0xFFF5A623)),
                    ('oled', 'Pure OLED', Color(0xFF38BDF8)),
                    ('vinyl', 'Warm Vinyl', Color(0xFFF5A623)),
                    ('glass', 'Midnight Glass', Color(0xFFA78BFA)),
                    ('minimal', 'Minimal Mono', Color(0xFFF8FAFC)),
                  ])
                    SpringTap(
                      pressedScale: 0.94,
                      onTap: () {
                        tCtrl.applyThemePreset(preset.$1);
                        setState(() {
                          _edgeToEdge = preset.$1 == 'slate' || preset.$1 == 'oled' || preset.$1 == 'glass';
                        });
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
                        decoration: BoxDecoration(
                          color: const Color(0xFF151923),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(
                            color: theme.accent == preset.$3 &&
                                    ((preset.$1 == 'oled' && theme.oledMode) ||
                                        (preset.$1 == 'vinyl' && theme.playerStyle == 'vinyl') ||
                                        (preset.$1 == 'minimal' && theme.playerStyle == 'minimal') ||
                                        (preset.$1 == 'glass' && theme.liquidGlass) ||
                                        (preset.$1 == 'slate' && !theme.oledMode && !theme.liquidGlass && theme.playerStyle == 'edge'))
                                ? preset.$3.withValues(alpha: 0.85)
                                : Colors.white.withValues(alpha: 0.10),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Container(
                              width: 9,
                              height: 9,
                              decoration: BoxDecoration(color: preset.$3, shape: BoxShape.circle),
                            ),
                            const SizedBox(width: 7),
                            Text(
                              preset.$2,
                              style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                            ),
                          ],
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 20),
              _sectionLabel('PERFORMANCE PRESET'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(5),
                decoration: BoxDecoration(
                  color: const Color(0xFF151923),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Row(
                  children: [
                    for (final p in const [
                      ('performance', 'Lite', 'Low-end'),
                      ('balanced', 'Balanced', 'Recommended'),
                      ('quality', 'High Quality', 'Full FX'),
                    ])
                      Expanded(
                        child: SpringTap(
                          pressedScale: 0.95,
                          onTap: () => tCtrl.applyPerformancePreset(p.$1),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
                            decoration: BoxDecoration(
                              color: theme.performanceMode == p.$1 ? Colors.white : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  p.$2,
                                  style: TextStyle(
                                    fontSize: 12.5,
                                    fontWeight: FontWeight.w800,
                                    color: theme.performanceMode == p.$1 ? Colors.black : Colors.white,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  p.$3,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w600,
                                    color: theme.performanceMode == p.$1
                                        ? Colors.black.withValues(alpha: 0.65)
                                        : Colors.white.withValues(alpha: 0.48),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
              _sectionLabel('EXPERIENCE'),
              const SizedBox(height: 8),
              _expToggleCard(
                icon: Icons.volume_up_rounded,
                title: 'Even out songs',
                subtitle: 'Match track loudness',
                value: _evenOutSongs,
                onChanged: (v) {
                  setState(() => _evenOutSongs = v);
                  labCtrl.setLimiter(enabled: v);
                },
              ),
              const SizedBox(height: 8),
              _expToggleCard(
                icon: Icons.motion_photos_on_rounded,
                title: 'Animated covers',
                subtitle: 'Motion artwork in player',
                value: theme.animatedCovers,
                onChanged: tCtrl.setAnimatedCovers,
              ),
              const SizedBox(height: 8),
              _expToggleCard(
                icon: Icons.auto_awesome_rounded,
                title: 'Liquid Glass',
                subtitle: 'Transparent glass surfaces',
                value: theme.liquidGlass,
                onChanged: tCtrl.toggleLiquidGlass,
              ),
              const SizedBox(height: 8),
              _expToggleCard(
                icon: Icons.bar_chart_rounded,
                title: 'Anonymized Telemetry',
                subtitle: 'Helps Cadenza deliver better music recommendations',
                value: pb.telemetryEnabled,
                onChanged: pbCtrl.setTelemetryEnabled,
              ),
            ],
          ),
        ),
        _bottomBar(
          onSkip: () => _goTo(2),
          onContinue: () => _goTo(2),
        ),
      ],
    );
  }

  Widget _playerStyleCard({
    required String title,
    required String subtitle,
    required bool selected,
    required bool isEdge,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.98,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: const Color(0xFF151923),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? Colors.white.withValues(alpha: 0.65) : Colors.white.withValues(alpha: 0.08),
            width: selected ? 1.4 : 1.0,
          ),
        ),
        child: Row(
          children: [
            // Desktop-matched mini preview icon
            Container(
              width: 68,
              height: 44,
              padding: const EdgeInsets.all(5),
              decoration: BoxDecoration(
                color: const Color(0xFF0D1017),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: Row(
                children: [
                  Container(
                    width: isEdge ? 26 : 20,
                    height: isEdge ? 34 : 20,
                    decoration: BoxDecoration(
                      color: selected ? Colors.white.withValues(alpha: 0.72) : Colors.white.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(isEdge ? 5 : 4),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(height: 3.5, width: 22, decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.65), borderRadius: BorderRadius.circular(2))),
                        const SizedBox(height: 4),
                        Container(height: 3, width: 15, decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.28), borderRadius: BorderRadius.circular(2))),
                        const SizedBox(height: 4),
                        Container(height: 3, width: 18, decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.22), borderRadius: BorderRadius.circular(2))),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.52))),
                ],
              ),
            ),
            if (selected)
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(7),
                ),
                child: const Icon(Icons.check_rounded, size: 16, color: Colors.black),
              ),
          ],
        ),
      ),
    );
  }

  Widget _expToggleCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF151923),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
      ),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 17, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
                const SizedBox(height: 1),
                Text(subtitle, style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.50))),
              ],
            ),
          ),
          Switch(
            value: value,
            activeThumbColor: Colors.black,
            activeTrackColor: Colors.white,
            inactiveThumbColor: Colors.white,
            inactiveTrackColor: Colors.white.withValues(alpha: 0.16),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  // ===================== STEP 2: PREFERRED GENRES =====================

  Widget _buildGenres() {
    return Column(
      key: const ValueKey('ob-genres'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            children: [
              const Text(
                'Pick your favorite genres',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5),
              ),
              const SizedBox(height: 6),
              Text(
                'Select as many genres as you enjoy. Cadenza will tailor your Home feed around them.',
                style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.55), height: 1.4),
              ),
              const SizedBox(height: 18),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 1.95,
                ),
                itemCount: _genres.length,
                itemBuilder: (_, i) {
                  final (label, topCol, botCol) = _genres[i];
                  final picked = _pickedGenres.contains(label);
                  final thumb = _genreThumbs[label];
                  return SpringTap(
                    pressedScale: 0.96,
                    onTap: () => setState(() {
                      if (picked) {
                        _pickedGenres.remove(label);
                      } else {
                        _pickedGenres.add(label);
                      }
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [topCol, botCol],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: picked ? Colors.white : Colors.white.withValues(alpha: 0.12),
                          width: picked ? 2.0 : 1.0,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  width: 24,
                                  height: 24,
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.25),
                                    borderRadius: BorderRadius.circular(7),
                                  ),
                                  child: Icon(
                                    picked ? Icons.check_rounded : Icons.music_note_rounded,
                                    size: 13,
                                    color: Colors.white,
                                  ),
                                ),
                                Text(
                                  label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 14.5,
                                    fontWeight: FontWeight.w800,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: SizedBox(
                              width: 56,
                              height: 56,
                              child: thumb != null && thumb.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: thumb,
                                      memCacheWidth: 160,
                                      fit: BoxFit.cover,
                                    )
                                  : Container(
                                      color: Colors.black.withValues(alpha: 0.22),
                                      child: const Icon(Icons.music_note_rounded, color: Colors.white38, size: 22),
                                    ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        _bottomBar(
          onBack: () => _goTo(1),
          onSkip: () => _goTo(3),
          onContinue: () => _goTo(3),
        ),
      ],
    );
  }

  // ===================== STEP 3: PREFERRED ARTISTS =====================

  Widget _buildArtists() {
    final displayList = _searchResults.isNotEmpty ? _searchResults : _starterArtists;
    return Column(
      key: const ValueKey('ob-artists'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
            children: [
              const Text(
                'Choose artists you love',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5),
              ),
              const SizedBox(height: 6),
              Text(
                'Pick any artists you listen to. Search for anyone and add as many as you want.',
                style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.55), height: 1.4),
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _artistSearch,
                style: const TextStyle(color: Colors.white, fontSize: 14),
                onChanged: (q) {
                  _artistDebounce?.cancel();
                  _artistDebounce = Timer(const Duration(milliseconds: 350), () => _searchYouTubeArtists(q));
                },
                decoration: InputDecoration(
                  hintText: 'Search any artist...',
                  hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.42)),
                  prefixIcon: Icon(Icons.search_rounded, size: 19, color: Colors.white.withValues(alpha: 0.55)),
                  suffixIcon: _searchingArtists
                      ? const Padding(
                          padding: EdgeInsets.all(12),
                          child: SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)),
                        )
                      : (_artistSearch.text.isNotEmpty
                          ? IconButton(
                              icon: const Icon(Icons.close_rounded, size: 18, color: Colors.white54),
                              onPressed: () {
                                _artistSearch.clear();
                                setState(() => _searchResults = const []);
                              },
                            )
                          : null),
                  filled: true,
                  fillColor: const Color(0xFF151923),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  crossAxisSpacing: 10,
                  mainAxisSpacing: 10,
                  childAspectRatio: 0.80,
                ),
                itemCount: displayList.length,
                itemBuilder: (_, i) {
                  final name = displayList[i];
                  final picked = _pickedArtists.contains(name);
                  final thumb = _artistThumbs[name];
                  return SpringTap(
                    pressedScale: 0.95,
                    onTap: () => setState(() {
                      if (picked) {
                        _pickedArtists.remove(name);
                      } else {
                        _pickedArtists.add(name);
                      }
                    }),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 180),
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: const Color(0xFF151923),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: picked ? Colors.white : Colors.white.withValues(alpha: 0.08),
                          width: picked ? 1.8 : 1.0,
                        ),
                      ),
                      child: Column(
                        children: [
                          Expanded(
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                ClipRRect(
                                  borderRadius: BorderRadius.circular(10),
                                  child: thumb != null && thumb.isNotEmpty
                                      ? CachedNetworkImage(
                                          imageUrl: thumb,
                                          memCacheWidth: 200,
                                          fit: BoxFit.cover,
                                        )
                                      : Container(
                                          color: const Color(0xFF1E2330),
                                          child: Center(
                                            child: Text(
                                              name.isNotEmpty ? name[0].toUpperCase() : 'A',
                                              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white54),
                                            ),
                                          ),
                                        ),
                                ),
                                if (picked)
                                  Positioned(
                                    top: 5,
                                    right: 5,
                                    child: Container(
                                      width: 20,
                                      height: 20,
                                      decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                                      child: const Icon(Icons.check_rounded, size: 13, color: Colors.black),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(height: 7),
                          Text(
                            name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            textAlign: TextAlign.center,
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
        _bottomBar(
          onBack: () => _goTo(2),
          onSkip: () => _goTo(4),
          onContinue: () => _goTo(4),
        ),
      ],
    );
  }

  // ===================== STEP 4: ORBITAL TUNING =====================

  Widget _buildTuning() {
    final labels = <String>[
      ..._pickedGenres.take(2),
      ..._pickedArtists.take(2),
      if (_pickedGenres.isEmpty && _pickedArtists.isEmpty) ...['Lossless', 'Studio Slate', 'Daily Mix', 'Liquid Glass'],
    ].take(4).toList();

    return Center(
      key: const ValueKey('ob-tuning'),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 230,
              height: 230,
              child: AnimatedBuilder(
                animation: _orbit,
                builder: (_, child) {
                  final angle = _orbit.value * math.pi * 2;
                  return Stack(
                    alignment: Alignment.center,
                    children: [
                      CustomPaint(
                        size: const Size(230, 230),
                        painter: _OrbitalSplashPainter(phase: angle),
                      ),
                      child!,
                      for (var i = 0; i < labels.length; i++)
                        Transform.translate(
                          offset: Offset(
                            math.cos(angle + i * (math.pi * 2 / labels.length)) * 82,
                            math.sin(angle + i * (math.pi * 2 / labels.length)) * 82,
                          ),
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: const Color(0xFF181D29),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                            ),
                            child: Text(
                              labels[i],
                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                            ),
                          ),
                        ),
                    ],
                  );
                },
                child: Container(
                  width: 68,
                  height: 68,
                  decoration: BoxDecoration(
                    color: const Color(0xFF141824),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  ),
                  child: const Center(child: CadenzaMark(size: 32, arcColor: Colors.white)),
                ),
              ),
            ),
            const SizedBox(height: 26),
            const Text(
              'Tuning your Cadenza mix...',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white),
            ),
            const SizedBox(height: 6),
            Text(
              'Personalizing your Home feed and Daily Mixes.',
              style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.52)),
            ),
          ],
        ),
      ),
    );
  }

  // ===================== STEP 5A: PROFILE CHOICE (Matches Desktop Screenshot 10) =====================

  Widget _buildProfileChoice() {
    final acc = ref.watch(accountProvider);
    final accCtrl = ref.read(accountProvider.notifier);

    return Column(
      key: const ValueKey('ob-profile-choice'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 22, 20, 20),
            children: [
              const Text(
                'Set up your profile',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5),
              ),
              const SizedBox(height: 6),
              Text(
                'Connect an account to sync your avatar and banner, or continue locally as a guest.',
                style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.55), height: 1.4),
              ),
              const SizedBox(height: 24),
              _profileOptionTile(
                icon: Icons.discord_rounded,
                iconBg: const Color(0xFF5865F2).withValues(alpha: 0.22),
                iconColor: const Color(0xFF7289DA),
                title: acc.discordBound
                    ? 'Discord Connected (${acc.discordDisplayName ?? 'Linked'})'
                    : 'Connect with Discord',
                subtitle: 'Sync your Discord display name, avatar, banner, and Rich Presence',
                onTap: () async {
                  if (acc.discordBound) {
                    _goTo(6);
                    return;
                  }
                  await ref.read(discordRpcProvider.notifier).authorize();
                },
              ),
              const SizedBox(height: 12),
              _profileOptionTile(
                icon: Icons.g_mobiledata_rounded,
                iconBg: const Color(0xFFEA4335).withValues(alpha: 0.20),
                iconColor: const Color(0xFFEA4335),
                title: acc.googleBound
                    ? 'Google Connected (${acc.googleName ?? 'Linked'})'
                    : 'Connect with Google',
                subtitle: 'Sign in with your Google account',
                onTap: () async {
                  if (acc.googleBound) {
                    _goTo(6);
                    return;
                  }
                  await accCtrl.startGoogleBind();
                },
              ),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 18),
                child: Divider(height: 1, color: Colors.white.withValues(alpha: 0.08)),
              ),
              _profileOptionTile(
                icon: Icons.person_outline_rounded,
                iconBg: Colors.white.withValues(alpha: 0.10),
                iconColor: Colors.white,
                title: 'Continue as Guest',
                subtitle: 'Choose your own local username, optional avatar, and banner',
                onTap: () => setState(() => _guestMode = true),
              ),
            ],
          ),
        ),
        _bottomBar(
          onBack: () => _goTo(3),
          onContinue: (acc.discordBound || acc.googleBound) ? () => _goTo(6) : null,
        ),
      ],
    );
  }

  Widget _profileOptionTile({
    required IconData icon,
    required Color iconBg,
    required Color iconColor,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.98,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF151923),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 22, color: iconColor),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white)),
                  const SizedBox(height: 2),
                  Text(subtitle, style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.52))),
                ],
              ),
            ),
            Icon(Icons.arrow_forward_rounded, size: 18, color: Colors.white.withValues(alpha: 0.45)),
          ],
        ),
      ),
    );
  }

  // ===================== STEP 5B: GUEST PROFILE (Matches Desktop Screenshot 11) =====================

  Widget _buildGuestProfile() {
    final previewName = _nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : 'Listener';
    return Column(
      key: const ValueKey('ob-guest-profile'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
            children: [
              const Text(
                'Create your guest profile',
                style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5),
              ),
              const SizedBox(height: 6),
              Text(
                'Only a username is required. Avatar and banner are optional.',
                style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.55)),
              ),
              const SizedBox(height: 18),
              _profilePreviewCard(
                displayName: previewName,
                handle: null,
                avatarUrl: null,
                bannerUrl: null,
                localAvatarPath: _avatarPath,
                localBannerPath: _bannerPath,
                bannerColor: _bannerColor,
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _nameCtrl,
                onChanged: (_) => setState(() {}),
                style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w600),
                decoration: InputDecoration(
                  hintText: 'Your username',
                  hintStyle: TextStyle(color: Colors.white.withValues(alpha: 0.42)),
                  filled: true,
                  fillColor: const Color(0xFF151923),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.35)),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: SpringTap(
                      pressedScale: 0.96,
                      onTap: () => _pickImage(isBanner: false),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1A1F2B),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.person_outline_rounded, size: 16, color: Colors.white),
                            SizedBox(width: 7),
                            Text('Upload photo', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SpringTap(
                      pressedScale: 0.96,
                      onTap: () => _pickImage(isBanner: true),
                      child: Container(
                        padding: const EdgeInsets.symmetric(vertical: 11),
                        decoration: BoxDecoration(
                          color: const Color(0xFF1A1F2B),
                          borderRadius: BorderRadius.circular(11),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                        ),
                        child: const Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Icon(Icons.image_outlined, size: 16, color: Colors.white),
                            SizedBox(width: 7),
                            Text('Upload banner', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 18),
              _sectionLabel('BANNER COLOR'),
              const SizedBox(height: 10),
              Row(
                children: [
                  for (final c in _bannerSwatches)
                    Padding(
                      padding: const EdgeInsets.only(right: 10),
                      child: SpringTap(
                        pressedScale: 0.90,
                        onTap: () => setState(() {
                          _bannerColor = c;
                          _bannerPath = null;
                        }),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 160),
                          width: 30,
                          height: 30,
                          decoration: BoxDecoration(
                            color: c,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: _bannerColor == c ? Colors.white : Colors.transparent,
                              width: 2.2,
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        _bottomBar(
          onBack: () => setState(() => _guestMode = false),
          onContinue: () => _goTo(6),
        ),
      ],
    );
  }

  // ===================== STEP 6: READY FINALE (Matches Desktop Screenshot 12) =====================

  Widget _buildReady() {
    final acc = ref.watch(accountProvider);
    final discord = ref.watch(discordRpcProvider);
    final displayName = _nameCtrl.text.trim().isNotEmpty
        ? _nameCtrl.text.trim()
        : (acc.discordDisplayName ?? discord.displayName ?? acc.googleName ?? 'Listener');
    final handle = acc.discordUsername != null ? '@${acc.discordUsername}' : null;

    return Column(
      key: const ValueKey('ob-ready'),
      children: [
        Expanded(
          child: Center(
            child: SingleChildScrollView(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  _profilePreviewCard(
                    displayName: displayName,
                    handle: handle,
                    avatarUrl: acc.discordAvatarUrl ?? discord.avatarUrl,
                    bannerUrl: acc.discordBannerUrl,
                    localAvatarPath: _avatarPath,
                    localBannerPath: _bannerPath,
                    bannerColor: acc.discordBannerColor != null
                        ? Color(0xFF000000 | acc.discordBannerColor!)
                        : _bannerColor,
                  ),
                  const SizedBox(height: 26),
                  Text(
                    'Welcome to Cadenza, $displayName',
                    textAlign: TextAlign.center,
                    style: const TextStyle(
                      fontSize: 25,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.5,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Your player and personalized Home feed are ready.',
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13.5, color: Colors.white.withValues(alpha: 0.55)),
                  ),
                  const SizedBox(height: 24),
                  SpringTap(
                    pressedScale: 0.96,
                    onTap: _finish,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 26, vertical: 14),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(
                            'Continue to Cadenza',
                            style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.black),
                          ),
                          SizedBox(width: 8),
                          Icon(Icons.arrow_forward_rounded, size: 17, color: Colors.black),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        _bottomBar(onBack: () => _goTo(5)),
      ],
    );
  }

  Widget _profilePreviewCard({
    required String displayName,
    required String? handle,
    required String? avatarUrl,
    required String? bannerUrl,
    required String? localAvatarPath,
    required String? localBannerPath,
    required Color bannerColor,
  }) {
    final now = DateTime.now();
    const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
    final memberSince = 'Member since ${months[now.month - 1]} ${now.day}, ${now.year}';

    Widget bannerBg;
    if (localBannerPath != null && File(localBannerPath).existsSync()) {
      bannerBg = Image.file(File(localBannerPath), fit: BoxFit.cover);
    } else if (bannerUrl != null && bannerUrl.isNotEmpty) {
      bannerBg = CachedNetworkImage(imageUrl: bannerUrl, fit: BoxFit.cover);
    } else {
      bannerBg = DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [bannerColor, bannerColor.withValues(alpha: 0.18)],
          ),
        ),
      );
    }

    Widget avatarContent;
    if (localAvatarPath != null && File(localAvatarPath).existsSync()) {
      avatarContent = Image.file(File(localAvatarPath), fit: BoxFit.cover);
    } else if (avatarUrl != null && avatarUrl.isNotEmpty) {
      avatarContent = CachedNetworkImage(imageUrl: avatarUrl, fit: BoxFit.cover);
    } else {
      avatarContent = Container(
        color: const Color(0xFF242A38),
        alignment: Alignment.center,
        child: Text(
          displayName.isNotEmpty ? displayName[0].toUpperCase() : 'C',
          style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800, color: Colors.white),
        ),
      );
    }

    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: const Color(0xFF131722),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.45),
            blurRadius: 26,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Stack(
            clipBehavior: Clip.none,
            children: [
              SizedBox(height: 82, width: double.infinity, child: bannerBg),
              Positioned(
                left: 16,
                bottom: -24,
                child: Container(
                  width: 58,
                  height: 58,
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131722),
                    borderRadius: BorderRadius.circular(16),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(13),
                    child: avatarContent,
                  ),
                ),
              ),
            ],
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 32, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  displayName,
                  style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white),
                ),
                if (handle != null && handle.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Text(handle, style: TextStyle(fontSize: 12.5, color: Colors.white.withValues(alpha: 0.55))),
                ],
                const SizedBox(height: 4),
                Text(
                  memberSince,
                  style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.42)),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String label) => Text(
        label,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.9,
          color: Colors.white.withValues(alpha: 0.45),
        ),
      );

  Widget _bottomBar({
    VoidCallback? onBack,
    VoidCallback? onSkip,
    VoidCallback? onContinue,
  }) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
      child: Row(
        children: [
          if (onBack != null)
            SpringTap(
              pressedScale: 0.94,
              onTap: onBack,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF181C26),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: const Text('Back', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white)),
              ),
            ),
          if (onBack != null && onSkip != null) const SizedBox(width: 8),
          if (onSkip != null)
            SpringTap(
              pressedScale: 0.94,
              onTap: onSkip,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF181C26),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Text(
                  'Skip',
                  style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white.withValues(alpha: 0.78)),
                ),
              ),
            ),
          const Spacer(),
          if (onContinue != null)
            SpringTap(
              pressedScale: 0.95,
              onTap: onContinue,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'CONTINUE',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, letterSpacing: 0.5, color: Colors.black),
                    ),
                    SizedBox(width: 6),
                    Icon(Icons.arrow_forward_rounded, size: 16, color: Colors.black),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _DotGridPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.white.withValues(alpha: 0.035);
    const step = 22.0;
    for (var y = 12.0; y < size.height; y += step) {
      for (var x = 12.0; x < size.width; x += step) {
        canvas.drawCircle(Offset(x, y), 0.9, p);
      }
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class _OrbitalSplashPainter extends CustomPainter {
  final double phase;
  _OrbitalSplashPainter({required this.phase});

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * 0.5, size.height * 0.5);
    final ringPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.16)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // 3 tilted orbital ellipses matching Desktop's splash animation
    for (var r = 0; r < 3; r++) {
      canvas.save();
      canvas.translate(c.dx, c.dy);
      canvas.rotate(r * 0.95 + phase * (r.isEven ? 0.12 : -0.09));
      final rx = 86.0 + r * 12.0;
      final ry = 46.0 + r * 9.0;
      canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: rx * 2, height: ry * 2), ringPaint);

      final dotAngle = phase * (1.0 + r * 0.25) + r * 2.1;
      final dx = math.cos(dotAngle) * rx;
      final dy = math.sin(dotAngle) * ry;
      canvas.drawCircle(
        Offset(dx, dy),
        4.2,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.25)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 6),
      );
      canvas.drawCircle(Offset(dx, dy), 2.4, Paint()..color = Colors.white);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _OrbitalSplashPainter old) => old.phase != phase;
}
