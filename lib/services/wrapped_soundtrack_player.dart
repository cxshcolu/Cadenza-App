import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:just_audio/just_audio.dart';
import '../models/song.dart';
import '../providers/player_provider.dart';
import 'innertube_service.dart';
import 'media_cache_service.dart';

/// Isolated dual-deck audio engine for Monthly Wrapped.
///
/// Plays chapter soundtracks completely independently from the main
/// [CadenzaAudioHandler] so the user's queue, notification, Floating Island,
/// Discord RPC, and play history are never touched.
///
/// Features:
/// - Pre-resolves chapter streams in the background for instant transitions.
/// - Equal-power (cosine/sine) dual-deck crossfades (~1.2s) between tracks.
/// - Smart hook-offset seek so each track drops straight into its chorus/energy.
/// - Smooth ducking on hold-to-pause and smooth fade on mute/exit.
/// - Pauses the main player on open and resumes it on exit if it was playing.
class WrappedSoundtrackPlayer {
  final AudioPlayer _deckA = AudioPlayer(
    handleInterruptions: false,
    androidApplyAudioAttributes: false,
  );
  final AudioPlayer _deckB = AudioPlayer(
    handleInterruptions: false,
    androidApplyAudioAttributes: false,
  );

  bool _usingA = true;
  bool _muted = false;
  bool _ducked = false;
  bool _disposed = false;
  bool _pausedMainPlayer = false;
  int _gen = 0;

  String? _currentSongId;
  SongItem? _currentSong;
  final Map<String, ResolvedStream> _resolvedCache = {};

  /// Global pre-warm cache shared with StatsScreen so Wrapped music starts immediately on open.
  static final Map<String, ResolvedStream> _globalPrewarmCache = {};
  static final Set<String> _globalPrewarming = {};

  /// Pre-warms stream URLs & local audio cache for upcoming Wrapped chapters before the user opens Wrapped.
  static void warmUpSongs(List<SongItem> songs) {
    final resolver = cadenzaAudioHandler.streamResolver;
    if (resolver == null) return;
    for (final s in songs.take(4)) {
      if (s.id.isEmpty || _globalPrewarmCache.containsKey(s.id) || !_globalPrewarming.add(s.id)) {
        continue;
      }
      unawaited(() async {
        try {
          final diskPath = await MediaCacheService.instance.existingCachedAudio(s.id);
          if (diskPath != null && diskPath.isNotEmpty) {
            _globalPrewarmCache[s.id] = ResolvedStream(
              url: diskPath,
              userAgent: '',
              isLocalFile: true,
            );
            return;
          }
          final res = await resolver(s, forceRefresh: false);
          if (res != null && res.url.isNotEmpty) {
            _globalPrewarmCache[s.id] = res;
            if (!res.isLocalFile) {
              MediaCacheService.instance.cacheStreamInBackground(s.id, res);
            }
          }
        } catch (_) {
        } finally {
          _globalPrewarming.remove(s.id);
        }
      }());
    }
  }

  AudioPlayer get _activeDeck => _usingA ? _deckA : _deckB;
  AudioPlayer get _inactiveDeck => _usingA ? _deckB : _deckA;

  String? get currentSongId => _currentSongId;
  SongItem? get currentSong => _currentSong;
  bool get muted => _muted;

  double get _targetVolume => _muted ? 0.0 : (_ducked ? 0.24 : 1.0);

  /// Pause the main app player (if currently playing) without altering its queue.
  Future<void> suspendMainPlayer() async {
    try {
      if (cadenzaAudioHandler.player.playing) {
        _pausedMainPlayer = true;
        await cadenzaAudioHandler.pause();
      }
    } catch (_) {}
  }

  /// Pre-resolve unique chapter tracks in the background so slide transitions
  /// crossfade immediately without waiting on network resolution.
  void preloadChapters(List<SongItem> songs) {
    final resolver = cadenzaAudioHandler.streamResolver;
    if (resolver == null) return;
    final seen = <String>{};
    for (final s in songs) {
      if (s.id.isEmpty || !seen.add(s.id)) continue;
      unawaited(() async {
        try {
          if (_disposed || _resolvedCache.containsKey(s.id)) return;
          final res = await resolver(s, forceRefresh: false);
          if (!_disposed && res != null && res.url.isNotEmpty) {
            _resolvedCache[s.id] = res;
          }
        } catch (_) {}
      }());
    }
  }

  /// Smoothly crossfade from the currently playing chapter track to [song].
  ///
  /// [hookOffset] jumps directly into the chorus/hook when the track is long
  /// enough, matching the snappy feel of Spotify Wrapped chapters.
  Future<void> switchTo(
    SongItem song, {
    Duration hookOffset = const Duration(seconds: 26),
    Duration crossfade = const Duration(milliseconds: 1150),
  }) async {
    if (_disposed) return;
    if (song.id == _currentSongId && _activeDeck.playing) return;

    final gen = ++_gen;
    _currentSongId = song.id;
    _currentSong = song;

    if (_muted) {
      // Remember the track for when the user unmutes, but don't stream while muted.
      return;
    }

    final outgoing = _activeDeck;
    final incoming = _inactiveDeck;

    try {
      final loaded = await _loadIntoDeck(incoming, song);
      if (!loaded || _disposed || gen != _gen || _muted) return;

      // Seek into the hook / energy sweet spot if track duration allows it
      final dur = incoming.duration;
      if (dur != null && dur.inSeconds > 45) {
        final target = dur.inSeconds > hookOffset.inSeconds + 25
            ? hookOffset
            : Duration(milliseconds: (dur.inMilliseconds * 0.24).round());
        try {
          await incoming.seek(target);
        } catch (_) {}
      }

      if (_disposed || gen != _gen || _muted) return;
      await incoming.setLoopMode(LoopMode.one);
      await incoming.setVolume(0.0);
      unawaited(incoming.play().catchError((_) {}));

      // Flip active deck pointer so subsequent calls know incoming is now live
      _usingA = !_usingA;

      final wasOutgoingPlaying = outgoing.playing;
      final outStartVol = wasOutgoingPlaying ? outgoing.volume : 0.0;
      final steps = (crossfade.inMilliseconds / 35).round().clamp(12, 60);
      final stepWait = Duration(milliseconds: (crossfade.inMilliseconds / steps).round());

      for (var i = 1; i <= steps; i++) {
        if (_disposed || gen != _gen) {
          // A newer transition started — ensure old outgoing deck is silenced
          unawaited(outgoing.stop().catchError((_) {}));
          return;
        }
        final t = i / steps;
        final inGain = math.sin(t * math.pi * 0.5) * _targetVolume;
        final outGain = math.cos(t * math.pi * 0.5) * outStartVol;
        try {
          await incoming.setVolume(inGain.clamp(0.0, 1.0));
          if (wasOutgoingPlaying) {
            await outgoing.setVolume(outGain.clamp(0.0, 1.0));
          }
        } catch (_) {}
        await Future<void>.delayed(stepWait);
      }

      if (wasOutgoingPlaying) {
        try {
          await outgoing.stop();
          await outgoing.setVolume(0.0);
        } catch (_) {}
      }
    } catch (e) {
      debugPrint('[wrapped-audio] switchTo(${song.id}) failed: $e');
    }
  }

  /// Smoothly duck audio volume on hold-to-pause (true) or restore (false).
  Future<void> setDucked(bool ducked) async {
    if (_disposed || _ducked == ducked) return;
    _ducked = ducked;
    if (_muted) return;
    await _rampVolume(_activeDeck, _targetVolume, const Duration(milliseconds: 220));
  }

  /// Smoothly mute or unmute the Wrapped soundtrack without touching the main player.
  Future<void> setMuted(bool muted) async {
    if (_disposed || _muted == muted) return;
    _muted = muted;
    if (muted) {
      await Future.wait([
        _rampVolume(_deckA, 0.0, const Duration(milliseconds: 200)),
        _rampVolume(_deckB, 0.0, const Duration(milliseconds: 200)),
      ]);
      try {
        await _deckA.pause();
        await _deckB.pause();
      } catch (_) {}
    } else {
      final song = _currentSong;
      if (_activeDeck.processingState == ProcessingState.ready && song != null) {
        unawaited(_activeDeck.play().catchError((_) {}));
        await _rampVolume(_activeDeck, _targetVolume, const Duration(milliseconds: 260));
      } else if (song != null) {
        _currentSongId = null;
        await switchTo(song);
      }
    }
  }

  /// Fade out cleanly, dispose both private decks, and resume the main player
  /// if it was playing when Wrapped opened.
  Future<void> dispose() async {
    if (_disposed) return;
    _disposed = true;
    _gen++;

    try {
      await Future.wait([
        _rampVolume(_deckA, 0.0, const Duration(milliseconds: 240)),
        _rampVolume(_deckB, 0.0, const Duration(milliseconds: 240)),
      ]);
    } catch (_) {}

    try {
      await _deckA.stop();
      await _deckB.stop();
      await _deckA.dispose();
      await _deckB.dispose();
    } catch (_) {}

    if (_pausedMainPlayer) {
      _pausedMainPlayer = false;
      try {
        await cadenzaAudioHandler.play();
      } catch (_) {}
    }
  }

  Future<bool> _loadIntoDeck(AudioPlayer deck, SongItem song) async {
    if (song.isLocal && song.localPath != null && song.localPath!.isNotEmpty) {
      await deck.setFilePath(song.localPath!);
      return true;
    }
    // Check local disk cache FIRST for <25ms instant playback!
    final diskPath = await MediaCacheService.instance.existingCachedAudio(song.id);
    if (diskPath != null && diskPath.isNotEmpty) {
      await deck.setFilePath(diskPath);
      return true;
    }
    final resolver = cadenzaAudioHandler.streamResolver;
    if (resolver == null) return false;

    final resolved = _resolvedCache[song.id] ??
        _globalPrewarmCache[song.id] ??
        await resolver(song, forceRefresh: false);
    if (resolved == null || resolved.url.isEmpty) return false;
    _resolvedCache[song.id] = resolved;
    _globalPrewarmCache[song.id] = resolved;
    if (!resolved.isLocalFile) {
      MediaCacheService.instance.cacheStreamInBackground(song.id, resolved);
    }

    final isHls = resolved.url.contains('.m3u8') || resolved.url.contains('/hls/');
    if (resolved.isLocalFile) {
      await deck.setFilePath(resolved.url);
      return true;
    }
    final proxy = cadenzaAudioHandler.streamProxy;
    if (!isHls && proxy != null && proxy.port > 0) {
      try {
        final proxyUri = proxy.registerSongUrl(song);
        await deck.setAudioSource(AudioSource.uri(proxyUri));
        return true;
      } catch (_) {
        // Fall through to direct ExoPlayer source
      }
    }
    await deck.setAudioSource(
      AudioSource.uri(
        Uri.parse(resolved.url),
        headers: {
          if (resolved.userAgent.isNotEmpty) 'User-Agent': resolved.userAgent,
        },
      ),
    );
    return true;
  }

  Future<void> _rampVolume(AudioPlayer deck, double to, Duration duration) async {
    try {
      final from = deck.volume;
      if ((from - to).abs() < 0.01) {
        await deck.setVolume(to.clamp(0.0, 1.0));
        return;
      }
      const steps = 8;
      final stepWait = Duration(milliseconds: (duration.inMilliseconds / steps).round());
      for (var i = 1; i <= steps; i++) {
        final v = from + (to - from) * (i / steps);
        await deck.setVolume(v.clamp(0.0, 1.0));
        await Future<void>.delayed(stepWait);
      }
    } catch (_) {}
  }
}
