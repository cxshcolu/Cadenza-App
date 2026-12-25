import 'dart:async';
import 'dart:io';
import '../models/song.dart';
import 'innertube_service.dart';

typedef ProxyStreamResolver = Future<ResolvedStream?> Function(
  SongItem song, {
  required bool forceRefresh,
});

class LocalStreamProxy {
  final ProxyStreamResolver _resolve;
  final HttpClient _upstream = HttpClient()
    ..connectionTimeout = const Duration(seconds: 10)
    ..idleTimeout = const Duration(seconds: 20)
    ..autoUncompress = false;

  HttpServer? _server;
  int _port = 0;
  final Map<String, SongItem> _registeredSongs = {};

  LocalStreamProxy(this._resolve);

  int get port => _port;

  Future<void> start() async {
    if (_server != null) return;
    _server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    _port = _server!.port;
    _server!.listen(
      _handleRequest,
      onError: (_) {},
      cancelOnError: false,
    );
  }

  /// Registers [song] and returns a local `http://127.0.0.1:<port>/stream/<encodedId>` URI for ExoPlayer.
  Uri registerSongUrl(SongItem song) {
    _registeredSongs[song.id] = song;
    return Uri.parse('http://127.0.0.1:$_port/stream/${Uri.encodeComponent(song.id)}');
  }

  Future<void> _handleRequest(HttpRequest req) async {
    final res = req.response;
    try {
      if (req.method == 'OPTIONS') {
        res.statusCode = HttpStatus.noContent;
        res.headers.set('Access-Control-Allow-Origin', '*');
        res.headers.set('Access-Control-Allow-Methods', 'GET, HEAD, OPTIONS');
        res.headers.set('Access-Control-Allow-Headers', 'Range, Content-Type');
        await res.close();
        return;
      }

      final path = req.uri.path;
      if (!path.startsWith('/stream/')) {
        res.statusCode = HttpStatus.notFound;
        await res.close();
        return;
      }

      final songId = Uri.decodeComponent(path.substring('/stream/'.length));
      final song = _registeredSongs[songId] ??
          SongItem(id: songId, title: '', artist: '', thumbnail: '');

      final rangeHeader = req.headers.value(HttpHeaders.rangeHeader);
      final isHead = req.method == 'HEAD';

      HttpClientResponse? upResp;
      ResolvedStream? resolved;

      // Attempt 0: cached/normal resolution; Attempt 1: force fresh client/SoundCloud fallback on 403/410
      for (var attempt = 0; attempt < 2; attempt++) {
        resolved = await _resolve(song, forceRefresh: attempt > 0);
        if (resolved == null || resolved.url.isEmpty) break;

        if (resolved.isLocalFile) {
          await _serveLocalFile(res, File(resolved.url), rangeHeader, isHead);
          return;
        }

        try {
          final upReq = await _upstream.openUrl(
            isHead ? 'HEAD' : 'GET',
            Uri.parse(resolved.url),
          );
          upReq.followRedirects = true;
          upReq.maxRedirects = 6;
          if (resolved.userAgent.isNotEmpty) {
            upReq.headers.set(HttpHeaders.userAgentHeader, resolved.userAgent);
          }
          upReq.headers.set(HttpHeaders.acceptHeader, '*/*');
          upReq.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
          if (rangeHeader != null && rangeHeader.isNotEmpty) {
            upReq.headers.set(HttpHeaders.rangeHeader, rangeHeader);
          }

          final candidate = await upReq.close().timeout(const Duration(seconds: 15));
          if ((candidate.statusCode == 403 ||
                  candidate.statusCode == 401 ||
                  candidate.statusCode == 410) &&
              attempt == 0) {
            await candidate.drain<void>().catchError((_) {});
            continue;
          }
          upResp = candidate;
          break;
        } catch (_) {
          if (attempt == 0) continue;
        }
      }

      if (upResp == null) {
        res.statusCode = HttpStatus.badGateway;
        await res.close();
        return;
      }

      res.statusCode = upResp.statusCode;
      res.bufferOutput = false;

      final upstreamCt = upResp.headers.value(HttpHeaders.contentTypeHeader);
      final mime = (upstreamCt != null &&
              upstreamCt.isNotEmpty &&
              upstreamCt != 'application/octet-stream')
          ? upstreamCt
          : (resolved?.mimeType ?? 'audio/mp4');
      res.headers.set(HttpHeaders.contentTypeHeader, mime);
      res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      res.headers.set('Access-Control-Allow-Origin', '*');

      final cl = upResp.headers.value(HttpHeaders.contentLengthHeader);
      if (cl != null && cl.isNotEmpty) {
        res.headers.set(HttpHeaders.contentLengthHeader, cl);
      } else if (upResp.contentLength >= 0) {
        res.headers.contentLength = upResp.contentLength;
      }

      final cr = upResp.headers.value(HttpHeaders.contentRangeHeader);
      if (cr != null && cr.isNotEmpty) {
        res.headers.set(HttpHeaders.contentRangeHeader, cr);
      }

      if (!isHead) {
        await upResp.pipe(res).catchError((_) {});
      } else {
        await upResp.drain<void>().catchError((_) {});
        await res.close();
      }
    } catch (_) {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  Future<void> _serveLocalFile(
    HttpResponse res,
    File file,
    String? rangeHeader,
    bool isHead,
  ) async {
    if (!file.existsSync()) {
      res.statusCode = HttpStatus.notFound;
      await res.close();
      return;
    }
    final total = file.lengthSync();
    int start = 0;
    int end = total - 1;
    bool partial = false;

    if (rangeHeader != null && rangeHeader.startsWith('bytes=')) {
      final spec = rangeHeader.substring(6).split(',').first.trim();
      final parts = spec.split('-');
      if (parts.length == 2) {
        final s = int.tryParse(parts[0]);
        final e = int.tryParse(parts[1]);
        if (s != null) start = s.clamp(0, total - 1);
        if (e != null) end = e.clamp(start, total - 1);
        partial = true;
      }
    }

    final len = (end - start) + 1;
    res.statusCode = partial ? HttpStatus.partialContent : HttpStatus.ok;
    res.headers.set(HttpHeaders.contentTypeHeader, 'audio/mp4');
    res.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
    res.headers.contentLength = len;
    if (partial) {
      res.headers.set(HttpHeaders.contentRangeHeader, 'bytes $start-$end/$total');
    }
    if (!isHead) {
      await file.openRead(start, end + 1).pipe(res).catchError((_) {});
    } else {
      await res.close();
    }
  }
}
