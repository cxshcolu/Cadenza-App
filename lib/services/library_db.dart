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
  final int nightPlays;
  final int peakHour; // 0..23
  final int uniqueArtists;
  final int monthPlays;
  final int monthSeconds;
  final List<StatEntry> monthTopTracks;
  final List<StatEntry> monthTopArtists;
  final int currentStreakDays;
  final int longestStreakDays;
  final List<({int year, int month})> availableMonths;
  final Map<String, int> dailyPlays;

  const ListeningStats({
    this.totalPlays = 0,
    this.totalSeconds = 0,
    this.topTracks = const [],
    this.topArtists = const [],
    this.nightPlays = 0,
    this.peakHour = 21,
    this.uniqueArtists = 0,
    this.monthPlays = 0,
    this.monthSeconds = 0,
    this.monthTopTracks = const [],
    this.monthTopArtists = const [],
    this.currentStreakDays = 0,
    this.longestStreakDays = 0,
    this.availableMonths = const [],
    this.dailyPlays = const {},
  });

  int get totalMinutes => (totalSeconds / 60).round();
  int get monthMinutes => (monthSeconds / 60).round();

  String get peakWindowLabel {
    if (peakHour >= 22 || peakHour < 4) return 'Late Night · 10 PM – 4 AM';
    if (peakHour >= 4 && peakHour < 10) return 'Early Morning · 4 AM – 10 AM';
    if (peakHour >= 10 && peakHour < 15) return 'Midday Flow · 10 AM – 3 PM';
    if (peakHour >= 15 && peakHour < 19) return 'Golden Hour · 3 PM – 7 PM';
    return 'Evening Session · 7 PM – 10 PM';
  }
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

  Future<int> recordPlay(SongItem song, {int? playedAtMs, int? listenedSecs}) async {
    final db = await _open();
    final ts = playedAtMs ?? DateTime.now().millisecondsSinceEpoch;
    final secs = (listenedSecs ?? 0).clamp(0, 86400);
    // Prevent accidental double-counting within 25s (e.g. rapid replay or Connect handoff)
    final dup = await db.rawQuery(
      'SELECT id, duration_secs FROM listen_history WHERE song_id = ? AND ABS(played_at - ?) <= 25000 LIMIT 1',
      [song.id, ts],
    );
    if (dup.isNotEmpty) {
      final rowId = (dup.first['id'] as num?)?.toInt();
      final prevSecs = (dup.first['duration_secs'] as num?)?.toInt() ?? 0;
      if (rowId != null && secs > prevSecs) {
        await db.update('listen_history', {'duration_secs': secs}, where: 'id = ?', whereArgs: [rowId]);
      }
      return ts;
    }
    await db.insert('listen_history', {
      'song_id': song.id,
      'title': song.title,
      'artist': song.artist,
      'thumbnail': song.thumbnail,
      'duration_secs': secs,
      'song_json': jsonEncode(song.toJson()),
      'played_at': ts,
    });
    return ts;
  }

  /// Updates the active listening duration (seconds) for an already-recorded play event.
  Future<void> updatePlayDuration(int playedAtMs, int listenedSecs) async {
    if (listenedSecs <= 0) return;
    final db = await _open();
    await db.update(
      'listen_history',
      {'duration_secs': listenedSecs.clamp(0, 86400)},
      where: 'played_at = ?',
      whereArgs: [playedAtMs],
    );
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

  static List<String> _splitArtists(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'\s*-\s*Topic$', caseSensitive: false), '')
        .replaceAll(RegExp(r'VEVO$', caseSensitive: false), '')
        .trim();
    if (cleaned.isEmpty) return const [];
    final parts = cleaned
        .split(RegExp(r'\s*(?:,|&| feat\. | ft\. | featuring | with | x )\s*', caseSensitive: false))
        .map((s) => s.trim())
        .where((s) => s.length >= 2)
        .toList();
    return parts.isEmpty ? [cleaned] : parts;
  }

  static (List<StatEntry>, int) _aggregateSplitArtists(List<Map<String, Object?>> rows) {
    final counts = <String, int>{};
    final display = <String, String>{};
    final soloThumb = <String, String>{};
    final soloThumbPlays = <String, int>{};
    final anyThumb = <String, String>{};
    final anyThumbPlays = <String, int>{};
    for (final r in rows) {
      final rawArtist = (r['artist'] ?? '').toString();
      final plays = (r['plays'] as num?)?.toInt() ?? 1;
      final t = (r['thumbnail'] ?? '').toString();
      final parts = _splitArtists(rawArtist);
      final isSolo = parts.length == 1;
      final seenInRow = <String>{};
      for (final name in parts) {
        final key = name.toLowerCase();
        if (!seenInRow.add(key)) continue;
        counts[key] = (counts[key] ?? 0) + plays;
        display.putIfAbsent(key, () => name);
        if (t.isNotEmpty) {
          if (isSolo && plays >= (soloThumbPlays[key] ?? -1)) {
            soloThumb[key] = t;
            soloThumbPlays[key] = plays;
          }
          if (plays >= (anyThumbPlays[key] ?? -1)) {
            anyThumb[key] = t;
            anyThumbPlays[key] = plays;
          }
        }
      }
    }
    final sorted = counts.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final top = sorted.take(10).map((e) {
      final name = display[e.key] ?? e.key;
      return StatEntry(
        id: name,
        title: name,
        subtitle: '${e.value} plays',
        thumbnail: soloThumb[e.key] ?? anyThumb[e.key] ?? '',
        plays: e.value,
      );
    }).toList();
    return (top, counts.length);
  }

  /// Compute full listening stats for any specific calendar month (for Previous Months Archive & Wrapped).
  Future<ListeningStats> getStatsForMonth(int year, int month) async {
    final db = await _open();
    final startMs = DateTime(year, month, 1).millisecondsSinceEpoch;
    final endMs = DateTime(year, month + 1, 1).millisecondsSinceEpoch;

    final totals = await db.rawQuery(
      'SELECT COUNT(*) as plays, COALESCE(SUM(duration_secs), 0) as secs FROM listen_history WHERE played_at >= ? AND played_at < ?',
      [startMs, endMs],
    );
    final plays = (totals.first['plays'] as num?)?.toInt() ?? 0;
    final secs = (totals.first['secs'] as num?)?.toInt() ?? 0;

    final trackRows = await db.rawQuery('''
      SELECT song_id, title, artist, thumbnail, COUNT(*) as plays
      FROM listen_history
      WHERE played_at >= ? AND played_at < ?
      GROUP BY song_id
      ORDER BY plays DESC
      LIMIT 10
    ''', [startMs, endMs]);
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
      WHERE played_at >= ? AND played_at < ? AND artist != ''
      GROUP BY artist
    ''', [startMs, endMs]);
    final (topArtists, uniqueArtists) = _aggregateSplitArtists(artistRows);

    final tsRows = await db.rawQuery(
      'SELECT played_at FROM listen_history WHERE played_at >= ? AND played_at < ?',
      [startMs, endMs],
    );
    final hourBuckets = List<int>.filled(24, 0);
    var nightPlays = 0;
    final dailyPlays = <String, int>{};
    for (final r in tsRows) {
      final raw = (r['played_at'] as num?)?.toInt() ?? 0;
      if (raw <= 0) continue;
      final dt = DateTime.fromMillisecondsSinceEpoch(raw < 100000000000 ? raw * 1000 : raw);
      hourBuckets[dt.hour]++;
      if (dt.hour >= 23 || dt.hour < 4) nightPlays++;
      final iso = _isoDate(dt);
      dailyPlays[iso] = (dailyPlays[iso] ?? 0) + 1;
    }
    var peakHour = 21;
    var bestBucket = 0;
    for (var h = 0; h < 24; h++) {
      if (hourBuckets[h] > bestBucket) {
        bestBucket = hourBuckets[h];
        peakHour = h;
      }
    }

    return ListeningStats(
      totalPlays: plays,
      totalSeconds: secs,
      topTracks: topTracks,
      topArtists: topArtists,
      nightPlays: nightPlays,
      peakHour: peakHour,
      uniqueArtists: uniqueArtists,
      monthPlays: plays,
      monthSeconds: secs,
      monthTopTracks: topTracks,
      monthTopArtists: topArtists,
      dailyPlays: dailyPlays,
    );
  }

  static String _isoDate(DateTime dt) =>
      '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';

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
    ''');
    final (topArtists, uniqueArtists) = _aggregateSplitArtists(artistRows);

    // Peak hour, late-night plays, active days (for streaks), 84-day heatmap, and available archive months
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final heatmapCutoff = today.subtract(const Duration(days: 83));

    final tsRows = await db.rawQuery(
      'SELECT played_at FROM listen_history ORDER BY played_at DESC LIMIT 4000',
    );
    final hourBuckets = List<int>.filled(24, 0);
    var nightPlays = 0;
    final activeDays = <DateTime>{};
    final dailyPlays = <String, int>{};
    final monthSet = <String, ({int year, int month})>{};
    for (final r in tsRows) {
      final raw = (r['played_at'] as num?)?.toInt() ?? 0;
      if (raw <= 0) continue;
      final dt = DateTime.fromMillisecondsSinceEpoch(raw < 100000000000 ? raw * 1000 : raw);
      hourBuckets[dt.hour]++;
      if (dt.hour >= 23 || dt.hour < 4) nightPlays++;
      final dayOnly = DateTime(dt.year, dt.month, dt.day);
      activeDays.add(dayOnly);
      if (!dayOnly.isBefore(heatmapCutoff) && !dayOnly.isAfter(today)) {
        final iso = _isoDate(dayOnly);
        dailyPlays[iso] = (dailyPlays[iso] ?? 0) + 1;
      }
      monthSet['${dt.year}-${dt.month.toString().padLeft(2, '0')}'] = (year: dt.year, month: dt.month);
    }
    var peakHour = 21;
    var bestBucket = 0;
    for (var h = 0; h < 24; h++) {
      if (hourBuckets[h] > bestBucket) {
        bestBucket = hourBuckets[h];
        peakHour = h;
      }
    }

    // Compute current & longest listening streaks
    final sortedDays = activeDays.toList()..sort();
    var longestStreak = 0;
    var run = 0;
    DateTime? prevDay;
    for (final d in sortedDays) {
      if (prevDay != null && d.difference(prevDay).inDays == 1) {
        run++;
      } else {
        run = 1;
      }
      if (run > longestStreak) longestStreak = run;
      prevDay = d;
    }
    var currentStreak = 0;
    var cursor = activeDays.contains(today)
        ? today
        : today.subtract(const Duration(days: 1));
    while (activeDays.contains(cursor)) {
      currentStreak++;
      cursor = cursor.subtract(const Duration(days: 1));
    }

    final availableMonths = monthSet.values.toList()
      ..sort((a, b) => (b.year * 12 + b.month).compareTo(a.year * 12 + a.month));

    // Current calendar month stats for Monthly Wrapped
    final monthStartMs = DateTime(now.year, now.month, 1).millisecondsSinceEpoch;
    final mTotals = await db.rawQuery(
      'SELECT COUNT(*) as plays, COALESCE(SUM(duration_secs), 0) as secs FROM listen_history WHERE played_at >= ?',
      [monthStartMs],
    );
    final monthPlays = (mTotals.first['plays'] as num?)?.toInt() ?? 0;
    final monthSecs = (mTotals.first['secs'] as num?)?.toInt() ?? 0;

    final mTrackRows = await db.rawQuery('''
      SELECT song_id, title, artist, thumbnail, COUNT(*) as plays
      FROM listen_history
      WHERE played_at >= ?
      GROUP BY song_id
      ORDER BY plays DESC
      LIMIT 10
    ''', [monthStartMs]);
    final monthTopTracks = mTrackRows
        .map((r) => StatEntry(
              id: r['song_id'] as String,
              title: r['title'] as String,
              subtitle: r['artist'] as String,
              thumbnail: r['thumbnail'] as String,
              plays: (r['plays'] as num).toInt(),
            ))
        .toList();

    final mArtistRows = await db.rawQuery('''
      SELECT artist, thumbnail, COUNT(*) as plays
      FROM listen_history
      WHERE played_at >= ? AND artist != ''
      GROUP BY artist
    ''', [monthStartMs]);
    final (monthTopArtists, _) = _aggregateSplitArtists(mArtistRows);

    return ListeningStats(
      totalPlays: totalPlays,
      totalSeconds: totalSecs,
      topTracks: topTracks,
      topArtists: topArtists,
      nightPlays: nightPlays,
      peakHour: peakHour,
      uniqueArtists: uniqueArtists,
      monthPlays: monthPlays,
      monthSeconds: monthSecs,
      monthTopTracks: monthTopTracks,
      monthTopArtists: monthTopArtists,
      currentStreakDays: currentStreak,
      longestStreakDays: longestStreak,
      availableMonths: availableMonths,
      dailyPlays: dailyPlays,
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
