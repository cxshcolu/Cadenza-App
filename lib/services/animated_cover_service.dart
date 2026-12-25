import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:video_player/video_player.dart';
import '../models/song.dart';

class AnimatedCoverService {
  AnimatedCoverService._();
  static final AnimatedCoverService instance = AnimatedCoverService._();

  static const _fallbackAppleToken =
      'eyJ0eXAiOiJKV1QiLCJhbGciOiJFUzI1NiIsImtpZCI6IldlYlBsYXlLaWQifQ.eyJpc3MiOiJBTVBXZWJQbGF5IiwiaWF0IjoxNzkwODk0NTM2LCJleHAiOjE3OTY5NDI1MzYsInJvb3RfaHR0cHNfb3JpZ2luIjpbImFwcGxlLmNvbSJdfQ.VPhwMsGxew0uPgpC1HvhCyQmaWNI5AmJsCxSRT3NFlbF79Gtfdg2O1r-QZv6Gbj7lzYtCSxsmcVDbWA9ujHsHA';
  static const _ua =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/124 Safari/537.36';

  final http.Client _http = http.Client();
  final Map<String, (String?, DateTime)> _cache = {};
  bool _diskLoaded = false;
  Timer? _flushTimer;
  String _appleToken = _fallbackAppleToken;
  DateTime _tokenRefreshedAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Persistent pre-warmed VideoPlayerController so animated covers play throughout the song
  // and appear instantly on frame 0 when maximizing the Full Player!
  final ValueNotifier<int> controllerVersion = ValueNotifier<int>(0);
  String? _activeSongId;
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
  }) async {
    if (!enabled) {
      releaseActive();
      return;
    }
    _wantPlaying = playing;
    if (_activeSongId == song.id && (_activeCtrl != null || _activeReady)) {
      _syncPlayback();
      return;
    }

    final token = ++_loadToken;
    _disposeActiveOnly();
    _activeSongId = song.id;
    _activeReady = false;
    controllerVersion.value++;

    final videoUrl = await resolveAnimatedCoverUrl(song);
    if (token != _loadToken || videoUrl == null || videoUrl.isEmpty) {
      return;
    }

    VideoPlayerController? controller;
    try {
      controller = VideoPlayerController.networkUrl(
        Uri.parse(videoUrl),
        httpHeaders: const {
          'Origin': 'https://music.apple.com',
          'Referer': 'https://music.apple.com/',
        },
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await controller.initialize();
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
    } catch (_) {
      if (controller != null && _activeCtrl != controller) {
        unawaited(controller.dispose());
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
    return File(p.join(dir.path, 'cadenza_canvas_cache.json'));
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
            final u = v['u'] as String?;
            final ts = DateTime.fromMillisecondsSinceEpoch((v['t'] as int?) ?? 0);
            final ttl = u != null ? const Duration(days: 30) : const Duration(hours: 12);
            if (now.difference(ts) < ttl) {
              _cache[k] = (u, ts);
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
          if (count++ >= 2000) break;
          map[e.key] = {'u': e.value.$1, 't': e.value.$2.millisecondsSinceEpoch};
        }
        await tmp.writeAsString(jsonEncode(map));
        if (await f.exists()) await f.delete().catchError((_) => f);
        await tmp.rename(f.path);
      } catch (_) {}
    });
  }

  String _cleanTitle(String raw) => raw
      .replaceAll(RegExp(r'\s*[\(\[](?:official|audio|video|lyric|lyrics|visualizer|hd|4k|explicit|clean|feat\.?[^)\]]*|ft\.?[^)\]]*)[\)\]]', caseSensitive: false), '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();

  String _cleanArtist(String raw) => raw
      .split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?|x|×|•)\s*', caseSensitive: false))
      .first
      .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
      .trim();

  Future<String?> resolveAnimatedCoverUrl(SongItem song) async {
    await _ensureDiskLoaded();
    final title = _cleanTitle(song.title);
    final artist = _cleanArtist(song.artist);
    final key = '${title.toLowerCase()}|${artist.toLowerCase()}';
    if (title.isEmpty) return null;

    final hit = _cache[key];
    if (hit != null) {
      final ttl = hit.$1 != null ? const Duration(days: 30) : const Duration(hours: 12);
      if (DateTime.now().difference(hit.$2) < ttl) return hit.$1;
    }

    // 1. Apple Music Catalog API (exact match to Desktop canvas.rs `lookup_apple_song`)
    String? url = await _lookupAppleSong(title, artist);

    // 2. Boidu artwork mirror fallback
    url ??= await _lookupBoidu(title, artist);

    // 3. Adaptive HLS variant selection (caps resolution <= 720p for silky 120Hz thermals)
    if (url != null && url.contains('.m3u8')) {
      url = await _selectAdaptiveHlsVariant(url, maxHeight: 720) ?? url;
    }

    _cache[key] = (url, DateTime.now());
    _scheduleDiskFlush();
    return url;
  }

  Future<String?> _selectAdaptiveHlsVariant(String masterUrl, {required int maxHeight}) async {
    try {
      final resp = await _http.get(
        Uri.parse(masterUrl),
        headers: const {
          'Origin': 'https://music.apple.com',
          'Referer': 'https://music.apple.com/',
          'User-Agent': _ua,
        },
      ).timeout(const Duration(seconds: 5));
      if (resp.statusCode != 200 || !resp.body.contains('#EXT-X-STREAM-INF')) return null;
      final base = Uri.parse(masterUrl);
      final lines = resp.body.split('\n');
      String? bestUnderCap;
      int bestH = 0;
      String? lowestFallback;
      int lowestH = 99999;

      for (var i = 0; i < lines.length - 1; i++) {
        final l = lines[i].trim();
        if (!l.startsWith('#EXT-X-STREAM-INF')) continue;
        final resMatch = RegExp(r'RESOLUTION=(\d+)x(\d+)').firstMatch(l);
        final h = resMatch != null ? (int.tryParse(resMatch.group(2) ?? '0') ?? 0) : 0;
        final nextLine = lines[i + 1].trim();
        if (nextLine.isEmpty || nextLine.startsWith('#')) continue;
        final resolved = base.resolve(nextLine).toString();
        if (h > 0 && h <= maxHeight && h > bestH) {
          bestH = h;
          bestUnderCap = resolved;
        }
        if (h > 0 && h < lowestH) {
          lowestH = h;
          lowestFallback = resolved;
        }
      }
      return bestUnderCap ?? lowestFallback;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, dynamic>?> _appleGet(String url, Map<String, String> query) async {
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
          if (attempt == 0 && await _refreshAppleToken()) {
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

  Future<bool> _refreshAppleToken() async {
    if (DateTime.now().difference(_tokenRefreshedAt) < const Duration(minutes: 5)) {
      return false;
    }
    _tokenRefreshedAt = DateTime.now();
    try {
      final page = await _http
          .get(Uri.parse('https://music.apple.com/us/browse'), headers: {'User-Agent': _ua})
          .timeout(const Duration(seconds: 8));
      if (page.statusCode != 200) return false;
      final jsMatch = RegExp(r'/assets/index[^"\x27]+\.js').firstMatch(page.body);
      if (jsMatch == null) return false;
      final jsResp = await _http
          .get(Uri.parse('https://music.apple.com${jsMatch.group(0)}'), headers: {'User-Agent': _ua})
          .timeout(const Duration(seconds: 10));
      if (jsResp.statusCode != 200) return false;
      final tokMatch = RegExp(r'eyJhbGciOiJFUzI1NiIs[A-Za-z0-9_\-\.]+').firstMatch(jsResp.body);
      if (tokMatch != null) {
        _appleToken = tokMatch.group(0)!;
        return true;
      }
    } catch (_) {}
    return false;
  }

  Future<String?> _lookupAppleSong(String title, String artist) async {
    final q = (artist.isNotEmpty && !title.toLowerCase().contains(artist.toLowerCase()))
        ? '$artist $title'
        : title;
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
    if (songs is! List || songs.isEmpty) return null;

    final triedAlbums = <String>{};
    for (final raw in songs) {
      if (raw is! Map<String, dynamic>) continue;
      final attrs = raw['attributes'];
      if (attrs is! Map<String, dynamic>) continue;

      final rName = (attrs['name'] ?? '').toString().toLowerCase();
      final rArtist = (attrs['artistName'] ?? '').toString().toLowerCase();
      final wantTitle = title.toLowerCase();
      final wantArtist = artist.toLowerCase();

      final titleOk = rName.contains(wantTitle) || wantTitle.contains(rName);
      final artistOk = wantArtist.isEmpty ||
          rArtist.contains(wantArtist) ||
          wantArtist.contains(rArtist);
      if (!titleOk || !artistOk) continue;

      final direct = _extractEditorialVideo(attrs['editorialVideo']);
      if (direct != null) return direct;

      // Fall back to the parent album's editorialVideo (where Apple Music stores most animated covers!)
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
            final albumVid = _extractEditorialVideo(aAttrs['editorialVideo']);
            if (albumVid != null) return albumVid;
          }
        }
      }
    }
    return null;
  }

  String? _extractEditorialVideo(dynamic ev) {
    if (ev is! Map) return null;
    // Prefer square/tall portrait motion covers for mobile player
    const preferredKeys = [
      'motionDetailTall',
      'motionTallVideo3x4',
      'motionDetailSquare',
      'motionSquareVideo1x1',
      'motionDetailRaw',
    ];
    for (final k in preferredKeys) {
      final obj = ev[k];
      if (obj is Map) {
        final v = (obj['video'] ?? obj['videoUrl'] ?? obj['hlsUrl'])?.toString();
        if (v != null && v.startsWith('http')) return v;
      }
    }
    for (final obj in ev.values) {
      if (obj is Map) {
        final v = (obj['video'] ?? obj['videoUrl'] ?? obj['hlsUrl'])?.toString();
        if (v != null && v.startsWith('http')) return v;
      }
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
}

class AnimatedCoverOverlay extends StatefulWidget {
  final SongItem song;
  final bool enabled;
  final bool playing;

  const AnimatedCoverOverlay({
    super.key,
    required this.song,
    required this.enabled,
    required this.playing,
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
      unawaited(svc.prepareForSong(widget.song, playing: widget.playing, enabled: true));
    }
  }

  @override
  void didUpdateWidget(covariant AnimatedCoverOverlay old) {
    super.didUpdateWidget(old);
    final svc = AnimatedCoverService.instance;
    if (!widget.enabled) {
      return;
    }
    if (old.song.id != widget.song.id || !old.enabled) {
      _instantOnMount = svc.readyControllerFor(widget.song.id) != null;
      unawaited(svc.prepareForSong(widget.song, playing: widget.playing, enabled: true));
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
