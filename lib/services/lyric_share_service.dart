import 'dart:io';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'lyrics_service.dart';

class LyricShareService {
  static const _channel = MethodChannel('com.cxshcolu.cadenza/lyric_share');
  static void Function(double progress, String stage)? _progressListener;
  static bool _handlerBound = false;

  static void setExportProgressListener(void Function(double progress, String stage)? listener) {
    _progressListener = listener;
    if (!_handlerBound) {
      _handlerBound = true;
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'exportProgress') {
          final args = call.arguments;
          if (args is Map) {
            final p = (args['progress'] as num?)?.toDouble() ?? 0.0;
            final s = (args['stage'] as String?) ?? 'Rendering…';
            _progressListener?.call(p.clamp(0.0, 1.0), s);
          }
        }
      });
    }
  }

  /// Returns ONLY installed social apps mapped to their real Android launcher icon PNG bytes.
  static Future<Map<String, Uint8List>> getInstalledAppIcons() async {
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>('getInstalledApps');
      if (raw == null) return const {};
      final out = <String, Uint8List>{};
      raw.forEach((k, v) {
        if (v is Uint8List && v.isNotEmpty) {
          out[k] = v;
        }
      });
      return out;
    } catch (_) {
      return const {};
    }
  }

  static Future<File> saveTempPng(Uint8List bytes) async {
    final cacheDir = await getTemporaryDirectory();
    final dir = Directory('${cacheDir.path}/share_exports');
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File('${dir.path}/cadenza_lyrics_${DateTime.now().millisecondsSinceEpoch}.png');
    await file.writeAsBytes(bytes, flush: true);
    return file;
  }

  static Future<String?> cacheCoverToFile(String coverUrl) async {
    if (coverUrl.trim().isEmpty) return null;
    if (!coverUrl.startsWith('http://') && !coverUrl.startsWith('https://')) {
      return File(coverUrl).existsSync() ? coverUrl : null;
    }
    try {
      final cacheDir = await getTemporaryDirectory();
      final dir = Directory('${cacheDir.path}/share_exports');
      if (!await dir.exists()) await dir.create(recursive: true);
      final file = File('${dir.path}/cover_${coverUrl.hashCode.abs()}.jpg');
      if (await file.exists() && await file.length() > 1000) return file.path;
      final resp = await http.get(Uri.parse(coverUrl)).timeout(const Duration(seconds: 10));
      if (resp.statusCode == 200 && resp.bodyBytes.isNotEmpty) {
        await file.writeAsBytes(resp.bodyBytes, flush: true);
        return file.path;
      }
    } catch (_) {}
    return null;
  }

  static Future<String?> exportKaraokeVideo({
    required int width,
    required int height,
    required String title,
    required String artist,
    required String style,
    required String bgMode,
    required double brightness,
    required bool liquidGlass,
    required int accentArgb,
    required int solidArgb,
    required List<LyricLine> lines,
    required List<String?> subLines,
    required int startMs,
    required int endMs,
    int? audioStartMs,
    String? coverPath,
    String? customBgPath,
    String? animatedCoverUrl,
    String? audioSource,
  }) async {
    final serializedLines = <Map<String, dynamic>>[];
    for (var i = 0; i < lines.length; i++) {
      final l = lines[i];
      final lStart = l.time.inMilliseconds;
      final lEnd = l.end?.inMilliseconds ??
          (i + 1 < lines.length ? lines[i + 1].time.inMilliseconds : endMs);
      serializedLines.add({
        'text': l.text,
        'sub': i < subLines.length ? subLines[i] : null,
        'startMs': lStart,
        'endMs': lEnd,
        'words': l.words
            .map((w) => {
                  'text': w.text,
                  'startMs': w.start.inMilliseconds,
                  'endMs': w.end.inMilliseconds,
                })
            .toList(),
      });
    }

    return await _channel.invokeMethod<String>('exportKaraokeVideo', {
      'width': width,
      'height': height,
      'title': title,
      'artist': artist,
      'style': style,
      'bgMode': bgMode,
      'brightness': brightness,
      'liquidGlass': liquidGlass,
      'accentColor': accentArgb,
      'solidColor': solidArgb,
      'coverPath': coverPath,
      'customBgPath': customBgPath,
      'animatedCoverUrl': animatedCoverUrl,
      'audioSource': audioSource,
      'startMs': startMs,
      'endMs': endMs,
      'audioStartMs': audioStartMs ?? startMs,
      'lines': serializedLines,
    });
  }

  static Future<bool> shareFile({
    required String path,
    required String mime,
    required String target,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('shareFile', {
        'path': path,
        'mime': mime,
        'target': target,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }

  static Future<bool> saveToGallery({
    required String path,
    required String mime,
    required String filename,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('saveToGallery', {
        'path': path,
        'mime': mime,
        'filename': filename,
      });
      return ok == true;
    } catch (_) {
      return false;
    }
  }
}
