import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import '../models/song.dart';
import '../providers/player_provider.dart';

class WidgetSyncService {
  static const _ch = MethodChannel('com.cxshcolu.cadenza/widget');
  static bool _started = false;
  static int _accentArgb = 0xFFF5A623;

  static void start() {
    if (!Platform.isAndroid || _started) return;
    _started = true;

    _ch.setMethodCallHandler((call) async {
      if (call.method == 'widgetAction') {
        final action = call.arguments?.toString() ?? '';
        await _handleAction(action);
      }
    });

    cadenzaAudioHandler.onMetaChanged.listen((_) => pushNow());
    cadenzaAudioHandler.playingStream.listen((_) => pushNow());

    unawaited(() async {
      await pushNow();
      try {
        final pending = await _ch.invokeMethod<String>('takePendingAction');
        if (pending != null && pending.isNotEmpty) {
          await _handleAction(pending);
        }
      } catch (_) {}
    }());
  }

  static void updateAccent(int argb) {
    if (_accentArgb == argb) return;
    _accentArgb = argb;
    pushNow();
  }

  static Future<void> pushNow() async {
    if (!Platform.isAndroid) return;
    final song = cadenzaAudioHandler.currentSong;
    try {
      await _ch.invokeMethod('updateWidget', {
        'title': song?.title ?? 'Nothing playing',
        'artist': song?.artist ?? 'Tap to open Cadenza',
        'playing': cadenzaAudioHandler.player.playing,
        'codec': cadenzaAudioHandler.currentCodec ?? '',
        'coverUrl': song?.thumbnail ?? '',
        'accentArgb': _accentArgb,
      });
    } catch (_) {}
  }

  static Future<void> pushRemote({required SongItem song, required bool playing}) async {
    if (!Platform.isAndroid) return;
    try {
      await _ch.invokeMethod('updateWidget', {
        'title': song.title,
        'artist': song.artist,
        'playing': playing,
        'codec': '',
        'coverUrl': song.thumbnail,
        'accentArgb': _accentArgb,
      });
    } catch (_) {}
  }

  static Future<void> _handleAction(String action) async {
    switch (action) {
      case 'play_pause':
        if (cadenzaAudioHandler.player.playing) {
          await cadenzaAudioHandler.pause();
        } else {
          await cadenzaAudioHandler.play();
        }
        break;
      case 'next':
        await cadenzaAudioHandler.skipToNext();
        break;
      case 'prev':
        await cadenzaAudioHandler.skipToPrevious();
        break;
    }
    await pushNow();
  }
}
