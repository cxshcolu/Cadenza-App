import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:just_audio/just_audio.dart';
import '../models/song.dart';
import '../services/audio_handler.dart';
import '../services/connect_service.dart';

/// Global reference initialized in main() via AudioService.init
late CadenzaAudioHandler cadenzaAudioHandler;

class CadenzaPlayerState {
  final SongItem? current;
  final List<SongItem> queue;
  final int index;
  final bool playing;
  final bool buffering;
  final Duration position;
  final Duration duration;
  final bool shuffle;
  final RepeatKind repeat;
  final double speed;
  final Set<String> likedIds;
  final DateTime? sleepUntil;
  final bool sleepAfterTrack;
  final String? codec;

  const CadenzaPlayerState({
    this.current,
    this.queue = const [],
    this.index = -1,
    this.playing = false,
    this.buffering = false,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.shuffle = false,
    this.repeat = RepeatKind.off,
    this.speed = 1.0,
    this.likedIds = const {},
    this.sleepUntil,
    this.sleepAfterTrack = false,
    this.codec,
  });

  double get progress {
    final total = duration.inMilliseconds;
    if (total <= 0) return 0.0;
    return (position.inMilliseconds / total).clamp(0.0, 1.0);
  }

  bool get isCurrentLiked =>
      current != null && likedIds.contains(current!.id);

  CadenzaPlayerState copyWith({
    SongItem? current,
    bool clearCurrent = false,
    List<SongItem>? queue,
    int? index,
    bool? playing,
    bool? buffering,
    Duration? position,
    Duration? duration,
    bool? shuffle,
    RepeatKind? repeat,
    double? speed,
    Set<String>? likedIds,
    DateTime? sleepUntil,
    bool clearSleep = false,
    bool? sleepAfterTrack,
    String? codec,
    bool clearCodec = false,
  }) =>
      CadenzaPlayerState(
        current: clearCurrent ? null : (current ?? this.current),
        queue: queue ?? this.queue,
        index: index ?? this.index,
        playing: playing ?? this.playing,
        buffering: buffering ?? this.buffering,
        position: position ?? this.position,
        duration: duration ?? this.duration,
        shuffle: shuffle ?? this.shuffle,
        repeat: repeat ?? this.repeat,
        speed: speed ?? this.speed,
        likedIds: likedIds ?? this.likedIds,
        sleepUntil: clearSleep ? null : (sleepUntil ?? this.sleepUntil),
        sleepAfterTrack: sleepAfterTrack ?? this.sleepAfterTrack,
        codec: clearCodec ? null : (codec ?? this.codec),
      );
}

class PlayerController extends Notifier<CadenzaPlayerState> {
  final List<StreamSubscription<dynamic>> _subs = [];

  final CadenzaPlayerState initialState;

  bool _isRemoteSafe() {
    try {
      return ref.read(connectProvider).isPlayingRemotely;
    } catch (_) {
      return false;
    }
  }

  @override
  CadenzaPlayerState build() {
    final h = cadenzaAudioHandler;
    _subs.add(h.playingStream.listen((p) {
      if (_isRemoteSafe()) return;
      state = state.copyWith(playing: p);
    }));
    _subs.add(h.processingStateStream.listen((st) {
      if (_isRemoteSafe()) return;
      final buf = st == ProcessingState.loading || st == ProcessingState.buffering;
      state = state.copyWith(buffering: buf);
    }));
    _subs.add(h.positionStream.listen((pos) {
      if (_isRemoteSafe()) return;
      final eff = (pos == Duration.zero && h.effectivePosition > Duration.zero)
          ? h.effectivePosition
          : pos;
      state = state.copyWith(position: eff);
    }));
    _subs.add(h.durationStream.listen((dur) {
      if (_isRemoteSafe()) return;
      if (dur != null) {
        state = state.copyWith(duration: dur);
      }
    }));
    _subs.add(h.onMetaChanged.listen((_) {
      if (_isRemoteSafe()) return;
      final dur = h.player.duration ??
          (h.currentSong?.durationSecs != null
              ? Duration(seconds: h.currentSong!.durationSecs!)
              : state.duration);
      state = state.copyWith(
        current: h.currentSong,
        clearCurrent: h.currentSong == null,
        queue: h.songs,
        index: h.currentIndex,
        position: h.effectivePosition,
        duration: dur,
        shuffle: h.shuffle,
        repeat: h.repeat,
        speed: h.speed,
        sleepUntil: h.sleepUntil,
        clearSleep: h.sleepUntil == null,
        sleepAfterTrack: h.sleepAfterTrack,
        codec: h.currentCodec,
        clearCodec: h.currentCodec == null,
      );
    }));
    ref.onDispose(() {
      for (final s in _subs) {
        s.cancel();
      }
    });
    return CadenzaPlayerState(
      current: h.currentSong,
      queue: h.songs,
      index: h.currentIndex,
      playing: h.player.playing,
      position: h.effectivePosition,
      duration: h.player.duration ??
          (h.currentSong?.durationSecs != null
              ? Duration(seconds: h.currentSong!.durationSecs!)
              : Duration.zero),
      shuffle: h.shuffle,
      repeat: h.repeat,
      speed: h.speed,
      sleepUntil: h.sleepUntil,
      sleepAfterTrack: h.sleepAfterTrack,
      codec: h.currentCodec,
    );
  }

  PlayerController() : initialState = const CadenzaPlayerState();

  /// Mirrors the active remote device's song, smooth dead-reckoned timestamp, and queue into the UI player.
  void syncFromRemote(LiveSessionState remote, {int? serverNowMs, int? overridePositionMs}) {
    final s = remote.song;
    if (s == null) return;
    final sameSong = state.current != null && state.current!.id == s.id;
    final keepSong = sameSong ? state.current! : s;
    final dur = keepSong.durationSecs != null && keepSong.durationSecs! > 0
        ? Duration(seconds: keepSong.durationSecs!)
        : (sameSong ? state.duration : const Duration(minutes: 3));
    final rawMs = overridePositionMs ??
        (serverNowMs != null ? remote.livePositionMsAt(serverNowMs) : remote.livePositionMs);
    final pos = Duration(milliseconds: rawMs.clamp(0, dur.inMilliseconds > 0 ? dur.inMilliseconds : 99999999));
    final sameQueue = sameSong &&
        state.queue.length == (remote.queue.isNotEmpty ? remote.queue.length : 1) &&
        state.index == remote.queueIndex.clamp(0, (remote.queue.isNotEmpty ? remote.queue.length : 1) - 1);
    state = state.copyWith(
      current: keepSong,
      queue: sameQueue ? state.queue : (remote.queue.isNotEmpty ? remote.queue : [keepSong]),
      index: remote.queueIndex.clamp(0, (remote.queue.isNotEmpty ? remote.queue.length : 1) - 1),
      playing: remote.isPlaying,
      buffering: false,
      position: pos,
      duration: dur,
    );
  }

  Future<void> playList(List<SongItem> songs, int startIndex) async {
    try {
      final connect = ref.read(connectProvider);
      debugPrint('[cadenza-play] playList count=${songs.length} idx=$startIndex remote=${connect.isPlayingRemotely} remotePlaying=${connect.remoteSession?.isPlaying}');
      if (connect.isPlayingRemotely && (connect.remoteSession?.isPlaying == true)) {
        await ref.read(connectProvider.notifier).sendRemotePlayList(songs, startIndex);
        return;
      }
      if (connect.remoteSession != null) {
        ref.read(connectProvider.notifier).claimLocalPlayback();
      }
    } catch (e) {
      debugPrint('[cadenza-play] connect check err: $e');
    }
    await cadenzaAudioHandler.playSongs(songs, startIndex);
  }

  Future<void> jumpTo(int index) async {
    if (_isRemoteSafe()) {
      await ref.read(connectProvider.notifier).sendRemoteCommand('jump', queueIndex: index);
      return;
    }
    await cadenzaAudioHandler.jumpToIndex(index);
  }

  Future<void> togglePlay() async {
    if (_isRemoteSafe()) {
      final isPlaying = ref.read(connectProvider).remoteSession?.isPlaying ?? state.playing;
      await ref.read(connectProvider.notifier).sendRemoteCommand(isPlaying ? 'pause' : 'play');
      return;
    }
    if (state.playing) {
      await cadenzaAudioHandler.pause();
    } else {
      await cadenzaAudioHandler.play();
    }
  }

  Future<void> next() async {
    if (_isRemoteSafe()) {
      await ref.read(connectProvider.notifier).sendRemoteCommand('next');
      return;
    }
    await cadenzaAudioHandler.skipToNext();
  }

  Future<void> previous() async {
    if (_isRemoteSafe()) {
      await ref.read(connectProvider.notifier).sendRemoteCommand('prev');
      return;
    }
    await cadenzaAudioHandler.skipToPrevious();
  }

  Future<void> seek(Duration pos) async {
    if (_isRemoteSafe()) {
      await ref.read(connectProvider.notifier).sendRemoteCommand('seek', positionMs: pos.inMilliseconds);
      return;
    }
    await cadenzaAudioHandler.seek(pos);
  }
  void toggleShuffle() {
    if (_isRemoteSafe()) {
      unawaited(ref.read(connectProvider.notifier).sendRemoteCommand('toggle_shuffle'));
      return;
    }
    cadenzaAudioHandler.toggleShuffle();
  }

  void cycleRepeat() {
    if (_isRemoteSafe()) {
      unawaited(ref.read(connectProvider.notifier).sendRemoteCommand('cycle_repeat'));
      return;
    }
    cadenzaAudioHandler.cycleRepeat();
  }

  Future<void> setSpeed(double s) => cadenzaAudioHandler.setPlaybackSpeed(s);
  void removeFromQueue(int idx) => cadenzaAudioHandler.removeAt(idx);

  void playNext(SongItem song) {
    if (_isRemoteSafe()) {
      unawaited(ref.read(connectProvider.notifier).sendRemoteCommand('play_next', song: song));
      return;
    }
    cadenzaAudioHandler.playNext(song);
  }

  void addToQueue(SongItem song) {
    if (_isRemoteSafe()) {
      unawaited(ref.read(connectProvider.notifier).sendRemoteCommand('add_to_queue', song: song));
      return;
    }
    cadenzaAudioHandler.addToQueue(song);
  }
  void reorderQueue(int oldIdx, int newIdx) => cadenzaAudioHandler.reorderQueue(oldIdx, newIdx);
  void setSleepTimer(Duration? d, {bool afterTrack = false}) =>
      cadenzaAudioHandler.setSleepTimer(d, afterTrack: afterTrack);

  void toggleLike([String? songId]) {
    final id = songId ?? state.current?.id;
    if (id == null) return;
    final next = Set<String>.from(state.likedIds);
    if (!next.remove(id)) next.add(id);
    state = state.copyWith(likedIds: next);
  }
}

final playerProvider =
    NotifierProvider<PlayerController, CadenzaPlayerState>(
  PlayerController.new,
);
