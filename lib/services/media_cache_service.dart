import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'innertube_service.dart';
import 'lyrics_service.dart';

class MediaCacheService {
  MediaCacheService._();
  static final MediaCacheService instance = MediaCacheService._();

  static const int _maxAudioCacheBytes = 500 * 1024 * 1024; // 500 MB LRU cap (includes M4A & FLAC)
  static const int _maxLyricsFiles = 500;

  final HttpClient _http = HttpClient()
    ..connectionTimeout = const Duration(seconds: 12)
    ..idleTimeout = const Duration(seconds: 15);
  final Set<String> _inFlightAudio = {};

  Directory? _audioDir;
  Directory? _lyricsDir;

  Future<Directory> _getAudioDir() async {
    if (_audioDir != null) return _audioDir!;
    final base = await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'cadenza_audio_cache'));
    if (!await dir.exists()) await dir.create(recursive: true);
    _audioDir = dir;
    return dir;
  }

  Future<Directory> _getLyricsDir() async {
    if (_lyricsDir != null) return _lyricsDir!;
    final base = await getTemporaryDirectory();
    final dir = Directory(p.join(base.path, 'cadenza_lyrics_cache'));
    if (!await dir.exists()) await dir.create(recursive: true);
    _lyricsDir = dir;
    return dir;
  }

  String _safeName(String raw) =>
      raw.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_');

  // ==================== AUDIO CACHE ====================

  String _qualityTag(String? quality) {
    final q = (quality ?? InnerTubeService.preferredQuality).toLowerCase();
    if (q.contains('low')) return 'low';
    if (q.contains('high')) return 'high';
    return 'auto';
  }

  Future<String?> existingCachedAudio(String songId, {String? quality}) async {
    if (songId.isEmpty) return null;
    try {
      final dir = await _getAudioDir();
      final safe = _safeName(songId);
      final want = _qualityTag(quality);
      // Prefer lossless FLAC -> exact tier -> higher tier (never serve 'low' when 'high' is requested!)
      final candidates = <String>[
        '${safe}_flac.flac',
        '${safe}_$want.m4a',
        if (want != 'high') '${safe}_high.m4a',
        if (want == 'low') '${safe}_auto.m4a',
        '$safe.m4a',
      ];
      for (final name in candidates) {
        final f = File(p.join(dir.path, name));
        if (await f.exists() && await f.length() > 16 * 1024) {
          unawaited(f.setLastModified(DateTime.now()).catchError((_) => f));
          return f.path;
        }
      }
    } catch (_) {}
    return null;
  }

  void cacheStreamInBackground(String songId, ResolvedStream stream, {String? quality}) {
    if (songId.isEmpty || stream.isLocalFile || stream.url.isEmpty) return;
    final isFlac = stream.mimeType?.contains('flac') ?? false;
    final tier = isFlac ? 'flac' : _qualityTag(quality);
    final inflightKey = '$songId|$tier';
    if (_inFlightAudio.contains(inflightKey)) return;
    _inFlightAudio.add(inflightKey);
    final delay = isFlac ? const Duration(milliseconds: 600) : const Duration(seconds: 5);
    unawaited(Future<void>.delayed(delay, () => _downloadAudio(songId, stream, tier))
        .whenComplete(() {
      _inFlightAudio.remove(inflightKey);
    }));
  }

  Future<void> _downloadAudio(String songId, ResolvedStream stream, String tier) async {
    try {
      final dir = await _getAudioDir();
      final ext = tier == 'flac' ? 'flac' : 'm4a';
      final finalFile = File(p.join(dir.path, '${_safeName(songId)}_$tier.$ext'));
      if (await finalFile.exists() && await finalFile.length() > 16 * 1024) {
        return;
      }
      final tmpFile = File('${finalFile.path}.part');
      final req = await _http.getUrl(Uri.parse(stream.url));
      req.followRedirects = true;
      req.maxRedirects = 6;
      if (stream.userAgent.isNotEmpty) {
        req.headers.set(HttpHeaders.userAgentHeader, stream.userAgent);
      }
      req.headers.set(HttpHeaders.acceptHeader, '*/*');
      req.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');

      final resp = await req.close().timeout(const Duration(seconds: 25));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        await resp.drain<void>().catchError((_) {});
        return;
      }

      final expectedBytes = resp.contentLength > 0 ? resp.contentLength : (stream.contentLength ?? -1);
      final maxBytes = tier == 'flac' ? 95 * 1024 * 1024 : 40 * 1024 * 1024;
      final sink = tmpFile.openWrite();
      var written = 0;
      try {
        await for (final chunk in resp) {
          written += chunk.length;
          if (written > maxBytes) {
            await sink.close();
            if (await tmpFile.exists()) await tmpFile.delete();
            return;
          }
          sink.add(chunk);
        }
        await sink.flush();
        await sink.close();
      } catch (_) {
        await sink.close().catchError((_) {});
        if (await tmpFile.exists()) await tmpFile.delete().catchError((_) => tmpFile);
        return;
      }

      // Anti-truncation check: reject incomplete files if server declared Content-Length
      final complete = expectedBytes <= 0 || written >= (expectedBytes * 0.98).floor();
      if (complete && written > 16 * 1024) {
        if (await finalFile.exists()) await finalFile.delete().catchError((_) => finalFile);
        await tmpFile.rename(finalFile.path);
        unawaited(_enforceAudioLru());
      } else {
        if (await tmpFile.exists()) await tmpFile.delete().catchError((_) => tmpFile);
      }
    } catch (_) {}
  }

  Future<void> _enforceAudioLru() async {
    try {
      final dir = await _getAudioDir();
      final files = await dir
          .list()
          .where((e) => e is File && (e.path.endsWith('.m4a') || e.path.endsWith('.flac')))
          .cast<File>()
          .toList();
      final stats = <(File, int, DateTime)>[];
      var total = 0;
      for (final f in files) {
        final s = await f.stat();
        total += s.size;
        stats.add((f, s.size, s.modified));
      }
      if (total <= _maxAudioCacheBytes) return;
      stats.sort((a, b) => a.$3.compareTo(b.$3)); // oldest first
      for (final item in stats) {
        if (total <= _maxAudioCacheBytes * 0.8) break;
        await item.$1.delete().catchError((_) => item.$1);
        total -= item.$2;
      }
    } catch (_) {}
  }

  Future<void> clearAllCaches() async {
    try {
      final ad = await _getAudioDir();
      if (await ad.exists()) await ad.delete(recursive: true);
      _audioDir = null;
    } catch (_) {}
    try {
      final ld = await _getLyricsDir();
      if (await ld.exists()) await ld.delete(recursive: true);
      _lyricsDir = null;
    } catch (_) {}
  }

  // ==================== LYRICS CACHE (v2 with word-synced backing vocals) ====================

  LyricLine _decodeLyricLine(Map<String, dynamic> m) {
    final rawWords = (m['words'] as List<dynamic>?) ?? const [];
    final words = rawWords.whereType<Map<String, dynamic>>().map((w) {
      return LyricWord(
        text: (w['t'] as String?) ?? '',
        start: Duration(milliseconds: (w['s'] as int?) ?? 0),
        end: Duration(milliseconds: (w['e'] as int?) ?? 0),
      );
    }).toList();
    final rawBack = m['back'];
    return LyricLine(
      time: Duration(milliseconds: (m['t'] as int?) ?? 0),
      endTime: m['e'] is int ? Duration(milliseconds: m['e'] as int) : null,
      text: (m['x'] as String?) ?? '',
      words: words,
      agent: m['a'] as String?,
      isBackground: (m['bg'] as bool?) ?? false,
      backing: rawBack is Map<String, dynamic> ? _decodeLyricLine(rawBack) : null,
      subText: m['sub'] as String?,
    );
  }

  Map<String, dynamic> _encodeLyricLine(LyricLine l) => {
        't': l.time.inMilliseconds,
        if (l.endTime != null) 'e': l.endTime!.inMilliseconds,
        'x': l.text,
        if (l.agent != null) 'a': l.agent,
        if (l.isBackground) 'bg': true,
        if (l.subText != null && l.subText!.isNotEmpty) 'sub': l.subText,
        if (l.words.isNotEmpty)
          'words': l.words
              .map((w) => {
                    't': w.text,
                    's': w.start.inMilliseconds,
                    'e': w.end.inMilliseconds,
                  })
              .toList(),
        if (l.backing != null) 'back': _encodeLyricLine(l.backing!),
      };

  Future<LyricsResult?> readCachedLyrics(String cacheKey) async {
    try {
      final dir = await _getLyricsDir();
      final f = File(p.join(dir.path, '${_safeName(cacheKey)}.json'));
      if (!await f.exists()) return null;
      final raw = jsonDecode(await f.readAsString()) as Map<String, dynamic>;
      if ((raw['v'] as int?) != 3) return null;
      final kindIdx = (raw['kind'] as int?) ?? 1;
      final kind = LyricsSyncKind.values[kindIdx.clamp(0, LyricsSyncKind.values.length - 1)];
      final source = (raw['source'] as String?) ?? 'Cached';
      final rawLines = (raw['lines'] as List<dynamic>?) ?? const [];
      final lines = rawLines.whereType<Map<String, dynamic>>().map(_decodeLyricLine).toList();
      if (lines.isEmpty) return null;
      return LyricsResult(kind: kind, lines: lines, source: source);
    } catch (_) {
      return null;
    }
  }

  void writeCachedLyrics(String cacheKey, LyricsResult result) {
    if (result.lines.isEmpty) return;
    unawaited(_writeLyricsAsync(cacheKey, result));
  }

  Future<void> _writeLyricsAsync(String cacheKey, LyricsResult result) async {
    try {
      final dir = await _getLyricsDir();
      final f = File(p.join(dir.path, '${_safeName(cacheKey)}.json'));
      final payload = {
        'v': 3,
        'kind': result.kind.index,
        'source': result.source,
        'lines': result.lines.map(_encodeLyricLine).toList(),
      };
      await f.writeAsString(jsonEncode(payload));
      // Lightweight LRU cap
      final files = await dir.list().where((e) => e is File).cast<File>().toList();
      if (files.length > _maxLyricsFiles) {
        final withTime = <(File, DateTime)>[];
        for (final file in files) {
          withTime.add((file, (await file.stat()).modified));
        }
        withTime.sort((a, b) => a.$2.compareTo(b.$2));
        for (var i = 0; i < withTime.length - (_maxLyricsFiles - 50); i++) {
          await withTime[i].$1.delete().catchError((_) => withTime[i].$1);
        }
      }
    } catch (_) {}
  }
}
