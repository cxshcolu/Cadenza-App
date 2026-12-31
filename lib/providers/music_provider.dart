import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import '../services/innertube_service.dart';
import '../services/track_quality_filter.dart';
import 'library_provider.dart';
import 'playback_prefs_provider.dart';
import 'player_provider.dart';
import 'prefs_provider.dart';

final innerTubeProvider = Provider<InnerTubeService>((ref) => InnerTubeService());

const _kSeasonalTerms = [
  'christmas',
  'xmas',
  'holiday',
  'santa',
  'jingle',
  'mistletoe',
  'silent night',
  'merry ',
  'noel',
  'carol',
];

const _kGenreCanonicalArtists = <String, List<String>>{
  'hip-hop': ['Lil Tecca', 'Drake', 'Travis Scott', 'Future', 'Kendrick Lamar'],
  'rap': ['Drake', 'Lil Tecca', 'Future', 'Post Malone', '21 Savage'],
  'r&b': ['The Weeknd', 'SZA', 'Frank Ocean', 'Brent Faiyaz', 'Bryson Tiller'],
  'pop': ['Bruno Mars', 'Billie Eilish', 'Sabrina Carpenter', 'Dua Lipa', 'Ariana Grande'],
  'indie': ['Arctic Monkeys', 'Tame Impala', 'Clairo', 'Cigarettes After Sex'],
  'rock': ['Arctic Monkeys', 'Linkin Park', 'Deftones', 'Nirvana'],
  'metal': ['Deftones', 'Linkin Park', 'Metallica', 'Bring Me The Horizon'],
  'electronic': ['Daft Punk', 'Fred again..', 'Calvin Harris', 'Disclosure'],
  'classical': ['Ludovico Einaudi', 'Max Richter', 'Hans Zimmer', 'Joe Hisaishi'],
  'k-pop': ['NewJeans', 'LE SSERAFIM', 'aespa', 'Jungkook'],
  'j-pop': ['YOASOBI', 'Kenshi Yonezu', 'Ado', 'Fujii Kaze'],
  'jazz': ['Laufey', 'Robert Glasper', 'Bill Evans', 'Chet Baker'],
  'lo-fi': ['Nujabes', 'J Dilla', 'Joji', 'keshi'],
};

bool _isSeasonalSpam(String text) {
  final lower = text.toLowerCase();
  return _kSeasonalTerms.any(lower.contains);
}

bool _isLegitStudioSong(
  BrowseItem item, {
  required bool allowHoliday,
  required bool allowRegional,
  required bool hideExplicit,
}) {
  if (item.kind != 'song' || item.song == null) return false;
  return TrackQualityFilter.isLegitStudioSong(
    item.song!,
    subtitle: item.subtitle,
    allowLong: false,
    allowRegionalScripts: allowRegional,
    allowHoliday: allowHoliday,
    hideExplicit: hideExplicit,
  );
}

bool _isCleanEditTitle(String title) {
  final l = title.toLowerCase();
  return l.contains('(clean)') ||
      l.contains('[clean]') ||
      l.contains('clean version') ||
      l.contains('radio edit') ||
      l.contains('(edited)');
}

String _dedupeSongKey(SongItem s) {
  final t = s.title
      .toLowerCase()
      .replaceAll(RegExp(r'\s*[\(\[](?:clean|explicit|radio edit|edited)[^\)\]]*[\)\]]'), '')
      .replaceAll(RegExp(r'[^a-z0-9]'), '');
  final a = s.artist.toLowerCase().split(RegExp(r'[,&]')).first.replaceAll(RegExp(r'[^a-z0-9]'), '');
  return '$t|$a';
}

List<BrowseItem> prioritizeExplicitBrowseItems(
  List<BrowseItem> items, {
  required bool hideExplicit,
}) {
  if (hideExplicit) {
    return items.where((it) => it.song == null || !it.song!.explicit).toList();
  }
  // Map each normalized (title|artist) key to the best explicit BrowseItem if one exists
  final explicitByKey = <String, BrowseItem>{};
  for (final it in items) {
    final s = it.song;
    if (s != null && s.explicit) {
      explicitByKey.putIfAbsent(_dedupeSongKey(s), () => it);
    }
  }
  // Swap any clean/censored item in-place with its explicit twin so Explicit always pops up FIRST!
  final out = <BrowseItem>[];
  final emittedIds = <String>{};
  for (final it in items) {
    final s = it.song;
    if (s != null && (!s.explicit || _isCleanEditTitle(s.title))) {
      final twin = explicitByKey[_dedupeSongKey(s)];
      if (twin != null && emittedIds.add(twin.id)) {
        out.add(twin);
        continue;
      }
    }
    if (emittedIds.add(it.id)) {
      out.add(it);
    }
  }
  return out;
}

const _kHomeFeedCacheKey = 'cadenza_home_feed_cache_v1';

class HomeFeedNotifier extends Notifier<AsyncValue<List<HomeSection>>> {
  bool _fetching = false;
  bool _pendingRefresh = false;

  @override
  AsyncValue<List<HomeSection>> build() {
    // Watch onboarding/taste/explicit changes for a fresh sync
    ref.watch(
      appPrefsProvider.select(
        (p) => '${p.loaded}|${p.tasteGenres.join(',')}|${p.tasteArtists.join(',')}',
      ),
    );
    ref.watch(playbackPrefsProvider);
    // Silently refresh Home in the background whenever followedArtists changes
    ref.listen<String>(
      appPrefsProvider.select((p) => p.followedArtists.join('|')),
      (prev, next) {
        if (prev != null && prev != next) {
          unawaited(refresh());
        }
      },
    );
    unawaited(_hydrateAndRefresh());
    return const AsyncValue.loading();
  }

  Future<void> _hydrateAndRefresh() async {
    // 1. Instant disk cache hydration (<10ms) — eliminates splash/reopen loading!
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_kHomeFeedCacheKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = _decodeSections(raw);
        if (decoded.isNotEmpty) {
          state = AsyncValue.data(decoded);
        }
      }
    } catch (_) {}

    // 2. Silent live refresh in the background
    await refresh();
  }

  Future<void> refresh() async {
    if (_fetching) {
      _pendingRefresh = true;
      return;
    }
    _fetching = true;
    try {
      final fresh = await _fetchLiveHomeSections();
      if (fresh.isNotEmpty) {
        state = AsyncValue.data(fresh);
        unawaited(_persistSections(fresh));
      } else if (!state.hasValue) {
        state = const AsyncValue.data([]);
      }
    } catch (e, st) {
      if (!state.hasValue) {
        state = AsyncValue.error(e, st);
      }
    } finally {
      _fetching = false;
      if (_pendingRefresh) {
        _pendingRefresh = false;
        unawaited(refresh());
      }
    }
  }

  Future<void> _persistSections(List<HomeSection> sections) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final payload = sections
          .take(10)
          .map((sec) => {
                't': sec.title,
                'i': sec.items
                    .take(14)
                    .map((it) => {
                          'id': it.id,
                          't': it.title,
                          's': it.subtitle,
                          'th': it.thumbnail,
                          'k': it.kind,
                          if (it.song != null)
                            'song': {
                              'id': it.song!.id,
                              't': it.song!.title,
                              'a': it.song!.artist,
                              'th': it.song!.thumbnail,
                              'd': it.song!.durationSecs,
                              'e': it.song!.explicit,
                            },
                        })
                    .toList(),
              })
          .toList();
      await prefs.setString(_kHomeFeedCacheKey, jsonEncode(payload));
    } catch (_) {}
  }

  List<HomeSection> _decodeSections(String raw) {
    final list = jsonDecode(raw);
    if (list is! List) return const [];
    final out = <HomeSection>[];
    for (final s in list) {
      if (s is! Map) continue;
      final title = (s['t'] ?? '').toString();
      final rawItems = s['i'];
      if (title.isEmpty || rawItems is! List) continue;
      final items = <BrowseItem>[];
      for (final it in rawItems) {
        if (it is! Map) continue;
        final sm = it['song'];
        SongItem? song;
        if (sm is Map) {
          song = SongItem(
            id: (sm['id'] ?? '').toString(),
            title: (sm['t'] ?? '').toString(),
            artist: (sm['a'] ?? '').toString(),
            thumbnail: (sm['th'] ?? '').toString(),
            durationSecs: sm['d'] is int ? sm['d'] as int : null,
            explicit: sm['e'] == true,
          );
        }
        items.add(BrowseItem(
          id: (it['id'] ?? '').toString(),
          title: (it['t'] ?? '').toString(),
          subtitle: (it['s'] ?? '').toString(),
          thumbnail: (it['th'] ?? '').toString(),
          kind: (it['k'] ?? 'song').toString(),
          song: song,
        ));
      }
      if (items.isNotEmpty) out.add(HomeSection(title: title, items: items));
    }
    return out;
  }

  Future<List<HomeSection>> _fetchLiveHomeSections() async {
  final yt = ref.read(innerTubeProvider);
  final prefs = ref.read(appPrefsProvider);
  final pbPrefs = ref.read(playbackPrefsProvider);
  final lib = ref.read(libraryProvider);

  final sections = <HomeSection>[];
  final usedIds = <String>{};

  final allowHoliday = lib.likedSongs.any((s) => _isSeasonalSpam(s.title)) ||
      lib.recent.any((s) => _isSeasonalSpam(s.title));
  final allowRegional = [...lib.likedSongs, ...lib.recent].any(
        (s) =>
            TrackQualityFilter.hasRegionalNonLatinScript(s.title) ||
            TrackQualityFilter.hasRegionalNonLatinScript(s.artist),
      );

  final suppressed = await TrackQualityFilter.suppressedArtists();

  List<BrowseItem> pickStudioSongs(List<BrowseItem> raw, {int limit = 12, int maxPerArtist = 2}) {
    final ordered = prioritizeExplicitBrowseItems(raw, hideExplicit: pbPrefs.hideExplicit);
    final out = <BrowseItem>[];
    final artistCounts = <String, int>{};
    final seenKeys = <String>{};
    for (final it in ordered) {
      if (it.id.isEmpty || usedIds.contains(it.id)) continue;
      if (!_isLegitStudioSong(
        it,
        allowHoliday: allowHoliday,
        allowRegional: allowRegional,
        hideExplicit: pbPrefs.hideExplicit,
      )) {
        continue;
      }
      final lead = it.song!.artist.split(RegExp(r'[,&]')).first.trim().toLowerCase();
      if (suppressed.contains(lead)) continue;
      final key = TrackQualityFilter.dedupeKey(it.song!);
      if (!seenKeys.add(key)) continue;
      if (maxPerArtist > 0 && lead.isNotEmpty) {
        final c = artistCounts[lead] ?? 0;
        if (c >= maxPerArtist) continue;
        artistCounts[lead] = c + 1;
      }
      usedIds.add(it.id);
      out.add(it);
      if (out.length >= limit) break;
    }
    return out;
  }

  // 1. Song seeds from Liked + Recent history (up to 3 unique lead artists for deeper recommendations)
  final seedSongs = <SongItem>[];
  final seenSeedArtists = <String>{};
  for (final s in [...lib.likedSongs, ...lib.recent]) {
    if (s.id.isEmpty) continue;
    final artistKey = s.artist.toLowerCase().trim();
    if (artistKey.isNotEmpty && !seenSeedArtists.add(artistKey)) continue;
    seedSongs.add(s);
    if (seedSongs.length >= 3) break;
  }

  // 2. Favorite artist seeds: Followed artists (#1 highest priority) + Onboarding + top played artists
  final followedKeys = prefs.followedArtists
      .map((a) => a.trim().toLowerCase())
      .where((a) => a.isNotEmpty)
      .toSet();
  final artistSeeds = <String>[];
  final seenArtists = <String>{};
  void addArtistSeed(String raw) {
    final trimmed = raw.trim();
    final key = trimmed.toLowerCase();
    if (key.isNotEmpty && seenArtists.add(key)) {
      artistSeeds.add(trimmed);
    }
  }

  for (final a in prefs.followedArtists) {
    addArtistSeed(a);
  }
  for (final a in prefs.tasteArtists) {
    addArtistSeed(a);
  }
  for (final s in [...lib.recent, ...lib.likedSongs]) {
    final lead = s.artist.split(',').first.split('&').first.trim();
    addArtistSeed(lead);
    if (artistSeeds.length >= 6) break;
  }

  // 3. Genre seeds -> canonical studio artists (interleaving 3 artists per genre for rich variety!)
  final genreSeeds = prefs.tasteGenres.isNotEmpty
      ? prefs.tasteGenres.take(4).toList()
      : const ['Hip-Hop', 'R&B', 'Pop', 'Indie'];

  // Use 6-hour disk cache for Trending Mainstream Now so repeat Home opens are instant!
  final cachedMainstream = await TrackQualityFilter.loadCachedMainstreamSongs();
  final liveHomeFuture = yt.fetchHome().catchError((_) => <HomeSection>[]);
  final appleChartsFuture = cachedMainstream != null
      ? Future.value(const <({String title, String artist, String artwork})>[])
      : TrackQualityFilter.fetchAppleMusicTopSongs();

  final relatedFutures = seedSongs.map((s) async {
    final items = await yt.fetchRelated(s.id).catchError((_) => <BrowseItem>[]);
    return MapEntry('Because you like ${s.title}', items);
  }).toList();

  final artistFutures = artistSeeds.take(4).map((artist) async {
    final items = await yt.search(artist, filter: 'songs').catchError((_) => <BrowseItem>[]);
    final isFollowed = followedKeys.contains(artist.toLowerCase());
    final title = isFollowed ? 'Because you follow $artist' : 'Because you like $artist';
    return MapEntry(title, items);
  }).toList();

  final genreFutures = genreSeeds.map((genre) async {
    final canonical = _kGenreCanonicalArtists[genre.toLowerCase()] ??
        const ['The Weeknd', 'Drake', 'Lil Tecca'];
    final perArtist = await Future.wait(
      canonical.take(3).map((a) => yt.search(a, filter: 'songs').catchError((_) => <BrowseItem>[])),
    );
    final interleaved = <BrowseItem>[];
    final maxLen = perArtist.fold<int>(0, (m, l) => l.length > m ? l.length : m);
    for (var i = 0; i < maxLen; i++) {
      for (final list in perArtist) {
        if (i < list.length) interleaved.add(list[i]);
      }
    }
    return MapEntry('Because you listen to $genre', interleaved);
  }).toList();

  final liveHome = await liveHomeFuture;
  final appleCharts = await appleChartsFuture;
  final relatedResults = await Future.wait(relatedFutures);
  final artistResults = await Future.wait(artistFutures);
  final genreResults = await Future.wait(genreFutures);

  // Resolve top 10 real-time mainstream Apple Music chart songs (or use 6-hour disk cache)
  final mainstreamItems = <BrowseItem>[...?cachedMainstream];
  if (mainstreamItems.isEmpty && appleCharts.isNotEmpty) {
    final resolved = await Future.wait(
      appleCharts.take(10).map((c) async {
        try {
          final hits = await yt.search('${c.artist} ${c.title}', filter: 'songs');
          final ranked = TrackQualityFilter.rankAndFilterSearch(
            hits,
            '${c.artist} ${c.title}',
            hideExplicit: pbPrefs.hideExplicit,
          );
          return ranked.where((b) => b.kind == 'song' && b.song != null).firstOrNull;
        } catch (_) {
          return null;
        }
      }),
    );
    for (final item in resolved) {
      if (item != null) mainstreamItems.add(item);
    }
    if (mainstreamItems.length >= 4) {
      await TrackQualityFilter.saveCachedMainstreamSongs(mainstreamItems);
    }
  }

  // Quick Picks: fresh legit studio songs blended from followed/artist seeds + related seeds + mainstream charts + filtered live Home
  final quickPickPool = <BrowseItem>[
    ...artistResults.take(2).expand((e) => e.value.take(4)),
    ...relatedResults.expand((e) => e.value.take(6)),
    ...mainstreamItems.take(6),
    ...liveHome
        .where((s) =>
            (allowHoliday || !_isSeasonalSpam(s.title)) &&
            (allowRegional || !TrackQualityFilter.hasRegionalNonLatinScript(s.title)))
        .expand((s) => s.items),
  ];
  final quickPicks = pickStudioSongs(quickPickPool, limit: 16);
  if (quickPicks.length >= 4) {
    sections.add(HomeSection(title: 'Quick picks', items: quickPicks));
  }

  // Trending Mainstream Now (Apple Music US Top Songs -> zero 30-min YouTube mixes or regional cold-start spam!)
  final chartPicks = pickStudioSongs(mainstreamItems, limit: 12);
  if (chartPicks.length >= 4) {
    sections.add(HomeSection(title: 'Trending Mainstream Now', items: chartPicks));
  }

  for (final entry in relatedResults) {
    final items = pickStudioSongs(entry.value, limit: 16);
    if (items.isNotEmpty) sections.add(HomeSection(title: entry.key, items: items));
  }
  for (final entry in artistResults) {
    final items = pickStudioSongs(entry.value, limit: 16, maxPerArtist: 0);
    if (items.isNotEmpty) sections.add(HomeSection(title: entry.key, items: items));
  }
  for (final entry in genreResults) {
    final items = pickStudioSongs(entry.value, limit: 16);
    if (items.isNotEmpty) sections.add(HomeSection(title: entry.key, items: items));
  }

  // Append up to 2 curated live Home shelves (New Releases / Trending Studio Cuts)
  var addedLive = 0;
  for (final sec in liveHome) {
    if (addedLive >= 2) break;
    if (!allowHoliday && _isSeasonalSpam(sec.title)) continue;
    if (!allowRegional && TrackQualityFilter.hasRegionalNonLatinScript(sec.title)) continue;
    final items = pickStudioSongs(sec.items, limit: 14);
    if (items.length >= 4) {
      sections.add(HomeSection(title: sec.title, items: items));
      addedLive++;
    }
  }

  return sections;
  }
}

final homeFeedProvider =
    NotifierProvider<HomeFeedNotifier, AsyncValue<List<HomeSection>>>(
  HomeFeedNotifier.new,
);

final collectionProvider = FutureProvider.family<CollectionData, String>((ref, browseId) async {
  return ref.read(innerTubeProvider).fetchCollection(browseId);
});

Future<void> playSongWithRadio(WidgetRef ref, SongItem song) async {
  final ctrl = ref.read(playerProvider.notifier);
  final pbPrefs = ref.read(playbackPrefsProvider);
  await ctrl.playList([song], 0);
  if (!pbPrefs.autoplayRadio) return;
  try {
    final suppressed = await TrackQualityFilter.suppressedArtists();
    final radio = await ref.read(innerTubeProvider).fetchRadio(song.id);
    final seenKeys = <String>{TrackQualityFilter.dedupeKey(song)};
    var lastArtist = song.artist.split(RegExp(r'[,&]')).first.trim().toLowerCase();
    var added = 0;
    for (final next in radio) {
      if (next.id == song.id) continue;
      if (!TrackQualityFilter.isLegitStudioSong(
        next,
        allowLong: false,
        allowRegionalScripts: true,
        allowHoliday: true,
        hideExplicit: pbPrefs.hideExplicit,
      )) {
        continue;
      }
      final lead = next.artist.split(RegExp(r'[,&]')).first.trim().toLowerCase();
      if (suppressed.contains(lead)) continue;
      final key = TrackQualityFilter.dedupeKey(next);
      if (!seenKeys.add(key)) continue;
      if (lead.isNotEmpty && lead == lastArtist && added > 0) continue;
      lastArtist = lead;
      cadenzaAudioHandler.addToQueue(next);
      if (++added >= 25) break;
    }
  } catch (_) {}
}
