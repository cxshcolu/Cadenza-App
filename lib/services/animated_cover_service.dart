import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import '../models/song.dart';

class _CanvasPair {
  final String? tall;
  final String? square;
  final DateTime cachedAt;

  const _CanvasPair({this.tall, this.square, required this.cachedAt});

  bool get hasAny => (tall != null && tall!.isNotEmpty) || (square != null && square!.isNotEmpty);

  String? pick({required bool preferTall}) =>
      preferTall ? (tall ?? square) : (square ?? tall);
}

class AnimatedCoverService {
  AnimatedCoverService._();
  static final AnimatedCoverService instance = AnimatedCoverService._();

  static const _fallbackAppleToken =
      'eyJ0eXAiOiJKV1QiLCJhbGciOiJFUzI1NiIsImtpZCI6IldlYlBsYXlLaWQifQ.eyJpc3MiOiJBTVBXZWJQbGF5IiwiaWF0IjoxNzkwODk0NTM2LCJleHAiOjE3OTY5NDI1MzYsInJvb3RfaHR0cHNfb3JpZ2luIjpbImFwcGxlLmNvbSJdfQ.VPhwMsGxew0uPgpC1HvhCyQmaWNI5AmJsCxSRT3NFlbF79Gtfdg2O1r-QZv6Gbj7lzYtCSxsmcVDbWA9ujHsHA';
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36';
  static const _tidalInstances = [
    'https://eu-central.monochrome.tf/',
    'https://us-west.monochrome.tf/',
    'https://arran.monochrome.tf/',
    'https://api.monochrome.tf/',
  ];

  final http.Client _http = http.Client();
  final Map<String, _CanvasPair> _cache = {};
  bool _diskLoaded = false;
  Timer? _flushTimer;
  String _appleToken = _fallbackAppleToken;
  int _appleTokenExpiresSec = 0;
  DateTime _tokenRefreshedAt = DateTime.fromMillisecondsSinceEpoch(0);
  Future<bool>? _refreshingToken;

  // Persistent pre-warmed VideoPlayerController so animated covers play throughout the song
  // and appear instantly on frame 0 when maximizing the Full Player!
  final ValueNotifier<int> controllerVersion = ValueNotifier<int>(0);
  String? _activeSongId;
  bool _activePreferTall = true;
  VideoPlayerController? _activeCtrl;
  bool _activeReady = false;
  bool _wantPlaying = false;
  bool _appForeground = true;
  int _loadToken = 0;

  VideoPlayerController? readyControllerFor(String songId) {
    if (_activeReady && _activeSongId == songId && _activeCtrl != null) {
      return _activeCtrl;
    }
    return null;
  }

  Future<void> prepareForSong(
    SongItem song, {
    required bool playing,
    bool enabled = true,
    bool preferTall = true,
  }) async {
    if (!enabled) {
      releaseActive();
      return;
    }
    _wantPlaying = playing;
    if (_activeSongId == song.id &&
        _activePreferTall == preferTall &&
        (_activeCtrl != null || _activeReady)) {
      _syncPlayback();
      return;
    }

    final token = ++_loadToken;
    _disposeActiveOnly();
    _activeSongId = song.id;
    _activePreferTall = preferTall;
    _activeReady = false;
    controllerVersion.value++;

    final resolved = await _resolvePairAndMaster(song, preferTall: preferTall);
    if (token != _loadToken || resolved == null) {
      return;
    }
    final (primaryUrl, fallbackMasterUrl) = resolved;
    final candidates = <String>[
      primaryUrl,
      if (fallbackMasterUrl != null && fallbackMasterUrl != primaryUrl) fallbackMasterUrl,
    ];

    for (final videoUrl in candidates) {
      if (token != _loadToken) return;
      VideoPlayerController? controller;
      try {
        controller = VideoPlayerController.networkUrl(
          Uri.parse(videoUrl),
          httpHeaders: const {
            'Origin': 'https://music.apple.com',
            'Referer': 'https://music.apple.com/',
            'User-Agent': _ua,
          },
          videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
        );
        await controller.initialize().timeout(const Duration(seconds: 12));
        if (token != _loadToken) {
          unawaited(controller.dispose());
          return;
        }
        await controller.setLooping(true);
        await controller.setVolume(0.0);
        _activeCtrl = controller;
        _activeReady = true;
        _syncPlayback();
        controllerVersion.value++;
        return;
      } catch (_) {
        if (controller != null && _activeCtrl != controller) {
          unawaited(controller.dispose());
        }
      }
    }
  }

  void setPlaying(bool playing) {
    _wantPlaying = playing;
    _syncPlayback();
  }

  void setAppForeground(bool foreground) {
    _appForeground = foreground;
    _syncPlayback();
  }

  void _syncPlayback() {
    final c = _activeCtrl;
    if (c == null || !_activeReady) return;
    final shouldPlay = _wantPlaying && _appForeground;
    if (shouldPlay && !c.value.isPlaying) {
      unawaited(c.play());
    } else if (!shouldPlay && c.value.isPlaying) {
      unawaited(c.pause());
    }
  }

  void _disposeActiveOnly() {
    final c = _activeCtrl;
    _activeCtrl = null;
    _activeReady = false;
    if (c != null) {
      unawaited(c.dispose());
    }
  }

  void releaseActive() {
    _loadToken++;
    _activeSongId = null;
    _disposeActiveOnly();
    controllerVersion.value++;
  }

  void trimMemory() {
    if (_cache.length > 64) {
      _cache.clear();
      _diskLoaded = false;
    }
  }

  Future<File> _cacheFile() async {
    final dir = await getTemporaryDirectory();
    return File(p.join(dir.path, 'cadenza_canvas_cache_v2.json'));
  }

  Future<void> _ensureDiskLoaded() async {
    if (_diskLoaded) return;
    _diskLoaded = true;
    try {
      final f = await _cacheFile();
      if (!await f.exists()) return;
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is Map<String, dynamic>) {
        final now = DateTime.now();
        decoded.forEach((k, v) {
          if (v is Map) {
            final tall = v['tall'] as String?;
            final sq = v['sq'] as String?;
            final ts = DateTime.fromMillisecondsSinceEpoch((v['t'] as int?) ?? 0);
            final hasAny = (tall != null && tall.isNotEmpty) || (sq != null && sq.isNotEmpty);
            final ttl = hasAny ? const Duration(days: 14) : const Duration(minutes: 10);
            if (now.difference(ts) < ttl) {
              _cache[k] = _CanvasPair(tall: tall, square: sq, cachedAt: ts);
            }
          }
        });
      }
    } catch (_) {}
  }

  void _scheduleDiskFlush() {
    _flushTimer?.cancel();
    _flushTimer = Timer(const Duration(seconds: 3), () async {
      try {
        final f = await _cacheFile();
        final tmp = File('${f.path}.tmp');
        final map = <String, dynamic>{};
        var count = 0;
        for (final e in _cache.entries) {
          if (count++ >= 1500) break;
          map[e.key] = {
            'tall': e.value.tall,
            'sq': e.value.square,
            't': e.value.cachedAt.millisecondsSinceEpoch,
          };
        }
        await tmp.writeAsString(jsonEncode(map));
        if (await f.exists()) await f.delete().catchError((_) => f);
        await tmp.rename(f.path);
      } catch (_) {}
    });
  }

  String _cleanTitle(String raw) => raw
      .replaceAll(
        RegExp(
          r'\s*[\(\[](?:official|audio|video|lyric|lyrics|visualizer|hd|4k|explicit|clean|remaster(?:ed)?|feat\.?[^)\]]*|ft\.?[^)\]]*)[\)\]]',
          caseSensitive: false,
        ),
        '',
      )
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  String _cleanArtist(String raw) => raw
      .split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?|x|×|•)\s*', caseSensitive: false))
      .first
      .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
      .trim();

  String _fold(String s) => s
      .toLowerCase()
      .replaceAll(RegExp(r'[^a-z0-9\u00c0-\u024f\u3040-\u30ff\u4e00-\u9fff\uac00-\ud7af]+'), ' ')
      .trim();

  Future<String?> resolveAnimatedCoverUrl(SongItem song, {bool preferTall = true}) async {
    final res = await _resolvePairAndMaster(song, preferTall: preferTall);
    return res?.$1;
  }

  Future<(String, String?)?> _resolvePairAndMaster(SongItem song, {required bool preferTall}) async {
    await _ensureDiskLoaded();
    final title = _cleanTitle(song.title);
    final artist = _cleanArtist(song.artist);
    final album = song.album?.trim();
    if (title.isEmpty) return null;
    final key = '${_fold(title)}|${_fold(artist)}';

    _CanvasPair? pair = _cache[key];
    if (pair != null) {
      final ttl = pair.hasAny ? const Duration(days: 14) : const Duration(minutes: 10);
      if (DateTime.now().difference(pair.cachedAt) >= ttl) {
        pair = null;
      }
    }

    if (pair == null) {
      // 1. Apple Music Catalog API (resolves BOTH tall 3:4 & square 1:1 editorial motion covers!)
      var (tall, square) = await _lookupAppleSong(title, artist, album);

      // 2. Tidal Monochrome fallback (square animated covers)
      if (square == null && tall == null) {
        square = await _lookupTidal(title, artist);
      }

      // 3. Boidu artwork mirror fallback
      if (square == null && tall == null) {
        square = await _lookupBoidu(album != null && album.length >= 2 ? album : title, artist);
      }

      // 4. Koiiverse fallback
      if (square == null && tall == null) {
        square = await _lookupKoiiverse(title, artist);
      }

      pair = _CanvasPair(tall: tall, square: square, cachedAt: DateTime.now());
      _cache[key] = pair;
      _scheduleDiskFlush();
    }

    final master = pair.pick(preferTall: preferTall);
    if (master == null || master.isEmpty) return null;

    if (master.contains('.m3u8')) {
      final variant = await _selectAdaptiveHlsVariant(master, maxHeight: 720);
      if (variant != null && variant.isNotEmpty) {
        return (variant, master);
      }
    }
    return (master, null);
  }

  /// Selects an H.264 (`avc1`) HLS variant <= [maxHeight] so Android ExoPlayer decodes smoothly at 120Hz
  /// without choking on Dolby Vision / HEVC 10-bit streams.
  Future<String?> _selectAdaptiveHlsVariant(String masterUrl, {required int maxHeight}) async {
    try {
      final resp = await _http.get(
        Uri.parse(masterUrl),
        headers: const {
          'Origin': 'https://music.apple.com',
          'Referer': 'https://music.apple.com/',
          'User-Agent': _ua,
        },
      ).timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200 || !resp.body.contains('#EXT-X-STREAM-INF')) return null;
      final base = Uri.parse(masterUrl);
      final lines = resp.body.split('\n');

      String? bestAvcUnderCap;
      int bestAvcH = 0;
      String? lowestAvc;
      int lowestAvcH = 99999;
      String? bestAnyUnderCap;
      int bestAnyH = 0;

      for (var i = 0; i < lines.length - 1; i++) {
        final l = lines[i].trim();
        if (!l.startsWith('#EXT-X-STREAM-INF')) continue;
        final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(l);
        final h = resMatch != null ? (int.tryParse(resMatch.group(2) ?? '0') ?? 0) : 0;
        final isAvc = l.toLowerCase().contains('avc1');
        var nextIdx = i + 1;
        while (nextIdx < lines.length &&
            (lines[nextIdx].trim().isEmpty || lines[nextIdx].trim().startsWith('#'))) {
          nextIdx++;
        }
        if (nextIdx >= lines.length) continue;
        final resolved = base.resolve(lines[nextIdx].trim()).toString();
        if (isAvc) {
          if (h > 0 && h <= maxHeight && h > bestAvcH) {
            bestAvcH = h;
            bestAvcUnderCap = resolved;
          }
          if (h > 0 && h < lowestAvcH) {
            lowestAvcH = h;
            lowestAvc = resolved;
          }
        }
        if (h > 0 && h <= maxHeight && h > bestAnyH) {
          bestAnyH = h;
          bestAnyUnderCap = resolved;
        }
      }
      return bestAvcUnderCap ?? lowestAvc ?? bestAnyUnderCap;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _appleGet(String url, Map<String, String> query) async {
    final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    if (_appleTokenExpiresSec > 0 && nowSec + 600 >= _appleTokenExpiresSec) {
      await _refreshAppleToken(force: false);
    }
    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final uri = Uri.parse(url).replace(queryParameters: query);
        final resp = await _http.get(
          uri,
          headers: {
            'Authorization': 'Bearer $_appleToken',
            'Origin': 'https://music.apple.com',
            'Referer': 'https://music.apple.com/',
            'User-Agent': _ua,
          },
        ).timeout(const Duration(seconds: 10));
        if (resp.statusCode == 401 || resp.statusCode == 403) {
          if (attempt == 0 && await _refreshAppleToken(force: true)) {
            continue;
          }
          return null;
        }
        if (resp.statusCode != 200) return null;
        final decoded = jsonDecode(resp.body);
        return decoded is Map<String, dynamic> ? decoded : null;
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// Exact port of Desktop `fetch_apple_web_token`: scans up to 6 music.apple.com JS bundles,
  /// decodes JWT claims, and picks a fresh non-expired `AMPWebPlay` developer token.
  Future<bool> _refreshAppleToken({bool force = false}) async {
    if (!force && DateTime.now().difference(_tokenRefreshedAt) < const Duration(minutes: 5)) {
      return false;
    }
    if (_refreshingToken != null) return _refreshingToken!;
    final fut = _doRefreshAppleToken();
    _refreshingToken = fut;
    try {
      return await fut;
    } finally {
      _refreshingToken = null;
    }
  }

  Future<bool> _doRefreshAppleToken() async {
    _tokenRefreshedAt = DateTime.now();
    try {
      final page = await _http
          .get(Uri.parse('https://music.apple.com/us/browse'), headers: {'User-Agent': _ua})
          .timeout(const Duration(seconds: 10));
      if (page.statusCode != 200) return false;
      final scripts = _extractAppleScripts(page.body);
      final nowSec = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      String? fallbackTok;
      int fallbackExp = 0;

      for (final scriptUrl in scripts.take(6)) {
        try {
          final jsResp = await _http
              .get(Uri.parse(scriptUrl), headers: {'User-Agent': _ua})
              .timeout(const Duration(seconds: 12));
          if (jsResp.statusCode != 200) continue;
          final js = jsResp.body;
          for (final m in RegExp(r'eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+').allMatches(js)) {
            final tok = m.group(0)!;
            if (tok.length < 80) continue;
            final claims = _decodeJwtPayload(tok);
            if (claims == null) continue;
            final exp = (claims['exp'] as num?)?.toInt() ?? (nowSec + 6 * 3600);
            if (exp <= nowSec + 600) continue;
            if (claims['iss'] == 'AMPWebPlay') {
              _appleToken = tok;
              _appleTokenExpiresSec = exp;
              return true;
            }
            if (fallbackTok == null && claims.containsKey('root_https_origin')) {
              fallbackTok = tok;
              fallbackExp = exp;
            }
          }
          if (fallbackTok != null) {
            _appleToken = fallbackTok;
            _appleTokenExpiresSec = fallbackExp;
            return true;
          }
        } catch (_) {}
      }
    } catch (_) {}
    return false;
  }

  List<String> _extractAppleScripts(String html) {
    final out = <String>[];
    final seen = <String>{};
    void push(String raw) {
      final t = raw.trim();
      if (t.isEmpty || !t.contains('.js')) return;
      final abs = t.startsWith('http://') || t.startsWith('https://')
          ? t
          : (t.startsWith('/') ? 'https://music.apple.com$t' : 'https://music.apple.com/$t');
      if (seen.add(abs)) out.add(abs);
    }

    for (final m in RegExp(r'/assets/index[A-Za-z0-9~_\-\.]+\.js').allMatches(html)) {
      push(m.group(0)!);
    }
    for (final m in RegExp(r'<script[^>]+src=["\x27]([^"\x27]+\.js[^"\x27]*)["\x27]').allMatches(html)) {
      push(m.group(1)!);
    }
    return out;
  }

  Map<String, dynamic>? _decodeJwtPayload(String jwt) {
    try {
      final parts = jwt.split('.');
      if (parts.length != 3) return null;
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final obj = jsonDecode(decoded);
      return obj is Map<String, dynamic> ? obj : null;
    } catch (_) {
      return null;
    }
  }

  Future<(String?, String?)> _lookupAppleSong(String title, String artist, String? album) async {
    final base = (artist.isNotEmpty && !title.toLowerCase().contains(artist.toLowerCase()))
        ? '$artist $title'
        : title;
    final queries = <String>[
      base,
      if (album != null && album.isNotEmpty && !_fold(base).contains(_fold(album))) '$base $album',
    ];
    final triedAlbums = <String>{};
    String? bestTall;
    String? bestSquare;

    for (final q in queries) {
      final root = await _appleGet(
        'https://amp-api.music.apple.com/v1/catalog/us/search',
        {
          'term': q,
          'types': 'songs',
          'limit': '8',
          'extend': 'editorialVideo',
          'include': 'albums',
        },
      );
      final songs = root?['results']?['songs']?['data'];
      if (songs is! List || songs.isEmpty) continue;

      final wantTitle = _fold(title);
      final wantArtist = _fold(artist);

      for (final raw in songs) {
        if (raw is! Map<String, dynamic>) continue;
        final attrs = raw['attributes'];
        if (attrs is! Map<String, dynamic>) continue;

        final rName = _fold((attrs['name'] ?? '').toString());
        final rArtist = _fold((attrs['artistName'] ?? '').toString());

        final titleOk = rName.contains(wantTitle) || wantTitle.contains(rName);
        final artistOk = wantArtist.isEmpty ||
            rArtist.contains(wantArtist) ||
            wantArtist.contains(rArtist);
        if (!titleOk || !artistOk) continue;

        final (dTall, dSq) = _extractEditorialVideos(attrs['editorialVideo']);
        bestTall ??= dTall;
        bestSquare ??= dSq;
        if (bestTall != null && bestSquare != null) return (bestTall, bestSquare);

        // Parent album carries the majority of Apple Music animated covers
        final relAlbums = raw['relationships']?['albums']?['data'];
        String? albumId;
        if (relAlbums is List && relAlbums.isNotEmpty && relAlbums.first is Map) {
          albumId = (relAlbums.first as Map)['id']?.toString();
        }
        if (albumId != null && albumId.isNotEmpty && !albumId.startsWith('pl.') && triedAlbums.add(albumId)) {
          final albumRoot = await _appleGet(
            'https://amp-api.music.apple.com/v1/catalog/us/albums/$albumId',
            {'extend': 'editorialVideo'},
          );
          final aData = albumRoot?['data'];
          if (aData is List && aData.isNotEmpty && aData.first is Map) {
            final aAttrs = (aData.first as Map)['attributes'];
            if (aAttrs is Map) {
              final (aTall, aSq) = _extractEditorialVideos(aAttrs['editorialVideo']);
              bestTall ??= aTall;
              bestSquare ??= aSq;
              if (bestTall != null && bestSquare != null) return (bestTall, bestSquare);
            }
          }
        }
      }
      if (bestTall != null || bestSquare != null) break;
    }
    return (bestTall, bestSquare);
  }

  /// Extracts both Tall (3:4 portrait for Edge-to-Edge) and Square (1:1 for Studio Square) Apple Music motion videos.
  (String?, String?) _extractEditorialVideos(dynamic ev) {
    if (ev is! Map) return (null, null);
    String? pickFrom(List<String> keys) {
      for (final k in keys) {
        final obj = ev[k];
        if (obj is Map) {
          final v = (obj['video'] ?? obj['videoUrl'] ?? obj['hlsUrl'])?.toString();
          if (v != null && v.startsWith('http')) return v;
        }
      }
      return null;
    }

    String? tall = pickFrom(const [
      'motionDetailTall',
      'motionTallVideo3x4',
      'motionDetailRaw',
    ]);
    String? square = pickFrom(const [
      'motionDetailSquare',
      'motionSquareVideo1x1',
      'motionArtistSquare1x1',
    ]);

    if (tall == null && square == null) {
      for (final obj in ev.values) {
        if (obj is Map) {
          final v = (obj['video'] ?? obj['videoUrl'] ?? obj['hlsUrl'])?.toString();
          if (v != null && v.startsWith('http')) {
            square = v;
            break;
          }
        }
      }
    }
    return (tall, square);
  }

  Future<String?> _lookupTidal(String title, String artist) async {
    final q = artist.isNotEmpty ? '$artist $title' : title;
    final wantTitle = _fold(title);
    final wantArtist = _fold(artist);
    for (final base in _tidalInstances) {
      try {
        final uri = Uri.parse('${base}search/').replace(queryParameters: {'s': q});
        final resp = await _http
            .get(uri, headers: {'User-Agent': _ua, 'Accept': 'application/json'})
            .timeout(const Duration(seconds: 5));
        if (resp.statusCode != 200) continue;
        final decoded = jsonDecode(resp.body);
        final items = decoded is Map ? (decoded['data']?['items'] ?? decoded['items']) : null;
        if (items is! List) continue;
        for (final it in items.whereType<Map>()) {
          final t = _fold((it['title'] ?? '').toString());
          final a = _fold((it['artist']?['name'] ?? '').toString());
          if (!(t.contains(wantTitle) || wantTitle.contains(t))) continue;
          if (wantArtist.isNotEmpty && !(a.contains(wantArtist) || wantArtist.contains(a))) continue;
          final vc = (it['album']?['videoCover'] ?? it['videoCover'])?.toString();
          if (vc != null && vc.length >= 16) {
            final dashed = vc.replaceAll('-', '/');
            return 'https://resources.tidal.com/videos/$dashed/1280x1280.mp4';
          }
        }
      } catch (_) {}
    }
    return null;
  }

  Future<String?> _lookupBoidu(String title, String artist) async {
    try {
      final uri = Uri.parse('https://artwork.boidu.dev/').replace(queryParameters: {
        's': title,
        if (artist.isNotEmpty) 'a': artist,
      });
      final resp = await _http
          .get(uri, headers: {'User-Agent': _ua, 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is Map) {
        for (final k in const ['videoUrl', 'animatedUrl', 'video', 'hls', 'mp4']) {
          final v = decoded[k]?.toString();
          if (v != null && v.startsWith('http')) return v;
        }
      }
    } catch (_) {}
    return null;
  }

  Future<String?> _lookupKoiiverse(String title, String artist) async {
    try {
      final uri = Uri.parse('https://artwork-archivetune.koiiverse.cloud/').replace(queryParameters: {
        's': title,
        if (artist.isNotEmpty) 'a': artist,
      });
      final resp = await _http
          .get(uri, headers: {'User-Agent': _ua, 'Accept': 'application/json'})
          .timeout(const Duration(seconds: 6));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is Map) {
        for (final k in const ['videoUrl', 'animatedUrl', 'video', 'hls', 'mp4']) {
          final v = decoded[k]?.toString();
          if (v != null && v.startsWith('http')) return v;
        }
      }
    } catch (_) {}
    return null;
  }
}

class AnimatedCoverOverlay extends StatefulWidget {
  final SongItem song;
  final bool enabled;
  final bool playing;
  final bool preferTall;

  const AnimatedCoverOverlay({
    super.key,
    required this.song,
    required this.enabled,
    required this.playing,
    this.preferTall = true,
  });

  @override
  State<AnimatedCoverOverlay> createState() => _AnimatedCoverOverlayState();
}

class _AnimatedCoverOverlayState extends State<AnimatedCoverOverlay> {
  bool _instantOnMount = false;

  @override
  void initState() {
    super.initState();
    final svc = AnimatedCoverService.instance;
    _instantOnMount = widget.enabled && svc.readyControllerFor(widget.song.id) != null;
    if (widget.enabled) {
      unawaited(svc.prepareForSong(
        widget.song,
        playing: widget.playing,
        enabled: true,
        preferTall: widget.preferTall,
      ));
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedCoverOverlay old) {
    super.didUpdateWidget(old);
    final svc = AnimatedCoverService.instance;
    if (!widget.enabled) {
      return;
    }
    if (old.song.id != widget.song.id || !old.enabled || old.preferTall != widget.preferTall) {
      _instantOnMount = svc.readyControllerFor(widget.song.id) != null;
      unawaited(svc.prepareForSong(
        widget.song,
        playing: widget.playing,
        enabled: true,
        preferTall: widget.preferTall,
      ));
    } else if (old.playing != widget.playing) {
      svc.setPlaying(widget.playing);
    }
  }

  @override
  Widget build(BuildContext context) {
    final svc = AnimatedCoverService.instance;
    return ValueListenableBuilder<int>(
      valueListenable: svc.controllerVersion,
      builder: (_, _, _) {
        final c = widget.enabled ? svc.readyControllerFor(widget.song.id) : null;
        final ready = c != null;
        return AnimatedOpacity(
          opacity: ready ? 1.0 : 0.0,
          duration: _instantOnMount ? Duration.zero : const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          child: ready
              ? FittedBox(
                  fit: BoxFit.cover,
                  clipBehavior: Clip.hardEdge,
                  child: SizedBox(
                    width: c.value.size.width > 0 ? c.value.size.width : 512,
                    height: c.value.size.height > 0 ? c.value.size.height : 512,
                    child: VideoPlayer(c),
                  ),
                )
              : const SizedBox.shrink(),
        );
      },
    );
  }
}
