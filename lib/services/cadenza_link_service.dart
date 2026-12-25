import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';

class CadenzaLinkState {
  final String hostIp;
  final int port;
  final bool connected;
  final String statusText;

  const CadenzaLinkState({
    this.hostIp = '',
    this.port = 47801,
    this.connected = false,
    this.statusText = 'Not paired',
  });

  CadenzaLinkState copyWith({
    String? hostIp,
    int? port,
    bool? connected,
    String? statusText,
  }) =>
      CadenzaLinkState(
        hostIp: hostIp ?? this.hostIp,
        port: port ?? this.port,
        connected: connected ?? this.connected,
        statusText: statusText ?? this.statusText,
      );
}

class CadenzaLinkController extends Notifier<CadenzaLinkState> {
  final http.Client _http = http.Client();

  @override
  CadenzaLinkState build() {
    _load();
    return const CadenzaLinkState();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final ip = p.getString('link_host_ip') ?? '';
    if (ip.isNotEmpty) {
      state = state.copyWith(hostIp: ip, statusText: 'Saved PC · $ip:47801');
    }
  }

  Future<bool> connect(String ip) async {
    final clean = ip.trim();
    if (clean.isEmpty) return false;
    final p = await SharedPreferences.getInstance();
    await p.setString('link_host_ip', clean);
    try {
      final resp = await _http
          .get(Uri.parse('http://$clean:${state.port}/ping'))
          .timeout(const Duration(seconds: 4));
      final ok = resp.statusCode >= 200 && resp.statusCode < 500;
      state = state.copyWith(
        hostIp: clean,
        connected: ok,
        statusText: ok ? 'Connected to Cadenza PC ($clean)' : 'PC unreachable',
      );
      return ok;
    } catch (_) {
      state = state.copyWith(
        hostIp: clean,
        connected: false,
        statusText: 'Could not reach $clean:${state.port}',
      );
      return false;
    }
  }

  Future<bool> sendCommand(String command, {SongItem? song}) async {
    if (state.hostIp.isEmpty) return false;
    try {
      final resp = await _http
          .post(
            Uri.parse('http://${state.hostIp}:${state.port}/command'),
            headers: const {'Content-Type': 'application/json'},
            body: jsonEncode({
              'command': command,
              if (song != null)
                'song': {
                  'id': song.id,
                  'title': song.title,
                  'artist': song.artist,
                  'thumbnail': song.thumbnail,
                },
            }),
          )
          .timeout(const Duration(seconds: 4));
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}

final cadenzaLinkProvider = NotifierProvider<CadenzaLinkController, CadenzaLinkState>(
  CadenzaLinkController.new,
);
