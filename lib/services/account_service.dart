import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;

class DiscordProfile {
  final String id;
  final String username;
  final String displayName;
  final String? avatarUrl;
  final String? bannerUrl;
  final int? bannerColor;

  const DiscordProfile({
    required this.id,
    required this.username,
    required this.displayName,
    this.avatarUrl,
    this.bannerUrl,
    this.bannerColor,
  });
}

class OAuthUserProfile {
  final String provider;
  final String id;
  final String displayName;
  final String? email;
  final String? username;
  final String? avatarUrl;

  const OAuthUserProfile({
    required this.provider,
    required this.id,
    required this.displayName,
    this.email,
    this.username,
    this.avatarUrl,
  });
}

class AccountService {
  static const defaultSupabaseUrl = String.fromEnvironment(
    'SUPABASE_URL',
    defaultValue: 'https://thukoekyxdviyxwtwlvw.supabase.co',
  );
  static const defaultSupabaseKey = String.fromEnvironment(
    'SUPABASE_ANON_KEY',
    defaultValue: 'sb_publishable_iOItuLYUXSVo52GAS2XLUA_NCbTIJ_v',
  );
  static const defaultGoogleClientId = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_ID',
    defaultValue: '',
  );
  static const defaultGoogleClientSecret = String.fromEnvironment(
    'GOOGLE_DESKTOP_CLIENT_SECRET',
    defaultValue: '',
  );
  static const mobileRedirectUri = 'cadenza://callback';

  final http.Client _http = http.Client();

  String _url(String? custom) =>
      (custom != null && custom.trim().isNotEmpty ? custom : defaultSupabaseUrl)
          .trim()
          .replaceAll(RegExp(r'/+$'), '');

  String _key(String? custom) =>
      (custom != null && custom.trim().isNotEmpty ? custom : defaultSupabaseKey).trim();

  String get _platform => Platform.isIOS ? 'ios' : 'android';

  Uri? buildOAuthAuthorizeUri({
    required String provider,
    String? customUrl,
  }) {
    final base = _url(customUrl);
    if (base.isEmpty) return null;
    return Uri.parse(
      '$base/auth/v1/authorize?provider=${Uri.encodeQueryComponent(provider)}'
      '&redirect_to=${Uri.encodeQueryComponent(mobileRedirectUri)}',
    );
  }

  Uri buildDirectGoogleAuthUri(int loopbackPort) {
    final redirect = 'http://127.0.0.1:$loopbackPort/callback';
    return Uri.https('accounts.google.com', '/o/oauth2/v2/auth', {
      'client_id': defaultGoogleClientId,
      'redirect_uri': redirect,
      'response_type': 'code',
      'scope': 'openid email profile',
      'access_type': 'offline',
      'prompt': 'select_account',
    });
  }

  Future<OAuthUserProfile?> exchangeGoogleAuthCode({
    required String code,
    required int loopbackPort,
  }) async {
    try {
      final redirect = 'http://127.0.0.1:$loopbackPort/callback';
      final tokenResp = await _http
          .post(
            Uri.parse('https://oauth2.googleapis.com/token'),
            headers: {'Content-Type': 'application/x-www-form-urlencoded'},
            body: {
              'code': code,
              'client_id': defaultGoogleClientId,
              'client_secret': defaultGoogleClientSecret,
              'redirect_uri': redirect,
              'grant_type': 'authorization_code',
            },
          )
          .timeout(const Duration(seconds: 15));
      if (tokenResp.statusCode != 200) return null;
      final tok = jsonDecode(tokenResp.body) as Map<String, dynamic>;
      final access = (tok['access_token'] ?? '').toString().trim();
      if (access.isEmpty) return null;

      final infoResp = await _http
          .get(
            Uri.parse('https://www.googleapis.com/oauth2/v3/userinfo'),
            headers: {'Authorization': 'Bearer $access'},
          )
          .timeout(const Duration(seconds: 12));
      if (infoResp.statusCode != 200) return null;
      final u = jsonDecode(infoResp.body) as Map<String, dynamic>;
      final sub = (u['sub'] ?? '').toString().trim();
      if (sub.isEmpty) return null;
      final name = (u['name'] ?? u['given_name'] ?? 'Listener').toString().trim();
      final email = u['email']?.toString().trim();
      final pic = u['picture']?.toString().trim();
      return OAuthUserProfile(
        provider: 'google',
        id: sub,
        displayName: name.isEmpty ? 'Listener' : name,
        email: email,
        avatarUrl: (pic != null && pic.isNotEmpty) ? pic : null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<DiscordProfile?> fetchDiscordProfile(String accessToken) async {
    if (accessToken.trim().isEmpty) return null;
    for (var attempt = 0; attempt < 4; attempt++) {
      try {
        final resp = await _http
            .get(
              Uri.parse('https://discord.com/api/v10/users/@me'),
              headers: {'Authorization': 'Bearer ${accessToken.trim()}'},
            )
            .timeout(const Duration(seconds: 12));
        if (resp.statusCode != 200) {
          if (attempt < 3) {
            await Future<void>.delayed(Duration(milliseconds: 450 * (attempt + 1)));
            continue;
          }
          return null;
        }
        final j = jsonDecode(resp.body) as Map<String, dynamic>;
        final id = (j['id'] ?? '').toString();
        if (id.isEmpty) return null;
        final username = (j['username'] ?? '').toString();
        final globalName = (j['global_name'] ?? '').toString();
        final avatar = (j['avatar'] ?? '').toString();
        final banner = (j['banner'] ?? '').toString();
        final accentColor = j['accent_color'] is int ? j['accent_color'] as int : null;

        final avatarUrl = avatar.isNotEmpty
            ? 'https://cdn.discordapp.com/avatars/$id/$avatar.${avatar.startsWith('a_') ? 'gif' : 'png'}?size=256'
            : null;
        final bannerUrl = banner.isNotEmpty
            ? 'https://cdn.discordapp.com/banners/$id/$banner.${banner.startsWith('a_') ? 'gif' : 'png'}?size=600'
            : null;

        return DiscordProfile(
          id: id,
          username: username,
          displayName: globalName.isNotEmpty ? globalName : username,
          avatarUrl: avatarUrl,
          bannerUrl: bannerUrl,
          bannerColor: accentColor,
        );
      } catch (_) {
        if (attempt < 3) {
          await Future<void>.delayed(Duration(milliseconds: 450 * (attempt + 1)));
        }
      }
    }
    return null;
  }

  /// Fetches the account's original `created_at` date from `cadenza_accounts` so "Member since"
  /// matches Cadenza Desktop identically (e.g. `Dec 19, 2026`).
  Future<String?> fetchMemberSince({
    required String userid,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || !userid.startsWith('CD-')) return null;
    try {
      final uri = Uri.parse('$url/rest/v1/cadenza_accounts').replace(queryParameters: {
        'userid': 'eq.${userid.trim()}',
        'select': 'created_at',
        'limit': '1',
      });
      final resp = await _http
          .get(
            uri,
            headers: {
              'apikey': key,
              if (key.startsWith('eyJ')) 'Authorization': 'Bearer $key',
            },
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final rows = jsonDecode(resp.body);
      if (rows is! List || rows.isEmpty) return null;
      final raw = (rows.first as Map<String, dynamic>)['created_at']?.toString();
      if (raw == null || raw.isEmpty) return null;
      final dt = DateTime.tryParse(raw)?.toLocal();
      if (dt == null) return null;
      const months = ['Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun', 'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec'];
      return '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
    } catch (_) {
      return null;
    }
  }

  /// Fetches canonical upstream provider ID (Google `sub` / Discord snowflake) from Supabase Auth.
  Future<OAuthUserProfile?> fetchSupabaseUser({
    required String accessToken,
    required String provider,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || accessToken.trim().isEmpty) return null;
    try {
      final resp = await _http
          .get(
            Uri.parse('$url/auth/v1/user'),
            headers: {
              'apikey': key,
              'Authorization': 'Bearer ${accessToken.trim()}',
            },
          )
          .timeout(const Duration(seconds: 15));
      if (resp.statusCode != 200) return null;
      final val = jsonDecode(resp.body) as Map<String, dynamic>;
      final meta = (val['user_metadata'] as Map<String, dynamic>?) ?? const {};

      // Prefer canonical upstream provider ID so Desktop & Mobile resolve to the exact same CD-N
      String? identityId;
      final identities = val['identities'];
      if (identities is List) {
        for (final it in identities) {
          if (it is Map<String, dynamic> && it['provider'] == provider) {
            final data = it['identity_data'] as Map<String, dynamic>?;
            identityId = (it['id'] ?? data?['provider_id'] ?? data?['sub'])?.toString();
            break;
          }
        }
      }
      final id = (identityId ?? meta['provider_id'] ?? meta['sub'] ?? val['id'] ?? '')
          .toString()
          .trim();
      if (id.isEmpty) return null;

      final displayName = (meta['full_name'] ?? meta['name'] ?? meta['global_name'] ?? 'Listener')
          .toString()
          .trim();
      final email = (val['email'] ?? meta['email'])?.toString().trim();
      final username = (meta['user_name'] ?? meta['preferred_username'])?.toString().trim();
      final avatarUrl = (meta['avatar_url'] ?? meta['picture'])?.toString().trim();

      return OAuthUserProfile(
        provider: provider,
        id: id,
        displayName: displayName.isEmpty ? 'Listener' : displayName,
        email: email,
        username: username,
        avatarUrl: (avatarUrl != null && avatarUrl.isNotEmpty) ? avatarUrl : null,
      );
    } catch (_) {
      return null;
    }
  }

  Future<String?> _rpcWithPlatformFallback({
    required String rpcName,
    required Map<String, dynamic> payloadWithPlatform,
    required Map<String, dynamic> legacyPayload,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty) return null;

    Future<http.Response> send(Map<String, dynamic> body) => _http
        .post(
          Uri.parse('$url/rest/v1/rpc/$rpcName'),
          headers: {
            'apikey': key,
            if (key.startsWith('eyJ')) 'Authorization': 'Bearer $key',
            'Content-Type': 'application/json',
          },
          body: jsonEncode(body),
        )
        .timeout(const Duration(seconds: 12));

    try {
      var resp = await send(payloadWithPlatform);
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        if (resp.body.contains('CONFLICT')) {
          throw Exception('CONFLICT: This account is already bound to another Cadenza ID.');
        }
        resp = await send(legacyPayload);
        if (resp.statusCode < 200 || resp.statusCode >= 300) {
          if (resp.body.contains('CONFLICT')) {
            throw Exception('CONFLICT: This account is already bound to another Cadenza ID.');
          }
          return null;
        }
      }
      final decoded = jsonDecode(resp.body);
      if (decoded is String && decoded.trim().isNotEmpty) {
        return decoded.trim();
      }
    } catch (e) {
      if (e.toString().contains('CONFLICT')) rethrow;
    }
    return null;
  }

  Future<String?> resolveCadenzaId({
    required String provider,
    required String providerUserId,
    String? customUrl,
    String? customAnonKey,
  }) async {
    if (providerUserId.trim().isEmpty) return null;
    return _rpcWithPlatformFallback(
      rpcName: 'sign_in_provider',
      payloadWithPlatform: {
        'p_provider': provider,
        'p_provider_user_id': providerUserId.trim(),
        'p_platform': _platform,
      },
      legacyPayload: {
        'p_provider': provider,
        'p_provider_user_id': providerUserId.trim(),
      },
      customUrl: customUrl,
      customAnonKey: customAnonKey,
    );
  }

  Future<String?> bindProvider({
    required String userid,
    required String provider,
    required String providerUserId,
    String? customUrl,
    String? customAnonKey,
  }) async {
    if (userid.trim().isEmpty || providerUserId.trim().isEmpty) return null;
    return _rpcWithPlatformFallback(
      rpcName: 'bind_provider',
      payloadWithPlatform: {
        'p_userid': userid.trim(),
        'p_provider': provider,
        'p_provider_user_id': providerUserId.trim(),
        'p_platform': _platform,
      },
      legacyPayload: {
        'p_userid': userid.trim(),
        'p_provider': provider,
        'p_provider_user_id': providerUserId.trim(),
      },
      customUrl: customUrl,
      customAnonKey: customAnonKey,
    );
  }

  Future<void> unbindProvider({
    required String userid,
    required String provider,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || userid.trim().isEmpty) return;
    try {
      await _http
          .post(
            Uri.parse('$url/rest/v1/rpc/unbind_provider'),
            headers: {
              'apikey': key,
              if (key.startsWith('eyJ')) 'Authorization': 'Bearer $key',
              'Content-Type': 'application/json',
            },
            body: jsonEncode({
              'p_userid': userid.trim(),
              'p_provider': provider,
            }),
          )
          .timeout(const Duration(seconds: 10));
    } catch (_) {}
  }

  Future<String?> resolveGuestId({
    required String installUuid,
    String? customUrl,
    String? customAnonKey,
  }) async {
    return _rpcWithPlatformFallback(
      rpcName: 'resolve_guest_id',
      payloadWithPlatform: {
        'p_install_uuid': installUuid,
        'p_platform': _platform,
      },
      legacyPayload: {
        'p_install_uuid': installUuid,
      },
      customUrl: customUrl,
      customAnonKey: customAnonKey,
    );
  }

  Future<bool> deleteTelemetry({
    required String userid,
    String? customUrl,
    String? customAnonKey,
  }) async {
    final url = _url(customUrl);
    final key = _key(customAnonKey);
    if (url.isEmpty || key.isEmpty || userid.trim().isEmpty) return false;
    try {
      final resp = await _http
          .delete(
            Uri.parse('$url/rest/v1/listening_events?userid=eq.${Uri.encodeQueryComponent(userid)}'),
            headers: {
              'apikey': key,
              if (key.startsWith('eyJ')) 'Authorization': 'Bearer $key',
            },
          )
          .timeout(const Duration(seconds: 12));
      return resp.statusCode >= 200 && resp.statusCode < 300;
    } catch (_) {
      return false;
    }
  }
}
