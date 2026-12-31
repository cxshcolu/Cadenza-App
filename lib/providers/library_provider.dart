import 'dart:async';
import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../services/cloud_sync_service.dart';
import '../services/download_service.dart';
import '../services/library_db.dart';
import '../services/lyrics_service.dart';
import 'account_provider.dart';
import 'music_provider.dart';
import 'playback_prefs_provider.dart';
import 'prefs_provider.dart';

final libraryDbProvider = Provider<LibraryDb>((ref) => LibraryDb());
final lyricsServiceProvider = Provider<LyricsService>((ref) => LyricsService());
final cloudSyncProvider = Provider<CloudSyncService>((ref) => CloudSyncService());

final downloadServiceProvider = Provider<DownloadService>(
  (ref) => DownloadService(ref.read(innerTubeProvider), ref.read(libraryDbProvider)),
);

/// Per-song manual lyrics provider override (`'YouLyPlus'` | `'LRCLIB'`).
final songLyricsOverrideProvider = StateProvider.family<String?, String>((ref, songId) => null);

final songLyricsScanProvider =
    FutureProvider.family<Map<String, LyricsResult?>, SongItem>((ref, song) async {
  return ref.read(lyricsServiceProvider).scanAllProviders(song);
});

final songLyricsCandidatesProvider =
    FutureProvider.family<List<LyricsResult>, SongItem>((ref, song) async {
  return ref.read(lyricsServiceProvider).fetchCandidates(song);
});

final songLyricsProvider = FutureProvider.family<LyricsResult?, SongItem>((ref, song) async {
  final overrideSrc = ref.watch(songLyricsOverrideProvider(song.id));
  final pb = ref.watch(playbackPrefsProvider);
  final preferred = overrideSrc ?? pb.lyricsSource;
  return ref.read(lyricsServiceProvider).fetch(
        song,
        preferredSource: preferred,
        customOrder: pb.useCustomProviderOrder ? pb.lyricsProviderOrder : null,
      );
});

final songLyricsTranslationProvider =
    FutureProvider.family<List<String>, (SongItem, LyricsResult)>((ref, arg) async {
  final pb = ref.watch(playbackPrefsProvider);
  if (!pb.lyricsTranslateEnabled) return const [];
  return ref.read(lyricsServiceProvider).translateLines(
        arg.$1.id,
        arg.$2.lines,
        pb.lyricsTranslateLang,
      );
});

class LibraryState {
  final List<SongItem> likedSongs;
  final List<UserPlaylist> playlists;
  final List<SongItem> downloads;
  final List<SongItem> recent;
  final ListeningStats stats;
  final Set<String> downloadingIds;

  const LibraryState({
    this.likedSongs = const [],
    this.playlists = const [],
    this.downloads = const [],
    this.recent = const [],
    this.stats = const ListeningStats(),
    this.downloadingIds = const {},
  });

  Set<String> get likedIds => likedSongs.map((s) => s.id).toSet();
  Set<String> get downloadedIds => downloads.map((s) => s.id).toSet();

  LibraryState copyWith({
    List<SongItem>? likedSongs,
    List<UserPlaylist>? playlists,
    List<SongItem>? downloads,
    List<SongItem>? recent,
    ListeningStats? stats,
    Set<String>? downloadingIds,
  }) =>
      LibraryState(
        likedSongs: likedSongs ?? this.likedSongs,
        playlists: playlists ?? this.playlists,
        downloads: downloads ?? this.downloads,
        recent: recent ?? this.recent,
        stats: stats ?? this.stats,
        downloadingIds: downloadingIds ?? this.downloadingIds,
      );
}

class LibraryController extends Notifier<LibraryState> {
  String? _lastPulledCadenzaId;
  Timer? _realtimeSyncTimer;
  bool _syncingNow = false;

  @override
  LibraryState build() {
    reload();
    ref.onDispose(() {
      _realtimeSyncTimer?.cancel();
      _realtimeSyncTimer = null;
    });
    _realtimeSyncTimer?.cancel();
    _realtimeSyncTimer = Timer.periodic(const Duration(seconds: 12), (_) {
      final cid = ref.read(accountProvider).activeCadenzaId;
      if (cid.startsWith('CD-')) {
        pullFromCloud();
      }
    });
    ref.listen<AccountState>(accountProvider, (prev, next) {
      final cid = next.activeCadenzaId;
      if (cid.startsWith('CD-') && cid != _lastPulledCadenzaId) {
        _lastPulledCadenzaId = cid;
        pullFromCloud(pushLocalMissing: true);
      }
    });
    Future<void>.microtask(() {
      final cid = ref.read(accountProvider).activeCadenzaId;
      if (cid.startsWith('CD-') && cid != _lastPulledCadenzaId) {
        _lastPulledCadenzaId = cid;
        pullFromCloud(pushLocalMissing: true);
      }
    });
    return const LibraryState();
  }

  Future<void> reload() async {
    final db = ref.read(libraryDbProvider);
    final results = await Future.wait([
      db.getLikedSongs(),
      db.getPlaylists(),
      db.getDownloads(),
      db.getRecentHistory(),
      db.getStats(),
    ]);
    state = state.copyWith(
      likedSongs: results[0] as List<SongItem>,
      playlists: results[1] as List<UserPlaylist>,
      downloads: results[2] as List<SongItem>,
      recent: results[3] as List<SongItem>,
      stats: results[4] as ListeningStats,
    );
  }

  /// Pulls & merges liked songs and playlists from Supabase (`user_liked_songs` & `user_playlists`) for active `CD-N`.
  Future<void> pullFromCloud({bool pushLocalMissing = false}) async {
    if (_syncingNow) return;
    final acc = ref.read(accountProvider);
    final cid = acc.activeCadenzaId;
    if (!cid.startsWith('CD-')) return;
    _syncingNow = true;
    try {
      final cloud = ref.read(cloudSyncProvider);
      final db = ref.read(libraryDbProvider);

      final results = await Future.wait([
        cloud.fetchCloudLikedState(userid: cid, customUrl: acc.supabaseUrl, customAnonKey: acc.supabaseAnonKey),
        cloud.fetchCloudPlaylistsState(userid: cid, customUrl: acc.supabaseUrl, customAnonKey: acc.supabaseAnonKey),
        cloud.fetchCloudHistory(userid: cid, customUrl: acc.supabaseUrl, customAnonKey: acc.supabaseAnonKey),
        cloud.fetchSyncState(userid: cid, customUrl: acc.supabaseUrl, customAnonKey: acc.supabaseAnonKey),
      ]);

      final cloudLikedState = results[0] as ({List<SongItem> active, Set<String> unlikedIds});
      final cloudLiked = cloudLikedState.active;
      final unlikedIds = cloudLikedState.unlikedIds;
      final cloudPlState = results[1] as ({List<UserPlaylist> active, Set<String> deletedIds});
      final cloudPlaylists = cloudPlState.active;
      final deletedPlaylistIds = cloudPlState.deletedIds;
      final cloudHistory = results[2] as List<({SongItem song, int playedAt, int durationSecs})>;
      final syncState = results[3] as Map<String, dynamic>?;
      final allCloudIds = <String>{...cloudPlaylists.map((p) => p.id), ...deletedPlaylistIds};

      // Sync followed artists & permanently unlocked badges from Supabase `user_sync_state.prefs_json`
      final prefsMap = syncState?['prefs_json'];
      final prefsNotifier = ref.read(appPrefsProvider.notifier);
      if (prefsMap is Map && prefsMap['followedArtists'] is List) {
        final remoteFollowed = (prefsMap['followedArtists'] as List)
            .map((e) => e.toString().trim())
            .where((e) => e.isNotEmpty)
            .toList();
        await prefsNotifier.applyCloudFollowedArtists(remoteFollowed);
      } else {
        final localFollowed = ref.read(appPrefsProvider).followedArtists;
        if (localFollowed.isNotEmpty) {
          final mergedPrefs = Map<String, dynamic>.from(
            prefsMap is Map ? prefsMap : const <String, dynamic>{},
          );
          mergedPrefs['followedArtists'] = localFollowed;
          unawaited(cloud.upsertSyncState(
            userid: cid,
            prefsJson: mergedPrefs,
            customUrl: acc.supabaseUrl,
            customAnonKey: acc.supabaseAnonKey,
          ));
        }
      }
      final remoteBadges = <String>[
        if (prefsMap is Map && prefsMap['unlockedBadges'] is List)
          ...(prefsMap['unlockedBadges'] as List)
              .map((e) => e.toString().trim())
              .where((e) => e.isNotEmpty),
      ];
      if (remoteBadges.isNotEmpty) {
        await prefsNotifier.mergeUnlockedBadges(remoteBadges, pushToCloud: false);
      }
      final localBadges = ref.read(appPrefsProvider).syncedUnlockedBadges;
      if (localBadges.any((id) => !remoteBadges.contains(id))) {
        final union = <String>{...remoteBadges, ...localBadges}.toList()..sort();
        final mergedPrefs = Map<String, dynamic>.from(
          prefsMap is Map ? prefsMap : const <String, dynamic>{},
        );
        mergedPrefs['unlockedBadges'] = union;
        unawaited(cloud.upsertSyncState(
          userid: cid,
          prefsJson: mergedPrefs,
          customUrl: acc.supabaseUrl,
          customAnonKey: acc.supabaseAnonKey,
        ));
      }

      // Remove any songs unliked on another device so they stay unliked
      for (final unlikedId in unlikedIds) {
        await db.removeLikedLocal(unlikedId);
      }
      for (final s in cloudLiked) {
        await db.upsertLikedLocal(s);
      }
      // Remove any playlists soft-deleted in the cloud so they stay deleted across devices & re-logins
      for (final delId in deletedPlaylistIds) {
        await db.deletePlaylist(delId);
      }
      for (final pl in cloudPlaylists) {
        await db.upsertCloudPlaylistLocal(
          id: pl.id,
          name: pl.name,
          description: pl.description,
          cover: pl.coverPath,
          isPinned: pl.isPinned,
          songs: pl.songs,
        );
      }
      await db.mergeCloudHistory(cloudHistory);
      // Backfill any local/offline plays not yet in Supabase (using ±15s window check)
      final localHistory = await db.getAllHistoryEvents(limit: 1500);
      final missing = <({SongItem song, int playedAt, int durationSecs})>[];
      final cloudBySong = <String, List<int>>{};
      for (final ev in cloudHistory) {
        cloudBySong.putIfAbsent(ev.song.id, () => <int>[]).add(ev.playedAt);
      }
      for (final local in localHistory) {
        final times = cloudBySong[local.song.id];
        final alreadyInCloud = times != null && times.any((t) => (t - local.playedAt).abs() <= 15000);
        if (!alreadyInCloud) {
          missing.add(local);
        }
      }
      if (missing.isNotEmpty) {
        await cloud.pushCloudPlaysBatch(
          userid: cid,
          events: missing,
          customUrl: acc.supabaseUrl,
          customAnonKey: acc.supabaseAnonKey,
        );
      }
      await reload();

      if (pushLocalMissing) {
        for (final localPl in state.playlists) {
          if (!allCloudIds.contains(localPl.id)) {
            await cloud.upsertCloudPlaylist(
              userid: cid,
              playlist: localPl,
              customUrl: acc.supabaseUrl,
              customAnonKey: acc.supabaseAnonKey,
            );
          }
        }
      }
    } finally {
      _syncingNow = false;
    }
  }

  void _pushPlaylistInBackground(String playlistId) {
    final acc = ref.read(accountProvider);
    final cid = acc.activeCadenzaId;
    if (!cid.startsWith('CD-')) return;
    final pl = state.playlists.where((p) => p.id == playlistId).firstOrNull;
    if (pl == null) return;
    ref.read(cloudSyncProvider).upsertCloudPlaylist(
          userid: cid,
          playlist: pl,
          customUrl: acc.supabaseUrl,
          customAnonKey: acc.supabaseAnonKey,
        );
  }

  Future<void> toggleLike(SongItem song) async {
    final likedNow = await ref.read(libraryDbProvider).toggleLike(song);
    await reload();
    final acc = ref.read(accountProvider);
    if (acc.activeCadenzaId.startsWith('CD-')) {
      await ref.read(cloudSyncProvider).syncCloudLike(
            userid: acc.activeCadenzaId,
            song: song,
            liked: likedNow,
            customUrl: acc.supabaseUrl,
            customAnonKey: acc.supabaseAnonKey,
          );
    }
  }

  Future<String> createPlaylist(
    String name, {
    String? description,
    String? coverPath,
  }) async {
    if (name.trim().isEmpty) return '';
    final id = await ref.read(libraryDbProvider).createPlaylist(
          name,
          description: description,
          coverPath: coverPath,
        );
    await reload();
    _pushPlaylistInBackground(id);
    return id;
  }

  Future<String> saveQueueAsPlaylist(String name, List<SongItem> songs) async {
    if (name.trim().isEmpty || songs.isEmpty) return '';
    final id = 'pl_${DateTime.now().millisecondsSinceEpoch}';
    final cover = songs.first.thumbnail.isNotEmpty ? songs.first.thumbnail : null;
    await ref.read(libraryDbProvider).upsertCloudPlaylistLocal(
          id: id,
          name: name.trim(),
          description: 'Saved from Live Queue (${songs.length} tracks)',
          cover: cover,
          songs: songs,
        );
    await reload();
    _pushPlaylistInBackground(id);
    return id;
  }

  Future<bool> toggleSaveCollection({
    required String collectionId,
    required String title,
    String? subtitle,
    String? coverUrl,
    required List<SongItem> songs,
  }) async {
    final savedId = 'saved_$collectionId';
    final exists = state.playlists.any((p) => p.id == savedId);
    if (exists) {
      await deletePlaylist(savedId);
      return false;
    }
    await ref.read(libraryDbProvider).upsertCloudPlaylistLocal(
          id: savedId,
          name: title.trim().isEmpty ? 'Saved collection' : title.trim(),
          description: subtitle?.trim(),
          cover: (coverUrl != null && coverUrl.isNotEmpty) ? coverUrl : null,
          songs: songs,
        );
    await reload();
    _pushPlaylistInBackground(savedId);
    return true;
  }

  Future<void> updatePlaylistMeta(
    String id, {
    String? name,
    String? description,
    String? coverPath,
    bool clearCover = false,
    bool? isPinned,
  }) async {
    await ref.read(libraryDbProvider).updatePlaylistMeta(
          id,
          name: name,
          description: description,
          coverPath: coverPath,
          clearCover: clearCover,
          isPinned: isPinned,
        );
    await reload();
    _pushPlaylistInBackground(id);
  }

  Future<void> deletePlaylist(String id) async {
    await ref.read(libraryDbProvider).deletePlaylist(id);
    await reload();
    final acc = ref.read(accountProvider);
    if (acc.activeCadenzaId.startsWith('CD-')) {
      await ref.read(cloudSyncProvider).deleteCloudPlaylist(
            userid: acc.activeCadenzaId,
            playlistId: id,
            customUrl: acc.supabaseUrl,
            customAnonKey: acc.supabaseAnonKey,
          );
    }
  }

  Future<void> addSongToPlaylist(String playlistId, SongItem song) async {
    await ref.read(libraryDbProvider).addSongToPlaylist(playlistId, song);
    await reload();
    _pushPlaylistInBackground(playlistId);
  }

  Future<void> removeSongFromPlaylist(String playlistId, String songId) async {
    await ref.read(libraryDbProvider).removeSongFromPlaylist(playlistId, songId);
    await reload();
    _pushPlaylistInBackground(playlistId);
  }

  Future<void> reorderPlaylistSongs(String playlistId, int oldIdx, int newIdx) async {
    await ref.read(libraryDbProvider).reorderPlaylistSongs(playlistId, oldIdx, newIdx);
    await reload();
    _pushPlaylistInBackground(playlistId);
  }

  Future<int> downloadPlaylist(List<SongItem> songs) async {
    final pending = songs.where((s) => !s.isLocal && !state.downloadedIds.contains(s.id)).toList();
    if (pending.isEmpty) return 0;
    // Mark all pending songs as downloading immediately so the circular spinner shows right away
    state = state.copyWith(
      downloadingIds: {...state.downloadingIds, ...pending.map((s) => s.id)},
    );
    final dl = ref.read(downloadServiceProvider);
    int done = 0;
    for (final s in pending) {
      try {
        final ok = await dl.downloadSong(s);
        if (ok) done++;
      } catch (_) {}
      final next = Set<String>.from(state.downloadingIds)..remove(s.id);
      state = state.copyWith(downloadingIds: next);
      await reload();
    }
    return done;
  }

  Future<int> removePlaylistDownloads(List<SongItem> songs) async {
    final dl = ref.read(downloadServiceProvider);
    int removed = 0;
    for (final s in songs) {
      if (state.downloadedIds.contains(s.id)) {
        await dl.deleteDownload(s.id);
        removed++;
      }
    }
    await reload();
    return removed;
  }

  Future<String> importBackupJson(String jsonContent) async {
    final decoded = jsonDecode(jsonContent);
    if (decoded is! Map<String, dynamic>) {
      return 'Invalid backup file format.';
    }
    final db = ref.read(libraryDbProvider);
    int likedAdded = 0;
    int playlistsAdded = 0;

    final rawLiked = (decoded['liked'] ?? decoded['likedSongs'] ?? decoded['liked_songs']);
    if (rawLiked is List) {
      for (final item in rawLiked) {
        if (item is! Map<String, dynamic>) continue;
        final song = SongItem.fromJson(item);
        if (song.id.isNotEmpty) {
          await db.upsertLikedLocal(song);
          likedAdded++;
        }
      }
    }

    final rawPlaylists = decoded['playlists'];
    if (rawPlaylists is List) {
      for (final pl in rawPlaylists) {
        if (pl is! Map<String, dynamic>) continue;
        final name = (pl['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        final rawSongs = (pl['songs'] ?? pl['songs_json']);
        final songs = <SongItem>[];
        if (rawSongs is List) {
          for (final s in rawSongs) {
            if (s is Map<String, dynamic>) {
              final parsed = SongItem.fromJson(s);
              if (parsed.id.isNotEmpty) songs.add(parsed);
            }
          }
        }
        final id = (pl['id'] ?? 'pl-${DateTime.now().microsecondsSinceEpoch}').toString();
        await db.upsertCloudPlaylistLocal(
          id: id,
          name: name,
          description: pl['description']?.toString(),
          cover: pl['coverPath']?.toString() ?? pl['cover']?.toString(),
          isPinned: pl['isPinned'] == true || pl['is_pinned'] == true,
          songs: songs,
        );
        playlistsAdded++;
      }
    }

    await reload();
    return 'Restored $likedAdded liked songs & $playlistsAdded playlists!';
  }

  Future<void> recordPlay(SongItem song) async {
    await ref.read(libraryDbProvider).recordPlay(song);
    final db = ref.read(libraryDbProvider);
    final recent = await db.getRecentHistory();
    final stats = await db.getStats();
    state = state.copyWith(recent: recent, stats: stats);
  }

  Future<bool> toggleDownload(SongItem song) async {
    final dl = ref.read(downloadServiceProvider);
    if (state.downloadedIds.contains(song.id)) {
      await dl.deleteDownload(song.id);
      await reload();
      return false;
    }
    if (state.downloadingIds.contains(song.id)) return false;
    state = state.copyWith(downloadingIds: {...state.downloadingIds, song.id});
    try {
      final ok = await dl.downloadSong(song);
      await reload();
      return ok;
    } finally {
      final next = Set<String>.from(state.downloadingIds)..remove(song.id);
      state = state.copyWith(downloadingIds: next);
    }
  }
}

final libraryProvider = NotifierProvider<LibraryController, LibraryState>(
  LibraryController.new,
);
