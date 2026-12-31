import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'account_provider.dart';
import 'library_provider.dart';
import '../theme/cadenza_theme.dart';

class AppPrefs {
  final bool loaded;
  final bool onboardingCompleted;
  final String profileName;
  final Color bannerColor;
  final bool edgeToEdgePlayer;
  final bool highQualityCover;
  final List<String> tasteGenres;
  final List<String> tasteArtists;
  final List<String> followedArtists;
  final List<String> syncedUnlockedBadges;

  const AppPrefs({
    this.loaded = false,
    this.onboardingCompleted = false,
    this.profileName = '',
    this.bannerColor = CadenzaColors.defaultAccent,
    this.edgeToEdgePlayer = true,
    this.highQualityCover = true,
    this.tasteGenres = const [],
    this.tasteArtists = const [],
    this.followedArtists = const [],
    this.syncedUnlockedBadges = const [],
  });

  bool isFollowingArtist(String artistName) {
    final key = artistName.trim().toLowerCase();
    if (key.isEmpty) return false;
    return followedArtists.any((a) => a.trim().toLowerCase() == key);
  }

  AppPrefs copyWith({
    bool? loaded,
    bool? onboardingCompleted,
    String? profileName,
    Color? bannerColor,
    bool? edgeToEdgePlayer,
    bool? highQualityCover,
    List<String>? tasteGenres,
    List<String>? tasteArtists,
    List<String>? followedArtists,
    List<String>? syncedUnlockedBadges,
  }) =>
      AppPrefs(
        loaded: loaded ?? this.loaded,
        onboardingCompleted: onboardingCompleted ?? this.onboardingCompleted,
        profileName: profileName ?? this.profileName,
        bannerColor: bannerColor ?? this.bannerColor,
        edgeToEdgePlayer: edgeToEdgePlayer ?? this.edgeToEdgePlayer,
        highQualityCover: highQualityCover ?? this.highQualityCover,
        tasteGenres: tasteGenres ?? this.tasteGenres,
        tasteArtists: tasteArtists ?? this.tasteArtists,
        followedArtists: followedArtists ?? this.followedArtists,
        syncedUnlockedBadges: syncedUnlockedBadges ?? this.syncedUnlockedBadges,
      );
}

class AppPrefsController extends Notifier<AppPrefs> {
  @override
  AppPrefs build() {
    _load();
    return const AppPrefs();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final themeCtrl = ref.read(themeSettingsProvider.notifier);
    final lg = p.getBool('pref_liquid_glass');
    final li = p.getInt('pref_liquid_intensity');
    final acc = p.getInt('pref_accent');
    if (lg != null) themeCtrl.toggleLiquidGlass(lg);
    if (li != null) themeCtrl.setIntensity(li);
    if (acc != null) themeCtrl.setAccent(Color(acc));

    state = AppPrefs(
      loaded: true,
      onboardingCompleted: p.getBool('pref_onboarding_done') ?? false,
      profileName: p.getString('pref_profile_name') ?? '',
      bannerColor: Color(p.getInt('pref_banner_color') ?? CadenzaColors.defaultAccent.toARGB32()),
      edgeToEdgePlayer: p.getBool('pref_edge_to_edge') ?? true,
      highQualityCover: p.getBool('pref_hq_cover') ?? true,
      tasteGenres: p.getStringList('pref_taste_genres') ?? const [],
      tasteArtists: p.getStringList('pref_taste_artists') ?? const [],
      followedArtists: p.getStringList('pref_followed_artists') ?? const [],
      syncedUnlockedBadges: p.getStringList('pref_synced_unlocked_badges') ?? const [],
    );
  }

  Future<void> completeOnboarding({
    required String name,
    required Color bannerColor,
    required bool edgeToEdge,
    required List<String> genres,
    required List<String> artists,
  }) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('pref_onboarding_done', true);
    await p.setString('pref_profile_name', name.trim());
    await p.setInt('pref_banner_color', bannerColor.toARGB32());
    await p.setBool('pref_edge_to_edge', edgeToEdge);
    await p.setStringList('pref_taste_genres', genres);
    await p.setStringList('pref_taste_artists', artists);
    final theme = ref.read(themeSettingsProvider);
    await p.setBool('pref_liquid_glass', theme.liquidGlass);
    await p.setInt('pref_liquid_intensity', theme.liquidIntensity);
    await p.setInt('pref_accent', theme.accent.toARGB32());

    state = state.copyWith(
      onboardingCompleted: true,
      profileName: name.trim(),
      bannerColor: bannerColor,
      edgeToEdgePlayer: edgeToEdge,
      tasteGenres: genres,
      tasteArtists: artists,
    );
  }

  Future<void> reopenOnboarding() async {
    state = state.copyWith(onboardingCompleted: false);
  }

  Future<void> setProfileName(String name) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('pref_profile_name', name.trim());
    state = state.copyWith(profileName: name.trim());
  }

  Future<void> setBannerColor(Color c) async {
    final p = await SharedPreferences.getInstance();
    await p.setInt('pref_banner_color', c.toARGB32());
    state = state.copyWith(bannerColor: c);
  }

  Future<void> setEdgeToEdge(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('pref_edge_to_edge', v);
    state = state.copyWith(edgeToEdgePlayer: v);
  }

  Future<void> setHighQualityCover(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('pref_hq_cover', v);
    state = state.copyWith(highQualityCover: v);
  }

  Future<void> setTasteGenres(List<String> genres) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('pref_taste_genres', genres);
    state = state.copyWith(tasteGenres: genres);
  }

  bool isFollowingArtist(String artistName) => state.isFollowingArtist(artistName);

  Future<bool> toggleFollowArtist(String artistName) async {
    final trimmed = artistName.trim();
    if (trimmed.isEmpty) return false;
    final key = trimmed.toLowerCase();
    final next = List<String>.of(state.followedArtists);
    final idx = next.indexWhere((a) => a.trim().toLowerCase() == key);
    final bool nowFollowing;
    if (idx >= 0) {
      next.removeAt(idx);
      nowFollowing = false;
    } else {
      next.insert(0, trimmed);
      nowFollowing = true;
    }
    state = state.copyWith(followedArtists: next);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('pref_followed_artists', next);
    // Push updated followed artists to Supabase (`user_sync_state.prefs_json`)
    final acc = ref.read(accountProvider);
    final cid = acc.activeCadenzaId;
    if (cid.startsWith('CD-')) {
      final cloud = ref.read(cloudSyncProvider);
      cloud.fetchSyncState(userid: cid, customUrl: acc.supabaseUrl, customAnonKey: acc.supabaseAnonKey).then((existing) {
        final mergedPrefs = Map<String, dynamic>.from(
          existing?['prefs_json'] is Map ? (existing!['prefs_json'] as Map) : const <String, dynamic>{},
        );
        mergedPrefs['followedArtists'] = next;
        cloud.upsertSyncState(
          userid: cid,
          prefsJson: mergedPrefs,
          customUrl: acc.supabaseUrl,
          customAnonKey: acc.supabaseAnonKey,
        );
      }).catchError((_) {});
    }
    return nowFollowing;
  }

  /// Applies followed artists fetched from Supabase cloud sync so Mobile & Desktop stay in sync.
  Future<void> applyCloudFollowedArtists(List<String> remote) async {
    final clean = <String>[];
    final seen = <String>{};
    for (final a in remote) {
      final t = a.trim();
      if (t.isNotEmpty && seen.add(t.toLowerCase())) {
        clean.add(t);
      }
    }
    if (clean.length == state.followedArtists.length &&
        clean.every((a) => state.followedArtists.any((b) => b.toLowerCase() == a.toLowerCase()))) {
      return;
    }
    state = state.copyWith(followedArtists: clean);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('pref_followed_artists', clean);
  }

  /// Monotonically merges unlocked badge IDs so any badge earned on Mobile or Desktop stays unlocked everywhere.
  Future<void> mergeUnlockedBadges(Iterable<String> ids, {bool pushToCloud = true}) async {
    final merged = <String>{...state.syncedUnlockedBadges};
    final before = merged.length;
    for (final id in ids) {
      final t = id.trim();
      if (t.isNotEmpty) merged.add(t);
    }
    if (merged.length == before) return;
    final sorted = merged.toList()..sort();
    state = state.copyWith(syncedUnlockedBadges: sorted);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('pref_synced_unlocked_badges', sorted);
    if (!pushToCloud) return;
    final acc = ref.read(accountProvider);
    final cid = acc.activeCadenzaId;
    if (cid.startsWith('CD-')) {
      final cloud = ref.read(cloudSyncProvider);
      cloud.fetchSyncState(userid: cid, customUrl: acc.supabaseUrl, customAnonKey: acc.supabaseAnonKey).then((existing) {
        final mergedPrefs = Map<String, dynamic>.from(
          existing?['prefs_json'] is Map ? (existing!['prefs_json'] as Map) : const <String, dynamic>{},
        );
        final remoteSet = <String>{...sorted};
        if (mergedPrefs['unlockedBadges'] is List) {
          for (final e in mergedPrefs['unlockedBadges'] as List) {
            final s = e.toString().trim();
            if (s.isNotEmpty) remoteSet.add(s);
          }
        }
        mergedPrefs['unlockedBadges'] = remoteSet.toList()..sort();
        cloud.upsertSyncState(
          userid: cid,
          prefsJson: mergedPrefs,
          customUrl: acc.supabaseUrl,
          customAnonKey: acc.supabaseAnonKey,
        );
      }).catchError((_) {});
    }
  }

  Future<void> saveTheme() async {
    final p = await SharedPreferences.getInstance();
    final theme = ref.read(themeSettingsProvider);
    await p.setBool('pref_liquid_glass', theme.liquidGlass);
    await p.setInt('pref_liquid_intensity', theme.liquidIntensity);
    await p.setInt('pref_accent', theme.accent.toARGB32());
  }
}

final appPrefsProvider = NotifierProvider<AppPrefsController, AppPrefs>(
  AppPrefsController.new,
);
