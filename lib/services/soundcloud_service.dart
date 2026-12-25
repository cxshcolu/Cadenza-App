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

  /// Resolves a matching full-length progressive MP3 stream on SoundCloud for [song].
  Future<ResolvedStream?> resolveFallback(SongItem song) async {
    if (!fallbackEnabled) return null;
    final title = song.title.trim();
    if (title.isEmpty) return null;
    final artist = song.artist.trim();
    final query = artist.isEmpty ? title : '$artist $title';

    for (var attempt = 0; attempt < 2; attempt++) {
      final cid = await _ensureClientId(forceRefresh: attempt > 0);
      if (cid == null || cid.isEmpty) return null;

      final searchUri = Uri.parse('https://api-v2.soundcloud.com/search/tracks').replace(
        queryParameters: {
          'q': query,
          'client_id': cid,
          'limit': '10',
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
        final bestUrl = _pickBestTranscodeUrl(collection, song);
        if (bestUrl == null) return null;

        final sep = bestUrl.contains('?') ? '&' : '?';
        final resolveResp = await _http
            .get(Uri.parse('$bestUrl${sep}client_id=$cid'), headers: const {'User-Agent': _ua})
            .timeout(const Duration(seconds: 10));
        if (resolveResp.statusCode < 200 || resolveResp.statusCode >= 300) return null;

        final resolved = jsonDecode(resolveResp.body) as Map<String, dynamic>;
        final streamUrl = (resolved['url'] ?? '').toString();
        if (streamUrl.isEmpty) return null;
        return ResolvedStream(url: streamUrl, userAgent: _ua);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  String? _pickBestTranscodeUrl(List<dynamic> items, SongItem song) {
    final wantTitle = _normalize(song.title);
    final wantArtist = _normalize(song.artist);
    final wantDur = (song.durationSecs != null && song.durationSecs! > 0)
        ? song.durationSecs!.toDouble()
        : null;

    int bestScore = -999;
    String? bestUrl;

    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final media = raw['media'];
      if (media is! Map<String, dynamic>) continue;
      final transcodings = media['transcodings'];
      if (transcodings is! List) continue;

      String? transcodeUrl;
      for (final tr in transcodings) {
        if (tr is! Map<String, dynamic>) continue;
        final fmt = tr['format'];
        final proto = (fmt is Map<String, dynamic>) ? (fmt['protocol'] ?? '').toString() : '';
        final snipped = tr['snipped'] == true;
        final url = (tr['url'] ?? '').toString();
        if (proto == 'progressive' && !snipped && url.isNotEmpty) {
          transcodeUrl = url;
          break;
        }
      }
      if (transcodeUrl == null) continue;

      final candTitle = (raw['title'] ?? '').toString();
      final user = raw['user'];
      final candArtist = (user is Map<String, dynamic>) ? (user['username'] ?? '').toString() : '';
      final durMs = ((raw['full_duration'] ?? raw['duration']) as num?)?.toInt() ?? 0;
      final durSecs = durMs > 0 ? durMs / 1000.0 : null;

      // Skip 30-second Go+ previews when real track is >= 60s
      if (wantDur != null && durSecs != null && wantDur >= 60.0 && durSecs <= 35.0) {
        continue;
      }

      final ct = _normalize(candTitle);
      final ca = _normalize(candArtist);
      final combined = '$ca $ct';

      var score = 0;
      if (ct == wantTitle) {
        score += 90;
      } else if (ct.contains(wantTitle) || (wantTitle.length >= 5 && wantTitle.contains(ct))) {
        score += 55;
      } else {
        final words = wantTitle.split(' ').where((w) => w.length >= 2).toList();
        final hits = words.where(combined.contains).length;
        if (words.isEmpty || hits * 2 < words.length) continue;
        score += 25;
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
        if (ct.contains(bad) && !wantTitle.contains(bad)) {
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

      if (score >= 40 && score > bestScore) {
        bestScore = score;
        bestUrl = transcodeUrl;
      }
    }

    return bestUrl;
  }

  String _normalize(String s) {
    final lower = s.toLowerCase();
    final cleaned = lower.replaceAll(RegExp(r'[^a-z0-9\u00c0-\uffff]+'), ' ').trim();
    return cleaned;
  }
}
