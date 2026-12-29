import 'dart:convert';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';
import '../models/song.dart';

class UserPlaylist {
  final String id;
  final String name;
  final String? description;
  final String? coverPath;
  final bool isPinned;
  final List<SongItem> songs;
  final int createdAt;

  const UserPlaylist({
    required this.id,
    required this.name,
    this.description,
    this.coverPath,
    this.isPinned = false,
    required this.songs,
    required this.createdAt,
  });
}

class StatEntry {
  final String id;
  final String title;
  final String subtitle;
  final String thumbnail;
  final int plays;

  const StatEntry({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.thumbnail,
    required this.plays,
  });
}

class ListeningStats {
  final int totalPlays;
  final int totalSeconds;
  final List<StatEntry> topTracks;
  final List<StatEntry> topArtists;

  const ListeningStats({
    this.totalPlays = 0,
    this.totalSeconds = 0,
    this.topTracks = const [],
    this.topArtists = const [],
  });

  int get totalMinutes => (totalSeconds / 60).round();
}

/// Persistent SQLite library (v2) for Liked Songs, Editable/Pinned Playlists, Listening Stats & Offline Downloads.
class LibraryDb {
  Database? _db;

  Future<Database> _open() async {
    if (_db != null) return _db!;
    final dir = await getDatabasesPath();
    final path = p.join(dir, 'cadenza_library.db');
    _db = await openDatabase(
      path,
      version: 2,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE liked_songs (
            id TEXT PRIMARY KEY,
            song_json TEXT NOT NULL,
            liked_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE playlists (
            id TEXT PRIMARY KEY,
            name TEXT NOT NULL,
            description TEXT,
            cover_path TEXT,
            is_pinned INTEGER NOT NULL DEFAULT 0,
            created_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE playlist_songs (
            playlist_id TEXT NOT NULL,
            song_id TEXT NOT NULL,
            song_json TEXT NOT NULL,
            position INTEGER NOT NULL,
            PRIMARY KEY (playlist_id, song_id)
          )
        ''');
        await db.execute('''
          CREATE TABLE listen_history (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            song_id TEXT NOT NULL,
            title TEXT NOT NULL,
            artist TEXT NOT NULL,
            thumbnail TEXT NOT NULL,
            duration_secs INTEGER NOT NULL,
            song_json TEXT NOT NULL,
            played_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE downloads (
            song_id TEXT PRIMARY KEY,
            file_path TEXT NOT NULL,
            size_bytes INTEGER NOT NULL,
            song_json TEXT NOT NULL,
            downloaded_at INTEGER NOT NULL
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          try {
            await db.execute('ALTER TABLE playlists ADD COLUMN description TEXT');
          } catch (_) {}
          try {
            await db.execute('ALTER TABLE playlists ADD COLUMN cover_path TEXT');
          } catch (_) {}
          try {
            await db.execute('ALTER TABLE playlists ADD COLUMN is_pinned INTEGER NOT NULL DEFAULT 0');
          } catch (_) {}
        }
      },
    );
    return _db!;
  }

  // --- Liked Songs ---

  Future<List<SongItem>> getLikedSongs() async {
    final db = await _open();
    final rows = await db.query('liked_songs', orderBy: 'liked_at DESC');
    return rows
        .map((r) => SongItem.fromJson(jsonDecode(r['song_json'] as String) as Map<String, dynamic>))
        .toList();
  }

  Future<bool> toggleLike(SongItem song) async {
    final db = await _open();
    final existing = await db.query('liked_songs', where: 'id = ?', whereArgs: [song.id]);
    if (existing.isNotEmpty) {
      await db.delete('liked_songs', where: 'id = ?', whereArgs: [song.id]);
      return false;
    }
    await db.insert('liked_songs', {
      'id': song.id,
      'song_json': jsonEncode(song.toJson()),
      'liked_at': DateTime.now().millisecondsSinceEpoch,
    });
    return true;
  }

  Future<void> upsertLikedLocal(SongItem song, {int? likedAt}) async {
    final db = await _open();
    await db.insert(
      'liked_songs',
      {
        'id': song.id,
        'song_json': jsonEncode(song.toJson()),
        'liked_at': likedAt ?? DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeLikedLocal(String songId) async {
    final db = await _open();
    await db.delete('liked_songs', where: 'id = ?', whereArgs: [songId]);
  }

  // --- Playlists ---

  Future<List<UserPlaylist>> getPlaylists() async {
    final db = await _open();
    final pRows = await db.query(
      'playlists',
      orderBy: 'is_pinned DESC, created_at DESC',
    );
    final out = <UserPlaylist>[];
    for (final pr in pRows) {
      final pid = pr['id'] as String;
      final sRows = await db.query(
        'playlist_songs',
        where: 'playlist_id = ?',
        whereArgs: [pid],
        orderBy: 'position ASC',
      );
      final songs = sRows
          .map((r) => SongItem.fromJson(jsonDecode(r['song_json'] as String) as Map<String, dynamic>))
          .toList();
      out.add(UserPlaylist(
        id: pid,
        name: pr['name'] as String,
        description: pr['description'] as String?,
        coverPath: pr['cover_path'] as String?,
        isPinned: ((pr['is_pinned'] as num?)?.toInt() ?? 0) != 0,
        songs: songs,
        createdAt: (pr['created_at'] as num?)?.toInt() ?? 0,
      ));
    }
    return out;
  }

  Future<String> createPlaylist(
    String name, {
    String? description,
    String? coverPath,
    String? forceId,
    bool isPinned = false,
  }) async {
    final db = await _open();
    final now = DateTime.now().millisecondsSinceEpoch;
    final id = forceId ?? 'pl_$now';
    await db.insert(
      'playlists',
      {
        'id': id,
        'name': name.trim(),
        'description': description?.trim(),
        'cover_path': coverPath,
        'is_pinned': isPinned ? 1 : 0,
        'created_at': now,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return id;
  }

  Future<void> updatePlaylistMeta(
    String id, {
    String? name,
    String? description,
    String? coverPath,
    bool clearCover = false,
    bool? isPinned,
  }) async {
    final db = await _open();
    final patch = <String, Object?>{};
    if (name != null && name.trim().isNotEmpty) patch['name'] = name.trim();
    if (description != null) patch['description'] = description.trim();
    if (clearCover) {
      patch['cover_path'] = null;
    } else if (coverPath != null) {
      patch['cover_path'] = coverPath;
    }
    if (isPinned != null) patch['is_pinned'] = isPinned ? 1 : 0;
    if (patch.isEmpty) return;
    await db.update('playlists', patch, where: 'id = ?', whereArgs: [id]);
  }

  Future<void> upsertCloudPlaylistLocal({
    required String id,
    required String name,
    String? description,
    String? cover,
    bool isPinned = false,
    required List<SongItem> songs,
  }) async {
    final db = await _open();
    final existing = await db.query('playlists', where: 'id = ?', whereArgs: [id]);
    final createdAt = existing.isNotEmpty
        ? ((existing.first['created_at'] as num?)?.toInt() ?? DateTime.now().millisecondsSinceEpoch)
        : DateTime.now().millisecondsSinceEpoch;

    await db.insert(
      'playlists',
      {
        'id': id,
        'name': name,
        'description': description,
        'cover_path': cover,
        'is_pinned': isPinned ? 1 : 0,
        'created_at': createdAt,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    await db.delete('playlist_songs', where: 'playlist_id = ?', whereArgs: [id]);
    for (var i = 0; i < songs.length; i++) {
      await db.insert('playlist_songs', {
        'playlist_id': id,
        'song_id': songs[i].id,
        'song_json': jsonEncode(songs[i].toJson()),
        'position': i,
      });
    }
  }

  Future<void> deletePlaylist(String id) async {
    final db = await _open();
    await db.delete('playlist_songs', where: 'playlist_id = ?', whereArgs: [id]);
    await db.delete('playlists', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> addSongToPlaylist(String playlistId, SongItem song) async {
    final db = await _open();
    final count = Sqflite.firstIntValue(await db.rawQuery(
          'SELECT COUNT(*) FROM playlist_songs WHERE playlist_id = ?',
          [playlistId],
        )) ??
        0;
    await db.insert(
      'playlist_songs',
      {
        'playlist_id': playlistId,
        'song_id': song.id,
        'song_json': jsonEncode(song.toJson()),
        'position': count,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeSongFromPlaylist(String playlistId, String songId) async {
    final db = await _open();
    await db.delete(
      'playlist_songs',
      where: 'playlist_id = ? AND song_id = ?',
      whereArgs: [playlistId, songId],
    );
  }

  Future<void> reorderPlaylistSongs(String playlistId, int oldIndex, int newIndex) async {
    final db = await _open();
    final rows = await db.query(
      'playlist_songs',
      where: 'playlist_id = ?',
      whereArgs: [playlistId],
      orderBy: 'position ASC',
    );
    if (oldIndex < 0 || oldIndex >= rows.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    newIndex = newIndex.clamp(0, rows.length - 1);
    final list = List<Map<String, Object?>>.from(rows);
    final moved = list.removeAt(oldIndex);
    list.insert(newIndex, moved);

    final batch = db.batch();
    for (var i = 0; i < list.length; i++) {
      batch.update(
        'playlist_songs',
        {'position': i},
        where: 'playlist_id = ? AND song_id = ?',
        whereArgs: [playlistId, list[i]['song_id']],
      );
    }
    await batch.commit(noResult: true);
  }

  // --- Listening History & Stats ---

  Future<int> recordPlay(SongItem song, {int? playedAtMs}) async {
    final db = await _open();
    final ts = playedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    await db.insert('listen_history', {
      'song_id': song.id,
      'title': song.title,
      'artist': song.artist,
      'thumbnail': song.thumbnail,
      'duration_secs': song.durationSecs ?? 180,
      'song_json': jsonEncode(song.toJson()),
      'played_at': ts,
    });
    return ts;
  }

  Future<void> mergeCloudHistory(
    List<({SongItem song, int playedAt, int durationSecs})> events,
  ) async {
    final db = await _open();
    // First clean up any legacy duplicate rows within a 15-second window for the same song
    final existingRows = await db.query(
      'listen_history',
      columns: ['id', 'song_id', 'played_at'],
      orderBy: 'played_at ASC',
    );
    final bySong = <String, List<int>>{};
    final dupIds = <int>[];
    for (final r in existingRows) {
      final sid = (r['song_id'] ?? '').toString();
      final ts = (r['played_at'] as num?)?.toInt() ?? 0;
      final rowId = (r['id'] as num?)?.toInt();
      final list = bySong.putIfAbsent(sid, () => <int>[]);
      if (list.any((t) => (t - ts).abs() <= 15000)) {
        if (rowId != null) dupIds.add(rowId);
      } else {
        list.add(ts);
      }
    }
    if (dupIds.isNotEmpty) {
      final delBatch = db.batch();
      for (final id in dupIds) {
        delBatch.delete('listen_history', where: 'id = ?', whereArgs: [id]);
      }
      await delBatch.commit(noResult: true);
    }

    if (events.isEmpty) return;
    final batch = db.batch();
    var added = 0;
    for (final ev in events) {
      final list = bySong.putIfAbsent(ev.song.id, () => <int>[]);
      // ±15-second deduplication window guarantees zero double-counts across devices
      if (list.any((t) => (t - ev.playedAt).abs() <= 15000)) continue;
      list.add(ev.playedAt);
      batch.insert('listen_history', {
        'song_id': ev.song.id,
        'title': ev.song.title,
        'artist': ev.song.artist,
        'thumbnail': ev.song.thumbnail,
        'duration_secs': ev.durationSecs,
        'song_json': jsonEncode(ev.song.toJson()),
        'played_at': ev.playedAt,
      });
      added++;
    }
    if (added > 0) {
      await batch.commit(noResult: true);
    }
  }

  Future<List<({SongItem song, int playedAt, int durationSecs})>> getAllHistoryEvents({int limit = 1500}) async {
    final db = await _open();
    final rows = await db.query(
      'listen_history',
      orderBy: 'played_at DESC',
      limit: limit,
    );
    final out = <({SongItem song, int playedAt, int durationSecs})>[];
    for (final r in rows) {
      try {
        final song = SongItem.fromJson(jsonDecode(r['song_json'] as String) as Map<String, dynamic>);
        if (song.id.isEmpty) continue;
        out.add((
          song: song,
          playedAt: (r['played_at'] as num?)?.toInt() ?? 0,
          durationSecs: (r['duration_secs'] as num?)?.toInt() ?? song.durationSecs ?? 180,
        ));
      } catch (_) {}
    }
    return out;
  }

  Future<List<SongItem>> getRecentHistory({int limit = 40}) async {
    final db = await _open();
    final rows = await db.rawQuery('''
      SELECT song_json, MAX(played_at) as last_played
      FROM listen_history
      GROUP BY song_id
      ORDER BY last_played DESC
      LIMIT ?
    ''', [limit]);
    return rows
        .map((r) => SongItem.fromJson(jsonDecode(r['song_json'] as String) as Map<String, dynamic>))
        .toList();
  }

  Future<ListeningStats> getStats() async {
    final db = await _open();
    final totals = await db.rawQuery(
      'SELECT COUNT(*) as plays, COALESCE(SUM(duration_secs), 0) as secs FROM listen_history',
    );
    final totalPlays = (totals.first['plays'] as num?)?.toInt() ?? 0;
    final totalSecs = (totals.first['secs'] as num?)?.toInt() ?? 0;

    final trackRows = await db.rawQuery('''
      SELECT song_id, title, artist, thumbnail, COUNT(*) as plays
      FROM listen_history
      GROUP BY song_id
      ORDER BY plays DESC
      LIMIT 10
    ''');
    final topTracks = trackRows
        .map((r) => StatEntry(
              id: r['song_id'] as String,
              title: r['title'] as String,
              subtitle: r['artist'] as String,
              thumbnail: r['thumbnail'] as String,
              plays: (r['plays'] as num).toInt(),
            ))
        .toList();

    final artistRows = await db.rawQuery('''
      SELECT artist, thumbnail, COUNT(*) as plays
      FROM listen_history
      WHERE artist != ''
      GROUP BY artist
      ORDER BY plays DESC
      LIMIT 10
    ''');
    final topArtists = artistRows
        .map((r) => StatEntry(
              id: r['artist'] as String,
              title: r['artist'] as String,
              subtitle: '${r['plays']} plays',
              thumbnail: r['thumbnail'] as String,
              plays: (r['plays'] as num).toInt(),
            ))
        .toList();

    return ListeningStats(
      totalPlays: totalPlays,
      totalSeconds: totalSecs,
      topTracks: topTracks,
      topArtists: topArtists,
    );
  }

  // --- Offline Downloads ---

  Future<List<SongItem>> getDownloads() async {
    final db = await _open();
    final rows = await db.query('downloads', orderBy: 'downloaded_at DESC');
    return rows.map((r) {
      final base = SongItem.fromJson(jsonDecode(r['song_json'] as String) as Map<String, dynamic>);
      return SongItem(
        id: base.id,
        title: base.title,
        artist: base.artist,
        artistId: base.artistId,
        album: base.album,
        albumId: base.albumId,
        durationSecs: base.durationSecs,
        thumbnail: base.thumbnail,
        explicit: base.explicit,
        localPath: r['file_path'] as String,
      );
    }).toList();
  }

  Future<String?> getDownloadPath(String songId) async {
    final db = await _open();
    final rows = await db.query(
      'downloads',
      columns: ['file_path'],
      where: 'song_id = ?',
      whereArgs: [songId],
    );
    if (rows.isEmpty) return null;
    return rows.first['file_path'] as String?;
  }

  Future<void> saveDownload(SongItem song, String filePath, int sizeBytes) async {
    final db = await _open();
    await db.insert(
      'downloads',
      {
        'song_id': song.id,
        'file_path': filePath,
        'size_bytes': sizeBytes,
        'song_json': jsonEncode(song.toJson()),
        'downloaded_at': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> removeDownload(String songId) async {
    final db = await _open();
    await db.delete('downloads', where: 'song_id = ?', whereArgs: [songId]);
  }
}
