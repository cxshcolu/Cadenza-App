import 'dart:async';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/playback_prefs_provider.dart';
import '../providers/player_provider.dart';
import '../services/innertube_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_mark.dart';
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
  String? _filter;
  bool _loading = false;
  String? _error;
  List<BrowseItem> _results = const [];
  List<String> _recent = const [];
  List<String> _suggestions = const [];
  Timer? _suggestDebounce;
  Timer? _searchDebounce;

  static const _filters = <(String, String?)>[
    ('All', null),
    ('Songs', 'songs'),
    ('Videos', 'videos'),
    ('Albums', 'albums'),
    ('Artists', 'artists'),
    ('Playlists', 'playlists'),
  ];

  static const _moods = <(String, Color, Color)>[
    ('Chill', Color(0xFF6B85A6), Color(0xFF3E526E)),
    ('Commute', Color(0xFFB38B10), Color(0xFF664E06)),
    ('Energize', Color(0xFFBAAC48), Color(0xFF6B6326)),
    ('Feel good', Color(0xFF6BB574), Color(0xFF3A7342)),
    ('Focus', Color(0xFF8C8E94), Color(0xFF525459)),
    ('Gaming', Color(0xFF42454A), Color(0xFF202226)),
  ];

  static const _genres = <(String, Color)>[
    ('Pop', Color(0xFF4A1B3A)),
    ('Hip-Hop', Color(0xFF4A2B0E)),
    ('R&B', Color(0xFF2B1C4F)),
    ('K-Pop', Color(0xFF4D1A35)),
    ('J-Pop', Color(0xFF143452)),
    ('Classical', Color(0xFF222A3A)),
    ('Electronic', Color(0xFF0E3845)),
    ('Indie', Color(0xFF123B2B)),
    ('Rock', Color(0xFF471515)),
  ];

  @override
  void initState() {
    super.initState();
    _loadRecent();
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

  Future<void> _runSearch([String? overrideQuery, String? overrideFilter]) async {
    final q = (overrideQuery ?? _controller.text).trim();
    if (overrideQuery != null) _controller.text = q;
    if (overrideFilter != null) _filter = overrideFilter;
    if (q.isEmpty) {
      setState(() {
        _results = const [];
        _error = null;
      });
      return;
    }

    // Direct pasted YouTube / YouTube Music URL resolver (port of search.rs:parse_youtube_url)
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

    _saveRecent(q);
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final raw = await ref.read(innerTubeProvider).search(q, filter: _filter);
      if (!mounted) return;
      final hideExplicit = ref.read(playbackPrefsProvider).hideExplicit;
      final ranked = prioritizeExplicitBrowseItems(raw, hideExplicit: hideExplicit);
      setState(() {
        _results = ranked;
        _loading = false;
      });
    } catch (_) {
      if (!mounted) return;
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
    _controller.dispose();
    super.dispose();
  }

  void _onQueryChanged(String val) {
    setState(() {});
    _suggestDebounce?.cancel();
    _searchDebounce?.cancel();
    final q = val.trim();
    if (q.isEmpty) {
      setState(() {
        _suggestions = const [];
        _results = const [];
        _error = null;
      });
      return;
    }
    if (InnerTubeService.parseYouTubeUrl(q) != null) return;
    if (q.length >= 2) {
      _suggestDebounce = Timer(const Duration(milliseconds: 140), () async {
        final s = await ref.read(innerTubeProvider).fetchSearchSuggestions(q);
        if (mounted && _controller.text.trim() == q) {
          setState(() => _suggestions = s);
        }
      });
    }
    _searchDebounce = Timer(const Duration(milliseconds: 340), () {
      if (mounted && _controller.text.trim() == q) {
        _runSearch();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeSettingsProvider);
    final accent = theme.accent;
    final playingId = ref.watch(playerProvider).current?.id;
    final top = MediaQuery.of(context).padding.top;
    final query = _controller.text.trim();
    final showingResults = query.isNotEmpty && (_results.isNotEmpty || _loading || _error != null);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 16, CadenzaMetrics.gutter, 12),
          child: const Text(
            'Search',
            style: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, color: CadenzaColors.text, letterSpacing: -0.5),
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
          child: GlassSurface(
            borderRadius: 16,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
            child: Row(
              children: [
                const Icon(Icons.search_rounded, color: CadenzaColors.textSecondary, size: 20),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _controller,
                    style: const TextStyle(color: CadenzaColors.text, fontSize: 14.5),
                    textInputAction: TextInputAction.search,
                    decoration: const InputDecoration(
                      hintText: 'Songs, artists, albums, playlists, or a YouTube link',
                      hintStyle: TextStyle(color: CadenzaColors.textTertiary, fontSize: 13.5),
                      border: InputBorder.none,
                    ),
                    onSubmitted: (_) => _runSearch(),
                    onChanged: _onQueryChanged,
                  ),
                ),
                if (_controller.text.isNotEmpty)
                  IconButton(
                    onPressed: () {
                      _suggestDebounce?.cancel();
                      _searchDebounce?.cancel();
                      _controller.clear();
                      setState(() {
                        _filter = null;
                        _suggestions = const [];
                        _results = const [];
                        _error = null;
                      });
                    },
                    icon: const Icon(Icons.close_rounded, size: 18, color: CadenzaColors.textSecondary),
                    visualDensity: VisualDensity.compact,
                  ),
              ],
            ),
          ),
        ),

        if (showingResults) ...[
          if (_suggestions.isNotEmpty) ...[
            const SizedBox(height: 8),
            SizedBox(
              height: 30,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                itemCount: _suggestions.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, idx) => GestureDetector(
                  onTap: () {
                    setState(() => _suggestions = const []);
                    _runSearch(_suggestions[idx]);
                  },
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.search_rounded, size: 13, color: CadenzaColors.textSecondary),
                        const SizedBox(width: 5),
                        Text(_suggestions[idx], style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
          const SizedBox(height: 10),
          SizedBox(
            height: 36,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
              itemCount: _filters.length,
              separatorBuilder: (_, _) => const SizedBox(width: 8),
              itemBuilder: (_, i) {
                final (label, key) = _filters[i];
                final selected = _filter == key;
                return GestureDetector(
                  onTap: () {
                    setState(() => _filter = key);
                    _runSearch();
                  },
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 160),
                    padding: const EdgeInsets.symmetric(horizontal: 15),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: selected ? Colors.white : Colors.white.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(
                        color: selected ? Colors.white : Colors.white.withValues(alpha: 0.16),
                      ),
                    ),
                    child: Text(
                      label,
                      style: TextStyle(
                        color: selected ? Colors.black : Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 12.5,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ],

        const SizedBox(height: 10),

        Expanded(
          child: _loading
              ? Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2.5))
              : _error != null
                  ? Center(child: Text(_error!, style: const TextStyle(color: CadenzaColors.textSecondary)))
                  : showingResults
                      ? (_filter == null
                          ? _buildGroupedSummary(query, accent, playingId)
                          : _buildFlatResults(accent, playingId))
                      : _buildBrowseHome(),
        ),
      ],
    );
  }

  Widget _buildGroupedSummary(String query, Color accent, String? playingId) {
    final lib = ref.watch(libraryProvider);
    final qLower = query.toLowerCase();

    // Instant local library hits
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
      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 150),
      children: [
        if (topResult != null) ...[
          _buildTopResultCard(topResult, accent),
          const SizedBox(height: 18),
        ],

        if (libHits.isNotEmpty) ...[
          Row(
            children: const [
              Icon(Icons.library_music_rounded, size: 16, color: CadenzaColors.textSecondary),
              SizedBox(width: 7),
              Text(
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
      _ => 'Song',
    };

    return GestureDetector(
      onTap: () => _handleItemTap(item),
      child: GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(14),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(item.kind == 'artist' ? 36 : 12),
              child: SizedBox(
                width: 72,
                height: 72,
                child: item.thumbnail.isNotEmpty
                    ? CachedNetworkImage(imageUrl: item.thumbnail, fit: BoxFit.cover)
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
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w800,
                      color: Colors.white,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.14),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          kindLabel,
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                      ),
                      if (item.song?.explicit == true) ...[
                        const SizedBox(width: 5),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: const Text('E', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white)),
                        ),
                      ],
                      const SizedBox(width: 7),
                      Expanded(
                        child: Text(
                          item.song != null
                              ? '${item.song!.artist}${item.song!.formattedDuration.isNotEmpty ? ' · ${item.song!.formattedDuration}' : ''}'
                              : item.subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(13),
              ),
              child: const Icon(Icons.play_arrow_rounded, color: Colors.black, size: 26),
            ),
          ],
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
            style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CadenzaColors.text),
          ),
          const Spacer(),
          GestureDetector(
            onTap: onSeeAll,
            child: const Row(
              children: [
                Text(
                  'See all',
                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary),
                ),
                SizedBox(width: 2),
                Icon(Icons.chevron_right_rounded, size: 16, color: CadenzaColors.textSecondary),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFlatResults(Color accent, String? playingId) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 150),
      itemCount: _results.length,
      itemBuilder: (context, i) => _buildSongRow(_results[i], accent, playingId),
    );
  }

  Widget _buildSongRow(BrowseItem item, Color accent, String? playingId) {
    final active = item.song != null && item.song!.id == playingId;
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(item.kind == 'artist' ? 24 : 10),
        child: SizedBox(
          width: 48,
          height: 48,
          child: item.thumbnail.isNotEmpty
              ? CachedNetworkImage(imageUrl: item.thumbnail, fit: BoxFit.cover)
              : Container(
                  color: CadenzaColors.surfaceElevated,
                  alignment: Alignment.center,
                  child: CadenzaMark(size: 20, arcColor: accent),
                ),
        ),
      ),
      title: Text(
        item.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          fontSize: 14.5,
          color: active ? accent : CadenzaColors.text,
        ),
      ),
      subtitle: Row(
        children: [
          if (item.song?.explicit == true) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4.5, vertical: 1),
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.16),
                borderRadius: BorderRadius.circular(4),
              ),
              child: const Text('E', style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w800, color: Colors.white)),
            ),
          ],
          Expanded(
            child: Text(
              item.song != null ? item.song!.artist : item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 12.5),
            ),
          ),
        ],
      ),
      trailing: item.song != null
          ? Text(
              item.song!.formattedDuration,
              style: const TextStyle(color: CadenzaColors.textTertiary, fontSize: 12),
            )
          : const Icon(Icons.chevron_right_rounded, color: CadenzaColors.textTertiary),
      onTap: () => _handleItemTap(item),
    );
  }

  void _handleItemTap(BrowseItem item) {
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

  Widget _buildBrowseHome() {
    return ListView(
      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 150),
      children: [
        if (_recent.isNotEmpty) ...[
          const Text(
            'RECENT SEARCHES',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, letterSpacing: 0.9, color: CadenzaColors.textSecondary),
          ),
          const SizedBox(height: 8),
          for (final q in _recent.take(6))
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  shape: BoxShape.circle,
                ),
                child: const Icon(Icons.schedule_rounded, size: 17, color: CadenzaColors.textSecondary),
              ),
              title: Text(q, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14.5)),
              trailing: IconButton(
                onPressed: () => _removeRecent(q),
                icon: const Icon(Icons.close_rounded, size: 17, color: CadenzaColors.textTertiary),
              ),
              onTap: () => _runSearch(q),
            ),
          const SizedBox(height: 16),
        ],

        const Text(
          'Moods & moments',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CadenzaColors.text),
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            mainAxisExtent: 74,
          ),
          itemCount: _moods.length,
          itemBuilder: (_, i) {
            final (label, c1, c2) = _moods[i];
            return GestureDetector(
              onTap: () => _runSearch(label, 'songs'),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: DecoratedBox(
                  decoration: BoxDecoration(gradient: LinearGradient(colors: [c1, c2])),
                  child: Stack(
                    children: [
                      Positioned(
                        right: -18,
                        bottom: -18,
                        child: Container(
                          width: 68,
                          height: 68,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white.withValues(alpha: 0.16), width: 1.4),
                          ),
                        ),
                      ),
                      Positioned(
                        right: -4,
                        bottom: -4,
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white.withValues(alpha: 0.14), width: 1.2),
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.all(14),
                        child: Text(
                          label,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
        const SizedBox(height: 22),

        const Text(
          'Genres',
          style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: CadenzaColors.text),
        ),
        const SizedBox(height: 10),
        GridView.builder(
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: 3,
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            mainAxisExtent: 54,
          ),
          itemCount: _genres.length,
          itemBuilder: (_, i) {
            final (label, color) = _genres[i];
            return GestureDetector(
              onTap: () => _runSearch(label, 'songs'),
              child: Container(
                decoration: BoxDecoration(
                  color: color,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}
