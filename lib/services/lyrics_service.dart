import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/song.dart';
import 'embedded_lyrics_reader.dart';
import 'media_cache_service.dart';

class LyricWord {
  final String text;
  final Duration start;
  final Duration end;

  const LyricWord({
    required this.text,
    required this.start,
    required this.end,
  });
}

class LyricLine {
  final Duration time;
  final Duration? endTime;
  final String text;
  final List<LyricWord> words;
  final String? agent;
  final bool isBackground;
  final LyricLine? backing;
  final String? subText; // Official Apple Music embedded translation or transliteration

  const LyricLine({
    required this.time,
    this.endTime,
    required this.text,
    this.words = const [],
    this.agent,
    this.isBackground = false,
    this.backing,
    this.subText,
  });

  bool get hasWordSync => words.isNotEmpty;
  Duration? get end => endTime ?? (words.isNotEmpty ? words.last.end : null);
}

enum LyricsSyncKind { word, line, plain }

class LyricsResult {
  final LyricsSyncKind kind;
  final List<LyricLine> lines;
  final String source;

  const LyricsResult({
    required this.kind,
    required this.lines,
    required this.source,
  });

  bool get synced => kind != LyricsSyncKind.plain;
  bool get isWordSynced => kind == LyricsSyncKind.word;
  String get badgeLabel => switch (kind) {
        LyricsSyncKind.word => 'Word',
        LyricsSyncKind.line => 'Line',
        LyricsSyncKind.plain => 'Plain',
      };
}

const List<String> kLyricsProviderOrder = [
  'Apple Music',
  'Unison',
  'YouLyPlus',
  'lrc.red',
  'SimpMusic',
  'LrcLib',
  'Deezer',
  'YouTube Subtitle',
  'YouTube Music',
  'NetEase',
  'QQ Music',
  'KuGou',
  'YouTube Auto Captions',
];

class LyricsService {
  static const _ua = 'Cadenza (+https://github.com/cxshcolu/Cadenza-App)';
  final http.Client _http = http.Client();
  final Map<String, LyricsResult?> _cache = {};
  final Map<String, Future<LyricsResult?>> _inFlight = {};
  final Map<String, Map<String, LyricsResult?>> _scanCache = {};
  String? _deezerJwt;
  DateTime _deezerJwtExp = DateTime.fromMillisecondsSinceEpoch(0);

  void trimMemory() {
    _cache.clear();
    _scanCache.clear();
    _translationCache.clear();
  }

  Future<LyricsResult?> fetch(
    SongItem song, {
    String? preferredSource,
    List<String>? customOrder,
  }) async {
    final normPref = (preferredSource ?? 'Auto').trim();
    final orderTag = (customOrder != null && customOrder.isNotEmpty) ? customOrder.join(',') : 'def';
    final cacheKey = 'v2|${song.id}|$normPref|$orderTag';
    if (_cache.containsKey(cacheKey)) return _cache[cacheKey];
    // Coalesce concurrent requests for the exact same song+source
    final pending = _inFlight[cacheKey];
    if (pending != null) return pending;

    final future = _fetchInternal(song, normPref: normPref, cacheKey: cacheKey, customOrder: customOrder);
    _inFlight[cacheKey] = future;
    try {
      return await future;
    } finally {
      _inFlight.remove(cacheKey);
    }
  }

  Future<LyricsResult?> _fetchInternal(
    SongItem song, {
    required String normPref,
    required String cacheKey,
    List<String>? customOrder,
  }) async {

    // Check embedded lyrics tags first for local MP3 / FLAC / M4A files
    if (song.isLocal && song.localPath != null && song.localPath!.isNotEmpty) {
      final rawEmbedded = await EmbeddedLyricsReader.readFromFile(song.localPath!);
      if (rawEmbedded != null && rawEmbedded.isNotEmpty) {
        final parsed = _parseLrcOrPlain(rawEmbedded, 'Embedded');
        if (parsed != null && parsed.lines.isNotEmpty) {
          _cache[cacheKey] = parsed;
          return parsed;
        }
      }
    }

    // Check persistent disk cache for instant frame-0 lyrics on app restart
    final diskHit = await MediaCacheService.instance.readCachedLyrics(cacheKey);
    if (diskHit != null && diskHit.lines.isNotEmpty) {
      _cache[cacheKey] = diskHit;
      return diskHit;
    }

    if (normPref != 'Auto' && normPref.isNotEmpty) {
      final res = await _fetchFromProvider(normPref, song);
      _cache[cacheKey] = res;
      if (res != null && res.lines.isNotEmpty) {
        MediaCacheService.instance.writeCachedLyrics(cacheKey, res);
      }
      return res;
    }

    if (customOrder != null && customOrder.isNotEmpty) {
      for (final prov in customOrder) {
        final r = await _fetchFromProvider(prov, song);
        if (r != null && r.lines.isNotEmpty) {
          _cache[cacheKey] = r;
          MediaCacheService.instance.writeCachedLyrics(cacheKey, r);
          return r;
        }
      }
      _cache[cacheKey] = null;
      return null;
    }

    // Auto: race Tier 1 word-synced providers in parallel with smart early-completion grace
    // so Apple Music / Unison high-accuracy word-synced matches snap in within ~350ms
    // instead of stalling 8-9s on a slow/timed-out mirror.
    LyricsResult? best;
    int bestScore = -999999;

    void consider(LyricsResult? r) {
      if (r == null || r.lines.isEmpty) return;
      final sc = _accuracyScore(r, song);
      if (sc > bestScore) {
        bestScore = sc;
        best = r;
      }
    }

    const tier1Providers = ['Apple Music', 'Unison', 'YouLyPlus', 'lrc.red'];
    final tier1Done = Completer<void>();
    Timer? graceTimer;
    DateTime? graceDeadline;
    var remaining = tier1Providers.length;

    void scheduleGrace(Duration delay) {
      if (tier1Done.isCompleted) return;
      final target = DateTime.now().add(delay);
      if (graceDeadline != null && !target.isBefore(graceDeadline!)) return;
      graceTimer?.cancel();
      graceDeadline = target;
      graceTimer = Timer(delay, () {
        if (!tier1Done.isCompleted) tier1Done.complete();
      });
    }

    for (final provider in tier1Providers) {
      _fetchFromProvider(provider, song).catchError((_) => null).then((r) {
        if (!tier1Done.isCompleted) {
          consider(r);
          remaining--;
          if (remaining <= 0) {
            graceTimer?.cancel();
            tier1Done.complete();
          } else if (best != null && best!.isWordSynced && bestScore >= 115) {
            final isPrimaryWord =
                best!.source == 'Apple Music' || best!.source == 'Unison';
            scheduleGrace(Duration(milliseconds: isPrimaryWord ? 350 : 1100));
          }
        }
      });
    }

    await tier1Done.future;
    graceTimer?.cancel();

    // If Tier 1 already delivered a high-accuracy word-synced match, return immediately!
    if (best != null && best!.isWordSynced && bestScore >= 100) {
      _cache[cacheKey] = best;
      MediaCacheService.instance.writeCachedLyrics(cacheKey, best!);
      return best;
    }

    final tier2 = await Future.wait([
      _fetchFromProvider('SimpMusic', song),
      _fetchFromProvider('LrcLib', song),
      _fetchFromProvider('Deezer', song),
      _fetchFromProvider('NetEase', song),
    ]);
    for (final r in tier2) {
      consider(r);
    }
    if (best != null && best!.lines.isNotEmpty) {
      MediaCacheService.instance.writeCachedLyrics(cacheKey, best!);
      _cache[cacheKey] = best;
      return best;
    }

    final tier3 = await Future.wait([
      _fetchFromProvider('YouTube Subtitle', song),
      _fetchFromProvider('YouTube Music', song),
      _fetchFromProvider('QQ Music', song),
      _fetchFromProvider('KuGou', song),
      _fetchFromProvider('YouTube Auto Captions', song),
    ]);
    for (final r in tier3) {
      consider(r);
    }
    if (best != null && best!.lines.isNotEmpty) {
      MediaCacheService.instance.writeCachedLyrics(cacheKey, best!);
    }
    _cache[cacheKey] = best;
    return best;
  }

  Future<Map<String, LyricsResult?>> scanAllProviders(SongItem song) async {
    if (_scanCache.containsKey(song.id)) return _scanCache[song.id]!;
    final results = await Future.wait(
      kLyricsProviderOrder.map((p) async => MapEntry(p, await _fetchFromProvider(p, song))),
    );
    final map = Map<String, LyricsResult?>.fromEntries(results);
    _scanCache[song.id] = map;
    for (final e in map.entries) {
      _cache['${song.id}|${e.key}'] = e.value;
    }
    return map;
  }

  Future<List<LyricsResult>> fetchCandidates(SongItem song) async {
    final map = await scanAllProviders(song);
    return map.values.whereType<LyricsResult>().where((r) => r.lines.isNotEmpty).toList();
  }

  Future<LyricsResult?> _fetchFromProvider(String provider, SongItem song) async {
    final cleanTitle = _clean(song.title);
    final cleanArtist = _cleanArtist(song.artist);
    final key = '${song.id}|$provider';
    if (_cache.containsKey(key)) return _cache[key];

    LyricsResult? res;
    switch (provider) {
      case 'Apple Music':
      case 'BetterLyrics':
        res = await _fetchBetterLyrics(song, cleanTitle, cleanArtist);
        break;
      case 'Unison':
        res = await _fetchUnison(song, cleanTitle, cleanArtist);
        break;
      case 'YouLyPlus':
        res = await _fetchYouLyPlus(song, cleanTitle, cleanArtist);
        break;
      case 'lrc.red':
      case 'LrcRed':
        res = await _fetchLrcRed(song, cleanTitle, cleanArtist);
        break;
      case 'SimpMusic':
        res = await _fetchSimpMusic(song);
        break;
      case 'LrcLib':
      case 'LRCLIB':
        res = await _fetchLrclib(song, cleanTitle, cleanArtist);
        break;
      case 'Deezer':
        res = await _fetchDeezer(song, cleanTitle, cleanArtist);
        break;
      case 'YouTube Subtitle':
        res = await _fetchYouTubeCaptions(song, autoGenerated: false);
        break;
      case 'YouTube Music':
        res = await _fetchYouTubeMusicLyrics(song);
        break;
      case 'NetEase':
        res = await _fetchNetEase(song, cleanTitle, cleanArtist);
        break;
      case 'QQ Music':
        res = await _fetchQQMusic(song, cleanTitle, cleanArtist);
        break;
      case 'KuGou':
        res = await _fetchKuGou(song, cleanTitle, cleanArtist);
        break;
      case 'YouTube Auto Captions':
        res = await _fetchYouTubeCaptions(song, autoGenerated: true);
        break;
    }
    _cache[key] = res;
    return res;
  }

  // 1. BetterLyrics (Apple Music TTML) — 2-pass: full version-preserved title, then base title with duration guard
  Future<LyricsResult?> _fetchBetterLyrics(SongItem song, String title, String artist) async {
    Future<LyricsResult?> attempt(String qTitle, String qArtist) async {
      try {
        final uri = Uri.https('lyrics-api.boidu.dev', '/getLyrics', {
          's': qTitle,
          'a': qArtist,
          if (song.durationSecs != null && song.durationSecs! > 0) 'd': song.durationSecs.toString(),
          if (song.album != null && song.album!.isNotEmpty) 'al': song.album!,
        });
        final resp = await _http.get(uri, headers: const {'User-Agent': _ua}).timeout(const Duration(seconds: 9));
        if (resp.statusCode != 200) return null;
        final j = jsonDecode(resp.body);
        if (j is! Map<String, dynamic>) return null;
        final ttml = (j['ttml'] ?? '').toString().trim();
        if (ttml.isEmpty) return null;
        return _parseTtml(ttml, 'Apple Music');
      } catch (_) {
        return null;
      }
    }

    final pass1 = await attempt(title, artist);
    if (pass1 != null && pass1.lines.isNotEmpty) return pass1;

    final baseTitle = _stripVersionTags(title);
    if (baseTitle.isNotEmpty && baseTitle != title && song.durationSecs != null && song.durationSecs! > 0) {
      final pass2 = await attempt(baseTitle, artist);
      if (pass2 != null && pass2.lines.isNotEmpty && _fitsDurationStrict(pass2, song.durationSecs!)) {
        return pass2;
      }
    }
    return null;
  }

  // 2. Unison (Crowdsourced Word-synced TTML / LRC) — video ID, full title, then 2-pass base title
  Future<LyricsResult?> _fetchUnison(SongItem song, String title, String artist) async {
    final baseTitle = _stripVersionTags(title);
    final pass1Attempts = <Map<String, String>>[
      if (song.id.length == 11) {'v': song.id},
      {
        'song': title,
        'artist': artist,
        if (song.durationSecs != null && song.durationSecs! > 0) 'duration': song.durationSecs.toString(),
      },
    ];
    Future<LyricsResult?> runAttempt(Map<String, String> params) async {
      try {
        final uri = Uri.https('unison.betterlyrics.org', '/lyrics', params);
        final resp = await _http.get(uri, headers: const {'User-Agent': _ua}).timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) return null;
        final j = jsonDecode(resp.body);
        if (j is! Map<String, dynamic> || j['success'] != true) return null;
        final data = j['data'];
        if (data is! Map<String, dynamic>) return null;
        final raw = (data['lyrics'] ?? '').toString().trim();
        if (raw.isEmpty) return null;
        final isTtml = (data['format'] ?? '').toString().toLowerCase() == 'ttml' || raw.startsWith('<tt');
        final parsed = isTtml ? _parseTtml(raw, 'Unison') : _parseLrcOrPlain(raw, 'Unison');
        if (parsed != null && parsed.lines.isNotEmpty) return parsed;
      } catch (_) {}
      return null;
    }

    for (final params in pass1Attempts) {
      final res = await runAttempt(params);
      if (res != null) return res;
    }
    if (baseTitle.isNotEmpty && baseTitle != title && song.durationSecs != null && song.durationSecs! > 0) {
      final res = await runAttempt({
        'song': baseTitle,
        'artist': artist,
        'duration': song.durationSecs.toString(),
      });
      if (res != null && _fitsDurationStrict(res, song.durationSecs!)) return res;
    }
    return null;
  }

  // 3. YouLyPlus (Word-by-Word Apple Music / Musixmatch) — 2-pass with duration guard
  Future<LyricsResult?> _fetchYouLyPlus(SongItem song, String title, String artist) async {
    Future<LyricsResult?> attempt(String qTitle, String qArtist) async {
      const servers = ['lyricsplus.binimum.org', 'lyricsplus.prjktla.my.id'];
      for (final host in servers) {
        try {
          final uri = Uri.https(host, '/v2/lyrics/get', {
            'title': qTitle,
            'artist': qArtist,
            if (song.durationSecs != null && song.durationSecs! > 0) 'duration': song.durationSecs.toString(),
            if (song.album != null && song.album!.isNotEmpty) 'album': song.album!,
            if (song.id.length == 11) 'id': song.id,
          });
          final resp = await _http.get(uri, headers: const {'User-Agent': _ua}).timeout(const Duration(seconds: 8));
          if (resp.statusCode != 200) continue;
          final j = jsonDecode(resp.body);
          if (j is! Map<String, dynamic>) continue;

          final rawLyrics = j['lyrics'];
          if (rawLyrics is List && rawLyrics.isNotEmpty) {
            final lines = <LyricLine>[];
            bool anyWords = false;
            for (final item in rawLyrics) {
              if (item is! Map<String, dynamic>) continue;
              final startMs = (item['time'] as num?)?.toInt() ?? 0;
              final durMs = (item['duration'] as num?)?.toInt() ?? 0;
              final text = (item['text'] ?? '').toString().trim();
              final elem = item['element'];
              final agent = elem is Map ? elem['singer']?.toString().trim() : null;
              final lineIsBg = elem is Map && elem['isBackground'] == true;
              final syls = item['syllabus'];
              final words = <LyricWord>[];
              final bgWords = <LyricWord>[];
              if (syls is List && syls.isNotEmpty) {
                for (final s in syls) {
                  if (s is! Map<String, dynamic>) continue;
                  final wText = (s['text'] ?? '').toString();
                  if (wText.isEmpty) continue;
                  final wStart = (s['time'] as num?)?.toInt() ?? startMs;
                  final wDur = (s['duration'] as num?)?.toInt() ?? 260;
                  final wEnd = wStart + wDur.clamp(80, 8000);
                  final isBgSyl = s['isBackground'] == true;
                  final targetList = isBgSyl ? bgWords : words;
                  if (targetList.isNotEmpty && !targetList.last.text.endsWith(' ')) {
                    final prev = targetList.removeLast();
                    targetList.add(LyricWord(
                      text: '${prev.text}$wText',
                      start: prev.start,
                      end: Duration(milliseconds: wEnd > prev.end.inMilliseconds ? wEnd : prev.end.inMilliseconds),
                    ));
                  } else {
                    targetList.add(LyricWord(
                      text: wText,
                      start: Duration(milliseconds: wStart),
                      end: Duration(milliseconds: wEnd),
                    ));
                  }
                }
              }
              final lineStart = Duration(milliseconds: startMs);
              final lineEnd = durMs > 0 ? Duration(milliseconds: startMs + durMs) : null;
              final normWords = _normalizeWords(words, lineStart, lineEnd);
              final normBgWords = _normalizeWords(bgWords, lineStart, lineEnd);
              if (normWords.isNotEmpty || normBgWords.isNotEmpty) anyWords = true;
              final bgText = normBgWords.map((w) => w.text).join().trim();
              final LyricLine? backingLine = bgText.isNotEmpty
                  ? LyricLine(
                      time: normBgWords.first.start,
                      endTime: normBgWords.last.end,
                      text: bgText,
                      words: normBgWords,
                      agent: agent,
                      isBackground: true,
                    )
                  : null;
              final lineText = normWords.isNotEmpty
                  ? normWords.map((w) => w.text).join().trim()
                  : text;
              if (lineText.isEmpty && backingLine == null) continue;
              lines.add(LyricLine(
                time: lineStart,
                endTime: lineEnd ?? (normWords.isNotEmpty ? normWords.last.end : null),
                text: lineText.isNotEmpty ? lineText : bgText,
                words: normWords,
                agent: agent,
                isBackground: lineIsBg || lineText.isEmpty,
                backing: lineText.isNotEmpty ? backingLine : null,
              ));
            }
            if (lines.isNotEmpty) {
              lines.sort((a, b) => a.time.compareTo(b.time));
              return LyricsResult(
                kind: anyWords ? LyricsSyncKind.word : LyricsSyncKind.line,
                lines: lines,
                source: 'YouLyPlus',
              );
            }
          }
        } catch (_) {}
      }
      return null;
    }

    final pass1 = await attempt(title, artist);
    if (pass1 != null && pass1.lines.isNotEmpty) return pass1;

    final baseTitle = _stripVersionTags(title);
    if (baseTitle.isNotEmpty && baseTitle != title && song.durationSecs != null && song.durationSecs! > 0) {
      final pass2 = await attempt(baseTitle, artist);
      if (pass2 != null && pass2.lines.isNotEmpty && _fitsDurationStrict(pass2, song.durationSecs!)) {
        return pass2;
      }
    }
    return null;
  }

  // 4. LrcRed (Apple-style TTML via ISRC — 2-pass strict artist + title + ±14s duration verification)
  Future<LyricsResult?> _fetchLrcRed(SongItem song, String title, String artist) async {
    Future<LyricsResult?> searchAndFetch(String q, {required String wantTitle, required bool pass2}) async {
      try {
        final uri = Uri.https('lrc.red', '/search.json', {'q': q});
        final resp = await _http.get(uri, headers: const {'User-Agent': _ua}).timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) return null;
        final j = jsonDecode(resp.body);
        if (j is! Map<String, dynamic> || j['hits'] is! List) return null;
        final hits = j['hits'] as List<dynamic>;
        String? bestIsrc;
        int bestScore = -1;
        for (final h in hits.whereType<Map<String, dynamic>>()) {
          final candIsrc = (h['isrc'] ?? '').toString();
          if (candIsrc.isEmpty || !RegExp(r'^[a-zA-Z0-9]+$').hasMatch(candIsrc)) continue;
          final candTitle = (h['title'] ?? '').toString();
          final candArtist = (h['artist'] ?? h['artists'] ?? '').toString();
          final candDur = (h['duration'] as num?)?.round();
          final score = _scoreSearchCandidate(
            candTitle: candTitle,
            candArtist: candArtist,
            candDurationSecs: candDur,
            wantTitle: wantTitle,
            wantArtist: song.artist,
            wantDurationSecs: song.durationSecs,
            requireStrictDuration: pass2,
          );
          if (score > bestScore) {
            bestScore = score;
            bestIsrc = candIsrc;
          }
        }
        if (bestIsrc == null || bestScore < 45) return null;
        final ttmlResp = await _http
            .get(Uri.https('lrc.red', '/s/$bestIsrc.ttml'), headers: const {'User-Agent': _ua})
            .timeout(const Duration(seconds: 8));
        if (ttmlResp.statusCode != 200) return null;
        return _parseTtml(ttmlResp.body, 'lrc.red');
      } catch (_) {
        return null;
      }
    }

    final pass1 = await searchAndFetch('$title $artist'.trim(), wantTitle: title, pass2: false);
    if (pass1 != null && pass1.lines.isNotEmpty) return pass1;

    final baseTitle = _stripVersionTags(title);
    if (baseTitle.isNotEmpty && baseTitle != title) {
      final pass2 = await searchAndFetch('$baseTitle $artist'.trim(), wantTitle: baseTitle, pass2: true);
      if (pass2 != null && pass2.lines.isNotEmpty) return pass2;
    }
    return null;
  }

  // 5. SimpMusic
  Future<LyricsResult?> _fetchSimpMusic(SongItem song) async {
    if (song.id.length != 11) return null;
    try {
      final resp = await _http
          .get(
            Uri.parse('https://api-lyrics.simpmusic.org/v1/${song.id}'),
            headers: const {'User-Agent': 'SimpMusicLyrics/1.0'},
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final j = jsonDecode(resp.body);
      if (j is! Map<String, dynamic> || j['type'] != 'success' || j['data'] is! List) return null;
      final list = (j['data'] as List<dynamic>).whereType<Map<String, dynamic>>().toList();
      if (list.isEmpty) return null;
      final best = list.first;
      for (final key in const ['richSyncLyrics', 'syncedLyrics', 'plainLyric']) {
        final txt = (best[key] ?? '').toString().trim();
        if (txt.isNotEmpty) {
          final parsed = _parseLrcOrPlain(txt, 'SimpMusic');
          if (parsed != null && parsed.lines.isNotEmpty) return parsed;
        }
      }
    } catch (_) {}
    return null;
  }

  // 6. LRCLIB (2-pass strict artist + title + ±14s duration + remix verification — fixes OPM & remix mismatches!)
  Future<LyricsResult?> _fetchLrclib(SongItem song, String title, String artist) async {
    try {
      final uri = Uri.https('lrclib.net', '/api/get', {
        'track_name': title,
        'artist_name': artist,
        if (song.album != null && song.album!.isNotEmpty) 'album_name': song.album!,
        if (song.durationSecs != null && song.durationSecs! > 0) 'duration': song.durationSecs.toString(),
      });
      final resp = await _http.get(uri, headers: const {'User-Agent': _ua}).timeout(const Duration(seconds: 8));
      if (resp.statusCode == 200) {
        final obj = jsonDecode(resp.body) as Map<String, dynamic>;
        final candDur = (obj['duration'] as num?)?.round();
        final candArtist = (obj['artistName'] ?? '').toString();
        final artistOk = candArtist.isEmpty || _artistsOverlap(song.artist, candArtist);
        if (artistOk &&
            (song.durationSecs == null || song.durationSecs! <= 0 || candDur == null || (candDur - song.durationSecs!).abs() <= 14)) {
          final parsed = _parseLrclibObj(obj);
          if (parsed != null) return parsed;
        }
      }
    } catch (_) {}

    // 2-pass search with strict artist + title + ±14s duration + remix scoring (never blindly pick first!)
    final baseTitle = _stripVersionTags(title);
    final passes = <(String, String, bool)>[
      ('$title $artist'.trim(), title, false),
      if (baseTitle.isNotEmpty && baseTitle != title) ('$baseTitle $artist'.trim(), baseTitle, true),
    ];
    for (final (q, wantTitle, isPass2) in passes) {
      try {
        final uri = Uri.https('lrclib.net', '/api/search', {'q': q});
        final resp = await _http.get(uri, headers: const {'User-Agent': _ua}).timeout(const Duration(seconds: 8));
        if (resp.statusCode != 200) continue;
        final list = jsonDecode(resp.body);
        if (list is! List || list.isEmpty) continue;

        Map<String, dynamic>? best;
        int bestScore = -1;
        for (final item in list.whereType<Map<String, dynamic>>()) {
          final hasSynced = (item['syncedLyrics'] ?? '').toString().trim().isNotEmpty;
          final hasPlain = (item['plainLyrics'] ?? '').toString().trim().isNotEmpty;
          if (!hasSynced && !hasPlain) continue;
          final candTitle = (item['trackName'] ?? item['name'] ?? '').toString();
          final candArtist = (item['artistName'] ?? '').toString();
          final candDur = (item['duration'] as num?)?.round();
          var score = _scoreSearchCandidate(
            candTitle: candTitle,
            candArtist: candArtist,
            candDurationSecs: candDur,
            wantTitle: wantTitle,
            wantArtist: song.artist,
            wantDurationSecs: song.durationSecs,
            requireStrictDuration: isPass2,
          );
          if (score < 45) continue;
          if (hasSynced) score += 25;
          if (score > bestScore) {
            bestScore = score;
            best = item;
          }
        }
        if (best != null) return _parseLrclibObj(best);
      } catch (_) {}
    }
    return null;
  }

  // 7. Deezer (Anonymous JWT GraphQL — Word-by-Word + Line + Plain)
  Future<String?> _getDeezerJwt() async {
    if (_deezerJwt != null && DateTime.now().isBefore(_deezerJwtExp)) return _deezerJwt;
    try {
      final resp = await _http
          .get(
            Uri.https('auth.deezer.com', '/login/anonymous', {'jo': 'p', 'rto': 'c'}),
            headers: const {'User-Agent': _ua},
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final j = jsonDecode(resp.body) as Map<String, dynamic>;
      final jwt = (j['jwt'] ?? '').toString();
      if (jwt.isEmpty) return null;
      _deezerJwt = jwt;
      _deezerJwtExp = DateTime.now().add(const Duration(minutes: 4));
      return jwt;
    } catch (_) {
      return null;
    }
  }

  Future<LyricsResult?> _fetchDeezer(SongItem song, String title, String artist) async {
    Future<int?> findTrackId(String q, {required String wantTitle, required bool pass2}) async {
      final searchResp = await _http
          .get(
            Uri.https('api.deezer.com', '/search', {'q': q, 'limit': '8'}),
            headers: const {'User-Agent': _ua},
          )
          .timeout(const Duration(seconds: 8));
      if (searchResp.statusCode != 200) return null;
      final sJson = jsonDecode(searchResp.body) as Map<String, dynamic>;
      final items = (sJson['data'] as List<dynamic>?) ?? const [];
      int? trackId;
      int bestScore = -1;
      for (final raw in items.whereType<Map<String, dynamic>>()) {
        final candTitle = (raw['title'] ?? '').toString();
        final candArtist = ((raw['artist'] is Map) ? raw['artist']['name'] : '').toString();
        final candDur = (raw['duration'] as num?)?.toInt();
        final score = _scoreSearchCandidate(
          candTitle: candTitle,
          candArtist: candArtist,
          candDurationSecs: candDur,
          wantTitle: wantTitle,
          wantArtist: song.artist,
          wantDurationSecs: song.durationSecs,
          requireStrictDuration: pass2,
        );
        if (score > bestScore) {
          bestScore = score;
          trackId = (raw['id'] as num?)?.toInt();
        }
      }
      return (trackId != null && bestScore >= 45) ? trackId : null;
    }

    try {
      var trackId = await findTrackId('$title $artist'.trim(), wantTitle: title, pass2: false);
      if (trackId == null) {
        final baseTitle = _stripVersionTags(title);
        if (baseTitle.isNotEmpty && baseTitle != title) {
          trackId = await findTrackId('$baseTitle $artist'.trim(), wantTitle: baseTitle, pass2: true);
        }
      }
      if (trackId == null) return null;
      final jwt = await _getDeezerJwt();
      if (jwt == null) return null;
      final gql =
          'query { track(trackId: "$trackId") { lyrics { text synchronizedLines { milliseconds line } synchronizedWordByWordLines { start words { start end word } } } } }';
      final gResp = await _http
          .post(
            Uri.parse('https://pipe.deezer.com/api'),
            headers: {
              'User-Agent': _ua,
              'Content-Type': 'application/json',
              'Authorization': 'Bearer $jwt',
            },
            body: jsonEncode({'query': gql}),
          )
          .timeout(const Duration(seconds: 8));
      if (gResp.statusCode != 200) return null;
      final gj = jsonDecode(gResp.body) as Map<String, dynamic>;
      final lyr = gj['data']?['track']?['lyrics'] as Map<String, dynamic>?;
      if (lyr == null) return null;

      final wordLines = lyr['synchronizedWordByWordLines'];
      if (wordLines is List && wordLines.isNotEmpty) {
        final out = <LyricLine>[];
        for (final wl in wordLines.whereType<Map<String, dynamic>>()) {
          final startMs = (wl['start'] as num?)?.toInt() ?? 0;
          final rawW = (wl['words'] as List<dynamic>?) ?? const [];
          final words = <LyricWord>[];
          for (var i = 0; i < rawW.length; i++) {
            final w = rawW[i];
            if (w is! Map<String, dynamic>) continue;
            final wt = (w['word'] ?? '').toString().trim();
            if (wt.isEmpty) continue;
            final ws = (w['start'] as num?)?.toInt() ?? startMs;
            final we = (w['end'] as num?)?.toInt() ?? (ws + 240);
            words.add(LyricWord(
              text: i + 1 < rawW.length ? '$wt ' : wt,
              start: Duration(milliseconds: ws),
              end: Duration(milliseconds: we),
            ));
          }
          if (words.isNotEmpty) {
            final lineStart = Duration(milliseconds: startMs);
            final normWords = _normalizeWords(words, lineStart, null);
            out.add(LyricLine(
              time: lineStart,
              endTime: normWords.last.end,
              text: normWords.map((w) => w.text).join().trim(),
              words: normWords,
            ));
          }
        }
        if (out.isNotEmpty) {
          return LyricsResult(kind: LyricsSyncKind.word, lines: out, source: 'Deezer');
        }
      }

      final syncLines = lyr['synchronizedLines'];
      if (syncLines is List && syncLines.isNotEmpty) {
        final out = <LyricLine>[];
        for (final sl in syncLines.whereType<Map<String, dynamic>>()) {
          final txt = (sl['line'] ?? '').toString().trim();
          if (txt.isEmpty) continue;
          final ms = (sl['milliseconds'] as num?)?.toInt() ?? 0;
          out.add(LyricLine(time: Duration(milliseconds: ms), text: txt));
        }
        if (out.isNotEmpty) {
          return LyricsResult(kind: LyricsSyncKind.line, lines: out, source: 'Deezer');
        }
      }

      final plain = (lyr['text'] ?? '').toString().trim();
      if (plain.isNotEmpty) return _parseLrcOrPlain(plain, 'Deezer');
    } catch (_) {}
    return null;
  }

  // 8 & 13. YouTube Subtitle (manual) & YouTube Auto Captions (ASR)
  Future<LyricsResult?> _fetchYouTubeCaptions(SongItem song, {required bool autoGenerated}) async {
    if (song.id.length != 11) return null;
    try {
      final resp = await _http
          .post(
            Uri.parse('https://www.youtube.com/youtubei/v1/player?prettyPrint=false'),
            headers: const {'Content-Type': 'application/json', 'User-Agent': _ua},
            body: jsonEncode({
              'videoId': song.id,
              'context': {
                'client': {
                  'clientName': 'ANDROID',
                  'clientVersion': '19.44.38',
                  'hl': 'en',
                  'gl': 'US',
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final j = jsonDecode(resp.body) as Map<String, dynamic>;
      final tracks = j['captions']?['playerCaptionsTracklistRenderer']?['captionTracks'];
      if (tracks is! List || tracks.isEmpty) return null;

      Map<String, dynamic>? picked;
      for (final raw in tracks.whereType<Map<String, dynamic>>()) {
        final isAsr = raw['kind'] == 'asr';
        if (isAsr != autoGenerated) continue;
        final lang = (raw['languageCode'] ?? '').toString().toLowerCase();
        if (lang.startsWith('en')) {
          picked = raw;
          break;
        }
        picked ??= raw;
      }
      final baseUrl = picked?['baseUrl']?.toString();
      if (baseUrl == null || baseUrl.isEmpty) return null;

      final capUri = Uri.parse(baseUrl.contains('fmt=') ? baseUrl : '$baseUrl&fmt=json3');
      final capResp = await _http.get(capUri, headers: const {'User-Agent': _ua}).timeout(const Duration(seconds: 8));
      if (capResp.statusCode != 200) return null;
      final cj = jsonDecode(capResp.body) as Map<String, dynamic>;
      final events = cj['events'];
      if (events is! List) return null;

      final lines = <LyricLine>[];
      for (final ev in events.whereType<Map<String, dynamic>>()) {
        final startMs = (ev['tStartMs'] as num?)?.toInt();
        final durMs = (ev['dDurationMs'] as num?)?.toInt() ?? 2500;
        final segs = ev['segs'];
        if (startMs == null || segs is! List) continue;
        final text = segs
            .whereType<Map<String, dynamic>>()
            .map((s) => (s['utf8'] ?? '').toString())
            .join()
            .replaceAll('\n', ' ')
            .trim();
        if (text.isEmpty || text == '♪') continue;
        lines.add(LyricLine(
          time: Duration(milliseconds: startMs),
          endTime: Duration(milliseconds: startMs + durMs),
          text: text,
        ));
      }
      if (lines.isEmpty) return null;
      return LyricsResult(
        kind: LyricsSyncKind.line,
        lines: lines,
        source: autoGenerated ? 'YouTube Auto Captions' : 'YouTube Subtitle',
      );
    } catch (_) {
      return null;
    }
  }

  // 9. YouTube Music official lyrics tab (/next -> MPLYt... -> /browse)
  Future<LyricsResult?> _fetchYouTubeMusicLyrics(SongItem song) async {
    if (song.id.length != 11) return null;
    try {
      const ctx = {
        'client': {
          'clientName': 'WEB_REMIX',
          'clientVersion': '1.20241201.01.00',
          'hl': 'en',
          'gl': 'US',
        },
      };
      final nextResp = await _http
          .post(
            Uri.parse('https://music.youtube.com/youtubei/v1/next?prettyPrint=false'),
            headers: const {
              'Content-Type': 'application/json',
              'Origin': 'https://music.youtube.com',
              'User-Agent': _ua,
            },
            body: jsonEncode({'videoId': song.id, 'context': ctx}),
          )
          .timeout(const Duration(seconds: 8));
      if (nextResp.statusCode != 200) return null;
      final m = RegExp(r'"browseId"\s*:\s*"(MPLYt[^"]+)"').firstMatch(nextResp.body);
      final browseId = m?.group(1);
      if (browseId == null || browseId.isEmpty) return null;

      final bResp = await _http
          .post(
            Uri.parse('https://music.youtube.com/youtubei/v1/browse?prettyPrint=false'),
            headers: const {
              'Content-Type': 'application/json',
              'Origin': 'https://music.youtube.com',
              'User-Agent': _ua,
            },
            body: jsonEncode({'browseId': browseId, 'context': ctx}),
          )
          .timeout(const Duration(seconds: 8));
      if (bResp.statusCode != 200) return null;
      final bj = jsonDecode(bResp.body);
      final rawText = _findYtmLyricsText(bj);
      if (rawText == null || rawText.trim().isEmpty) return null;
      return _parseLrcOrPlain(rawText, 'YouTube Music');
    } catch (_) {
      return null;
    }
  }

  String? _findYtmLyricsText(dynamic node) {
    if (node is Map<String, dynamic>) {
      if (node.containsKey('musicDescriptionShelfRenderer')) {
        final runs = node['musicDescriptionShelfRenderer']?['description']?['runs'];
        if (runs is List) {
          final txt = runs.whereType<Map<String, dynamic>>().map((r) => (r['text'] ?? '').toString()).join();
          if (txt.trim().isNotEmpty) return txt;
        }
      }
      for (final v in node.values) {
        final found = _findYtmLyricsText(v);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final v in node) {
        final found = _findYtmLyricsText(v);
        if (found != null) return found;
      }
    }
    return null;
  }

  // 10. NetEase Cloud Music (YRC word-by-word + LRC fallback — strict artist & duration verification)
  Future<LyricsResult?> _fetchNetEase(SongItem song, String title, String artist) async {
    try {
      final searchResp = await _http
          .get(
            Uri.https('music.163.com', '/api/search/get', {
              's': '$title $artist'.trim(),
              'type': '1',
              'limit': '10',
            }),
            headers: const {'User-Agent': _ua},
          )
          .timeout(const Duration(seconds: 8));
      if (searchResp.statusCode != 200) return null;
      final sj = jsonDecode(searchResp.body) as Map<String, dynamic>;
      final songs = sj['result']?['songs'];
      if (songs is! List || songs.isEmpty) return null;
      dynamic bestId;
      int bestScore = -1;
      for (final raw in songs.whereType<Map<String, dynamic>>()) {
        final id = raw['id'];
        if (id == null) continue;
        final candTitle = (raw['name'] ?? '').toString();
        final artistsRaw = raw['artists'];
        final candArtist = (artistsRaw is List)
            ? artistsRaw.whereType<Map<String, dynamic>>().map((a) => (a['name'] ?? '').toString()).join(', ')
            : '';
        final durMs = (raw['duration'] as num?)?.toInt();
        final candDur = durMs != null && durMs > 0 ? (durMs / 1000).round() : null;
        final score = _scoreSearchCandidate(
          candTitle: candTitle,
          candArtist: candArtist,
          candDurationSecs: candDur,
          wantTitle: title,
          wantArtist: song.artist,
          wantDurationSecs: song.durationSecs,
        );
        if (score > bestScore) {
          bestScore = score;
          bestId = id;
        }
      }
      if (bestId == null || bestScore < 45) return null;
      final lyrResp = await _http
          .get(
            Uri.https('music.163.com', '/api/song/lyric', {'id': '$bestId', 'lv': '1', 'yv': '1'}),
            headers: const {'User-Agent': _ua},
          )
          .timeout(const Duration(seconds: 8));
      if (lyrResp.statusCode != 200) return null;
      final lj = jsonDecode(lyrResp.body) as Map<String, dynamic>;
      final yrc = (lj['yrc']?['lyric'] ?? '').toString().trim();
      if (yrc.isNotEmpty) {
        final parsedYrc = _parseNetEaseYrc(yrc);
        if (parsedYrc != null && parsedYrc.lines.isNotEmpty) return parsedYrc;
      }
      final lrc = (lj['lrc']?['lyric'] ?? '').toString().trim();
      if (lrc.isEmpty) return null;
      return _parseLrcOrPlain(lrc, 'NetEase');
    } catch (_) {
      return null;
    }
  }

  LyricsResult? _parseNetEaseYrc(String yrc) {
    final lineRe = RegExp(r'^\[(\d+),(\d+)\](.*)$');
    final wordRe = RegExp(r'\((\d+),(\d+),-?\d+\)([^\(]*)');
    final lines = <LyricLine>[];
    for (final raw in const LineSplitter().convert(yrc)) {
      final m = lineRe.firstMatch(raw.trim());
      if (m == null) continue;
      final startMs = int.tryParse(m.group(1)!) ?? 0;
      final durMs = int.tryParse(m.group(2)!) ?? 0;
      final body = m.group(3) ?? '';
      final words = <LyricWord>[];
      for (final wm in wordRe.allMatches(body)) {
        final ws = int.tryParse(wm.group(1)!) ?? startMs;
        final wl = int.tryParse(wm.group(2)!) ?? 200;
        final wt = wm.group(3) ?? '';
        if (wt.isEmpty) continue;
        words.add(LyricWord(
          text: wt,
          start: Duration(milliseconds: ws),
          end: Duration(milliseconds: ws + wl.clamp(60, 8000)),
        ));
      }
      final lineStart = Duration(milliseconds: startMs);
      final lineEnd = durMs > 0 ? Duration(milliseconds: startMs + durMs) : null;
      final normWords = _normalizeWords(words, lineStart, lineEnd);
      final text = normWords.map((w) => w.text).join().trim();
      if (text.isEmpty) continue;
      lines.add(LyricLine(
        time: lineStart,
        endTime: lineEnd ?? (normWords.isNotEmpty ? normWords.last.end : null),
        text: text,
        words: normWords,
      ));
    }
    if (lines.isEmpty) return null;
    return LyricsResult(kind: LyricsSyncKind.word, lines: lines, source: 'NetEase');
  }

  // 11. QQ Music (strict artist & duration verification)
  Future<LyricsResult?> _fetchQQMusic(SongItem song, String title, String artist) async {
    try {
      final searchResp = await _http
          .post(
            Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'),
            headers: const {'Content-Type': 'application/json', 'User-Agent': _ua},
            body: jsonEncode({
              'req': {
                'module': 'music.search.SearchCgiService',
                'method': 'DoSearchForQQMusicDesktop',
                'param': {
                  'query': '$title $artist'.trim(),
                  'num_per_page': 10,
                  'page_num': 1,
                  'search_type': 0,
                },
              },
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (searchResp.statusCode != 200) return null;
      final sj = jsonDecode(searchResp.body) as Map<String, dynamic>;
      final list = sj['req']?['data']?['body']?['song']?['list'];
      if (list is! List || list.isEmpty) return null;
      dynamic bestId;
      String? bestMid;
      int bestScore = -1;
      for (final raw in list.whereType<Map<String, dynamic>>()) {
        final id = raw['id'];
        final mid = raw['mid']?.toString();
        if (id == null || mid == null || mid.isEmpty) continue;
        final candTitle = (raw['name'] ?? '').toString();
        final singers = raw['singer'];
        final candArtist = (singers is List)
            ? singers.whereType<Map<String, dynamic>>().map((s) => (s['name'] ?? '').toString()).join(', ')
            : '';
        final candDur = (raw['interval'] as num?)?.toInt();
        final score = _scoreSearchCandidate(
          candTitle: candTitle,
          candArtist: candArtist,
          candDurationSecs: candDur,
          wantTitle: title,
          wantArtist: song.artist,
          wantDurationSecs: song.durationSecs,
        );
        if (score > bestScore) {
          bestScore = score;
          bestId = id;
          bestMid = mid;
        }
      }
      if (bestId == null || bestMid == null || bestScore < 45) return null;

      final lyrResp = await _http
          .post(
            Uri.parse('https://u.y.qq.com/cgi-bin/musicu.fcg'),
            headers: const {'Content-Type': 'application/json', 'User-Agent': _ua},
            body: jsonEncode({
              'req': {
                'module': 'music.musichallSong.PlayLyricInfo',
                'method': 'GetPlayLyricInfo',
                'param': {'songMID': bestMid, 'songID': bestId},
              },
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (lyrResp.statusCode != 200) return null;
      final lj = jsonDecode(lyrResp.body) as Map<String, dynamic>;
      final encoded = (lj['req']?['data']?['lyric'] ?? '').toString().trim();
      if (encoded.isEmpty) return null;
      final decoded = utf8.decode(base64Decode(encoded), allowMalformed: true);
      return _parseLrcOrPlain(decoded, 'QQ Music');
    } catch (_) {
      return null;
    }
  }

  // 12. KuGou (strict artist & duration verification)
  Future<LyricsResult?> _fetchKuGou(SongItem song, String title, String artist) async {
    try {
      final keyword = '$title - $artist'.trim();
      final searchResp = await _http
          .get(
            Uri.https('lyrics.kugou.com', '/search', {
              'ver': '1',
              'man': 'yes',
              'client': 'pc',
              'keyword': keyword,
              if (song.durationSecs != null && song.durationSecs! > 0)
                'duration': (song.durationSecs! * 1000).toString(),
            }),
            headers: const {'User-Agent': _ua},
          )
          .timeout(const Duration(seconds: 8));
      if (searchResp.statusCode != 200) return null;
      final sj = jsonDecode(searchResp.body) as Map<String, dynamic>;
      final cands = sj['candidates'];
      if (cands is! List || cands.isEmpty) return null;
      String? bestId;
      String? bestKey;
      int bestScore = -1;
      for (final raw in cands.whereType<Map<String, dynamic>>()) {
        final id = raw['id']?.toString();
        final key = raw['accesskey']?.toString();
        if (id == null || key == null || id.isEmpty || key.isEmpty) continue;
        final candTitle = (raw['song'] ?? '').toString();
        final candArtist = (raw['singer'] ?? '').toString();
        final durMs = (raw['duration'] as num?)?.toInt();
        final candDur = durMs != null && durMs > 0 ? (durMs / 1000).round() : null;
        final score = _scoreSearchCandidate(
          candTitle: candTitle,
          candArtist: candArtist,
          candDurationSecs: candDur,
          wantTitle: title,
          wantArtist: song.artist,
          wantDurationSecs: song.durationSecs,
        );
        if (score > bestScore) {
          bestScore = score;
          bestId = id;
          bestKey = key;
        }
      }
      if (bestId == null || bestKey == null || bestScore < 45) return null;

      final dlResp = await _http
          .get(
            Uri.https('lyrics.kugou.com', '/download', {
              'fmt': 'lrc',
              'charset': 'utf8',
              'client': 'pc',
              'ver': '1',
              'id': bestId,
              'accesskey': bestKey,
            }),
            headers: const {'User-Agent': _ua},
          )
          .timeout(const Duration(seconds: 8));
      if (dlResp.statusCode != 200) return null;
      final dj = jsonDecode(dlResp.body) as Map<String, dynamic>;
      final content = (dj['content'] ?? '').toString().trim();
      if (content.isEmpty) return null;
      final decoded = utf8.decode(base64Decode(content), allowMalformed: true);
      return _parseLrcOrPlain(decoded, 'KuGou');
    } catch (_) {
      return null;
    }
  }

  int _accuracyScore(LyricsResult r, SongItem song) {
    int score = switch (r.kind) {
      LyricsSyncKind.word => 135,
      LyricsSyncKind.line => 80,
      LyricsSyncKind.plain => 15,
    };
    if (r.lines.length < 4) {
      score -= 70;
    } else if (r.lines.length >= 12) {
      score += 18;
    }
    if (r.isWordSynced && r.lines.isNotEmpty) {
      final wordLines = r.lines.where((l) => l.hasWordSync).length;
      final ratio = wordLines / r.lines.length;
      if (_isSyllableSplit(r)) {
        score -= 40;
      } else if (ratio >= 0.65) {
        score += 24;
      } else if (ratio < 0.25) {
        score -= 30;
      }
    }
    final hasAgents = r.lines.any((l) => l.agent != null && l.agent!.isNotEmpty);
    if (hasAgents) score += 10;
    final hasBacking = r.lines.any((l) => l.backing != null);
    if (hasBacking) score += 8;

    // Reward official Apple Music embedded translations / transliterations (subText)
    final subLines = r.lines.where((l) => l.subText != null && l.subText!.isNotEmpty).length;
    if (subLines >= 3) {
      score += 28;
    } else if (subLines > 0) {
      score += 14;
    }
    if (r.source == 'Apple Music') score += 8;

    final songDur = song.durationSecs;
    if (r.synced && songDur != null && songDur > 35 && r.lines.isNotEmpty) {
      final firstSec = r.lines.first.time.inSeconds;
      final lastSec = (r.lines.last.end ?? r.lines.last.time).inSeconds;
      if (firstSec >= songDur) {
        score -= 140;
      } else if (lastSec > songDur + 20) {
        score -= 120;
      } else if (lastSec > songDur + 14) {
        score -= 55;
      } else if (lastSec < (songDur * 0.30).round()) {
        score -= 95;
      } else if (lastSec < (songDur * 0.45).round()) {
        score -= 45;
      } else if ((songDur - lastSec).abs() <= 14) {
        score += 28;
      } else if ((songDur - lastSec).abs() <= 26) {
        score += 14;
      }
    }
    return score;
  }

  /// Matches Desktop `LyricsService::is_syllable_split`: penalizes broken syllable-split timing.
  bool _isSyllableSplit(LyricsResult r) {
    var totalWords = 0;
    var joinedShort = 0;
    for (final line in r.lines.take(30)) {
      for (var i = 0; i < line.words.length; i++) {
        final w = line.words[i];
        final trimmed = w.text.trim();
        if (trimmed.isEmpty) continue;
        totalWords++;
        final hasSpaceAfter = w.text.endsWith(' ');
        if (!hasSpaceAfter &&
            i + 1 < line.words.length &&
            trimmed.length <= 3 &&
            RegExp(r'^[a-zA-Z]+$').hasMatch(trimmed)) {
          joinedShort++;
        }
      }
    }
    return totalWords >= 12 && (joinedShort / totalWords) >= 0.42;
  }

  /// Strict duration guard for Pass 2 base-title fallback on direct-fetch providers.
  bool _fitsDurationStrict(LyricsResult r, int songDurSecs) {
    if (!r.synced || songDurSecs <= 30 || r.lines.isEmpty) return true;
    final firstSec = r.lines.first.time.inSeconds;
    final lastSec = (r.lines.last.end ?? r.lines.last.time).inSeconds;
    if (firstSec >= songDurSecs) return false;
    if (lastSec > songDurSecs + 14) return false;
    if (lastSec < (songDurSecs * 0.35).round()) return false;
    return true;
  }

  /// Normalizes overlapping or out-of-order word-sync timestamps so syllable highlight never jumps backward or freezes.
  List<LyricWord> _normalizeWords(List<LyricWord> words, Duration lineStart, Duration? lineEnd) {
    if (words.isEmpty) return words;
    final out = <LyricWord>[];
    var prevStartMs = lineStart.inMilliseconds;
    for (var i = 0; i < words.length; i++) {
      final w = words[i];
      var sMs = w.start.inMilliseconds;
      var eMs = w.end.inMilliseconds;
      if (sMs < 0) sMs = 0;
      if (i == 0) {
        prevStartMs = sMs;
      } else if (sMs < prevStartMs) {
        sMs = prevStartMs;
      }
      if (out.isNotEmpty) {
        final prev = out.last;
        if (sMs > prev.start.inMilliseconds && prev.end.inMilliseconds > sMs) {
          out[out.length - 1] = LyricWord(
            text: prev.text,
            start: prev.start,
            end: Duration(milliseconds: sMs),
          );
        }
      }
      if (eMs < sMs + 40) {
        eMs = sMs + 40;
      }
      if (lineEnd != null && lineEnd.inMilliseconds > sMs + 40 && eMs > lineEnd.inMilliseconds + 2000) {
        eMs = lineEnd.inMilliseconds;
      }
      out.add(LyricWord(
        text: w.text,
        start: Duration(milliseconds: sMs),
        end: Duration(milliseconds: eMs),
      ));
      prevStartMs = sMs;
    }
    return out;
  }

  Map<String, String> _extractTtmlKeyedTexts(String xml, String sectionTag) {
    final out = <String, String>{};
    final secRe = RegExp(
      '<$sectionTag\\b[^>]*>(.*?)</$sectionTag>',
      dotAll: true,
      caseSensitive: false,
    );
    final textRe = RegExp(
      r'''<text\b[^>]*\bfor\s*=\s*["']([^"']+)["'][^>]*>(.*?)</text>''',
      dotAll: true,
      caseSensitive: false,
    );
    final tagRe = RegExp(r'<[^>]+>');
    for (final sm in secRe.allMatches(xml)) {
      final body = sm.group(1) ?? '';
      for (final tm in textRe.allMatches(body)) {
        final key = (tm.group(1) ?? '').trim();
        final val = _decodeXml((tm.group(2) ?? '').replaceAll(tagRe, ' '))
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (key.isNotEmpty && val.isNotEmpty) {
          out.putIfAbsent(key, () => val);
        }
      }
    }
    return out;
  }

  LyricsResult? _parseTtml(String xml, String source) {
    final pRe = RegExp(r'<p\b([^>]*)>(.*?)</p>', dotAll: true, caseSensitive: false);
    final spanRe = RegExp(r'<span\b([^>]*)>(.*?)</span>', dotAll: true, caseSensitive: false);
    final beginRe = RegExp(r'''begin\s*=\s*["']([^"']+)["']''', caseSensitive: false);
    final endRe = RegExp(r'''end\s*=\s*["']([^"']+)["']''', caseSensitive: false);
    final agentRe = RegExp(r'''ttm:agent\s*=\s*["']([^"']+)["']''', caseSensitive: false);
    final keyRe = RegExp(r'''(?:itunes:)?key\s*=\s*["']([^"']+)["']''', caseSensitive: false);
    final bgRoleRe = RegExp(r'''ttm:role\s*=\s*["']x-bg["']''', caseSensitive: false);
    final bgSpanBlockRe = RegExp(
      r'''<span\b[^>]*ttm:role\s*=\s*["']x-bg["'][^>]*>(?:<span\b[^>]*>.*?</span>|[^<])*</span>''',
      caseSensitive: false,
      dotAll: true,
    );
    final inlineTransRe = RegExp(
      r'''<span\b[^>]*ttm:role\s*=\s*["']x-translation["'][^>]*>(.*?)</span>''',
      caseSensitive: false,
      dotAll: true,
    );
    final inlineRomanRe = RegExp(
      r'''<span\b[^>]*ttm:role\s*=\s*["']x-roman["'][^>]*>(.*?)</span>''',
      caseSensitive: false,
      dotAll: true,
    );
    final tagRe = RegExp(r'<[^>]+>');

    // Official Apple Music embedded translations & transliterations (matching Desktop ttml.rs!)
    final translationsMap = _extractTtmlKeyedTexts(xml, 'translations');
    final transliterationsMap = _extractTtmlKeyedTexts(xml, 'transliterations');

    final lines = <LyricLine>[];
    bool anyWords = false;

    for (final pm in pRe.allMatches(xml)) {
      final pAttrs = pm.group(1) ?? '';
      var pInner = pm.group(2) ?? '';
      final pBegin = _parseTtmlTime(beginRe.firstMatch(pAttrs)?.group(1));
      if (pBegin == null) continue;
      final pEnd = _parseTtmlTime(endRe.firstMatch(pAttrs)?.group(1));
      final pAgent = agentRe.firstMatch(pAttrs)?.group(1)?.trim();
      final pKey = keyRe.firstMatch(pAttrs)?.group(1)?.trim();
      final pIsBg = bgRoleRe.hasMatch(pAttrs);

      // Extract & strip inline x-translation / x-roman spans so they never pollute the main line
      String? inlineTrans;
      final tm = inlineTransRe.firstMatch(pInner);
      if (tm != null) {
        final v = _decodeXml((tm.group(1) ?? '').replaceAll(tagRe, ' ')).replaceAll(RegExp(r'\s+'), ' ').trim();
        if (v.isNotEmpty) inlineTrans = v;
        pInner = pInner.replaceRange(tm.start, tm.end, ' ');
      }
      String? inlineRoman;
      final rm = inlineRomanRe.firstMatch(pInner);
      if (rm != null) {
        final v = _decodeXml((rm.group(1) ?? '').replaceAll(tagRe, ' ')).replaceAll(RegExp(r'\s+'), ' ').trim();
        if (v.isNotEmpty) inlineRoman = v;
        pInner = pInner.replaceRange(rm.start, rm.end, ' ');
      }

      // Extract nested backing vocals (<span ttm:role="x-bg">...</span>) into a full word-synced LyricLine
      LyricLine? backingLine;
      final bgMatch = bgSpanBlockRe.firstMatch(pInner);
      if (bgMatch != null) {
        final bgRaw = bgMatch.group(0) ?? '';
        // Strip the outer <span ttm:role="x-bg">...</span> wrapper BEFORE matching inner syllable spans
        // so the very first syllable (e.g. "(Cal") is never swallowed by the outer tag!
        final openEnd = bgRaw.indexOf('>');
        final closeStart = bgRaw.lastIndexOf('</span>');
        final bgBody = (openEnd >= 0 && closeStart > openEnd)
            ? bgRaw.substring(openEnd + 1, closeStart)
            : bgRaw;
        final bgInnerSpans = spanRe.allMatches(bgBody).toList();
        final bgWords = <LyricWord>[];
        for (var bi = 0; bi < bgInnerSpans.length; bi++) {
          final bs = bgInnerSpans[bi];
          final bInner = bs.group(2) ?? '';
          if (bInner.contains('<span')) continue;
          final bAttrs = bs.group(1) ?? '';
          final bsStart = _parseTtmlTime(beginRe.firstMatch(bAttrs)?.group(1));
          final bsEnd = _parseTtmlTime(endRe.firstMatch(bAttrs)?.group(1));
          if (bsStart == null) continue;
          final rawPiece = _decodeXml(bInner.replaceAll(tagRe, ''));
          if (rawPiece.trim().isEmpty) continue;
          var trailing = rawPiece.endsWith(' ') || rawPiece.endsWith('\n') || rawPiece.endsWith('\t');
          if (!trailing && bi + 1 < bgInnerSpans.length) {
            final gap = bgBody.substring(bs.end, bgInnerSpans[bi + 1].start);
            if (gap.contains(' ') || gap.contains('\n') || gap.contains('\t')) trailing = true;
          }
          final clean = rawPiece.trim();
          final pieceEnd = bsEnd ?? (bsStart + const Duration(milliseconds: 240));
          if (bgWords.isNotEmpty && !bgWords.last.text.endsWith(' ')) {
            final prev = bgWords.removeLast();
            bgWords.add(LyricWord(
              text: trailing ? '${prev.text}$clean ' : '${prev.text}$clean',
              start: prev.start,
              end: pieceEnd.inMilliseconds > prev.end.inMilliseconds ? pieceEnd : prev.end,
            ));
          } else {
            bgWords.add(LyricWord(
              text: trailing ? '$clean ' : clean,
              start: bsStart,
              end: pieceEnd,
            ));
          }
        }
        final extracted = bgWords.isNotEmpty
            ? bgWords.map((w) => w.text).join().trim()
            : _decodeXml(bgRaw.replaceAll(tagRe, '')).trim();
        if (extracted.isNotEmpty) {
          final bStart = bgWords.isNotEmpty
              ? bgWords.first.start
              : (_parseTtmlTime(beginRe.firstMatch(bgRaw)?.group(1)) ?? pBegin);
          final bEnd = bgWords.isNotEmpty
              ? bgWords.last.end
              : (_parseTtmlTime(endRe.firstMatch(bgRaw)?.group(1)) ?? pEnd);
          final normBgWords = _normalizeWords(bgWords, bStart, bEnd);
          backingLine = LyricLine(
            time: normBgWords.isNotEmpty ? normBgWords.first.start : bStart,
            endTime: normBgWords.isNotEmpty ? normBgWords.last.end : bEnd,
            text: extracted,
            words: normBgWords,
            agent: pAgent,
            isBackground: true,
          );
        }
        pInner = pInner.replaceRange(bgMatch.start, bgMatch.end, ' ');
      }

      final spanMatches = spanRe.allMatches(pInner).toList();
      final words = <LyricWord>[];
      for (var i = 0; i < spanMatches.length; i++) {
        final sm = spanMatches[i];
        final sAttrs = sm.group(1) ?? '';
        final inner = sm.group(2) ?? '';
        if (inner.contains('<span')) continue;
        final sBegin = _parseTtmlTime(beginRe.firstMatch(sAttrs)?.group(1));
        final sEnd = _parseTtmlTime(endRe.firstMatch(sAttrs)?.group(1));
        if (sBegin == null) continue;
        final rawText = _decodeXml(inner.replaceAll(tagRe, ''));
        if (rawText.trim().isEmpty) continue;

        // Check whether whitespace follows this span before the next span
        var hasTrailingSpace = rawText.endsWith(' ') || rawText.endsWith('\n') || rawText.endsWith('\t');
        if (!hasTrailingSpace && i + 1 < spanMatches.length) {
          final gap = pInner.substring(sm.end, spanMatches[i + 1].start);
          if (gap.contains(' ') || gap.contains('\n') || gap.contains('\t')) {
            hasTrailingSpace = true;
          }
        }
        final cleanPiece = rawText.trim();
        final pieceEnd = sEnd ?? (sBegin + const Duration(milliseconds: 240));

        // Merge consecutive syllables that have no space between them into a single whole word!
        if (words.isNotEmpty && !words.last.text.endsWith(' ')) {
          final prev = words.removeLast();
          words.add(LyricWord(
            text: hasTrailingSpace ? '${prev.text}$cleanPiece ' : '${prev.text}$cleanPiece',
            start: prev.start,
            end: pieceEnd.inMilliseconds > prev.end.inMilliseconds ? pieceEnd : prev.end,
          ));
        } else {
          words.add(LyricWord(
            text: hasTrailingSpace ? '$cleanPiece ' : cleanPiece,
            start: sBegin,
            end: pieceEnd,
          ));
        }
      }
      final normWords = _normalizeWords(words, pBegin, pEnd);
      if (normWords.isNotEmpty) anyWords = true;
      final lineText = normWords.isNotEmpty
          ? normWords.map((w) => w.text).join().trim()
          : _decodeXml(pInner.replaceAll(tagRe, '')).trim();
      if (lineText.isEmpty && backingLine == null) continue;
      final resolvedText = lineText.isNotEmpty ? lineText : backingLine!.text;
      // Prefer official Apple Music translation first, then transliteration, matching Desktop!
      final rawSub = inlineTrans ??
          (pKey != null ? translationsMap[pKey] : null) ??
          inlineRoman ??
          (pKey != null ? transliterationsMap[pKey] : null);
      final cleanSub = (rawSub != null &&
              rawSub.isNotEmpty &&
              rawSub.toLowerCase() != resolvedText.toLowerCase())
          ? rawSub
          : null;
      lines.add(LyricLine(
        time: pBegin,
        endTime: pEnd ?? (normWords.isNotEmpty ? normWords.last.end : null),
        text: resolvedText,
        words: normWords,
        agent: pAgent,
        isBackground: pIsBg || lineText.isEmpty,
        backing: lineText.isNotEmpty ? backingLine : null,
        subText: cleanSub,
      ));
    }
    if (lines.isEmpty) return null;
    lines.sort((a, b) => a.time.compareTo(b.time));
    return LyricsResult(
      kind: anyWords ? LyricsSyncKind.word : LyricsSyncKind.line,
      lines: lines,
      source: source,
    );
  }

  Duration? _parseTtmlTime(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    final s = raw.trim();
    if (s.endsWith('s')) {
      final secs = double.tryParse(s.substring(0, s.length - 1));
      if (secs != null) return Duration(milliseconds: (secs * 1000).round());
    }
    final parts = s.split(':');
    if (parts.length == 2) {
      final m = int.tryParse(parts[0]) ?? 0;
      final sec = double.tryParse(parts[1]) ?? 0.0;
      return Duration(milliseconds: (m * 60000 + sec * 1000).round());
    }
    if (parts.length == 3) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      final sec = double.tryParse(parts[2]) ?? 0.0;
      return Duration(milliseconds: (h * 3600000 + m * 60000 + sec * 1000).round());
    }
    final secs = double.tryParse(s);
    return secs != null ? Duration(milliseconds: (secs * 1000).round()) : null;
  }

  String _decodeXml(String s) => s
      .replaceAll('&amp;', '&')
      .replaceAll('&apos;', "'")
      .replaceAll('&#39;', "'")
      .replaceAll('&quot;', '"')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>');

  LyricsResult? _parseLrclibObj(Map<String, dynamic> obj) {
    final syncedRaw = (obj['syncedLyrics'] ?? '').toString().trim();
    if (syncedRaw.isNotEmpty) {
      final lines = _parseLrc(syncedRaw);
      if (lines.isNotEmpty) {
        return LyricsResult(kind: LyricsSyncKind.line, lines: lines, source: 'LRCLIB');
      }
    }
    final plainRaw = (obj['plainLyrics'] ?? '').toString().trim();
    if (plainRaw.isNotEmpty) {
      return _parseLrcOrPlain(plainRaw, 'LRCLIB');
    }
    return null;
  }

  LyricsResult? _parseLrcOrPlain(String raw, String source) {
    final lrc = _parseLrc(raw);
    if (lrc.isNotEmpty) {
      final hasWords = lrc.any((l) => l.hasWordSync);
      // Fake-sync guard: if >= 2 lines all share identical timestamps & no word timings, treat as plain
      final uniqueTimes = lrc.map((l) => l.time.inMilliseconds).toSet();
      final isFakeSync = !hasWords && lrc.length >= 2 && uniqueTimes.length <= 1;
      return LyricsResult(
        kind: isFakeSync
            ? LyricsSyncKind.plain
            : (hasWords ? LyricsSyncKind.word : LyricsSyncKind.line),
        lines: lrc,
        source: source,
      );
    }
    final plain = raw
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .map((l) => LyricLine(time: Duration.zero, text: l))
        .toList();
    if (plain.isEmpty) return null;
    return LyricsResult(kind: LyricsSyncKind.plain, lines: plain, source: source);
  }

  List<LyricLine> _parseLrc(String lrc) {
    final tsRe = RegExp(r'\[(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?\]');
    final richWordRe = RegExp(r'<(\d{1,2}):(\d{2})(?:[.:](\d{1,3}))?>\s*([^<]+)');
    final agentRe = RegExp(r'\{agent:([^}]+)\}');
    final bgRe = RegExp(r'\{bg\}');
    final out = <LyricLine>[];

    Duration parseTs(String mStr, String sStr, String? fStr) {
      final mins = int.tryParse(mStr) ?? 0;
      final secs = int.tryParse(sStr) ?? 0;
      final ms = (fStr != null && fStr.isNotEmpty)
          ? (int.tryParse(fStr.padRight(3, '0').substring(0, 3)) ?? 0)
          : 0;
      return Duration(minutes: mins, seconds: secs, milliseconds: ms);
    }

    for (final raw in lrc.split('\n')) {
      final trimmed = raw.trim();
      final matches = tsRe.allMatches(trimmed).toList();
      if (matches.isEmpty) continue;
      var bodyRaw = trimmed.substring(matches.last.end).trim();
      if (bodyRaw.isEmpty) continue;

      final agentMatch = agentRe.firstMatch(bodyRaw);
      final agent = agentMatch?.group(1)?.trim();
      final isBg = bgRe.hasMatch(bodyRaw);
      bodyRaw = bodyRaw.replaceAll(agentRe, '').replaceAll(bgRe, '').trim();
      if (bodyRaw.isEmpty) continue;

      // RichSync inline word timing: <mm:ss.xx> word
      final wordMatches = richWordRe.allMatches(bodyRaw).toList();
      List<LyricWord> words = const [];
      String cleanText = bodyRaw;
      if (wordMatches.isNotEmpty) {
        final built = <LyricWord>[];
        for (var i = 0; i < wordMatches.length; i++) {
          final wm = wordMatches[i];
          final ws = parseTs(wm.group(1)!, wm.group(2)!, wm.group(3));
          final wt = (wm.group(4) ?? '').trim();
          if (wt.isEmpty) continue;
          final we = (i + 1 < wordMatches.length)
              ? parseTs(
                  wordMatches[i + 1].group(1)!,
                  wordMatches[i + 1].group(2)!,
                  wordMatches[i + 1].group(3),
                )
              : ws + const Duration(milliseconds: 480);
          built.add(LyricWord(
            text: i + 1 < wordMatches.length ? '$wt ' : wt,
            start: ws,
            end: we.inMilliseconds > ws.inMilliseconds ? we : ws + const Duration(milliseconds: 220),
          ));
        }
        if (built.isNotEmpty) {
          words = _normalizeWords(built, built.first.start, null);
          cleanText = words.map((w) => w.text).join().trim();
        }
      }

      for (final m in matches) {
        final lineTime = parseTs(m.group(1)!, m.group(2)!, m.group(3));
        out.add(LyricLine(
          time: lineTime,
          endTime: words.isNotEmpty ? words.last.end : null,
          text: cleanText,
          words: words,
          agent: agent,
          isBackground: isBg,
        ));
      }
    }
    out.sort((a, b) => a.time.compareTo(b.time));
    return out;
  }

  String _norm(String s) => s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9\u00c0-\uffff]'), '');

  static final _versionTagRe = RegExp(
    r'\b(remix|acoustic|live|stripped|unplugged|sped\s*up|slowed|reverb|nightcore|version|edit|extended|pt\.?\s*\d|part\s*\d)\b',
    caseSensitive: false,
  );
  static final _ytNoiseKeywordRe = RegExp(
    r'\b(official|video|mv|m/v|audio|lyrics?|visualizer|hd|hq|4k|remaster(?:ed)?|radio|clean|explicit|feat\.?|ft\.?|featuring)\b',
    caseSensitive: false,
  );
  static final _artistDelimiterRe = RegExp(
    r'\s*(?:,|&|×|·|•|、|;|\band\b|\bwith\b|\bfeat\.?|\bft\.?|\bfeaturing\b|\bx\b)\s*',
    caseSensitive: false,
  );

  /// Clean YouTube noise from titles WITHOUT stripping meaningful version tags
  /// (Remix, Slowed, Sped Up, Acoustic, Live, Stripped, Unplugged, Edit, Version).
  String _clean(String s) {
    var out = s.trim();
    // Strip parenthetical/bracketed noise only if it contains YouTube noise and NO version tag
    out = out.replaceAllMapped(RegExp(r'\s*([(\[])([^)\]]*)([)\]])'), (m) {
      final inner = m.group(2) ?? '';
      if (_versionTagRe.hasMatch(inner)) return m.group(0)!;
      if (_ytNoiseKeywordRe.hasMatch(inner)) return '';
      return m.group(0)!;
    });
    out = out
        .replaceAll(RegExp(r'\s*【[^】]*】'), '')
        .replaceAll(RegExp(r'\s*\|.*$'), '')
        .replaceAll(
          RegExp(r'\s*-\s*(?:official(?:\s+(?:music|lyric))?\s*(?:video|audio|visualizer)?|lyric\s+video|lyrics|audio|visualizer|mv|m/v)\s*$', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'\s+(?:feat\.|ft\.|featuring)\s+.*$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    return out;
  }

  String _stripVersionTags(String s) => s
      .replaceAll(
        RegExp(
          r'\s*[(\[](?:[^)\]]*\b(?:remix|acoustic|live|stripped|unplugged|version|edit|extended|sped\s*up|slowed|reverb|nightcore|pt\.?\s*\d|part\s*\d)\b[^)\]]*)[)\]]',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(
        RegExp(r'\s*-\s*(?:remix|acoustic|live|stripped|unplugged|sped\s*up|slowed|reverb|nightcore|edit|version).*$', caseSensitive: false),
        '',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  bool _hasRemixOrVersionTag(String s) => _versionTagRe.hasMatch(s);

  String _stripChannelSuffixes(String a) {
    var out = a.trim();
    final patterns = [
      RegExp(r'\s*-\s*Topic$', caseSensitive: false),
      RegExp(r'\s*VEVO$', caseSensitive: false),
      RegExp(r'\s+Official\s+(?:Music|Channel|Audio|Video)$', caseSensitive: false),
      RegExp(r'\s+Official$', caseSensitive: false),
      RegExp(r'\s+Music$', caseSensitive: false),
    ];
    for (final p in patterns) {
      final stripped = out.replaceFirst(p, '').trim();
      if (stripped.length >= 2) out = stripped;
    }
    return out;
  }

  String _cleanArtist(String a) {
    final stripped = _stripChannelSuffixes(a);
    final parts = stripped.split(_artistDelimiterRe).map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
    return parts.isNotEmpty ? parts.first : stripped;
  }

  List<String> _allArtistsNormalized(String raw) {
    final cleaned = _stripChannelSuffixes(raw);
    return cleaned
        .split(_artistDelimiterRe)
        .map(_norm)
        .where((a) => a.isNotEmpty)
        .toList();
  }

  List<String> _artistTokens(String raw) {
    final cleaned = _stripChannelSuffixes(raw).toLowerCase();
    return cleaned
        .split(RegExp(r'[^a-z0-9\u00c0-\uffff]+'))
        .where((t) => t.length >= 2)
        .toList();
  }

  bool _artistsOverlap(String wantArtist, String candArtist) {
    final wantList = _allArtistsNormalized(wantArtist);
    final candList = _allArtistsNormalized(candArtist);
    if (wantList.isEmpty || candList.isEmpty) return false;
    for (final wa in wantList) {
      for (final ca in candList) {
        if (wa == ca) return true;
        final minLen = wa.length < ca.length ? wa.length : ca.length;
        if (minLen >= 4 && (wa.contains(ca) || ca.contains(wa))) return true;
      }
    }
    // Token-level overlap for primary artist (e.g. "Zack Tabudlo" vs "Tabudlo", "IV of Spades" vs "IV Of Spades")
    final wantTokens = _artistTokens(wantArtist).toSet();
    final candTokens = _artistTokens(candArtist).toSet();
    if (wantTokens.isEmpty || candTokens.isEmpty) return false;
    return wantTokens.intersection(candTokens).isNotEmpty;
  }

  /// Strict candidate scoring shared across LRCLIB, lrc.red, Deezer, NetEase, QQ Music, KuGou.
  /// Returns < 45 when artist, title, or duration clearly mismatches (prevents false hits on short titles).
  int _scoreSearchCandidate({
    required String candTitle,
    required String candArtist,
    required int? candDurationSecs,
    required String wantTitle,
    required String wantArtist,
    required int? wantDurationSecs,
    bool requireStrictDuration = false,
  }) {
    if (wantDurationSecs != null && wantDurationSecs > 0) {
      if (candDurationSecs != null && candDurationSecs > 0) {
        if ((candDurationSecs - wantDurationSecs).abs() > 14) return -100;
      } else if (requireStrictDuration) {
        return -100;
      }
    } else if (requireStrictDuration) {
      return -100;
    }

    final wantNorm = _norm(wantTitle);
    final wantBase = _norm(_stripVersionTags(wantTitle));
    final candNorm = _norm(candTitle);
    final candBase = _norm(_stripVersionTags(candTitle));
    if (wantNorm.isEmpty || candNorm.isEmpty) return -100;

    int score = 0;
    if (candNorm == wantNorm) {
      score += 50;
    } else if (candBase == wantBase && wantBase.length >= 2) {
      score += 38;
    } else if (wantNorm.length >= 4 && (candNorm.contains(wantNorm) || wantNorm.contains(candNorm))) {
      score += 24;
    } else {
      return -100;
    }

    // Strict primary/collaborator artist verification: zero overlap => reject immediately!
    if (wantArtist.trim().isNotEmpty) {
      if (!_artistsOverlap(wantArtist, candArtist)) return -100;
      score += 35;
    }

    // Remix / version parity check
    final wantIsRemix = _hasRemixOrVersionTag(wantTitle);
    final candIsRemix = _hasRemixOrVersionTag(candTitle);
    if (wantIsRemix == candIsRemix) {
      score += 18;
    } else {
      score -= 16;
    }

    // Duration closeness bonus
    if (wantDurationSecs != null &&
        wantDurationSecs > 0 &&
        candDurationSecs != null &&
        candDurationSecs > 0) {
      final diff = (candDurationSecs - wantDurationSecs).abs();
      if (diff <= 3) {
        score += 16;
      } else if (diff <= 7) {
        score += 10;
      } else if (diff <= 14) {
        score += 4;
      }
    }

    return score;
  }

  final Map<String, List<String>> _translationCache = {};

  Future<List<String>> translateLines(String songId, List<LyricLine> lines, String targetLang) async {
    final key = '$songId|$targetLang|${lines.length}';
    if (_translationCache.containsKey(key)) return _translationCache[key]!;
    if (lines.isEmpty) return const [];
    try {
      // Translate in POST chunks of 20 lines so we never hit HTTP 414 URI Too Long
      // and always preserve exact 1:1 line alignment.
      const chunkSize = 20;
      final out = List<String>.filled(lines.length, '');
      final uri = Uri.https('translate.googleapis.com', '/translate_a/single', {
        'client': 'gtx',
        'sl': 'auto',
        'tl': targetLang,
        'dt': 't',
      });
      for (var start = 0; start < lines.length; start += chunkSize) {
        final end = (start + chunkSize).clamp(0, lines.length);
        final chunk = lines.sublist(start, end);
        // Only translate chunks that have non-empty text
        final joined = chunk.map((l) => l.text.replaceAll('\n', ' ').trim()).join('\n');
        if (joined.trim().isEmpty) continue;
        final resp = await _http
            .post(
              uri,
              headers: const {
                'User-Agent': _ua,
                'Content-Type': 'application/x-www-form-urlencoded; charset=utf-8',
              },
              body: {'q': joined},
            )
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode != 200) continue;
        final raw = jsonDecode(resp.body);
        if (raw is! List || raw.isEmpty || raw[0] is! List) continue;
        final buf = StringBuffer();
        for (final seg in (raw[0] as List)) {
          if (seg is List && seg.isNotEmpty && seg[0] is String) {
            buf.write(seg[0] as String);
          }
        }
        final split = buf.toString().split('\n');
        for (var j = 0; j < chunk.length && j < split.length; j++) {
          out[start + j] = split[j].trim();
        }
      }
      if (out.any((s) => s.isNotEmpty)) {
        _translationCache[key] = out;
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}
