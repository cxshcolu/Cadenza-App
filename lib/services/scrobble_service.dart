import 'dart:convert';
import 'dart:io';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';

class IntegrationsState {
  final String listenBrainzToken;
  final bool listenBrainzEnabled;
  final String lastFmUsername;
  final String lastFmSessionKey;
  final String lastFmApiKey;
  final String lastFmSharedSecret;
  final bool lastFmEnabled;
  final bool importingSpotify;

  const IntegrationsState({
    this.listenBrainzToken = '',
    this.listenBrainzEnabled = false,
    this.lastFmUsername = '',
    this.lastFmSessionKey = '',
    this.lastFmApiKey = '',
    this.lastFmSharedSecret = '',
    this.lastFmEnabled = false,
    this.importingSpotify = false,
  });

  IntegrationsState copyWith({
    String? listenBrainzToken,
    bool? listenBrainzEnabled,
    String? lastFmUsername,
    String? lastFmSessionKey,
    String? lastFmApiKey,
    String? lastFmSharedSecret,
    bool? lastFmEnabled,
    bool? importingSpotify,
  }) =>
      IntegrationsState(
        listenBrainzToken: listenBrainzToken ?? this.listenBrainzToken,
        listenBrainzEnabled: listenBrainzEnabled ?? this.listenBrainzEnabled,
        lastFmUsername: lastFmUsername ?? this.lastFmUsername,
        lastFmSessionKey: lastFmSessionKey ?? this.lastFmSessionKey,
        lastFmApiKey: lastFmApiKey ?? this.lastFmApiKey,
        lastFmSharedSecret: lastFmSharedSecret ?? this.lastFmSharedSecret,
        lastFmEnabled: lastFmEnabled ?? this.lastFmEnabled,
        importingSpotify: importingSpotify ?? this.importingSpotify,
      );
}

class IntegrationsController extends Notifier<IntegrationsState> {
  final http.Client _http = http.Client();
  String? _lastScrobbledId;

  @override
  IntegrationsState build() {
    _load();
    return const IntegrationsState();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    state = IntegrationsState(
      listenBrainzToken: p.getString('lb_token') ?? '',
      listenBrainzEnabled: p.getBool('lb_enabled') ?? false,
      lastFmUsername: p.getString('lfm_user') ?? '',
      lastFmSessionKey: p.getString('lfm_key') ?? '',
      lastFmApiKey: p.getString('lfm_api_key') ?? '',
      lastFmSharedSecret: p.getString('lfm_shared_secret') ?? '',
      lastFmEnabled: p.getBool('lfm_enabled') ?? false,
    );
  }

  Future<void> saveListenBrainz(String token, bool enabled) async {
    final clean = token.trim();
    state = state.copyWith(listenBrainzToken: clean, listenBrainzEnabled: enabled && clean.isNotEmpty);
    final p = await SharedPreferences.getInstance();
    await p.setString('lb_token', clean);
    await p.setBool('lb_enabled', state.listenBrainzEnabled);
  }

  Future<void> saveLastFm(String username, String sessionKey, bool enabled) async {
    state = state.copyWith(
      lastFmUsername: username.trim(),
      lastFmSessionKey: sessionKey.trim(),
      lastFmEnabled: enabled && username.trim().isNotEmpty,
    );
    final p = await SharedPreferences.getInstance();
    await p.setString('lfm_user', state.lastFmUsername);
    await p.setString('lfm_key', state.lastFmSessionKey);
    await p.setBool('lfm_enabled', state.lastFmEnabled);
  }

  Future<void> saveLastFmApiKeys(String apiKey, String sharedSecret) async {
    final k = apiKey.trim();
    final s = sharedSecret.trim();
    state = state.copyWith(lastFmApiKey: k, lastFmSharedSecret: s);
    final p = await SharedPreferences.getInstance();
    await p.setString('lfm_api_key', k);
    await p.setString('lfm_shared_secret', s);
  }

  /// Automatically submits Now Playing & Listen to ListenBrainz whenever a track starts.
  Future<void> onTrackStarted(SongItem song) async {
    if (_lastScrobbledId == song.id) return;
    _lastScrobbledId = song.id;

    if (state.listenBrainzEnabled && state.listenBrainzToken.isNotEmpty) {
      try {
        final nowSecs = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        await _http
            .post(
              Uri.parse('https://api.listenbrainz.org/1/submit-listens'),
              headers: {
                'Authorization': 'Token ${state.listenBrainzToken}',
                'Content-Type': 'application/json',
              },
              body: jsonEncode({
                'listen_type': 'single',
                'payload': [
                  {
                    'listened_at': nowSecs,
                    'track_metadata': {
                      'artist_name': song.artist,
                      'track_name': song.title,
                      if (song.album != null) 'release_name': song.album,
                    },
                  },
                ],
              }),
            )
            .timeout(const Duration(seconds: 10));
      } catch (_) {}
    }
  }

  Future<String> importSpotifyPlaylist(String rawUrl) async {
    final m = RegExp(r'(playlist|album|track)/([a-zA-Z0-9]+)').firstMatch(rawUrl.trim());
    if (m == null) return 'Paste a valid Spotify playlist, album, or track URL.';
    final kind = m.group(1)!;
    final entityId = m.group(2)!;
    state = state.copyWith(importingSpotify: true);
    try {
      final resp = await _http
          .get(Uri.parse('https://open.spotify.com/embed/$kind/$entityId'))
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) {
        return 'Could not read Spotify $kind (HTTP ${resp.statusCode}).';
      }
      final nextDataMatch = RegExp(
        r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>',
        dotAll: true,
      ).firstMatch(resp.body);
      if (nextDataMatch == null) {
        return 'Spotify $kind is private or unavailable.';
      }
      final json = jsonDecode(nextDataMatch.group(1)!) as Map<String, dynamic>;
      final entity = json['props']?['pageProps']?['state']?['data']?['entity'] as Map<String, dynamic>?;
      final name = (entity?['name'] ?? entity?['title'] ?? 'Spotify Import').toString();
      final libCtrl = ref.read(libraryProvider.notifier);
      final yt = ref.read(innerTubeProvider);

      if (kind == 'track') {
        final artist = (entity?['subtitle'] ??
                (entity?['artists'] is List && (entity!['artists'] as List).isNotEmpty
                    ? (entity['artists'] as List).first['name']
                    : ''))
            .toString()
            .trim();
        final found = await yt.search('$name $artist', filter: 'songs');
        final firstSong = found.where((b) => b.song != null).firstOrNull?.song;
        if (firstSong == null) return 'Could not find "$name" on YouTube Music.';
        await libCtrl.toggleLike(firstSong);
        return 'Imported "${firstSong.title}" to Liked songs!';
      }

      final trackList = entity?['trackList'] as List<dynamic>? ?? const [];
      if (trackList.isEmpty) return 'No tracks found in that Spotify $kind.';

      final plId = await libCtrl.createPlaylist(name);
      if (plId.isEmpty) return 'Could not create playlist.';

      int added = 0;
      for (final raw in trackList.take(50)) {
        if (raw is! Map<String, dynamic>) continue;
        final title = (raw['title'] ?? '').toString().trim();
        final subtitle = (raw['subtitle'] ?? '').toString().trim();
        if (title.isEmpty) continue;
        try {
          final found = await yt.search('$title $subtitle', filter: 'songs');
          final firstSong = found.where((b) => b.song != null).firstOrNull?.song;
          if (firstSong != null) {
            await libCtrl.addSongToPlaylist(plId, firstSong);
            added++;
          }
        } catch (_) {}
      }
      return 'Imported $added tracks into "$name"!';
    } catch (e) {
      return 'Spotify import failed: $e';
    } finally {
      state = state.copyWith(importingSpotify: false);
    }
  }

  /// Imports an Exportify `.csv` or Spotify `YourLibrary.json` file into a Cadenza playlist.
  Future<String> importExportifyCsv(String filePath) async {
    if (filePath.toLowerCase().endsWith('.json')) {
      return _importSpotifyJson(filePath);
    }
    state = state.copyWith(importingSpotify: true);
    try {
      final raw = await File(filePath).readAsString();
      final lines = const LineSplitter().convert(raw).where((l) => l.trim().isNotEmpty).toList();
      if (lines.length < 2) return 'CSV file is empty.';

      final headers = _parseCsvRow(lines.first).map((h) => h.toLowerCase().trim()).toList();
      int titleIdx = headers.indexWhere((h) => h.contains('track name') || h == 'title' || h == 'track');
      int artistIdx = headers.indexWhere((h) => h.contains('artist name') || h == 'artist' || h == 'artists');
      if (titleIdx < 0) titleIdx = 1.clamp(0, headers.length - 1);
      if (artistIdx < 0) artistIdx = 3.clamp(0, headers.length - 1);

      final name = p.basenameWithoutExtension(filePath).replaceAll('_', ' ').trim();
      final playlistName = name.isNotEmpty ? name : 'Spotify Import';
      final libCtrl = ref.read(libraryProvider.notifier);
      final yt = ref.read(innerTubeProvider);
      final plId = await libCtrl.createPlaylist(playlistName);
      if (plId.isEmpty) return 'Could not create playlist.';

      int added = 0;
      for (final line in lines.skip(1).take(50)) {
        final cols = _parseCsvRow(line);
        if (titleIdx >= cols.length) continue;
        final title = cols[titleIdx].trim();
        final artist = artistIdx < cols.length ? cols[artistIdx].replaceAll(';', ' ').trim() : '';
        if (title.isEmpty) continue;
        try {
          final found = await yt.search('$title $artist', filter: 'songs');
          final firstSong = found.where((b) => b.song != null).firstOrNull?.song;
          if (firstSong != null) {
            await libCtrl.addSongToPlaylist(plId, firstSong);
            added++;
          }
        } catch (_) {}
      }
      return 'Imported $added tracks into "$playlistName"!';
    } catch (e) {
      return 'CSV import failed: $e';
    } finally {
      state = state.copyWith(importingSpotify: false);
    }
  }

  Future<String> _importSpotifyJson(String filePath) async {
    state = state.copyWith(importingSpotify: true);
    try {
      final raw = await File(filePath).readAsString();
      final decoded = jsonDecode(raw);
      final tracks = <Map<String, String>>[];
      if (decoded is Map<String, dynamic> && decoded['tracks'] is List) {
        for (final t in decoded['tracks'] as List) {
          if (t is Map<String, dynamic>) {
            final title = (t['track'] ?? t['name'] ?? '').toString().trim();
            final artist = (t['artist'] ?? '').toString().trim();
            if (title.isNotEmpty) tracks.add({'title': title, 'artist': artist});
          }
        }
      }
      if (tracks.isEmpty) return 'No Spotify tracks found in that JSON file.';
      final name = p.basenameWithoutExtension(filePath).replaceAll('_', ' ').trim();
      final libCtrl = ref.read(libraryProvider.notifier);
      final yt = ref.read(innerTubeProvider);
      final plId = await libCtrl.createPlaylist(name.isNotEmpty ? name : 'Spotify Library');
      if (plId.isEmpty) return 'Could not create playlist.';
      int added = 0;
      for (final t in tracks.take(50)) {
        try {
          final found = await yt.search('${t['title']} ${t['artist']}', filter: 'songs');
          final firstSong = found.where((b) => b.song != null).firstOrNull?.song;
          if (firstSong != null) {
            await libCtrl.addSongToPlaylist(plId, firstSong);
            added++;
          }
        } catch (_) {}
      }
      return 'Imported $added tracks into "$name"!';
    } catch (e) {
      return 'JSON import failed: $e';
    } finally {
      state = state.copyWith(importingSpotify: false);
    }
  }

  List<String> _parseCsvRow(String row) {
    final out = <String>[];
    final buf = StringBuffer();
    bool inQuotes = false;
    for (var i = 0; i < row.length; i++) {
      final ch = row[i];
      if (ch == '"') {
        if (inQuotes && i + 1 < row.length && row[i + 1] == '"') {
          buf.write('"');
          i++;
        } else {
          inQuotes = !inQuotes;
        }
      } else if (ch == ',' && !inQuotes) {
        out.add(buf.toString());
        buf.clear();
      } else {
        buf.write(ch);
      }
    }
    out.add(buf.toString());
    return out;
  }
}

final integrationsProvider = NotifierProvider<IntegrationsController, IntegrationsState>(
  IntegrationsController.new,
);
