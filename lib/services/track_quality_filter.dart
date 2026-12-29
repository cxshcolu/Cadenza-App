import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import 'innertube_service.dart';

/// Shared Studio Quality Gate & Mainstream Scoring Engine for Cadenza Mobile.
/// Eliminates 30-min compilations, 1-hour loops, bootleg slowed/reverb/nightcore uploads,
/// and cold-start global viral spam across Home, Search, and Autoplay/Radio.
class TrackQualityFilter {
  static const int maxStudioDurationSecs = 600; // 10 minutes
  static const int minStudioDurationSecs = 45;

  static const _compilationSpamTerms = [
    'playlist',
    'compilation',
    'nonstop',
    'non-stop',
    '1 hour',
    '2 hour',
    '3 hour',
    '10 hour',
    'best of ',
    'top 50',
    'top 100',
    'top 40',
    'top 20',
    'songs of 20',
    'hits 202',
    'hits of 20',
    'megamix',
    'mega mix',
    'full album',
    'music mix',
    'mix 202',
    'dj mix',
    'mashup',
    'slowed',
    'sped up',
    'speed up',
    '8d audio',
    'nightcore',
    'karaoke',
    'instrumental',
    'lofi beats',
    'lo-fi beats',
    'study music',
    'sleep music',
    '30 songs',
    '50 songs',
    '20 songs',
    'medley',
    'jukebox',
    'audio jukebox',
    'lyric video',
    'lyrics video',
    'reaction',
    'parody',
    'tribute',
    'podcast',
    'episode',
  ];

  static const _seasonalTerms = [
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

  static const _longIntentWords = [
    'hour',
    'mix',
    'megamix',
    'compilation',
    'full album',
    'concert',
    'live',
    'set',
    'jukebox',
    'playlist',
    'nonstop',
    'medley',
    'podcast',
  ];

  static const _variantPenaltyWords = [
    'slowed',
    'reverb',
    'sped',
    'nightcore',
    'karaoke',
    'instrumental',
    '8d',
    'mashup',
    'reaction',
    'lyrics',
    'lyric',
    'parody',
    'tribute',
    'cover',
    'loop',
    'hour',
    'live',
    'concert',
    'tour',
    'tiktok',
    'amv',
    'mmv',
  ];

  static bool queryAllowsLongOrMix(String query) {
    final l = query.toLowerCase();
    return _longIntentWords.any(l.contains);
  }

  static bool isSeasonalText(String text) {
    final l = text.toLowerCase();
    return _seasonalTerms.any(l.contains);
  }

  static bool isCompilationOrBootleg(String title) {
    final l = title.toLowerCase();
    return _compilationSpamTerms.any(l.contains);
  }

  static bool isCleanEditTitle(String title) {
    final l = title.toLowerCase();
    return l.contains('(clean)') ||
        l.contains('[clean]') ||
        l.contains('clean version') ||
        l.contains('radio edit') ||
        l.contains('(edited)') ||
        l.contains('[edited]');
  }

  /// Detects South Asian (Hindi/Punjabi/Tamil/etc.) and Arabic scripts that YouTube's
  /// anonymous global Trending feed pushes on fresh installs with zero listen history.
  static bool hasRegionalNonLatinScript(String text) {
    for (final u in text.runes) {
      if ((u >= 0x0600 && u <= 0x06FF) ||
          (u >= 0x0750 && u <= 0x077F) ||
          (u >= 0x0900 && u <= 0x0D7F)) {
        return true;
      }
    }
    return false;
  }

  /// Parses YouTube Music popularity counts from subtitles (e.g. "1.2B plays", "45M views", "820K monthly audience").
  static int parsePopularity(String subtitle) {
    final lower = subtitle.toLowerCase();
    for (final part in lower.split(RegExp(r'\s*[•·]\s*'))) {
      final isMetric = part.contains('play') ||
          part.contains('view') ||
          part.contains('audience') ||
          part.contains('listener') ||
          part.contains('subscriber');
      if (!isMetric) continue;
      final m = RegExp(r'([\d.,]+)\s*([bmk])?').firstMatch(part);
      if (m == null) continue;
      final raw = double.tryParse((m.group(1) ?? '').replaceAll(',', ''));
      if (raw == null || raw <= 0) continue;
      final mult = switch (m.group(2)) {
        'b' => 1e9,
        'm' => 1e6,
        'k' => 1e3,
        _ => 1.0,
      };
      return (raw * mult).round();
    }
    return 0;
  }

  static String dedupeKey(SongItem s) {
    final t = s.title
        .toLowerCase()
        .replaceAll(
          RegExp(r'\s*[\(\[](?:clean|explicit|radio edit|edited|official|audio|remaster(?:ed)?)[^\)\]]*[\)\]]'),
          '',
        )
        .replaceAll(RegExp(r'[^a-z0-9\u00c0-\u024f\u3040-\u30ff\u4e00-\u9fff\uac00-\ud7af]'), '');
    final a = s.artist
        .toLowerCase()
        .split(RegExp(r'[,&]'))
        .first
        .replaceAll(RegExp(r'[^a-z0-9\u00c0-\u024f\u3040-\u30ff\u4e00-\u9fff\uac00-\ud7af]'), '');
    return '$t|$a';
  }

  static bool isLegitStudioSong(
    SongItem s, {
    String subtitle = '',
    bool allowLong = false,
    bool allowRegionalScripts = false,
    bool allowHoliday = false,
    bool hideExplicit = false,
  }) {
    if (s.id.isEmpty || s.title.trim().isEmpty) return false;
    if (hideExplicit && s.explicit) return false;

    final dur = s.durationSecs;
    if (dur != null) {
      if (dur < minStudioDurationSecs) return false;
      if (!allowLong && dur > maxStudioDurationSecs) return false;
    }

    if (!allowLong && isCompilationOrBootleg(s.title)) return false;
    if (!allowHoliday && (isSeasonalText(s.title) || isSeasonalText(subtitle))) {
      return false;
    }
    if (!allowRegionalScripts &&
        (hasRegionalNonLatinScript(s.title) || hasRegionalNonLatinScript(s.artist))) {
      return false;
    }
    final subLower = subtitle.toLowerCase();
    if (subLower.startsWith('video •') ||
        subLower.startsWith('episode •') ||
        subLower.startsWith('podcast •')) {
      return false;
    }
    return true;
  }

  /// Mainstream-first search reranker: ranks official studio songs/artists first,
  /// boosts high-play mainstream hits, crushes 10+ min compilations/bootlegs unless queried,
  /// and deduplicates duplicate uploads (preferring Explicit studio original).
  static List<BrowseItem> rankAndFilterSearch(
    List<BrowseItem> raw,
    String query, {
    required bool hideExplicit,
  }) {
    final qLower = query.trim().toLowerCase();
    if (qLower.isEmpty) return raw;
    final allowLong = queryAllowsLongOrMix(qLower);
    final qTokens = qLower
        .split(RegExp(r'[^a-z0-9\u00c0-\u024f\u3040-\u30ff\u4e00-\u9fff\uac00-\ud7af]+'))
        .where((w) => w.isNotEmpty)
        .toList();

    final scored = <(int, int, BrowseItem)>[];
    for (var i = 0; i < raw.length; i++) {
      final item = raw[i];
      if (item.id.isEmpty) continue;
      if (item.song != null && hideExplicit && item.song!.explicit) continue;

      final s = item.song;
      if (s != null && !allowLong) {
        final dur = s.durationSecs;
        if (dur != null && (dur > maxStudioDurationSecs || dur < 30)) continue;
      }

      var score = 0;
      final tLower = item.title.toLowerCase();
      final subLower = item.subtitle.toLowerCase();
      final pop = parsePopularity(item.subtitle);

      // 1. Exact & prefix match
      if (tLower == qLower) {
        score += 120;
      } else if (tLower.startsWith(qLower)) {
        score += 75;
      } else if (tLower.contains(qLower)) {
        score += 45;
      }

      // Token coverage across title + artist
      var matchedTokens = 0;
      for (final tok in qTokens) {
        if (tLower.contains(tok) || subLower.contains(tok)) matchedTokens++;
      }
      if (qTokens.isNotEmpty) {
        score += ((matchedTokens / qTokens.length) * 55).round();
      }

      // 2. Mainstream popularity log-boost
      if (pop > 0) {
        score += (math.log(pop) / math.ln10 * 10.0).round();
      }

      // 3. Kind & official studio signals
      if (item.kind == 'song' && s != null) {
        score += 24;
        if (s.album != null && s.album!.isNotEmpty) score += 18;
        if (item.thumbnail.contains('lh3.googleusercontent.com') ||
            item.thumbnail.contains('w544-h544')) {
          score += 14;
        }
        if (!hideExplicit) {
          if (s.explicit) score += 14;
          if (isCleanEditTitle(s.title)) score -= 22;
        }
        if (!allowLong && isCompilationOrBootleg(s.title)) {
          score -= 110;
        }
        for (final vw in _variantPenaltyWords) {
          if (tLower.contains(vw) && !qLower.contains(vw)) {
            score -= 32;
          }
        }
        if (subLower.startsWith('video •') && !qLower.contains('video') && !qLower.contains('mv')) {
          score -= 45;
        }
      } else if (item.kind == 'artist') {
        score += 30;
      } else if (item.kind == 'album') {
        score += 18;
      }

      // Slight preservation of original YouTube order for ties
      score -= (i ~/ 4);
      scored.add((score, i, item));
    }

    scored.sort((a, b) {
      final c = b.$1.compareTo(a.$1);
      return c != 0 ? c : a.$2.compareTo(b.$2);
    });

    // Deduplicate songs by canonical (title|leadArtist), keeping highest-scored official version
    final out = <BrowseItem>[];
    final seenIds = <String>{};
    final seenSongKeys = <String>{};
    for (final entry in scored) {
      final it = entry.$3;
      if (!seenIds.add(it.id)) continue;
      if (it.kind == 'song' && it.song != null) {
        final key = dedupeKey(it.song!);
        if (!seenSongKeys.add(key)) continue;
      }
      out.add(it);
    }
    return out;
  }

  // Cached real-time mainstream US Top Songs from Apple Music's free public RSS JSON feed
  static List<({String title, String artist, String artwork})>? _appleChartsCache;
  static DateTime _appleChartsAt = DateTime.fromMillisecondsSinceEpoch(0);

  static Future<List<({String title, String artist, String artwork})>> fetchAppleMusicTopSongs() async {
    if (_appleChartsCache != null &&
        DateTime.now().difference(_appleChartsAt) < const Duration(minutes: 30)) {
      return _appleChartsCache!;
    }
    try {
      final resp = await http
          .get(Uri.parse('https://rss.marketingtools.apple.com/api/v2/us/music/most-played/25/songs.json'))
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return _appleChartsCache ?? const [];
      final decoded = jsonDecode(resp.body);
      final feed = decoded is Map ? decoded['feed'] : null;
      final results = feed is Map ? feed['results'] : null;
      if (results is! List) return _appleChartsCache ?? const [];
      final out = <({String title, String artist, String artwork})>[];
      for (final r in results.whereType<Map>()) {
        final t = (r['name'] ?? '').toString().trim();
        final a = (r['artistName'] ?? '').toString().trim();
        final art = (r['artworkUrl100'] ?? '').toString().replaceAll('100x100bb', '544x544bb');
        if (t.isNotEmpty && a.isNotEmpty) {
          out.add((title: t, artist: a, artwork: art));
        }
      }
      if (out.isNotEmpty) {
        _appleChartsCache = out;
        _appleChartsAt = DateTime.now();
      }
      return out;
    } catch (_) {
      return _appleChartsCache ?? const [];
    }
  }

  static const _kMainstreamDiskKey = 'cadenza_mainstream_charts_v1';
  static const _kEarlySkipsKey = 'cadenza_early_skips_v1';
  static Map<String, List<int>>? _earlySkipsCache;

  /// Loads disk-cached resolved mainstream chart tracks if fresher than 6 hours (instant Home startup).
  static Future<List<BrowseItem>?> loadCachedMainstreamSongs() async {
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_kMainstreamDiskKey);
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      final ts = (decoded['ts'] as num?)?.toInt() ?? 0;
      if (DateTime.now().millisecondsSinceEpoch - ts > 6 * 3600 * 1000) return null;
      final list = decoded['songs'];
      if (list is! List || list.length < 4) return null;
      final out = <BrowseItem>[];
      for (final m in list.whereType<Map<String, dynamic>>()) {
        final s = SongItem.fromJson(m);
        if (s.id.isNotEmpty) {
          out.add(BrowseItem(
            id: s.id,
            title: s.title,
            subtitle: s.artist,
            thumbnail: s.thumbnail,
            kind: 'song',
            song: s,
          ));
        }
      }
      return out.length >= 4 ? out : null;
    } catch (_) {
      return null;
    }
  }

  /// Persists resolved mainstream chart songs for 6 hours.
  static Future<void> saveCachedMainstreamSongs(List<BrowseItem> items) async {
    final songs = items.where((b) => b.song != null).map((b) => b.song!.toJson()).toList();
    if (songs.length < 4) return;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(
        _kMainstreamDiskKey,
        jsonEncode({'ts': DateTime.now().millisecondsSinceEpoch, 'songs': songs}),
      );
    } catch (_) {}
  }

  static Future<Map<String, List<int>>> _loadEarlySkips() async {
    if (_earlySkipsCache != null) return _earlySkipsCache!;
    final map = <String, List<int>>{};
    try {
      final p = await SharedPreferences.getInstance();
      final raw = p.getString(_kEarlySkipsKey);
      if (raw != null && raw.isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final cutoff = DateTime.now().millisecondsSinceEpoch - 14 * 86400 * 1000;
          decoded.forEach((k, v) {
            if (v is List) {
              final recent = v.whereType<num>().map((e) => e.toInt()).where((t) => t >= cutoff).toList();
              if (recent.isNotEmpty) map[k.toString()] = recent;
            }
          });
        }
      }
    } catch (_) {}
    _earlySkipsCache = map;
    return map;
  }

  /// Records an early skip (< 30s and < 30% played) for Mobile skip-aware suppression (matches Desktop TD-SA-DR).
  static Future<void> recordEarlySkip(String artist) async {
    final lead = artist.split(RegExp(r'[,&]')).first.trim().toLowerCase();
    if (lead.isEmpty) return;
    final map = await _loadEarlySkips();
    final now = DateTime.now().millisecondsSinceEpoch;
    final cutoff = now - 14 * 86400 * 1000;
    final list = (map[lead] ?? <int>[]).where((t) => t >= cutoff).toList()..add(now);
    map[lead] = list;
    try {
      final p = await SharedPreferences.getInstance();
      await p.setString(_kEarlySkipsKey, jsonEncode(map));
    } catch (_) {}
  }

  /// Returns true if an artist was early-skipped 3+ times in the last 14 days.
  static Future<Set<String>> suppressedArtists() async {
    final map = await _loadEarlySkips();
    final cutoff = DateTime.now().millisecondsSinceEpoch - 14 * 86400 * 1000;
    final out = <String>{};
    map.forEach((artist, times) {
      if (times.where((t) => t >= cutoff).length >= 3) {
        out.add(artist);
      }
    });
    return out;
  }
}
