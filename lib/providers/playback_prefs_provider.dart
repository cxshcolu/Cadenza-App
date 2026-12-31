import 'dart:convert';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/innertube_service.dart';
import '../services/lyrics_service.dart';
import '../services/soundcloud_service.dart';
import 'player_provider.dart';

class PlaybackPrefsState {
  // Playback
  final bool autoplayRadio;
  final bool evenOutSongs;
  final bool saveLastState;
  final bool keepShuffleOn;
  final bool skipSilence;
  final bool pauseWhenMuted;
  final bool soundcloudFallback;
  final String recommendationVibe; // 'mainstream' | 'balanced' | 'deep_cuts'
  final bool smartOfflineCache;
  final int crossfadeSecs; // 0..12

  // App behaviour
  final bool hideExplicit;
  final bool dataSaver;
  final String language; // 'system' | 'en' | 'ko'
  final bool backgroundRestriction;

  // Lyrics & Translation
  final bool romanizeLyrics;
  final bool hangulReadings;
  final String lyricsSource; // 'Auto' or provider name
  final bool useCustomProviderOrder;
  final List<String> lyricsProviderOrder;
  final bool lyricsTranslateEnabled;
  final String lyricsTranslateLang; // 'en' | 'ko' | 'ja' | 'es' | 'fr' | 'tl'
  final int lyricsOffsetMs; // -5000..+5000
  final Map<String, int> trackLyricsOffsets; // per-track timing offset memory
  final String lyricsSubMode; // 'auto' | 'translation' | 'romanize' | 'off'

  // Recommendation Tuning (TD-SA-DR)
  final int recDecayDays; // 1..90
  final double recLikeBoost; // 0.5..3.0
  final int recMaxPerArtist; // 1..5
  final int recSkipArtistLimit; // 1..6

  // Updates & Granular Telemetry (RA 10173)
  final bool autoCheckUpdates;
  final bool telemetryEnabled;
  final bool telemetrySyncPlays;
  final bool telemetrySyncSkips;
  final bool telemetrySyncMetadata;

  const PlaybackPrefsState({
    this.autoplayRadio = true,
    this.evenOutSongs = false,
    this.saveLastState = true,
    this.keepShuffleOn = false,
    this.skipSilence = false,
    this.pauseWhenMuted = false,
    this.soundcloudFallback = true,
    this.recommendationVibe = 'mainstream',
    this.smartOfflineCache = false,
    this.crossfadeSecs = 0,
    this.hideExplicit = false,
    this.dataSaver = false,
    this.language = 'system',
    this.backgroundRestriction = true,
    this.romanizeLyrics = true,
    this.hangulReadings = false,
    this.lyricsSource = 'Auto',
    this.useCustomProviderOrder = false,
    this.lyricsProviderOrder = kLyricsProviderOrder,
    this.lyricsTranslateEnabled = false,
    this.lyricsTranslateLang = 'en',
    this.lyricsOffsetMs = 0,
    this.trackLyricsOffsets = const {},
    this.lyricsSubMode = 'auto',
    this.recDecayDays = 14,
    this.recLikeBoost = 1.5,
    this.recMaxPerArtist = 2,
    this.recSkipArtistLimit = 3,
    this.autoCheckUpdates = true,
    this.telemetryEnabled = true,
    this.telemetrySyncPlays = true,
    this.telemetrySyncSkips = true,
    this.telemetrySyncMetadata = true,
  });

  PlaybackPrefsState copyWith({
    bool? autoplayRadio,
    bool? evenOutSongs,
    bool? saveLastState,
    bool? keepShuffleOn,
    bool? skipSilence,
    bool? pauseWhenMuted,
    bool? soundcloudFallback,
    String? recommendationVibe,
    bool? smartOfflineCache,
    int? crossfadeSecs,
    bool? hideExplicit,
    bool? dataSaver,
    String? language,
    bool? backgroundRestriction,
    bool? romanizeLyrics,
    bool? hangulReadings,
    String? lyricsSource,
    bool? useCustomProviderOrder,
    List<String>? lyricsProviderOrder,
    bool? lyricsTranslateEnabled,
    String? lyricsTranslateLang,
    int? lyricsOffsetMs,
    Map<String, int>? trackLyricsOffsets,
    String? lyricsSubMode,
    int? recDecayDays,
    double? recLikeBoost,
    int? recMaxPerArtist,
    int? recSkipArtistLimit,
    bool? autoCheckUpdates,
    bool? telemetryEnabled,
    bool? telemetrySyncPlays,
    bool? telemetrySyncSkips,
    bool? telemetrySyncMetadata,
  }) =>
      PlaybackPrefsState(
        autoplayRadio: autoplayRadio ?? this.autoplayRadio,
        evenOutSongs: evenOutSongs ?? this.evenOutSongs,
        saveLastState: saveLastState ?? this.saveLastState,
        keepShuffleOn: keepShuffleOn ?? this.keepShuffleOn,
        skipSilence: skipSilence ?? this.skipSilence,
        pauseWhenMuted: pauseWhenMuted ?? this.pauseWhenMuted,
        soundcloudFallback: soundcloudFallback ?? this.soundcloudFallback,
        recommendationVibe: recommendationVibe ?? this.recommendationVibe,
        smartOfflineCache: smartOfflineCache ?? this.smartOfflineCache,
        crossfadeSecs: crossfadeSecs ?? this.crossfadeSecs,
        hideExplicit: hideExplicit ?? this.hideExplicit,
        dataSaver: dataSaver ?? this.dataSaver,
        language: language ?? this.language,
        backgroundRestriction: backgroundRestriction ?? this.backgroundRestriction,
        romanizeLyrics: romanizeLyrics ?? this.romanizeLyrics,
        hangulReadings: hangulReadings ?? this.hangulReadings,
        lyricsSource: lyricsSource ?? this.lyricsSource,
        useCustomProviderOrder: useCustomProviderOrder ?? this.useCustomProviderOrder,
        lyricsProviderOrder: lyricsProviderOrder ?? this.lyricsProviderOrder,
        lyricsTranslateEnabled: lyricsTranslateEnabled ?? this.lyricsTranslateEnabled,
        lyricsTranslateLang: lyricsTranslateLang ?? this.lyricsTranslateLang,
        lyricsOffsetMs: lyricsOffsetMs ?? this.lyricsOffsetMs,
        trackLyricsOffsets: trackLyricsOffsets ?? this.trackLyricsOffsets,
        lyricsSubMode: lyricsSubMode ?? this.lyricsSubMode,
        recDecayDays: recDecayDays ?? this.recDecayDays,
        recLikeBoost: recLikeBoost ?? this.recLikeBoost,
        recMaxPerArtist: recMaxPerArtist ?? this.recMaxPerArtist,
        recSkipArtistLimit: recSkipArtistLimit ?? this.recSkipArtistLimit,
        autoCheckUpdates: autoCheckUpdates ?? this.autoCheckUpdates,
        telemetryEnabled: telemetryEnabled ?? this.telemetryEnabled,
        telemetrySyncPlays: telemetrySyncPlays ?? this.telemetrySyncPlays,
        telemetrySyncSkips: telemetrySyncSkips ?? this.telemetrySyncSkips,
        telemetrySyncMetadata: telemetrySyncMetadata ?? this.telemetrySyncMetadata,
      );

  /// Returns the saved per-track lyrics timing offset if available, otherwise the global offset.
  int effectiveLyricsOffsetMs(String? songId) {
    if (songId != null && songId.isNotEmpty) {
      final saved = trackLyricsOffsets[songId];
      if (saved != null) return saved;
    }
    return lyricsOffsetMs;
  }
}

class PlaybackPrefsController extends Notifier<PlaybackPrefsState> {
  @override
  PlaybackPrefsState build() {
    _load();
    return const PlaybackPrefsState();
  }

  Future<void> _load() async {
    final p = await SharedPreferences.getInstance();
    final savedOrder = p.getStringList('pb_lyrics_order');
    final order = (savedOrder != null && savedOrder.isNotEmpty)
        ? savedOrder.where(kLyricsProviderOrder.contains).toList()
        : List<String>.from(kLyricsProviderOrder);
    for (final prov in kLyricsProviderOrder) {
      if (!order.contains(prov)) order.add(prov);
    }

    final trackOffsets = <String, int>{};
    final rawOffsets = p.getString('pb_track_lyrics_offsets');
    if (rawOffsets != null && rawOffsets.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawOffsets);
        if (decoded is Map) {
          decoded.forEach((k, v) {
            if (k is String && v is num) {
              trackOffsets[k] = v.round().clamp(-5000, 5000);
            }
          });
        }
      } catch (_) {}
    }

    final next = PlaybackPrefsState(
      autoplayRadio: p.getBool('pb_autoplay') ?? true,
      evenOutSongs: p.getBool('pb_even_out') ?? false,
      saveLastState: p.getBool('pb_save_last') ?? true,
      keepShuffleOn: p.getBool('pb_keep_shuffle') ?? false,
      skipSilence: p.getBool('pb_skip_silence') ?? false,
      pauseWhenMuted: p.getBool('pb_pause_muted') ?? false,
      soundcloudFallback: p.getBool('pb_sc_fallback') ?? true,
      recommendationVibe: p.getString('pb_rec_vibe') ?? 'mainstream',
      smartOfflineCache: p.getBool('pb_smart_offline') ?? false,
      crossfadeSecs: (p.getInt('pb_crossfade_secs') ?? 0).clamp(0, 12),
      hideExplicit: p.getBool('pb_hide_explicit') ?? false,
      dataSaver: p.getBool('pb_data_saver') ?? false,
      language: p.getString('pb_lang') ?? 'system',
      backgroundRestriction: p.getBool('pb_bg_restrict') ?? true,
      romanizeLyrics: p.getBool('pb_romanize') ?? true,
      hangulReadings: p.getBool('pb_hangul_read') ?? false,
      lyricsSource: p.getString('pb_lyrics_source') ?? 'Auto',
      useCustomProviderOrder: p.getBool('pb_use_custom_order') ?? false,
      lyricsProviderOrder: order,
      lyricsTranslateEnabled: p.getBool('pb_tr_on') ?? false,
      lyricsTranslateLang: p.getString('pb_tr_lang') ?? 'en',
      lyricsOffsetMs: (p.getInt('pb_lyrics_offset_ms') ?? 0).clamp(-5000, 5000),
      trackLyricsOffsets: trackOffsets,
      lyricsSubMode: p.getString('pb_lyrics_sub_mode') ?? 'auto',
      recDecayDays: p.getInt('pb_rec_decay') ?? 14,
      recLikeBoost: p.getDouble('pb_rec_like') ?? 1.5,
      recMaxPerArtist: p.getInt('pb_rec_max_artist') ?? 2,
      recSkipArtistLimit: p.getInt('pb_rec_skip_limit') ?? 3,
      autoCheckUpdates: p.getBool('pb_auto_updates') ?? true,
      telemetryEnabled: p.getBool('pb_telemetry') ?? true,
      telemetrySyncPlays: p.getBool('pb_tel_plays') ?? true,
      telemetrySyncSkips: p.getBool('pb_tel_skips') ?? true,
      telemetrySyncMetadata: p.getBool('pb_tel_meta') ?? true,
    );
    state = next;
    SoundCloudService.fallbackEnabled = next.soundcloudFallback;
    if (next.dataSaver) {
      InnerTubeService.preferredQuality = 'Low';
    }
    cadenzaAudioHandler.configureBehavior(
      saveLastState: next.saveLastState,
      keepShuffleOn: next.keepShuffleOn,
      skipSilence: next.skipSilence,
    );
    cadenzaAudioHandler.crossfadeSecs = next.crossfadeSecs;
  }

  Future<void> _setBool(String key, bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool(key, v);
  }

  Future<void> setAutoplayRadio(bool v) async {
    state = state.copyWith(autoplayRadio: v);
    await _setBool('pb_autoplay', v);
  }

  Future<void> setEvenOutSongs(bool v) async {
    state = state.copyWith(evenOutSongs: v);
    await _setBool('pb_even_out', v);
  }

  Future<void> setSaveLastState(bool v) async {
    state = state.copyWith(saveLastState: v);
    cadenzaAudioHandler.configureBehavior(saveLastState: v);
    await _setBool('pb_save_last', v);
  }

  Future<void> setKeepShuffleOn(bool v) async {
    state = state.copyWith(keepShuffleOn: v);
    cadenzaAudioHandler.configureBehavior(keepShuffleOn: v);
    await _setBool('pb_keep_shuffle', v);
  }

  Future<void> setSkipSilence(bool v) async {
    state = state.copyWith(skipSilence: v);
    await cadenzaAudioHandler.setSkipSilence(v);
    await _setBool('pb_skip_silence', v);
  }

  Future<void> setPauseWhenMuted(bool v) async {
    state = state.copyWith(pauseWhenMuted: v);
    await _setBool('pb_pause_muted', v);
  }

  Future<void> setSoundcloudFallback(bool v) async {
    state = state.copyWith(soundcloudFallback: v);
    SoundCloudService.fallbackEnabled = v;
    await _setBool('pb_sc_fallback', v);
  }

  Future<void> setRecommendationVibe(String v) async {
    state = state.copyWith(recommendationVibe: v);
    final p = await SharedPreferences.getInstance();
    await p.setString('pb_rec_vibe', v);
  }

  Future<void> setSmartOfflineCache(bool v) async {
    state = state.copyWith(smartOfflineCache: v);
    await _setBool('pb_smart_offline', v);
  }

  Future<void> setCrossfadeSecs(int secs) async {
    final clamped = secs.clamp(0, 12);
    state = state.copyWith(crossfadeSecs: clamped);
    cadenzaAudioHandler.crossfadeSecs = clamped;
    final p = await SharedPreferences.getInstance();
    await p.setInt('pb_crossfade_secs', clamped);
  }

  Future<void> setHideExplicit(bool v) async {
    state = state.copyWith(hideExplicit: v);
    await _setBool('pb_hide_explicit', v);
  }

  Future<void> setDataSaver(bool v) async {
    state = state.copyWith(dataSaver: v);
    if (v) InnerTubeService.preferredQuality = 'Low';
    await _setBool('pb_data_saver', v);
  }

  Future<void> setLanguage(String lang) async {
    state = state.copyWith(language: lang);
    final p = await SharedPreferences.getInstance();
    await p.setString('pb_lang', lang);
  }

  Future<void> setBackgroundRestriction(bool v) async {
    state = state.copyWith(backgroundRestriction: v);
    await _setBool('pb_bg_restrict', v);
  }

  Future<void> setRomanizeLyrics(bool v) async {
    state = state.copyWith(romanizeLyrics: v);
    await _setBool('pb_romanize', v);
  }

  Future<void> setHangulReadings(bool v) async {
    state = state.copyWith(hangulReadings: v);
    await _setBool('pb_hangul_read', v);
  }

  Future<void> setLyricsSource(String src) async {
    state = state.copyWith(lyricsSource: src);
    final p = await SharedPreferences.getInstance();
    await p.setString('pb_lyrics_source', src);
  }

  Future<void> setUseCustomProviderOrder(bool v) async {
    state = state.copyWith(useCustomProviderOrder: v);
    await _setBool('pb_use_custom_order', v);
  }

  Future<void> moveLyricsProvider(int oldIdx, int newIdx) async {
    final list = List<String>.from(state.lyricsProviderOrder);
    if (oldIdx < 0 || oldIdx >= list.length || newIdx < 0 || newIdx >= list.length) return;
    final item = list.removeAt(oldIdx);
    list.insert(newIdx, item);
    state = state.copyWith(lyricsProviderOrder: list);
    final p = await SharedPreferences.getInstance();
    await p.setStringList('pb_lyrics_order', list);
  }

  Future<void> setLyricsTranslateEnabled(bool v) async {
    state = state.copyWith(lyricsTranslateEnabled: v);
    await _setBool('pb_tr_on', v);
  }

  Future<void> setLyricsTranslateLang(String lang) async {
    state = state.copyWith(lyricsTranslateLang: lang);
    final p = await SharedPreferences.getInstance();
    await p.setString('pb_tr_lang', lang);
  }

  Future<void> setLyricsOffsetMs(int ms, {String? songId}) async {
    final clamped = ms.clamp(-5000, 5000);
    final p = await SharedPreferences.getInstance();
    if (songId != null && songId.isNotEmpty) {
      final updated = Map<String, int>.from(state.trackLyricsOffsets);
      if (clamped == 0 && state.lyricsOffsetMs == 0) {
        updated.remove(songId);
      } else {
        updated[songId] = clamped;
        if (updated.length > 200) {
          updated.remove(updated.keys.first);
        }
      }
      state = state.copyWith(trackLyricsOffsets: updated);
      await p.setString('pb_track_lyrics_offsets', jsonEncode(updated));
    } else {
      state = state.copyWith(lyricsOffsetMs: clamped);
      await p.setInt('pb_lyrics_offset_ms', clamped);
    }
  }

  Future<void> setLyricsSubMode(String mode) async {
    const allowed = {'auto', 'translation', 'romanize', 'off'};
    final safe = allowed.contains(mode) ? mode : 'auto';
    state = state.copyWith(lyricsSubMode: safe);
    final p = await SharedPreferences.getInstance();
    await p.setString('pb_lyrics_sub_mode', safe);
  }

  Future<void> setRecDecayDays(int d) async {
    state = state.copyWith(recDecayDays: d.clamp(1, 90));
    final p = await SharedPreferences.getInstance();
    await p.setInt('pb_rec_decay', state.recDecayDays);
  }

  Future<void> setRecLikeBoost(double b) async {
    state = state.copyWith(recLikeBoost: b.clamp(0.5, 3.0));
    final p = await SharedPreferences.getInstance();
    await p.setDouble('pb_rec_like', state.recLikeBoost);
  }

  Future<void> setRecMaxPerArtist(int m) async {
    state = state.copyWith(recMaxPerArtist: m.clamp(1, 5));
    final p = await SharedPreferences.getInstance();
    await p.setInt('pb_rec_max_artist', state.recMaxPerArtist);
  }

  Future<void> setRecSkipArtistLimit(int s) async {
    state = state.copyWith(recSkipArtistLimit: s.clamp(1, 6));
    final p = await SharedPreferences.getInstance();
    await p.setInt('pb_rec_skip_limit', state.recSkipArtistLimit);
  }

  Future<void> setAutoCheckUpdates(bool v) async {
    state = state.copyWith(autoCheckUpdates: v);
    await _setBool('pb_auto_updates', v);
  }

  Future<void> setTelemetryEnabled(bool v) async {
    state = state.copyWith(telemetryEnabled: v);
    await _setBool('pb_telemetry', v);
  }

  Future<void> setTelemetrySyncPlays(bool v) async {
    state = state.copyWith(telemetrySyncPlays: v);
    await _setBool('pb_tel_plays', v);
  }

  Future<void> setTelemetrySyncSkips(bool v) async {
    state = state.copyWith(telemetrySyncSkips: v);
    await _setBool('pb_tel_skips', v);
  }

  Future<void> setTelemetrySyncMetadata(bool v) async {
    state = state.copyWith(telemetrySyncMetadata: v);
    await _setBool('pb_tel_meta', v);
  }
}

final playbackPrefsProvider =
    NotifierProvider<PlaybackPrefsController, PlaybackPrefsState>(
  PlaybackPrefsController.new,
);
