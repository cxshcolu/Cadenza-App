import 'dart:io';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../models/song.dart';
import 'innertube_service.dart';
import 'library_db.dart';
import 'media_cache_service.dart';

class DownloadService {
  final InnerTubeService _innerTube;
  final LibraryDb _db;

  DownloadService(this._innerTube, this._db);

  Future<Directory> getDownloadsFolder() async {
    Directory? base;
    if (Platform.isAndroid) {
      try {
        base = await getExternalStorageDirectory();
      } catch (_) {}
    }
    base ??= await getApplicationDocumentsDirectory();
    final dir = Directory(p.join(base.path, 'Cadenza Downloaded Songs'));
    if (!dir.existsSync()) {
      dir.createSync(recursive: true);
    }
    return dir;
  }

  String _safeFileName(SongItem song) {
    final raw = '${song.artist} - ${song.title}'.replaceAll(RegExp(r'[\\/:*?"<>|]'), '').trim();
    final clipped = raw.length > 64 ? raw.substring(0, 64).trim() : raw;
    final prefix = clipped.isNotEmpty ? clipped : 'Track';
    return '$prefix [${song.id}].m4a';
  }

  Future<String?> existingLocalFile(String songId) async {
    final path = await _db.getDownloadPath(songId);
    if (path != null && File(path).existsSync()) {
      return path;
    }
    return null;
  }

  Future<bool> downloadSong(SongItem song) async {
    final dir = await getDownloadsFolder();
    final file = File(p.join(dir.path, _safeFileName(song)));

    // Instant promotion if already in audio disk cache
    final cachedPath = await MediaCacheService.instance.existingCachedAudio(song.id);
    if (cachedPath != null && File(cachedPath).existsSync()) {
      try {
        await File(cachedPath).copy(file.path);
        final size = await file.length();
        if (size > 16 * 1024) {
          await _db.saveDownload(song, file.path, size);
          return true;
        }
      } catch (_) {}
    }

    final client = http.Client();
    try {
      final stream = await _innerTube.resolveStream(song.id);
      if (stream == null || stream.url.isEmpty) return false;

      final req = http.Request('GET', Uri.parse(stream.url))
        ..headers['User-Agent'] = stream.userAgent
        ..headers['Accept'] = '*/*'
        ..headers['Range'] = 'bytes=0-';
      final streamed = await client.send(req).timeout(const Duration(seconds: 60));
      if (streamed.statusCode < 200 || streamed.statusCode >= 300) return false;

      final tmpFile = File('${file.path}.part');
      final sink = tmpFile.openWrite();
      int total = 0;
      try {
        await for (final chunk in streamed.stream) {
          sink.add(chunk);
          total += chunk.length;
        }
        await sink.flush();
        await sink.close();
      } catch (_) {
        await sink.close().catchError((_) {});
        if (tmpFile.existsSync()) tmpFile.deleteSync();
        return false;
      }

      if (total <= 16 * 1024) {
        if (tmpFile.existsSync()) tmpFile.deleteSync();
        return false;
      }
      if (file.existsSync()) file.deleteSync();
      await tmpFile.rename(file.path);
      await _db.saveDownload(song, file.path, total);
      return true;
    } catch (_) {
      return false;
    } finally {
      client.close();
    }
  }

  Future<void> deleteDownload(String songId) async {
    final path = await _db.getDownloadPath(songId);
    if (path != null) {
      final f = File(path);
      if (f.existsSync()) f.deleteSync();
    }
    await _db.removeDownload(songId);
  }
}
