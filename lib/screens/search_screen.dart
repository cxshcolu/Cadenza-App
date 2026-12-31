import 'dart:async';
import 'dart:math' as math;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/playback_prefs_provider.dart';
import '../providers/player_provider.dart';
import '../providers/prefs_provider.dart';
import '../services/innertube_service.dart';
import '../services/track_quality_filter.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/cadenza_visuals.dart';
import '../widgets/glass_surface.dart';
import 'artist_screen.dart';
import 'collection_screen.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final _controller = TextEditingController();
  final _focusNode = FocusNode();
  final ValueNotifier<bool> _focusNotifier = ValueNotifier<bool>(false);
  final ValueNotifier<int> _coverVersion = ValueNotifier<int>(0);
  String? _filter;
  String _activeQuery = '';
  bool _loading = false;
  String? _error;
  List<BrowseItem> _results = const [];
  List<String> _recent = const [];
  List<String> _suggestions = const [];
  Timer? _suggestDebounce;
  Timer? _searchDebounce;
  int _searchGen = 0;
  int _suggestGen = 0;

  // Cached browse home rankings so we don't re-sort on every rebuild
  String? _moodsCacheKey;
  List<(String, String, Color, Color)> _cachedMoods = const [];
  String? _genresCacheKey;
  List<(String, String, Color, Color)> _cachedGenres = const [];

  // Session-wide cached song covers for Mood & Genre cards
  static final Map<String, String> _cardCovers = {};
  static bool _prefetchStarted = false;

  static const _filters = <(String, String?)>[
    ('All', null),
    ('Songs', 'songs'),
    ('Artists', 'artists'),
    ('Albums', 'albums'),
    ('Videos', 'videos'),
    ('Playlists', 'playlists'),
    ('In My Library', 'library'),
  ];

  static const _moods = <(String, String, Color, Color)>[
    ('Chill', 'lofi chill rnb', Color(0xFF3E638C), Color(0xFF19283D)),
    ('Late Night', 'the weeknd after hours', Color(0xFF5D3A8C), Color(0xFF211338)),
    ('Energize', 'hype rap workout hits', Color(0xFFA86416), Color(0xFF422407)),
    ('Feel Good', 'upbeat pop feel good', Color(0xFF2E7D5B), Color(0xFF103325)),
    ('Focus', 'ambient instrumental study', Color(0xFF475569), Color(0xFF1A2230)),
    ('Gaming', 'phonk electronic bass', Color(0xFF8C2D4B), Color(0xFF33101D)),
  ];

  static const _genres = <(String, String, Color, Color)>[
    ('Pop', 'sabrina carpenter pop hits', Color(0xFF9E2B64), Color(0xFF3D1128)),
    ('Hip-Hop', 'lil tecca hip hop', Color(0xFFB36210), Color(0xFF422106)),
    ('R&B', 'sza frank ocean rnb', Color(0xFF5A38A6), Color(0xFF221442)),
    ('K-Pop', 'newjeans kpop hits', Color(0xFFAD3570), Color(0xFF40132A)),
    ('J-Pop', 'yoasobi jpop hits', Color(0xFF1B6B99), Color(0xFF0C2B40)),
    ('Electronic', 'daft punk electronic', Color(0xFF0E748A), Color(0xFF082E38)),
    ('Indie', 'clairo indie chill', Color(0xFF187A56), Color(0xFF0B3023)),
    ('Rock', 'deftones arctic monkeys rock', Color(0xFF992626), Color(0xFF3B0E0E)),
    ('OPM', 'cup of joe opm hits', Color(0xFFA84B1D), Color(0xFF3D1A09)),
    ('Classical', 'ludovico einaudi piano', Color(0xFF4A5B73), Color(0xFF1C232E)),
  ];

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_onFocusChanged);
    _loadRecent();
    _prefetchCardCovers();
  }

  void _onFocusChanged() {
    _focusNotifier.value = _focusNode.hasFocus;
  }

  Future<void> _prefetchCardCovers() async {
    if (_prefetchStarted) return;
    _prefetchStarted = true;
    final yt = ref.read(innerTubeProvider);
    final tasks = <(String, String)>[
      for (final m in _moods) (m.$1, m.$2),
      for (final g in _genres) (g.$1, g.$2),
    ];
    // Fetch in small batches of 4 so cards populate rapidly without flooding network
    for (var i = 0; i < tasks.length; i += 4) {
      final batch = tasks.skip(i).take(4);
      await Future.wait(batch.map((entry) async {
        if (_cardCovers.containsKey(entry.$1)) return;
        try {
          final hits = await yt.search(entry.$2, filter: 'songs');
          final thumb = hits.where((h) => h.thumbnail.isNotEmpty).firstOrNull?.thumbnail;
          if (thumb != null && thumb.isNotEmpty) {
            _cardCovers[entry.$1] = thumb;
          }
        } catch (_) {}
      }));
      if (mounted) _coverVersion.value++;
    }
  }

  Future<void> _loadRecent() async {
    final p = await SharedPreferences.getInstance();
    if (!mounted) return;
    setState(() => _recent = p.getStringList('recent_searches') ?? const []);
  }

  Future<void> _saveRecent(String q) async {
    final next = [q, ..._recent.where((e) => e.toLowerCase() != q.toLowerCase())].take(12).toList();
    setState(() => _recent = next);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('recent_searches', next);
  }

  Future<void> _removeRecent(String q) async {
    final next = _recent.where((e) => e != q).toList();
    setState(() => _recent = next);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('recent_searches', next);
  }

  Future<void> _clearAllRecent() async {
    setState(() => _recent = const []);
    final p = await SharedPreferences.getInstance();
    await p.remove('recent_searches');
  }

  /// Smart mainstream-first relevance ranking + studio quality filter + post-score deduplication.
  List<BrowseItem> _rankSearchResults(
    List<BrowseItem> raw,
    String query, {
    required bool hideExplicit,
    required Set<String> libraryIds,
    required Set<String> libraryArtists,
  }) {
    final base = prioritizeExplicitBrowseItems(raw, hideExplicit: hideExplicit);
    final qLower = query.toLowerCase().trim();
    final allowLong = TrackQualityFilter.queryAllowsLongOrMix(qLower);
    final qTokens = qLower
        .split(RegExp(r'[\s\-_,./&()]+'))
        .where((t) => t.length >= 2)
        .toList();

    const noiseWords = [
      'karaoke',
      'instrumental',
      '1 hour',
      '10 hours',
      'nightcore',
      'slowed',
      'sped up',
      'reverb',
      '8d audio',
      'bass boosted',
      'lyric video',
      'lyrics',
      'cover by',
      'reaction',
    ];
    final userAskedNoise = noiseWords.where((w) => qLower.contains(w)).toSet();

    final scored = <(BrowseItem, double, int)>[];

    for (var idx = 0; idx < base.length; idx++) {
      final item = base[idx];
      final tLower = item.title.toLowerCase().trim();
      final aLower = (item.song?.artist ?? item.subtitle).toLowerCase().trim();
      final combined = '$tLower $aLower';

      // Never show user Profiles under Artists
      if (item.kind == 'artist' &&
          (aLower.startsWith('profile') || aLower.contains('• @') || aLower.contains('· @'))) {
        continue;
      }

      // Drop 10+ min compilations/mixes & <30s clips unless user explicitly searched for them
      if (item.song != null && !allowLong) {
        final dur = item.song!.durationSecs;
        if (dur != null && (dur > TrackQualityFilter.maxStudioDurationSecs || dur < 30)) {
          continue;
        }
        if (TrackQualityFilter.isCompilationOrBootleg(item.song!.title)) {
          continue;
        }
      }

      // Preserve mild original YouTube Music ordering prior
      double score = math.max(0.0, 40.0 - idx * 1.4);

      // Mainstream popularity log-boost (100M+ play tracks beat obscure covers)
      final pop = TrackQualityFilter.parsePopularity(item.subtitle);
      if (pop > 0) {
        score += (math.log(pop) / math.ln10) * 10.5;
      }

      // Exact & prefix matching
      if (tLower == qLower) {
        score += 130.0;
      } else if (aLower == qLower && item.kind == 'artist') {
        score += 135.0;
      } else if (tLower.startsWith(qLower)) {
        score += 75.0;
      } else if (aLower.startsWith(qLower)) {
        score += item.kind == 'artist' ? 88.0 : 48.0;
      } else if (tLower.contains(qLower)) {
        score += 46.0;
      } else if (aLower.contains(qLower)) {
        score += 34.0;
      }

      // Token coverage
      if (qTokens.isNotEmpty) {
        var matched = 0;
        for (final tok in qTokens) {
          if (combined.contains(tok)) matched++;
        }
        score += (matched / qTokens.length) * 55.0;
        if (matched == qTokens.length) score += 22.0;
      }

      // Kind & official studio signals
      if (_filter == null) {
        if (item.kind == 'song') score += 22.0;
        if (item.kind == 'artist' && (tLower == qLower || tLower.contains(qLower))) score += 28.0;
        if (item.kind == 'video') score -= 24.0;
      }
      if (item.song != null) {
        if (item.song!.album != null && item.song!.album!.isNotEmpty) score += 16.0;
        if (item.thumbnail.contains('lh3.googleusercontent.com') ||
            item.thumbnail.contains('w544-h544')) {
          score += 12.0;
        }
        if (!hideExplicit) {
          if (item.song!.explicit) score += 14.0;
          if (TrackQualityFilter.isCleanEditTitle(item.song!.title)) score -= 20.0;
        }
      }

      // Penalize fan-edits / karaoke / slowed uploads unless user specifically asked for them
      for (final nw in noiseWords) {
        if (!userAskedNoise.contains(nw) && tLower.contains(nw)) {
          score -= 48.0;
        }
      }

      // Gentle boost for tracks/artists the user already loves
      if (item.song != null && libraryIds.contains(item.song!.id)) {
        score += 24.0;
      } else if (libraryArtists.any((la) => la.isNotEmpty && aLower.contains(la))) {
        score += 10.0;
      }

      scored.add((item, score, idx));
    }

    scored.sort((a, b) {
      final cmp = b.$2.compareTo(a.$2);
      return cmp != 0 ? cmp : a.$3.compareTo(b.$3);
    });

    // Deduplicate AFTER scoring so the highest-scored official studio version always wins!
    final seenSongs = <String>{};
    final out = <BrowseItem>[];
    for (final entry in scored) {
      final item = entry.$1;
      if (item.song != null) {
        final key = TrackQualityFilter.dedupeKey(item.song!);
        if (key.length > 2 && !seenSongs.add(key)) continue;
      }
      out.add(item);
    }
    return out;
  }

  Future<void> _runSearch([String? overrideQuery, String? overrideFilter, bool dismissKeyboard = false]) async {
    _suggestDebounce?.cancel();
    _searchDebounce?.cancel();
    final q = (overrideQuery ?? _controller.text).trim();
    if (overrideQuery != null) {
      _controller.value = TextEditingValue(
        text: q,
        selection: TextSelection.collapsed(offset: q.length),
      );
    }
    if (overrideFilter != null) _filter = overrideFilter;
    if (dismissKeyboard) _focusNode.unfocus();

    if (q.isEmpty) {
      _searchGen++;
      _suggestGen++;
      setState(() {
        _activeQuery = '';
        _results = const [];
        _suggestions = const [];
        _error = null;
        _loading = false;
      });
      return;
    }

    if (_filter == 'library') {
      setState(() {
        _activeQuery = q;
        _error = null;
        _loading = false;
      });
      return;
    }

    // Direct pasted YouTube / YouTube Music URL resolver
    final parsedUrl = InnerTubeService.parseYouTubeUrl(q);
    if (parsedUrl != null) {
      if (parsedUrl.kind == 'playlist' && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => CollectionScreen(
              browseId: parsedUrl.id,
              initialTitle: 'YouTube Playlist',
              initialThumb: '',
            ),
          ),
        );
        return;
      } else if (parsedUrl.kind == 'artist' && mounted) {
        Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => ArtistScreen(
              browseId: parsedUrl.id,
              initialName: 'Artist',
              initialThumb: '',
            ),
          ),
        );
        return;
      } else if (parsedUrl.kind == 'video') {
        playSongWithRadio(
          ref,
          SongItem(
            id: parsedUrl.id,
            title: 'YouTube Track',
            artist: 'YouTube Music',
            thumbnail: 'https://i.ytimg.com/vi/${parsedUrl.id}/hqdefault.jpg',
          ),
        );
        return;
      }
    }

    final gen = ++_searchGen;
    _saveRecent(q);
    setState(() {
      _activeQuery = q;
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ref.read(innerTubeProvider).search(q, filter: _filter);
      if (!mounted || gen != _searchGen) return;
      final hideExplicit = ref.read(playbackPrefsProvider).hideExplicit;
      final lib = ref.read(libraryProvider);
      final libIds = {
        ...lib.likedIds,
        for (final s in lib.downloads) s.id,
        for (final s in lib.recent) s.id,
      };
      final libArtists = {
        for (final s in [...lib.likedSongs, ...lib.recent]) s.artist.toLowerCase().trim(),
      };
      final ranked = _rankSearchResults(
        raw,
        q,
        hideExplicit: hideExplicit,
        libraryIds: libIds,
        libraryArtists: libArtists,
      );
      setState(() {
        _results = ranked;
        _loading = false;
      });
      // Silently pre-resolve the #1 search result stream so tapping Play starts near-0ms!
      final topSong = ranked.where((b) => b.song != null).firstOrNull?.song;
      if (topSong != null && cadenzaAudioHandler.streamResolver != null) {
        unawaited(cadenzaAudioHandler.streamResolver!(topSong, forceRefresh: false).catchError((_) => null));
      }
    } catch (_) {
      if (!mounted || gen != _searchGen) return;
      setState(() {
        _error = 'Search failed. Check your connection and try again.';
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    _suggestDebounce?.cancel();
    _searchDebounce?.cancel();
    _focusNode.removeListener(_onFocusChanged);
    _focusNotifier.dispose();
    _coverVersion.dispose();
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  void _onQueryChanged(String val) {
    _suggestDebounce?.cancel();
    _searchDebounce?.cancel();
    final q = val.trim();
    if (q.isEmpty) {
      _searchGen++;
      _suggestGen++;
      if (_activeQuery.isNotEmpty || _suggestions.isNotEmpty || _results.isNotEmpty || _loading || _error != null) {
        setState(() {
          _activeQuery = '';
          _suggestions = const [];
          _results = const [];
          _error = null;
          _loading = false;
        });
      }
      return;
    }
    if (InnerTubeService.parseYouTubeUrl(q) != null) return;
    if (q.length >= 2) {
      final sGen = ++_suggestGen;
      _suggestDebounce = Timer(const Duration(milliseconds: 180), () async {
        final s = await ref.read(innerTubeProvider).fetchSearchSuggestions(q);
        if (mounted && sGen == _suggestGen && _controller.text.trim() == q) {
          setState(() => _suggestions = s);
        }
      });
    }
    _searchDebounce = Timer(const Duration(milliseconds: 260), () {
      if (mounted && _controller.text.trim() == q) {
        _runSearch();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final playingId = ref.watch(playerProvider.select((p) => p.current?.id));
    final mq = MediaQuery.of(context);
    final top = math.max(mq.padding.top, mq.viewPadding.top);
    final query = _activeQuery;
    final showingResults = query.isNotEmpty && (_filter == 'library' || _results.isNotEmpty || _loading || _error != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 14, CadenzaMetrics.gutter, 12),
          child: Row(
            children: [
              const Text(
                'Search',
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: CadenzaColors.text,
                  letterSpacing: -0.6,
                ),
              ),
              const Spacer(),
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: accent.withValues(alpha: 0.30)),
                ),
                alignment: Alignment.center,
                child: CadenzaMark(size: 18, arcColor: accent),
              ),
            ],
          ),
        ),

        // Elevated Search Bar with focus accent rim (isolated ValueListenableBuilder -> zero page rebuilds on focus/typing)
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
          child: ValueListenableBuilder<bool>(
            valueListenable: _focusNotifier,
            builder: (_, hasFocus, child) => AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(18),
                color: Colors.white.withValues(alpha: hasFocus ? 0.11 : 0.075),
                border: Border.all(
                  color: hasFocus
                      ? accent.withValues(alpha: 0.65)
                      : Colors.white.withValues(alpha: 0.12),
                  width: hasFocus ? 1.25 : 0.9,
                ),
                boxShadow: hasFocus
                    ? [
                        BoxShadow(
                          color: accent.withValues(alpha: 0.16),
                          blurRadius: 18,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
              child: Row(
                children: [
                  Icon(
                    Icons.search_rounded,
                    color: hasFocus ? accent : CadenzaColors.textSecondary,
                    size: 20,
                  ),
                  const SizedBox(width: 10),
                  child!,
                ],
              ),
            ),
            child: Expanded(
              child: Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: _controller,
                      focusNode: _focusNode,
                      style: const TextStyle(color: CadenzaColors.text, fontSize: 14.5, fontWeight: FontWeight.w500),
                      textInputAction: TextInputAction.search,
                      decoration: const InputDecoration(
                        hintText: 'Songs, artists, albums, or YouTube link',
                        hintStyle: TextStyle(color: CadenzaColors.textTertiary, fontSize: 13.5),
                        border: InputBorder.none,
                      ),
                      onSubmitted: (_) => _runSearch(null, null, true),
                      onChanged: _onQueryChanged,
                    ),
                  ),
                  ValueListenableBuilder<TextEditingValue>(
                    valueListenable: _controller,
                    builder: (_, val, _) {
                      if (val.text.isEmpty) return const SizedBox.shrink();
                      return SpringTap(
                        pressedScale: 0.86,
                        onTap: () {
                          _suggestDebounce?.cancel();
                          _searchDebounce?.cancel();
                          _searchGen++;
                          _suggestGen++;
                          _controller.clear();
                          setState(() {
                            _activeQuery = '';
                            _filter = null;
                            _suggestions = const [];
                            _results = const [];
                            _error = null;
                            _loading = false;
                          });
                        },
                        child: Container(
                          width: 26,
                          height: 26,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.close_rounded, size: 15, color: Colors.white),
                        ),
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),

        // Quick Search Suggestion Pills (FIXED: captures picked query before clearing list!)
        if (_suggestions.isNotEmpty) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 34,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
              itemCount: _suggestions.length,
              separatorBuilder: (_, _) => const SizedBox(width: 7),
              itemBuilder: (_, idx) {
                final picked = _suggestions[idx];
                return SpringTap(
                  pressedScale: 0.94,
                  onTap: () {
                    setState(() => _suggestions = const []);
                    _runSearch(picked, null, true);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [
                          Colors.white.withValues(alpha: 0.09),
                          Colors.white.withValues(alpha: 0.045),
                        ],
                      ),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.13)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.search_rounded, size: 13.5, color: accent.withValues(alpha: 0.85)),
                        const SizedBox(width: 6),
                        Text(
                          picked,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],

        // Filter Tabs with hairline divider below
        if (showingResults) ...[
          const SizedBox(height: 10),
          SizedBox(
            height: 38,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
              itemCount: _filters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final (label, key) = _filters[i];
                final selected = _filter == key;
                return SpringTap(
                  pressedScale: 0.94,
                  onTap: () {
                    if (_filter == key) return;
                    setState(() => _filter = key);
                    _runSearch();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 180),
                    curve: Curves.easeOutCubic,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      gradient: selected
                          ? LinearGradient(
                              begin: Alignment.topLeft,
                              end: Alignment.bottomRight,
                              colors: [
                                accent.withValues(alpha: 0.24),
                                accent.withValues(alpha: 0.10),
                              ],
                            )
                          : LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: 0.07),
                                Colors.white.withValues(alpha: 0.035),
                              ],
                            ),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(
                        color: selected ? accent.withValues(alpha: 0.78) : Colors.white.withValues(alpha: 0.11),
                        width: selected ? 1.2 : 0.9,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (selected)
                          Container(
                            width: 6,
                            height: 6,
                            margin: const EdgeInsets.only(right: 6),
                            decoration: BoxDecoration(
                              color: accent,
                              shape: BoxShape.circle,
                            ),
                          ),
                        Text(
                          label,
                          style: TextStyle(
                            color: selected ? Colors.white : CadenzaColors.textSecondary,
                            fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          const SizedBox(height: 10),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
            child: Container(
              height: 1,
              width: double.infinity,
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [
                    Colors.white.withValues(alpha: 0.04),
                    Colors.white.withValues(alpha: 0.18),
                    Colors.white.withValues(alpha: 0.04),
                  ],
                ),
              ),
            ),
          ),
        ],

        const SizedBox(height: 10),

        Expanded(
          child: _loading
              ? ListView(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 120),
                  children: const [
                    ShimmerSkeleton(height: 112, borderRadius: 18),
                    SizedBox(height: 18),
                    ShimmerSkeleton(width: 110, height: 16, borderRadius: 6),
                    SizedBox(height: 10),
                    ShimmerSkeleton(height: 58, borderRadius: 14),
                    SizedBox(height: 8),
                    ShimmerSkeleton(height: 58, borderRadius: 14),
                    SizedBox(height: 8),
                    ShimmerSkeleton(height: 58, borderRadius: 14),
                    SizedBox(height: 8),
                    ShimmerSkeleton(height: 58, borderRadius: 14),
                  ],
                )
              : _error != null
                  ? Center(child: Text(_error!, style: const TextStyle(color: CadenzaColors.textSecondary)))
                  : showingResults
                      ? (_filter == 'library'
                          ? _buildLibrarySearchResults(query, accent, playingId)
                          : _filter == null
                              ? _buildGroupedSummary(query, accent, playingId)
                              : _buildFlatResults(accent, playingId))
                      : _buildBrowseHome(accent),
        ),
      ],
    );
  }

  Widget _buildLibrarySearchResults(String query, Color accent, String? playingId) {
    final lib = ref.watch(libraryProvider);
    final qLower = query.toLowerCase();
    final seen = <String>{};
    final matches = <SongItem>[];
    for (final s in [
      ...lib.likedSongs,
      ...lib.downloads,
      ...lib.playlists.expand((p) => p.songs),
      ...lib.recent,
    ]) {
      if (s.id.isEmpty || !seen.add(s.id)) continue;
      if (s.title.toLowerCase().contains(qLower) || s.artist.toLowerCase().contains(qLower)) {
        matches.add(s);
      }
    }
    if (matches.isEmpty) {
      return Center(
        child: Text(
          'No matching tracks in your library for "$query".',
          style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 13.5),
        ),
      );
    }
    return ListView.builder(
      cacheExtent: 600,
      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 150),
      itemCount: matches.length,
      itemBuilder: (_, i) {
        final s = matches[i];
        final active = s.id == playingId;
        return RepaintBoundary(
          child: SpringTap(
            pressedScale: 0.97,
            onTap: () => ref.read(playerProvider.notifier).playList(matches, i),
            child: ListTile(
              contentPadding: const EdgeInsets.symmetric(vertical: 2),
              leading: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: s.thumbnail.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: s.thumbnail,
                        width: 46,
                        height: 46,
                        memCacheWidth: 144,
                        memCacheHeight: 144,
                        fit: BoxFit.cover,
                      )
                    : Container(width: 46, height: 46, color: CadenzaColors.surfaceElevated),
              ),
              title: Text(
                s.title,
                maxLines: 1,
                overflow: TextOverflow.fade,
                style: TextStyle(fontWeight: FontWeight.w700, color: active ? accent : CadenzaColors.text),
              ),
              subtitle: Text(
                s.artist,
                maxLines: 1,
                overflow: TextOverflow.fade,
                style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
              ),
              trailing: Icon(Icons.play_arrow_rounded, color: active ? accent : CadenzaColors.textSecondary),
            ),
          ),
        );
      },
    );
  }

  Widget _buildGroupedSummary(String query, Color accent, String? playingId) {
    final lib = ref.watch(libraryProvider);
    final qLower = query.toLowerCase();

    final seenLib = <String>{};
    final libHits = <SongItem>[];
    for (final s in [...lib.likedSongs, ...lib.downloads, ...lib.recent]) {
      if (seenLib.contains(s.id)) continue;
      if (s.title.toLowerCase().contains(qLower) || s.artist.toLowerCase().contains(qLower)) {
        seenLib.add(s.id);
        libHits.add(s);
        if (libHits.length >= 4) break;
      }
    }

    final topResult = _results.isNotEmpty ? _results.first : null;
    final rest = topResult != null ? _results.skip(1).toList() : const <BrowseItem>[];

    final songs = rest.where((e) => e.kind == 'song').toList();
    final artists = rest.where((e) => e.kind == 'artist').toList();
    final albums = rest.where((e) => e.kind == 'album').toList();
    final videos = rest.where((e) => e.kind == 'video').toList();
    final playlists = rest.where((e) => e.kind == 'playlist').toList();

    return ListView(
      cacheExtent: 600,
      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 150),
      children: [
        if (topResult != null) ...[
          _buildTopResultCard(topResult, accent),
          const SizedBox(height: 18),
        ],
        if (libHits.isNotEmpty) ...[
          Row(
            children: [
              Icon(Icons.library_music_rounded, size: 16, color: accent),
              const SizedBox(width: 7),
              const Text(
                'From your library',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: CadenzaColors.text),
              ),
            ],
          ),
          const SizedBox(height: 8),
          for (final s in libHits)
            _buildSongRow(
              BrowseItem(
                id: s.id,
                title: s.title,
                subtitle: s.artist,
                thumbnail: s.thumbnail,
                kind: 'song',
                song: s,
              ),
              accent,
              playingId,
            ),
          const SizedBox(height: 16),
        ],
        if (songs.isNotEmpty) ...[
          _sectionHeader('Songs', () {
            setState(() => _filter = 'songs');
            _runSearch();
          }),
          for (final item in songs.take(5)) _buildSongRow(item, accent, playingId),
          const SizedBox(height: 18),
        ],
        if (artists.isNotEmpty) ...[
          _sectionHeader('Artists', () {
            setState(() => _filter = 'artists');
            _runSearch();
          }),
          for (final item in artists.take(4)) _buildSongRow(item, accent, playingId),
          const SizedBox(height: 18),
        ],
        if (albums.isNotEmpty) ...[
          _sectionHeader('Albums', () {
            setState(() => _filter = 'albums');
            _runSearch();
          }),
          for (final item in albums.take(4)) _buildSongRow(item, accent, playingId),
          const SizedBox(height: 18),
        ],
        if (videos.isNotEmpty) ...[
          _sectionHeader('Videos', () {
            setState(() => _filter = 'videos');
            _runSearch();
          }),
          for (final item in videos.take(4)) _buildSongRow(item, accent, playingId),
          const SizedBox(height: 18),
        ],
        if (playlists.isNotEmpty) ...[
          _sectionHeader('Playlists', () {
            setState(() => _filter = 'playlists');
            _runSearch();
          }),
          for (final item in playlists.take(5)) _buildSongRow(item, accent, playingId),
        ],
      ],
    );
  }

  Widget _buildTopResultCard(BrowseItem item, Color accent) {
    final kindLabel = switch (item.kind) {
      'artist' => 'Artist',
      'album' => 'Album',
      'playlist' => 'Playlist',
      'video' => 'Video',
      _ => 'Top Song',
    };
    final onAccent = accent.computeLuminance() > 0.65 ? const Color(0xFF0A0D14) : Colors.white;

    return RepaintBoundary(
      child: SpringTap(
        pressedScale: 0.98,
        onTap: () => _handleItemTap(item),
        child: GlassSurface(
        borderRadius: 22,
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                accent.withValues(alpha: 0.16),
                Colors.transparent,
              ],
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(item.kind == 'artist' ? 38 : 14),
                child: SizedBox(
                  width: 74,
                  height: 74,
                  child: item.thumbnail.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: item.thumbnail,
                          fit: BoxFit.cover,
                          memCacheWidth: 192,
                          memCacheHeight: 192,
                        )
                      : Container(
                          color: CadenzaColors.surfaceElevated,
                          alignment: Alignment.center,
                          child: CadenzaMark(size: 28, arcColor: accent),
                        ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(color: accent.withValues(alpha: 0.35)),
                          ),
                          child: Text(
                            kindLabel.toUpperCase(),
                            style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: accent, letterSpacing: 0.6),
                          ),
                        ),
                        if (item.song?.explicit == true) ...[
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.16),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text('E', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white)),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.fade,
                      style: const TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: -0.35,
                        height: 1.15,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      item.song != null
                          ? '${item.song!.artist}${item.song!.formattedDuration.isNotEmpty ? ' · ${item.song!.formattedDuration}' : ''}'
                          : item.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.fade,
                      style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Container(
                width: 46,
                height: 46,
                decoration: BoxDecoration(
                  color: accent,
                  borderRadius: BorderRadius.circular(15),
                  boxShadow: [
                    BoxShadow(
                      color: accent.withValues(alpha: 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Icon(
                  item.kind == 'artist' ? Icons.arrow_forward_rounded : Icons.play_arrow_rounded,
                  color: onAccent,
                  size: 26,
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  Widget _sectionHeader(String title, VoidCallback onSeeAll) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          Text(
            title,
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CadenzaColors.text, letterSpacing: -0.3),
          ),
          const Spacer(),
          SpringTap(
            pressedScale: 0.94,
            onTap: onSeeAll,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.07),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
              ),
              child: const Row(
                children: [
                  Text(
                    'See all',
                    style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary),
                  ),
                  SizedBox(width: 2),
                  Icon(Icons.chevron_right_rounded, size: 15, color: CadenzaColors.textSecondary),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFlatResults(Color accent, String? playingId) {
    return ListView.builder(
      cacheExtent: 600,
      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 150),
      itemCount: _results.length,
      itemBuilder: (context, i) => _buildSongRow(_results[i], accent, playingId),
    );
  }

  Widget _buildSongRow(BrowseItem item, Color accent, String? playingId) {
    final active = item.song != null && item.song!.id == playingId;
    return RepaintBoundary(
      child: SpringTap(
        pressedScale: 0.985,
        onTap: () => _handleItemTap(item),
        child: Container(
        margin: const EdgeInsets.only(bottom: 4),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.12) : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
          border: active ? Border.all(color: accent.withValues(alpha: 0.30)) : null,
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(item.kind == 'artist' ? 25 : 11),
              child: SizedBox(
                width: 50,
                height: 50,
                child: item.thumbnail.isNotEmpty
                    ? CachedNetworkImage(
                        imageUrl: item.thumbnail,
                        fit: BoxFit.cover,
                        memCacheWidth: 144,
                        memCacheHeight: 144,
                      )
                    : Container(
                        color: CadenzaColors.surfaceElevated,
                        alignment: Alignment.center,
                        child: CadenzaMark(size: 20, arcColor: accent),
                      ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    style: TextStyle(
                      fontWeight: FontWeight.w700,
                      fontSize: 14.5,
                      color: active ? accent : CadenzaColors.text,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      if (item.song?.explicit == true)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
                          margin: const EdgeInsets.only(right: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text('E', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white)),
                        ),
                      Expanded(
                        child: Text(
                          item.song != null ? item.song!.artist : item.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 12.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            if (item.song != null && item.song!.formattedDuration.isNotEmpty)
              Text(
                item.song!.formattedDuration,
                style: const TextStyle(color: CadenzaColors.textTertiary, fontSize: 12, fontWeight: FontWeight.w600),
              )
            else
              Icon(Icons.chevron_right_rounded, color: Colors.white.withValues(alpha: 0.35), size: 20),
          ],
        ),
      ),
      ),
    );
  }

  void _handleItemTap(BrowseItem item) {
    _focusNode.unfocus();
    if (item.song != null) {
      playSongWithRadio(ref, item.song!);
    } else if (item.kind == 'artist') {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => ArtistScreen(
            browseId: item.id,
            initialName: item.title,
            initialThumb: item.thumbnail,
          ),
        ),
      );
    } else if (item.kind == 'album' || item.kind == 'playlist') {
      Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CollectionScreen(
            browseId: item.id,
            initialTitle: item.title,
            initialThumb: item.thumbnail,
          ),
        ),
      );
    }
  }

  Widget _buildDiscoverCard({
    required String label,
    required String tag,
    required Color c1,
    required Color c2,
    required String? coverUrl,
    required VoidCallback onTap,
  }) {
    return RepaintBoundary(
      child: SpringTap(
        pressedScale: 0.96,
        onTap: onTap,
        child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [c1, c2],
            ),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 0.9),
          ),
          child: Stack(
            children: [
              // Subtle diagonal highlight sheen
              Positioned(
                left: -24,
                top: -24,
                child: Container(
                  width: 90,
                  height: 90,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: RadialGradient(
                      colors: [Colors.white.withValues(alpha: 0.16), Colors.transparent],
                    ),
                  ),
                ),
              ),
              // Tilted real song cover artwork on the right
              Positioned(
                right: -8,
                bottom: -6,
                child: Transform.rotate(
                  angle: 0.20,
                  child: Container(
                    width: 68,
                    height: 68,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.42),
                          blurRadius: 12,
                          offset: const Offset(-2, 4),
                        ),
                      ],
                      border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 0.8),
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(11.5),
                      child: (coverUrl != null && coverUrl.isNotEmpty)
                          ? CachedNetworkImage(
                              imageUrl: coverUrl,
                              fit: BoxFit.cover,
                              memCacheWidth: 144,
                              memCacheHeight: 144,
                              fadeInDuration: const Duration(milliseconds: 220),
                              placeholder: (_, _) => Container(
                                color: Colors.black.withValues(alpha: 0.28),
                                alignment: Alignment.center,
                                child: CadenzaMark.mono(size: 22, color: Colors.white.withValues(alpha: 0.45)),
                              ),
                            )
                          : Container(
                              color: Colors.black.withValues(alpha: 0.28),
                              alignment: Alignment.center,
                              child: CadenzaMark.mono(size: 22, color: Colors.white.withValues(alpha: 0.45)),
                            ),
                    ),
                  ),
                ),
              ),
              // Top-left Cadenza mark badge + title & tag
              Padding(
                padding: const EdgeInsets.fromLTRB(13, 11, 66, 11),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        CadenzaMark.mono(size: 13, color: Colors.white.withValues(alpha: 0.78)),
                        const SizedBox(width: 5),
                        Text(
                          tag.toUpperCase(),
                          style: TextStyle(
                            fontSize: 9,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.8,
                            color: Colors.white.withValues(alpha: 0.68),
                          ),
                        ),
                      ],
                    ),
                    Text(
                      label,
                      maxLines: 2,
                      overflow: TextOverflow.fade,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                        letterSpacing: -0.3,
                        height: 1.15,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }

  List<(String, String, Color, Color)> _orderedMoods(LibraryState lib) {
    final now = DateTime.now();
    final cacheKey = '${now.year}-${now.month}-${now.day}-${now.hour}-${lib.recent.length}-${lib.likedSongs.length}';
    if (_moodsCacheKey == cacheKey && _cachedMoods.isNotEmpty) return _cachedMoods;
    final hour = now.hour;
    final daySeed = now.year * 366 + now.month * 31 + now.day;
    final corpus = [
      for (final s in [...lib.recent.take(25), ...lib.likedSongs.take(35)])
        '${s.title} ${s.artist}'.toLowerCase(),
    ].join(' ');

    const moodHints = <String, List<String>>{
      'Chill': ['chill', 'lofi', 'lo-fi', 'soft', 'calm', 'acoustic', 'clairo', 'joji', 'laufey'],
      'Late Night': ['night', 'midnight', 'weeknd', 'frank ocean', 'sza', 'brent', 'after hours', 'dark'],
      'Energize': ['hype', 'trap', 'carti', 'travis', 'tecca', 'future', 'drake', 'kendrick', 'club'],
      'Feel Good': ['pop', 'bruno', 'sabrina', 'taylor', 'newjeans', 'dua', 'happy', 'love'],
      'Focus': ['piano', 'instrumental', 'ambient', 'classical', 'study', 'soundtrack'],
      'Gaming': ['phonk', 'electronic', 'bass', 'remix', 'edm', 'daft punk', 'cyber'],
    };

    final scored = <(int, double, (String, String, Color, Color))>[];
    for (var i = 0; i < _moods.length; i++) {
      final m = _moods[i];
      double score = 0;
      for (final kw in moodHints[m.$1] ?? const <String>[]) {
        if (corpus.contains(kw)) score += 14.0;
      }
      // Time-of-day boost so moods naturally shift through the day
      if (hour >= 21 || hour < 5) {
        if (m.$1 == 'Late Night') score += 22.0;
        if (m.$1 == 'Chill') score += 12.0;
      } else if (hour >= 6 && hour < 12) {
        if (m.$1 == 'Feel Good') score += 18.0;
        if (m.$1 == 'Focus') score += 12.0;
      } else {
        if (m.$1 == 'Energize') score += 14.0;
      }
      // Gentle daily rotation jitter among similar scores
      score += ((daySeed * 31 + i * 17) % 11) * 0.5;
      scored.add((i, score, m));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    _moodsCacheKey = cacheKey;
    _cachedMoods = scored.map((e) => e.$3).toList();
    return _cachedMoods;
  }

  List<(String, String, Color, Color)> _orderedGenres(LibraryState lib, AppPrefs prefs) {
    final now = DateTime.now();
    final cacheKey = '${now.year}-${now.month}-${now.day}-${lib.recent.length}-${lib.likedSongs.length}-${prefs.tasteGenres.length}';
    if (_genresCacheKey == cacheKey && _cachedGenres.isNotEmpty) return _cachedGenres;
    final daySeed = now.year * 366 + now.month * 31 + now.day;
    final prefLower = prefs.tasteGenres.map((g) => g.toLowerCase()).toSet();
    final corpus = [
      for (final s in [...lib.recent.take(30), ...lib.likedSongs.take(40)])
        '${s.title} ${s.artist}'.toLowerCase(),
    ].join(' ');

    const genreHints = <String, List<String>>{
      'Hip-Hop': ['tecca', 'drake', 'kendrick', 'travis', 'future', 'carti', 'lil ', 'kanye', 'metro', '21 savage', 'rap'],
      'R&B': ['sza', 'weeknd', 'frank ocean', 'brent', 'daniel caesar', 'chris brown', 'summer walker', 'giveon', 'r&b'],
      'Pop': ['sabrina', 'taylor', 'ariana', 'billie', 'bruno', 'dua', 'olivia', 'bieber', 'pop'],
      'K-Pop': ['newjeans', 'bts', 'blackpink', 'twice', 'aespa', 'stray kids', 'le sserafim', 'ive', 'kpop'],
      'J-Pop': ['yoasobi', 'ado', 'kenshi', 'fujii kaze', 'vaundy', 'eve', 'king gnu', 'jpop'],
      'OPM': ['cup of joe', 'ben&ben', 'arthur nery', 'zack tabudlo', 'tj monterde', 'healy', 'al james', 'opm'],
      'Indie': ['clairo', 'beabadoobee', 'mac demarco', 'tame impala', 'cigarettes', 'laufey', 'indie'],
      'Rock': ['deftones', 'arctic monkeys', 'radiohead', 'nirvana', 'linkin park', 'coldplay', 'rock'],
      'Electronic': ['daft punk', 'fred again', 'skrillex', 'calvin harris', 'disclosure', 'edm', 'house'],
      'Classical': ['einaudi', 'chopin', 'mozart', 'beethoven', 'piano', 'orchestra', 'symphony'],
    };

    final scored = <(int, double, (String, String, Color, Color))>[];
    for (var i = 0; i < _genres.length; i++) {
      final g = _genres[i];
      double score = 0;
      if (prefLower.contains(g.$1.toLowerCase())) score += 28.0;
      for (final kw in genreHints[g.$1] ?? const <String>[]) {
        if (corpus.contains(kw)) score += 16.0;
      }
      score += ((daySeed * 19 + i * 23) % 13) * 0.5;
      scored.add((i, score, g));
    }
    scored.sort((a, b) => b.$2.compareTo(a.$2));
    _genresCacheKey = cacheKey;
    _cachedGenres = scored.map((e) => e.$3).toList();
    return _cachedGenres;
  }

  String? _tasteCoverFor(String label, LibraryState lib) {
    final cached = _cardCovers[label];
    final pool = [...lib.recent, ...lib.likedSongs];
    final lower = label.toLowerCase();
    for (final s in pool) {
      if (s.thumbnail.isEmpty) continue;
      final hay = '${s.title} ${s.artist}'.toLowerCase();
      if (hay.contains(lower)) return s.thumbnail;
    }
    return cached;
  }

  Widget _buildBrowseHome(Color accent) {
    final lib = ref.watch(libraryProvider);
    final prefs = ref.watch(appPrefsProvider);
    final moods = _orderedMoods(lib);
    final genres = _orderedGenres(lib, prefs);

    return ListView(
      cacheExtent: 600,
      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 150),
      children: [
        if (_recent.isNotEmpty) ...[
          Row(
            children: [
              Text(
                'RECENT SEARCHES',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.1,
                  color: Colors.white.withValues(alpha: 0.48),
                ),
              ),
              const Spacer(),
              SpringTap(
                pressedScale: 0.94,
                onTap: _clearAllRecent,
                child: Text(
                  'Clear all',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final q in _recent.take(8))
                SpringTap(
                  pressedScale: 0.95,
                  onTap: () => _runSearch(q, null, true),
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(11, 7, 7, 7),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.075),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.history_rounded, size: 14, color: CadenzaColors.textSecondary),
                        const SizedBox(width: 6),
                        Text(q, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 12.5, color: Colors.white)),
                        const SizedBox(width: 6),
                        GestureDetector(
                          onTap: () => _removeRecent(q),
                          child: Icon(Icons.close_rounded, size: 14, color: Colors.white.withValues(alpha: 0.45)),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 22),
        ],

        const Text(
          'Moods & Moments',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CadenzaColors.text, letterSpacing: -0.3),
        ),
        const SizedBox(height: 10),
        ValueListenableBuilder<int>(
          valueListenable: _coverVersion,
          builder: (_, _, _) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 11,
                  crossAxisSpacing: 11,
                  mainAxisExtent: 92,
                ),
                itemCount: moods.length,
                itemBuilder: (_, i) {
                  final (label, seedQ, c1, c2) = moods[i];
                  return _buildDiscoverCard(
                    label: label,
                    tag: 'Mood',
                    c1: c1,
                    c2: c2,
                    coverUrl: _tasteCoverFor(label, lib),
                    onTap: () => _runSearch(seedQ, 'songs', true),
                  );
                },
              ),
              const SizedBox(height: 24),
              const Text(
                'Explore Genres',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CadenzaColors.text, letterSpacing: -0.3),
              ),
              const SizedBox(height: 10),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                padding: EdgeInsets.zero,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 2,
                  mainAxisSpacing: 11,
                  crossAxisSpacing: 11,
                  mainAxisExtent: 92,
                ),
                itemCount: genres.length,
                itemBuilder: (_, i) {
                  final (label, seedQ, c1, c2) = genres[i];
                  return _buildDiscoverCard(
                    label: label,
                    tag: 'Genre',
                    c1: c1,
                    c2: c2,
                    coverUrl: _tasteCoverFor(label, lib),
                    onTap: () => _runSearch(label, 'songs', true),
                  );
                },
              ),
            ],
          ),
        ),
      ],
    );
  }
}
