import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:just_audio/just_audio.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import '../providers/account_provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import 'account_service.dart';
import 'cloud_sync_service.dart';
import 'widget_sync_service.dart';

class OnlineDevice {
  final String deviceId;
  final String deviceName;
  final String platform; // 'desktop' | 'android' | 'ios'
  final int lastSeenAt;
  final bool isMe;

  const OnlineDevice({
    required this.deviceId,
    required this.deviceName,
    required this.platform,
    required this.lastSeenAt,
    this.isMe = false,
  });
}

class LiveSessionState {
  final String activeDeviceId;
  final String activeDeviceName;
  final String activePlatform;
  final SongItem? song;
  final List<SongItem> queue;
  final int queueIndex;
  final int positionMs;
  final bool isPlaying;
  final double volume;
  final int updatedAt;
  final int commandSeq;
  final Map<String, dynamic>? pendingCommand;

  const LiveSessionState({
    required this.activeDeviceId,
    required this.activeDeviceName,
    required this.activePlatform,
    this.song,
    this.queue = const [],
    this.queueIndex = 0,
    this.positionMs = 0,
    this.isPlaying = false,
    this.volume = 1.0,
    this.updatedAt = 0,
    this.commandSeq = 0,
    this.pendingCommand,
  });

  int livePositionMsAt(int serverNowMs) {
    if (!isPlaying) return positionMs;
    final elapsed = serverNowMs - updatedAt;
    if (elapsed < 0 || elapsed > 25000) return positionMs;
    return positionMs + elapsed;
  }

  int get livePositionMs => livePositionMsAt(DateTime.now().millisecondsSinceEpoch);
}

class ConnectState {
  final String myDeviceId;
  final String myDeviceName;
  final List<OnlineDevice> devices;
  final LiveSessionState? remoteSession;
  final int remoteReceivedAtMs;
  final bool tableAvailable;

  const ConnectState({
    this.myDeviceId = '',
    this.myDeviceName = 'This Phone',
    this.devices = const [],
    this.remoteSession,
    this.remoteReceivedAtMs = 0,
    this.tableAvailable = true,
  });

  bool get isPlayingRemotely {
    final s = remoteSession;
    if (s == null || s.activeDeviceId.isEmpty || s.activeDeviceId == myDeviceId) return false;
    if (s.song == null || remoteReceivedAtMs <= 0) return false;
    final localAge = DateTime.now().millisecondsSinceEpoch - remoteReceivedAtMs;
    return localAge >= 0 && localAge < 15000;
  }

  String get activeDeviceId =>
      isPlayingRemotely ? remoteSession!.activeDeviceId : myDeviceId;

  ConnectState copyWith({
    String? myDeviceId,
    String? myDeviceName,
    List<OnlineDevice>? devices,
    LiveSessionState? remoteSession,
    int? remoteReceivedAtMs,
    bool clearRemote = false,
    bool? tableAvailable,
  }) =>
      ConnectState(
        myDeviceId: myDeviceId ?? this.myDeviceId,
        myDeviceName: myDeviceName ?? this.myDeviceName,
        devices: devices ?? this.devices,
        remoteSession: clearRemote ? null : (remoteSession ?? this.remoteSession),
        remoteReceivedAtMs: clearRemote
            ? 0
            : (remoteReceivedAtMs ??
                (remoteSession != null ? DateTime.now().millisecondsSinceEpoch : this.remoteReceivedAtMs)),
        tableAvailable: tableAvailable ?? this.tableAvailable,
      );
}

class ConnectController extends Notifier<ConnectState> {
  final http.Client _http = http.Client();
  Timer? _pollTimer;
  Timer? _heartbeatTimer;
  Timer? _remoteTickTimer;
  Timer? _wsHeartbeatTimer;
  WebSocket? _ws;
  String? _wsTopic;
  bool _wsConnecting = false;
  int _clockOffsetMs = 0; // serverNow - localNow
  int _cmdCounter = 0;
  final Set<String> _handledCmdIds = <String>{};
  int _transferLockUntilMs = 0;
  int _optimisticUntilMs = 0;
  int _localClaimUntilMs = 0;
  int _lastAppliedUpdatedAt = 0;
  int _lastWsStateLocalMs = 0;
  String _anchorSongId = '';
  bool _anchorPlaying = false;
  double _anchorPosMs = 0.0;
  int _anchorLocalMs = 0;
  Timer? _localPushDebounce;
  bool _busy = false;
  bool _inForeground = true;
  bool _hydratedLastPlayed = false;

  int get serverNowMs => DateTime.now().millisecondsSinceEpoch + _clockOffsetMs;
  int _nextSeq() => serverNowMs;
  String _newCmdId() => '${state.myDeviceId}_${++_cmdCounter}_$serverNowMs';

  bool _claimCmd(Map<String, dynamic> cmd, int fallbackSeq) {
    final id = (cmd['cmd_id'] ?? '${fallbackSeq}_${cmd['action'] ?? ''}').toString();
    if (id.isEmpty || _handledCmdIds.contains(id)) return false;
    if (_handledCmdIds.length > 80) _handledCmdIds.clear();
    _handledCmdIds.add(id);
    return true;
  }

  /// Smooth dead-reckoned remote playback position in milliseconds (monotonic, jitter-free).
  int _smoothRemotePositionMs() {
    if (_anchorLocalMs == 0) return 0;
    if (!_anchorPlaying) return _anchorPosMs.round();
    final elapsed = (DateTime.now().millisecondsSinceEpoch - _anchorLocalMs).clamp(0, 30000);
    return (_anchorPosMs + elapsed).round();
  }

  /// Absorbs an incoming remote session snapshot with PLL drift smoothing so lyrics never stutter or jump backwards.
  void _absorbRemoteClock(LiveSessionState session, {bool forceSnap = false, bool fromWs = false}) {
    final nowLocal = DateTime.now().millisecondsSinceEpoch;
    final nowServer = serverNowMs;
    final songId = session.song?.id ?? '';
    // Realtime WS arrives in ~70ms — use positionMs directly so PC/Phone clock skew never causes drift!
    final incomingMs = fromWs
        ? session.positionMs + (session.isPlaying ? 70 : 0)
        : session.livePositionMsAt(nowServer);
    final songChanged = songId != _anchorSongId;
    final playChanged = session.isPlaying != _anchorPlaying;

    if (forceSnap || _anchorLocalMs == 0 || songChanged || playChanged) {
      _anchorSongId = songId;
      _anchorPlaying = session.isPlaying;
      _anchorPosMs = incomingMs.toDouble();
      _anchorLocalMs = nowLocal;
      return;
    }

    final currentMs = _smoothRemotePositionMs();
    final drift = incomingMs - currentMs;
    if (drift.abs() > 1400) {
      // Real seek on remote device — snap immediately
      _anchorPosMs = incomingMs.toDouble();
      _anchorLocalMs = nowLocal;
    } else if (drift > 180) {
      // Forward catch-up: gentle 25% PLL convergence so lyrics stay smoothly locked
      _anchorPosMs = currentMs + drift * 0.25;
      _anchorLocalMs = nowLocal;
    } else if (drift < -900) {
      // Only step backwards on a genuine rewind; ignore small network jitter so lyrics never stutter backwards
      _anchorPosMs = currentMs + drift * 0.35;
      _anchorLocalMs = nowLocal;
    }
  }

  @override
  ConnectState build() {
    ref.listen<AccountState>(accountProvider, (prev, next) {
      final prevId = prev?.isSignedIn == true ? prev!.activeCadenzaId : '';
      final nextId = next.isSignedIn ? next.activeCadenzaId : '';
      if (prevId != nextId) {
        _disconnectConnect();
        if (nextId.startsWith('CD-')) {
          unawaited(_calibrateClock());
          unawaited(_ensureRealtimeWs());
          unawaited(_heartbeat());
          unawaited(_pollTick());
        }
      }
    });
    ref.listen<CadenzaPlayerState>(playerProvider, (prev, next) {
      if (state.isPlayingRemotely || state.myDeviceId.isEmpty) return;
      if (serverNowMs < _transferLockUntilMs) return;
      if (next.current == null) return;
      final trackChanged = prev?.current?.id != next.current?.id;
      final playChanged = prev?.playing != next.playing;
      final jumped = prev != null &&
          !trackChanged &&
          (next.position.inMilliseconds - prev.position.inMilliseconds).abs() > 2500;
      if (trackChanged || playChanged || jumped) {
        _scheduleLocalPush();
      }
    });
    ref.onDispose(() {
      _pollTimer?.cancel();
      _heartbeatTimer?.cancel();
      _remoteTickTimer?.cancel();
      _wsHeartbeatTimer?.cancel();
      _localPushDebounce?.cancel();
      _ws?.close();
      _http.close();
    });
    _init();
    cadenzaAudioHandler.isRemoteActive = () => state.isPlayingRemotely;
    cadenzaAudioHandler.onRemoteMediaAction = (action, {positionMs}) =>
        sendRemoteCommand(action, positionMs: positionMs);
    return const ConnectState();
  }

  void _scheduleLocalPush() {
    _localPushDebounce?.cancel();
    _localPushDebounce = Timer(const Duration(milliseconds: 180), () {
      if (state.isPlayingRemotely || serverNowMs < _transferLockUntilMs) return;
      final c = _creds();
      if (c == null) return;
      final (cid, url, key) = c;
      final player = ref.read(playerProvider);
      if (player.current == null) return;
      unawaited(_publishLocalSession(cid, url, key, ref.read(cloudSyncProvider), player));
    });
  }

  /// Clears remote steering immediately so local playback on this phone takes over cleanly.
  void claimLocalPlayback() {
    _transferLockUntilMs = 0;
    _localClaimUntilMs = serverNowMs + 8000;
    _optimisticUntilMs = serverNowMs + 2500;
    if (cadenzaAudioHandler.player.volume < 0.05) {
      unawaited(cadenzaAudioHandler.player.setVolume(1.0));
    }
    if (state.remoteSession != null) {
      state = state.copyWith(clearRemote: true);
    }
    _scheduleLocalPush();
  }

  String get _platform => Platform.isIOS ? 'ios' : 'android';

  Future<void> _init() async {
    final p = await SharedPreferences.getInstance();
    var did = p.getString('cadenza_device_id') ?? '';
    if (did.isEmpty) {
      final r = math.Random.secure();
      final hex = List.generate(12, (_) => r.nextInt(16).toRadixString(16)).join();
      did = 'mob_$hex';
      await p.setString('cadenza_device_id', did);
    }
    final name = Platform.isIOS ? 'iPhone' : 'Android Phone';
    state = state.copyWith(myDeviceId: did, myDeviceName: name);
    _startLoops();
  }

  void setForeground(bool fg) {
    _inForeground = fg;
    if (fg) {
      unawaited(_calibrateClock());
      unawaited(_ensureRealtimeWs());
      unawaited(_heartbeat());
      unawaited(_pollTick());
    }
  }

  void _startLoops() {
    _heartbeatTimer?.cancel();
    _pollTimer?.cancel();
    unawaited(_calibrateClock());
    unawaited(_ensureRealtimeWs());
    unawaited(_heartbeat());
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 9), (_) {
      if (_inForeground || cadenzaAudioHandler.player.playing || state.isPlayingRemotely) {
        unawaited(_ensureRealtimeWs());
        unawaited(_heartbeat());
      }
    });
    // Fallback REST sync every 4.5s (also stays active in background while playing or remote-controlling)
    _pollTimer = Timer.periodic(const Duration(milliseconds: 4500), (_) {
      if (_inForeground || cadenzaAudioHandler.player.playing || state.isPlayingRemotely) {
        unawaited(_pollTick());
      }
    });
    _remoteTickTimer?.cancel();
    _remoteTickTimer = Timer.periodic(const Duration(milliseconds: 250), (_) {
      final remote = state.remoteSession;
      if (state.isPlayingRemotely && remote != null && remote.song != null) {
        final smoothMs = _smoothRemotePositionMs();
        if (_inForeground) {
          ref.read(playerProvider.notifier).syncFromRemote(
                remote,
                overridePositionMs: smoothMs,
              );
        }
        cadenzaAudioHandler.syncRemoteNotification(
          song: remote.song!,
          playing: remote.isPlaying,
          positionMs: smoothMs,
          deviceName: remote.activeDeviceName,
        );
      }
    });
  }

  /// Measures exact offset between local device clock and Supabase PostgreSQL server clock.
  Future<void> _calibrateClock() async {
    final c = _creds();
    if (c == null) return;
    final (_, url, key) = c;
    try {
      final t0 = DateTime.now().millisecondsSinceEpoch;
      final resp = await _http
          .post(
            Uri.parse('$url/rest/v1/rpc/get_server_time_ms'),
            headers: _headers(key, json: true),
            body: '{}',
          )
          .timeout(const Duration(seconds: 6));
      final t1 = DateTime.now().millisecondsSinceEpoch;
      if (resp.statusCode == 200) {
        final serverMs = (jsonDecode(resp.body) as num?)?.toInt();
        if (serverMs != null && serverMs > 1000000000000) {
          final mid = (t0 + t1) ~/ 2;
          _clockOffsetMs = serverMs - mid;
        }
      }
    } catch (_) {}
  }

  /// Tears down Realtime WebSocket and clears any remote Connect session (e.g. on sign-out or account switch).
  void _disconnectConnect() {
    _wsHeartbeatTimer?.cancel();
    _wsHeartbeatTimer = null;
    _localPushDebounce?.cancel();
    _localPushDebounce = null;
    final sock = _ws;
    _ws = null;
    _wsTopic = null;
    if (sock != null) {
      unawaited(sock.close());
    }
    _anchorSongId = '';
    _anchorPlaying = false;
    _anchorPosMs = 0.0;
    _anchorLocalMs = 0;
    _lastAppliedUpdatedAt = 0;
    _lastWsStateLocalMs = 0;
    _transferLockUntilMs = 0;
    _optimisticUntilMs = 0;
    _localClaimUntilMs = 0;
    _hydratedLastPlayed = false;
    if (state.remoteSession != null || state.devices.isNotEmpty) {
      state = state.copyWith(clearRemote: true, devices: const []);
    }
  }

  /// Connects to Supabase Realtime WebSocket channel `cadenza-connect:<userid>` for sub-150ms instant sync.
  Future<void> _ensureRealtimeWs() async {
    if (_wsConnecting) return;
    final c = _creds();
    if (c == null) {
      _disconnectConnect();
      return;
    }
    if (!_inForeground && !cadenzaAudioHandler.player.playing && !state.isPlayingRemotely) return;
    final (cid, url, key) = c;
    final topic = 'realtime:cadenza-connect:$cid';
    if (_ws != null && _ws!.readyState == WebSocket.open && _wsTopic == topic) return;
    _wsConnecting = true;
    try {
      await _ws?.close();
      _ws = null;
      final wsBase = url.replaceFirst(RegExp(r'^https://'), 'wss://').replaceFirst(RegExp(r'^http://'), 'ws://');
      final wsUri = '$wsBase/realtime/v1/websocket?apikey=${Uri.encodeQueryComponent(key)}&vsn=1.0.0';
      final socket = await WebSocket.connect(wsUri).timeout(const Duration(seconds: 8));
      _ws = socket;
      _wsTopic = topic;

      socket.add(jsonEncode({
        'topic': topic,
        'event': 'phx_join',
        'payload': {
          'config': {
            'broadcast': {'self': false, 'ack': false},
          },
        },
        'ref': 'join_${DateTime.now().millisecondsSinceEpoch}',
      }));

      _wsHeartbeatTimer?.cancel();
      _wsHeartbeatTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (_ws != null && _ws!.readyState == WebSocket.open) {
          try {
            _ws!.add(jsonEncode({'topic': 'phoenix', 'event': 'heartbeat', 'payload': {}, 'ref': 'hb'}));
          } catch (_) {}
        }
      });

      socket.listen(
        (raw) => _handleWsFrame(raw),
        onDone: () {
          if (_ws == socket) _ws = null;
        },
        onError: (_) {
          if (_ws == socket) _ws = null;
        },
        cancelOnError: true,
      );
    } catch (_) {
      _ws = null;
    } finally {
      _wsConnecting = false;
    }
  }

  void _broadcastWs(Map<String, dynamic> data) {
    final socket = _ws;
    final topic = _wsTopic;
    if (socket == null || topic == null || socket.readyState != WebSocket.open) return;
    try {
      socket.add(jsonEncode({
        'topic': topic,
        'event': 'broadcast',
        'payload': {
          'type': 'broadcast',
          'event': 'connect',
          'payload': data,
        },
        'ref': 'b_${DateTime.now().millisecondsSinceEpoch}',
      }));
    } catch (_) {}
  }

  void _handleWsFrame(dynamic raw) {
    if (_creds() == null) {
      _disconnectConnect();
      return;
    }
    try {
      final msg = jsonDecode(raw.toString());
      if (msg is! Map<String, dynamic>) return;
      if (msg['event'] != 'broadcast') return;
      final outer = msg['payload'];
      if (outer is! Map<String, dynamic>) return;
      final data = outer['payload'];
      if (data is! Map<String, dynamic>) return;
      final kind = (data['kind'] ?? '').toString();
      final cloud = ref.read(cloudSyncProvider);

      if (kind == 'cmd') {
        final targetId = (data['target_device_id'] ?? '').toString();
        final seq = (data['command_seq'] as num?)?.toInt() ?? 0;
        if (targetId == state.myDeviceId && _claimCmd(data, seq)) {
          unawaited(_executeCommand(data, cloud).then((_) => _scheduleLocalPush()));
        }
      } else if (kind == 'state') {
        final session = _parseSession(data);
        if (session.activeDeviceId.isNotEmpty && session.activeDeviceId != state.myDeviceId) {
          // Never let an in-flight pre-seek WS state packet overwrite a just-sent optimistic seek/command!
          if (serverNowMs < _optimisticUntilMs && session.song?.id == _anchorSongId) {
            return;
          }
          // Realtime WebSocket state is always live — never drop it due to cross-device clock skew!
          _lastAppliedUpdatedAt = session.updatedAt;
          _lastWsStateLocalMs = DateTime.now().millisecondsSinceEpoch;
          if (session.isPlaying && cadenzaAudioHandler.player.playing) {
            unawaited(cadenzaAudioHandler.pauseLocal());
          }
          _absorbRemoteClock(session, fromWs: true);
          state = state.copyWith(remoteSession: session);
          if (session.song != null) {
            final smoothMs = _smoothRemotePositionMs();
            ref.read(playerProvider.notifier).syncFromRemote(
                  session,
                  overridePositionMs: smoothMs,
                );
            cadenzaAudioHandler.syncRemoteNotification(
              song: session.song!,
              playing: session.isPlaying,
              positionMs: smoothMs,
              deviceName: session.activeDeviceName,
            );
            unawaited(WidgetSyncService.pushRemote(song: session.song!, playing: session.isPlaying));
          }
        }
      }
    } catch (_) {}
  }

  (String, String, String)? _creds() {
    final acc = ref.read(accountProvider);
    if (!acc.isSignedIn) return null;
    final cid = acc.activeCadenzaId;
    if (!cid.startsWith('CD-')) return null;
    final url = acc.supabaseUrl.trim().isNotEmpty
        ? acc.supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '')
        : AccountService.defaultSupabaseUrl;
    final key = acc.supabaseAnonKey.trim().isNotEmpty
        ? acc.supabaseAnonKey.trim()
        : AccountService.defaultSupabaseKey;
    if (url.isEmpty || key.isEmpty) return null;
    return (cid, url, key);
  }

  Map<String, String> _headers(String key, {bool json = false, String? prefer}) => {
        'apikey': key,
        if (key.startsWith('eyJ')) 'Authorization': 'Bearer $key',
        if (json) 'Content-Type': 'application/json',
        if (prefer != null) 'Prefer': prefer,
      };

  /// Credentials for lightweight live-presence heartbeats (works for signed-in CD-*, guest GCD-*, or device ID).
  (String, String, String)? _presenceCreds() {
    final acc = ref.read(accountProvider);
    final rawCid = acc.activeCadenzaId.trim();
    final uid = rawCid.isNotEmpty ? rawCid : state.myDeviceId;
    if (uid.isEmpty) return null;
    final url = acc.supabaseUrl.trim().isNotEmpty
        ? acc.supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '')
        : AccountService.defaultSupabaseUrl;
    final key = acc.supabaseAnonKey.trim().isNotEmpty
        ? acc.supabaseAnonKey.trim()
        : AccountService.defaultSupabaseKey;
    if (url.isEmpty || key.isEmpty) return null;
    return (uid, url, key);
  }

  Future<void> _heartbeat() async {
    if (state.myDeviceId.isEmpty) return;
    final c = _presenceCreds();
    if (c == null) return;
    final (cid, url, key) = c;
    try {
      final resp = await _http
          .post(
            Uri.parse('$url/rest/v1/user_devices?on_conflict=device_id'),
            headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
            body: jsonEncode({
              'device_id': state.myDeviceId,
              'userid': cid,
              'device_name': state.myDeviceName,
              'platform': _platform,
              'last_seen_at': serverNowMs,
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 404) {
        state = state.copyWith(tableAvailable: false);
        return;
      }
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        if (!state.tableAvailable) state = state.copyWith(tableAvailable: true);
        if (cid.startsWith('CD-')) {
          await refreshDevices();
        }
      }
    } catch (_) {}
  }

  Future<void> refreshDevices() async {
    final c = _creds();
    if (c == null) return;
    final (cid, url, key) = c;
    final cutoff = serverNowMs - 30000;
    try {
      final uri = Uri.parse('$url/rest/v1/user_devices').replace(queryParameters: {
        'userid': 'eq.$cid',
        'last_seen_at': 'gte.$cutoff',
        'select': 'device_id,device_name,platform,last_seen_at',
        'order': 'last_seen_at.desc',
      });
      final resp = await _http.get(uri, headers: _headers(key)).timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return;
      final list = jsonDecode(resp.body);
      if (list is! List) return;
      final out = <OnlineDevice>[];
      for (final raw in list.whereType<Map<String, dynamic>>()) {
        final did = (raw['device_id'] ?? '').toString();
        if (did.isEmpty) continue;
        out.add(OnlineDevice(
          deviceId: did,
          deviceName: (raw['device_name'] ?? 'Cadenza Device').toString(),
          platform: (raw['platform'] ?? 'desktop').toString(),
          lastSeenAt: (raw['last_seen_at'] as num?)?.toInt() ?? 0,
          isMe: did == state.myDeviceId,
        ));
      }
      if (!out.any((d) => d.isMe) && state.myDeviceId.isNotEmpty) {
        out.insert(
          0,
          OnlineDevice(
            deviceId: state.myDeviceId,
            deviceName: state.myDeviceName,
            platform: _platform,
            lastSeenAt: DateTime.now().millisecondsSinceEpoch,
            isMe: true,
          ),
        );
      }
      state = state.copyWith(devices: out, tableAvailable: true);
    } catch (_) {}
  }

  Future<void> _pollTick() async {
    if (_busy || state.myDeviceId.isEmpty || !state.tableAvailable) return;
    final c = _creds();
    if (c == null) {
      if (state.remoteSession != null || state.devices.isNotEmpty || _ws != null) {
        _disconnectConnect();
      }
      return;
    }
    _busy = true;
    final (cid, url, key) = c;
    try {
      final uri = Uri.parse('$url/rest/v1/user_live_session').replace(queryParameters: {
        'userid': 'eq.$cid',
        'select': '*',
        'limit': '1',
      });
      final resp = await _http.get(uri, headers: _headers(key)).timeout(const Duration(seconds: 8));
      if (resp.statusCode == 404) {
        state = state.copyWith(tableAvailable: false);
        return;
      }
      LiveSessionState? session;
      if (resp.statusCode == 200) {
        final rows = jsonDecode(resp.body);
        if (rows is List && rows.isNotEmpty && rows.first is Map<String, dynamic>) {
          session = _parseSession(rows.first as Map<String, dynamic>);
        }
      }

      final cloud = ref.read(cloudSyncProvider);
      final player = ref.read(playerProvider);
      final nowMs = serverNowMs;

      if (session != null) {
        final isMeActive = session.activeDeviceId == state.myDeviceId;
        final fresh = (nowMs - session.updatedAt).abs() < 20000;
        final localActivelyPlaying = cadenzaAudioHandler.player.playing || nowMs < _localClaimUntilMs;

        // On cold startup (nothing playing locally yet), hydrate last-played song/queue from cloud
        // so both Android and Desktop stay in sync on what was last played!
        if (!_hydratedLastPlayed &&
            session.song != null &&
            !cadenzaAudioHandler.player.playing &&
            cadenzaAudioHandler.player.processingState == ProcessingState.idle) {
          _hydratedLastPlayed = true;
          cadenzaAudioHandler.hydrateLastPlayed(
            session.song!,
            session.queue,
            session.queueIndex,
            session.positionMs,
          );
        }

        if (!isMeActive && fresh && !localActivelyPlaying) {
          // Never let a stale in-flight REST poll overwrite a newer Realtime WS update or optimistic command
          final wsFresh = (DateTime.now().millisecondsSinceEpoch - _lastWsStateLocalMs) < 6500;
          final deviceSwitched = state.remoteSession?.activeDeviceId != session.activeDeviceId;
          if (nowMs >= _optimisticUntilMs && (deviceSwitched || session.updatedAt >= _lastAppliedUpdatedAt)) {
            _lastAppliedUpdatedAt = session.updatedAt;
            // If Realtime WS is actively delivering live timestamps, don't let delayed REST DB timestamps pull the clock backward!
            if (!wsFresh || deviceSwitched || session.song?.id != _anchorSongId || session.isPlaying != _anchorPlaying) {
              _absorbRemoteClock(session, forceSnap: deviceSwitched, fromWs: false);
            }
            state = state.copyWith(remoteSession: session);
            if (session.song != null) {
              final smoothMs = _smoothRemotePositionMs();
              ref.read(playerProvider.notifier).syncFromRemote(
                    session,
                    overridePositionMs: smoothMs,
                  );
              cadenzaAudioHandler.syncRemoteNotification(
                song: session.song!,
                playing: session.isPlaying,
                positionMs: smoothMs,
                deviceName: session.activeDeviceName,
              );
              unawaited(WidgetSyncService.pushRemote(song: session.song!, playing: session.isPlaying));
            }
          }
          return;
        }

        // We are the active device — execute fresh incoming remote commands (< 25s old) from Desktop!
        if (isMeActive &&
            session.pendingCommand != null &&
            (nowMs - session.commandSeq).abs() < 25000 &&
            _claimCmd(session.pendingCommand!, session.commandSeq)) {
          await _executeCommand(session.pendingCommand!, cloud);
          _scheduleLocalPush();
        }
      }

      // Never overwrite active_device_id right after transferring away to another device
      if (nowMs < _transferLockUntilMs) return;

      // Publish live state whenever we are playing locally OR we are the active output (even while paused!)
      if (player.current != null && (player.playing || session?.activeDeviceId == state.myDeviceId)) {
        await _publishLocalSession(cid, url, key, cloud, player);
        if (state.remoteSession != null) state = state.copyWith(clearRemote: true);
      } else if (session == null || (nowMs - session.updatedAt).abs() >= 35000) {
        if (state.remoteSession != null) {
          state = state.copyWith(clearRemote: true);
        }
      }
    } catch (_) {
    } finally {
      _busy = false;
    }
  }

  LiveSessionState _parseSession(Map<String, dynamic> row) {
    final cloud = ref.read(cloudSyncProvider);
    SongItem? song;
    if (row['song_json'] is Map<String, dynamic>) {
      final parsed = cloud.decodeSongFromCloud(row['song_json'] as Map<String, dynamic>);
      if (parsed.id.isNotEmpty) song = parsed;
    }
    final queue = <SongItem>[];
    if (row['queue_json'] is List) {
      for (final q in (row['queue_json'] as List).whereType<Map<String, dynamic>>()) {
        final s = cloud.decodeSongFromCloud(q);
        if (s.id.isNotEmpty) queue.add(s);
      }
    }
    return LiveSessionState(
      activeDeviceId: (row['active_device_id'] ?? '').toString(),
      activeDeviceName: (row['active_device_name'] ?? 'Desktop PC').toString(),
      activePlatform: (row['active_platform'] ?? 'desktop').toString(),
      song: song,
      queue: queue,
      queueIndex: (row['queue_index'] as num?)?.toInt() ?? 0,
      positionMs: (row['position_ms'] as num?)?.toInt() ?? 0,
      isPlaying: row['is_playing'] == true,
      volume: ((row['volume'] as num?)?.toDouble() ?? 1.0).clamp(0.0, 1.0),
      updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
      commandSeq: (row['command_seq'] as num?)?.toInt() ?? 0,
      pendingCommand: row['pending_command'] is Map<String, dynamic>
          ? row['pending_command'] as Map<String, dynamic>
          : null,
    );
  }

  Future<void> _executeCommand(Map<String, dynamic> cmd, CloudSyncService cloud) async {
    final action = (cmd['action'] ?? '').toString();
    switch (action) {
      case 'play':
        await cadenzaAudioHandler.playLocal();
      case 'pause':
        await cadenzaAudioHandler.pauseLocal();
      case 'next':
        await cadenzaAudioHandler.skipToNextLocal();
      case 'prev':
        await cadenzaAudioHandler.skipToPreviousLocal();
      case 'jump':
        final idx = (cmd['queue_index'] as num?)?.toInt();
        if (idx != null) await cadenzaAudioHandler.jumpToIndex(idx);
      case 'seek':
        final ms = (cmd['position_ms'] as num?)?.toInt();
        if (ms != null) await cadenzaAudioHandler.seekLocal(Duration(milliseconds: ms.clamp(0, 99999999)));
      case 'volume':
        final vol = (cmd['volume'] as num?)?.toDouble();
        if (vol != null) await cadenzaAudioHandler.player.setVolume(vol.clamp(0.0, 1.0));
      case 'play_song':
        if (cmd['song_json'] is Map<String, dynamic>) {
          final song = cloud.decodeSongFromCloud(cmd['song_json'] as Map<String, dynamic>);
          if (song.id.isNotEmpty) {
            await cadenzaAudioHandler.playSongs([song], 0);
          }
        }
      case 'play_next':
        if (cmd['song_json'] is Map<String, dynamic>) {
          final song = cloud.decodeSongFromCloud(cmd['song_json'] as Map<String, dynamic>);
          if (song.id.isNotEmpty) cadenzaAudioHandler.playNext(song);
        }
      case 'add_to_queue':
        if (cmd['song_json'] is Map<String, dynamic>) {
          final song = cloud.decodeSongFromCloud(cmd['song_json'] as Map<String, dynamic>);
          if (song.id.isNotEmpty) cadenzaAudioHandler.addToQueue(song);
        }
      case 'toggle_shuffle':
        cadenzaAudioHandler.toggleShuffle();
      case 'cycle_repeat':
        cadenzaAudioHandler.cycleRepeat();
      case 'transfer':
        final posMs = (cmd['position_ms'] as num?)?.toInt() ?? 0;
        final qList = <SongItem>[];
        if (cmd['queue_json'] is List) {
          for (final item in (cmd['queue_json'] as List).whereType<Map<String, dynamic>>()) {
            final s = cloud.decodeSongFromCloud(item);
            if (s.id.isNotEmpty) qList.add(s);
          }
        }
        final qIdx = (cmd['queue_index'] as num?)?.toInt() ?? 0;
        final targetSong = qList.isNotEmpty
            ? qList[qIdx.clamp(0, qList.length - 1)]
            : (cmd['song_json'] is Map<String, dynamic>
                ? cloud.decodeSongFromCloud(cmd['song_json'] as Map<String, dynamic>)
                : null);
        state = state.copyWith(clearRemote: true);
        _transferLockUntilMs = 0;
        if (targetSong != null && targetSong.id.isNotEmpty) {
          if (cadenzaAudioHandler.currentSong?.id == targetSong.id) {
            if (posMs > 500) {
              await cadenzaAudioHandler.seekLocal(Duration(milliseconds: posMs));
            }
            await cadenzaAudioHandler.playLocal();
          } else if (qList.isNotEmpty) {
            await cadenzaAudioHandler.playSongs(qList, qIdx.clamp(0, qList.length - 1));
            if (posMs > 1000) {
              await Future<void>.delayed(const Duration(milliseconds: 500));
              await cadenzaAudioHandler.seekLocal(Duration(milliseconds: posMs + 500));
            }
            await cadenzaAudioHandler.playLocal();
          } else {
            await cadenzaAudioHandler.playSongs([targetSong], 0);
            if (posMs > 1000) {
              await Future<void>.delayed(const Duration(milliseconds: 500));
              await cadenzaAudioHandler.seekLocal(Duration(milliseconds: posMs + 500));
            }
            await cadenzaAudioHandler.playLocal();
          }
        }
    }
  }

  Future<void> _publishLocalSession(
    String cid,
    String url,
    String key,
    CloudSyncService cloud,
    CadenzaPlayerState player,
  ) async {
    final cur = player.current;
    if (cur == null) return;
    final sliceQueue = player.queue.take(30).map(cloud.encodeSongForCloud).toList();
    final row = {
      'userid': cid,
      'active_device_id': state.myDeviceId,
      'active_device_name': state.myDeviceName,
      'active_platform': _platform,
      'song_json': cloud.encodeSongForCloud(cur),
      'queue_json': sliceQueue,
      'queue_index': player.index.clamp(0, math.max(0, sliceQueue.length - 1)),
      'position_ms': player.position.inMilliseconds,
      'is_playing': player.playing,
      'volume': cadenzaAudioHandler.player.volume,
      'updated_at': serverNowMs,
    };
    _broadcastWs({'kind': 'state', ...row});
    final resp = await _http
        .post(
          Uri.parse('$url/rest/v1/user_live_session?on_conflict=userid'),
          headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
          body: jsonEncode(row),
        )
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode == 400) {
      final fallback = Map<String, dynamic>.from(row)..remove('volume');
      await _http
          .post(
            Uri.parse('$url/rest/v1/user_live_session?on_conflict=userid'),
            headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
            body: jsonEncode(fallback),
          )
          .timeout(const Duration(seconds: 8));
    }
  }

  /// Switches audio output to [target] (either This Phone or an online Desktop/Mobile device).
  Future<void> selectOutputDevice(OnlineDevice target) async {
    final c = _creds();
    if (c == null) return;
    final (cid, url, key) = c;
    final cloud = ref.read(cloudSyncProvider);
    final player = ref.read(playerProvider);
    final nextSeq = _nextSeq();

    if (target.isMe) {
      final nowMs = serverNowMs;
      _transferLockUntilMs = 0;
      _optimisticUntilMs = nowMs + 1800;
      _lastAppliedUpdatedAt = nowMs;
      // Take over playback locally from remote device
      final remote = state.remoteSession;
      final takeSong = remote?.song ?? player.current;
      final takeQueue = (remote != null && remote.queue.isNotEmpty) ? remote.queue : player.queue;
      final takeIdx = remote != null ? remote.queueIndex : player.index;
      final takePosMs = remote != null ? remote.livePositionMsAt(nowMs) : player.position.inMilliseconds;

      final row = {
        'userid': cid,
        'active_device_id': state.myDeviceId,
        'active_device_name': state.myDeviceName,
        'active_platform': _platform,
        if (takeSong != null) 'song_json': cloud.encodeSongForCloud(takeSong),
        'queue_json': takeQueue.take(30).map(cloud.encodeSongForCloud).toList(),
        'queue_index': takeIdx,
        'position_ms': takePosMs,
        'is_playing': true,
        'volume': cadenzaAudioHandler.player.volume,
        'updated_at': nowMs,
        'command_seq': nextSeq,
        'pending_command': null,
      };
      _broadcastWs({'kind': 'state', ...row});
      final resp = await _http
          .post(
            Uri.parse('$url/rest/v1/user_live_session?on_conflict=userid'),
            headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
            body: jsonEncode(row),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 400) {
        final fallback = Map<String, dynamic>.from(row)..remove('volume');
        await _http
            .post(
              Uri.parse('$url/rest/v1/user_live_session?on_conflict=userid'),
              headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
              body: jsonEncode(fallback),
            )
            .timeout(const Duration(seconds: 8));
      }

      state = state.copyWith(clearRemote: true);
      if (takeSong != null) {
        final ctrl = ref.read(playerProvider.notifier);
        if (cadenzaAudioHandler.currentSong?.id == takeSong.id) {
          // Same song already loaded locally: seek & resume without restarting or rebuffering!
          if (takePosMs > 500) {
            await cadenzaAudioHandler.seek(Duration(milliseconds: takePosMs));
          }
          await cadenzaAudioHandler.play();
        } else {
          if (takeQueue.isNotEmpty) {
            await ctrl.playList(takeQueue, takeIdx.clamp(0, takeQueue.length - 1));
          } else {
            await ctrl.playList([takeSong], 0);
          }
          if (takePosMs > 1000) {
            await Future<void>.delayed(const Duration(milliseconds: 550));
            await ctrl.seek(Duration(milliseconds: takePosMs + 550));
          }
        }
      }
      return;
    }

    // Transfer audio output to the remote device (e.g. Windows PC):
    // Pause local audio cleanly so both devices never fight over playback state!
    final nowMs = serverNowMs;
    final cmdId = _newCmdId();
    _transferLockUntilMs = nowMs + 4500;
    _optimisticUntilMs = nowMs + 2200;
    _lastAppliedUpdatedAt = 0;
    final cur = player.current ?? state.remoteSession?.song;
    final q = player.queue.isNotEmpty ? player.queue : (state.remoteSession?.queue ?? const <SongItem>[]);
    final idx = player.queue.isNotEmpty ? player.index : (state.remoteSession?.queueIndex ?? 0);
    final posMs = player.current != null
        ? player.position.inMilliseconds
        : (state.remoteSession?.livePositionMsAt(nowMs) ?? 0);

    await cadenzaAudioHandler.pauseLocal();

    final encodedSong = cur != null ? cloud.encodeSongForCloud(cur) : null;
    final encodedQueue = q.take(30).map(cloud.encodeSongForCloud).toList();
    final safeIdx = idx.clamp(0, math.max(0, encodedQueue.length - 1));

    // Broadcast instant transfer over Realtime WebSocket (<100ms!)
    final transferCmd = {
      'cmd_id': cmdId,
      'action': 'transfer',
      if (encodedSong != null) 'song_json': encodedSong,
      'queue_json': encodedQueue,
      'queue_index': safeIdx,
      'position_ms': posMs,
    };
    _broadcastWs({
      'kind': 'cmd',
      'target_device_id': target.deviceId,
      'command_seq': nextSeq,
      ...transferCmd,
    });

    await _http
        .post(
          Uri.parse('$url/rest/v1/user_live_session?on_conflict=userid'),
          headers: _headers(key, json: true, prefer: 'resolution=merge-duplicates,return=minimal'),
          body: jsonEncode({
            'userid': cid,
            'active_device_id': target.deviceId,
            'active_device_name': target.deviceName,
            'active_platform': target.platform,
            if (encodedSong != null) 'song_json': encodedSong,
            'queue_json': encodedQueue,
            'queue_index': safeIdx,
            'position_ms': posMs,
            'is_playing': true,
            'updated_at': nowMs,
            'command_seq': nextSeq,
            'pending_command': transferCmd,
          }),
        )
        .timeout(const Duration(seconds: 8));

    final transferred = LiveSessionState(
      activeDeviceId: target.deviceId,
      activeDeviceName: target.deviceName,
      activePlatform: target.platform,
      song: cur,
      queue: q,
      queueIndex: idx,
      positionMs: posMs,
      isPlaying: true,
      updatedAt: nowMs,
      commandSeq: nextSeq,
    );
    _absorbRemoteClock(transferred, forceSnap: true, fromWs: true);
    state = state.copyWith(remoteSession: transferred);
  }

  /// Sends a remote control command (`play`, `pause`, `next`, `prev`, `seek`, `jump`, `volume`, `play_song`) over WebSocket + REST.
  Future<void> sendRemoteCommand(
    String action, {
    int? positionMs,
    int? queueIndex,
    double? volume,
    SongItem? song,
  }) async {
    final c = _creds();
    final remote = state.remoteSession;
    if (c == null || remote == null) return;
    final (cid, url, key) = c;
    final cloud = ref.read(cloudSyncProvider);
    final nextSeq = _nextSeq();
    final nowMs = serverNowMs;
    final cmdId = _newCmdId();
    _optimisticUntilMs = nowMs + 1800;

    final cmd = <String, dynamic>{
      'cmd_id': cmdId,
      'action': action,
      if (positionMs != null) 'position_ms': positionMs,
      if (queueIndex != null) 'queue_index': queueIndex,
      if (volume != null) 'volume': volume.clamp(0.0, 1.0),
      if (song != null) 'song_json': cloud.encodeSongForCloud(song),
    };

    // Instant sub-150ms WebSocket delivery!
    _broadcastWs({
      'kind': 'cmd',
      'target_device_id': remote.activeDeviceId,
      'command_seq': nextSeq,
      ...cmd,
    });

    final nextSong = song ??
        (queueIndex != null && queueIndex >= 0 && queueIndex < remote.queue.length
            ? remote.queue[queueIndex]
            : remote.song);
    final updated = LiveSessionState(
      activeDeviceId: remote.activeDeviceId,
      activeDeviceName: remote.activeDeviceName,
      activePlatform: remote.activePlatform,
      song: nextSong,
      queue: remote.queue,
      queueIndex: queueIndex ?? remote.queueIndex,
      positionMs: positionMs ?? (queueIndex != null ? 0 : remote.livePositionMsAt(nowMs)),
      isPlaying: action == 'pause' ? false : (action == 'play' ? true : remote.isPlaying),
      volume: volume != null ? volume.clamp(0.0, 1.0) : remote.volume,
      updatedAt: nowMs,
      commandSeq: nextSeq,
    );
    _absorbRemoteClock(updated, forceSnap: true, fromWs: true);
    state = state.copyWith(remoteSession: updated);
    if (updated.song != null) {
      ref.read(playerProvider.notifier).syncFromRemote(
            updated,
            overridePositionMs: _smoothRemotePositionMs(),
          );
    }

    try {
      final patchBody = <String, dynamic>{
        'command_seq': nextSeq,
        'pending_command': cmd,
        if (action == 'pause') 'is_playing': false,
        if (action == 'play') 'is_playing': true,
        if (positionMs != null) 'position_ms': positionMs,
        if (queueIndex != null) 'queue_index': queueIndex,
        if (volume != null) 'volume': volume.clamp(0.0, 1.0),
        'updated_at': nowMs,
      };
      final resp = await _http
          .patch(
            Uri.parse('$url/rest/v1/user_live_session?userid=eq.$cid'),
            headers: _headers(key, json: true, prefer: 'return=minimal'),
            body: jsonEncode(patchBody),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode == 400 && patchBody.containsKey('volume')) {
        patchBody.remove('volume');
        await _http
            .patch(
              Uri.parse('$url/rest/v1/user_live_session?userid=eq.$cid'),
              headers: _headers(key, json: true, prefer: 'return=minimal'),
              body: jsonEncode(patchBody),
            )
            .timeout(const Duration(seconds: 8));
      }
    } catch (_) {}
  }

  /// Sends a full song/queue replacement to the active remote device so picking any track plays on Desktop!
  Future<void> sendRemotePlayList(List<SongItem> songs, int startIndex) async {
    final c = _creds();
    final remote = state.remoteSession;
    if (c == null || remote == null || songs.isEmpty) return;
    final (cid, url, key) = c;
    final cloud = ref.read(cloudSyncProvider);
    final safeIdx = startIndex.clamp(0, songs.length - 1);
    final chosen = songs[safeIdx];
    final nextSeq = _nextSeq();
    final encodedSong = cloud.encodeSongForCloud(chosen);
    final encodedQueue = songs.take(30).map(cloud.encodeSongForCloud).toList();
    final nowMs = serverNowMs;
    final cmdId = _newCmdId();
    _optimisticUntilMs = nowMs + 1800;
    final clampedIdx = safeIdx.clamp(0, math.max(0, encodedQueue.length - 1));

    _broadcastWs({
      'kind': 'cmd',
      'cmd_id': cmdId,
      'target_device_id': remote.activeDeviceId,
      'command_seq': nextSeq,
      'action': 'transfer',
      'song_json': encodedSong,
      'queue_json': encodedQueue,
      'queue_index': clampedIdx,
      'position_ms': 0,
    });

    final updated = LiveSessionState(
      activeDeviceId: remote.activeDeviceId,
      activeDeviceName: remote.activeDeviceName,
      activePlatform: remote.activePlatform,
      song: chosen,
      queue: songs.take(30).toList(),
      queueIndex: clampedIdx.toInt(),
      positionMs: 0,
      isPlaying: true,
      volume: remote.volume,
      updatedAt: nowMs,
      commandSeq: nextSeq,
    );
    _absorbRemoteClock(updated, forceSnap: true, fromWs: true);
    state = state.copyWith(remoteSession: updated);
    ref.read(playerProvider.notifier).syncFromRemote(
          updated,
          overridePositionMs: _smoothRemotePositionMs(),
        );

    try {
      await _http
          .patch(
            Uri.parse('$url/rest/v1/user_live_session?userid=eq.$cid'),
            headers: _headers(key, json: true, prefer: 'return=minimal'),
            body: jsonEncode({
              'song_json': encodedSong,
              'queue_json': encodedQueue,
              'queue_index': clampedIdx,
              'position_ms': 0,
              'is_playing': true,
              'updated_at': nowMs,
              'command_seq': nextSeq,
              'pending_command': {
                'action': 'transfer',
                'song_json': encodedSong,
                'queue_json': encodedQueue,
                'queue_index': clampedIdx,
                'position_ms': 0,
              },
            }),
          )
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }
}

final connectProvider = NotifierProvider<ConnectController, ConnectState>(ConnectController.new);
