import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/account_service.dart';
import '../services/discord_rpc_service.dart';

const _oauthChannel = MethodChannel('com.cxshcolu.cadenza/oauth');

class AccountState {
  final String? registeredId; // e.g. CD-1
  final String guestId; // e.g. GCD-1 or local guest
  final String memberSince;
  final String? customAvatarPath;
  final String? customBannerPath;

  // Discord binding
  final bool discordBound;
  final String? discordId;
  final String? discordUsername;
  final String? discordDisplayName;
  final String? discordAvatarUrl;
  final String? discordBannerUrl;
  final int? discordBannerColor;

  // Google (Gmail) binding
  final bool googleBound;
  final String? googleId;
  final String? googleName;
  final String? googleEmail;
  final String? googleAvatarUrl;
  final bool googleWaiting;

  // Optional custom Supabase config (falls back to --dart-define env)
  final String supabaseUrl;
  final String supabaseAnonKey;

  final String? lastNotice;

  const AccountState({
    this.registeredId,
    this.guestId = 'GCD-1',
    this.memberSince = 'Dec 2026',
    this.customAvatarPath,
    this.customBannerPath,
    this.discordBound = false,
    this.discordId,
    this.discordUsername,
    this.discordDisplayName,
    this.discordAvatarUrl,
    this.discordBannerUrl,
    this.discordBannerColor,
    this.googleBound = false,
    this.googleId,
    this.googleName,
    this.googleEmail,
    this.googleAvatarUrl,
    this.googleWaiting = false,
    this.supabaseUrl = '',
    this.supabaseAnonKey = '',
    this.lastNotice,
  });

  bool get isSignedIn => discordBound || googleBound;
  String get activeCadenzaId => isSignedIn
      ? ((registeredId != null && registeredId!.isNotEmpty) ? registeredId! : 'CD-1')
      : guestId;

  AccountState copyWith({
    String? registeredId,
    bool clearRegisteredId = false,
    String? guestId,
    String? memberSince,
    String? customAvatarPath,
    bool clearAvatar = false,
    String? customBannerPath,
    bool clearBanner = false,
    bool? discordBound,
    String? discordId,
    String? discordUsername,
    String? discordDisplayName,
    String? discordAvatarUrl,
    String? discordBannerUrl,
    int? discordBannerColor,
    bool clearDiscord = false,
    bool? googleBound,
    String? googleId,
    String? googleName,
    String? googleEmail,
    String? googleAvatarUrl,
    bool clearGoogle = false,
    bool? googleWaiting,
    String? supabaseUrl,
    String? supabaseAnonKey,
    String? lastNotice,
  }) =>
      AccountState(
        registeredId: clearRegisteredId ? null : (registeredId ?? this.registeredId),
        guestId: guestId ?? this.guestId,
        memberSince: memberSince ?? this.memberSince,
        customAvatarPath: clearAvatar ? null : (customAvatarPath ?? this.customAvatarPath),
        customBannerPath: clearBanner ? null : (customBannerPath ?? this.customBannerPath),
        discordBound: clearDiscord ? false : (discordBound ?? this.discordBound),
        discordId: clearDiscord ? null : (discordId ?? this.discordId),
        discordUsername: clearDiscord ? null : (discordUsername ?? this.discordUsername),
        discordDisplayName: clearDiscord ? null : (discordDisplayName ?? this.discordDisplayName),
        discordAvatarUrl: clearDiscord ? null : (discordAvatarUrl ?? this.discordAvatarUrl),
        discordBannerUrl: clearDiscord ? null : (discordBannerUrl ?? this.discordBannerUrl),
        discordBannerColor: clearDiscord ? null : (discordBannerColor ?? this.discordBannerColor),
        googleBound: clearGoogle ? false : (googleBound ?? this.googleBound),
        googleId: clearGoogle ? null : (googleId ?? this.googleId),
        googleName: clearGoogle ? null : (googleName ?? this.googleName),
        googleEmail: clearGoogle ? null : (googleEmail ?? this.googleEmail),
        googleAvatarUrl: clearGoogle ? null : (googleAvatarUrl ?? this.googleAvatarUrl),
        googleWaiting: googleWaiting ?? this.googleWaiting,
        supabaseUrl: supabaseUrl ?? this.supabaseUrl,
        supabaseAnonKey: supabaseAnonKey ?? this.supabaseAnonKey,
        lastNotice: lastNotice,
      );
}

class AccountController extends Notifier<AccountState> {
  final AccountService _svc = AccountService();
  String _pendingProvider = 'google';
  HttpServer? _localOAuthServer;

  @override
  AccountState build() {
    _oauthChannel.setMethodCallHandler(_onOAuthMethod);
    // Reactively sync whenever Discord Social SDK signs in or refreshes profile/banner
    ref.listen<DiscordState>(discordRpcProvider, (prev, next) {
      final hasProfile = (next.discordId != null && next.discordId!.isNotEmpty) ||
          (next.username != null && next.username!.isNotEmpty);
      if ((next.hasTokens || next.isConnected) && hasProfile) {
        final changed = !state.discordBound ||
            state.discordId != next.discordId ||
            state.discordAvatarUrl != next.avatarUrl ||
            state.discordBannerUrl != next.bannerUrl ||
            state.discordBannerColor != next.bannerColor ||
            (next.cadenzaId != null && next.cadenzaId != state.registeredId);
        if (changed) {
          syncDiscordAccount(
            discordId: next.discordId ?? next.username ?? 'discord',
            username: next.username ?? '',
            displayName: next.displayName ?? next.username ?? '',
            avatarUrl: next.avatarUrl,
            bannerUrl: next.bannerUrl,
            bannerColor: next.bannerColor,
            cadenzaId: next.cadenzaId,
          );
        }
      }
    });
    _load();
    return const AccountState();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    var since = p.getString('acc_member_since');
    if (since == null || since.isEmpty) {
      final now = DateTime.now();
      const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      since = '${months[now.month - 1]} ${now.day}, ${now.year}';
      await p.setString('acc_member_since', since);
    }

    final savedGuest = p.getString('acc_guest_id');
    final guestId = (savedGuest != null && savedGuest.startsWith('GCD-')) ? savedGuest : 'GCD-1';
    if (savedGuest != guestId) {
      await p.setString('acc_guest_id', guestId);
    }

    state = AccountState(
      registeredId: p.getString('acc_registered_id'),
      guestId: guestId,
      memberSince: since,
      customAvatarPath: p.getString('acc_avatar_path'),
      customBannerPath: p.getString('acc_banner_path'),
      discordBound: p.getBool('acc_dc_bound') ?? false,
      discordId: p.getString('acc_dc_id'),
      discordUsername: p.getString('acc_dc_user'),
      discordDisplayName: p.getString('acc_dc_name'),
      discordAvatarUrl: p.getString('acc_dc_avatar'),
      discordBannerUrl: p.getString('acc_dc_banner'),
      discordBannerColor: p.getInt('acc_dc_banner_color'),
      googleBound: p.getBool('acc_g_bound') ?? false,
      googleId: p.getString('acc_g_id'),
      googleName: p.getString('acc_g_name'),
      googleEmail: p.getString('acc_g_email'),
      googleAvatarUrl: p.getString('acc_g_avatar'),
      supabaseUrl: p.getString('sb_url') ?? '',
      supabaseAnonKey: p.getString('sb_key') ?? '',
    );

    // Sync any existing Discord Social SDK connection (even if cadenzaId hasn't resolved yet)
    final dc = ref.read(discordRpcProvider);
    if ((dc.isConnected || dc.hasTokens) &&
        ((dc.discordId != null && dc.discordId!.isNotEmpty) ||
            (dc.username != null && dc.username!.isNotEmpty)) &&
        (!state.discordBound || state.discordBannerUrl != dc.bannerUrl)) {
      await syncDiscordAccount(
        discordId: dc.discordId ?? dc.username ?? 'discord',
        username: dc.username ?? '',
        displayName: dc.displayName ?? dc.username ?? '',
        avatarUrl: dc.avatarUrl,
        bannerUrl: dc.bannerUrl,
        bannerColor: dc.bannerColor,
        cadenzaId: dc.cadenzaId,
      );
    }

    // Sync real "Member since" date from Supabase if already signed in
    if (state.registeredId != null && state.registeredId!.startsWith('CD-')) {
      unawaited(_syncMemberSince(state.registeredId!));
    }

    // Check if Android launched via an OAuth callback URI
    try {
      final initial = await _oauthChannel.invokeMethod<String>('getInitialUri');
      if (initial != null && initial.isNotEmpty) {
        await _handleOAuthCallback(initial);
      }
    } catch (_) {}
  }

  Future<dynamic> _onOAuthMethod(MethodCall call) async {
    if (call.method == 'callback' && call.arguments is String) {
      await _handleOAuthCallback(call.arguments as String);
    }
  }

  Future<void> _handleOAuthCallback(String rawUri) async {
    final uri = Uri.tryParse(rawUri);
    if (uri == null) return;
    // Supabase returns tokens in fragment (#access_token=...) or query (?access_token=...)
    final params = <String, String>{
      ...uri.queryParameters,
      if (uri.fragment.isNotEmpty) ...Uri.splitQueryString(uri.fragment),
    };
    if (params['done'] == '1') {
      return;
    }
    final token = params['access_token'];
    if (token == null || token.isEmpty) {
      state = state.copyWith(googleWaiting: false, lastNotice: 'Sign-in cancelled.');
      return;
    }

    final profile = await _svc.fetchSupabaseUser(
      accessToken: token,
      provider: _pendingProvider,
      customUrl: state.supabaseUrl,
      customAnonKey: state.supabaseAnonKey,
    );
    if (profile == null) {
      state = state.copyWith(googleWaiting: false, lastNotice: 'Could not read account profile.');
      return;
    }

    try {
      String? resolvedId;
      if (state.registeredId != null && state.registeredId!.isNotEmpty) {
        resolvedId = await _svc.bindProvider(
          userid: state.registeredId!,
          provider: profile.provider,
          providerUserId: profile.id,
          customUrl: state.supabaseUrl,
          customAnonKey: state.supabaseAnonKey,
        );
      } else {
        resolvedId = await _svc.resolveCadenzaId(
          provider: profile.provider,
          providerUserId: profile.id,
          customUrl: state.supabaseUrl,
          customAnonKey: state.supabaseAnonKey,
        );
      }

      final p = await SharedPreferences.getInstance();
      if (resolvedId != null && resolvedId.isNotEmpty) {
        await p.setString('acc_registered_id', resolvedId);
      }

      if (profile.provider == 'google') {
        await p.setBool('acc_g_bound', true);
        await p.setString('acc_g_id', profile.id);
        await p.setString('acc_g_name', profile.displayName);
        if (profile.email != null) await p.setString('acc_g_email', profile.email!);
        if (profile.avatarUrl != null) await p.setString('acc_g_avatar', profile.avatarUrl!);
        state = state.copyWith(
          registeredId: resolvedId ?? state.registeredId,
          googleBound: true,
          googleId: profile.id,
          googleName: profile.displayName,
          googleEmail: profile.email,
          googleAvatarUrl: profile.avatarUrl,
          googleWaiting: false,
          lastNotice: 'Google bound to ${resolvedId ?? state.activeCadenzaId}!',
        );
      } else {
        await syncDiscordAccount(
          discordId: profile.id,
          username: profile.username ?? profile.displayName,
          displayName: profile.displayName,
          avatarUrl: profile.avatarUrl,
          cadenzaId: resolvedId,
        );
      }
    } catch (e) {
      state = state.copyWith(
        googleWaiting: false,
        lastNotice: e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  Future<bool> startGoogleBind() async {
    try {
      // If no direct Google OAuth client ID was baked into the build, use Supabase Google OAuth (redirects cleanly to cadenza://callback)
      if (AccountService.defaultGoogleClientId.trim().isEmpty) {
        final uri = _svc.buildOAuthAuthorizeUri(
          provider: 'google',
          customUrl: state.supabaseUrl,
        );
        if (uri == null) {
          state = state.copyWith(googleWaiting: false, lastNotice: 'Google sign-in is not configured.');
          return false;
        }
        _pendingProvider = 'google';
        state = state.copyWith(googleWaiting: true);
        return await launchUrl(uri, mode: LaunchMode.externalApplication);
      }

      await _localOAuthServer?.close(force: true);
      _localOAuthServer = null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      _localOAuthServer = server;
      final port = server.port;
      Timer(const Duration(minutes: 4), () {
        _localOAuthServer?.close(force: true);
        _localOAuthServer = null;
      });
      server.listen((req) async {
        final code = req.uri.queryParameters['code'];
        final res = req.response;
        res.headers.contentType = ContentType.html;
        res.write('''<!doctype html><html><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1"><title>Returning to Cadenza</title></head>
<body style="background:#0d0f14;color:#f4f6fb;font-family:system-ui,sans-serif;display:flex;align-items:center;justify-content:center;height:100vh;margin:0;padding:24px;box-sizing:border-box">
<div style="text-align:center;max-width:320px">
<h2 style="margin:0 0 8px">Signed in to Cadenza</h2>
<p style="color:#9aa3b2;font-size:14px;margin:0 0 22px">Returning you to the app…</p>
<a id="openBtn" href="cadenza://callback?done=1" style="display:inline-block;background:#fff;color:#000;font-weight:800;text-decoration:none;padding:12px 24px;border-radius:12px">Return to Cadenza</a>
</div>
<script>
setTimeout(function(){ window.location.replace("cadenza://callback?done=1"); }, 120);
</script></body></html>''');
        await res.close();
        Future<void>.delayed(const Duration(seconds: 2), () {
          _localOAuthServer?.close(force: true);
          _localOAuthServer = null;
        });

        if (code != null && code.isNotEmpty) {
          await _completeDirectGoogleBind(code, port);
        } else {
          state = state.copyWith(googleWaiting: false, lastNotice: 'Google sign-in cancelled.');
        }
      }, onError: (_) {});

      _pendingProvider = 'google';
      state = state.copyWith(googleWaiting: true);
      final uri = _svc.buildDirectGoogleAuthUri(port);
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      state = state.copyWith(googleWaiting: false, lastNotice: 'Could not start Google sign-in.');
      return false;
    }
  }

  Future<void> _completeDirectGoogleBind(String code, int port) async {
    final profile = await _svc.exchangeGoogleAuthCode(code: code, loopbackPort: port);
    if (profile == null) {
      state = state.copyWith(googleWaiting: false, lastNotice: 'Could not verify Google account.');
      return;
    }
    try {
      String? resolvedId;
      if (state.registeredId != null && state.registeredId!.isNotEmpty) {
        resolvedId = await _svc.bindProvider(
          userid: state.registeredId!,
          provider: 'google',
          providerUserId: profile.id,
          customUrl: state.supabaseUrl,
          customAnonKey: state.supabaseAnonKey,
        );
      } else {
        resolvedId = await _svc.resolveCadenzaId(
          provider: 'google',
          providerUserId: profile.id,
          customUrl: state.supabaseUrl,
          customAnonKey: state.supabaseAnonKey,
        );
      }
      final p = await SharedPreferences.getInstance();
      if (resolvedId != null && resolvedId.isNotEmpty) {
        await p.setString('acc_registered_id', resolvedId);
      }
      await p.setBool('acc_g_bound', true);
      await p.setString('acc_g_id', profile.id);
      await p.setString('acc_g_name', profile.displayName);
      if (profile.email != null) await p.setString('acc_g_email', profile.email!);
      if (profile.avatarUrl != null) await p.setString('acc_g_avatar', profile.avatarUrl!);
      state = state.copyWith(
        registeredId: resolvedId ?? state.registeredId,
        googleBound: true,
        googleId: profile.id,
        googleName: profile.displayName,
        googleEmail: profile.email,
        googleAvatarUrl: profile.avatarUrl,
        googleWaiting: false,
        lastNotice: 'Google bound to ${resolvedId ?? state.activeCadenzaId}!',
      );
      final activeId = resolvedId ?? state.registeredId;
      if (activeId != null && activeId.startsWith('CD-')) {
        unawaited(_syncMemberSince(activeId));
      }
    } catch (e) {
      state = state.copyWith(
        googleWaiting: false,
        lastNotice: e.toString().replaceFirst('Exception: ', ''),
      );
    }
  }

  void cancelGoogleBind() {
    state = state.copyWith(googleWaiting: false);
  }

  Future<void> syncDiscordAccount({
    required String discordId,
    required String username,
    required String displayName,
    String? avatarUrl,
    String? bannerUrl,
    int? bannerColor,
    String? cadenzaId,
  }) async {
    final p = await SharedPreferences.getInstance();
    String? resolved = (cadenzaId != null && cadenzaId.isNotEmpty) ? cadenzaId : state.registeredId;
    if (resolved == null || resolved.isEmpty) {
      try {
        if (state.googleBound && state.registeredId != null && state.registeredId!.isNotEmpty) {
          resolved = await _svc.bindProvider(
            userid: state.registeredId!,
            provider: 'discord',
            providerUserId: discordId,
            customUrl: state.supabaseUrl,
            customAnonKey: state.supabaseAnonKey,
          );
        } else {
          resolved = await _svc.resolveCadenzaId(
            provider: 'discord',
            providerUserId: discordId,
            customUrl: state.supabaseUrl,
            customAnonKey: state.supabaseAnonKey,
          );
        }
      } catch (_) {}
    }
    resolved = (resolved != null && resolved.isNotEmpty) ? resolved : 'CD-1';

    await p.setBool('acc_dc_bound', true);
    await p.setString('acc_dc_id', discordId);
    await p.setString('acc_dc_user', username);
    await p.setString('acc_dc_name', displayName);
    if (avatarUrl != null) await p.setString('acc_dc_avatar', avatarUrl);
    if (bannerUrl != null) await p.setString('acc_dc_banner', bannerUrl);
    if (bannerColor != null) await p.setInt('acc_dc_banner_color', bannerColor);
    await p.setString('acc_registered_id', resolved);

    state = state.copyWith(
      registeredId: resolved,
      discordBound: true,
      discordId: discordId,
      discordUsername: username,
      discordDisplayName: displayName,
      discordAvatarUrl: avatarUrl,
      discordBannerUrl: bannerUrl,
      discordBannerColor: bannerColor,
      lastNotice: 'Discord bound to $resolved!',
    );
    unawaited(_syncMemberSince(resolved));
  }

  Future<void> _syncMemberSince(String cadenzaId) async {
    final since = await _svc.fetchMemberSince(
      userid: cadenzaId,
      customUrl: state.supabaseUrl,
      customAnonKey: state.supabaseAnonKey,
    );
    if (since != null && since.isNotEmpty && since != state.memberSince) {
      final p = await SharedPreferences.getInstance();
      await p.setString('acc_member_since', since);
      state = state.copyWith(memberSince: since);
    }
  }

  Future<void> unbindDiscord() async {
    final p = await SharedPreferences.getInstance();
    final rid = state.registeredId;
    if (state.googleBound) {
      if (rid != null && rid.isNotEmpty) {
        await _svc.unbindProvider(
          userid: rid,
          provider: 'discord',
          customUrl: state.supabaseUrl,
          customAnonKey: state.supabaseAnonKey,
        );
      }
      await p.setBool('acc_dc_bound', false);
      state = state.copyWith(clearDiscord: true, lastNotice: 'Discord unbound from your Cadenza ID.');
    } else {
      await signOut();
    }
  }

  Future<void> unbindGoogle() async {
    final p = await SharedPreferences.getInstance();
    final rid = state.registeredId;
    if (state.discordBound) {
      if (rid != null && rid.isNotEmpty) {
        await _svc.unbindProvider(
          userid: rid,
          provider: 'google',
          customUrl: state.supabaseUrl,
          customAnonKey: state.supabaseAnonKey,
        );
      }
      await p.setBool('acc_g_bound', false);
      state = state.copyWith(clearGoogle: true, lastNotice: 'Google unbound from your Cadenza ID.');
    } else {
      await signOut();
    }
  }

  Future<void> signOut() async {
    final p = await SharedPreferences.getInstance();
    await p.remove('acc_registered_id');
    await p.setBool('acc_dc_bound', false);
    await p.setBool('acc_g_bound', false);
    for (final k in const [
      'acc_dc_id',
      'acc_dc_user',
      'acc_dc_name',
      'acc_dc_avatar',
      'acc_dc_banner',
      'acc_dc_banner_color',
      'acc_g_id',
      'acc_g_name',
      'acc_g_email',
      'acc_g_avatar',
    ]) {
      await p.remove(k);
    }
    unawaited(ref.read(discordRpcProvider.notifier).disconnect());
    state = state.copyWith(
      clearRegisteredId: true,
      clearDiscord: true,
      clearGoogle: true,
      lastNotice: 'Signed out — switched back to your local Guest library.',
    );
  }

  Future<void> setCustomAvatar(String? path) async {
    final p = await SharedPreferences.getInstance();
    if (path == null || path.isEmpty) {
      await p.remove('acc_avatar_path');
      state = state.copyWith(clearAvatar: true);
    } else {
      await p.setString('acc_avatar_path', path);
      state = state.copyWith(customAvatarPath: path);
    }
  }

  Future<void> setCustomBanner(String? path) async {
    final p = await SharedPreferences.getInstance();
    if (path == null || path.isEmpty) {
      await p.remove('acc_banner_path');
      state = state.copyWith(clearBanner: true);
    } else {
      await p.setString('acc_banner_path', path);
      state = state.copyWith(customBannerPath: path);
    }
  }

  Future<void> saveSupabaseConfig(String url, String anonKey) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('sb_url', url.trim());
    await p.setString('sb_key', anonKey.trim());
    state = state.copyWith(supabaseUrl: url.trim(), supabaseAnonKey: anonKey.trim());
  }

  Future<bool> deleteMyTelemetry() {
    return _svc.deleteTelemetry(
      userid: state.activeCadenzaId,
      customUrl: state.supabaseUrl,
      customAnonKey: state.supabaseAnonKey,
    );
  }
}

final accountProvider = NotifierProvider<AccountController, AccountState>(
  AccountController.new,
);
