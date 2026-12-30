import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/song.dart';
import 'account_service.dart';
import 'innertube_service.dart';

const int kCadenzaDiscordAppId = 1584181067437580381;

class DiscordState {
  final int status; // 0 = disconnected, 1 = connecting, 2 = connected
  final bool enabled;
  final bool hideWhenPaused;
  final bool showButtons;
  final int activityType; // 2 = Listening, 0 = Playing
  final String topLineTemplate;
  final String secondLineTemplate;
  final String coverHoverTemplate;
  final String customAppId;
  final bool authorizing;
  final bool hasTokens;
  final String? discordId;
  final String? displayName;
  final String? username;
  final String? avatarUrl;
  final String? bannerUrl;
  final int? bannerColor;
  final String? cadenzaId;
  final String? lastError;

  const DiscordState({
    this.status = 0,
    this.enabled = true,
    this.hideWhenPaused = false,
    this.showButtons = true,
    this.activityType = 2,
    this.topLineTemplate = '{name}',
    this.secondLineTemplate = '{artist}',
    this.coverHoverTemplate = '{album}',
    this.customAppId = '',
    this.authorizing = false,
    this.hasTokens = false,
    this.discordId,
    this.displayName,
    this.username,
    this.avatarUrl,
    this.bannerUrl,
    this.bannerColor,
    this.cadenzaId,
    this.lastError,
  });

  bool get isConnected => enabled && status == 2;
  String get hubSubtitle => isConnected
      ? 'Discord RPC Connected'
      : (hasTokens ? 'Authorized · Connecting…' : 'Not Connected');

  int get effectiveAppId => int.tryParse(customAppId.trim()) ?? kCadenzaDiscordAppId;

  String formatTemplate(String template, SongItem? song) {
    final name = song?.title ?? 'Song name';
    final artist = song?.artist ?? 'Artist';
    final album = (song?.album != null && song!.album!.isNotEmpty) ? song.album! : 'Cadenza';
    return template
        .replaceAll('{name}', name)
        .replaceAll('{artist}', artist)
        .replaceAll('{album}', album)
        .replaceAll('{app}', 'Cadenza');
  }

  DiscordState copyWith({
    int? status,
    bool? enabled,
    bool? hideWhenPaused,
    bool? showButtons,
    int? activityType,
    String? topLineTemplate,
    String? secondLineTemplate,
    String? coverHoverTemplate,
    String? customAppId,
    bool? authorizing,
    bool? hasTokens,
    String? discordId,
    String? displayName,
    String? username,
    String? avatarUrl,
    String? bannerUrl,
    int? bannerColor,
    String? cadenzaId,
    String? lastError,
    bool clearError = false,
    bool clearAccount = false,
  }) =>
      DiscordState(
        status: status ?? this.status,
        enabled: enabled ?? this.enabled,
        hideWhenPaused: hideWhenPaused ?? this.hideWhenPaused,
        showButtons: showButtons ?? this.showButtons,
        activityType: activityType ?? this.activityType,
        topLineTemplate: topLineTemplate ?? this.topLineTemplate,
        secondLineTemplate: secondLineTemplate ?? this.secondLineTemplate,
        coverHoverTemplate: coverHoverTemplate ?? this.coverHoverTemplate,
        customAppId: customAppId ?? this.customAppId,
        authorizing: authorizing ?? this.authorizing,
        hasTokens: hasTokens ?? this.hasTokens,
        discordId: clearAccount ? null : (discordId ?? this.discordId),
        displayName: clearAccount ? null : (displayName ?? this.displayName),
        username: clearAccount ? null : (username ?? this.username),
        avatarUrl: clearAccount ? null : (avatarUrl ?? this.avatarUrl),
        bannerUrl: clearAccount ? null : (bannerUrl ?? this.bannerUrl),
        bannerColor: clearAccount ? null : (bannerColor ?? this.bannerColor),
        cadenzaId: clearAccount ? null : (cadenzaId ?? this.cadenzaId),
        lastError: clearError ? null : (lastError ?? this.lastError),
      );
}

class DiscordRpcController extends Notifier<DiscordState> {
  static const _channel = MethodChannel('com.cxshcolu.cadenza/discord_social');
  final AccountService _account = AccountService();
  final InnerTubeService _yt = InnerTubeService();
  final Map<String, String> _artistAvatarCache = <String, String>{};
  final Set<String> _artistAvatarInFlight = <String>{};
  String? _lastPresenceKey;

  @override
  DiscordState build() {
    if (Platform.isAndroid) {
      _channel.setMethodCallHandler(_onNativeCall);
    }
    _restoreSaved();
    return const DiscordState();
  }

  Future<void> _restoreSaved() async {
    final prefs = await SharedPreferences.getInstance();
    final enabled = prefs.getBool('dc_enabled') ?? true;
    final hidePaused = prefs.getBool('dc_hide_paused') ?? false;
    final showButtons = prefs.getBool('dc_show_buttons') ?? true;
    final activityType = prefs.getInt('dc_activity_type') ?? 2;
    final topLine = prefs.getString('dc_top_line') ?? '{name}';
    final secondLine = prefs.getString('dc_second_line') ?? '{artist}';
    final coverHover = prefs.getString('dc_cover_hover') ?? '{album}';
    final customAppId = prefs.getString('dc_custom_app_id') ?? '';
    final access = prefs.getString('dc_access') ?? '';
    final refresh = prefs.getString('dc_refresh') ?? '';
    final hasTok = access.isNotEmpty || refresh.isNotEmpty;

    state = state.copyWith(
      enabled: enabled,
      hideWhenPaused: hidePaused,
      showButtons: showButtons,
      activityType: activityType,
      topLineTemplate: topLine,
      secondLineTemplate: secondLine,
      coverHoverTemplate: coverHover,
      customAppId: customAppId,
      hasTokens: hasTok,
      discordId: prefs.getString('dc_id'),
      displayName: prefs.getString('dc_display'),
      username: prefs.getString('dc_user'),
      avatarUrl: prefs.getString('dc_avatar'),
      bannerUrl: prefs.getString('dc_banner'),
      bannerColor: prefs.getInt('dc_banner_color'),
      cadenzaId: prefs.getString('cadenza_id'),
    );

    if (access.isNotEmpty) {
      _refreshProfileFromToken(access);
    }

    if (Platform.isAndroid && enabled && hasTok) {
      try {
        await _channel.invokeMethod('restore', {
          'appId': state.effectiveAppId,
          'access': access,
          'refresh': refresh,
        });
      } catch (_) {}
    }
  }

  Future<void> _refreshProfileFromToken(String accessToken) async {
    final profile = await _account.fetchDiscordProfile(accessToken);
    if (profile == null) return;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dc_id', profile.id);
    await prefs.setString('dc_display', profile.displayName);
    await prefs.setString('dc_user', profile.username);
    if (profile.avatarUrl != null) {
      await prefs.setString('dc_avatar', profile.avatarUrl!);
    }
    if (profile.bannerUrl != null) {
      await prefs.setString('dc_banner', profile.bannerUrl!);
    }
    if (profile.bannerColor != null) {
      await prefs.setInt('dc_banner_color', profile.bannerColor!);
    }
    final cid = await _account.resolveCadenzaId(
      provider: 'discord',
      providerUserId: profile.id,
      customUrl: prefs.getString('sb_url'),
      customAnonKey: prefs.getString('sb_key'),
    );
    if (cid != null) await prefs.setString('cadenza_id', cid);
    state = state.copyWith(
      discordId: profile.id,
      displayName: profile.displayName,
      username: profile.username,
      avatarUrl: profile.avatarUrl,
      bannerUrl: profile.bannerUrl,
      bannerColor: profile.bannerColor,
      cadenzaId: cid ?? state.cadenzaId,
    );
  }

  Future<dynamic> _onNativeCall(MethodCall call) async {
    if (call.method != 'event') return;
    final map = Map<String, dynamic>.from(call.arguments as Map);
    final kind = (map['kind'] ?? '').toString();
    final a = (map['a'] ?? '').toString();
    final b = (map['b'] ?? '').toString();

    switch (kind) {
      case 'status':
        final code = int.tryParse(a) ?? 0;
        state = state.copyWith(
          status: code,
          authorizing: code == 1 && state.authorizing,
          clearError: code == 2,
        );
        break;
      case 'tokens':
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('dc_access', a);
        if (b.isNotEmpty) await prefs.setString('dc_refresh', b);
        state = state.copyWith(hasTokens: true, authorizing: false, clearError: true);
        await _refreshProfileFromToken(a);
        break;
      case 'error':
        state = state.copyWith(authorizing: false, status: 0, lastError: a);
        break;
      case 'disconnected':
        state = state.copyWith(status: 0, authorizing: false, hasTokens: false);
        break;
    }
  }

  Future<void> authorize() async {
    if (!Platform.isAndroid) {
      state = state.copyWith(lastError: 'Discord Social SDK is currently configured for Android.');
      return;
    }
    state = state.copyWith(authorizing: true, clearError: true);
    try {
      await _channel.invokeMethod('authorize', {'appId': state.effectiveAppId});
    } catch (e) {
      state = state.copyWith(authorizing: false, lastError: e.toString());
    }
  }

  Future<void> disconnect() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('dc_access');
    await prefs.remove('dc_refresh');
    await prefs.remove('dc_id');
    await prefs.remove('dc_display');
    await prefs.remove('dc_user');
    await prefs.remove('dc_avatar');
    await prefs.remove('dc_banner');
    await prefs.remove('dc_banner_color');
    state = state.copyWith(
      status: 0,
      authorizing: false,
      hasTokens: false,
      clearAccount: true,
      clearError: true,
    );
    if (Platform.isAndroid) {
      try {
        await _channel.invokeMethod('disconnect', {'appId': state.effectiveAppId});
      } catch (_) {}
    }
  }

  Future<void> setEnabled(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dc_enabled', v);
    state = state.copyWith(enabled: v);
    if (!v && Platform.isAndroid) {
      try {
        await _channel.invokeMethod('clearPresence');
      } catch (_) {}
    }
  }

  Future<void> setHideWhenPaused(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dc_hide_paused', v);
    state = state.copyWith(hideWhenPaused: v);
    _lastPresenceKey = null;
  }

  Future<void> setShowButtons(bool v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('dc_show_buttons', v);
    state = state.copyWith(showButtons: v);
    _lastPresenceKey = null;
  }

  Future<void> setActivityType(int type) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('dc_activity_type', type);
    state = state.copyWith(activityType: type);
    _lastPresenceKey = null;
  }

  Future<void> setTopLineTemplate(String v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dc_top_line', v);
    state = state.copyWith(topLineTemplate: v);
    _lastPresenceKey = null;
  }

  Future<void> setSecondLineTemplate(String v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dc_second_line', v);
    state = state.copyWith(secondLineTemplate: v);
    _lastPresenceKey = null;
  }

  Future<void> setCoverHoverTemplate(String v) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('dc_cover_hover', v);
    state = state.copyWith(coverHoverTemplate: v);
    _lastPresenceKey = null;
  }

  Future<void> setCustomAppId(String v) async {
    final prefs = await SharedPreferences.getInstance();
    final clean = v.trim();
    await prefs.setString('dc_custom_app_id', clean);
    state = state.copyWith(customAppId: clean);
  }

  String _leadArtistName(SongItem song) {
    final raw = song.artist.trim();
    if (raw.isEmpty) return '';
    return raw.split(RegExp(r'\s*(?:,|&|feat\.?|ft\.?|x)\s*', caseSensitive: false)).first.trim();
  }

  Future<void> _fetchArtistAvatarAndRefresh({
    required SongItem song,
    required bool playing,
    required Duration position,
    required Duration duration,
  }) async {
    final lead = _leadArtistName(song);
    final cacheKey = (song.artistId != null && song.artistId!.isNotEmpty)
        ? song.artistId!
        : lead.toLowerCase();
    if (cacheKey.isEmpty || _artistAvatarCache.containsKey(cacheKey) || _artistAvatarInFlight.contains(cacheKey)) {
      return;
    }
    _artistAvatarInFlight.add(cacheKey);
    try {
      String avatar = '';
      if (song.artistId != null && song.artistId!.isNotEmpty) {
        try {
          final data = await _yt.fetchArtist(song.artistId!);
          if (data.thumbnail.isNotEmpty) avatar = data.thumbnail;
        } catch (_) {}
      }
      if (avatar.isEmpty && lead.isNotEmpty) {
        try {
          final res = await _yt.search(lead, filter: 'artists');
          final match = res.where((it) => it.thumbnail.isNotEmpty).firstOrNull;
          if (match != null) avatar = match.thumbnail;
        } catch (_) {}
      }
      _artistAvatarCache[cacheKey] = avatar;
      if (avatar.isNotEmpty) {
        // Force a clean re-push now that the circular artist avatar is ready
        _lastPresenceKey = null;
        await syncTrack(song: song, playing: playing, position: position, duration: duration);
      }
    } finally {
      _artistAvatarInFlight.remove(cacheKey);
    }
  }

  Future<void> syncTrack({
    required SongItem? song,
    required bool playing,
    required Duration position,
    required Duration duration,
  }) async {
    if (!Platform.isAndroid || !state.enabled || state.status != 2) return;
    if (song == null || (!playing && state.hideWhenPaused)) {
      if (_lastPresenceKey != 'clear') {
        _lastPresenceKey = 'clear';
        try {
          await _channel.invokeMethod('clearPresence');
        } catch (_) {}
      }
      return;
    }

    final topLine = state.formatTemplate(state.topLineTemplate, song);
    final rawSecond = state.formatTemplate(state.secondLineTemplate, song);
    final secondLine = playing ? rawSecond : 'Paused · $rawSecond';
    final hoverText = state.formatTemplate(state.coverHoverTemplate, song);

    final leadArtist = _leadArtistName(song);
    final avatarKey = (song.artistId != null && song.artistId!.isNotEmpty)
        ? song.artistId!
        : leadArtist.toLowerCase();
    final smallImage = _artistAvatarCache[avatarKey] ?? '';
    if (smallImage.isEmpty && avatarKey.isNotEmpty && !_artistAvatarCache.containsKey(avatarKey)) {
      _fetchArtistAvatarAndRefresh(
        song: song,
        playing: playing,
        position: position,
        duration: duration,
      );
    }

    final key = '${song.id}|$playing|${state.activityType}|$topLine|$secondLine|$hoverText|$smallImage';
    if (_lastPresenceKey == key) return;
    _lastPresenceKey = key;

    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final startMs = playing ? (nowMs - position.inMilliseconds).clamp(0, nowMs) : 0;
    final endMs = (playing && duration.inMilliseconds > 0)
        ? startMs + duration.inMilliseconds
        : 0;

    try {
      await _channel.invokeMethod('updatePresence', {
        'title': topLine,
        'artist': secondLine,
        'album': hoverText,
        'cover': song.thumbnail,
        'smallImage': smallImage,
        'smallText': leadArtist,
        'startMs': startMs,
        'endMs': endMs,
        'activityType': state.activityType,
      });
    } catch (_) {}
  }
}

final discordRpcProvider = NotifierProvider<DiscordRpcController, DiscordState>(
  DiscordRpcController.new,
);
