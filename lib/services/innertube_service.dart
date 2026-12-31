import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/song.dart';

class BrowseItem {
  final String id;
  final String title;
  final String subtitle;
  final String thumbnail;
  final String kind; // 'song' | 'album' | 'playlist' | 'artist'
  final SongItem? song;

  const BrowseItem({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.thumbnail,
    required this.kind,
    this.song,
  });
}

class HomeSection {
  final String title;
  final List<BrowseItem> items;

  const HomeSection({required this.title, required this.items});
}

class CollectionData {
  final String id;
  final String title;
  final String subtitle;
  final String thumbnail;
  final List<SongItem> songs;

  const CollectionData({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.thumbnail,
    required this.songs,
  });
}

class ArtistData {
  final String id;
  final String name;
  final String subtitle;
  final String thumbnail;
  final List<SongItem> topSongs;
  final List<HomeSection> shelves;

  const ArtistData({
    required this.id,
    required this.name,
    required this.subtitle,
    required this.thumbnail,
    required this.topSongs,
    required this.shelves,
  });
}

class ParsedYtLink {
  final String kind; // 'video' | 'playlist' | 'artist'
  final String id;
  const ParsedYtLink(this.kind, this.id);
}

class ResolvedStream {
  final String url;
  final String userAgent;
  final bool isLocalFile;
  final String? mimeType;
  final int? contentLength;

  const ResolvedStream({
    required this.url,
    required this.userAgent,
    this.isLocalFile = false,
    this.mimeType,
    this.contentLength,
  });
}

class _CachedStream {
  final ResolvedStream stream;
  final DateTime expiresAt;
  const _CachedStream(this.stream, this.expiresAt);
}

/// Pure-Dart YouTube Music InnerTube client using Cadenza's proven client presets.
class InnerTubeService {
  static String preferredQuality = 'Auto'; // 'Auto' | 'High' | 'Low'
  final Map<String, DateTime> _clientCooldownUntil = {};

  static String _newCpn() {
    const chars = 'ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_';
    final now = DateTime.now().microsecondsSinceEpoch;
    final buf = StringBuffer();
    var seed = now ^ 0x5DEECE66D;
    for (var i = 0; i < 16; i++) {
      seed = (seed * 1103515245 + 12345) & 0x7fffffff;
      buf.write(chars[seed % chars.length]);
    }
    return buf.toString();
  }
  static const _webUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64; rv:140.0) Gecko/20100101 Firefox/140.0';
  static const _webRemixVersion = '1.20260707.12.00';

  final http.Client _http = http.Client();
  String? _visitorData;
  final Map<String, String> _clientVisitorIds = {};
  final Map<String, _CachedStream> _streamCache = {};
  final Map<String, Future<ResolvedStream?>> _inFlightStreams = {};
  int _lastWorkingClient = 0;

  void invalidateStream(String videoId) {
    _streamCache.remove(videoId);
  }

  Future<String?> _ensureVisitorData() async {
    if (_visitorData != null) return _visitorData;
    try {
      final resp = await _http
          .get(
            Uri.parse('https://music.youtube.com/sw.js_data'),
            headers: const {'User-Agent': _webUa},
          )
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200 && resp.body.length > 5) {
        final raw = jsonDecode(resp.body.substring(5));
        if (raw is List && raw.isNotEmpty && raw[0] is List && raw[0].length > 2) {
          final arr = raw[0][2];
          if (arr is List) {
            for (final v in arr) {
              if (v is String && (v.startsWith('Cgt') || v.startsWith('Cgs'))) {
                _visitorData = v;
                return v;
              }
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  Future<Map<String, dynamic>> _webRemixPost(
    String endpoint,
    Map<String, dynamic> body,
  ) async {
    final visitor = await _ensureVisitorData();
    final payload = {
      'context': {
        'client': {
          'clientName': 'WEB_REMIX',
          'clientVersion': _webRemixVersion,
          'hl': 'en',
          'gl': 'US',
          if (visitor != null) 'visitorData': visitor,
        },
      },
      ...body,
    };
    final resp = await _http
        .post(
          Uri.parse('https://music.youtube.com/youtubei/v1/$endpoint?prettyPrint=false'),
          headers: {
            'User-Agent': _webUa,
            'Content-Type': 'application/json',
            'Origin': 'https://music.youtube.com',
            'Referer': 'https://music.youtube.com/',
            'X-YouTube-Client-Name': '67',
            'X-YouTube-Client-Version': _webRemixVersion,
            if (visitor != null) 'X-Goog-Visitor-Id': visitor,
          },
          body: jsonEncode(payload),
        )
        .timeout(const Duration(seconds: 20));
    if (resp.statusCode != 200) {
      throw Exception('YouTube Music HTTP ${resp.statusCode}');
    }
    return jsonDecode(resp.body) as Map<String, dynamic>;
  }

  /// Fetch personalized / trending YouTube Music Home shelves.
  Future<List<HomeSection>> fetchHome() async {
    final data = await _webRemixPost('browse', {'browseId': 'FEmusic_home'});
    final sections = <HomeSection>[];

    final tabs = _dig(data, [
      'contents',
      'singleColumnBrowseResultsRenderer',
      'tabs',
    ]);
    if (tabs is! List || tabs.isEmpty) return sections;

    final contents = _dig(tabs[0], [
      'tabRenderer',
      'content',
      'sectionListRenderer',
      'contents',
    ]);
    if (contents is! List) return sections;

    for (final sec in contents) {
      if (sec is! Map<String, dynamic>) continue;
      final shelf = sec['musicCarouselShelfRenderer'] as Map<String, dynamic>?;
      if (shelf == null) continue;
      final title = _runsText(_dig(shelf, [
        'header',
        'musicCarouselShelfBasicHeaderRenderer',
        'title',
      ]));
      final rawItems = shelf['contents'];
      if (rawItems is! List) continue;
      final parsed = <BrowseItem>[];
      for (final raw in rawItems) {
        if (raw is! Map<String, dynamic>) continue;
        final item = _parseTwoRow(raw['musicTwoRowItemRenderer']) ??
            _parseListItem(raw['musicResponsiveListItemRenderer']);
        if (item != null) parsed.add(item);
      }
      if (parsed.isNotEmpty) {
        sections.add(HomeSection(
          title: title.isEmpty ? 'Recommended' : title,
          items: parsed,
        ));
      }
    }
    return sections;
  }

  /// Live YouTube Music search autocomplete suggestions (`music/get_search_suggestions`).
  Future<List<String>> fetchSearchSuggestions(String query) async {
    final q = query.trim();
    if (q.length < 2) return const [];
    try {
      final data = await _webRemixPost('music/get_search_suggestions', {'input': q});
      final contents = data['contents'];
      if (contents is! List) return const [];
      final out = <String>[];
      for (final sec in contents) {
        final items = _dig(sec, ['searchSuggestionsSectionRenderer', 'contents']);
        if (items is! List) continue;
        for (final it in items) {
          final text = _runsText(_dig(it, ['searchSuggestionRenderer', 'suggestion']));
          if (text.isNotEmpty && !out.contains(text)) {
            out.add(text);
            if (out.length >= 6) return out;
          }
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<List<BrowseItem>> search(String query, {String? filter}) async {
    final q = query.trim();
    if (q.isEmpty) return const [];
    final params = switch (filter) {
      'songs' => 'EgWKAQIIAWoKEAkQBRAKEAMQBA==',
      'videos' => 'EgWKAQIQAWoKEAkQBRAKEAMQBA==',
      'albums' => 'EgWKAQIYAWoKEAkQBRAKEAMQBA==',
      'playlists' => 'EgeKAQQoAEABagoQAxAEEAoQCRAF',
      'artists' => 'EgWKAQIgAWoKEAkQBRAKEAMQBA==',
      _ => null,
    };

    if (params == null) {
      final results = await Future.wait<List<BrowseItem>>([
        _searchRaw(q, null).catchError((_) => <BrowseItem>[]),
        _searchRaw(q, 'EgWKAQIIAWoKEAkQBRAKEAMQBA==').catchError((_) => <BrowseItem>[]),
      ]);
      final seen = <String>{};
      final merged = <BrowseItem>[];
      for (final list in results) {
        for (final item in list) {
          if (item.id.isNotEmpty && seen.add(item.id)) {
            merged.add(item);
          }
        }
      }
      return merged;
    }

    if (filter == 'playlists') {
      final results = await Future.wait<List<BrowseItem>>([
        _searchRaw(q, 'EgeKAQQoADgBagwQDhAKEAMQBRAJEAQ=').catchError((_) => <BrowseItem>[]),
        _searchRaw(q, 'EgeKAQQoAEABagoQAxAEEAoQCRAF').catchError((_) => <BrowseItem>[]),
      ]);
      final seen = <String>{};
      final merged = <BrowseItem>[];
      for (final list in results) {
        for (final item in list) {
          if (item.id.isNotEmpty && seen.add(item.id)) {
            merged.add(item);
          }
        }
      }
      return merged;
    }

    return _searchRaw(q, params);
  }

  Future<List<BrowseItem>> _searchRaw(String q, String? params) async {
    final data = await _webRemixPost('search', {
      'query': q,
      if (params != null) 'params': params,
    });

    final out = <BrowseItem>[];
    final tabs = _dig(data, [
      'contents',
      'tabbedSearchResultsRenderer',
      'tabs',
    ]);
    if (tabs is! List || tabs.isEmpty) return out;
    final sections = _dig(tabs[0], [
      'tabRenderer',
      'content',
      'sectionListRenderer',
      'contents',
    ]);
    if (sections is! List) return out;

    for (final sec in sections) {
      if (sec is! Map<String, dynamic>) continue;
      // 1. Top result card
      final card = sec['musicCardShelfRenderer'] as Map<String, dynamic>?;
      if (card != null) {
        final top = _parseTopCard(card);
        if (top != null) out.add(top);
        final cardContents = card['contents'];
        if (cardContents is List) {
          for (final c in cardContents) {
            if (c is Map<String, dynamic>) {
              final it = _parseListItem(c['musicResponsiveListItemRenderer']);
              if (it != null) out.add(it);
            }
          }
        }
      }
      // 2. Item section (contains inline results / corrections)
      final itemSec = sec['itemSectionRenderer'] as Map<String, dynamic>?;
      if (itemSec != null) {
        final entries = itemSec['contents'];
        if (entries is List) {
          for (final entry in entries) {
            if (entry is Map<String, dynamic>) {
              final it = _parseListItem(entry['musicResponsiveListItemRenderer']);
              if (it != null) out.add(it);
            }
          }
        }
      }
      // 3. Regular search shelf (Songs, Artists, Albums, Videos, Playlists)
      final shelf = sec['musicShelfRenderer'] as Map<String, dynamic>?;
      if (shelf != null) {
        final items = shelf['contents'];
        if (items is List) {
          for (final raw in items) {
            if (raw is Map<String, dynamic>) {
              final it = _parseListItem(raw['musicResponsiveListItemRenderer']);
              if (it != null) out.add(it);
            }
          }
        }
      }
      // 4. Carousel shelf (e.g. Related / Featured)
      final carousel = sec['musicCarouselShelfRenderer'] as Map<String, dynamic>?;
      if (carousel != null) {
        final items = carousel['contents'];
        if (items is List) {
          for (final raw in items) {
            if (raw is Map<String, dynamic>) {
              final it = _parseTwoRow(raw['musicTwoRowItemRenderer']) ??
                  _parseListItem(raw['musicResponsiveListItemRenderer']);
              if (it != null) out.add(it);
            }
          }
        }
      }
    }
    return out;
  }

  Future<List<BrowseItem>> fetchRelated(String videoId) async {
    try {
      final nextData = await _webRemixPost('next', {
        'videoId': videoId,
        'isAudioOnly': true,
      });
      final tabs = _dig(nextData, [
        'contents',
        'singleColumnMusicWatchNextResultsRenderer',
        'tabbedRenderer',
        'watchNextTabbedResultsRenderer',
        'tabs',
      ]);
      String? relatedBrowseId;
      if (tabs is List) {
        for (final t in tabs) {
          final bid = _dig(t, ['tabRenderer', 'endpoint', 'browseEndpoint', 'browseId']) as String?;
          if (bid != null && bid.startsWith('MPTRt_')) {
            relatedBrowseId = bid;
            break;
          }
        }
      }
      if (relatedBrowseId == null) {
        // Fallback to radio queue if no MPTRt_ related tab
        final radio = await fetchRadio(videoId);
        return radio
            .map((s) => BrowseItem(
                  id: s.id,
                  title: s.title,
                  subtitle: s.artist,
                  thumbnail: s.thumbnail,
                  kind: 'song',
                  song: s,
                ))
            .toList();
      }
      final relData = await _webRemixPost('browse', {'browseId': relatedBrowseId});
      final contents = _dig(relData, [
        'contents',
        'sectionListRenderer',
        'contents',
      ]);
      final out = <BrowseItem>[];
      if (contents is List) {
        for (final sec in contents) {
          if (sec is! Map<String, dynamic>) continue;
          final shelf = sec['musicCarouselShelfRenderer'] as Map<String, dynamic>?;
          final items = shelf?['contents'];
          if (items is! List) continue;
          for (final raw in items) {
            if (raw is! Map<String, dynamic>) continue;
            final item = _parseTwoRow(raw['musicTwoRowItemRenderer']) ??
                _parseListItem(raw['musicResponsiveListItemRenderer']);
            if (item != null && item.id != videoId) {
              out.add(item);
            }
          }
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  /// Parses pasted YouTube / YouTube Music URLs into video, playlist, or artist targets.
  static ParsedYtLink? parseYouTubeUrl(String raw) {
    final trimmed = raw.trim();
    if (!trimmed.contains('youtu')) return null;
    final uri = Uri.tryParse(trimmed.startsWith('http') ? trimmed : 'https://$trimmed');
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    if (!host.contains('youtube.com') && !host.contains('youtu.be')) return null;

    if (host.contains('youtu.be') && uri.pathSegments.isNotEmpty) {
      return ParsedYtLink('video', uri.pathSegments.first);
    }
    final v = uri.queryParameters['v'];
    if (v != null && v.isNotEmpty) return ParsedYtLink('video', v);
    final list = uri.queryParameters['list'];
    if (list != null && list.isNotEmpty) return ParsedYtLink('playlist', list);
    if (uri.pathSegments.length >= 2 && uri.pathSegments[0] == 'channel') {
      return ParsedYtLink('artist', uri.pathSegments[1]);
    }
    return null;
  }

  /// Fetch full Artist page (banner, monthly listeners, Top Songs, Albums/Singles/Related).
  Future<ArtistData> fetchArtist(String browseId) async {
    final data = await _webRemixPost('browse', {'browseId': browseId});
    final header = _dig(data, ['header', 'musicImmersiveHeaderRenderer']) ??
        _dig(data, ['header', 'musicVisualHeaderRenderer']) ??
        _dig(data, ['header', 'musicDetailHeaderRenderer']);

    final name = header is Map<String, dynamic> ? _runsText(header['title']) : '';
    final sub = header is Map<String, dynamic>
        ? (_runsText(header['monthlyListenerCount']).isNotEmpty
            ? _runsText(header['monthlyListenerCount'])
            : _runsText(header['subscriptionButton']?['subscribeButtonRenderer']?['subscriberCountText']))
        : '';
    final thumb = header is Map<String, dynamic> ? _bestThumb(header['thumbnail']) : '';

    final topSongs = <SongItem>[];
    final shelves = <HomeSection>[];

    final contents = _dig(data, [
      'contents',
      'singleColumnBrowseResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'sectionListRenderer',
      'contents',
    ]);

    if (contents is List) {
      for (final sec in contents) {
        if (sec is! Map<String, dynamic>) continue;
        final songShelf = sec['musicShelfRenderer'] as Map<String, dynamic>?;
        if (songShelf != null) {
          final items = songShelf['contents'];
          if (items is List) {
            for (final raw in items) {
              if (raw is! Map<String, dynamic>) continue;
              final parsed = _parseListItem(raw['musicResponsiveListItemRenderer'], fallbackThumb: thumb);
              if (parsed?.song != null) topSongs.add(parsed!.song!);
            }
          }
        }
        final carousel = sec['musicCarouselShelfRenderer'] as Map<String, dynamic>?;
        if (carousel != null) {
          final title = _runsText(_dig(carousel, ['header', 'musicCarouselShelfBasicHeaderRenderer', 'title']));
          final rawItems = carousel['contents'];
          if (rawItems is List) {
            final parsed = <BrowseItem>[];
            for (final raw in rawItems) {
              if (raw is! Map<String, dynamic>) continue;
              final it = _parseTwoRow(raw['musicTwoRowItemRenderer']) ??
                  _parseListItem(raw['musicResponsiveListItemRenderer']);
              if (it != null) parsed.add(it);
            }
            if (parsed.isNotEmpty) {
              shelves.add(HomeSection(title: title.isEmpty ? 'Releases' : title, items: parsed));
            }
          }
        }
      }
    }

    return ArtistData(
      id: browseId,
      name: name.isEmpty ? 'Artist' : name,
      subtitle: sub,
      thumbnail: thumb,
      topSongs: topSongs,
      shelves: shelves,
    );
  }

  /// Fetch Album or Playlist details and track list.
  Future<CollectionData> fetchCollection(String browseId) async {
    final normalized = (browseId.startsWith('PL') || browseId.startsWith('OLAK') || browseId.startsWith('RDCLAK'))
        ? 'VL$browseId'
        : browseId;
    final data = await _webRemixPost('browse', {'browseId': normalized});

    String title = '';
    String subtitle = '';
    String thumb = '';
    final songs = <SongItem>[];

    // Two-column layout (modern WEB_REMIX)
    final header = _dig(data, [
          'contents',
          'twoColumnBrowseResultsRenderer',
          'tabs',
          0,
          'tabRenderer',
          'content',
          'sectionListRenderer',
          'contents',
          0,
          'musicResponsiveHeaderRenderer',
        ]) ??
        _dig(data, ['header', 'musicDetailHeaderRenderer']);

    if (header is Map<String, dynamic>) {
      title = _runsText(header['title']);
      subtitle = _runsText(header['subtitle']);
      thumb = _bestThumb(header['thumbnail']);
    }

    final secList = _dig(data, [
          'contents',
          'twoColumnBrowseResultsRenderer',
          'secondaryContents',
          'sectionListRenderer',
          'contents',
        ]) ??
        _dig(data, [
          'contents',
          'singleColumnBrowseResultsRenderer',
          'tabs',
          0,
          'tabRenderer',
          'content',
          'sectionListRenderer',
          'contents',
        ]);

    if (secList is List) {
      for (final sec in secList) {
        if (sec is! Map<String, dynamic>) continue;
        final shelf = (sec['musicShelfRenderer'] ?? sec['musicPlaylistShelfRenderer']) as Map<String, dynamic>?;
        final items = shelf?['contents'];
        if (items is! List) continue;
        for (final raw in items) {
          if (raw is! Map<String, dynamic>) continue;
          final parsed = _parseListItem(
            raw['musicResponsiveListItemRenderer'],
            fallbackAlbum: title.isNotEmpty ? title : null,
            fallbackThumb: thumb,
          );
          if (parsed?.song != null) {
            songs.add(parsed!.song!);
          }
        }
      }
    }

    return CollectionData(
      id: browseId,
      title: title.isEmpty ? 'Playlist' : title,
      subtitle: subtitle,
      thumbnail: thumb,
      songs: songs,
    );
  }

  /// Fetch YouTube Music autoplay radio songs for a seed videoId.
  Future<List<SongItem>> fetchRadio(String videoId) async {
    final data = await _webRemixPost('next', {
      'videoId': videoId,
      'playlistId': 'RDAMVM$videoId',
      'params': 'wAEB',
      'isAudioOnly': true,
    });
    final out = <SongItem>[];
    final items = _dig(data, [
      'contents',
      'singleColumnMusicWatchNextResultsRenderer',
      'tabbedRenderer',
      'watchNextTabbedResultsRenderer',
      'tabs',
      0,
      'tabRenderer',
      'content',
      'musicQueueRenderer',
      'content',
      'playlistPanelRenderer',
      'contents',
    ]);
    if (items is! List) return out;
    for (final raw in items) {
      if (raw is! Map<String, dynamic>) continue;
      final r = raw['playlistPanelVideoRenderer'] as Map<String, dynamic>?;
      if (r == null) continue;
      final id = r['videoId'] as String?;
      if (id == null || id.isEmpty || id == videoId) continue;
      final title = _runsText(r['title']);
      final byline = _runsText(r['shortBylineText'] ?? r['longBylineText']);
      final durText = _runsText(r['lengthText']);
      final thumb = _bestThumb(r['thumbnail']);
      out.add(SongItem(
        id: id,
        title: title.isEmpty ? 'Untitled' : title,
        artist: byline.split(' • ').first.trim(),
        durationSecs: _parseDuration(durText),
        thumbnail: thumb,
      ));
    }
    return out;
  }

  Future<String?> _mintClientVisitor(Map<String, dynamic> c, {String? cacheKey}) async {
    final name = cacheKey ?? (c['name'] as String);
    if (c['ownVisitor'] != true) {
      return _ensureVisitorData();
    }
    final existing = _clientVisitorIds[name];
    if (existing != null) return existing;
    try {
      final resp = await _http
          .post(
            Uri.parse('${c['origin']}/youtubei/v1/visitor_id?prettyPrint=false'),
            headers: {
              'User-Agent': c['ua'] as String,
              'Content-Type': 'application/json',
              'X-Goog-Api-Format-Version': c['apiFmt'] as String,
              'X-YouTube-Client-Name': c['id'] as String,
              'X-YouTube-Client-Version': c['version'] as String,
            },
            body: jsonEncode({'context': {'client': c['client']}}),
          )
          .timeout(const Duration(seconds: 5));
      if (resp.statusCode == 200) {
        final j = jsonDecode(resp.body) as Map<String, dynamic>;
        final vd = _dig(j, ['responseContext', 'visitorData']) as String?;
        if (vd != null && vd.isNotEmpty) {
          _clientVisitorIds[name] = vd;
          return vd;
        }
      }
    } catch (_) {}
    return _ensureVisitorData();
  }

  Future<bool> _verifyStreamPlayable(
    String url,
    String ua,
    int? contentLength, {
    required bool probeEnd,
  }) async {
    try {
      final int probeByte;
      final bool sizeKnown;
      if (!probeEnd) {
        probeByte = 0;
        sizeKnown = false;
      } else if (contentLength != null && contentLength > 1024) {
        probeByte = contentLength - 1;
        sizeKnown = true;
      } else {
        probeByte = 2 * 1024 * 1024;
        sizeKnown = false;
      }
      final rangeVal = probeEnd ? 'bytes=$probeByte-$probeByte' : 'bytes=0-1023';
      final req = http.Request('GET', Uri.parse(url))
        ..headers['User-Agent'] = ua
        ..headers['Range'] = rangeVal;
      final streamed = await _http.send(req).timeout(const Duration(seconds: 4));
      final code = streamed.statusCode;
      await streamed.stream.drain<void>().catchError((_) {});
      return (code >= 200 && code < 300) || (!sizeKnown && code == 416);
    } catch (_) {
      return false;
    }
  }

  Future<ResolvedStream?> resolveStream(String videoId, {bool forceRefresh = false}) async {
    if (forceRefresh) {
      _streamCache.remove(videoId);
    } else {
      final cached = _streamCache[videoId];
      if (cached != null && DateTime.now().isBefore(cached.expiresAt)) {
        return cached.stream;
      }
      final pending = _inFlightStreams[videoId];
      if (pending != null) return pending;
    }

    final future = _resolveStreamInternal(videoId, forceRefresh: forceRefresh);
    if (!forceRefresh) {
      _inFlightStreams[videoId] = future;
    }
    try {
      return await future;
    } finally {
      if (_inFlightStreams[videoId] == future) {
        _inFlightStreams.remove(videoId);
      }
    }
  }

  Future<ResolvedStream?> _resolveStreamInternal(String videoId, {bool forceRefresh = false}) async {

    final clients = <Map<String, dynamic>>[
      {
        'key': 'VISIONOS',
        'origin': 'https://www.youtube.com',
        'name': 'VISIONOS',
        'version': '1.04',
        'id': '101',
        'apiFmt': '2',
        'ownVisitor': true,
        'ua': 'com.google.visionos.youtube/1.04(RealityDevice17,1; U; CPU visionOS 26_6_0 like Mac OS X; US)',
        'client': {
          'clientName': 'VISIONOS',
          'clientVersion': '1.04',
          'osName': 'visionOS',
          'osVersion': '26.6.0.23O770',
          'deviceMake': 'Apple',
          'deviceModel': 'RealityDevice17,1',
          'clientScreen': 'WATCH',
          'platform': 'MOBILE',
          'utcOffsetMinutes': 0,
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'key': 'ANDROID_VR',
        'origin': 'https://www.youtube.com',
        'name': 'ANDROID_VR',
        'version': '1.65.10',
        'id': '28',
        'apiFmt': '2',
        'ownVisitor': true,
        'ua': 'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; eureka-user Build/SQ3A.220605.009.A1) gzip',
        'client': {
          'clientName': 'ANDROID_VR',
          'clientVersion': '1.65.10',
          'osName': 'Android',
          'osVersion': '12L',
          'deviceMake': 'Oculus',
          'deviceModel': 'Quest 3',
          'clientScreen': 'WATCH',
          'platform': 'MOBILE',
          'utcOffsetMinutes': 0,
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'key': 'ANDROID_VR_Q2',
        'origin': 'https://www.youtube.com',
        'name': 'ANDROID_VR',
        'version': '1.65.10',
        'id': '28',
        'apiFmt': '2',
        'ownVisitor': true,
        'ua': 'com.google.android.apps.youtube.vr.oculus/1.65.10 (Linux; U; Android 12L; hollywood-user Build/SQ3A.220605.009.A1) gzip',
        'client': {
          'clientName': 'ANDROID_VR',
          'clientVersion': '1.65.10',
          'osName': 'Android',
          'osVersion': '12L',
          'deviceMake': 'Oculus',
          'deviceModel': 'Quest 2',
          'clientScreen': 'WATCH',
          'platform': 'MOBILE',
          'utcOffsetMinutes': 0,
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'key': 'IOS_MUSIC',
        'origin': 'https://music.youtube.com',
        'name': 'IOS_MUSIC',
        'version': '7.27',
        'id': '26',
        'apiFmt': '1',
        'ownVisitor': true,
        'ua': 'com.google.ios.youtubemusic/7.27 (iPhone16,2; U; CPU iOS 18_2 like Mac OS X; en_US)',
        'client': {
          'clientName': 'IOS_MUSIC',
          'clientVersion': '7.27',
          'osName': 'iOS',
          'osVersion': '18.2.0.22C152',
          'deviceMake': 'Apple',
          'deviceModel': 'iPhone16,2',
          'clientScreen': 'WATCH',
          'platform': 'MOBILE',
          'utcOffsetMinutes': 0,
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'key': 'IOS',
        'origin': 'https://music.youtube.com',
        'name': 'IOS',
        'version': '21.03.3',
        'id': '5',
        'apiFmt': '1',
        'ownVisitor': false,
        'ua': 'com.google.ios.youtube/21.03.3 (iPad7,6; U; CPU iPadOS 17_7_10 like Mac OS X; en-US)',
        'client': {
          'clientName': 'IOS',
          'clientVersion': '21.03.3',
          'osName': 'iPadOS',
          'osVersion': '17.7.10.21H450',
          'deviceMake': 'Apple',
          'deviceModel': 'iPad7,6',
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'key': 'TV_EMBEDDED',
        'origin': 'https://www.youtube.com',
        'name': 'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
        'version': '2.0',
        'id': '85',
        'apiFmt': '1',
        'ownVisitor': true,
        'embedUrl': 'https://www.youtube.com/',
        'ua': 'Mozilla/5.0 (ChromiumStylePlatform) Cobalt/Version',
        'client': {
          'clientName': 'TVHTML5_SIMPLY_EMBEDDED_PLAYER',
          'clientVersion': '2.0',
          'clientScreen': 'EMBED',
          'platform': 'TV',
          'utcOffsetMinutes': 0,
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'key': 'ANDROID_TESTSUITE',
        'origin': 'https://www.youtube.com',
        'name': 'ANDROID_TESTSUITE',
        'version': '1.9',
        'id': '30',
        'apiFmt': '2',
        'ownVisitor': true,
        'ua': 'com.google.android.youtube/1.9 (Linux; U; Android 11) gzip',
        'client': {
          'clientName': 'ANDROID_TESTSUITE',
          'clientVersion': '1.9',
          'osName': 'Android',
          'osVersion': '11',
          'androidSdkVersion': 30,
          'clientScreen': 'WATCH',
          'platform': 'MOBILE',
          'utcOffsetMinutes': 0,
          'hl': 'en',
          'gl': 'US',
        },
      },
      {
        'key': 'WEB_EMBEDDED_PLAYER',
        'origin': 'https://www.youtube.com',
        'name': 'WEB_EMBEDDED_PLAYER',
        'version': '1.20260707.01.00',
        'id': '56',
        'apiFmt': '1',
        'ownVisitor': false,
        'embedUrl': 'https://www.youtube.com/',
        'ua': _webUa,
        'client': {
          'clientName': 'WEB_EMBEDDED_PLAYER',
          'clientVersion': '1.20260707.01.00',
          'clientScreen': 'EMBED',
          'hl': 'en',
          'gl': 'US',
        },
      },
    ];

    final startIdx = forceRefresh
        ? ((_lastWorkingClient + 1) % clients.length)
        : _lastWorkingClient.clamp(0, clients.length - 1);

    final now = DateTime.now();
    final anyHealthy = clients.any((c) {
      final k = (c['key'] ?? c['name']) as String;
      final cd = _clientCooldownUntil[k];
      return cd == null || !now.isBefore(cd);
    });

    for (var off = 0; off < clients.length; off++) {
      final idx = (startIdx + off) % clients.length;
      final c = clients[idx];
      final clientKey = (c['key'] ?? c['name']) as String;
      // Skip clients currently in rate-limit / 403 cooldown only when other healthy clients remain
      final cd = _clientCooldownUntil[clientKey];
      if (!forceRefresh && anyHealthy && cd != null && now.isBefore(cd)) continue;
      try {
        if (forceRefresh && c['ownVisitor'] == true) {
          _clientVisitorIds.remove(clientKey);
        }
        final visitor = await _mintClientVisitor(c, cacheKey: clientKey);
        final clientCtx = Map<String, dynamic>.from(c['client'] as Map<String, dynamic>);
        if (visitor != null) clientCtx['visitorData'] = visitor;
        final ua = c['ua'] as String;
        final embedUrl = c['embedUrl'] as String?;

        final resp = await _http
            .post(
              Uri.parse('${c['origin']}/youtubei/v1/player?prettyPrint=false'),
              headers: {
                'User-Agent': ua,
                'Content-Type': 'application/json',
                'Accept-Language': 'en-US,en;q=0.9',
                'X-Goog-Api-Format-Version': c['apiFmt'] as String,
                'X-YouTube-Client-Name': c['id'] as String,
                'X-YouTube-Client-Version': c['version'] as String,
                if (visitor != null) 'X-Goog-Visitor-Id': visitor,
              },
              body: jsonEncode({
                'videoId': videoId,
                'cpn': _newCpn(),
                'contentCheckOk': true,
                'racyCheckOk': true,
                'context': {
                  'client': clientCtx,
                  if (embedUrl != null) 'thirdParty': {'embedUrl': embedUrl},
                },
              }),
            )
            .timeout(const Duration(seconds: 6));
        if (resp.statusCode == 429 || resp.statusCode == 403) {
          _clientCooldownUntil[clientKey] = now.add(const Duration(minutes: 5));
          if (c['ownVisitor'] == true) _clientVisitorIds.remove(clientKey);
          continue;
        }
        if (resp.statusCode != 200) continue;
        final json = jsonDecode(resp.body) as Map<String, dynamic>;
        final playStatus = (_dig(json, ['playabilityStatus', 'status']) ?? '').toString();
        if (playStatus != 'OK') {
          final reason = (_dig(json, ['playabilityStatus', 'reason']) ?? '').toString().toLowerCase();
          if (reason.contains('not a bot') || reason.contains('too many')) {
            _clientCooldownUntil[clientKey] = now.add(const Duration(minutes: 5));
          }
          if (c['ownVisitor'] == true) {
            _clientVisitorIds.remove(clientKey);
          } else {
            _visitorData = null;
          }
          continue;
        }

        final streamingData = json['streamingData'] as Map<String, dynamic>?;
        if (streamingData == null) continue;
        final adaptive = streamingData['adaptiveFormats'];
        final muxedFormats = streamingData['formats'];

        String? bestUrl;
        String? bestMime;
        int? bestLen;
        int bestScore = -1;
        bool isMuxed = false;
        final quality = InnerTubeService.preferredQuality;

        void considerFormats(dynamic list, {required bool allowMuxedVideo}) {
          if (list is! List) return;
          for (final f in list) {
            if (f is! Map<String, dynamic>) continue;
            final rawMime = (f['mimeType'] ?? '').toString();
            final url = f['url'] as String?;
            if (url == null || url.isEmpty) continue;
            final isAudio = rawMime.startsWith('audio/');
            final isMuxedMp4 = allowMuxedVideo && rawMime.startsWith('video/mp4');
            if (!isAudio && !isMuxedMp4) continue;
            final cleanMime = rawMime.split(';').first.trim();
            final br = (f['bitrate'] as num?)?.toInt() ?? 0;
            final cl = int.tryParse((f['contentLength'] ?? '').toString());
            // Strongly prefer audio/mp4 (AAC) > audio/webm (Opus) > muxed video/mp4 fallback
            final formatBonus = cleanMime == 'audio/mp4'
                ? 200000
                : (isAudio ? 100000 : 0);
            final int score;
            if (quality == 'Low') {
              score = 500000 - (br - 72000).abs() + formatBonus;
            } else if (quality == 'High') {
              score = br + formatBonus;
            } else {
              score = br.clamp(0, 165000) + formatBonus;
            }
            if (score > bestScore) {
              bestScore = score;
              bestUrl = url;
              bestMime = isMuxedMp4 ? 'audio/mp4' : cleanMime;
              bestLen = cl;
              isMuxed = isMuxedMp4;
            }
          }
        }

        // 1. Prefer audio-only adaptiveFormats (audio/mp4, audio/webm)
        considerFormats(adaptive, allowMuxedVideo: false);
        // 2. Fallback to muxed formats (video/mp4 with audio) for rare meme/UGC uploads lacking adaptive audio
        if (bestUrl == null) {
          considerFormats(muxedFormats, allowMuxedVideo: true);
        }

        if (bestUrl != null) {
          final isIosClient = c['name'] == 'IOS' || c['name'] == 'IOS_MUSIC';
          final needsFullProbe = isIosClient ||
              (!isMuxed && c['name'] != 'VISIONOS' && bestLen != null && bestLen! > 1024);
          final ok = await _verifyStreamPlayable(
            bestUrl!,
            ua,
            bestLen,
            probeEnd: needsFullProbe,
          );
          if (!ok) {
            if (c['ownVisitor'] == true) _clientVisitorIds.remove(clientKey);
            continue;
          }
          _lastWorkingClient = idx;
          final resolved = ResolvedStream(
            url: bestUrl!,
            userAgent: ua,
            mimeType: bestMime,
            contentLength: bestLen,
          );
          _streamCache[videoId] = _CachedStream(
            resolved,
            DateTime.now().add(const Duration(hours: 4)),
          );
          return resolved;
        }

        // 3. Last-resort HLS manifest fallback (e.g. IOS/VISIONOS when direct adaptive URLs are absent)
        final hlsUrl = streamingData['hlsManifestUrl'] as String?;
        if (hlsUrl != null && hlsUrl.isNotEmpty) {
          _lastWorkingClient = idx;
          final resolved = ResolvedStream(
            url: hlsUrl,
            userAgent: ua,
            mimeType: 'application/vnd.apple.mpegurl',
          );
          _streamCache[videoId] = _CachedStream(
            resolved,
            DateTime.now().add(const Duration(hours: 3)),
          );
          return resolved;
        }
      } on TimeoutException {
        _clientCooldownUntil[clientKey] = now.add(const Duration(seconds: 90));
      } catch (_) {}
    }
    return null;
  }

  Future<String?> resolveStreamUrl(String videoId) async =>
      (await resolveStream(videoId))?.url;

  bool _isUserProfile(String subtitle, Map<String, dynamic>? nav) {
    final pageType = (_dig(nav, [
              'browseEndpoint',
              'browseEndpointContextSupportedConfigs',
              'browseEndpointContextMusicConfig',
              'pageType',
            ]) ??
            '')
        .toString();
    if (pageType == 'MUSIC_PAGE_TYPE_USER_CHANNEL') return true;
    final sub = subtitle.toLowerCase().trim();
    if (sub.startsWith('profile') || sub.contains('• @') || sub.contains('· @')) {
      return true;
    }
    return false;
  }

  BrowseItem? _parseTwoRow(dynamic raw) {
    if (raw is! Map<String, dynamic>) return null;
    final title = _runsText(raw['title']);
    if (title.isEmpty) return null;
    final subtitleObj = raw['subtitle'];
    final subtitle = _runsText(subtitleObj);
    final thumb = _bestThumb(raw['thumbnailRenderer']);
    final nav = raw['navigationEndpoint'] as Map<String, dynamic>?;
    final videoId = _dig(nav, ['watchEndpoint', 'videoId']) as String?;
    final browseId = _dig(nav, ['browseEndpoint', 'browseId']) as String?;

    if (videoId != null && videoId.isNotEmpty) {
      final (artistId, albumId, albumName) = _extractRunBrowseIds(subtitleObj);
      final song = SongItem(
        id: videoId,
        title: title,
        artist: _cleanArtistFromSubtitle(subtitle),
        artistId: artistId,
        album: albumName,
        albumId: albumId,
        thumbnail: thumb,
      );
      return BrowseItem(
        id: videoId,
        title: title,
        subtitle: subtitle,
        thumbnail: thumb,
        kind: 'song',
        song: song,
      );
    }
    if (browseId != null && browseId.isNotEmpty) {
      if (browseId.startsWith('UC') &&
          _isUserProfile(subtitle, raw['navigationEndpoint'] as Map<String, dynamic>?)) {
        return null;
      }
      final kind = browseId.startsWith('UC')
          ? 'artist'
          : (browseId.startsWith('MPREb_') ? 'album' : 'playlist');
      return BrowseItem(
        id: browseId,
        title: title,
        subtitle: subtitle,
        thumbnail: thumb,
        kind: kind,
      );
    }
    return null;
  }

  BrowseItem? _parseTopCard(Map<String, dynamic> card) {
    final title = _runsText(card['title']);
    if (title.isEmpty) return null;
    final subtitle = _runsText(card['subtitle']);
    final thumb = _bestThumb(card['thumbnail']);
    final nav = card['onTap'] as Map<String, dynamic>?;
    final videoId = _dig(nav, ['watchEndpoint', 'videoId']) as String?;
    final browseId = _dig(nav, ['browseEndpoint', 'browseId']) as String?;
    if (videoId != null && videoId.isNotEmpty) {
      final song = SongItem(
        id: videoId,
        title: title,
        artist: _cleanArtistFromSubtitle(subtitle),
        thumbnail: thumb,
      );
      return BrowseItem(
        id: videoId,
        title: title,
        subtitle: subtitle,
        thumbnail: thumb,
        kind: 'song',
        song: song,
      );
    }
    if (browseId != null && browseId.isNotEmpty) {
      if (browseId.startsWith('UC') &&
          _isUserProfile(subtitle, card['onTap'] as Map<String, dynamic>?)) {
        return null;
      }
      final kind = browseId.startsWith('UC')
          ? 'artist'
          : (browseId.startsWith('MPREb_') ? 'album' : 'playlist');
      return BrowseItem(
        id: browseId,
        title: title,
        subtitle: subtitle,
        thumbnail: thumb,
        kind: kind,
      );
    }
    return null;
  }

  BrowseItem? _parseListItem(
    dynamic raw, {
    String? fallbackAlbum,
    String? fallbackThumb,
  }) {
    if (raw is! Map<String, dynamic>) return null;
    final cols = raw['flexColumns'];
    if (cols is! List || cols.isEmpty) return null;

    final title = _runsText(_dig(cols[0], [
      'musicResponsiveListItemFlexColumnRenderer',
      'text',
    ]));
    if (title.isEmpty) return null;

    final subtitleObj = cols.length > 1
        ? _dig(cols[1], [
            'musicResponsiveListItemFlexColumnRenderer',
            'text',
          ])
        : null;
    final subtitle = _runsText(subtitleObj);
    final thirdColObj = cols.length > 2
        ? _dig(cols[2], [
            'musicResponsiveListItemFlexColumnRenderer',
            'text',
          ])
        : null;

    final thumb = _bestThumb(raw['thumbnail']).isNotEmpty
        ? _bestThumb(raw['thumbnail'])
        : (fallbackThumb ?? '');

    final videoId = (_dig(raw, ['playlistItemData', 'videoId']) ??
            _dig(raw, ['navigationEndpoint', 'watchEndpoint', 'videoId']) ??
            _dig(raw, [
              'overlay',
              'musicItemThumbnailOverlayRenderer',
              'content',
              'musicPlayButtonRenderer',
              'playNavigationEndpoint',
              'watchEndpoint',
              'videoId',
            ]) ??
            _dig(cols[0], [
              'musicResponsiveListItemFlexColumnRenderer',
              'text',
              'runs',
              0,
              'navigationEndpoint',
              'watchEndpoint',
              'videoId',
            ]))
        as String?;

    final browseId = (_dig(raw, ['navigationEndpoint', 'browseEndpoint', 'browseId']) ??
            _dig(cols[0], [
              'musicResponsiveListItemFlexColumnRenderer',
              'text',
              'runs',
              0,
              'navigationEndpoint',
              'browseEndpoint',
              'browseId',
            ]))
        as String?;

    int? durSecs;
    final fixedCols = raw['fixedColumns'];
    if (fixedCols is List && fixedCols.isNotEmpty) {
      final dText = _runsText(_dig(fixedCols[0], [
        'musicResponsiveListItemFixedColumnRenderer',
        'text',
      ]));
      durSecs = _parseDuration(dText);
    }
    durSecs ??= _parseDuration(subtitle.split(' • ').last);

    if (videoId != null && videoId.isNotEmpty) {
      final isVid = subtitle.toLowerCase().startsWith('video') ||
          (_dig(raw, [
                    'overlay',
                    'musicItemThumbnailOverlayRenderer',
                    'content',
                    'musicPlayButtonRenderer',
                    'playNavigationEndpoint',
                    'watchEndpoint',
                    'watchEndpointMusicSupportedConfigs',
                    'watchEndpointMusicConfig',
                    'musicVideoType',
                  ]) ==
              'MUSIC_VIDEO_TYPE_OMV');
      final isExplicit = (raw['badges'] is List) &&
          (raw['badges'] as List).any((b) =>
              _dig(b, ['musicInlineBadgeRenderer', 'icon', 'iconType']) ==
              'MUSIC_EXPLICIT_BADGE');
      final (artistId1, albumId1, albumName1) = _extractRunBrowseIds(subtitleObj);
      final (artistId2, albumId2, albumName2) = _extractRunBrowseIds(thirdColObj);
      final song = SongItem(
        id: videoId,
        title: title,
        artist: _cleanArtistFromSubtitle(subtitle),
        artistId: artistId1 ?? artistId2,
        album: fallbackAlbum ?? albumName1 ?? albumName2,
        albumId: albumId1 ?? albumId2,
        durationSecs: durSecs,
        thumbnail: thumb,
        explicit: isExplicit,
      );
      return BrowseItem(
        id: videoId,
        title: title,
        subtitle: subtitle,
        thumbnail: thumb,
        kind: isVid ? 'video' : 'song',
        song: song,
      );
    }
    if (browseId != null && browseId.isNotEmpty) {
      if (browseId.startsWith('UC') &&
          _isUserProfile(subtitle, raw['navigationEndpoint'] as Map<String, dynamic>?)) {
        return null;
      }
      final kind = browseId.startsWith('UC')
          ? 'artist'
          : (browseId.startsWith('MPREb_') ? 'album' : 'playlist');
      return BrowseItem(
        id: browseId,
        title: title,
        subtitle: subtitle,
        thumbnail: thumb,
        kind: kind,
      );
    }
    return null;
  }

  (String?, String?, String?) _extractRunBrowseIds(dynamic textObj) {
    if (textObj is! Map<String, dynamic>) return (null, null, null);
    final runs = textObj['runs'];
    if (runs is! List) return (null, null, null);
    String? artistId;
    String? albumId;
    String? albumName;
    for (final r in runs) {
      if (r is! Map<String, dynamic>) continue;
      final bid = _dig(r, ['navigationEndpoint', 'browseEndpoint', 'browseId']) as String?;
      final txt = (r['text'] ?? '').toString().trim();
      if (bid == null || bid.isEmpty) continue;
      if (bid.startsWith('UC') && artistId == null) {
        artistId = bid;
      } else if (bid.startsWith('MPREb_') && albumId == null) {
        albumId = bid;
        if (txt.isNotEmpty) albumName = txt;
      }
    }
    return (artistId, albumId, albumName);
  }

  String _cleanArtistFromSubtitle(String subtitle) {
    final parts = subtitle
        .split(' • ')
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toList();
    if (parts.isEmpty) return '';
    // Skip leading type label like "Song" or "Video"
    final first = parts.first.toLowerCase();
    if ((first == 'song' || first == 'video' || first == 'episode') && parts.length > 1) {
      return parts[1];
    }
    return parts.first;
  }

  int? _parseDuration(String text) {
    final m = RegExp(r'(\d+):(\d{2})(?::(\d{2}))?').firstMatch(text);
    if (m == null) return null;
    if (m.group(3) != null) {
      return int.parse(m.group(1)!) * 3600 +
          int.parse(m.group(2)!) * 60 +
          int.parse(m.group(3)!);
    }
    return int.parse(m.group(1)!) * 60 + int.parse(m.group(2)!);
  }

  String _runsText(dynamic obj) {
    if (obj is! Map<String, dynamic>) return '';
    final runs = obj['runs'];
    if (runs is! List) return '';
    return runs.map((r) => (r is Map ? (r['text'] ?? '') : '').toString()).join();
  }

  String _bestThumb(dynamic obj) {
    dynamic thumbs = _dig(obj, ['musicThumbnailRenderer', 'thumbnail', 'thumbnails']) ??
        _dig(obj, ['thumbnail', 'thumbnails']) ??
        _dig(obj, ['thumbnails']);
    if (thumbs is! List || thumbs.isEmpty) return '';
    final last = thumbs.last;
    if (last is Map<String, dynamic>) {
      final url = (last['url'] ?? '').toString();
      // Upgrade tiny YouTube Music square thumbs to crisp 544x544
      return url.replaceAll(RegExp(r'w\d+-h\d+'), 'w544-h544');
    }
    return '';
  }

  dynamic _dig(dynamic root, List<Object> path) {
    dynamic cur = root;
    for (final step in path) {
      if (step is String && cur is Map<String, dynamic>) {
        cur = cur[step];
      } else if (step is int && cur is List && step >= 0 && step < cur.length) {
        cur = cur[step];
      } else {
        return null;
      }
    }
    return cur;
  }
}
