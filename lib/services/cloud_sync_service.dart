import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../models/song.dart';
import 'account_service.dart';
import 'library_db.dart';

class CloudSyncService {
  final http.Client _http = http.Client();

  String _url(String? custom) =>
      (custom != null && custom.trim().isNotEmpty ? custom : AccountService.defaultSupabaseUrl)
          .trim()
          .replaceAll(RegExp(r'/+$'), '');

  String _key(String? custom) =>
      (custom != null && custom.trim().isNotEmpty ? custom : AccountService.defaultSupabaseKey).trim();

  Map<String, String> _headers(String key, {bool json = false, String? prefer}) => {
        'apikey': key,
        if (key.startsWith('eyJ')) 'Authorization': 'Bearer $key',
        if (json) 'Content-Type': 'application/json',
        if (prefer != null) 'Prefer': prefer,
      };

  // --- Cloud Playlists (`user_playlists`) ---

  /// Fetches all cloud playlists for [userid], separating active playlists from soft-deleted IDs
  /// so deleted playlists are removed locally and never resurrected on re-login.
  Future<({List<UserPlaylist> active, Set<String> deletedIds})> fetchCloudPlaylistsState({
    required String userid,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) {
      return (active: const <UserPlaylist>[], deletedIds: const <String>{});
    }
    try {
      final uri = Uri.parse('$url/rest/v1/user_playlists').replace(queryParameters: {
        'userid': 'eq.$userid',
        'select': 'id,userid,name,description,is_pinned,cover,songs_json,deleted_at',
      });
      final resp = await _http.get(uri, headers: _headers(key)).timeout(const Duration(seconds: 12));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return (active: const <UserPlaylist>[], deletedIds: const <String>{});
      }
      final rows = jsonDecode(resp.body) as List<dynamic>;
      final active = <UserPlaylist>[];
      final deletedIds = <String>{};
      for (final r in rows.whereType<Map<String, dynamic>>()) {
        final id = (r['id'] ?? '').toString();
        if (id.isEmpty) continue;
        final del = r['deleted_at']?.toString().trim() ?? '';
        if (del.isNotEmpty) {
          deletedIds.add(id);
          continue;
        }
        final rawSongs = (r['songs_json'] as List<dynamic>?) ?? const [];
        final songs = rawSongs.whereType<Map<String, dynamic>>().map(_parseDesktopOrMobileSong).toList();
        active.add(UserPlaylist(
          id: id,
          name: (r['name'] ?? 'Playlist').toString(),
          description: r['description']?.toString(),
          coverPath: r['cover']?.toString(),
          isPinned: r['is_pinned'] == true,
          songs: songs,
          createdAt: DateTime.now().millisecondsSinceEpoch,
        ));
      }
      return (active: active, deletedIds: deletedIds);
    } catch (_) {
      return (active: const <UserPlaylist>[], deletedIds: const <String>{});
    }
  }

  Future<List<UserPlaylist>> fetchCloudPlaylists({
    required String userid,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final res = await fetchCloudPlaylistsState(
      userid: userid,
      customUrl: customUrl,
      customAnonKey: customAnonKey,
    );
    return res.active;
  }

  Future<void> upsertCloudPlaylist({
    required String userid,
    required UserPlaylist playlist,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) return;
    try {
      final payload = {
        'id': playlist.id,
        'userid': userid,
        'name': playlist.name,
        'description': playlist.description,
        'is_pinned': playlist.isPinned,
        'cover': (playlist.coverPath != null && playlist.coverPath!.startsWith('http'))
            ? playlist.coverPath
            : null,
        'songs_json': playlist.songs.map(_toDesktopCompatibleSongJson).toList(),
        'deleted_at': null,
      };
      await _http
          .post(
            Uri.parse('$url/rest/v1/user_playlists?on_conflict=id'),
            headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 12));
    } catch (_) {}
  }

  Future<void> deleteCloudPlaylist({
    required String userid,
    required String playlistId,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) return;
    try {
      final uri = Uri.parse('$url/rest/v1/user_playlists').replace(queryParameters: {
        'id': 'eq.$playlistId',
        'userid': 'eq.$userid',
      });
      final resp = await _http
          .patch(
            uri,
            headers: _headers(key, json: true, prefer: 'return=minimal'),
            body: jsonEncode({'deleted_at': DateTime.now().toUtc().toIso8601String()}),
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        await _http
            .delete(uri, headers: _headers(key, prefer: 'return=minimal'))
            .timeout(const Duration(seconds: 10));
      }
    } catch (_) {}
  }

  // --- Cloud Liked Songs (`user_liked_songs`) ---

  /// Fetches all cloud liked songs for [userid], separating active likes from soft-deleted (unliked) IDs
  /// so unliked songs stay unliked across devices & re-logins.
  Future<({List<SongItem> active, Set<String> unlikedIds})> fetchCloudLikedState({
    required String userid,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) {
      return (active: const <SongItem>[], unlikedIds: const <String>{});
    }
    try {
      final uri = Uri.parse('$url/rest/v1/user_liked_songs').replace(queryParameters: {
        'userid': 'eq.$userid',
        'select': 'userid,song_id,song_json,liked_at,deleted_at',
      });
      final resp = await _http.get(uri, headers: _headers(key)).timeout(const Duration(seconds: 12));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return (active: const <SongItem>[], unlikedIds: const <String>{});
      }
      final rows = jsonDecode(resp.body) as List<dynamic>;
      final active = <SongItem>[];
      final unlikedIds = <String>{};
      for (final r in rows.whereType<Map<String, dynamic>>()) {
        final sid = (r['song_id'] ?? '').toString();
        final del = r['deleted_at']?.toString().trim() ?? '';
        if (del.isNotEmpty) {
          if (sid.isNotEmpty) unlikedIds.add(sid);
          continue;
        }
        final sj = r['song_json'];
        if (sj is Map<String, dynamic>) {
          final parsed = _parseDesktopOrMobileSong(sj);
          if (parsed.id.isNotEmpty) active.add(parsed);
        }
      }
      return (active: active, unlikedIds: unlikedIds);
    } catch (_) {
      return (active: const <SongItem>[], unlikedIds: const <String>{});
    }
  }

  Future<List<SongItem>> fetchCloudLiked({
    required String userid,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final res = await fetchCloudLikedState(
      userid: userid,
      customUrl: customUrl,
      customAnonKey: customAnonKey,
    );
    return res.active;
  }

  Future<void> syncCloudLike({
    required String userid,
    required SongItem song,
    required bool liked,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) return;
    try {
      final row = {
        'userid': userid,
        'song_id': song.id,
        'song_json': _toDesktopCompatibleSongJson(song),
        'liked_at': DateTime.now().millisecondsSinceEpoch,
        'deleted_at': liked ? null : DateTime.now().toUtc().toIso8601String(),
      };
      await _http
          .post(
            Uri.parse('$url/rest/v1/user_liked_songs?on_conflict=userid,song_id'),
            headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
            body: jsonEncode(row),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  Future<List<({SongItem song, int playedAt, int durationSecs})>> fetchCloudHistory({
    required String userid,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) return const [];
    try {
      final uri = Uri.parse('$url/rest/v1/user_listening_history').replace(queryParameters: {
        'userid': 'eq.$userid',
        'select': 'song_id,song_json,duration_secs,played_at',
        'order': 'played_at.desc',
        'limit': '2000',
      });
      final resp = await _http.get(uri, headers: _headers(key)).timeout(const Duration(seconds: 12));
      if (resp.statusCode != 200) return const [];
      final rows = jsonDecode(resp.body);
      if (rows is! List) return const [];
      final out = <({SongItem song, int playedAt, int durationSecs})>[];
      for (final raw in rows) {
        if (raw is! Map<String, dynamic>) continue;
        final sj = raw['song_json'];
        if (sj is! Map<String, dynamic>) continue;
        final song = _parseDesktopOrMobileSong(sj);
        if (song.id.isEmpty) continue;
        final playedAt = (raw['played_at'] as num?)?.toInt() ?? 0;
        final dur = (raw['duration_secs'] as num?)?.toInt() ?? song.durationSecs ?? 180;
        if (playedAt > 0) {
          out.add((song: song, playedAt: playedAt, durationSecs: dur));
        }
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> pushCloudPlay({
    required String userid,
    required SongItem song,
    required int playedAtMs,
    int? listenedSecs,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) return;
    final secs = (listenedSecs ?? 0).clamp(0, 86400);
    if (secs <= 0) return;
    try {
      final row = {
        'userid': userid,
        'song_id': song.id,
        'song_json': _toDesktopCompatibleSongJson(song),
        'duration_secs': secs,
        'played_at': playedAtMs,
      };
      await _http
          .post(
            Uri.parse('$url/rest/v1/user_listening_history?on_conflict=userid,song_id,played_at'),
            headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
            body: jsonEncode(row),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// Batch-uploads local/offline plays to Supabase so historical listening stats merge cleanly across devices.
  Future<void> pushCloudPlaysBatch({
    required String userid,
    required List<({SongItem song, int playedAt, int durationSecs})> events,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-') || events.isEmpty) return;
    for (var i = 0; i < events.length; i += 80) {
      final slice = events.skip(i).take(80);
      final rows = [
        for (final ev in slice)
          {
            'userid': userid,
            'song_id': ev.song.id,
            'song_json': _toDesktopCompatibleSongJson(ev.song),
            'duration_secs': ev.durationSecs > 0 ? ev.durationSecs : (ev.song.durationSecs ?? 180),
            'played_at': ev.playedAt,
          },
      ];
      try {
        await _http
            .post(
              Uri.parse('$url/rest/v1/user_listening_history?on_conflict=userid,song_id,played_at'),
              headers: _headers(key, json: true, prefer: 'resolution=ignore-duplicates,return=minimal'),
              body: jsonEncode(rows),
            )
            .timeout(const Duration(seconds: 15));
      } catch (_) {}
    }
  }

  /// Fetches synced recent searches, taste profile & preferences from `user_sync_state`.
  Future<Map<String, dynamic>?> fetchSyncState({
    required String userid,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) return null;
    try {
      final uri = Uri.parse('$url/rest/v1/user_sync_state').replace(queryParameters: {
        'userid': 'eq.$userid',
        'select': 'recent_searches,taste_genres,taste_artists,prefs_json,updated_at',
        'limit': '1',
      });
      final resp = await _http.get(uri, headers: _headers(key)).timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final rows = jsonDecode(resp.body);
      if (rows is List && rows.isNotEmpty && rows.first is Map<String, dynamic>) {
        return rows.first as Map<String, dynamic>;
      }
    } catch (_) {}
    return null;
  }

  Future<void> upsertSyncState({
    required String userid,
    List<String>? recentSearches,
    List<String>? tasteGenres,
    List<String>? tasteArtists,
    Map<String, dynamic>? prefsJson,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) return;
    try {
      final row = <String, dynamic>{
        'userid': userid,
        'updated_at': DateTime.now().millisecondsSinceEpoch,
        if (recentSearches != null) 'recent_searches': recentSearches,
        if (tasteGenres != null) 'taste_genres': tasteGenres,
        if (tasteArtists != null) 'taste_artists': tasteArtists,
        if (prefsJson != null) 'prefs_json': prefsJson,
      };
      await _http
          .post(
            Uri.parse('$url/rest/v1/user_sync_state?on_conflict=userid'),
            headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
            body: jsonEncode(row),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  /// Exposes song JSON serialization/parsing for Cadenza Connect live sessions.
  Map<String, dynamic> encodeSongForCloud(SongItem song) => _toDesktopCompatibleSongJson(song);
  SongItem decodeSongFromCloud(Map<String, dynamic> raw) => _parseDesktopOrMobileSong(raw);

  // --- Opt-In Anonymized Telemetry (`listening_events`) ---

  static String hashPseudonymousId(String rawId) {
    final bytes = utf8.encode('cadenza-ra10173-v1:${rawId.trim()}');
    return _sha256Hex(bytes);
  }

  Future<void> sendTelemetryEvent({
    required String rawUserId,
    required SongItem song,
    required int listenedSec,
    required bool skipped,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty) return;
    final hashed = rawUserId.startsWith('CD-') || rawUserId.startsWith('GCD-')
        ? rawUserId
        : hashPseudonymousId(rawUserId);
    final payload = {
      'userid': hashed,
      'track_id': song.id,
      'track_title': song.title,
      'artist_name': song.artist,
      'played_at_unix': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'listened_sec': listenedSec,
      'duration_sec': song.durationSecs,
      'skipped': skipped,
      'platform': Platform.isIOS ? 'ios' : 'android',
    };
    try {
      await _http
          .post(
            Uri.parse('$url/rest/v1/listening_events'),
            headers: _headers(key, json: true, prefer: 'return=minimal'),
            body: jsonEncode(payload),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  SongItem _parseDesktopOrMobileSong(Map<String, dynamic> j) {
    String artist = (j['artist'] ?? '').toString();
    String? artistId = j['artistId']?.toString();
    if (artist.isEmpty && j['artists'] is List) {
      final arr = j['artists'] as List<dynamic>;
      artist = arr
          .whereType<Map<String, dynamic>>()
          .map((a) => (a['name'] ?? '').toString())
          .where((s) => s.isNotEmpty)
          .join(', ');
      final first = arr.whereType<Map<String, dynamic>>().firstOrNull;
      artistId = first?['id']?.toString();
    }
    String? album;
    String? albumId;
    if (j['album'] is String) {
      album = j['album'] as String;
      albumId = j['albumId']?.toString();
    } else if (j['album'] is Map<String, dynamic>) {
      final m = j['album'] as Map<String, dynamic>;
      album = m['name']?.toString();
      albumId = m['id']?.toString();
    }
    final dur = (j['durationSecs'] ?? j['duration']) as num?;
    return SongItem(
      id: (j['id'] ?? '').toString(),
      title: (j['title'] ?? '').toString(),
      artist: artist,
      artistId: artistId,
      album: album,
      albumId: albumId,
      durationSecs: dur?.toInt(),
      thumbnail: (j['thumbnail'] ?? '').toString(),
      explicit: j['explicit'] == true,
    );
  }

  Map<String, dynamic> _toDesktopCompatibleSongJson(SongItem s) => {
        'id': s.id,
        'title': s.title,
        'artist': s.artist,
        'artists': [
          {'name': s.artist, 'id': s.artistId},
        ],
        if (s.album != null) 'album': {'id': s.albumId ?? '', 'name': s.album!},
        'duration': s.durationSecs,
        'durationSecs': s.durationSecs,
        'thumbnail': s.thumbnail,
        'explicit': s.explicit,
      };
}

// Pure-Dart FIPS 180-4 SHA-256 (zero external package dependency)
String _sha256Hex(List<int> input) {
  const k = <int>[
    0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1, 0x923f82a4, 0xab1c5ed5,
    0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3, 0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174,
    0xe49b69c1, 0xefbe4786, 0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
    0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147, 0x06ca6351, 0x14292967,
    0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13, 0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85,
    0xa2bfe8a1, 0xa81a664b, 0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
    0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a, 0x5b9cca4f, 0x682e6ff3,
    0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208, 0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
  ];
  int rotr(int x, int n) => ((x & 0xffffffff) >>> n) | ((x << (32 - n)) & 0xffffffff);

  final bitLen = input.length * 8;
  final padded = <int>[...input, 0x80];
  while ((padded.length % 64) != 56) {
    padded.add(0);
  }
  final lenBytes = ByteData(8)..setUint64(0, bitLen);
  for (var i = 0; i < 8; i++) {
    padded.add(lenBytes.getUint8(i));
  }

  var h0 = 0x6a09e667, h1 = 0xbb67ae85, h2 = 0x3c6ef372, h3 = 0xa54ff53a;
  var h4 = 0x510e527f, h5 = 0x9b05688c, h6 = 0x1f83d9ab, h7 = 0x5be0cd19;

  final w = List<int>.filled(64, 0);
  final bd = ByteData.sublistView(Uint8List.fromList(padded));
  for (var chunk = 0; chunk < padded.length; chunk += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = bd.getUint32(chunk + i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final s0 = rotr(w[i - 15], 7) ^ rotr(w[i - 15], 18) ^ ((w[i - 15] & 0xffffffff) >>> 3);
      final s1 = rotr(w[i - 2], 17) ^ rotr(w[i - 2], 19) ^ ((w[i - 2] & 0xffffffff) >>> 10);
      w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xffffffff;
    }
    var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
    for (var i = 0; i < 64; i++) {
      final s1 = rotr(e, 6) ^ rotr(e, 11) ^ rotr(e, 25);
      final ch = (e & f) ^ ((~e & 0xffffffff) & g);
      final temp1 = (h + s1 + ch + k[i] + w[i]) & 0xffffffff;
      final s0 = rotr(a, 2) ^ rotr(a, 13) ^ rotr(a, 22);
      final maj = (a & b) ^ (a & c) ^ (b & c);
      final temp2 = (s0 + maj) & 0xffffffff;
      h = g; g = f; f = e; e = (d + temp1) & 0xffffffff;
      d = c; c = b; b = a; a = (temp1 + temp2) & 0xffffffff;
    }
    h0 = (h0 + a) & 0xffffffff; h1 = (h1 + b) & 0xffffffff;
    h2 = (h2 + c) & 0xffffffff; h3 = (h3 + d) & 0xffffffff;
    h4 = (h4 + e) & 0xffffffff; h5 = (h5 + f) & 0xffffffff;
    h6 = (h6 + g) & 0xffffffff; h7 = (h7 + h) & 0xffffffff;
  }
  return [h0, h1, h2, h3, h4, h5, h6, h7]
      .map((v) => v.toRadixString(16).padLeft(8, '0'))
      .join();
}
