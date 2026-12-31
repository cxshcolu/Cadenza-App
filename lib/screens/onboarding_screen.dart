import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../providers/account_provider.dart';
import '../providers/audio_lab_provider.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/prefs_provider.dart';
import '../services/discord_rpc_service.dart';
import '../services/innertube_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/gmail_logo.dart';

class OnboardingScreen extends ConsumerStatefulWidget {
  const OnboardingScreen({super.key});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen>
    with TickerProviderStateMixin {
  static const int _totalSteps = 5;

  int _step = 0; // 0: Welcome, 1: Account, 2: Taste, 3: Make It Yours, 4: Audio & Finish
  bool _goingForward = true;
  bool _finishing = false;

  // Step 1: Optional guest display name
  bool _showGuestNameInput = false;
  final TextEditingController _nameCtrl = TextEditingController();

  // Step 2: Taste selections
  final Set<String> _pickedGenres = <String>{};
  final Set<String> _pickedArtists = <String>{};
  final List<String> _searchedPickedArtists = <String>[];
  final Map<String, String> _artistThumbs = <String, String>{};
  final TextEditingController _artistSearchCtrl = TextEditingController();
  Timer? _artistSearchDebounce;
  bool _searchingArtists = false;
  List<BrowseItem> _artistSearchResults = const [];
  int _artistSearchSeq = 0;

  // Step 3: Live interactive mini-player preview state
  String _selectedPreset = 'slate';
  bool _previewPlaying = true;
  bool _previewLiked = true;

  // Step 4: Audio quality selection ('Lossless' | 'High' | 'Low')
  String _selectedQuality = 'High';

  // Ambient & interactive animation controllers
  late final AnimationController _auroraCtrl;
  late final AnimationController _pulseCtrl;
  late final AnimationController _vinylCtrl;

  static const _genres = <(String, Color, Color, IconData)>[
    ('Hip-Hop', Color(0xFFE68A1E), Color(0xFF4A2506), Icons.graphic_eq_rounded),
    ('R&B', Color(0xFF8B5CF6), Color(0xFF2D1657), Icons.nightlight_round),
    ('Pop', Color(0xFFEC4899), Color(0xFF541437), Icons.auto_awesome_rounded),
    ('Indie', Color(0xFF10B981), Color(0xFF073D2C), Icons.spa_rounded),
    ('K-Pop', Color(0xFFF472B6), Color(0xFF57173C), Icons.bolt_rounded),
    ('OPM', Color(0xFFF97316), Color(0xFF542209), Icons.wb_sunny_rounded),
    ('Electronic', Color(0xFF06B6D4), Color(0xFF0A3847), Icons.waves_rounded),
    ('Rock', Color(0xFFEF4444), Color(0xFF4F1313), Icons.flash_on_rounded),
    ('J-Pop', Color(0xFF38BDF8), Color(0xFF10324E), Icons.music_note_rounded),
    ('Jazz', Color(0xFFD97706), Color(0xFF422205), Icons.piano_rounded),
  ];

  static const _artists = <String>[
    'Lil Tecca',
    'Drake',
    'The Weeknd',
    'SZA',
    'Central Cee',
    'ILLIT',
    'NewJeans',
    'Cup of Joe',
    'Frank Ocean',
    'Billie Eilish',
    'Travis Scott',
    'Arctic Monkeys',
  ];

  static const _themePresets = <(String, String, Color, Color)>[
    ('slate', 'Slate', Color(0xFFF5A623), Color(0xFF161A24)),
    ('oled', 'Pure OLED', Color(0xFF38BDF8), Color(0xFF000000)),
    ('vinyl', 'Warm Vinyl', Color(0xFFF5A623), Color(0xFF1E1611)),
    ('glass', 'Liquid Glass', Color(0xFFA78BFA), Color(0xFF1A1D2E)),
    ('minimal', 'Minimal', Color(0xFFF8FAFC), Color(0xFF0B0C10)),
  ];

  static const _playerStyles = <(String, String, IconData)>[
    ('edge', 'Full', Icons.crop_portrait_rounded),
    ('square', 'Card', Icons.crop_square_rounded),
    ('vinyl', 'Vinyl', Icons.album_rounded),
    ('minimal', 'Minimal', Icons.short_text_rounded),
  ];

  static const _seekbarStyles = <(String, String)>[
    ('wavelength', 'Wavelength'),
    ('wavey', 'Wavey'),
    ('simple', 'Simple'),
  ];

  static const _stepLabels = <String>[
    'Welcome',
    'Account',
    'Your Taste',
    'Make It Yours',
    'Audio Quality',
  ];

  @override
  void initState() {
    super.initState();
    _auroraCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    )..repeat();
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    )..repeat(reverse: true);
    _vinylCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 9),
    )..repeat();

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final prefs = ref.read(appPrefsProvider);
      final theme = ref.read(themeSettingsProvider);
      final lab = ref.read(audioLabProvider);
      setState(() {
        if (prefs.profileName.isNotEmpty && prefs.profileName != 'Listener') {
          _nameCtrl.text = prefs.profileName;
        }
        _pickedGenres.addAll(prefs.tasteGenres);
        for (final artist in [...prefs.followedArtists, ...prefs.tasteArtists]) {
          final trimmed = artist.trim();
          if (trimmed.isEmpty) continue;
          if (!_containsArtist(trimmed)) {
            _pickedArtists.add(trimmed);
            if (!_artists.any((a) => a.toLowerCase() == trimmed.toLowerCase())) {
              _searchedPickedArtists.add(trimmed);
            }
          }
        }
        _selectedPreset = _inferPreset(theme);
        _selectedQuality = switch (lab.audioQuality) {
          'Lossless' => 'Lossless',
          'Low' => 'Low',
          _ => 'High',
        };
      });
      unawaited(_prefetchArtistArtwork());
    });
  }

  String _inferPreset(ThemeSettings theme) {
    if (theme.liquidGlass) return 'glass';
    if (theme.oledMode && theme.playerStyle == 'minimal') return 'minimal';
    if (theme.oledMode) return 'oled';
    if (theme.playerStyle == 'vinyl') return 'vinyl';
    return 'slate';
  }

  Future<void> _prefetchArtistArtwork() async {
    final yt = ref.read(innerTubeProvider);
    for (final name in _artists) {
      if (!mounted) return;
      try {
        final hits = await yt.search(name, filter: 'artists');
        final thumb = hits.where((h) => h.thumbnail.isNotEmpty).firstOrNull?.thumbnail;
        if (thumb != null && thumb.isNotEmpty && mounted) {
          setState(() => _artistThumbs[name] = thumb);
        }
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _artistSearchDebounce?.cancel();
    _artistSearchCtrl.dispose();
    _auroraCtrl.dispose();
    _pulseCtrl.dispose();
    _vinylCtrl.dispose();
    _nameCtrl.dispose();
    super.dispose();
  }

  void _goTo(int next) {
    final clamped = next.clamp(0, _totalSteps - 1);
    if (clamped == _step) return;
    HapticFeedback.selectionClick();
    setState(() {
      _goingForward = clamped > _step;
      _step = clamped;
    });
  }

  void _toggleGenre(String genre) {
    HapticFeedback.selectionClick();
    setState(() {
      if (_pickedGenres.contains(genre)) {
        _pickedGenres.remove(genre);
      } else {
        _pickedGenres.add(genre);
      }
    });
    unawaited(ref.read(appPrefsProvider.notifier).setTasteGenres(_pickedGenres.toList()));
  }

  bool _containsArtist(String name) {
    final key = name.trim().toLowerCase();
    if (key.isEmpty) return false;
    return _pickedArtists.any((a) => a.trim().toLowerCase() == key);
  }

  void _toggleArtist(
    String artist, {
    String? thumbUrl,
    bool fromSearch = false,
  }) {
    final trimmed = artist.trim();
    if (trimmed.isEmpty) return;
    final key = trimmed.toLowerCase();
    HapticFeedback.selectionClick();
    setState(() {
      if (thumbUrl != null && thumbUrl.isNotEmpty) {
        _artistThumbs[trimmed] = thumbUrl;
      }
      final existing = _pickedArtists
          .where((a) => a.trim().toLowerCase() == key)
          .firstOrNull;
      if (existing != null) {
        _pickedArtists.remove(existing);
        _searchedPickedArtists.removeWhere((a) => a.trim().toLowerCase() == key);
      } else {
        _pickedArtists.add(trimmed);
        if (fromSearch || !_artists.any((a) => a.toLowerCase() == key)) {
          _searchedPickedArtists.removeWhere((a) => a.trim().toLowerCase() == key);
          _searchedPickedArtists.insert(0, trimmed);
        }
      }
    });
  }

  List<String> _orderedSelectedArtists() {
    final out = <String>[];
    final seen = <String>{};
    for (final a in [..._searchedPickedArtists, ..._pickedArtists]) {
      final trimmed = a.trim();
      final key = trimmed.toLowerCase();
      if (key.isNotEmpty && seen.add(key)) {
        out.add(trimmed);
      }
    }
    return out;
  }

  void _onArtistSearchChanged(String raw) {
    _artistSearchDebounce?.cancel();
    final q = raw.trim();
    if (q.isEmpty) {
      ++_artistSearchSeq;
      setState(() {
        _searchingArtists = false;
        _artistSearchResults = const [];
      });
      return;
    }
    setState(() => _searchingArtists = true);
    _artistSearchDebounce = Timer(
      const Duration(milliseconds: 260),
      () => _runArtistSearch(q),
    );
  }

  void _clearArtistSearch() {
    _artistSearchDebounce?.cancel();
    ++_artistSearchSeq;
    _artistSearchCtrl.clear();
    setState(() {
      _searchingArtists = false;
      _artistSearchResults = const [];
    });
  }

  Future<void> _runArtistSearch(String query) async {
    final seq = ++_artistSearchSeq;
    try {
      final hits = await ref.read(innerTubeProvider).search(query, filter: 'artists');
      if (!mounted || seq != _artistSearchSeq) return;
      final deduped = <BrowseItem>[];
      final seen = <String>{};
      for (final hit in hits) {
        final name = hit.title.trim();
        final key = name.toLowerCase();
        if (key.isEmpty || !seen.add(key)) continue;
        deduped.add(hit);
        if (hit.thumbnail.isNotEmpty) {
          _artistThumbs[name] = hit.thumbnail;
        }
        if (deduped.length >= 6) break;
      }
      setState(() {
        _artistSearchResults = deduped;
        _searchingArtists = false;
      });
    } catch (_) {
      if (!mounted || seq != _artistSearchSeq) return;
      setState(() {
        _artistSearchResults = const [];
        _searchingArtists = false;
      });
    }
  }

  void _selectQuality(String quality) {
    HapticFeedback.selectionClick();
    setState(() => _selectedQuality = quality);
    unawaited(ref.read(audioLabProvider.notifier).setAudioQuality(quality));
  }

  Future<void> _finish() async {
    if (_finishing) return;
    HapticFeedback.mediumImpact();
    setState(() => _finishing = true);

    final discord = ref.read(discordRpcProvider);
    final acc = ref.read(accountProvider);
    final theme = ref.read(themeSettingsProvider);

    final rawTyped = _nameCtrl.text.trim();
    final isTypedPlaceholder = rawTyped.isEmpty ||
        rawTyped.toLowerCase() == 'listener' ||
        rawTyped.toLowerCase() == 'cadenza listener';
    final chosenName = !isTypedPlaceholder
        ? rawTyped
        : (acc.discordDisplayName ?? discord.displayName ?? acc.googleName ?? '');

    await ref.read(audioLabProvider.notifier).setAudioQuality(_selectedQuality);
    final prefsCtrl = ref.read(appPrefsProvider.notifier);
    final selectedArtists = _orderedSelectedArtists();
    await prefsCtrl.completeOnboarding(
      name: chosenName,
      bannerColor: theme.accent,
      edgeToEdge: theme.playerStyle == 'edge',
      genres: _pickedGenres.toList(),
      artists: selectedArtists,
    );
    for (final artist in selectedArtists.reversed) {
      if (!prefsCtrl.isFollowingArtist(artist)) {
        await prefsCtrl.toggleFollowArtist(artist);
      }
    }
    await prefsCtrl.saveTheme();
    unawaited(ref.read(libraryProvider.notifier).pullFromCloud());
  }

  TextStyle _displayStyle({
    double size = 30,
    Color color = CadenzaColors.text,
    double letterSpacing = -0.8,
    double height = 1.08,
  }) =>
      TextStyle(
        fontFamily: 'Outfit',
        fontSize: size,
        fontWeight: FontWeight.w800,
        letterSpacing: letterSpacing,
        height: height,
        color: color,
      );

  TextStyle _bodyStyle({
    double size = 14,
    FontWeight weight = FontWeight.w500,
    Color color = CadenzaColors.textSecondary,
    double height = 1.45,
    double letterSpacing = 0.0,
  }) =>
      TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: height,
        letterSpacing: letterSpacing,
      );

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeSettingsProvider);
    final accent = theme.accent;
    final bottomInset = MediaQuery.of(context).padding.bottom;

    return Scaffold(
      backgroundColor: theme.oledMode ? Colors.black : const Color(0xFF080A10),
      body: Stack(
        fit: StackFit.expand,
        children: [
          // Living, orbiting ambient cover-color aurora backdrop
          RepaintBoundary(
            child: AnimatedBuilder(
              animation: _auroraCtrl,
              builder: (_, _) => CustomPaint(
                painter: _AuroraBackdropPainter(
                  phase: _auroraCtrl.value * math.pi * 2,
                  step: _step,
                  accent: accent,
                  oled: theme.oledMode,
                ),
              ),
            ),
          ),

          // Foreground content
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                _buildTopProgressBar(accent),
                Expanded(
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 340),
                    switchInCurve: CadenzaCurves.ios,
                    switchOutCurve: Curves.easeInCubic,
                    transitionBuilder: (child, anim) {
                      final offsetTween = Tween<Offset>(
                        begin: Offset(_goingForward ? 0.06 : -0.06, 0),
                        end: Offset.zero,
                      );
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: offsetTween.animate(anim),
                          child: child,
                        ),
                      );
                    },
                    child: switch (_step) {
                      0 => _buildWelcomeStep(accent),
                      1 => _buildAccountStep(accent),
                      2 => _buildTasteStep(accent),
                      3 => _buildCustomizeStep(theme),
                      _ => _buildAudioFinishStep(theme),
                    },
                  ),
                ),
                SizedBox(height: bottomInset > 0 ? bottomInset : 12),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // ===================== TOP PROGRESS PILLS =====================

  Widget _buildTopProgressBar(Color accent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 8),
      child: Column(
        children: [
          Row(
            children: [
              if (_step > 0)
                SpringTap(
                  pressedScale: 0.90,
                  onTap: () => _goTo(_step - 1),
                  child: Container(
                    width: 34,
                    height: 34,
                    margin: const EdgeInsets.only(right: 10),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                    ),
                    child: const Icon(Icons.arrow_back_rounded, size: 17, color: Colors.white),
                  ),
                )
              else
                Container(
                  width: 34,
                  height: 34,
                  margin: const EdgeInsets.only(right: 10),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: accent.withValues(alpha: 0.28)),
                  ),
                  child: Center(child: CadenzaMark(size: 18, arcColor: accent)),
                ),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'CADENZA SETUP',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: _bodyStyle(
                        size: 10,
                        weight: FontWeight.w800,
                        letterSpacing: 1.4,
                        color: Colors.white.withValues(alpha: 0.48),
                        height: 1.1,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      _stepLabels[_step],
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: _bodyStyle(
                        size: 13.5,
                        weight: FontWeight.w700,
                        color: Colors.white,
                        height: 1.15,
                      ),
                    ),
                  ],
                ),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                ),
                child: Text(
                  '${_step + 1} / $_totalSteps',
                  style: _bodyStyle(
                    size: 11.5,
                    weight: FontWeight.w700,
                    color: Colors.white.withValues(alpha: 0.78),
                    height: 1.0,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Row(
            children: List.generate(_totalSteps, (i) {
              final active = i == _step;
              final completed = i < _step;
              return Expanded(
                flex: active ? 2 : 1,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: completed ? () => _goTo(i) : null,
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 300),
                    curve: CadenzaCurves.ios,
                    height: 4.5,
                    margin: EdgeInsets.only(right: i == _totalSteps - 1 ? 0 : 6),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      color: active
                          ? accent
                          : completed
                              ? Colors.white.withValues(alpha: 0.58)
                              : Colors.white.withValues(alpha: 0.14),
                      boxShadow: active
                          ? [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.55),
                                blurRadius: 10,
                                spreadRadius: 0.5,
                              ),
                            ]
                          : null,
                    ),
                  ),
                ),
              );
            }),
          ),
        ],
      ),
    );
  }

  // ===================== STEP 0: WELCOME =====================

  Widget _buildWelcomeStep(Color accent) {
    return Padding(
      key: const ValueKey('step-welcome'),
      padding: const EdgeInsets.fromLTRB(24, 8, 24, 16),
      child: Column(
        children: [
          const Spacer(flex: 2),
          // Animated Cadenza Mark with subtle glow pulse & orbiting halo
          AnimatedBuilder(
            animation: Listenable.merge([_pulseCtrl, _auroraCtrl]),
            builder: (_, _) {
              final pulse = Curves.easeInOutSine.transform(_pulseCtrl.value);
              final orbitAngle = _auroraCtrl.value * math.pi * 2;
              return SizedBox(
                width: 210,
                height: 210,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    CustomPaint(
                      size: const Size(210, 210),
                      painter: _WelcomeOrbitalRingPainter(
                        angle: orbitAngle,
                        pulse: pulse,
                        accent: accent,
                      ),
                    ),
                    Transform.scale(
                      scale: 0.97 + 0.04 * pulse,
                      child: Container(
                        width: 104,
                        height: 104,
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(30),
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              Colors.white.withValues(alpha: 0.16),
                              const Color(0xFF121622).withValues(alpha: 0.92),
                            ],
                          ),
                          border: Border.all(
                            color: Color.lerp(Colors.white, accent, 0.35)!
                                .withValues(alpha: 0.34 + 0.18 * pulse),
                            width: 1.3,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.24 + 0.20 * pulse),
                              blurRadius: 36 + 16 * pulse,
                              spreadRadius: 2 + 3 * pulse,
                            ),
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.5),
                              blurRadius: 24,
                              offset: const Offset(0, 12),
                            ),
                          ],
                        ),
                        child: Center(
                          child: CadenzaMark(
                            size: 52,
                            arcColor: accent,
                            barsColor: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 28),
          FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              'Welcome to Cadenza',
              textAlign: TextAlign.center,
              style: _displayStyle(size: 34, letterSpacing: -1.0),
            ),
          ),
          const SizedBox(height: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 310),
            child: Text(
              'Lossless acoustics, tactile motion, and a studio-grade listening space built around your taste.',
              textAlign: TextAlign.center,
              style: _bodyStyle(
                size: 14.5,
                color: Colors.white.withValues(alpha: 0.66),
                height: 1.5,
              ),
            ),
          ),
          const SizedBox(height: 26),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              _welcomePill(Icons.high_quality_rounded, 'Lossless FLAC', accent),
              _welcomePill(Icons.lyrics_rounded, 'Live Lyrics', CadenzaColors.cyan),
              _welcomePill(Icons.tune_rounded, 'Audio Lab', const Color(0xFFA78BFA)),
            ],
          ),
          const Spacer(flex: 3),
          _primaryActionButton(
            label: 'Get Started',
            icon: Icons.arrow_forward_rounded,
            accent: accent,
            onTap: () => _goTo(1),
          ),
        ],
      ),
    );
  }

  Widget _welcomePill(IconData icon, String label, Color tint) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: tint.withValues(alpha: 0.28)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: tint),
          const SizedBox(width: 6),
          Text(
            label,
            style: _bodyStyle(
              size: 12,
              weight: FontWeight.w700,
              color: Colors.white.withValues(alpha: 0.88),
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }

  // ===================== STEP 1: ACCOUNT & SYNC =====================

  Widget _buildAccountStep(Color accent) {
    final acc = ref.watch(accountProvider);
    final accCtrl = ref.read(accountProvider.notifier);
    final discord = ref.watch(discordRpcProvider);

    return Column(
      key: const ValueKey('step-account'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
            children: [
              Text('Sync your world', style: _displayStyle(size: 30)),
              const SizedBox(height: 8),
              Text(
                'Connect Discord or Google to sync playlists, listening stats, and your profile across devices — or skip right in as a guest.',
                style: _bodyStyle(size: 13.5, color: Colors.white.withValues(alpha: 0.62)),
              ),
              const SizedBox(height: 24),

              // Discord Quick-Connect Card
              _connectAccountCard(
                title: acc.discordBound
                    ? (acc.discordDisplayName ?? 'Discord Connected')
                    : 'Connect Discord',
                subtitle: acc.discordBound
                    ? 'Synced · ${acc.activeCadenzaId} · Rich Presence ready'
                    : 'Sync playlists, avatar, banner & live Rich Presence',
                brandColor: const Color(0xFF5865F2),
                icon: Icons.discord_rounded,
                connected: acc.discordBound,
                loading: discord.authorizing,
                avatarUrl: acc.discordAvatarUrl ?? discord.avatarUrl,
                onTap: () async {
                  HapticFeedback.selectionClick();
                  if (acc.discordBound) {
                    _goTo(2);
                    return;
                  }
                  await ref.read(discordRpcProvider.notifier).authorize();
                },
              ),
              const SizedBox(height: 12),

              // Google Quick-Connect Card
              _connectAccountCard(
                title: acc.googleBound
                    ? (acc.googleName ?? 'Google Connected')
                    : 'Connect Google',
                subtitle: acc.googleBound
                    ? (acc.googleEmail ?? 'Synced · ${acc.activeCadenzaId}')
                    : (acc.googleWaiting
                        ? 'Finish sign-in in your browser… (tap to cancel)'
                        : 'Cloud backup for playlists, likes & stats'),
                brandColor: const Color(0xFFEA4335),
                icon: Icons.g_mobiledata_rounded,
                customIcon: const GmailLogo(size: 24),
                connected: acc.googleBound,
                loading: acc.googleWaiting,
                avatarUrl: acc.googleAvatarUrl,
                onTap: () async {
                  HapticFeedback.selectionClick();
                  if (acc.googleBound) {
                    _goTo(2);
                    return;
                  }
                  if (acc.googleWaiting) {
                    accCtrl.cancelGoogleBind();
                    return;
                  }
                  await accCtrl.startGoogleBind();
                },
              ),

              if (acc.lastNotice != null && acc.lastNotice!.isNotEmpty) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: accent.withValues(alpha: 0.30)),
                  ),
                  child: Row(
                    children: [
                      Icon(Icons.info_outline_rounded, size: 16, color: accent),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(
                          acc.lastNotice!,
                          style: _bodyStyle(
                            size: 12.5,
                            weight: FontWeight.w600,
                            color: Colors.white.withValues(alpha: 0.90),
                            height: 1.3,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],

              Padding(
                padding: const EdgeInsets.symmetric(vertical: 20),
                child: Row(
                  children: [
                    Expanded(child: Divider(color: Colors.white.withValues(alpha: 0.10))),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      child: Text(
                        'OR',
                        style: _bodyStyle(
                          size: 11,
                          weight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: Colors.white.withValues(alpha: 0.38),
                        ),
                      ),
                    ),
                    Expanded(child: Divider(color: Colors.white.withValues(alpha: 0.10))),
                  ],
                ),
              ),

              // Continue as Guest card + optional inline display name
              SpringTap(
                pressedScale: 0.98,
                onTap: () => _goTo(2),
                child: Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.05),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: 44,
                        height: 44,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.09),
                          borderRadius: BorderRadius.circular(13),
                        ),
                        child: const Icon(Icons.person_outline_rounded, size: 22, color: Colors.white),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Continue as Guest',
                              style: _bodyStyle(
                                size: 15,
                                weight: FontWeight.w700,
                                color: Colors.white,
                                height: 1.2,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Keep everything local on this device · link anytime',
                              style: _bodyStyle(
                                size: 12,
                                color: Colors.white.withValues(alpha: 0.54),
                                height: 1.25,
                              ),
                            ),
                          ],
                        ),
                      ),
                      Icon(Icons.arrow_forward_rounded, size: 18, color: Colors.white.withValues(alpha: 0.55)),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 12),

              // Optional nickname toggle
              if (!_showGuestNameInput && !acc.isSignedIn)
                Align(
                  alignment: Alignment.centerLeft,
                  child: SpringTap(
                    pressedScale: 0.96,
                    onTap: () => setState(() => _showGuestNameInput = true),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.edit_rounded, size: 14, color: accent),
                          const SizedBox(width: 6),
                          Text(
                            'Set a local display name (optional)',
                            style: _bodyStyle(
                              size: 12.5,
                              weight: FontWeight.w600,
                              color: accent,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                )
              else if (_showGuestNameInput && !acc.isSignedIn)
                TextField(
                  controller: _nameCtrl,
                  onChanged: (_) => setState(() {}),
                  style: _bodyStyle(size: 14.5, weight: FontWeight.w600, color: Colors.white),
                  decoration: InputDecoration(
                    hintText: 'What should Cadenza call you?',
                    hintStyle: _bodyStyle(size: 14, color: Colors.white.withValues(alpha: 0.40)),
                    prefixIcon: Icon(Icons.badge_outlined, size: 18, color: accent),
                    filled: true,
                    fillColor: Colors.white.withValues(alpha: 0.06),
                    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
                    border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(14),
                      borderSide: BorderSide(color: accent.withValues(alpha: 0.75)),
                    ),
                  ),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 8),
          child: _primaryActionButton(
            label: acc.isSignedIn ? 'Continue Synced' : 'Skip for Now',
            icon: Icons.arrow_forward_rounded,
            accent: accent,
            subtle: !acc.isSignedIn,
            onTap: () => _goTo(2),
          ),
        ),
      ],
    );
  }

  Widget _connectAccountCard({
    required String title,
    required String subtitle,
    required Color brandColor,
    required IconData icon,
    Widget? customIcon,
    required bool connected,
    required bool loading,
    required String? avatarUrl,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.98,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: connected
                ? [
                    CadenzaColors.emerald.withValues(alpha: 0.20),
                    const Color(0xFF121722).withValues(alpha: 0.90),
                  ]
                : [
                    brandColor.withValues(alpha: 0.18),
                    const Color(0xFF131722).withValues(alpha: 0.88),
                  ],
          ),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: connected
                ? CadenzaColors.emerald.withValues(alpha: 0.55)
                : brandColor.withValues(alpha: 0.34),
            width: connected ? 1.4 : 1.1,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: brandColor.withValues(alpha: 0.22),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: brandColor.withValues(alpha: 0.42)),
              ),
              clipBehavior: Clip.antiAlias,
              child: (connected && avatarUrl != null && avatarUrl.isNotEmpty)
                  ? CachedNetworkImage(imageUrl: avatarUrl, fit: BoxFit.cover)
                  : Center(
                      child: customIcon ?? Icon(icon, size: 26, color: Colors.white),
                    ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: _bodyStyle(
                      size: 15.5,
                      weight: FontWeight.w800,
                      color: Colors.white,
                      height: 1.2,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 2,
                    overflow: TextOverflow.fade,
                    style: _bodyStyle(
                      size: 12,
                      color: Colors.white.withValues(alpha: 0.62),
                      height: 1.3,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            if (loading)
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: brandColor),
              )
            else if (connected)
              Container(
                width: 28,
                height: 28,
                decoration: const BoxDecoration(
                  color: CadenzaColors.emerald,
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.check_rounded, size: 17, color: Colors.black),
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  'Link',
                  style: _bodyStyle(
                    size: 12,
                    weight: FontWeight.w700,
                    color: Colors.white,
                    height: 1.0,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  // ===================== STEP 2: YOUR TASTE =====================

  Widget _buildTasteStep(Color accent) {
    final totalPicks = _pickedGenres.length + _pickedArtists.length;
    final metGoal = totalPicks >= 3;

    return Column(
      key: const ValueKey('step-taste'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 10, 22, 20),
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Text('Tune your taste', style: _displayStyle(size: 30)),
                  ),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(
                      color: metGoal
                          ? CadenzaColors.emerald.withValues(alpha: 0.18)
                          : accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: metGoal
                            ? CadenzaColors.emerald.withValues(alpha: 0.55)
                            : accent.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          metGoal ? Icons.check_circle_rounded : Icons.auto_awesome_rounded,
                          size: 14,
                          color: metGoal ? CadenzaColors.emerald : accent,
                        ),
                        const SizedBox(width: 5),
                        Text(
                          metGoal ? '$totalPicks picked' : '$totalPicks / 3+',
                          style: _bodyStyle(
                            size: 11.5,
                            weight: FontWeight.w800,
                            color: metGoal ? CadenzaColors.emerald : accent,
                            height: 1.0,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                'Pick 3+ genres and artists so your Home feed and Daily Mixes hit right from track one.',
                style: _bodyStyle(size: 13.5, color: Colors.white.withValues(alpha: 0.62)),
              ),
              const SizedBox(height: 20),

              _sectionHeader('GENRES'),
              const SizedBox(height: 10),
              Wrap(
                spacing: 9,
                runSpacing: 9,
                children: [
                  for (final (label, topCol, botCol, icon) in _genres)
                    _genrePill(
                      label: label,
                      topCol: topCol,
                      botCol: botCol,
                      icon: icon,
                      selected: _pickedGenres.contains(label),
                      onTap: () => _toggleGenre(label),
                    ),
                ],
              ),
              const SizedBox(height: 24),

              _sectionHeader('ARTISTS'),
              const SizedBox(height: 10),
              _buildArtistSearchField(accent),
              if (_artistSearchCtrl.text.trim().isNotEmpty) ...[
                const SizedBox(height: 10),
                _buildArtistSearchResultsCard(accent),
              ],
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 9,
                children: [
                  for (final artist in _displayArtistChips())
                    _artistChip(
                      name: artist,
                      thumbUrl: _thumbForArtist(artist),
                      selected: _containsArtist(artist),
                      accent: accent,
                      onTap: () => _toggleArtist(artist),
                    ),
                ],
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 8),
          child: Row(
            children: [
              SpringTap(
                pressedScale: 0.94,
                onTap: () => _goTo(3),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
                  child: Text(
                    'Skip',
                    style: _bodyStyle(
                      size: 14,
                      weight: FontWeight.w700,
                      color: Colors.white.withValues(alpha: 0.56),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _primaryActionButton(
                  label: metGoal ? 'Personalize Home' : 'Pick ${3 - totalPicks} more (or continue)',
                  icon: Icons.arrow_forward_rounded,
                  accent: accent,
                  onTap: () => _goTo(3),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _genrePill({
    required String label,
    required Color topCol,
    required Color botCol,
    required IconData icon,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.93,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: CadenzaCurves.ios,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        decoration: BoxDecoration(
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [topCol, botCol],
                )
              : LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    topCol.withValues(alpha: 0.14),
                    Colors.white.withValues(alpha: 0.04),
                  ],
                ),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: selected ? Colors.white : topCol.withValues(alpha: 0.34),
            width: selected ? 1.6 : 1.0,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: topCol.withValues(alpha: 0.38),
                    blurRadius: 16,
                    offset: const Offset(0, 4),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              selected ? Icons.check_rounded : icon,
              size: 15,
              color: selected ? Colors.white : topCol,
            ),
            const SizedBox(width: 7),
            Text(
              label,
              style: _bodyStyle(
                size: 13.5,
                weight: FontWeight.w700,
                color: Colors.white,
                height: 1.0,
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<String> _displayArtistChips() {
    final ordered = <String>[];
    final seen = <String>{};
    for (final artist in _searchedPickedArtists) {
      final key = artist.trim().toLowerCase();
      if (key.isNotEmpty && _containsArtist(artist) && seen.add(key)) {
        ordered.add(artist);
      }
    }
    for (final artist in _artists) {
      final key = artist.trim().toLowerCase();
      if (seen.add(key)) {
        ordered.add(artist);
      }
    }
    return ordered;
  }

  String? _thumbForArtist(String name) {
    final direct = _artistThumbs[name];
    if (direct != null && direct.isNotEmpty) return direct;
    final key = name.trim().toLowerCase();
    for (final entry in _artistThumbs.entries) {
      if (entry.key.trim().toLowerCase() == key && entry.value.isNotEmpty) {
        return entry.value;
      }
    }
    return null;
  }

  Widget _buildArtistSearchField(Color accent) {
    final hasQuery = _artistSearchCtrl.text.isNotEmpty;
    return ClipRRect(
      borderRadius: BorderRadius.circular(16),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.07),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: hasQuery
                  ? accent.withValues(alpha: 0.55)
                  : Colors.white.withValues(alpha: 0.13),
              width: hasQuery ? 1.25 : 1.0,
            ),
          ),
          child: TextField(
            controller: _artistSearchCtrl,
            onChanged: _onArtistSearchChanged,
            textInputAction: TextInputAction.search,
            style: _bodyStyle(size: 14, weight: FontWeight.w600, color: Colors.white),
            decoration: InputDecoration(
              hintText: 'Search any artist...',
              hintStyle: _bodyStyle(
                size: 13.5,
                color: Colors.white.withValues(alpha: 0.42),
              ),
              prefixIcon: Icon(
                Icons.search_rounded,
                size: 19,
                color: hasQuery ? accent : Colors.white.withValues(alpha: 0.55),
              ),
              suffixIcon: (hasQuery || _searchingArtists)
                  ? Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (_searchingArtists)
                          Padding(
                            padding: EdgeInsets.only(right: hasQuery ? 6 : 14),
                            child: SizedBox(
                              width: 15,
                              height: 15,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: accent,
                              ),
                            ),
                          ),
                        if (hasQuery)
                          IconButton(
                            onPressed: _clearArtistSearch,
                            splashRadius: 18,
                            icon: Icon(
                              Icons.close_rounded,
                              size: 18,
                              color: Colors.white.withValues(alpha: 0.65),
                            ),
                          ),
                      ],
                    )
                  : null,
              border: InputBorder.none,
              contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildArtistSearchResultsCard(Color accent) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(18),
      child: BackdropFilter(
        filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xFF121622).withValues(alpha: 0.84),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
          ),
          child: _searchingArtists && _artistSearchResults.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                      ),
                      const SizedBox(width: 12),
                      Text(
                        'Searching artists...',
                        style: _bodyStyle(
                          size: 13,
                          color: Colors.white.withValues(alpha: 0.65),
                        ),
                      ),
                    ],
                  ),
                )
              : _artistSearchResults.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                      child: Text(
                        'No matching artists found for "${_artistSearchCtrl.text.trim()}"',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: _bodyStyle(
                          size: 12.5,
                          color: Colors.white.withValues(alpha: 0.52),
                        ),
                      ),
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (var i = 0; i < _artistSearchResults.length; i++) ...[
                          _artistSearchResultRow(
                            item: _artistSearchResults[i],
                            accent: accent,
                          ),
                          if (i < _artistSearchResults.length - 1)
                            Divider(
                              height: 1,
                              indent: 64,
                              endIndent: 14,
                              color: Colors.white.withValues(alpha: 0.07),
                            ),
                        ],
                      ],
                    ),
        ),
      ),
    );
  }

  Widget _artistSearchResultRow({
    required BrowseItem item,
    required Color accent,
  }) {
    final name = item.title.trim();
    final selected = _containsArtist(name);
    final subtitle = item.subtitle.trim();

    return SpringTap(
      pressedScale: 0.98,
      onTap: () => _toggleArtist(
        name,
        thumbUrl: item.thumbnail,
        fromSearch: true,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected
                    ? accent.withValues(alpha: 0.28)
                    : Colors.white.withValues(alpha: 0.10),
                border: Border.all(
                  color: selected
                      ? accent.withValues(alpha: 0.70)
                      : Colors.white.withValues(alpha: 0.14),
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: item.thumbnail.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: item.thumbnail,
                      memCacheWidth: 120,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => Center(
                        child: Text(
                          name.isNotEmpty ? name[0].toUpperCase() : 'A',
                          style: _bodyStyle(
                            size: 14,
                            weight: FontWeight.w800,
                            color: Colors.white,
                            height: 1.0,
                          ),
                        ),
                      ),
                    )
                  : Center(
                      child: Text(
                        name.isNotEmpty ? name[0].toUpperCase() : 'A',
                        style: _bodyStyle(
                          size: 14,
                          weight: FontWeight.w800,
                          color: Colors.white,
                          height: 1.0,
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
                    name,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: _bodyStyle(
                      size: 14,
                      weight: FontWeight.w700,
                      color: Colors.white,
                      height: 1.2,
                    ),
                  ),
                  if (subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: _bodyStyle(
                        size: 11.5,
                        color: Colors.white.withValues(alpha: 0.52),
                        height: 1.2,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 10),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              curve: CadenzaCurves.ios,
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
              decoration: BoxDecoration(
                color: selected
                    ? accent.withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                  color: selected ? accent : Colors.white.withValues(alpha: 0.18),
                  width: selected ? 1.3 : 1.0,
                ),
              ),
              child: Text(
                selected ? '✓ Selected' : '+ Follow',
                style: _bodyStyle(
                  size: 11.5,
                  weight: FontWeight.w800,
                  color: selected ? accent : Colors.white,
                  height: 1.0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _artistChip({
    required String name,
    required String? thumbUrl,
    required bool selected,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: CadenzaCurves.ios,
        padding: const EdgeInsets.fromLTRB(6, 6, 13, 6),
        decoration: BoxDecoration(
          color: selected
              ? accent.withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(28),
          border: Border.all(
            color: selected ? accent : Colors.white.withValues(alpha: 0.11),
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected
                    ? accent.withValues(alpha: 0.35)
                    : Colors.white.withValues(alpha: 0.10),
              ),
              clipBehavior: Clip.antiAlias,
              child: thumbUrl != null && thumbUrl.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: thumbUrl,
                      memCacheWidth: 120,
                      fit: BoxFit.cover,
                    )
                  : Center(
                      child: Text(
                        name.isNotEmpty ? name[0].toUpperCase() : 'A',
                        style: _bodyStyle(
                          size: 12,
                          weight: FontWeight.w800,
                          color: Colors.white.withValues(alpha: 0.85),
                          height: 1.0,
                        ),
                      ),
                    ),
            ),
            const SizedBox(width: 8),
            Text(
              name,
              style: _bodyStyle(
                size: 13,
                weight: FontWeight.w700,
                color: Colors.white,
                height: 1.0,
              ),
            ),
            if (selected) ...[
              const SizedBox(width: 6),
              Icon(Icons.check_circle_rounded, size: 15, color: accent),
            ],
          ],
        ),
      ),
    );
  }

  // ===================== STEP 3: MAKE IT YOURS (LIVE PREVIEW) =====================

  Widget _buildCustomizeStep(ThemeSettings theme) {
    final tCtrl = ref.read(themeSettingsProvider.notifier);
    final accent = theme.accent;

    return Column(
      key: const ValueKey('step-customize'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 16),
            children: [
              Text('Make it yours', style: _displayStyle(size: 29)),
              const SizedBox(height: 5),
              Text(
                'Tap any style below and watch your player transform live.',
                style: _bodyStyle(size: 13, color: Colors.white.withValues(alpha: 0.60)),
              ),
              const SizedBox(height: 14),

              // LIVE INTERACTIVE MINI-PLAYER PREVIEW CARD
              _buildLivePreviewCard(theme),
              const SizedBox(height: 18),

              // THEME PRESET
              _sectionHeader('THEME PRESET'),
              const SizedBox(height: 8),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (final (key, label, swatch, bgSwatch) in _themePresets)
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: SpringTap(
                          pressedScale: 0.94,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            tCtrl.applyThemePreset(key);
                            setState(() => _selectedPreset = key);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                            decoration: BoxDecoration(
                              color: _selectedPreset == key
                                  ? swatch.withValues(alpha: 0.20)
                                  : Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: _selectedPreset == key
                                    ? swatch
                                    : Colors.white.withValues(alpha: 0.11),
                                width: _selectedPreset == key ? 1.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 14,
                                  height: 14,
                                  decoration: BoxDecoration(
                                    color: bgSwatch,
                                    shape: BoxShape.circle,
                                    border: Border.all(color: swatch, width: 2.2),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Text(
                                  label,
                                  style: _bodyStyle(
                                    size: 12.5,
                                    weight: FontWeight.w700,
                                    color: Colors.white,
                                    height: 1.0,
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
              const SizedBox(height: 16),

              // PLAYER STYLE
              _sectionHeader('PLAYER STYLE'),
              const SizedBox(height: 8),
              Row(
                children: [
                  for (var i = 0; i < _playerStyles.length; i++) ...[
                    Expanded(
                      child: _segmentedOption(
                        label: _playerStyles[i].$2,
                        icon: _playerStyles[i].$3,
                        selected: theme.playerStyle == _playerStyles[i].$1,
                        accent: accent,
                        onTap: () {
                          HapticFeedback.selectionClick();
                          tCtrl.setPlayerStyle(_playerStyles[i].$1);
                        },
                      ),
                    ),
                    if (i < _playerStyles.length - 1) const SizedBox(width: 8),
                  ],
                ],
              ),
              const SizedBox(height: 16),

              // SEEKBAR STYLE
              _sectionHeader('SEEKBAR STYLE'),
              const SizedBox(height: 8),
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                ),
                child: Row(
                  children: [
                    for (final (key, label) in _seekbarStyles)
                      Expanded(
                        child: SpringTap(
                          pressedScale: 0.95,
                          onTap: () {
                            HapticFeedback.selectionClick();
                            tCtrl.setSeekbarStyle(key);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            curve: CadenzaCurves.ios,
                            padding: const EdgeInsets.symmetric(vertical: 10),
                            decoration: BoxDecoration(
                              color: theme.seekbarStyle == key
                                  ? accent
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: Center(
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  label,
                                  style: _bodyStyle(
                                    size: 12.5,
                                    weight: FontWeight.w800,
                                    color: theme.seekbarStyle == key
                                        ? _contrastFor(accent)
                                        : Colors.white.withValues(alpha: 0.72),
                                    height: 1.0,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 8),
          child: _primaryActionButton(
            label: 'Continue',
            icon: Icons.arrow_forward_rounded,
            accent: accent,
            onTap: () => _goTo(4),
          ),
        ),
      ],
    );
  }

  Widget _segmentedOption({
    required String label,
    required IconData icon,
    required bool selected,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        curve: CadenzaCurves.ios,
        padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
        decoration: BoxDecoration(
          color: selected ? accent.withValues(alpha: 0.20) : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(13),
          border: Border.all(
            color: selected ? accent : Colors.white.withValues(alpha: 0.10),
            width: selected ? 1.4 : 1.0,
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 17,
              color: selected ? accent : Colors.white.withValues(alpha: 0.65),
            ),
            const SizedBox(height: 5),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                label,
                style: _bodyStyle(
                  size: 11.5,
                  weight: FontWeight.w700,
                  color: selected ? Colors.white : Colors.white.withValues(alpha: 0.70),
                  height: 1.0,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildLivePreviewCard(ThemeSettings theme) {
    final accent = theme.accent;
    final isGlass = theme.liquidGlass;
    final isOled = theme.oledMode;
    final isWarm = _selectedPreset == 'vinyl';
    final style = theme.playerStyle;

    final Color cardBg = isOled
        ? const Color(0xFF050608)
        : isWarm
            ? const Color(0xFF1A1410)
            : isGlass
                ? Colors.white.withValues(alpha: 0.08)
                : const Color(0xFF131722);

    final Color borderColor = isGlass
        ? Colors.white.withValues(alpha: 0.28)
        : accent.withValues(alpha: isOled ? 0.28 : 0.22);

    final String previewArtist =
        _pickedArtists.isNotEmpty ? _pickedArtists.first : 'The Weeknd';
    final String previewTitle = switch (previewArtist) {
      'Lil Tecca' => '500lbs',
      'Drake' => 'Passionfruit',
      'SZA' => 'Snooze',
      'Central Cee' => 'Sprinter',
      'ILLIT' => 'Magnetic',
      'NewJeans' => 'Super Shy',
      'Cup of Joe' => 'Tingin',
      'Frank Ocean' => 'Nights',
      'Billie Eilish' => 'BIRDS OF A FEATHER',
      'Travis Scott' => 'TELEKINESIS',
      'Arctic Monkeys' => '505',
      _ => 'After Hours',
    };
    final String? coverUrl = _artistThumbs[previewArtist];

    Widget cardBody = AnimatedContainer(
      duration: const Duration(milliseconds: 280),
      curve: CadenzaCurves.ios,
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: borderColor, width: isGlass ? 1.3 : 1.0),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: isOled ? 0.10 : 0.18),
            blurRadius: 28,
            offset: const Offset(0, 12),
          ),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(
        children: [
          // Full-bleed edge header glow when style == 'edge'
          if (style == 'edge')
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      accent.withValues(alpha: 0.34),
                      cardBg.withValues(alpha: 0.92),
                      cardBg,
                    ],
                    stops: const [0.0, 0.55, 1.0],
                  ),
                ),
              ),
            ),

          // Specular liquid glass top highlight
          if (isGlass)
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              height: 44,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.white.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),

          Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Top preview badge + live indicator
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3.5),
                      decoration: BoxDecoration(
                        color: accent.withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(8),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          PlayingBarsIcon(
                            playing: _previewPlaying,
                            color: accent,
                            size: 10,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            'LIVE PREVIEW',
                            style: _bodyStyle(
                              size: 9.5,
                              weight: FontWeight.w800,
                              letterSpacing: 1.0,
                              color: accent,
                              height: 1.0,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const Spacer(),
                    Text(
                      '${_playerStyleDisplayName(style)} · ${_seekbarDisplayName(theme.seekbarStyle)}',
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: _bodyStyle(
                        size: 10.5,
                        weight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.48),
                        height: 1.0,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),

                // Center track showcase (adapts to Full / Card / Vinyl / Minimal)
                Row(
                  children: [
                    if (style != 'minimal') ...[
                      _buildPreviewArtwork(
                        style: style,
                        accent: accent,
                        coverUrl: coverUrl,
                      ),
                      const SizedBox(width: 14),
                    ],
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (style == 'minimal') ...[
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                              margin: const EdgeInsets.only(bottom: 6),
                              decoration: BoxDecoration(
                                border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                'FLAC · 24-BIT',
                                style: _bodyStyle(
                                  size: 9,
                                  weight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                  color: Colors.white.withValues(alpha: 0.72),
                                  height: 1.0,
                                ),
                              ),
                            ),
                          ],
                          Text(
                            previewTitle,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: _displayStyle(
                              size: style == 'minimal' ? 21 : 18,
                              letterSpacing: -0.4,
                              height: 1.15,
                            ),
                          ),
                          const SizedBox(height: 3),
                          Text(
                            previewArtist,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: _bodyStyle(
                              size: 13,
                              weight: FontWeight.w600,
                              color: Colors.white.withValues(alpha: 0.62),
                              height: 1.2,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    SpringTap(
                      pressedScale: 0.86,
                      onTap: () => setState(() => _previewLiked = !_previewLiked),
                      child: Padding(
                        padding: const EdgeInsets.all(6),
                        child: AnimatedLikeIcon(
                          liked: _previewLiked,
                          accent: accent,
                          size: 20,
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    SpringTap(
                      pressedScale: 0.88,
                      onTap: () {
                        setState(() {
                          _previewPlaying = !_previewPlaying;
                          if (_previewPlaying) {
                            _vinylCtrl.repeat();
                          } else {
                            _vinylCtrl.stop();
                          }
                        });
                      },
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          color: accent,
                          shape: BoxShape.circle,
                          boxShadow: [
                            BoxShadow(
                              color: accent.withValues(alpha: 0.42),
                              blurRadius: 14,
                            ),
                          ],
                        ),
                        child: Center(
                          child: AnimatedPlayPauseIcon(
                            playing: _previewPlaying,
                            size: 22,
                            color: _contrastFor(accent),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),

                // Live animated Seekbar Preview (Wavelength / Wavey / Simple)
                AnimatedBuilder(
                  animation: _auroraCtrl,
                  builder: (_, _) => SizedBox(
                    height: 24,
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _PreviewSeekbarPainter(
                        style: theme.seekbarStyle,
                        accent: accent,
                        phase: _previewPlaying ? _auroraCtrl.value * math.pi * 2 : 0.0,
                        progress: 0.56,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 4),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Text(
                      '1:48',
                      style: _bodyStyle(
                        size: 10.5,
                        weight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.46),
                        height: 1.0,
                      ),
                    ),
                    Text(
                      '3:12',
                      style: _bodyStyle(
                        size: 10.5,
                        weight: FontWeight.w600,
                        color: Colors.white.withValues(alpha: 0.46),
                        height: 1.0,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );

    if (isGlass) {
      cardBody = ClipRRect(
        borderRadius: BorderRadius.circular(24),
        child: BackdropFilter(
          filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: cardBody,
        ),
      );
    }

    return cardBody;
  }

  Widget _buildPreviewArtwork({
    required String style,
    required Color accent,
    required String? coverUrl,
  }) {
    if (style == 'vinyl') {
      return RotationTransition(
        turns: _vinylCtrl,
        child: Container(
          width: 64,
          height: 64,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const RadialGradient(
              colors: [Color(0xFF222530), Color(0xFF0A0B0F), Color(0xFF1A1D26)],
              stops: [0.35, 0.72, 1.0],
            ),
            border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 1.2),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.55),
                blurRadius: 14,
              ),
            ],
          ),
          child: Center(
            child: Container(
              width: 28,
              height: 28,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: accent,
                border: Border.all(color: Colors.black, width: 2.2),
              ),
              clipBehavior: Clip.antiAlias,
              child: coverUrl != null && coverUrl.isNotEmpty
                  ? CachedNetworkImage(imageUrl: coverUrl, fit: BoxFit.cover)
                  : Center(
                      child: Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: Colors.black,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ),
            ),
          ),
        ),
      );
    }

    final double radius = style == 'edge' ? 16 : 10;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 220),
      width: style == 'edge' ? 62 : 56,
      height: style == 'edge' ? 62 : 56,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(radius),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [accent, const Color(0xFF1B1F2E)],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: style == 'square' ? 0.24 : 0.12),
          width: style == 'square' ? 1.5 : 1.0,
        ),
      ),
      clipBehavior: Clip.antiAlias,
      child: coverUrl != null && coverUrl.isNotEmpty
          ? CachedNetworkImage(imageUrl: coverUrl, fit: BoxFit.cover)
          : Center(
              child: CadenzaMark(size: 28, arcColor: Colors.white, barsColor: Colors.white),
            ),
    );
  }

  String _playerStyleDisplayName(String style) => switch (style) {
        'square' => 'Card',
        'vinyl' => 'Vinyl',
        'minimal' => 'Minimal',
        _ => 'Full',
      };

  String _seekbarDisplayName(String style) => switch (style) {
        'wavey' => 'Wavey',
        'simple' => 'Simple',
        _ => 'Wavelength',
      };

  // ===================== STEP 4: AUDIO QUALITY & FINISH =====================

  Widget _buildAudioFinishStep(ThemeSettings theme) {
    final accent = theme.accent;
    final acc = ref.watch(accountProvider);
    final totalTaste = _pickedGenres.length + _pickedArtists.length;

    return Column(
      key: const ValueKey('step-audio'),
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.fromLTRB(22, 12, 22, 20),
            children: [
              Text('Studio-grade sound', style: _displayStyle(size: 30)),
              const SizedBox(height: 8),
              Text(
                'Choose your default streaming fidelity. You can switch anytime inside Audio Lab.',
                style: _bodyStyle(size: 13.5, color: Colors.white.withValues(alpha: 0.62)),
              ),
              const SizedBox(height: 22),

              _audioQualityCard(
                keyName: 'Lossless',
                title: 'Lossless FLAC',
                subtitle: 'Uncompressed 24-bit studio master with instant stream fallback',
                badge: 'HI-RES',
                bitrate: '~1411 kbps',
                icon: Icons.spatial_audio_off_rounded,
                badgeColor: const Color(0xFFF5A623),
                selected: _selectedQuality == 'Lossless',
                accent: accent,
              ),
              const SizedBox(height: 12),
              _audioQualityCard(
                keyName: 'High',
                title: 'High (Opus)',
                subtitle: 'Transparent, crisp acoustics balanced for everyday listening',
                badge: 'RECOMMENDED',
                bitrate: '256 kbps',
                icon: Icons.graphic_eq_rounded,
                badgeColor: CadenzaColors.emerald,
                selected: _selectedQuality == 'High',
                accent: accent,
              ),
              const SizedBox(height: 12),
              _audioQualityCard(
                keyName: 'Low',
                title: 'Data Saver',
                subtitle: 'Instant playback with minimal mobile data usage',
                badge: 'LIGHT',
                bitrate: '96 kbps',
                icon: Icons.data_saver_on_rounded,
                badgeColor: CadenzaColors.cyan,
                selected: _selectedQuality == 'Low',
                accent: accent,
              ),
              const SizedBox(height: 24),

              // Compact Setup Summary Strip
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.05),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'READY TO LAUNCH',
                      style: _bodyStyle(
                        size: 10,
                        weight: FontWeight.w800,
                        letterSpacing: 1.3,
                        color: Colors.white.withValues(alpha: 0.45),
                        height: 1.0,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _summaryChip(
                          Icons.person_rounded,
                          acc.isSignedIn
                              ? (acc.discordDisplayName ?? acc.googleName ?? 'Synced')
                              : (_nameCtrl.text.trim().isNotEmpty ? _nameCtrl.text.trim() : 'Guest'),
                        ),
                        _summaryChip(
                          Icons.favorite_rounded,
                          totalTaste > 0 ? '$totalTaste taste picks' : 'Curated mix',
                        ),
                        _summaryChip(
                          Icons.palette_rounded,
                          '${_playerStyleDisplayName(theme.playerStyle)} · ${_seekbarDisplayName(theme.seekbarStyle)}',
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(22, 8, 22, 8),
          child: _primaryActionButton(
            label: _finishing ? 'Launching Cadenza…' : 'Enter Cadenza',
            icon: Icons.play_arrow_rounded,
            accent: accent,
            loading: _finishing,
            onTap: _finish,
          ),
        ),
      ],
    );
  }

  Widget _audioQualityCard({
    required String keyName,
    required String title,
    required String subtitle,
    required String badge,
    required String bitrate,
    required IconData icon,
    required Color badgeColor,
    required bool selected,
    required Color accent,
  }) {
    return SpringTap(
      pressedScale: 0.98,
      onTap: () => _selectQuality(keyName),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        curve: CadenzaCurves.ios,
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: selected
              ? LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    accent.withValues(alpha: 0.22),
                    const Color(0xFF131722).withValues(alpha: 0.92),
                  ],
                )
              : null,
          color: selected ? null : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: selected ? accent : Colors.white.withValues(alpha: 0.10),
            width: selected ? 1.6 : 1.0,
          ),
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.22),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: 46,
              height: 46,
              decoration: BoxDecoration(
                color: selected
                    ? accent.withValues(alpha: 0.22)
                    : Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Icon(
                icon,
                size: 23,
                color: selected ? accent : Colors.white.withValues(alpha: 0.78),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.fade,
                          style: _bodyStyle(
                            size: 15.5,
                            weight: FontWeight.w800,
                            color: Colors.white,
                            height: 1.15,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                        decoration: BoxDecoration(
                          color: badgeColor.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: badgeColor.withValues(alpha: 0.40)),
                        ),
                        child: Text(
                          badge,
                          style: _bodyStyle(
                            size: 9.5,
                            weight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: badgeColor,
                            height: 1.0,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: _bodyStyle(
                      size: 12,
                      color: Colors.white.withValues(alpha: 0.58),
                      height: 1.3,
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    bitrate,
                    style: _bodyStyle(
                      size: 11,
                      weight: FontWeight.w700,
                      color: selected ? accent : Colors.white.withValues(alpha: 0.42),
                      height: 1.0,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 24,
              height: 24,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: selected ? accent : Colors.transparent,
                border: Border.all(
                  color: selected ? accent : Colors.white.withValues(alpha: 0.25),
                  width: 1.8,
                ),
              ),
              child: selected
                  ? Icon(Icons.check_rounded, size: 15, color: _contrastFor(accent))
                  : null,
            ),
          ],
        ),
      ),
    );
  }

  Widget _summaryChip(IconData icon, String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.white.withValues(alpha: 0.72)),
          const SizedBox(width: 6),
          Text(
            text,
            style: _bodyStyle(
              size: 12,
              weight: FontWeight.w600,
              color: Colors.white.withValues(alpha: 0.88),
              height: 1.0,
            ),
          ),
        ],
      ),
    );
  }

  // ===================== SHARED UI PRIMITIVES =====================

  Widget _sectionHeader(String text) {
    return Text(
      text,
      style: _bodyStyle(
        size: 11,
        weight: FontWeight.w800,
        letterSpacing: 1.35,
        color: Colors.white.withValues(alpha: 0.46),
        height: 1.0,
      ),
    );
  }

  Widget _primaryActionButton({
    required String label,
    required IconData icon,
    required Color accent,
    required VoidCallback onTap,
    bool subtle = false,
    bool loading = false,
  }) {
    final fg = subtle ? Colors.white : _contrastFor(accent);
    return SpringTap(
      pressedScale: 0.97,
      onTap: loading ? null : onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 220),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 20),
        decoration: BoxDecoration(
          color: subtle ? Colors.white.withValues(alpha: 0.11) : accent,
          borderRadius: BorderRadius.circular(16),
          border: subtle ? Border.all(color: Colors.white.withValues(alpha: 0.18)) : null,
          boxShadow: subtle
              ? null
              : [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.36),
                    blurRadius: 22,
                    offset: const Offset(0, 8),
                  ),
                ],
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (loading) ...[
              SizedBox(
                width: 17,
                height: 17,
                child: CircularProgressIndicator(strokeWidth: 2.2, color: fg),
              ),
              const SizedBox(width: 10),
            ],
            Flexible(
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  label,
                  style: _bodyStyle(
                    size: 15,
                    weight: FontWeight.w800,
                    color: fg,
                    height: 1.0,
                  ),
                ),
              ),
            ),
            if (!loading) ...[
              const SizedBox(width: 8),
              Icon(icon, size: 18, color: fg),
            ],
          ],
        ),
      ),
    );
  }

  Color _contrastFor(Color bg) {
    return bg.computeLuminance() > 0.42 ? Colors.black : Colors.white;
  }
}

// ===================== CUSTOM PAINTERS =====================

class _AuroraBackdropPainter extends CustomPainter {
  final double phase;
  final int step;
  final Color accent;
  final bool oled;

  _AuroraBackdropPainter({
    required this.phase,
    required this.step,
    required this.accent,
    required this.oled,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;

    // Base deep obsidian / OLED canvas
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: oled
              ? const [Color(0xFF020305), Color(0xFF000000)]
              : const [Color(0xFF0B0E16), Color(0xFF07090F)],
        ).createShader(rect),
    );

    final double intensity = oled ? 0.14 : 0.24;
    final Color secondary = switch (step) {
      0 => const Color(0xFF38BDF8),
      1 => const Color(0xFF5865F2),
      2 => const Color(0xFFEC4899),
      3 => const Color(0xFFA78BFA),
      _ => const Color(0xFF34D399),
    };

    // Orbiting primary accent orb
    final c1 = Offset(
      size.width * (0.50 + 0.34 * math.cos(phase + step * 0.7)),
      size.height * (0.24 + 0.12 * math.sin(phase * 1.2)),
    );
    final r1 = size.width * 0.78;
    canvas.drawCircle(
      c1,
      r1,
      Paint()
        ..shader = RadialGradient(
          colors: [accent.withValues(alpha: intensity), Colors.transparent],
        ).createShader(Rect.fromCircle(center: c1, radius: r1)),
    );

    // Counter-orbiting secondary cover-color orb
    final c2 = Offset(
      size.width * (0.50 - 0.36 * math.sin(phase * 0.85 + step * 0.5)),
      size.height * (0.76 + 0.11 * math.cos(phase)),
    );
    final r2 = size.width * 0.72;
    canvas.drawCircle(
      c2,
      r2,
      Paint()
        ..shader = RadialGradient(
          colors: [secondary.withValues(alpha: intensity * 0.85), Colors.transparent],
        ).createShader(Rect.fromCircle(center: c2, radius: r2)),
    );

    // Subtle studio dot texture
    final dotPaint = Paint()..color = Colors.white.withValues(alpha: oled ? 0.025 : 0.04);
    const spacing = 28.0;
    for (double y = 14; y < size.height; y += spacing) {
      for (double x = 14; x < size.width; x += spacing) {
        canvas.drawCircle(Offset(x, y), 0.9, dotPaint);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _AuroraBackdropPainter old) =>
      old.phase != phase || old.step != step || old.accent != accent || old.oled != oled;
}

class _WelcomeOrbitalRingPainter extends CustomPainter {
  final double angle;
  final double pulse;
  final Color accent;

  _WelcomeOrbitalRingPainter({
    required this.angle,
    required this.pulse,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);

    // Soft outer rings
    for (final (radius, alpha) in const [(68.0, 0.14), (92.0, 0.08)]) {
      canvas.drawCircle(
        center,
        radius + pulse * 3.0,
        Paint()
          ..color = Colors.white.withValues(alpha: alpha)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0,
      );
    }

    // Orbiting accent arc
    final arcRect = Rect.fromCircle(center: center, radius: 68.0 + pulse * 3.0);
    canvas.drawArc(
      arcRect,
      angle,
      math.pi * 0.55,
      false,
      Paint()
        ..color = accent.withValues(alpha: 0.72)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );

    // Orbiting luminous satellite dot
    final dotOffset = Offset(
      center.dx + math.cos(angle + math.pi * 0.55) * (68.0 + pulse * 3.0),
      center.dy + math.sin(angle + math.pi * 0.55) * (68.0 + pulse * 3.0),
    );
    canvas.drawCircle(
      dotOffset,
      4.2,
      Paint()..color = accent,
    );
    canvas.drawCircle(
      dotOffset,
      9.0,
      Paint()..color = accent.withValues(alpha: 0.28),
    );
  }

  @override
  bool shouldRepaint(covariant _WelcomeOrbitalRingPainter old) =>
      old.angle != angle || old.pulse != pulse || old.accent != accent;
}

class _PreviewSeekbarPainter extends CustomPainter {
  final String style;
  final Color accent;
  final double phase;
  final double progress;

  _PreviewSeekbarPainter({
    required this.style,
    required this.accent,
    required this.phase,
    required this.progress,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cy = size.height / 2;
    final splitX = size.width * progress;

    if (style == 'simple') {
      final trackPaint = Paint()
        ..color = Colors.white.withValues(alpha: 0.16)
        ..strokeWidth = 4.0
        ..strokeCap = StrokeCap.round;
      final activePaint = Paint()
        ..color = accent
        ..strokeWidth = 4.0
        ..strokeCap = StrokeCap.round;

      canvas.drawLine(Offset(0, cy), Offset(size.width, cy), trackPaint);
      canvas.drawLine(Offset(0, cy), Offset(splitX, cy), activePaint);
      canvas.drawCircle(Offset(splitX, cy), 6.0, Paint()..color = Colors.white);
      return;
    }

    if (style == 'wavey') {
      final activePath = Path();
      final restPath = Path();
      const stepPx = 3.0;
      for (double x = 0; x <= size.width; x += stepPx) {
        final y = cy + math.sin((x * 0.085) - phase * 3.0) * 4.2;
        if (x <= splitX) {
          if (x == 0) {
            activePath.moveTo(x, y);
          } else {
            activePath.lineTo(x, y);
          }
        } else {
          if (restPath.getBounds().isEmpty) {
            restPath.moveTo(x, y);
          } else {
            restPath.lineTo(x, y);
          }
        }
      }
      canvas.drawPath(
        restPath,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.18)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.0
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawPath(
        activePath,
        Paint()
          ..color = accent
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3.2
          ..strokeCap = StrokeCap.round,
      );
      final thumbY = cy + math.sin((splitX * 0.085) - phase * 3.0) * 4.2;
      canvas.drawCircle(Offset(splitX, thumbY), 5.5, Paint()..color = Colors.white);
      return;
    }

    // Default: 'wavelength' bars
    const barCount = 34;
    final slotW = size.width / barCount;
    final barW = (slotW * 0.54).clamp(2.2, 4.0);
    for (var i = 0; i < barCount; i++) {
      final frac = i / barCount;
      final isPlayed = frac <= progress;
      final wave = 0.28 +
          0.72 *
              ((math.sin(i * 0.75 + (isPlayed ? phase * 4.0 : 0.0)) +
                          math.cos(i * 1.35)) *
                      0.25 +
                  0.5)
                  .clamp(0.0, 1.0);
      final h = (4.5 + wave * (size.height - 6.0)).clamp(4.5, size.height);
      final x = i * slotW + (slotW - barW) * 0.5;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x + barW / 2, cy), width: barW, height: h),
          const Radius.circular(2),
        ),
        Paint()
          ..color = isPlayed
              ? accent
              : Colors.white.withValues(alpha: 0.18),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _PreviewSeekbarPainter old) =>
      old.style != style ||
      old.accent != accent ||
      old.phase != phase ||
      old.progress != progress;
}
