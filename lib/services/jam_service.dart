import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import '../models/song.dart';
import '../providers/account_provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/prefs_provider.dart';
import 'account_service.dart';
import 'cloud_sync_service.dart';

class JamState {
  final String? roomCode;
  final bool isHost;
  final String hostName;
  final SongItem? syncedSong;
  final bool isPlaying;
  final int positionMs;
  final int lastSyncAtMs;
  final int listenerCount;
  final bool isLoading;
  final String? error;

  const JamState({
    this.roomCode,
    this.isHost = false,
    this.hostName = '',
    this.syncedSong,
    this.isPlaying = false,
    this.positionMs = 0,
    this.lastSyncAtMs = 0,
    this.listenerCount = 1,
    this.isLoading = false,
    this.error,
  });

  bool get isActive => roomCode != null && roomCode!.isNotEmpty;
  String get fullRoomId => isActive ? 'JAM-$roomCode' : '';

  JamState copyWith({
    String? roomCode,
    bool clearRoom = false,
    bool? isHost,
    String? hostName,
    SongItem? syncedSong,
    bool clearSong = false,
    bool? isPlaying,
    int? positionMs,
    int? lastSyncAtMs,
    int? listenerCount,
    bool? isLoading,
    String? error,
    bool clearError = false,
  }) =>
      JamState(
        roomCode: clearRoom ? null : (roomCode ?? this.roomCode),
        isHost: clearRoom ? false : (isHost ?? this.isHost),
        hostName: clearRoom ? '' : (hostName ?? this.hostName),
        syncedSong: clearRoom || clearSong ? null : (syncedSong ?? this.syncedSong),
        isPlaying: clearRoom ? false : (isPlaying ?? this.isPlaying),
        positionMs: clearRoom ? 0 : (positionMs ?? this.positionMs),
        lastSyncAtMs: clearRoom ? 0 : (lastSyncAtMs ?? this.lastSyncAtMs),
        listenerCount: clearRoom ? 1 : (listenerCount ?? this.listenerCount),
        isLoading: isLoading ?? this.isLoading,
        error: clearError ? null : (error ?? this.error),
      );
}

class JamRoomSnapshot {
  final String hostDeviceId;
  final String hostName;
  final String hostPlatform;
  final SongItem? song;
  final List<SongItem> queue;
  final int queueIndex;
  final int positionMs;
  final bool isPlaying;
  final int updatedAt;

  const JamRoomSnapshot({
    required this.hostDeviceId,
    required this.hostName,
    required this.hostPlatform,
    this.song,
    this.queue = const [],
    this.queueIndex = 0,
    this.positionMs = 0,
    this.isPlaying = false,
    this.updatedAt = 0,
  });

  int estimatedLivePositionMs(int nowMs) {
    if (!isPlaying) return positionMs;
    final elapsed = nowMs - updatedAt;
    if (elapsed < 0 || elapsed > 15000) return positionMs;
    return positionMs + elapsed;
  }
}

/// Stateless REST helper for Listen Together (Jam Mode), reusing Supabase `user_live_session`
/// with `userid = "JAM-<6-CHAR-CODE>"` so zero SQL migrations are required.
class JamService {
  static const String _alphabet = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';

  static String generateRoomCode() {
    final rng = math.Random.secure();
    return List.generate(6, (_) => _alphabet[rng.nextInt(_alphabet.length)]).join();
  }

  static String normalizeCode(String raw) {
    var src = raw.trim();
    final uri = Uri.tryParse(src);
    if (uri != null && uri.queryParameters['jam'] != null && uri.queryParameters['jam']!.isNotEmpty) {
      src = uri.queryParameters['jam']!;
    }
    var clean = src.trim().toUpperCase().replaceAll(RegExp(r'[^A-Z0-9-]'), '');
    if (clean.startsWith('JAM-')) {
      clean = clean.substring(4);
    }
    clean = clean.replaceAll('-', '');
    return clean.length > 6 ? clean.substring(0, 6) : clean;
  }

  static Map<String, String> _headers(String key, {bool json = false, String? prefer}) => {
        'apikey': key,
        if (key.startsWith('eyJ')) 'Authorization': 'Bearer $key',
        if (json) 'Content-Type': 'application/json',
        'Prefer': ?prefer,
      };

  static Future<bool> upsertRoom({
    required http.Client client,
    required String url,
    required String anonKey,
    required String code,
    required String hostDeviceId,
    required String hostName,
    required String platform,
    required CloudSyncService cloud,
    required CadenzaPlayerState player,
    int? serverNowMs,
  }) async {
    final cleanCode = normalizeCode(code);
    if (cleanCode.isEmpty) return false;
    final userid = 'JAM-$cleanCode';
    final cur = player.current;
    final sliceQueue = player.queue.take(20).map(cloud.encodeSongForCloud).toList();
    final nowMs = serverNowMs ?? DateTime.now().millisecondsSinceEpoch;
    final row = <String, dynamic>{
      'userid': userid,
      'active_device_id': hostDeviceId,
      'active_device_name': hostName,
      'active_platform': platform,
      if (cur != null) 'song_json': cloud.encodeSongForCloud(cur),
      'queue_json': sliceQueue,
      'queue_index': player.index.clamp(0, math.max(0, sliceQueue.length - 1)),
      'position_ms': player.position.inMilliseconds,
      'is_playing': player.playing,
      'updated_at': nowMs,
    };
    final resp = await client
        .post(
          Uri.parse('$url/rest/v1/user_live_session?on_conflict=userid'),
          headers: _headers(
            anonKey,
            json: true,
            prefer: 'resolution=merge-duplicates,return=minimal',
          ),
          body: jsonEncode(row),
        )
        .timeout(const Duration(seconds: 8));
    return resp.statusCode >= 200 && resp.statusCode < 300;
  }

  static Future<JamRoomSnapshot?> fetchRoom({
    required http.Client client,
    required String url,
    required String anonKey,
    required String code,
    required CloudSyncService cloud,
  }) async {
    final cleanCode = normalizeCode(code);
    if (cleanCode.isEmpty) return null;
    final userid = 'JAM-$cleanCode';
    final uri = Uri.parse('$url/rest/v1/user_live_session').replace(queryParameters: {
      'userid': 'eq.$userid',
      'select': 'active_device_id,active_device_name,active_platform,song_json,queue_json,queue_index,position_ms,is_playing,updated_at',
      'limit': '1',
    });
    final resp = await client
        .get(uri, headers: _headers(anonKey))
        .timeout(const Duration(seconds: 8));
    if (resp.statusCode != 200) return null;
    final rows = jsonDecode(resp.body);
    if (rows is! List || rows.isEmpty || rows.first is! Map<String, dynamic>) {
      return null;
    }
    final row = rows.first as Map<String, dynamic>;
    SongItem? song;
    if (row['song_json'] is Map<String, dynamic>) {
      final parsed = cloud.decodeSongFromCloud(row['song_json'] as Map<String, dynamic>);
      if (parsed.id.isNotEmpty) song = parsed;
    }
    final queue = <SongItem>[];
    if (row['queue_json'] is List) {
      for (final item in (row['queue_json'] as List).whereType<Map<String, dynamic>>()) {
        final s = cloud.decodeSongFromCloud(item);
        if (s.id.isNotEmpty) queue.add(s);
      }
    }
    final snap = JamRoomSnapshot(
      hostDeviceId: (row['active_device_id'] ?? '').toString(),
      hostName: (row['active_device_name'] ?? 'Jam Host').toString(),
      hostPlatform: (row['active_platform'] ?? 'desktop').toString(),
      song: song,
      queue: queue,
      queueIndex: (row['queue_index'] as num?)?.toInt() ?? 0,
      positionMs: (row['position_ms'] as num?)?.toInt() ?? 0,
      isPlaying: row['is_playing'] == true,
      updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
    );
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (snap.updatedAt > 0 && nowMs > snap.updatedAt && (nowMs - snap.updatedAt) > staleTimeoutMs) {
      unawaited(deleteRoom(client: client, url: url, anonKey: anonKey, code: cleanCode));
      return null;
    }
    return snap;
  }

  static const int staleTimeoutMs = 2 * 60 * 60 * 1000;

  static Future<void> pruneStaleRooms({
    required http.Client client,
    required String url,
    required String anonKey,
    required int cutoffMs,
  }) async {
    try {
      final uri = Uri.parse('$url/rest/v1/user_live_session').replace(queryParameters: {
        'userid': 'like.JAM-*',
        'updated_at': 'lt.$cutoffMs',
      });
      await client
          .delete(uri, headers: _headers(anonKey))
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }

  static Future<void> deleteRoom({
    required http.Client client,
    required String url,
    required String anonKey,
    required String code,
  }) async {
    final cleanCode = normalizeCode(code);
    if (cleanCode.isEmpty) return;
    final userid = 'JAM-$cleanCode';
    try {
      final uri = Uri.parse('$url/rest/v1/user_live_session').replace(queryParameters: {
        'userid': 'eq.$userid',
      });
      await client
          .delete(uri, headers: _headers(anonKey))
          .timeout(const Duration(seconds: 8));
    } catch (_) {}
  }
}

class JamController extends Notifier<JamState> {
  final http.Client _http = http.Client();
  Timer? _syncTimer;
  Timer? _pushDebounce;
  Timer? _wsHeartbeatTimer;
  Timer? _helloTimer;
  WebSocket? _ws;
  String? _wsTopic;
  bool _wsConnecting = false;
  bool _busy = false;
  bool _applyingGuestSync = false;
  String? _loadingSongId;
  int _clockOffsetMs = 0;
  final Map<String, int> _guestHeartbeats = <String, int>{};

  static const int _driftThresholdMs = 1200;
  static const Duration _syncInterval = Duration(milliseconds: 2200);

  int _pruneAndCountListeners() {
    final cutoff = DateTime.now().millisecondsSinceEpoch - 25000;
    _guestHeartbeats.removeWhere((_, ts) => ts < cutoff);
    return 1 + _guestHeartbeats.length;
  }

  int get _serverNowMs => DateTime.now().millisecondsSinceEpoch + _clockOffsetMs;

  Future<void> _calibrateClock() async {
    final creds = _supabaseCreds();
    if (creds == null) return;
    final (url, key) = creds;
    try {
      final t0 = DateTime.now().millisecondsSinceEpoch;
      final resp = await _http
          .post(
            Uri.parse('$url/rest/v1/rpc/get_server_time_ms'),
            headers: JamService._headers(key, json: true),
            body: '{}',
          )
          .timeout(const Duration(seconds: 6));
      final t1 = DateTime.now().millisecondsSinceEpoch;
      if (resp.statusCode == 200) {
        final serverMs = (jsonDecode(resp.body) as num?)?.toInt();
        if (serverMs != null && serverMs > 1000000000000) {
          _clockOffsetMs = serverMs - ((t0 + t1) ~/ 2);
        }
      }
    } catch (_) {}
  }

  @override
  JamState build() {
    ref.listen<CadenzaPlayerState>(playerProvider, (prev, next) {
      if (!state.isActive || !state.isHost) return;
      final trackChanged = prev?.current?.id != next.current?.id;
      final playChanged = prev?.playing != next.playing;
      final seekJumped = prev != null &&
          !trackChanged &&
          (next.position.inMilliseconds - prev.position.inMilliseconds).abs() > 1500;
      if (trackChanged || playChanged || seekJumped) {
        _scheduleHostPush();
      }
    });

    ref.onDispose(() {
      _syncTimer?.cancel();
      _pushDebounce?.cancel();
      _closeWs();
      _http.close();
    });

    return const JamState();
  }

  (String, String)? _supabaseCreds() {
    final acc = ref.read(accountProvider);
    final url = acc.supabaseUrl.trim().isNotEmpty
        ? acc.supabaseUrl.trim().replaceAll(RegExp(r'/+$'), '')
        : AccountService.defaultSupabaseUrl;
    final key = acc.supabaseAnonKey.trim().isNotEmpty
        ? acc.supabaseAnonKey.trim()
        : AccountService.defaultSupabaseKey;
    if (url.isEmpty || key.isEmpty) return null;
    return (url, key);
  }

  String _myHostName() {
    final prefs = ref.read(appPrefsProvider);
    final raw = prefs.profileName.trim();
    if (raw.isNotEmpty &&
        raw.toLowerCase() != 'listener' &&
        raw.toLowerCase() != 'cadenza listener') {
      return raw;
    }
    final acc = ref.read(accountProvider);
    return acc.discordDisplayName ??
        acc.googleName ??
        acc.discordUsername ??
        (Platform.isIOS ? 'iPhone Host' : 'Android Host');
  }

  String _myDeviceId() {
    final acc = ref.read(accountProvider);
    final id = acc.activeCadenzaId.trim();
    return id.isNotEmpty ? id : 'jam_mob_${Platform.operatingSystem}';
  }

  String get _platform => Platform.isIOS ? 'ios' : 'android';

  /// Starts hosting a new Jam room, publishes current playback immediately, and syncs every 3s.
  Future<String?> hostJam() async {
    _stopTimers();
    final code = JamService.generateRoomCode();
    final hostName = _myHostName();
    final player = ref.read(playerProvider);
    state = JamState(
      roomCode: code,
      isHost: true,
      hostName: hostName,
      syncedSong: player.current,
      isPlaying: player.playing,
      positionMs: player.position.inMilliseconds,
      lastSyncAtMs: DateTime.now().millisecondsSinceEpoch,
      isLoading: true,
    );

    unawaited(_calibrateClock());
    final pruneCreds = _supabaseCreds();
    if (pruneCreds != null) {
      final (pUrl, pKey) = pruneCreds;
      unawaited(JamService.pruneStaleRooms(
        client: _http,
        url: pUrl,
        anonKey: pKey,
        cutoffMs: DateTime.now().millisecondsSinceEpoch - JamService.staleTimeoutMs,
      ));
    }
    _guestHeartbeats.clear();
    unawaited(_ensureRealtimeWs(code));
    final ok = await _pushHostState();
    state = state.copyWith(
      isLoading: false,
      error: ok ? null : 'Could not reach Jam server. Retrying...',
      clearError: ok,
    );

    _syncTimer = Timer.periodic(_syncInterval, (_) {
      if (state.isActive && state.isHost) {
        unawaited(_ensureRealtimeWs(code));
        unawaited(_pushHostState());
      }
    });
    return code;
  }

  /// Joins an existing Jam room by 6-char code and listens over Realtime WS + REST fallback.
  Future<bool> joinJam(String rawCode) async {
    final code = JamService.normalizeCode(rawCode);
    if (code.length < 4) {
      state = state.copyWith(error: 'Enter a valid 6-character Jam code.');
      return false;
    }

    _stopTimers();
    _closeWs();
    state = JamState(
      roomCode: code,
      isHost: false,
      isLoading: true,
    );

    await _calibrateClock();
    final found = await _pollGuestState(initialJoin: true);
    if (!found) {
      state = state.copyWith(
        isLoading: false,
        error: 'No active Jam room found for $code.',
      );
      return false;
    }

    unawaited(_ensureRealtimeWs(code));
    state = state.copyWith(isLoading: false, clearError: true);
    _syncTimer = Timer.periodic(_syncInterval, (_) {
      if (state.isActive && !state.isHost) {
        unawaited(_ensureRealtimeWs(code));
        unawaited(_pollGuestState());
      }
    });
    return true;
  }

  /// Leaves the active Jam room, stops all sync timers & WebSocket, and deletes the room from Supabase if hosting.
  void leaveJam() {
    final wasHost = state.isHost;
    final code = state.roomCode;
    _stopTimers();
    if (wasHost && code != null && code.isNotEmpty) {
      _broadcastWs({'kind': 'jam_ended'});
      final creds = _supabaseCreds();
      if (creds != null) {
        final (url, key) = creds;
        unawaited(JamService.deleteRoom(client: _http, url: url, anonKey: key, code: code));
      }
      final sock = _ws;
      _ws = null;
      _wsTopic = null;
      _wsHeartbeatTimer?.cancel();
      _wsHeartbeatTimer = null;
      _helloTimer?.cancel();
      _helloTimer = null;
      if (sock != null) {
        Future<void>.delayed(const Duration(milliseconds: 90), () => unawaited(sock.close()));
      }
    } else {
      if (code != null && code.isNotEmpty) {
        _broadcastWs({'kind': 'jam_bye', 'device_id': _myDeviceId()});
      }
      _closeWs();
    }
    _guestHeartbeats.clear();
    _loadingSongId = null;
    state = const JamState();
  }

  void _closeWs() {
    _wsHeartbeatTimer?.cancel();
    _wsHeartbeatTimer = null;
    _helloTimer?.cancel();
    _helloTimer = null;
    final sock = _ws;
    _ws = null;
    _wsTopic = null;
    if (sock != null) {
      unawaited(sock.close());
    }
  }

  Future<void> _ensureRealtimeWs(String code) async {
    if (_wsConnecting || !state.isActive) return;
    final creds = _supabaseCreds();
    if (creds == null) return;
    final (url, key) = creds;
    final clean = JamService.normalizeCode(code);
    if (clean.isEmpty) return;
    final topic = 'realtime:cadenza-jam:$clean';
    if (_ws != null && _ws!.readyState == WebSocket.open && _wsTopic == topic) return;
    _wsConnecting = true;
    try {
      _closeWs();
      final wsBase = url
          .replaceFirst(RegExp(r'^https://'), 'wss://')
          .replaceFirst(RegExp(r'^http://'), 'ws://');
      final wsUri = '$wsBase/realtime/v1/websocket?apikey=${Uri.encodeQueryComponent(key)}&vsn=1.0.0';
      final socket = await WebSocket.connect(wsUri).timeout(const Duration(seconds: 8));
      if (!state.isActive || state.roomCode != clean) {
        unawaited(socket.close());
        return;
      }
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
        'ref': 'jam_join_${DateTime.now().millisecondsSinceEpoch}',
      }));

      _wsHeartbeatTimer?.cancel();
      _wsHeartbeatTimer = Timer.periodic(const Duration(seconds: 25), (_) {
        if (_ws != null && _ws!.readyState == WebSocket.open) {
          try {
            _ws!.add(jsonEncode({'topic': 'phoenix', 'event': 'heartbeat', 'payload': {}, 'ref': 'hb'}));
          } catch (_) {}
        }
      });

      _helloTimer?.cancel();
      if (!state.isHost) {
        // Announce presence right after phx_join so host immediately syncs & updates listener count
        Future<void>.delayed(const Duration(milliseconds: 180), () {
          if (state.isActive && !state.isHost) {
            _broadcastWs({'kind': 'jam_hello', 'device_id': _myDeviceId()});
          }
        });
        _helloTimer = Timer.periodic(const Duration(seconds: 10), (_) {
          if (state.isActive && !state.isHost) {
            _broadcastWs({'kind': 'jam_hello', 'device_id': _myDeviceId()});
          }
        });
      }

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

  void _broadcastWs(Map<String, dynamic> payload) {
    final socket = _ws;
    final topic = _wsTopic;
    if (socket == null || topic == null || socket.readyState != WebSocket.open) return;
    try {
      socket.add(jsonEncode({
        'topic': topic,
        'event': 'broadcast',
        'payload': {
          'type': 'broadcast',
          'event': 'jam',
          'payload': payload,
        },
        'ref': 'jam_${DateTime.now().millisecondsSinceEpoch}',
      }));
    } catch (_) {}
  }

  void _handleWsFrame(dynamic raw) {
    if (!state.isActive) return;
    try {
      final msg = jsonDecode(raw.toString());
      if (msg is! Map<String, dynamic>) return;
      if (msg['event'] != 'broadcast') return;
      final outer = msg['payload'];
      if (outer is! Map<String, dynamic>) return;
      final row = outer['payload'];
      if (row is! Map<String, dynamic>) return;
      final kind = (row['kind'] ?? '').toString();

      if (state.isHost) {
        if (kind == 'jam_hello') {
          final did = (row['device_id'] ?? '').toString();
          if (did.isNotEmpty) {
            _guestHeartbeats[did] = DateTime.now().millisecondsSinceEpoch;
          }
          final count = _pruneAndCountListeners();
          state = state.copyWith(listenerCount: count);
          unawaited(_pushHostState());
        } else if (kind == 'jam_bye') {
          final did = (row['device_id'] ?? '').toString();
          _guestHeartbeats.remove(did);
          final count = _pruneAndCountListeners();
          state = state.copyWith(listenerCount: count);
          unawaited(_pushHostState());
        }
        return;
      }

      if (kind == 'jam_ended') {
        leaveJam();
        return;
      }
      if (kind == 'jam_hello' || kind == 'jam_bye') return;

      final listenerCount = (row['listener_count'] as num?)?.toInt();

      final cloud = ref.read(cloudSyncProvider);
      SongItem? song;
      if (row['song_json'] is Map<String, dynamic>) {
        final parsed = cloud.decodeSongFromCloud(row['song_json'] as Map<String, dynamic>);
        if (parsed.id.isNotEmpty) song = parsed;
      }
      final queue = <SongItem>[];
      if (row['queue_json'] is List) {
        for (final item in (row['queue_json'] as List).whereType<Map<String, dynamic>>()) {
          final s = cloud.decodeSongFromCloud(item);
          if (s.id.isNotEmpty) queue.add(s);
        }
      }
      final snap = JamRoomSnapshot(
        hostDeviceId: (row['active_device_id'] ?? '').toString(),
        hostName: (row['active_device_name'] ?? 'Jam Host').toString(),
        hostPlatform: (row['active_platform'] ?? 'desktop').toString(),
        song: song,
        queue: queue,
        queueIndex: (row['queue_index'] as num?)?.toInt() ?? 0,
        positionMs: (row['position_ms'] as num?)?.toInt() ?? 0,
        isPlaying: row['is_playing'] == true,
        updatedAt: (row['updated_at'] as num?)?.toInt() ?? 0,
      );
      // Realtime WS arrives in ~70ms — apply positionMs directly for zero clock-skew drift!
      final targetPosMs = snap.positionMs + (snap.isPlaying ? 70 : 0);
      state = state.copyWith(
        hostName: snap.hostName,
        syncedSong: snap.song,
        clearSong: snap.song == null,
        isPlaying: snap.isPlaying,
        positionMs: targetPosMs,
        lastSyncAtMs: _serverNowMs,
        listenerCount: listenerCount != null && listenerCount > 0 ? listenerCount : state.listenerCount,
        clearError: true,
      );
      unawaited(_applyGuestPlayback(snap, targetPosMs));
    } catch (_) {}
  }

  void _stopTimers() {
    _syncTimer?.cancel();
    _syncTimer = null;
    _pushDebounce?.cancel();
    _pushDebounce = null;
  }

  void _scheduleHostPush() {
    _pushDebounce?.cancel();
    _pushDebounce = Timer(const Duration(milliseconds: 50), () {
      if (state.isActive && state.isHost) {
        unawaited(_pushHostState());
      }
    });
  }

  Future<bool> _pushHostState() async {
    final code = state.roomCode;
    if (code == null || !state.isHost || _busy) return false;
    final creds = _supabaseCreds();
    if (creds == null) return false;
    _busy = true;
    try {
      final (url, key) = creds;
      final cloud = ref.read(cloudSyncProvider);
      final player = ref.read(playerProvider);
      final hostName = state.hostName.isNotEmpty ? state.hostName : _myHostName();
      final nowMs = _serverNowMs;
      final cur = player.current;
      final sliceQueue = player.queue.take(20).map(cloud.encodeSongForCloud).toList();
      // Instant ~70ms Realtime WS broadcast to all guests
      final listenerCount = _pruneAndCountListeners();
      _broadcastWs({
        'active_device_id': _myDeviceId(),
        'active_device_name': hostName,
        'active_platform': _platform,
        if (cur != null) 'song_json': cloud.encodeSongForCloud(cur),
        'queue_json': sliceQueue,
        'queue_index': player.index.clamp(0, math.max(0, sliceQueue.length - 1)),
        'position_ms': player.position.inMilliseconds,
        'is_playing': player.playing,
        'updated_at': nowMs,
        'listener_count': listenerCount,
      });
      final ok = await JamService.upsertRoom(
        client: _http,
        url: url,
        anonKey: key,
        code: code,
        hostDeviceId: _myDeviceId(),
        hostName: hostName,
        platform: _platform,
        cloud: cloud,
        player: player,
        serverNowMs: nowMs,
      );
      if (ok && state.roomCode == code) {
        state = state.copyWith(
          syncedSong: player.current,
          clearSong: player.current == null,
          isPlaying: player.playing,
          positionMs: player.position.inMilliseconds,
          lastSyncAtMs: DateTime.now().millisecondsSinceEpoch,
          listenerCount: listenerCount,
          clearError: true,
        );
      }
      return ok;
    } catch (_) {
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<bool> _pollGuestState({bool initialJoin = false}) async {
    final code = state.roomCode;
    if (code == null || state.isHost || _busy) return false;
    final creds = _supabaseCreds();
    if (creds == null) return false;
    _busy = true;
    try {
      final (url, key) = creds;
      final cloud = ref.read(cloudSyncProvider);
      final snap = await JamService.fetchRoom(
        client: _http,
        url: url,
        anonKey: key,
        code: code,
        cloud: cloud,
      );
      if (snap == null) {
        if (initialJoin) {
          state = const JamState(error: 'No active Jam room found.');
        } else {
          leaveJam();
        }
        return false;
      }
      if (state.roomCode != code) return false;

      final nowMs = _serverNowMs;
      final targetPosMs = snap.estimatedLivePositionMs(nowMs);
      state = state.copyWith(
        hostName: snap.hostName,
        syncedSong: snap.song,
        clearSong: snap.song == null,
        isPlaying: snap.isPlaying,
        positionMs: targetPosMs,
        lastSyncAtMs: nowMs,
        clearError: true,
      );

      await _applyGuestPlayback(snap, targetPosMs);
      return true;
    } catch (_) {
      return false;
    } finally {
      _busy = false;
    }
  }

  Future<void> _applyGuestPlayback(JamRoomSnapshot snap, int targetPosMs) async {
    if (_applyingGuestSync) return;
    final hostSong = snap.song;
    if (hostSong == null || hostSong.id.isEmpty) return;

    _applyingGuestSync = true;
    try {
      final player = ref.read(playerProvider);
      final sameSong = player.current?.id == hostSong.id;

      if (!sameSong) {
        if (_loadingSongId == hostSong.id) return;
        _loadingSongId = hostSong.id;
        final songs = snap.queue.isNotEmpty ? snap.queue : [hostSong];
        var idx = songs.indexWhere((s) => s.id == hostSong.id);
        if (idx < 0) {
          idx = 0;
        }
        await cadenzaAudioHandler.playSongs(songs, idx);
        if (targetPosMs > 1200) {
          await Future<void>.delayed(const Duration(milliseconds: 450));
          await cadenzaAudioHandler.seekLocal(Duration(milliseconds: targetPosMs + 450));
        }
        if (snap.isPlaying) {
          await cadenzaAudioHandler.playLocal();
        } else {
          await cadenzaAudioHandler.pauseLocal();
        }
        _loadingSongId = null;
        return;
      }

      // Same song: sync play/pause state
      if (snap.isPlaying && !player.playing) {
        await cadenzaAudioHandler.playLocal();
      } else if (!snap.isPlaying && player.playing) {
        await cadenzaAudioHandler.pauseLocal();
      }

      // Same song: correct timestamp if drift exceeds 3.5s
      final localPosMs = player.position.inMilliseconds;
      final driftMs = (targetPosMs - localPosMs).abs();
      if (driftMs > _driftThresholdMs) {
        await cadenzaAudioHandler.seekLocal(
          Duration(milliseconds: targetPosMs.clamp(0, 99999999)),
        );
      }
    } catch (_) {
      _loadingSongId = null;
    } finally {
      _applyingGuestSync = false;
    }
  }
}

final jamProvider = NotifierProvider<JamController, JamState>(
  JamController.new,
);
