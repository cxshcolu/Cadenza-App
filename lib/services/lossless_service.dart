import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import 'innertube_service.dart';

const _codecChannel = MethodChannel('com.cxshcolu.cadenza/audio_fx');

class LosslessService {
  static const _server = 'https://conductor.monochrome.st';
  static const _challengeUrl = 'https://monochrome.st/challenge';
  static const _sessionUrl = 'https://conductor.monochrome.st/session';
  static const _ua = 'Cadenza/1.1 (+https://github.com/cxshcolu/Cadenza-App)';

  static bool studioOnly = false;
  static int providerWaitSecs = 8;

  static String? _session;
  static int _sessionExpires = 0;

  static bool get isSessionActive {
    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    return _session != null && _session!.isNotEmpty && _sessionExpires > now + 30;
  }

  static Future<void> loadSavedSession() async {
    final p = await SharedPreferences.getInstance();
    _session = p.getString('al_mono_session');
    _sessionExpires = p.getInt('al_mono_exp') ?? 0;
  }

  static Future<bool> verifyWithUser() async {
    if (!Platform.isAndroid) return false;
    try {
      final token = await _codecChannel.invokeMethod<String>(
        'verifyLossless',
        {'url': _challengeUrl},
      );
      if (token == null || token.trim().isEmpty) return false;
      final resp = await http
          .post(
            Uri.parse(_sessionUrl),
            headers: const {
              'User-Agent': _ua,
              'Accept': 'application/json',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({'token': token.trim()}),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return false;
      final root = jsonDecode(resp.body);
      if (root is! Map) return false;
      final value = (root['session'] ?? '').toString();
      final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final expRaw = (root['expires'] as num?)?.toInt();
      final exp = (value.isNotEmpty && expRaw != null && expRaw > now)
          ? expRaw
          : (now + 40 * 60);
      _session = value;
      _sessionExpires = exp;
      final p = await SharedPreferences.getInstance();
      await p.setString('al_mono_session', value);
      await p.setInt('al_mono_exp', exp);
      return true;
    } catch (_) {
      return false;
    }
  }

  final http.Client _http = http.Client();
  bool? _flacSupported;

  Future<bool> supportsFlacCodec() async {
    if (_flacSupported != null) return _flacSupported!;
    if (!Platform.isAndroid) {
      _flacSupported = true;
      return true;
    }
    try {
      final ok = await _codecChannel.invokeMethod<bool>('supportsCodec', {'mime': 'audio/flac'});
      _flacSupported = ok ?? true;
    } catch (_) {
      _flacSupported = true;
    }
    return _flacSupported!;
  }

  String _cleanTitle(String raw) {
    var out = raw.replaceAll(
      RegExp(
        r'\s*[\(\[](?:official|audio|video|lyric|lyrics|visualizer|hd|4k|explicit|clean)[^)\]]*[\)\]]',
        caseSensitive: false,
      ),
      '',
    );
    if (studioOnly) {
      out = out.replaceAll(
        RegExp(r'\s*[\(\[](?:live|acoustic|remix)[^)\]]*[\)\]]', caseSensitive: false),
        '',
      );
    }
    return out.replaceAll(RegExp(r'\s+'), ' ').trim();
  }

  String _cleanArtist(String raw) => raw
      .split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?|x|×|•)\s*', caseSensitive: false))
      .first
      .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
      .trim();

  Uri _withSession(Uri uri) {
    if (!isSessionActive) return uri;
    final qp = Map<String, String>.from(uri.queryParameters);
    qp['s'] = _session!;
    return uri.replace(queryParameters: qp);
  }

  Future<ResolvedStream?> resolveFlac(SongItem song) async {
    if (!await supportsFlacCodec()) return null;
    if (_session == null) {
      await loadSavedSession();
    }
    final title = _cleanTitle(song.title);
    final artist = _cleanArtist(song.artist);
    if (title.isEmpty) return null;

    final perReqMs = (providerWaitSecs.clamp(4, 15) * 1000 ~/ 2).clamp(2000, 7500);
    final reqTimeout = Duration(milliseconds: perReqMs);

    try {
      var searchUri = _withSession(
        Uri.parse('$_server/catalog/search/tracks').replace(queryParameters: {
          'q': '$artist $title'.trim(),
          'limit': '8',
        }),
      );
      var searchResp = await _http
          .get(searchUri, headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
          .timeout(reqTimeout);
      if (searchResp.statusCode == 401) {
        final ok = await verifyWithUser();
        if (!ok) return null;
        searchUri = _withSession(searchUri);
        searchResp = await _http
            .get(searchUri, headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
            .timeout(reqTimeout);
      }
      if (searchResp.statusCode != 200) return null;

      final sj = jsonDecode(searchResp.body);
      final items = (sj is Map && sj['tracks'] is List)
          ? (sj['tracks'] as List).whereType<Map<String, dynamic>>().toList()
          : const <Map<String, dynamic>>[];
      final matchId = _pickBestTrackId(items, title, artist, song.durationSecs);
      if (matchId == null) return null;

      String? failedRid;
      for (var attempt = 0; attempt < 3; attempt++) {
        final qp = <String, String>{'q': 'lossless'};
        if (failedRid != null && failedRid.isNotEmpty) {
          qp['failed'] = failedRid;
        }
        var playUri = _withSession(
          Uri.parse('$_server/v2/play/${Uri.encodeComponent(matchId)}').replace(queryParameters: qp),
        );
        var playResp = await _http
            .get(playUri, headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
            .timeout(reqTimeout);
        if (playResp.statusCode == 401) {
          final ok = await verifyWithUser();
          if (!ok) return null;
          playUri = _withSession(playUri);
          playResp = await _http
              .get(playUri, headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
              .timeout(reqTimeout);
        }
        if (playResp.statusCode != 200) return null;

        final pj = jsonDecode(playResp.body);
        if (pj is! Map) return null;
        final rawUrl = (pj['url'] ?? '').toString();
        if (rawUrl.isEmpty) return null;
        final audioUrl = rawUrl.startsWith('http')
            ? rawUrl
            : '$_server/${rawUrl.replaceFirst(RegExp(r'^/+'), '')}';
        final rid = pj['rid']?.toString();

        final t0 = DateTime.now();
        final info = await _probeFlacHead(audioUrl);
        final elapsedMs = DateTime.now().difference(t0).inMilliseconds;

        if (info != null) {
          if (rid != null && rid.isNotEmpty) {
            unawaited(_reportPlay(rid, ok: true, ms: elapsedMs, lossless: true));
          }
          final hiRes = info.$1 > 16 || info.$2 > 48000;
          return ResolvedStream(
            url: audioUrl,
            userAgent: _ua,
            mimeType: hiRes ? 'audio/flac;hires' : 'audio/flac',
          );
        }
        if (rid != null && rid.isNotEmpty) {
          unawaited(_reportPlay(rid, ok: false, ms: elapsedMs, lossless: false));
          failedRid = rid;
        } else {
          break;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<void> _reportPlay(String rid, {required bool ok, required int ms, required bool lossless}) async {
    try {
      await _http
          .post(
            Uri.parse('$_server/v2/report/${Uri.encodeComponent(rid)}'),
            headers: const {'User-Agent': _ua, 'Content-Type': 'text/plain'},
            body: jsonEncode({'ok': ok, 'ms': ms, 'lossless': lossless}),
          )
          .timeout(const Duration(seconds: 4));
    } catch (_) {}
  }

  String? _pickBestTrackId(
    List<Map<String, dynamic>> items,
    String title,
    String artist,
    int? durationSecs,
  ) {
    final wantT = title.toLowerCase();
    final wantA = artist.toLowerCase();
    int bestScore = 54;
    String? bestId;

    for (final it in items.take(10)) {
      if (it['playable'] == false) continue;
      final id = (it['trackId'] ?? it['id'])?.toString();
      if (id == null || id.isEmpty) continue;
      final t = (it['title'] ?? '').toString().toLowerCase();
      if (studioOnly && (t.contains('live') || t.contains('remix') || t.contains('karaoke'))) {
        continue;
      }
      // Hard-reject sped-up / slowed / nightcore / 8D / reverb variants unless requested in original title
      const variantTags = [
        'sped up', 'speed up', 'speedup', 'nightcore', 'slowed', 'reverb',
        '8d', 'pitched', 'tiktok', 'chipmunk', 'bass boosted', 'karaoke', 'instrumental',
      ];
      var badVariant = false;
      for (final tag in variantTags) {
        if (t.contains(tag) && !wantT.contains(tag)) {
          badVariant = true;
          break;
        }
      }
      if (badVariant) continue;
      var a = '';
      if (it['artistNames'] is List) {
        a = (it['artistNames'] as List).join(', ').toLowerCase();
      } else if (it['artists'] is List) {
        a = (it['artists'] as List)
            .whereType<Map>()
            .map((m) => (m['displayName'] ?? m['name'] ?? '').toString())
            .join(', ')
            .toLowerCase();
      }
      final rawDur = (it['duration'] as num?)?.toInt();
      final durS = rawDur == null ? null : (rawDur > 10000 ? rawDur ~/ 1000 : rawDur);

      var score = 0;
      if (t == wantT) {
        score += 60;
      } else if (t.contains(wantT) || wantT.contains(t)) {
        score += 35;
      }
      if (wantA.isNotEmpty && (a.contains(wantA) || wantA.contains(a))) {
        score += 40;
      }
      if (durationSecs != null && durS != null) {
        final diff = (durS - durationSecs).abs();
        if (diff <= 5) {
          score += 20;
        } else if (diff > 20) {
          score -= 35;
        }
      }
      if (score > bestScore) {
        bestScore = score;
        bestId = id;
      }
    }
    return bestId;
  }

  Future<(int, int)?> _probeFlacHead(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.userAgentHeader, _ua);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-41');
      final resp = await req.close().timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        await resp.drain<void>().catchError((_) {});
        return null;
      }
      final ct = (resp.headers.contentType?.mimeType ?? '').toLowerCase();
      final bytes = <int>[];
      await for (final chunk in resp.timeout(const Duration(seconds: 4))) {
        bytes.addAll(chunk);
        if (bytes.length >= 26) break;
      }
      if (bytes.length < 4 ||
          bytes[0] != 0x66 ||
          bytes[1] != 0x4C ||
          bytes[2] != 0x61 ||
          bytes[3] != 0x43) {
        // Some CDN proxies return valid FLAC audio without matching range offset 0; trust explicit audio/flac content-type
        if (ct.contains('flac')) return (16, 44100);
        return null;
      }
      if (bytes.length < 26) return (16, 44100);
      final sr = (bytes[18] << 12) | (bytes[19] << 4) | (bytes[20] >> 4);
      final bits = (((bytes[20] & 0x01) << 4) | (bytes[21] >> 4)) + 1;
      if (sr >= 8000 && sr <= 768000 && bits >= 8 && bits <= 32) {
        return (bits, sr);
      }
      return (16, 44100);
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
