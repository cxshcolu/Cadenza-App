import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import '../models/song.dart';
import 'innertube_service.dart';

const _codecChannel = MethodChannel('com.cxshcolu.cadenza/audio_fx');

class LosslessService {
  static const _instances = <String>[
    'https://eu-central.monochrome.tf',
    'https://us-west.monochrome.tf',
    'https://arran.monochrome.tf',
    'https://api.monochrome.tf',
  ];
  static const _ua = 'Cadenza/1.0 (+https://github.com/cxshcolu/Cadenza-App)';

  final http.Client _http = http.Client();
  final Map<String, DateTime> _cooldownUntil = {};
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

  String _cleanTitle(String raw) => raw
      .replaceAll(RegExp(r'\s*[\(\[](?:official|audio|video|lyric|lyrics|visualizer|hd|4k|explicit|clean)[^)\]]*[\)\]]', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  String _cleanArtist(String raw) => raw
      .split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?|x|×|•)\s*', caseSensitive: false))
      .first
      .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
      .trim();

  Future<ResolvedStream?> resolveFlac(SongItem song) async {
    if (!await supportsFlacCodec()) return null;
    final title = _cleanTitle(song.title);
    final artist = _cleanArtist(song.artist);
    if (title.isEmpty) return null;

    final now = DateTime.now();
    for (final base in _instances) {
      final cd = _cooldownUntil[base];
      if (cd != null && now.isBefore(cd)) continue;

      try {
        final searchUri = Uri.parse('$base/search/').replace(queryParameters: {
          's': '$artist $title'.trim(),
        });
        final searchResp = await _http
            .get(searchUri, headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
            .timeout(const Duration(milliseconds: 2200));
        if (searchResp.statusCode != 200) {
          _cooldownUntil[base] = now.add(const Duration(minutes: 10));
          continue;
        }
        final sj = jsonDecode(searchResp.body);
        final items = _extractTracks(sj);
        final matchId = _pickBestTrackId(items, title, artist, song.durationSecs);
        if (matchId == null) continue;

        final trackUri = Uri.parse('$base/track/').replace(queryParameters: {
          'id': matchId,
          'quality': 'LOSSLESS',
        });
        final trackResp = await _http
            .get(trackUri, headers: const {'User-Agent': _ua, 'Accept': 'application/json'})
            .timeout(const Duration(milliseconds: 2200));
        if (trackResp.statusCode != 200) continue;

        final tj = jsonDecode(trackResp.body);
        final streamUrl = _extractStreamUrl(tj);
        if (streamUrl == null || streamUrl.isEmpty) continue;

        // Pre-flight probe: verify `fLaC` magic header in first 42 bytes
        if (await _verifyFlacHeader(streamUrl)) {
          return ResolvedStream(
            url: streamUrl,
            userAgent: _ua,
            mimeType: 'audio/flac',
          );
        }
      } catch (_) {
        _cooldownUntil[base] = now.add(const Duration(minutes: 10));
      }
    }
    return null;
  }

  List<Map<String, dynamic>> _extractTracks(dynamic json) {
    if (json is Map) {
      final data = json['data'];
      if (data is Map && data['items'] is List) {
        return (data['items'] as List).whereType<Map<String, dynamic>>().toList();
      }
      if (json['items'] is List) {
        return (json['items'] as List).whereType<Map<String, dynamic>>().toList();
      }
    }
    return const [];
  }

  String? _pickBestTrackId(
    List<Map<String, dynamic>> items,
    String title,
    String artist,
    int? durationSecs,
  ) {
    final wantT = title.toLowerCase();
    final wantA = artist.toLowerCase();
    for (final it in items.take(8)) {
      final id = it['id']?.toString();
      if (id == null || id.isEmpty) continue;
      final t = (it['title'] ?? '').toString().toLowerCase();
      final aObj = it['artist'];
      final a = (aObj is Map ? (aObj['name'] ?? '') : (it['artistName'] ?? '')).toString().toLowerCase();
      final dur = (it['duration'] as num?)?.toInt();

      final titleOk = t.contains(wantT) || wantT.contains(t);
      final artistOk = wantA.isEmpty || a.contains(wantA) || wantA.contains(a);
      final durOk = durationSecs == null || dur == null || (dur - durationSecs).abs() <= 6;
      if (titleOk && artistOk && durOk) return id;
    }
    return null;
  }

  String? _extractStreamUrl(dynamic json) {
    if (json is Map) {
      for (final k in const ['OriginalTrackUrl', 'originalTrackUrl', 'url', 'streamUrl']) {
        final v = json[k];
        if (v is String && v.startsWith('http')) return v;
      }
      final data = json['data'];
      if (data is Map) {
        final nested = _extractStreamUrl(data);
        if (nested != null) return nested;
        final manifest = data['manifest'];
        if (manifest is String && manifest.isNotEmpty) {
          try {
            final decoded = utf8.decode(base64Decode(manifest));
            final mj = jsonDecode(decoded);
            if (mj is Map && mj['urls'] is List && (mj['urls'] as List).isNotEmpty) {
              final u = (mj['urls'] as List).first?.toString();
              if (u != null && u.startsWith('http')) return u;
            }
          } catch (_) {}
        }
      }
    } else if (json is List) {
      for (final e in json) {
        final u = _extractStreamUrl(e);
        if (u != null) return u;
      }
    }
    return null;
  }

  Future<bool> _verifyFlacHeader(String url) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 3);
    try {
      final req = await client.getUrl(Uri.parse(url));
      req.headers.set(HttpHeaders.userAgentHeader, _ua);
      req.headers.set(HttpHeaders.rangeHeader, 'bytes=0-41');
      final resp = await req.close().timeout(const Duration(seconds: 3));
      if (resp.statusCode != 200 && resp.statusCode != 206) {
        await resp.drain<void>().catchError((_) {});
        return false;
      }
      final bytes = <int>[];
      await for (final chunk in resp) {
        bytes.addAll(chunk);
        if (bytes.length >= 4) break;
      }
      // Verify "fLaC" magic bytes
      return bytes.length >= 4 &&
          bytes[0] == 0x66 &&
          bytes[1] == 0x4C &&
          bytes[2] == 0x61 &&
          bytes[3] == 0x43;
    } catch (_) {
      return false;
    } finally {
      client.close(force: true);
    }
  }
}
