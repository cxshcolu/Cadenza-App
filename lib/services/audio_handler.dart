import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/services.dart';
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import 'innertube_service.dart';
import 'media_cache_service.dart';
import 'stream_proxy_service.dart';

const _audioFxChannel = MethodChannel('com.cxshcolu.cadenza/audio_fx');

typedef StreamUrlResolver = Future<ResolvedStream?> Function(
  SongItem song, {
  bool forceRefresh,
});

enum RepeatKind { off, all, one }

class CadenzaAudioHandler extends BaseAudioHandler with QueueHandler, SeekHandler {
  late final AndroidEqualizer _equalizer;
  late final AndroidLoudnessEnhancer _loudness;
  late final AudioPlayer _player;
  StreamUrlResolver? streamResolver;
  Future<ResolvedStream?> Function(SongItem song)? losslessUpgrader;
  LocalStreamProxy? streamProxy;
  int _loadGeneration = 0;

  List<SongItem> _songs = [];
  int _index = -1;
  bool _shuffle = false;
  RepeatKind _repeat = RepeatKind.off;
  double _speed = 1.0;
  double _pitch = 1.0;

  // Transition / Smooth Fade
  String _transitionMode = 'Smooth Fade'; // 'Gapless' | 'Smooth Fade'
  int _fadeSeconds = 3;
  Timer? _fadeTimer;

  // Cached DSP settings re-applied automatically whenever Android creates/switches audio session
  bool _eqEnabled = false;
  List<double> _eqBandsDb = const [0, 0, 0, 0, 0, 0];
  bool _limiterEnabled = false;
  double _limiterCeilingDb = 0.0;
  double _preampDb = 0.0;
  bool _reverbEnabled = false;
  String _reverbPreset = 'Hall';
  double _reverbMix = 0.50;

  // 8D Audio true stereo panning orbit timer
  bool _eightDEnabled = false;
  double _eightDSpeed = 0.12;
  double _eightDDepth = 0.75;
  Timer? _eightDTimer;
  double _eightDPhase = 0.0;

  double get eightDPhase => _eightDPhase;

  /// Current stereo pan (-1.0 = full Left, 0.0 = center, +1.0 = full Right).
  double get eightDPan => _eightDEnabled
      ? (math.cos(_eightDPhase) * _eightDDepth).clamp(-1.0, 1.0)
      : 0.0;

  bool get eightDEnabled => _eightDEnabled;

  // Sleep timer
  Timer? _sleepTimer;
  DateTime? _sleepUntil;
  bool _sleepAfterTrack = false;

  // Behavior preferences & persistent playback session
  bool _saveLastState = true;
  bool _keepShuffleOn = false;
  bool _skipSilence = false;
  bool dataSaver = false;
  bool autoResumeAfterInterruption = true;
  bool _wasPlayingBeforeInterruption = false;
  Timer? _persistTimer;
  Timer? _preloadNextTimer;
  Duration? _pendingRestorePos;
  String? _pendingRestoreSongId;

  Duration get effectivePosition =>
      (_player.processingState == ProcessingState.idle && _pendingRestorePos != null)
          ? _pendingRestorePos!
          : _player.position;

  Future<void> persistSessionNow() => _persistSessionNow();

  final _stateController = StreamController<void>.broadcast();
  Stream<void> get onMetaChanged => _stateController.stream;

  AudioPlayer get player => _player;
  AndroidEqualizer get equalizer => _equalizer;
  AndroidLoudnessEnhancer get loudness => _loudness;
  List<SongItem> get songs => List.unmodifiable(_songs);
  int get currentIndex => _index;
  SongItem? get currentSong =>
      (_index >= 0 && _index < _songs.length) ? _songs[_index] : null;
  bool get shuffle => _shuffle;
  RepeatKind get repeat => _repeat;
  double get speed => _speed;
  double get pitch => _pitch;
  DateTime? get sleepUntil => _sleepUntil;
  bool get sleepAfterTrack => _sleepAfterTrack;

  CadenzaAudioHandler() {
    _equalizer = AndroidEqualizer();
    _loudness = AndroidLoudnessEnhancer();
    // Only attach AndroidEqualizer in just_audio's pipeline; Peak Limiter, Preamp & 8D Stereo Pan
    // run cleanly through native DynamicsProcessing so hardware volume controls are NEVER hijacked!
    _player = Platform.isAndroid
        ? AudioPlayer(
            audioPipeline: AudioPipeline(
              androidAudioEffects: [_equalizer],
            ),
          )
        : AudioPlayer();
    _initSession();
    _player.playbackEventStream.listen(
      _broadcastState,
      onError: (_) {
        // Prevent uncaught PlatformException(0, Source error) from crashing Dart VM
      },
    );
    if (Platform.isAndroid) {
      _player.androidAudioSessionIdStream.listen((sid) {
        if (sid != null && sid > 0) {
          _reapplyAllAndroidFx();
        }
      });
    }
    _player.processingStateStream.listen((st) {
      if (st == ProcessingState.completed) {
        _handleTrackCompleted();
      }
    });
    _player.playingStream.listen((playing) {
      if (!playing) {
        _persistSessionNow();
      }
    });
    _persistTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_player.playing) _persistSessionNow();
    });
  }

  void configureBehavior({
    bool? saveLastState,
    bool? keepShuffleOn,
    bool? skipSilence,
  }) {
    if (saveLastState != null) _saveLastState = saveLastState;
    if (keepShuffleOn != null) _keepShuffleOn = keepShuffleOn;
    if (skipSilence != null) setSkipSilence(skipSilence);
  }

  Future<void> setSkipSilence(bool enabled) async {
    _skipSilence = enabled;
    if (!Platform.isAndroid) return;
    try {
      await _player.setSkipSilenceEnabled(enabled);
    } catch (_) {}
  }

  Future<void> restoreSavedSessionIfEnabled() async {
    try {
      final p = await SharedPreferences.getInstance();
      _saveLastState = p.getBool('pb_save_last') ?? true;
      _keepShuffleOn = p.getBool('pb_keep_shuffle') ?? false;
      _skipSilence = p.getBool('pb_skip_silence') ?? false;
      autoResumeAfterInterruption = p.getBool('pb_auto_resume_focus') ?? true;
      if (_skipSilence) await setSkipSilence(true);
      if (!_saveLastState) return;
      final rawQueue = p.getString('saved_queue_v1');
      if (rawQueue == null || rawQueue.isEmpty) return;
      final decoded = jsonDecode(rawQueue) as List<dynamic>;
      final restored = decoded
          .whereType<Map<String, dynamic>>()
          .map(SongItem.fromJson)
          .where((s) => s.id.isNotEmpty)
          .toList();
      if (restored.isEmpty) return;
      final savedIdx = (p.getInt('saved_queue_idx_v1') ?? 0).clamp(0, restored.length - 1);
      final savedPosMs = p.getInt('saved_queue_pos_ms_v1') ?? 0;
      _shuffle = p.getBool('saved_queue_shuffle_v1') ?? false;
      _songs = restored;
      _index = savedIdx;
      final restoredPos = Duration(milliseconds: savedPosMs);
      if (savedPosMs > 0) {
        _pendingRestorePos = restoredPos;
        _pendingRestoreSongId = _songs[_index].id;
      }
      queue.add(_songs.map(_toMediaItem).toList());
      mediaItem.add(_toMediaItem(_songs[_index]));
      _stateController.add(null);

      // Warm immediately from local file or persistent audio disk cache so reopening plays at the exact timestamp!
      final song = _songs[_index];
      final localPath = song.isLocal
          ? song.localPath
          : await MediaCacheService.instance.existingCachedAudio(song.id);
      if (localPath != null && localPath.isNotEmpty) {
        unawaited(_warmRestoredFile(localPath, restoredPos));
      }
    } catch (_) {}
  }

  Future<void> _warmRestoredFile(String filePath, Duration pos) async {
    try {
      await _player.setFilePath(filePath);
      if (pos.inMilliseconds > 0) {
        await _player.seek(pos);
      }
      _pendingRestorePos = null;
      _pendingRestoreSongId = null;
      _broadcastState(_player.playbackEvent);
      _stateController.add(null);
    } catch (_) {}
  }

  Future<void> _persistSessionNow() async {
    if (!_saveLastState || _songs.isEmpty || _index < 0) return;
    try {
      final p = await SharedPreferences.getInstance();
      final capped = _songs.take(80).map((s) => s.toJson()).toList();
      await p.setString('saved_queue_v1', jsonEncode(capped));
      await p.setInt('saved_queue_idx_v1', _index.clamp(0, capped.length - 1));
      await p.setInt('saved_queue_pos_ms_v1', effectivePosition.inMilliseconds);
      await p.setBool('saved_queue_shuffle_v1', _shuffle);
    } catch (_) {}
  }

  Future<void> _initSession() async {
    final session = await AudioSession.instance;
    await session.configure(const AudioSessionConfiguration.music());
    session.becomingNoisyEventStream.listen((_) => pause());
    // Auto-pause when TikTok / YouTube / calls take audio focus, and auto-resume when they stop!
    session.interruptionEventStream.listen((event) {
      if (event.begin) {
        switch (event.type) {
          case AudioInterruptionType.duck:
            _player.setVolume(0.28);
            break;
          case AudioInterruptionType.pause:
          case AudioInterruptionType.unknown:
            _wasPlayingBeforeInterruption = _player.playing;
            if (_wasPlayingBeforeInterruption) {
              pause();
            }
            break;
        }
      } else {
        switch (event.type) {
          case AudioInterruptionType.duck:
            _player.setVolume(1.0);
            break;
          case AudioInterruptionType.pause:
          case AudioInterruptionType.unknown:
            if (_wasPlayingBeforeInterruption && autoResumeAfterInterruption) {
              _wasPlayingBeforeInterruption = false;
              play();
            }
            break;
        }
      }
    });
  }

  Future<void> playSongs(List<SongItem> list, int startIndex) async {
    if (list.isEmpty) return;
    if (!_keepShuffleOn) {
      _shuffle = false;
    }
    _songs = List<SongItem>.from(list);
    _index = startIndex.clamp(0, _songs.length - 1);
    queue.add(_songs.map(_toMediaItem).toList());
    _stateController.add(null);
    await _loadAndPlay(_songs[_index]);
    unawaited(_persistSessionNow());
  }

  Future<void> jumpToIndex(int idx) async {
    if (idx < 0 || idx >= _songs.length) return;
    _index = idx;
    _stateController.add(null);
    await _loadAndPlay(_songs[_index]);
    unawaited(_persistSessionNow());
  }

  void addToQueue(SongItem song) {
    _songs.add(song);
    queue.add(_songs.map(_toMediaItem).toList());
    _stateController.add(null);
  }

  void playNext(SongItem song) {
    if (_songs.isEmpty || _index < 0) {
      playSongs([song], 0);
      return;
    }
    final insertAt = (_index + 1).clamp(0, _songs.length);
    _songs.insert(insertAt, song);
    queue.add(_songs.map(_toMediaItem).toList());
    _stateController.add(null);
  }

  void reorderQueue(int oldIndex, int newIndex) {
    if (oldIndex < 0 || oldIndex >= _songs.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    newIndex = newIndex.clamp(0, _songs.length - 1);
    final moved = _songs.removeAt(oldIndex);
    _songs.insert(newIndex, moved);
    if (_index == oldIndex) {
      _index = newIndex;
    } else if (oldIndex < _index && newIndex >= _index) {
      _index--;
    } else if (oldIndex > _index && newIndex <= _index) {
      _index++;
    }
    queue.add(_songs.map(_toMediaItem).toList());
    _stateController.add(null);
  }

  void setSleepTimer(Duration? duration, {bool afterTrack = false}) {
    _sleepTimer?.cancel();
    _sleepUntil = null;
    _sleepAfterTrack = afterTrack;
    if (duration != null && duration.inSeconds > 0) {
      _sleepUntil = DateTime.now().add(duration);
      _sleepTimer = Timer(duration, () {
        _sleepUntil = null;
        _sleepAfterTrack = false;
        pause();
        _stateController.add(null);
      });
    }
    _stateController.add(null);
  }

  void removeAt(int idx) {
    if (idx < 0 || idx >= _songs.length) return;
    _songs.removeAt(idx);
    if (_songs.isEmpty) {
      _index = -1;
      stop();
    } else if (idx < _index) {
      _index--;
    } else if (idx == _index) {
      _index = _index.clamp(0, _songs.length - 1);
      _loadAndPlay(_songs[_index]);
    }
    queue.add(_songs.map(_toMediaItem).toList());
    _stateController.add(null);
  }

  Future<void> _loadAndPlay(SongItem song) async {
    final gen = ++_loadGeneration;
    _fadeTimer?.cancel();
    // Reset previous track playback immediately so switching tracks never stays stuck at an old timestamp
    final restoringThisSong = _pendingRestoreSongId == song.id && _pendingRestorePos != null;
    if (!restoringThisSong) {
      _pendingRestorePos = null;
      _pendingRestoreSongId = null;
      try {
        await _player.stop();
      } catch (_) {}
    }
    mediaItem.add(_toMediaItem(song));
    _broadcastState(_player.playbackEvent);
    _stateController.add(null);

    for (var attempt = 0; attempt < 3; attempt++) {
      if (gen != _loadGeneration) return;
      try {
        if (song.isLocal) {
          await _player.setFilePath(song.localPath!);
        } else if (attempt == 2 && losslessUpgrader != null) {
          // Final failover: try lossless mirror if YouTube & SoundCloud both failed
          final flac = await losslessUpgrader!(song);
          if (gen != _loadGeneration) return;
          if (flac == null || flac.url.isEmpty) return;
          await _player.setAudioSource(
            AudioSource.uri(
              Uri.parse(flac.url),
              headers: {
                if (flac.userAgent.isNotEmpty) 'User-Agent': flac.userAgent,
              },
            ),
          );
        } else if (streamResolver != null) {
          final resolved = await streamResolver!(song, forceRefresh: attempt > 0);
          if (gen != _loadGeneration) return;
          if (resolved == null || resolved.url.isEmpty) {
            if (attempt < 2) continue;
            return;
          }
          if (resolved.isLocalFile) {
            try {
              await _player.setFilePath(resolved.url);
            } catch (_) {
              if (resolved.url.contains('cadenza_audio_cache')) {
                try {
                  await File(resolved.url).delete();
                } catch (_) {}
              }
              rethrow;
            }
          } else if (attempt == 0 && streamProxy != null && streamProxy!.port > 0) {
            // Attempt 0: route through localhost 1 MiB chunked Range proxy with exact User-Agent
            final proxyUri = streamProxy!.registerSongUrl(song);
            await _player.setAudioSource(AudioSource.uri(proxyUri));
          } else {
            // Attempt 1: direct ExoPlayer AudioSource fallback
            await _player.setAudioSource(
              AudioSource.uri(
                Uri.parse(resolved.url),
                headers: {
                  if (resolved.userAgent.isNotEmpty) 'User-Agent': resolved.userAgent,
                },
              ),
            );
          }
        } else {
          return;
        }

        if (gen != _loadGeneration) return;
        // Restore saved timestamp if resuming this exact song after app restart
        if (_pendingRestoreSongId == song.id &&
            _pendingRestorePos != null &&
            _pendingRestorePos!.inMilliseconds > 500) {
          final target = _pendingRestorePos!;
          _pendingRestorePos = null;
          _pendingRestoreSongId = null;
          try {
            await _player.seek(target);
          } catch (_) {}
        } else {
          _pendingRestorePos = null;
          _pendingRestoreSongId = null;
        }
        await _player.setSpeed(_speed);
        await _player.setPitch(_pitch);
        _reapplyAllAndroidFx();

        if (_transitionMode == 'Smooth Fade' && _fadeSeconds > 0) {
          await _player.setVolume(0.05);
          unawaited(_player.play().catchError((_) {}));
          _runFadeIn();
        } else {
          await _player.setVolume(1.0);
          unawaited(_player.play().catchError((_) {}));
        }
        _scheduleNextTrackPreload();
        return;
      } catch (_) {
        if (attempt < 2) {
          await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
          continue;
        }
      }
    }
  }

  void _maybeUpgradeToLossless(SongItem song, int gen) {
    if (dataSaver || song.isLocal || losslessUpgrader == null) return;
    if (InnerTubeService.preferredQuality != 'High') return;
    unawaited(() async {
      try {
        final flac = await losslessUpgrader!(song);
        if (flac == null || flac.url.isEmpty) return;
        if (gen != _loadGeneration || currentSong?.id != song.id) return;
        final pos = _player.position;
        final wasPlaying = _player.playing;
        MediaCacheService.instance.cacheStreamInBackground(song.id, flac);
        await _player.setAudioSource(
          AudioSource.uri(
            Uri.parse(flac.url),
            headers: {
              if (flac.userAgent.isNotEmpty) 'User-Agent': flac.userAgent,
            },
          ),
          initialPosition: pos,
        );
        if (gen != _loadGeneration) return;
        await _player.setSpeed(_speed);
        await _player.setPitch(_pitch);
        _reapplyAllAndroidFx();
        if (wasPlaying) {
          unawaited(_player.play().catchError((_) {}));
        }
      } catch (_) {}
    }());
  }

  void _scheduleNextTrackPreload() {
    _preloadNextTimer?.cancel();
    if (dataSaver || _index < 0 || _index + 1 >= _songs.length || streamResolver == null) return;
    final nextSong = _songs[_index + 1];
    if (nextSong.isLocal) return;
    // Wait 4s so the current track buffers undisturbed, then quietly warm the next track into disk cache
    _preloadNextTimer = Timer(const Duration(seconds: 4), () {
      if (_player.processingState == ProcessingState.ready && _player.playing) {
        unawaited(streamResolver!(nextSong, forceRefresh: false).catchError((_) => null));
      }
    });
  }

  void _runFadeIn() {
    _fadeTimer?.cancel();
    final steps = (_fadeSeconds * 15).clamp(8, 90);
    var step = 0;
    _fadeTimer = Timer.periodic(const Duration(milliseconds: 66), (t) {
      step++;
      final vol = (step / steps).clamp(0.05, 1.0);
      _player.setVolume(vol);
      if (step >= steps) t.cancel();
    });
  }

  Future<void> _handleTrackCompleted() async {
    if (_sleepAfterTrack) {
      _sleepAfterTrack = false;
      _sleepUntil = null;
      await pause();
      _stateController.add(null);
      return;
    }
    if (_repeat == RepeatKind.one && currentSong != null) {
      await _player.seek(Duration.zero);
      await _player.play();
      return;
    }
    await skipToNext();
  }

  void toggleShuffle() {
    _shuffle = !_shuffle;
    _stateController.add(null);
  }

  void cycleRepeat() {
    _repeat = switch (_repeat) {
      RepeatKind.off => RepeatKind.all,
      RepeatKind.all => RepeatKind.one,
      RepeatKind.one => RepeatKind.off,
    };
    _stateController.add(null);
  }

  /// Pure speed change (pitch-preserved by default: pitch = 1.0).
  Future<void> setPlaybackSpeed(double newSpeed, {double pitch = 1.0}) async {
    _speed = newSpeed.clamp(0.5, 2.0);
    _pitch = pitch.clamp(0.5, 2.0);
    await _player.setSpeed(_speed);
    await _player.setPitch(_pitch);
    _stateController.add(null);
  }

  void setTransition(String mode, int fadeSeconds) {
    _transitionMode = mode;
    _fadeSeconds = fadeSeconds.clamp(0, 12);
  }

  Future<void> _reapplyAllAndroidFx() async {
    if (_eqEnabled) {
      await applyEqualizer(enabled: true, bandDb: _eqBandsDb);
    }
    if (_limiterEnabled || _preampDb.abs() > 0.05) {
      await applyPeakLimiter(
        enabled: _limiterEnabled,
        ceilingDb: _limiterCeilingDb,
        preampDb: _preampDb,
      );
    }
    if (_reverbEnabled) {
      await applyReverb(enabled: true, preset: _reverbPreset, mix: _reverbMix);
    }
    if (Platform.isAndroid && _eightDEnabled) {
      final sid = _player.androidAudioSessionId ?? 0;
      if (sid > 0) {
        try {
          await _audioFxChannel.invokeMethod('setSpatial', {
            'sessionId': sid,
            'enabled': true,
            'strength': (400 + _eightDDepth * 350).round(),
          });
        } catch (_) {}
      }
    }
  }

  Future<void> applyEqualizer({
    required bool enabled,
    required List<double> bandDb,
  }) async {
    _eqEnabled = enabled;
    _eqBandsDb = List<double>.from(bandDb);
    if (!Platform.isAndroid) return;
    try {
      await _equalizer.setEnabled(enabled);
      if (!enabled) return;
      final params = await _equalizer.parameters;
      final bands = params.bands;
      if (bands.isEmpty || bandDb.isEmpty) return;
      // Map our 6 Cadenza EQ bands smoothly onto the device's N hardware EQ bands
      for (var i = 0; i < bands.length; i++) {
        final srcIdx = ((i * (bandDb.length - 1)) / math.max(1, bands.length - 1)).round().clamp(0, bandDb.length - 1);
        final target = bandDb[srcIdx].clamp(params.minDecibels, params.maxDecibels);
        await bands[i].setGain(target);
      }
    } catch (_) {}
  }

  Future<void> applyPeakLimiter({
    required bool enabled,
    double ceilingDb = 0.0,
    double preampDb = 0.0,
  }) async {
    _limiterEnabled = enabled;
    _limiterCeilingDb = ceilingDb.clamp(-12.0, 0.0);
    _preampDb = preampDb.clamp(-12.0, 12.0);
    if (!Platform.isAndroid) return;
    final sid = _player.androidAudioSessionId ?? 0;
    if (sid <= 0) return;
    try {
      await _audioFxChannel.invokeMethod('setLimiter', {
        'sessionId': sid,
        'enabled': enabled,
        'ceilingDb': _limiterCeilingDb,
        'preampDb': _preampDb,
      });
    } catch (_) {}
  }

  Future<void> applyReverb({
    required bool enabled,
    required String preset,
    double mix = 0.50,
  }) async {
    _reverbEnabled = enabled;
    _reverbPreset = preset;
    _reverbMix = mix.clamp(0.0, 1.0);
    if (!Platform.isAndroid) return;
    final sid = _player.androidAudioSessionId ?? 0;
    if (sid <= 0) return;
    try {
      await _audioFxChannel.invokeMethod('setReverb', {
        'sessionId': sid,
        'enabled': enabled,
        'preset': preset,
        'mix': _reverbMix,
      });
    } catch (_) {}
  }

  void applyEightD({
    required bool enabled,
    required double speedHz,
    double depth = 0.75,
  }) {
    _eightDEnabled = enabled;
    _eightDSpeed = speedHz.clamp(0.04, 0.35);
    _eightDDepth = depth.clamp(0.0, 1.0);
    _eightDTimer?.cancel();
    final sid = Platform.isAndroid ? (_player.androidAudioSessionId ?? 0) : 0;
    if (Platform.isAndroid && sid > 0) {
      _audioFxChannel.invokeMethod('setSpatial', {
        'sessionId': sid,
        'enabled': enabled,
        'strength': enabled ? (400 + _eightDDepth * 350).round() : 0,
      }).catchError((_) {});
    }
    if (!_eightDEnabled) {
      if (Platform.isAndroid && sid > 0) {
        _audioFxChannel.invokeMethod('setStereoPan', {
          'sessionId': sid,
          'leftDb': 0.0,
          'rightDb': 0.0,
        }).catchError((_) {});
      }
      return;
    }
    // 30 Hz smooth stereo panning via hardware DynamicsProcessing per-channel gain.
    // Never touches ExoPlayer volume so hardware volume buttons always work normally!
    _eightDTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (!_player.playing) return;
      _eightDPhase = (_eightDPhase + 0.033 * _eightDSpeed * math.pi * 2.0) % (math.pi * 2.0);
      final curSid = _player.androidAudioSessionId ?? 0;
      if (!Platform.isAndroid || curSid <= 0) return;
      // pan = cos(phase) * depth -> matches orbit dot X position 1:1 (-1 = Left ear, +1 = Right ear)
      final pan = (math.cos(_eightDPhase) * _eightDDepth).clamp(-1.0, 1.0);
      // Subtle front/back depth cue when orbit passes behind your head (sin(phase) > 0)
      final backCue = math.sin(_eightDPhase) > 0
          ? -2.2 * math.sin(_eightDPhase) * _eightDDepth
          : 0.0;
      final leftDb = (pan > 0 ? -18.0 * pan : 0.0) + backCue;
      final rightDb = (pan < 0 ? -18.0 * (-pan) : 0.0) + backCue;
      _audioFxChannel.invokeMethod('setStereoPan', {
        'sessionId': curSid,
        'leftDb': leftDb,
        'rightDb': rightDb,
      }).catchError((_) {});
    });
  }

  String? _lastAnalyzedSongId;

  Future<Map<String, dynamic>?> pollAudioVisualizer() async {
    if (!Platform.isAndroid || !_player.playing) return null;
    final song = currentSong;
    if (song == null) return null;
    try {
      if (_lastAnalyzedSongId != song.id) {
        String? localPath = song.localPath;
        if (localPath == null || localPath.isEmpty) {
          localPath = await MediaCacheService.instance.existingCachedAudio(song.id);
        }
        if (localPath != null && localPath.isNotEmpty) {
          _lastAnalyzedSongId = song.id;
          unawaited(_audioFxChannel.invokeMethod('analyzeSongAudio', {
            'songId': song.id,
            'path': localPath,
          }).catchError((_) {}));
        }
      }
      final raw = await _audioFxChannel.invokeMethod<dynamic>('getSongSpectrum', {
        'songId': song.id,
        'positionMs': _player.position.inMilliseconds,
      });
      if (raw is Map) return Map<String, dynamic>.from(raw);
    } catch (_) {}
    return null;
  }

  Future<void> stopAudioVisualizer() async {}

  @override
  Future<void> play() async {
    // If restored from saved session while idle (never loaded yet), resolve & play now
    if (_player.processingState == ProcessingState.idle && currentSong != null) {
      await _loadAndPlay(currentSong!);
      return;
    }
    try {
      await _player.play();
    } catch (_) {
      if (currentSong != null) {
        await _loadAndPlay(currentSong!);
      }
    }
  }

  @override
  Future<void> pause() async {
    await _player.pause();
    unawaited(_persistSessionNow());
  }

  @override
  Future<void> seek(Duration position) async {
    if (_player.processingState == ProcessingState.idle && currentSong != null) {
      _pendingRestorePos = position;
      _pendingRestoreSongId = currentSong!.id;
      _stateController.add(null);
      unawaited(_persistSessionNow());
      return;
    }
    await _player.seek(position);
    unawaited(_persistSessionNow());
  }

  @override
  Future<void> stop() async {
    _fadeTimer?.cancel();
    _eightDTimer?.cancel();
    _persistTimer?.cancel();
    await _persistSessionNow();
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() async {
    if (_songs.isEmpty) return;
    int nextIdx;
    if (_shuffle && _songs.length > 1) {
      nextIdx = (_index + 1 + DateTime.now().millisecond % (_songs.length - 1)) % _songs.length;
    } else if (_index + 1 < _songs.length) {
      nextIdx = _index + 1;
    } else if (_repeat == RepeatKind.all) {
      nextIdx = 0;
    } else {
      return;
    }
    await jumpToIndex(nextIdx);
  }

  @override
  Future<void> skipToPrevious() async {
    if (_songs.isEmpty) return;
    if (_player.position.inSeconds > 3) {
      await _player.seek(Duration.zero);
      return;
    }
    if (_index > 0) {
      await jumpToIndex(_index - 1);
    } else if (_repeat == RepeatKind.all) {
      await jumpToIndex(_songs.length - 1);
    } else {
      await _player.seek(Duration.zero);
    }
  }

  MediaItem _toMediaItem(SongItem s) => MediaItem(
        id: s.id,
        title: s.title,
        artist: s.artist,
        album: s.album ?? 'Cadenza',
        duration: s.durationSecs != null ? Duration(seconds: s.durationSecs!) : null,
        artUri: s.thumbnail.isNotEmpty ? Uri.tryParse(s.thumbnail) : null,
      );

  void _broadcastState(PlaybackEvent event) {
    final playing = _player.playing;
    playbackState.add(
      playbackState.value.copyWith(
        controls: [
          MediaControl.skipToPrevious,
          playing ? MediaControl.pause : MediaControl.play,
          MediaControl.skipToNext,
        ],
        systemActions: const {
          MediaAction.seek,
          MediaAction.seekForward,
          MediaAction.seekBackward,
        },
        androidCompactActionIndices: const [0, 1, 2],
        processingState: switch (_player.processingState) {
          ProcessingState.idle => AudioProcessingState.idle,
          ProcessingState.loading => AudioProcessingState.loading,
          ProcessingState.buffering => AudioProcessingState.buffering,
          ProcessingState.ready => AudioProcessingState.ready,
          ProcessingState.completed => AudioProcessingState.completed,
        },
        playing: playing,
        updatePosition: _player.position,
        bufferedPosition: _player.bufferedPosition,
        speed: _player.speed,
        queueIndex: _index >= 0 ? _index : null,
      ),
    );
  }
}
