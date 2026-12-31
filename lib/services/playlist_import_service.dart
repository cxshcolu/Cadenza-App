import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../models/song.dart';
import 'innertube_service.dart';
import 'playlist_share_service.dart';

class ImportedPlaylist {
  final String name;
  final String source;
  final List<SongItem> songs;
  final int totalFound;

  const ImportedPlaylist({
    required this.name,
    required this.source,
    required this.songs,
    required this.totalFound,
  });
}

class _TrackQuery {
  final String title;
  final String artist;
  const _TrackQuery(this.title, this.artist);
}

typedef ImportProgressCallback = void Function(String status, int current, int total);

/// Imports public playlists from Spotify, Apple Music, YouTube / YouTube Music,
/// and Cadenza share links, auto-matching external tracks via InnerTube search.
class PlaylistImportService {
  static const _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/131.0.0.0 Safari/537.36';

  static final _spotifyPlaylistRe = RegExp(
    r'open\.spotify\.com/(?:intl-[a-z]{2}/)?(?:embed/)?playlist/([A-Za-z0-9]+)',
    caseSensitive: false,
  );
  static final _spotifyUriRe = RegExp(
    r'spotify:playlist:([A-Za-z0-9]+)',
    caseSensitive: false,
  );

  /// Extracts the first URL or Spotify URI from pasted text.
  static String extractCandidateUrl(String raw) {
    final trimmed = raw.trim();
    final match = RegExp(r'(https?://\S+|cadenza://\S+|spotify:playlist:[A-Za-z0-9]+)')
        .firstMatch(trimmed);
    return match?.group(0) ?? trimmed;
  }

  /// Returns a human-readable source label for a pasted link, or null if unrecognized.
  static String? detectSource(String raw) {
    final candidate = extractCandidateUrl(raw);
    if (candidate.isEmpty) return null;
    if (PlaylistShareService.decodeShareLink(candidate) != null) return 'Cadenza';
    if (_extractSpotifyPlaylistId(candidate) != null) return 'Spotify';
    final uri = Uri.tryParse(candidate);
    if (uri != null) {
      final host = uri.host.toLowerCase();
      if (host.contains('music.apple.com') && uri.path.toLowerCase().contains('/playlist/')) {
        return 'Apple Music';
      }
      if (uri.queryParameters.containsKey('list') &&
          (host.contains('youtube.com') || host.contains('youtu.be'))) {
        return 'YouTube Music';
      }
    }
    return null;
  }

  static String? _extractSpotifyPlaylistId(String input) {
    final m1 = _spotifyPlaylistRe.firstMatch(input);
    if (m1 != null) return m1.group(1);
    final m2 = _spotifyUriRe.firstMatch(input);
    if (m2 != null) return m2.group(1);
    return null;
  }

  /// Imports a playlist from Spotify, Apple Music, YouTube/YT Music, or Cadenza share links.
  static Future<ImportedPlaylist?> importFromUrl(
    String rawInput,
    InnerTubeService yt, {
    ImportProgressCallback? onProgress,
  }) async {
    final candidate = extractCandidateUrl(rawInput);
    if (candidate.isEmpty) return null;

    // 1. Cadenza Share Link (resolve real track names/artists if link only had IDs!)
    final shared = PlaylistShareService.decodeShareLink(candidate);
    if (shared != null && shared.songs.isNotEmpty) {
      final needsResolve = shared.songs.any(
        (s) => s.artist == 'Shared Track' || RegExp(r'^Track \d+$').hasMatch(s.title),
      );
      final resolvedSongs = <SongItem>[];
      if (!needsResolve) {
        onProgress?.call('Restoring Cadenza playlist...', shared.songs.length, shared.songs.length);
        resolvedSongs.addAll(shared.songs);
      } else {
        for (var i = 0; i < shared.songs.length; i++) {
          final s = shared.songs[i];
          onProgress?.call(
            'Resolving track ${i + 1} / ${shared.songs.length}...',
            i + 1,
            shared.songs.length,
          );
          if (s.artist != 'Shared Track' && !RegExp(r'^Track \d+$').hasMatch(s.title)) {
            resolvedSongs.add(s);
            continue;
          }
          SongItem? hydrated;
          try {
            // Try YouTube oEmbed first (fast, lightweight, always returns exact title + channel)
            final oembedResp = await http
                .get(
                  Uri.parse('https://www.youtube.com/oembed?url=https://www.youtube.com/watch?v=${Uri.encodeComponent(s.id)}&format=json'),
                  headers: const {'User-Agent': _browserUa},
                )
                .timeout(const Duration(seconds: 5));
            if (oembedResp.statusCode == 200) {
              final j = jsonDecode(oembedResp.body);
              if (j is Map) {
                final title = (j['title'] ?? '').toString().trim();
                final rawAuthor = (j['author_name'] ?? '').toString().trim();
                final artist = rawAuthor
                    .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
                    .replaceAll(RegExp(r'\s*VEVO$', caseSensitive: false), '')
                    .trim();
                if (title.isNotEmpty) {
                  hydrated = SongItem(
                    id: s.id,
                    title: title,
                    artist: artist.isNotEmpty ? artist : 'Unknown Artist',
                    thumbnail: (j['thumbnail_url'] ?? s.thumbnail).toString(),
                    durationSecs: s.durationSecs,
                  );
                }
              }
            }
          } catch (_) {}
          if (hydrated == null) {
            try {
              final hits = await yt.search(s.id, filter: 'songs');
              final exact = hits.where((h) => h.song?.id == s.id).firstOrNull?.song ??
                  hits.where((h) => h.song != null).firstOrNull?.song;
              if (exact != null) hydrated = exact;
            } catch (_) {}
          }
          resolvedSongs.add(hydrated ?? s);
        }
      }
      return ImportedPlaylist(
        name: shared.name,
        source: 'Cadenza',
        songs: resolvedSongs,
        totalFound: resolvedSongs.length,
      );
    }

    // 2. Spotify Playlist
    final spotifyId = _extractSpotifyPlaylistId(candidate);
    if (spotifyId != null) {
      return _importSpotify(spotifyId, yt, onProgress: onProgress);
    }

    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();

    // 3. Apple Music Playlist
    if (host.contains('music.apple.com') && uri.path.toLowerCase().contains('/playlist/')) {
      return _importAppleMusic(uri, yt, onProgress: onProgress);
    }

    // 4. YouTube / YouTube Music Playlist
    if (uri.queryParameters.containsKey('list')) {
      final listId = uri.queryParameters['list']!;
      final browseId = listId.startsWith('VL') ? listId : 'VL$listId';
      onProgress?.call('Fetching YouTube playlist...', 0, 0);
      final col = await yt.fetchCollection(browseId);
      final name = col.title.trim().isNotEmpty ? col.title.trim() : 'Imported YT Playlist';
      return ImportedPlaylist(
        name: name,
        source: 'YouTube Music',
        songs: col.songs,
        totalFound: col.songs.length,
      );
    }

    return null;
  }

  static Future<ImportedPlaylist> _importSpotify(
    String playlistId,
    InnerTubeService yt, {
    ImportProgressCallback? onProgress,
  }) async {
    onProgress?.call('Fetching Spotify playlist...', 0, 0);
    final embedUrl = Uri.parse('https://open.spotify.com/embed/playlist/$playlistId');
    final resp = await http.get(
      embedUrl,
      headers: const {
        'User-Agent': _browserUa,
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'en-US,en;q=0.9',
      },
    ).timeout(const Duration(seconds: 15));

    if (resp.statusCode != 200) {
      throw Exception('Spotify returned HTTP ${resp.statusCode}');
    }

    final html = resp.body;
    String title = 'Spotify Playlist';
    final queries = <_TrackQuery>[];

    // Strategy 1: Parse __NEXT_DATA__ JSON blob from embed HTML
    final nextDataRe = RegExp(
      r'<script[^>]*id=["\x27]__NEXT_DATA__["\x27][^>]*>(.*?)</script>',
      dotAll: true,
      caseSensitive: false,
    );
    final nextMatch = nextDataRe.firstMatch(html);
    if (nextMatch != null) {
      try {
        final decoded = jsonDecode(nextMatch.group(1)!);
        final entity = _findSpotifyEntity(decoded);
        if (entity != null) {
          final rawName = (entity['name'] ?? entity['title'] ?? '').toString().trim();
          if (rawName.isNotEmpty) title = _cleanText(rawName);
          final trackList = entity['trackList'];
          if (trackList is List) {
            for (final item in trackList.whereType<Map>()) {
              final t = _cleanText((item['title'] ?? item['name'] ?? '').toString());
              final a = _cleanText((item['subtitle'] ?? item['artist'] ?? '').toString());
              if (t.isNotEmpty) {
                queries.add(_TrackQuery(t, a));
              }
            }
          }
        }
      } catch (_) {}
    }

    // Strategy 2: Fallback direct "trackList":[...] JSON extraction
    if (queries.isEmpty) {
      final rawTrackList = _extractJsonArrayAfterKey(html, '"trackList"');
      if (rawTrackList != null) {
        try {
          final decoded = jsonDecode(rawTrackList);
          if (decoded is List) {
            for (final item in decoded.whereType<Map>()) {
              final t = _cleanText((item['title'] ?? item['name'] ?? '').toString());
              final a = _cleanText((item['subtitle'] ?? item['artist'] ?? '').toString());
              if (t.isNotEmpty) {
                queries.add(_TrackQuery(t, a));
              }
            }
          }
        } catch (_) {}
      }
      final titleTag = _extractMetaOrTitle(html);
      if (titleTag != null && titleTag.isNotEmpty) {
        title = titleTag.replaceAll(RegExp(r'\s*[-|]\s*playlist.*$', caseSensitive: false), '').trim();
      }
    }

    if (queries.isEmpty) {
      return ImportedPlaylist(
        name: title,
        source: 'Spotify',
        songs: const [],
        totalFound: 0,
      );
    }

    final matched = await _matchTracksOnYouTube(queries, yt, onProgress: onProgress);
    return ImportedPlaylist(
      name: title.isEmpty ? 'Spotify Playlist' : title,
      source: 'Spotify',
      songs: matched,
      totalFound: queries.length,
    );
  }

  static Future<ImportedPlaylist> _importAppleMusic(
    Uri url,
    InnerTubeService yt, {
    ImportProgressCallback? onProgress,
  }) async {
    onProgress?.call('Fetching Apple Music playlist...', 0, 0);
    final resp = await http.get(
      url,
      headers: const {
        'User-Agent': _browserUa,
        'Accept': 'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
        'Accept-Language': 'en-US,en;q=0.9',
      },
    ).timeout(const Duration(seconds: 15));

    if (resp.statusCode != 200) {
      throw Exception('Apple Music returned HTTP ${resp.statusCode}');
    }

    final html = resp.body;
    String title = 'Apple Music Playlist';
    final queries = <_TrackQuery>[];
    final seenPairs = <String>{};

    void addQuery(String t, String a) {
      final cleanT = _cleanText(t);
      final cleanA = _cleanText(a);
      if (cleanT.isEmpty) return;
      final key = '${cleanT.toLowerCase()}|${cleanA.toLowerCase()}';
      if (seenPairs.add(key)) {
        queries.add(_TrackQuery(cleanT, cleanA));
      }
    }

    // Strategy 1: Parse <script type="application/ld+json"> MusicPlaylist / MusicRecording
    final ldJsonRe = RegExp(
      r'<script[^>]*type=["\x27]application/ld\+json["\x27][^>]*>(.*?)</script>',
      dotAll: true,
      caseSensitive: false,
    );
    for (final m in ldJsonRe.allMatches(html)) {
      try {
        final decoded = jsonDecode(m.group(1)!.trim());
        _extractAppleLdJson(decoded, (plTitle) {
          if (plTitle.isNotEmpty) title = _cleanText(plTitle);
        }, addQuery);
      } catch (_) {}
    }

    // Strategy 2: Parse serialized-server-data JSON if LD+JSON had no tracks
    if (queries.isEmpty) {
      final serializedRe = RegExp(
        r'<script[^>]*id=["\x27]serialized-server-data["\x27][^>]*>(.*?)</script>',
        dotAll: true,
        caseSensitive: false,
      );
      final sm = serializedRe.firstMatch(html);
      if (sm != null) {
        try {
          final decoded = jsonDecode(sm.group(1)!.trim());
          _walkAppleSerializedTracks(decoded, addQuery);
        } catch (_) {}
      }
    }

    // Fallback playlist title from og:title or <title>
    if (title == 'Apple Music Playlist' || title.isEmpty) {
      final metaTitle = _extractMetaOrTitle(html);
      if (metaTitle != null && metaTitle.isNotEmpty) {
        title = metaTitle
            .replaceAll(RegExp(r'\s*[-–—|]\s*Apple Music.*$', caseSensitive: false), '')
            .replaceAll(RegExp(r'^‎+'), '')
            .trim();
      }
    }

    if (queries.isEmpty) {
      return ImportedPlaylist(
        name: title.isEmpty ? 'Apple Music Playlist' : title,
        source: 'Apple Music',
        songs: const [],
        totalFound: 0,
      );
    }

    final matched = await _matchTracksOnYouTube(queries, yt, onProgress: onProgress);
    return ImportedPlaylist(
      name: title.isEmpty ? 'Apple Music Playlist' : title,
      source: 'Apple Music',
      songs: matched,
      totalFound: queries.length,
    );
  }

  static Map<String, dynamic>? _findSpotifyEntity(dynamic node) {
    if (node is Map) {
      final map = Map<String, dynamic>.from(node);
      if (map['trackList'] is List) return map;
      for (final val in map.values) {
        final found = _findSpotifyEntity(val);
        if (found != null) return found;
      }
    } else if (node is List) {
      for (final item in node) {
        final found = _findSpotifyEntity(item);
        if (found != null) return found;
      }
    }
    return null;
  }

  static void _extractAppleLdJson(
    dynamic node,
    void Function(String title) onTitle,
    void Function(String title, String artist) onTrack,
  ) {
    if (node is List) {
      for (final item in node) {
        _extractAppleLdJson(item, onTitle, onTrack);
      }
      return;
    }
    if (node is! Map) return;

    final type = (node['@type'] ?? '').toString();
    if (type == 'MusicPlaylist') {
      final name = (node['name'] ?? '').toString().trim();
      if (name.isNotEmpty) onTitle(name);
      final tracks = node['track'];
      if (tracks is List) {
        for (final t in tracks.whereType<Map>()) {
          final songName = (t['name'] ?? '').toString().trim();
          final artist = _extractLdArtist(t['byArtist'] ?? t['author']);
          if (songName.isNotEmpty) onTrack(songName, artist);
        }
      }
    } else if (type == 'MusicRecording') {
      final songName = (node['name'] ?? '').toString().trim();
      final artist = _extractLdArtist(node['byArtist'] ?? node['author']);
      if (songName.isNotEmpty) onTrack(songName, artist);
    }

    if (node['@graph'] != null) {
      _extractAppleLdJson(node['@graph'], onTitle, onTrack);
    }
  }

  static String _extractLdArtist(dynamic raw) {
    if (raw is String) return raw.trim();
    if (raw is Map) return (raw['name'] ?? '').toString().trim();
    if (raw is List) {
      return raw
          .map(_extractLdArtist)
          .where((s) => s.isNotEmpty)
          .join(', ');
    }
    return '';
  }

  static void _walkAppleSerializedTracks(
    dynamic node,
    void Function(String title, String artist) onTrack,
  ) {
    if (node is List) {
      for (final item in node) {
        _walkAppleSerializedTracks(item, onTrack);
      }
      return;
    }
    if (node is! Map) return;

    final title = (node['title'] ?? node['songName'] ?? '').toString().trim();
    final artistName = (node['artistName'] ?? '').toString().trim();
    if (title.isNotEmpty && artistName.isNotEmpty) {
      // Ensure it looks like a track lockup (has duration or contentDescriptor or playAction)
      if (node.containsKey('duration') ||
          node.containsKey('durationInMillis') ||
          node.containsKey('playAction') ||
          node.containsKey('contentDescriptor')) {
        onTrack(title, artistName);
        return;
      }
    }

    // Also check subtitleLinks pattern used by Apple Music track lockups
    if (title.isNotEmpty && node['subtitleLinks'] is List) {
      final links = node['subtitleLinks'] as List;
      final artists = links
          .whereType<Map>()
          .map((m) => (m['title'] ?? '').toString().trim())
          .where((s) => s.isNotEmpty)
          .join(', ');
      if (artists.isNotEmpty && (node.containsKey('duration') || node.containsKey('playAction'))) {
        onTrack(title, artists);
        return;
      }
    }

    for (final val in node.values) {
      if (val is Map || val is List) {
        _walkAppleSerializedTracks(val, onTrack);
      }
    }
  }

  static String? _extractJsonArrayAfterKey(String text, String keyToken) {
    final idx = text.indexOf(keyToken);
    if (idx < 0) return null;
    final start = text.indexOf('[', idx + keyToken.length);
    if (start < 0) return null;

    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < text.length; i++) {
      final ch = text.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (ch == 92) {
          escaped = true;
        } else if (ch == 34) {
          inString = false;
        }
      } else {
        if (ch == 34) {
          inString = true;
        } else if (ch == 91) {
          depth++;
        } else if (ch == 93) {
          depth--;
          if (depth == 0) {
            return text.substring(start, i + 1);
          }
        }
      }
    }
    return null;
  }

  static String? _extractMetaOrTitle(String html) {
    final ogRe = RegExp(
      r'<meta[^>]*property=["\x27]og:title["\x27][^>]*content=["\x27]([^"\x27]+)["\x27]',
      caseSensitive: false,
    );
    final ogMatch = ogRe.firstMatch(html);
    if (ogMatch != null) return _cleanText(ogMatch.group(1)!);

    final titleRe = RegExp(r'<title[^>]*>(.*?)</title>', dotAll: true, caseSensitive: false);
    final titleMatch = titleRe.firstMatch(html);
    if (titleMatch != null) return _cleanText(titleMatch.group(1)!);
    return null;
  }

  static String _cleanText(String input) {
    return input
        .replaceAll('\u00a0', ' ')
        .replaceAll('&amp;', '&')
        .replaceAll('&quot;', '"')
        .replaceAll('&#39;', "'")
        .replaceAll('&#x27;', "'")
        .replaceAll('&lt;', '<')
        .replaceAll('&gt;', '>')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
  }

  static Future<List<SongItem>> _matchTracksOnYouTube(
    List<_TrackQuery> queries,
    InnerTubeService yt, {
    ImportProgressCallback? onProgress,
  }) async {
    final capped = queries.take(100).toList();
    final total = capped.length;
    final results = List<SongItem?>.filled(total, null);
    var completed = 0;

    onProgress?.call('Matching 0 / $total tracks...', 0, total);

    const batchSize = 3;
    for (var start = 0; start < total; start += batchSize) {
      final end = (start + batchSize < total) ? start + batchSize : total;
      await Future.wait([
        for (var i = start; i < end; i++)
          () async {
            final q = capped[i];
            try {
              final searchQuery = q.artist.isNotEmpty ? '${q.title} ${q.artist}' : q.title;
              final hits = await yt.search(searchQuery, filter: 'songs');
              final songHits = hits.where((b) => b.song != null).map((b) => b.song!).toList();
              if (songHits.isNotEmpty) {
                SongItem pick = songHits.first;
                if (q.artist.isNotEmpty) {
                  final artistNeedle = q.artist.toLowerCase().split(',').first.trim();
                  for (final candidate in songHits.take(4)) {
                    if (candidate.artist.toLowerCase().contains(artistNeedle)) {
                      pick = candidate;
                      break;
                    }
                  }
                }
                results[i] = pick;
              }
            } catch (_) {}
            completed++;
            onProgress?.call('Matching $completed / $total tracks...', completed, total);
          }(),
      ]);
    }

    final seenIds = <String>{};
    final out = <SongItem>[];
    for (final s in results) {
      if (s != null && s.id.isNotEmpty && seenIds.add(s.id)) {
        out.add(s);
      }
    }
    return out;
  }
}
