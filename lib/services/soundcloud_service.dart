import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/song.dart';
import 'innertube_service.dart';

class SoundCloudService {
  static bool fallbackEnabled = true;

  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/134.0.0.0 Safari/537.36';

  static final RegExp _scriptRe =
      RegExp(r'https://a-v2\.sndcdn\.com/assets/[0-9]+-[a-zA-Z0-9]+\.js');
  static final RegExp _cidRe =
      RegExp(r'''client_id\s*[:=]\s*["']?([a-zA-Z0-9]{20,40})["']?''');

  final http.Client _http = http.Client();
  String? _clientId;

  Future<String?> _ensureClientId({bool forceRefresh = false}) async {
    if (!forceRefresh && _clientId != null && _clientId!.isNotEmpty) {
      return _clientId;
    }
    try {
      final resp = await _http
          .get(Uri.parse('https://soundcloud.com'), headers: const {'User-Agent': _ua})
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;

      final scripts = _scriptRe.allMatches(resp.body).map((m) => m.group(0)!).toList().reversed;
      for (final scriptUrl in scripts.take(6)) {
        try {
          final jsResp = await _http
              .get(Uri.parse(scriptUrl), headers: const {'User-Agent': _ua})
              .timeout(const Duration(seconds: 8));
          if (jsResp.statusCode != 200) continue;
          final m = _cidRe.firstMatch(jsResp.body);
          if (m != null && m.group(1) != null) {
            _clientId = m.group(1)!;
            return _clientId;
          }
        } catch (_) {}
      }
    } catch (_) {}
    return null;
  }

  /// Resolves a matching full-length progressive MP3 or HLS stream on SoundCloud for [song].
  /// Automatically retries with title-only + relaxed fuzzy matching for meme/indie/UGC tracks.
  Future<ResolvedStream?> resolveFallback(SongItem song) async {
    if (!fallbackEnabled) return null;
    final rawTitle = song.title.trim();
    if (rawTitle.isEmpty) return null;
    final cleanTitle = _stripNoiseTags(rawTitle);
    final cleanArtist = _cleanArtist(song.artist);

    // Build ordered query chain: (query, relaxedTitleOnly)
    final queries = <(String, bool)>[];
    final seenQueries = <String>{};
    void addQuery(String q, bool relaxed) {
      final trimmed = q.trim();
      if (trimmed.isEmpty) return;
      final key = trimmed.toLowerCase();
      if (seenQueries.add(key)) {
        queries.add((trimmed, relaxed));
      }
    }

    if (cleanArtist.isNotEmpty) {
      addQuery('$cleanArtist ${cleanTitle.isNotEmpty ? cleanTitle : rawTitle}', false);
    }
    if (cleanTitle.isNotEmpty) {
      addQuery(cleanTitle, true);
    }
    addQuery(rawTitle, true);

    for (final (query, relaxed) in queries) {
      final hit = await _searchAndResolve(query, song, relaxed: relaxed);
      if (hit != null) return hit;
    }
    return null;
  }

  Future<ResolvedStream?> _searchAndResolve(
    String query,
    SongItem song, {
    required bool relaxed,
  }) async {
    for (var attempt = 0; attempt < 2; attempt++) {
      final cid = await _ensureClientId(forceRefresh: attempt > 0);
      if (cid == null || cid.isEmpty) return null;

      final searchUri = Uri.parse('https://api-v2.soundcloud.com/search/tracks').replace(
        queryParameters: {
          'q': query,
          'client_id': cid,
          'limit': '15',
          'offset': '0',
        },
      );

      http.Response resp;
      try {
        resp = await _http
            .get(searchUri, headers: const {'User-Agent': _ua})
            .timeout(const Duration(seconds: 10));
      } catch (_) {
        return null;
      }

      if (resp.statusCode == 401 || resp.statusCode == 403) {
        continue; // refresh client_id once
      }
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;

      try {
        final body = jsonDecode(resp.body) as Map<String, dynamic>;
        final collection = (body['collection'] as List<dynamic>?) ?? const [];
        final picked = _pickBestTranscode(collection, song, relaxed: relaxed);
        if (picked == null) return null;

        final sep = picked.url.contains('?') ? '&' : '?';
        final resolveResp = await _http
            .get(Uri.parse('${picked.url}${sep}client_id=$cid'), headers: const {'User-Agent': _ua})
            .timeout(const Duration(seconds: 10));
        if (resolveResp.statusCode < 200 || resolveResp.statusCode >= 300) return null;

        final resolved = jsonDecode(resolveResp.body) as Map<String, dynamic>;
        final streamUrl = (resolved['url'] ?? '').toString();
        if (streamUrl.isEmpty) return null;
        return ResolvedStream(
          url: streamUrl,
          userAgent: _ua,
          mimeType: picked.isHls ? 'application/vnd.apple.mpegurl' : picked.mimeType,
        );
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  ({String url, bool isHls, String mimeType})? _pickBestTranscode(
    List<dynamic> items,
    SongItem song, {
    required bool relaxed,
  }) {
    final wantTitleRaw = _normalize(song.title);
    final wantTitleClean = _normalize(_stripNoiseTags(song.title));
    final wantTitle = wantTitleClean.isNotEmpty ? wantTitleClean : wantTitleRaw;
    final wantArtist = _normalize(_cleanArtist(song.artist));
    final wantDur = (song.durationSecs != null && song.durationSecs! > 0)
        ? song.durationSecs!.toDouble()
        : null;

    final minScore = relaxed ? 30 : 40;
    int bestScore = -999;
    ({String url, bool isHls, String mimeType})? best;

    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final media = raw['media'];
      if (media is! Map<String, dynamic>) continue;
      final transcodings = media['transcodings'];
      if (transcodings is! List) continue;

      ({String url, bool isHls, String mimeType})? chosen;
      ({String url, bool isHls, String mimeType})? hlsPreferred;
      ({String url, bool isHls, String mimeType})? hlsAny;
      for (final tr in transcodings) {
        if (tr is! Map<String, dynamic>) continue;
        final fmt = tr['format'];
        final proto = (fmt is Map<String, dynamic>) ? (fmt['protocol'] ?? '').toString() : '';
        final mime = (fmt is Map<String, dynamic>) ? (fmt['mime_type'] ?? '').toString() : '';
        final snipped = tr['snipped'] == true;
        final url = (tr['url'] ?? '').toString();
        if (snipped || url.isEmpty) continue;
        if (proto == 'progressive') {
          chosen = (
            url: url,
            isHls: false,
            mimeType: mime.isNotEmpty ? mime.split(';').first.trim() : 'audio/mpeg',
          );
          break;
        }
        if (proto == 'hls') {
          final entry = (
            url: url,
            isHls: true,
            mimeType: mime.isNotEmpty ? mime.split(';').first.trim() : 'application/vnd.apple.mpegurl',
          );
          if (mime.contains('mp4') || mime.contains('mpeg')) {
            hlsPreferred ??= entry;
          } else {
            hlsAny ??= entry;
          }
        }
      }
      chosen ??= hlsPreferred ?? hlsAny;
      if (chosen == null) continue;

      final candTitle = (raw['title'] ?? '').toString();
      final user = raw['user'];
      final candArtist = (user is Map<String, dynamic>) ? (user['username'] ?? '').toString() : '';
      final durMs = ((raw['full_duration'] ?? raw['duration']) as num?)?.toInt() ?? 0;
      final durSecs = durMs > 0 ? durMs / 1000.0 : null;

      // Skip 30-second Go+ previews when real track is >= 60s
      if (wantDur != null && durSecs != null && wantDur >= 60.0 && durSecs <= 35.0) {
        continue;
      }
      // Hard-reject sped-up, slowed, nightcore, remix, cover, karaoke, 8D uploads unless explicitly requested
      if (_hasUnwantedVariant(song.title, candTitle)) {
        continue;
      }
      // Reject wild duration mismatches (e.g. sped-up / slowed edits are typically 20-45s shorter/longer)
      if (wantDur != null && durSecs != null && wantDur >= 60.0 && (durSecs - wantDur).abs() > 22.0) {
        continue;
      }

      final ct = _normalize(candTitle);
      final ca = _normalize(candArtist);
      final combined = '$ca $ct';

      var score = 0;
      if (ct == wantTitle || ct == wantTitleRaw) {
        score += 90;
      } else if (ct.contains(wantTitle) ||
          (wantTitle.length >= 4 && wantTitle.contains(ct)) ||
          (wantTitleRaw.isNotEmpty && ct.contains(wantTitleRaw))) {
        score += 60;
      } else {
        final words = wantTitle.split(' ').where((w) => w.length >= 2).toList();
        final hits = words.where((w) => ct.contains(w) || combined.contains(w)).length;
        if (words.isEmpty) continue;
        final ratio = hits / words.length;
        if (ratio >= 0.75) {
          score += 50;
        } else if (ratio >= 0.50) {
          score += 35;
        } else {
          continue;
        }
      }

      if (wantArtist.isNotEmpty) {
        final primary = wantArtist.split(' ').first;
        if (ca.contains(wantArtist) || wantArtist.contains(ca) || combined.contains(wantArtist)) {
          score += 45;
        } else if (primary.length >= 3 && combined.contains(primary)) {
          score += 25;
        }
      }

      for (final bad in const [
        'remix',
        'slowed',
        'reverb',
        'nightcore',
        'sped up',
        'instrumental',
        'karaoke',
        'cover',
        'live',
      ]) {
        if (ct.contains(bad) && !wantTitleRaw.contains(bad)) {
          score -= 35;
        }
      }

      if (wantDur != null && durSecs != null) {
        final diff = (wantDur - durSecs).abs();
        if (diff <= 8.0) {
          score += 25;
        } else if (diff <= 20.0) {
          score += 10;
        } else if (diff > 60.0) {
          score -= 25;
        }
      }

      if (score >= minScore && score > bestScore) {
        bestScore = score;
        best = chosen;
      }
    }

    return best;
  }

  bool _hasUnwantedVariant(String wantTitle, String candTitle) {
    final w = wantTitle.toLowerCase();
    final c = candTitle.toLowerCase();
    const tags = [
      'sped up', 'speed up', 'speedup', 'nightcore', 'slowed', 'reverb',
      '8d', 'pitched', 'tiktok', 'remix', 'mashup', 'cover', 'karaoke',
      'instrumental', 'chipmunk', 'bass boosted', 'lo-fi', 'lofi',
    ];
    for (final tag in tags) {
      if (c.contains(tag) && !w.contains(tag)) return true;
    }
    return false;
  }

  String _stripNoiseTags(String s) {
    return s
        .replaceAll(
          RegExp(
            r'\s*[\(\[](?:official\s*(?:music\s*)?(?:video|audio|visualizer|lyric\s*video)?|lyrics?|audio|hd|hq|4k|meme|full\s*version|explicit|clean)[^\)\]]*[\)\]]',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  String _cleanArtist(String s) {
    return s
        .replaceAll(RegExp(r'\s*-\s*topic$', caseSensitive: false), '')
        .replaceAll(RegExp(r'\bvevo$', caseSensitive: false), '')
        .trim();
  }

  String _normalize(String s) {
    // Strip apostrophes/smart quotes first so "It's" -> "its" matches "Its"
    final lower = s.toLowerCase().replaceAll(RegExp(r"['’`]"), '');
    final cleaned = lower.replaceAll(RegExp(r'[^a-z0-9\u00c0-\uffff]+'), ' ').trim();
    return cleaned;
  }
}
