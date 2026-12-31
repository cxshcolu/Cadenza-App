import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:audio_service/audio_service.dart';
import 'package:audio_session/audio_session.dart';
import 'package:flutter/foundation.dart';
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
  late AudioPlayer _player;
  final List<StreamSubscription<dynamic>> _playerSubs = [];
  final _playingCtrl = StreamController<bool>.broadcast();
  final _processingCtrl = StreamController<ProcessingState>.broadcast();
  final _positionCtrl = StreamController<Duration>.broadcast();
  final _durationCtrl = StreamController<Duration?>.broadcast();
  StreamUrlResolver? streamResolver;
  Future<ResolvedStream?> Function(SongItem song)? losslessUpgrader;
  LocalStreamProxy? streamProxy;
  bool Function()? isRemoteActive;
  Future<void> Function(String action, {int? positionMs})? onRemoteMediaAction;
  String? _lastRemoteNotifSongId;
  bool? _lastRemoteNotifPlaying;
  int _lastRemoteNotifMs = 0;
  int _loadGeneration = 0;
  int _errorRetryGen = -1;

  List<SongItem> _songs = [];
  int _index = -1;
  bool _shuffle = false;
  RepeatKind _repeat = RepeatKind.off;
  double _speed = 1.0;
  double _pitch = 1.0;

  // Transition / Smooth Fade / Crossfade (0..12s)
  String _transitionMode = 'Smooth Fade'; // 'Gapless' | 'Smooth Fade'
  int _fadeSeconds = 3;
  int crossfadeSecs = 0;
  Timer? _fadeTimer;

  int get _effectiveFadeSecs {
    if (crossfadeSecs > 0) return crossfadeSecs.clamp(0, 12);
    return _transitionMode != 'Gapless' ? _fadeSeconds.clamp(0, 12) : 0;
  }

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
  Timer? _sleepFadeTimer;
  double? _sleepPreFadeVol;
  DateTime? _sleepUntil;
  bool _sleepAfterTrack = false;

  // Behavior preferences & persistent playback session
  bool _saveLastState = true;
  bool _keepShuffleOn = false;
  bool _skipSilence = false;
  bool dataSaver = false;
  bool instantLosslessFallback = true;
  bool autoResumeAfterInterruption = true;
  String? _currentCodec;
  final Map<String, (ResolvedStream, DateTime)> _warmFlacCache = {};
  final Map<String, (ResolvedStream, DateTime)> _warmStreamCache = {};
  AudioPlayer? _activeStandby;
  DateTime _lastTrackSwitchAt = DateTime.fromMillisecondsSinceEpoch(0);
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
  Stream<bool> get playingStream => _playingCtrl.stream;
  Stream<ProcessingState> get processingStateStream => _processingCtrl.stream;
  Stream<Duration> get positionStream => _positionCtrl.stream;
  Stream<Duration?> get durationStream => _durationCtrl.stream;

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
  String? get currentCodec => _currentCodec;

  String? _codecFromStream({String? mime, String? path}) {
    final m = (mime ?? '').toLowerCase();
    if (m.contains('flac') && m.contains('hires')) return 'HI-RES FLAC';
    if (m.contains('flac')) return 'FLAC';
    if (m.contains('opus') || m.contains('webm')) return 'OPUS';
    if (m.contains('mp4') || m.contains('aac') || m.contains('m4a')) return 'AAC';
    if (m.contains('mpeg') || m.contains('mp3')) return 'MP3';
    if (m.contains('wav')) return 'WAV';
    if (m.contains('alac')) return 'ALAC';
    final p = (path ?? '').toLowerCase();
    if (p.endsWith('.flac')) return 'FLAC';
    if (p.endsWith('.opus') || p.endsWith('.webm')) return 'OPUS';
    if (p.endsWith('.m4a') || p.endsWith('.aac') || p.endsWith('.mp4')) return 'AAC';
    if (p.endsWith('.mp3')) return 'MP3';
    if (p.endsWith('.wav')) return 'WAV';
    if (p.endsWith('.alac')) return 'ALAC';
    return null;
  }

  CadenzaAudioHandler() {
    _equalizer = AndroidEqualizer();
    _loudness = AndroidLoudnessEnhancer();
    // Only attach AndroidEqualizer in just_audio's pipeline; Peak Limiter, Preamp & 8D Stereo Pan
    // run cleanly through native DynamicsProcessing so hardware volume controls are NEVER hijacked!
    // Generous 15s-50s lookahead buffer prevents hiccups on Wi-Fi <-> 5G handoffs.
    const loadCfg = AudioLoadConfiguration(
      androidLoadControl: AndroidLoadControl(
        minBufferDuration: Duration(seconds: 15),
        maxBufferDuration: Duration(seconds: 50),
        bufferForPlaybackDuration: Duration(milliseconds: 1200),
        bufferForPlaybackAfterRebufferDuration: Duration(seconds: 2),
      ),
    );
    _player = Platform.isAndroid
        ? AudioPlayer(
            audioLoadConfiguration: loadCfg,
            audioPipeline: AudioPipeline(
              androidAudioEffects: [_equalizer],
            ),
          )
        : AudioPlayer(audioLoadConfiguration: loadCfg);
    _initSession();
    _bindPlayer(_player);
    _persistTimer = Timer.periodic(const Duration(seconds: 3), (_) {
      if (_player.playing) _persistSessionNow();
    });
  }

  void _bindPlayer(AudioPlayer p) {
    for (final s in _playerSubs) {
      s.cancel();
    }
    _playerSubs.clear();
    _playerSubs.add(p.playbackEventStream.listen(
      (event) {
        if (p != _player) return;
        _broadcastState(event);
      },
      onError: (Object err, StackTrace _) {
        if (p != _player) return;
        debugPrint('[cadenza-play] playbackEventStream error: $err');
        final song = currentSong;
        if (song != null && !song.isLocal && _errorRetryGen != _loadGeneration) {
          _errorRetryGen = _loadGeneration;
          _warmStreamCache.remove(song.id);
          unawaited(_loadAndPlay(song, forceFreshStart: true));
        }
      },
    ));
    if (Platform.isAndroid) {
      _playerSubs.add(p.androidAudioSessionIdStream.listen((sid) {
        if (p != _player) return;
        if (sid != null && sid > 0) {
          _reapplyAllAndroidFx();
        }
      }));
    }
    _playerSubs.add(p.processingStateStream.listen((st) {
      if (p != _player) return;
      _processingCtrl.add(st);
      if (st == ProcessingState.completed) {
        _handleTrackCompleted();
      }
    }));
    _playerSubs.add(p.playingStream.listen((playing) {
      if (p != _player) return;
      _playingCtrl.add(playing);
      if (!playing) {
        _persistSessionNow();
      }
    }));
    _playerSubs.add(p.positionStream.listen((pos) {
      if (p != _player) return;
      _positionCtrl.add(pos);
      _checkAutoFadeOut(pos);
    }));
    _playerSubs.add(p.durationStream.listen((dur) {
      if (p != _player) return;
      _durationCtrl.add(dur);
    }));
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
      crossfadeSecs = (p.getInt('pb_crossfade_secs') ?? 0).clamp(0, 12);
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
    _sleepFadeTimer?.cancel();
    if (_sleepPreFadeVol != null) {
      unawaited(_player.setVolume(_sleepPreFadeVol!).catchError((_) {}));
      _sleepPreFadeVol = null;
    }
    _sleepUntil = null;
    _sleepAfterTrack = afterTrack;
    if (duration != null && duration.inSeconds > 0) {
      _sleepUntil = DateTime.now().add(duration);
      const fadeSecs = 15;
      final fadeDelay = duration.inSeconds > fadeSecs + 3
          ? Duration(seconds: duration.inSeconds - fadeSecs)
          : Duration.zero;

      if (duration.inSeconds > fadeSecs + 3) {
        _sleepTimer = Timer(fadeDelay, () => _runSleepFadeOut(fadeSecs));
      } else {
        _sleepTimer = Timer(duration, () {
          _sleepUntil = null;
          _sleepAfterTrack = false;
          pause();
          _stateController.add(null);
        });
      }
    }
    _stateController.add(null);
  }

  void _runSleepFadeOut(int fadeSecs) {
    _sleepFadeTimer?.cancel();
    final startVol = _player.volume.clamp(0.05, 1.0);
    _sleepPreFadeVol = startVol;
    const stepMs = 250;
    final totalSteps = (fadeSecs * 1000 / stepMs).round().clamp(4, 120);
    var step = 0;
    _sleepFadeTimer = Timer.periodic(const Duration(milliseconds: stepMs), (t) {
      step++;
      final p = (step / totalSteps).clamp(0.0, 1.0);
      // Smooth equal-power cosine fade-out over the final 15 seconds
      final vol = (startVol * math.cos(p * math.pi * 0.5)).clamp(0.0, 1.0);
      unawaited(_player.setVolume(vol).catchError((_) {}));
      if (step >= totalSteps) {
        t.cancel();
        _sleepUntil = null;
        _sleepAfterTrack = false;
        unawaited(pause().then((_) async {
          final restore = _sleepPreFadeVol ?? 1.0;
          _sleepPreFadeVol = null;
          await _player.setVolume(restore).catchError((_) {});
        }));
        _stateController.add(null);
      }
    });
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

  void _disposeActiveStandby() {
    final stale = _activeStandby;
    _activeStandby = null;
    if (stale != null) {
      unawaited(stale.stop().then((_) => stale.dispose()).catchError((_) {}));
    }
  }

  Future<void> _loadAndPlay(SongItem song, {bool forceFreshStart = false}) async {
    final gen = ++_loadGeneration;
    final now = DateTime.now();
    final isRapidSkip = !forceFreshStart &&
        now.difference(_lastTrackSwitchAt) < const Duration(milliseconds: 180);
    _lastTrackSwitchAt = now;

    _fadeTimer?.cancel();
    _preloadNextTimer?.cancel();
    _disposeActiveStandby();
    _outroFadeTriggered = false;
    _inOutroFade = false;
    _currentCodec = null;
    if (forceFreshStart) {
      _warmStreamCache.remove(song.id);
    }

    // Reset previous track playback immediately so switching tracks never stays stuck at an old timestamp
    final restoringThisSong = _pendingRestoreSongId == song.id && _pendingRestorePos != null;
    if (!restoringThisSong) {
      _pendingRestorePos = null;
      _pendingRestoreSongId = null;
      try {
        await _player.stop();
      } catch (_) {}
      if (gen != _loadGeneration) return;
    }
    mediaItem.add(_toMediaItem(song));
    _broadcastState(_player.playbackEvent);
    _stateController.add(null);

    // Coalesce rapid consecutive track skips so intermediate tracks never race resolvers or stutter ExoPlayer
    if (isRapidSkip) {
      await Future<void>.delayed(const Duration(milliseconds: 120));
      if (gen != _loadGeneration) return;
    }

    bool isHlsStream(ResolvedStream s) =>
        s.url.contains('.m3u8') ||
        s.url.contains('/hls/') ||
        s.mimeType == 'application/vnd.apple.mpegurl';

    bool isSoundCloudUrl(String url) =>
        url.contains('sndcdn.com') || url.contains('soundcloud.com');

    Future<void> loadResolvedSource(
      ResolvedStream resolved, {
      required bool tryProxy,
    }) async {
      final isHls = isHlsStream(resolved);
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
        return;
      }
      if (tryProxy &&
          !isHls &&
          !isSoundCloudUrl(resolved.url) &&
          streamProxy != null &&
          streamProxy!.port > 0) {
        try {
          final proxyUri = streamProxy!.registerSongUrl(song);
          await _player.setAudioSource(AudioSource.uri(proxyUri));
          return;
        } catch (proxyErr) {
          debugPrint('[cadenza-play] proxy failed for ${song.id}, falling back to direct ExoPlayer: $proxyErr');
          if (gen != _loadGeneration) return;
        }
      }
      await _player.setAudioSource(
        AudioSource.uri(
          Uri.parse(resolved.url),
          headers: {
            if (resolved.userAgent.isNotEmpty) 'User-Agent': resolved.userAgent,
          },
        ),
      );
    }

    ResolvedStream? lastResolved;

    for (var attempt = 0; attempt < 3; attempt++) {
      if (gen != _loadGeneration) return;
      try {
        if (song.isLocal) {
          _currentCodec = _codecFromStream(path: song.localPath) ?? 'LOCAL';
          await _player.setFilePath(song.localPath!);
        } else if (attempt == 0 &&
            !forceFreshStart &&
            InnerTubeService.preferredQuality == 'Lossless' &&
            !dataSaver &&
            _warmFlacFor(song.id) != null) {
          // Song was already upgraded to FLAC recently -> play directly in FLAC without dropping back to AAC/OPUS
          final cachedFlacPath = await MediaCacheService.instance.existingCachedAudio(song.id);
          if (cachedFlacPath != null && cachedFlacPath.toLowerCase().endsWith('.flac')) {
            _currentCodec = 'FLAC';
            await _player.setFilePath(cachedFlacPath);
          } else {
            final flac = _warmFlacFor(song.id)!;
            _currentCodec = _codecFromStream(mime: flac.mimeType) ?? 'FLAC';
            MediaCacheService.instance.cacheStreamInBackground(song.id, flac);
            await _player.setAudioSource(
              AudioSource.uri(
                Uri.parse(flac.url),
                headers: {
                  if (flac.userAgent.isNotEmpty) 'User-Agent': flac.userAgent,
                },
              ),
            );
          }
        } else if (attempt == 0 &&
            !forceFreshStart &&
            InnerTubeService.preferredQuality == 'Lossless' &&
            !instantLosslessFallback &&
            !dataSaver &&
            losslessUpgrader != null) {
          final flac = await losslessUpgrader!(song);
          if (gen != _loadGeneration) return;
          if (flac != null && flac.url.isEmpty == false) {
            _rememberWarmFlac(song.id, flac);
            _currentCodec = _codecFromStream(mime: flac.mimeType) ?? 'FLAC';
            MediaCacheService.instance.cacheStreamInBackground(song.id, flac);
            await _player.setAudioSource(
              AudioSource.uri(
                Uri.parse(flac.url),
                headers: {
                  if (flac.userAgent.isNotEmpty) 'User-Agent': flac.userAgent,
                },
              ),
            );
          } else if (streamResolver != null) {
            final resolved = await streamResolver!(song, forceRefresh: false);
            if (gen != _loadGeneration) return;
            if (resolved == null || resolved.url.isEmpty) continue;
            lastResolved = resolved;
            _currentCodec = _codecFromStream(
                  mime: resolved.mimeType,
                  path: resolved.isLocalFile ? resolved.url : null,
                ) ??
                'OPUS';
            await loadResolvedSource(resolved, tryProxy: true);
          } else {
            return;
          }
        } else if (attempt == 2 && losslessUpgrader != null) {
          // Final failover: try lossless mirror if YouTube & SoundCloud both failed
          final flac = await losslessUpgrader!(song);
          if (gen != _loadGeneration) return;
          if (flac == null || flac.url.isEmpty) return;
          _currentCodec = 'FLAC';
          await _player.setAudioSource(
            AudioSource.uri(
              Uri.parse(flac.url),
              headers: {
                if (flac.userAgent.isNotEmpty) 'User-Agent': flac.userAgent,
              },
            ),
          );
        } else if (streamResolver != null) {
          ResolvedStream? resolved;
          if (!forceFreshStart && attempt == 0) {
            final cachedDisk = await MediaCacheService.instance.existingCachedAudio(song.id);
            if (gen != _loadGeneration) return;
            if (cachedDisk != null && cachedDisk.isNotEmpty) {
              resolved = ResolvedStream(
                url: cachedDisk,
                userAgent: '',
                isLocalFile: true,
              );
            } else {
              resolved = _warmStreamFor(song.id);
            }
          } else {
            _warmStreamCache.remove(song.id);
          }

          if (resolved == null) {
            resolved = await streamResolver!(
              song,
              forceRefresh: forceFreshStart || attempt > 0,
            );
            if (gen != _loadGeneration) return;
            if (resolved != null && resolved.url.isNotEmpty && !resolved.isLocalFile) {
              _rememberWarmStream(song.id, resolved);
            }
          }
          final effective = (resolved != null && resolved.url.isNotEmpty) ? resolved : lastResolved;
          if (effective == null || effective.url.isEmpty) {
            if (attempt < 2) continue;
            _notifyRateLimitIfNeeded();
            return;
          }
          lastResolved = effective;
          if (!effective.isLocalFile) {
            MediaCacheService.instance.cacheStreamInBackground(song.id, effective);
          }
          _currentCodec = _codecFromStream(
                mime: effective.mimeType,
                path: effective.isLocalFile ? effective.url : null,
              ) ??
              'OPUS';
          await loadResolvedSource(
            effective,
            tryProxy: !forceFreshStart && attempt == 0,
          );
          if (gen != _loadGeneration) return;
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
        if (gen != _loadGeneration) return;
        _reapplyAllAndroidFx();

        final fadeSecs = _effectiveFadeSecs;
        if (fadeSecs > 0) {
          await _player.setVolume(0.0);
          if (gen != _loadGeneration) return;
          unawaited(_player.play().catchError((_) {}));
          _runFadeIn(fadeSecs: fadeSecs);
        } else {
          await _player.setVolume(1.0);
          if (gen != _loadGeneration) return;
          unawaited(_player.play().catchError((_) {}));
        }
        _stateController.add(null);
        if (!song.isLocal &&
            InnerTubeService.preferredQuality == 'Lossless' &&
            instantLosslessFallback &&
            _currentCodec != 'FLAC') {
          _maybeUpgradeToLossless(song, gen);
        }
        _scheduleNextTrackPreload();
        return;
      } catch (e) {
        if (gen != _loadGeneration) return;
        _warmStreamCache.remove(song.id);
        debugPrint('[cadenza-play] _loadAndPlay attempt=$attempt song=${song.id} err=$e');
        if (attempt < 2) {
          await Future<void>.delayed(Duration(milliseconds: 250 * (attempt + 1)));
          if (gen != _loadGeneration) return;
          continue;
        }
      }
    }
  }

  ResolvedStream? _warmStreamFor(String songId) {
    final hit = _warmStreamCache[songId];
    if (hit == null) return null;
    if (DateTime.now().difference(hit.$2) > const Duration(minutes: 20)) {
      _warmStreamCache.remove(songId);
      return null;
    }
    return hit.$1;
  }

  void _rememberWarmStream(String songId, ResolvedStream stream) {
    if (_warmStreamCache.length > 100) {
      _warmStreamCache.remove(_warmStreamCache.keys.first);
    }
    _warmStreamCache[songId] = (stream, DateTime.now());
  }

  ResolvedStream? _warmFlacFor(String songId) {
    final hit = _warmFlacCache[songId];
    if (hit == null) return null;
    if (DateTime.now().difference(hit.$2) > const Duration(minutes: 15)) {
      _warmFlacCache.remove(songId);
      return null;
    }
    return hit.$1;
  }

  void _rememberWarmFlac(String songId, ResolvedStream flac) {
    if (_warmFlacCache.length > 100) {
      _warmFlacCache.remove(_warmFlacCache.keys.first);
    }
    _warmFlacCache[songId] = (flac, DateTime.now());
  }

  void Function(String message)? onStatusToast;
  int _upgradingGen = -1;

  void triggerLosslessUpgrade({bool notify = false}) {
    final song = currentSong;
    if (song == null || song.isLocal) return;
    if (_currentCodec != null && _currentCodec!.contains('FLAC')) {
      if (notify) onStatusToast?.call('Already playing in $_currentCodec');
      return;
    }
    _maybeUpgradeToLossless(song, _loadGeneration, notify: notify);
  }

  void _maybeUpgradeToLossless(SongItem song, int gen, {bool notify = false}) {
    if (dataSaver || song.isLocal || losslessUpgrader == null) return;
    if (InnerTubeService.preferredQuality != 'Lossless') return;
    if (_upgradingGen == gen) return;
    _upgradingGen = gen;
    unawaited(() async {
      AudioPlayer? standby;
      try {
        onStatusToast?.call('Converting to Lossless FLAC...');
        final flac = _warmFlacFor(song.id) ?? await losslessUpgrader!(song);
        if (flac == null || flac.url.isEmpty) {
          if (_upgradingGen == gen) _upgradingGen = -1;
          if (notify) {
            onStatusToast?.call('FLAC unavailable for this track — keeping ${_currentCodec ?? 'AAC'}');
          }
          return;
        }
        _rememberWarmFlac(song.id, flac);
        if (gen != _loadGeneration || currentSong?.id != song.id) {
          if (_upgradingGen == gen) _upgradingGen = -1;
          return;
        }
        MediaCacheService.instance.cacheStreamInBackground(song.id, flac);

        // Pre-load & buffer FLAC on a silent standby player with audio focus disabled so it NEVER pauses/stops _player!
        standby = AudioPlayer(
          handleInterruptions: false,
          androidApplyAudioAttributes: false,
        );
        _activeStandby = standby;
        await standby.setVolume(0.0);
        await standby.setAudioSource(
          AudioSource.uri(
            Uri.parse(flac.url),
            headers: {
              if (flac.userAgent.isNotEmpty) 'User-Agent': flac.userAgent,
            },
          ),
        );
        if (gen != _loadGeneration || currentSong?.id != song.id) {
          await standby.dispose();
          return;
        }
        final mainDur = _player.duration;
        final flacDur = standby.duration;
        if (mainDur != null && flacDur != null && mainDur.inSeconds > 5 && flacDur.inSeconds > 5) {
          // Reject differently-trimmed album/radio masters (>2.5s diff) so synced lyrics never shift late or early
          if ((mainDur.inMilliseconds - flacDur.inMilliseconds).abs() > 2500) {
            await standby.dispose();
            return;
          }
        }

        final wasPlaying = _player.playing;
        await standby.setSpeed(_speed);
        await standby.setPitch(_pitch);

        if (wasPlaying) {
          // 1. Seek standby slightly ahead and wait until buffered
          final targetPos = _player.position + Duration(milliseconds: (750 * _speed).round().clamp(450, 1200));
          if (flacDur != null && targetPos >= flacDur - const Duration(seconds: 2)) {
            await standby.dispose();
            return;
          }
          await standby.seek(targetPos);
          for (var w = 0; w < 80; w++) {
            if (gen != _loadGeneration || currentSong?.id != song.id || !_player.playing) {
              await standby.dispose();
              return;
            }
            if (standby.processingState == ProcessingState.ready) break;
            await Future<void>.delayed(const Duration(milliseconds: 20));
          }
          if (gen != _loadGeneration || currentSong?.id != song.id || !_player.playing) {
            await standby.dispose();
            return;
          }

          // 2. If main already passed targetPos while buffering, re-seek once now that stream is hot
          var lockTarget = targetPos;
          if (_player.position >= lockTarget - const Duration(milliseconds: 60)) {
            lockTarget = _player.position + Duration(milliseconds: (650 * _speed).round().clamp(400, 1000));
            if (flacDur != null && lockTarget >= flacDur - const Duration(seconds: 2)) {
              await standby.dispose();
              return;
            }
            await standby.seek(lockTarget);
            for (var w = 0; w < 60; w++) {
              if (gen != _loadGeneration || !_player.playing) {
                await standby.dispose();
                return;
              }
              if (standby.processingState == ProcessingState.ready) break;
              await Future<void>.delayed(const Duration(milliseconds: 20));
            }
          }

          // 3. Wait until main reaches lockTarget (accounting for ~50ms AudioTrack start) then start standby silently
          const startLead = Duration(milliseconds: 50);
          while (_player.position < lockTarget - startLead) {
            if (gen != _loadGeneration || currentSong?.id != song.id || !_player.playing) {
              await standby.dispose();
              return;
            }
            final remMs = (lockTarget - startLead - _player.position).inMilliseconds;
            await Future<void>.delayed(Duration(milliseconds: remMs > 24 ? 12 : 4));
          }
          unawaited(standby.play().catchError((_) {}));
          await Future<void>.delayed(const Duration(milliseconds: 90));

          // 4. Real-time phase lock while standby is still silent (volume = 0.0) so zero double-words ever occur
          for (var p = 0; p < 18; p++) {
            if (gen != _loadGeneration || currentSong?.id != song.id || !_player.playing) {
              await standby.dispose();
              return;
            }
            final driftMs = (standby.position - _player.position).inMilliseconds;
            if (driftMs.abs() <= 16) {
              await standby.setSpeed(_speed);
              break;
            }
            if (driftMs.abs() > 350) {
              // Large jump: quick re-seek directly onto main + 80ms
              await standby.seek(_player.position + const Duration(milliseconds: 80));
              await Future<void>.delayed(const Duration(milliseconds: 85));
              continue;
            }
            // Gently bend standby speed by up to ±6% to pull into exact phase lock
            final factor = (1.0 - (driftMs / 1000.0) * 0.45).clamp(0.94, 1.06);
            await standby.setSpeed((_speed * factor).clamp(0.5, 2.0));
            await Future<void>.delayed(const Duration(milliseconds: 45));
          }
          await standby.setSpeed(_speed);

          // 5. Silky 180ms equal-power crossfade while both players are phase-locked
          const steps = 12;
          for (var i = 1; i <= steps; i++) {
            if (gen != _loadGeneration) {
              await standby.dispose();
              return;
            }
            final t = i / steps;
            final outVol = math.cos(t * math.pi * 0.5).clamp(0.0, 1.0);
            final inVol = math.sin(t * math.pi * 0.5).clamp(0.0, 1.0);
            await _player.setVolume(outVol);
            await standby.setVolume(inVol);
            await Future<void>.delayed(const Duration(milliseconds: 15));
          }
        } else {
          await standby.seek(_player.position);
          await standby.setVolume(1.0);
        }

        if (gen != _loadGeneration || currentSong?.id != song.id) {
          await standby.dispose();
          return;
        }

        // Promote standby to active player seamlessly
        final outgoing = _player;
        _player = standby;
        if (_activeStandby == standby) _activeStandby = null;
        standby = null;
        _bindPlayer(_player);
        _currentCodec = _codecFromStream(mime: flac.mimeType) ?? 'FLAC';
        if (_upgradingGen == gen) _upgradingGen = -1;
        _reapplyAllAndroidFx();
        // Immediately push exact FLAC clock so synced lyrics re-anchor with zero drift
        _positionCtrl.add(_player.position);
        if (_player.duration != null) {
          _durationCtrl.add(_player.duration);
        }
        _broadcastState(_player.playbackEvent);
        _stateController.add(null);
        onStatusToast?.call(
          _currentCodec == 'HI-RES FLAC' ? 'Upgraded to Hi-Res FLAC' : 'Upgraded to Lossless FLAC',
        );
        unawaited(outgoing.stop().then((_) => outgoing.dispose()).catchError((_) {}));
      } catch (_) {
        if (_upgradingGen == gen) _upgradingGen = -1;
        if (standby != null) {
          if (_activeStandby == standby) _activeStandby = null;
          unawaited(standby.dispose().catchError((_) {}));
        }
        try {
          await _player.setVolume(1.0);
        } catch (_) {}
      }
    }());
  }

  void _scheduleNextTrackPreload() {
    _preloadNextTimer?.cancel();
    if (dataSaver || _index < 0 || _index + 1 >= _songs.length) return;
    final preloadGen = _loadGeneration;
    // Pre-warm the next 2 tracks (streams + full FLAC disk cache in Lossless mode) for instant 0ms skips
    final upcoming = <SongItem>[
      for (var offset = 1; offset <= 2; offset++)
        if (_index + offset < _songs.length && !_songs[_index + offset].isLocal)
          _songs[_index + offset],
    ];
    if (upcoming.isEmpty) return;

    _preloadNextTimer = Timer(const Duration(seconds: 2), () {
      if (preloadGen != _loadGeneration) return;
      if (_player.processingState != ProcessingState.ready || !_player.playing) return;
      unawaited(() async {
        for (var i = 0; i < upcoming.length; i++) {
          if (preloadGen != _loadGeneration) return;
          final target = upcoming[i];
          if (InnerTubeService.preferredQuality == 'Lossless' && losslessUpgrader != null) {
            try {
              final existing = await MediaCacheService.instance.existingCachedAudio(target.id);
              if (preloadGen != _loadGeneration) return;
              if (existing == null || !existing.toLowerCase().endsWith('.flac')) {
                final flac = _warmFlacFor(target.id) ?? await losslessUpgrader!(target);
                if (flac != null && flac.url.isNotEmpty) {
                  _rememberWarmFlac(target.id, flac);
                  MediaCacheService.instance.cacheStreamInBackground(target.id, flac);
                }
              }
            } catch (_) {}
          } else if (streamResolver != null) {
            try {
              final existing = await MediaCacheService.instance.existingCachedAudio(target.id);
              if (preloadGen != _loadGeneration) return;
              if (existing == null && _warmStreamFor(target.id) == null) {
                final resolved = await streamResolver!(target, forceRefresh: false);
                if (resolved != null && !resolved.isLocalFile && resolved.url.isNotEmpty) {
                  _rememberWarmStream(target.id, resolved);
                  MediaCacheService.instance.cacheStreamInBackground(target.id, resolved);
                }
              }
            } catch (_) {}
          }
          // Small stagger before pre-warming track +2 so track +1 gets full bandwidth first
          if (i + 1 < upcoming.length) {
            await Future<void>.delayed(const Duration(seconds: 3));
          }
        }
      }());
    });
  }

  bool _outroFadeTriggered = false;
  bool _inOutroFade = false;

  void _checkAutoFadeOut(Duration pos) {
    final fadeSecs = _effectiveFadeSecs;
    if (fadeSecs <= 0) {
      if (_inOutroFade) {
        _inOutroFade = false;
        unawaited(_player.setVolume(1.0).catchError((_) {}));
      }
      return;
    }
    if (!_player.playing || _repeat == RepeatKind.one) return;
    final hasNext = _index >= 0 &&
        (_index + 1 < _songs.length ||
            _repeat == RepeatKind.all ||
            (_shuffle && _songs.length > 1));
    if (!hasNext) return;
    final dur = _player.duration;
    if (dur == null || dur.inSeconds < fadeSecs + 4) return;
    final remMs = dur.inMilliseconds - pos.inMilliseconds;
    final fadeMs = fadeSecs * 1000;
    if (remMs > fadeMs) {
      _outroFadeTriggered = false;
      if (_inOutroFade) {
        _inOutroFade = false;
        unawaited(_player.setVolume(1.0).catchError((_) {}));
      }
      return;
    }
    if (remMs > 300) {
      _inOutroFade = true;
      final progress = (1.0 - (remMs / fadeMs)).clamp(0.0, 1.0);
      // Equal-power cosine curve for silky musical fade-out
      final vol = math.cos(progress * math.pi * 0.5).clamp(0.02, 1.0);
      unawaited(_player.setVolume(vol).catchError((_) {}));
    } else if (!_outroFadeTriggered) {
      _outroFadeTriggered = true;
      _inOutroFade = false;
      unawaited(skipToNext());
    }
  }

  void _runFadeIn({int? fadeSecs, double targetVolume = 1.0}) {
    _fadeTimer?.cancel();
    _outroFadeTriggered = false;
    _inOutroFade = false;
    final secs = (fadeSecs ?? _effectiveFadeSecs).clamp(1, 12);
    final fadeMs = (secs * 1000).clamp(400, 12000);
    const stepMs = 40;
    final steps = (fadeMs / stepMs).round().clamp(10, 300);
    var step = 0;
    _fadeTimer = Timer.periodic(const Duration(milliseconds: stepMs), (t) {
      step++;
      final p = (step / steps).clamp(0.0, 1.0);
      // Equal-power sine curve (0.0 -> targetVolume) for silky musical fade-in
      final vol = (targetVolume * math.sin(p * math.pi * 0.5)).clamp(0.0, targetVolume);
      unawaited(_player.setVolume(vol).catchError((_) {}));
      if (step >= steps) t.cancel();
    });
  }

  Future<void> _handleTrackCompleted() async {
    if (_outroFadeTriggered) return;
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
      // pan = cos(phase) * depth -> matches orbit orb X position 1:1 (-1 = Left ear, +1 = Right ear)
      final pan = (math.cos(_eightDPhase) * _eightDDepth).clamp(-1.0, 1.0);
      // Gentle front/back cue when orbit passes behind the listener's head (sin(phase) > 0)
      final backCue = math.sin(_eightDPhase) > 0
          ? -0.75 * math.sin(_eightDPhase) * _eightDDepth
          : 0.0;
      // Constant-power makeup gain (+3.5 dB on active ear, -9.5 dB on opposite ear) so perceived loudness stays 100% loud!
      final makeupBoost = 3.5 * pan.abs();
      final leftDb = (pan > 0 ? -9.5 * pan : makeupBoost) + backCue;
      final rightDb = (pan < 0 ? -9.5 * (-pan) : makeupBoost) + backCue;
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

  int _lastRateLimitToastMs = 0;

  void _notifyRateLimitIfNeeded() {
    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - _lastRateLimitToastMs < 45000) return;
    _lastRateLimitToastMs = now;
    onStatusToast?.call(
      'Streaming limit reached. Toggle Airplane Mode on and off, or switch between Wi-Fi and mobile data, to refresh your connection.',
    );
  }

  /// Hydrates the last-played track/queue from Cadenza Connect on cold startup (without auto-playing)
  /// so both Mobile and Desktop start on the same synced last-played song.
  void hydrateLastPlayed(SongItem song, List<SongItem> queue, int index, int positionMs) {
    if (_player.playing || _player.processingState != ProcessingState.idle) return;
    if (currentSong?.id == song.id) return;
    final list = queue.isNotEmpty ? List<SongItem>.from(queue) : <SongItem>[song];
    final safeIdx = index.clamp(0, list.length - 1);
    _songs = list;
    _index = safeIdx;
    _pendingRestorePos = Duration(milliseconds: positionMs.clamp(0, 99999999));
    _pendingRestoreSongId = list[safeIdx].id;
    mediaItem.add(_toMediaItem(list[safeIdx]));
    _stateController.add(null);
    unawaited(_persistSessionNow());
    unawaited(_prewarmCachedRestoredTrack(list[safeIdx], _pendingRestorePos));
  }

  /// Pre-loads the restored song from local disk cache (paused) so pressing Play after app restart is instant.
  Future<void> _prewarmCachedRestoredTrack(SongItem song, Duration? seekPos) async {
    try {
      if (_player.playing || _player.processingState != ProcessingState.idle) return;
      final cachedPath = (song.localPath != null && song.localPath!.isNotEmpty && File(song.localPath!).existsSync())
          ? song.localPath!
          : await MediaCacheService.instance.existingCachedAudio(song.id);
      if (cachedPath == null || cachedPath.isEmpty) return;
      if (_player.playing || currentSong?.id != song.id) return;
      await _player.setFilePath(cachedPath);
      if (seekPos != null && seekPos > Duration.zero) {
        await _player.seek(seekPos);
      }
      _pendingRestorePos = null;
      _pendingRestoreSongId = null;
    } catch (_) {}
  }

  /// Keeps Android's media notification & floating island / Magic Capsule alive while acting as a remote device.
  void syncRemoteNotification({
    required SongItem song,
    required bool playing,
    required int positionMs,
    required String deviceName,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    final songChanged = _lastRemoteNotifSongId != song.id;
    final playChanged = _lastRemoteNotifPlaying != playing;
    if (!songChanged && !playChanged && (now - _lastRemoteNotifMs) < 1200) return;
    _lastRemoteNotifSongId = song.id;
    _lastRemoteNotifPlaying = playing;
    _lastRemoteNotifMs = now;
    if (songChanged) {
      mediaItem.add(MediaItem(
        id: song.id,
        title: song.title,
        artist: song.artist,
        album: 'Playing on $deviceName',
        duration: song.durationSecs != null ? Duration(seconds: song.durationSecs!) : null,
        artUri: song.thumbnail.isNotEmpty ? Uri.tryParse(song.thumbnail) : null,
      ));
    }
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
        processingState: AudioProcessingState.ready,
        playing: playing,
        updatePosition: Duration(milliseconds: positionMs.clamp(0, 99999999)),
        bufferedPosition: Duration(milliseconds: positionMs.clamp(0, 99999999)),
        speed: playing ? 1.0 : 0.0,
        queueIndex: _index >= 0 ? _index : 0,
      ),
    );
  }

  Future<void> playLocal() async {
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

  Future<void> pauseLocal() async {
    await _player.pause();
    unawaited(_persistSessionNow());
  }

  Future<void> seekLocal(Duration position) async {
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

  Future<void> skipToNextLocal() async {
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

  Future<void> skipToPreviousLocal() async {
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

  @override
  Future<void> play() async {
    if (isRemoteActive?.call() == true && onRemoteMediaAction != null) {
      await onRemoteMediaAction!('play');
      return;
    }
    await playLocal();
  }

  @override
  Future<void> pause() async {
    if (isRemoteActive?.call() == true && onRemoteMediaAction != null) {
      await onRemoteMediaAction!('pause');
      return;
    }
    await pauseLocal();
  }

  @override
  Future<void> seek(Duration position) async {
    if (isRemoteActive?.call() == true && onRemoteMediaAction != null) {
      await onRemoteMediaAction!('seek', positionMs: position.inMilliseconds);
      return;
    }
    await seekLocal(position);
  }

  @override
  Future<void> stop() async {
    _loadGeneration++;
    _fadeTimer?.cancel();
    _preloadNextTimer?.cancel();
    _disposeActiveStandby();
    _sleepTimer?.cancel();
    _sleepFadeTimer?.cancel();
    _eightDTimer?.cancel();
    _persistTimer?.cancel();
    await _persistSessionNow();
    await _player.stop();
    await super.stop();
  }

  @override
  Future<void> skipToNext() async {
    if (isRemoteActive?.call() == true && onRemoteMediaAction != null) {
      await onRemoteMediaAction!('next');
      return;
    }
    await skipToNextLocal();
  }

  @override
  Future<void> skipToPrevious() async {
    if (isRemoteActive?.call() == true && onRemoteMediaAction != null) {
      await onRemoteMediaAction!('prev');
      return;
    }
    await skipToPreviousLocal();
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
    if (isRemoteActive?.call() == true) return;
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
