import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../services/innertube_service.dart';
import '../services/lossless_service.dart';
import 'player_provider.dart';

const kEqPresets = <String, List<double>>{
  'Flat': [0.0, 0.0, 0.0, 0.0, 0.0, 0.0],
  'Bass Boost': [6.0, 4.0, 0.5, 0.0, 0.5, 1.0],
  'Deep Sub': [7.5, 4.5, -1.0, 0.0, 0.5, 1.5],
  'Vocal': [-1.5, 0.5, 3.5, 3.5, 2.0, 0.5],
  'Warm': [3.0, 2.5, 0.5, -1.0, -1.5, -2.0],
  'Bright': [-1.0, 0.0, 1.0, 3.0, 4.5, 5.0],
  'V-Shape': [5.0, 2.5, -2.5, 1.5, 3.5, 5.0],
  'Hip-Hop': [5.0, 3.0, -0.5, 1.5, 2.0, 3.0],
  'Electronic': [4.5, 2.0, -1.0, 2.5, 3.5, 4.0],
  'Rock': [3.5, 1.5, -1.0, 2.5, 3.5, 3.0],
  'Acoustic': [1.5, 1.0, 1.5, 2.0, 2.5, 1.5],
  'Jazz': [2.0, 1.5, 1.0, 2.0, 1.5, 2.0],
  'Classical': [1.0, 0.5, 0.0, 1.5, 2.5, 3.0],
  'Lo-Fi': [2.5, 2.0, -1.0, -2.5, -4.0, -5.5],
  'Late Night': [2.5, 1.5, 0.0, -1.5, -2.5, -3.5],
};

/// Popular AutoEq Headphone target compensation profiles (6-band approximation).
const kAutoEqHeadphones = <String, List<double>>{
  'AirPods Pro 2': [-1.0, -1.5, 0.5, 1.5, 1.0, 2.0],
  'Sony WH-1000XM5': [-4.0, -3.0, 0.5, 2.5, 2.0, 1.5],
  'Sony WF-1000XM5': [-2.5, -1.5, 0.5, 2.0, 1.5, 1.0],
  'Sennheiser HD 600': [3.5, 0.5, -0.5, -1.0, 0.5, 1.5],
  'Sennheiser HD 650': [3.0, -0.5, 0.0, 0.5, 1.5, 2.0],
  'Beyerdynamic DT 770': [1.0, 1.5, 0.5, -2.5, -3.5, 1.0],
  'HiFiMAN Sundara': [4.0, 0.5, 0.0, 1.0, -1.5, 0.5],
  'Samsung Buds2 Pro': [-1.5, 0.0, 0.5, -1.5, -2.0, 1.0],
};

class VibePreset {
  final String name;
  final String subtitle;
  final double speed;
  final double pitch;
  final bool pairReverb;
  final String? reverbPreset;

  const VibePreset({
    required this.name,
    required this.subtitle,
    required this.speed,
    required this.pitch,
    this.pairReverb = false,
    this.reverbPreset,
  });
}

const kVibePresets = <VibePreset>[
  VibePreset(name: 'Normal', subtitle: 'Original studio speed', speed: 1.00, pitch: 1.00),
  VibePreset(name: 'Slowed', subtitle: 'Laid-back 0.85× tape feel', speed: 0.85, pitch: 0.85),
  VibePreset(name: 'Slowed + Reverb', subtitle: '0.82× with lush concert hall', speed: 0.82, pitch: 0.82, pairReverb: true, reverbPreset: 'Hall'),
  VibePreset(name: 'Deep Slowed', subtitle: '0.75× dreamy cathedral vibe', speed: 0.75, pitch: 0.75, pairReverb: true, reverbPreset: 'Cathedral'),
  VibePreset(name: 'Daycore', subtitle: '0.90× gentle warm room', speed: 0.90, pitch: 0.90, pairReverb: true, reverbPreset: 'Small Room'),
  VibePreset(name: 'Sped Up', subtitle: 'Upbeat 1.15× energy', speed: 1.15, pitch: 1.15),
  VibePreset(name: 'Nightcore', subtitle: 'High-energy 1.25× pitch', speed: 1.25, pitch: 1.25),
];

class AudioLabState {
  final String audioQuality; // 'Lossless' | 'Auto' | 'High' | 'Low'
  final bool studioOnly;
  final bool instantFallback;
  final int providerWaitSecs;
  final bool losslessVerified;

  // Equalizer (6 bands + Headroom)
  final bool eqEnabled;
  final String eqPreset;
  final List<double> eqBandsDb;
  final bool autoPreamp;
  final double preampDb;

  // 8D Audio
  final bool eightDEnabled;
  final double eightDSpeed;
  final double eightDDepth;

  // Peak Limiter & Meters
  final bool limiterEnabled;
  final double ceilingDb; // -12.0 .. 0.0 dB

  // Reverb (full 6 Desktop parameters)
  final bool reverbEnabled;
  final String reverbPreset; // Small Room | Studio | Hall | Cathedral
  final double reverbMix;
  final double reverbRoomSize;
  final double reverbDamping;
  final double reverbWidth;
  final double reverbPreDelayMs;
  final double reverbLowCutHz;

  // Speed & Vibe
  final String vibePreset;
  final double playbackSpeed;
  final double playbackPitch;
  final bool pairWithReverb;

  // Transition
  final String transitionMode; // 'Gapless' | 'Smooth Fade' | 'Crossfade'
  final int fadeSeconds;

  const AudioLabState({
    this.audioQuality = 'Auto',
    this.studioOnly = false,
    this.instantFallback = true,
    this.providerWaitSecs = 8,
    this.losslessVerified = false,
    this.eqEnabled = false,
    this.eqPreset = 'Hip-Hop',
    this.eqBandsDb = const [5.0, 3.0, -0.5, 1.5, 2.0, 3.0],
    this.autoPreamp = false,
    this.preampDb = 0.0,
    this.eightDEnabled = false,
    this.eightDSpeed = 0.12,
    this.eightDDepth = 0.75,
    this.limiterEnabled = false,
    this.ceilingDb = 0.0,
    this.reverbEnabled = false,
    this.reverbPreset = 'Hall',
    this.reverbMix = 0.50,
    this.reverbRoomSize = 0.65,
    this.reverbDamping = 0.45,
    this.reverbWidth = 0.85,
    this.reverbPreDelayMs = 18.0,
    this.reverbLowCutHz = 120.0,
    this.vibePreset = 'Normal',
    this.playbackSpeed = 1.00,
    this.playbackPitch = 1.00,
    this.pairWithReverb = false,
    this.transitionMode = 'Gapless',
    this.fadeSeconds = 3,
  });

  AudioLabState copyWith({
    String? audioQuality,
    bool? studioOnly,
    bool? instantFallback,
    int? providerWaitSecs,
    bool? losslessVerified,
    bool? eqEnabled,
    String? eqPreset,
    List<double>? eqBandsDb,
    bool? autoPreamp,
    double? preampDb,
    bool? eightDEnabled,
    double? eightDSpeed,
    double? eightDDepth,
    bool? limiterEnabled,
    double? ceilingDb,
    bool? reverbEnabled,
    String? reverbPreset,
    double? reverbMix,
    double? reverbRoomSize,
    double? reverbDamping,
    double? reverbWidth,
    double? reverbPreDelayMs,
    double? reverbLowCutHz,
    String? vibePreset,
    double? playbackSpeed,
    double? playbackPitch,
    bool? pairWithReverb,
    String? transitionMode,
    int? fadeSeconds,
  }) =>
      AudioLabState(
        audioQuality: audioQuality ?? this.audioQuality,
        studioOnly: studioOnly ?? this.studioOnly,
        instantFallback: instantFallback ?? this.instantFallback,
        providerWaitSecs: providerWaitSecs ?? this.providerWaitSecs,
        losslessVerified: losslessVerified ?? this.losslessVerified,
        eqEnabled: eqEnabled ?? this.eqEnabled,
        eqPreset: eqPreset ?? this.eqPreset,
        eqBandsDb: eqBandsDb ?? this.eqBandsDb,
        autoPreamp: autoPreamp ?? this.autoPreamp,
        preampDb: preampDb ?? this.preampDb,
        eightDEnabled: eightDEnabled ?? this.eightDEnabled,
        eightDSpeed: eightDSpeed ?? this.eightDSpeed,
        eightDDepth: eightDDepth ?? this.eightDDepth,
        limiterEnabled: limiterEnabled ?? this.limiterEnabled,
        ceilingDb: ceilingDb ?? this.ceilingDb,
        reverbEnabled: reverbEnabled ?? this.reverbEnabled,
        reverbPreset: reverbPreset ?? this.reverbPreset,
        reverbMix: reverbMix ?? this.reverbMix,
        reverbRoomSize: reverbRoomSize ?? this.reverbRoomSize,
        reverbDamping: reverbDamping ?? this.reverbDamping,
        reverbWidth: reverbWidth ?? this.reverbWidth,
        reverbPreDelayMs: reverbPreDelayMs ?? this.reverbPreDelayMs,
        reverbLowCutHz: reverbLowCutHz ?? this.reverbLowCutHz,
        vibePreset: vibePreset ?? this.vibePreset,
        playbackSpeed: playbackSpeed ?? this.playbackSpeed,
        playbackPitch: playbackPitch ?? this.playbackPitch,
        pairWithReverb: pairWithReverb ?? this.pairWithReverb,
        transitionMode: transitionMode ?? this.transitionMode,
        fadeSeconds: fadeSeconds ?? this.fadeSeconds,
      );
}

class AudioLabController extends Notifier<AudioLabState> {
  @override
  AudioLabState build() {
    _load();
    return const AudioLabState();
  }

  Future<void> _load() async {
    await LosslessService.loadSavedSession();
    final p = await SharedPreferences.getInstance();
    final quality = p.getString('al_quality') ?? 'Auto';
    final studioOnly = p.getBool('al_studio_only') ?? false;
    final instantFallback = p.getBool('al_instant_fb') ?? true;
    final providerWaitSecs = (p.getInt('al_wait_secs') ?? 8).clamp(4, 15);
    final eqOn = p.getBool('al_eq_on') ?? false;
    final eqPreset = p.getString('al_eq_preset') ?? 'Hip-Hop';
    final autoPre = p.getBool('al_auto_preamp') ?? false;
    final preamp = p.getDouble('al_preamp') ?? 0.0;
    final eightD = p.getBool('al_8d_on') ?? false;
    final eightDSpeed = (p.getDouble('al_8d_speed') ?? 0.12).clamp(0.04, 0.35);
    final eightDDepth = p.getDouble('al_8d_depth') ?? 0.75;
    final limiterOn = p.getBool('al_limiter_on') ?? false;
    final ceiling = p.getDouble('al_ceiling') ?? 0.0;
    final reverbOn = p.getBool('al_reverb_on') ?? false;
    final reverbPreset = p.getString('al_reverb_preset') ?? 'Hall';
    final reverbMix = p.getDouble('al_reverb_mix') ?? 0.50;
    final reverbRoom = p.getDouble('al_reverb_room') ?? 0.65;
    final reverbDamp = p.getDouble('al_reverb_damp') ?? 0.45;
    final reverbWidth = p.getDouble('al_reverb_width') ?? 0.85;
    final reverbPre = p.getDouble('al_reverb_predelay') ?? 18.0;
    final reverbLow = p.getDouble('al_reverb_lowcut') ?? 120.0;
    final vibe = p.getString('al_vibe') ?? 'Normal';
    final speed = p.getDouble('al_speed') ?? 1.0;
    final pitch = p.getDouble('al_pitch') ?? 1.0;
    final pairRev = p.getBool('al_pair_reverb') ?? false;
    final transition = p.getString('al_transition') ?? 'Gapless';
    final fadeSecs = p.getInt('al_fade_secs') ?? 3;

    final bands = List<double>.from(kEqPresets[eqPreset] ?? const [0, 0, 0, 0, 0, 0]);
    state = AudioLabState(
      audioQuality: quality,
      studioOnly: studioOnly,
      instantFallback: instantFallback,
      providerWaitSecs: providerWaitSecs,
      losslessVerified: LosslessService.isSessionActive,
      eqEnabled: eqOn,
      eqPreset: eqPreset,
      eqBandsDb: bands,
      autoPreamp: autoPre,
      preampDb: preamp,
      eightDEnabled: eightD,
      eightDSpeed: eightDSpeed,
      eightDDepth: eightDDepth,
      limiterEnabled: limiterOn,
      ceilingDb: ceiling,
      reverbEnabled: reverbOn,
      reverbPreset: reverbPreset,
      reverbMix: reverbMix,
      reverbRoomSize: reverbRoom,
      reverbDamping: reverbDamp,
      reverbWidth: reverbWidth,
      reverbPreDelayMs: reverbPre,
      reverbLowCutHz: reverbLow,
      vibePreset: vibe,
      playbackSpeed: speed,
      playbackPitch: pitch,
      pairWithReverb: pairRev,
      transitionMode: transition,
      fadeSeconds: fadeSecs,
    );

    InnerTubeService.preferredQuality = quality;
    LosslessService.studioOnly = studioOnly;
    LosslessService.providerWaitSecs = providerWaitSecs;
    cadenzaAudioHandler.instantLosslessFallback = instantFallback;
    cadenzaAudioHandler.setTransition(transition, fadeSecs);
    cadenzaAudioHandler.setPlaybackSpeed(speed, pitch: pitch);
    cadenzaAudioHandler.applyEqualizer(enabled: eqOn, bandDb: bands);
    cadenzaAudioHandler.applyPeakLimiter(enabled: limiterOn, ceilingDb: ceiling, preampDb: preamp);
    cadenzaAudioHandler.applyReverb(enabled: reverbOn, preset: reverbPreset, mix: reverbMix);
    cadenzaAudioHandler.applyEightD(enabled: eightD, speedHz: eightDSpeed, depth: eightDDepth);
  }

  Future<void> setAudioQuality(String quality) async {
    state = state.copyWith(audioQuality: quality);
    InnerTubeService.preferredQuality = quality;
    final p = await SharedPreferences.getInstance();
    await p.setString('al_quality', quality);
    if (quality == 'Lossless') {
      cadenzaAudioHandler.triggerLosslessUpgrade(notify: true);
    }
  }

  Future<bool> verifyLossless() async {
    final ok = await LosslessService.verifyWithUser();
    final active = LosslessService.isSessionActive || ok;
    state = state.copyWith(losslessVerified: active);
    if (active) {
      if (state.audioQuality != 'Lossless') {
        await setAudioQuality('Lossless');
      } else {
        cadenzaAudioHandler.triggerLosslessUpgrade(notify: true);
      }
    }
    return active;
  }

  Future<void> setStudioOnly(bool enabled) async {
    state = state.copyWith(studioOnly: enabled);
    LosslessService.studioOnly = enabled;
    final p = await SharedPreferences.getInstance();
    await p.setBool('al_studio_only', enabled);
  }

  Future<void> setInstantFallback(bool enabled) async {
    state = state.copyWith(instantFallback: enabled);
    cadenzaAudioHandler.instantLosslessFallback = enabled;
    final p = await SharedPreferences.getInstance();
    await p.setBool('al_instant_fb', enabled);
  }

  Future<void> setProviderWaitSecs(int secs) async {
    final clamped = secs.clamp(4, 15);
    state = state.copyWith(providerWaitSecs: clamped);
    LosslessService.providerWaitSecs = clamped;
    final p = await SharedPreferences.getInstance();
    await p.setInt('al_wait_secs', clamped);
  }

  Future<void> setEqEnabled(bool enabled) async {
    state = state.copyWith(eqEnabled: enabled);
    await cadenzaAudioHandler.applyEqualizer(enabled: enabled, bandDb: state.eqBandsDb);
    final p = await SharedPreferences.getInstance();
    await p.setBool('al_eq_on', enabled);
  }

  Future<void> setEqPreset(String preset) async {
    final bands = List<double>.from(
      kEqPresets[preset] ?? kAutoEqHeadphones[preset] ?? const [0, 0, 0, 0, 0, 0],
    );
    state = state.copyWith(eqEnabled: true, eqPreset: preset, eqBandsDb: bands);
    await cadenzaAudioHandler.applyEqualizer(enabled: true, bandDb: bands);
    final p = await SharedPreferences.getInstance();
    await p.setBool('al_eq_on', true);
    await p.setString('al_eq_preset', preset);
  }

  Future<void> setEqBand(int index, double db) async {
    final next = List<double>.from(state.eqBandsDb);
    if (index < 0 || index >= next.length) return;
    next[index] = db.clamp(-12.0, 12.0);
    state = state.copyWith(eqEnabled: true, eqPreset: 'Custom', eqBandsDb: next);
    await cadenzaAudioHandler.applyEqualizer(enabled: true, bandDb: next);
  }

  Future<void> setHeadroom({bool? autoPreamp, double? preampDb}) async {
    final auto = autoPreamp ?? state.autoPreamp;
    final pre = preampDb ?? state.preampDb;
    state = state.copyWith(autoPreamp: auto, preampDb: pre);
    await cadenzaAudioHandler.applyPeakLimiter(
      enabled: state.limiterEnabled,
      ceilingDb: state.ceilingDb,
      preampDb: pre,
    );
    final p = await SharedPreferences.getInstance();
    await p.setBool('al_auto_preamp', auto);
    await p.setDouble('al_preamp', pre);
  }

  Future<void> resetEqToFlat() async {
    final flat = List<double>.from(kEqPresets['Flat']!);
    state = state.copyWith(eqPreset: 'Flat', eqBandsDb: flat, preampDb: 0.0);
    await cadenzaAudioHandler.applyEqualizer(enabled: state.eqEnabled, bandDb: flat);
    await cadenzaAudioHandler.applyPeakLimiter(
      enabled: state.limiterEnabled,
      ceilingDb: state.ceilingDb,
      preampDb: 0.0,
    );
    final p = await SharedPreferences.getInstance();
    await p.setString('al_eq_preset', 'Flat');
    await p.setDouble('al_preamp', 0.0);
  }

  Future<void> setEightD({bool? enabled, double? speed, double? depth}) async {
    final en = enabled ?? state.eightDEnabled;
    final sp = (speed ?? state.eightDSpeed).clamp(0.04, 0.35);
    final dp = (depth ?? state.eightDDepth).clamp(0.0, 1.0);
    state = state.copyWith(eightDEnabled: en, eightDSpeed: sp, eightDDepth: dp);
    cadenzaAudioHandler.applyEightD(enabled: en, speedHz: sp, depth: dp);
    final p = await SharedPreferences.getInstance();
    await p.setBool('al_8d_on', en);
    await p.setDouble('al_8d_speed', sp);
    await p.setDouble('al_8d_depth', dp);
  }

  Future<void> setLimiter({bool? enabled, double? ceilingDb}) async {
    final en = enabled ?? state.limiterEnabled;
    final c = ceilingDb ?? state.ceilingDb;
    state = state.copyWith(limiterEnabled: en, ceilingDb: c);
    await cadenzaAudioHandler.applyPeakLimiter(
      enabled: en,
      ceilingDb: c,
      preampDb: state.preampDb,
    );
    final p = await SharedPreferences.getInstance();
    await p.setBool('al_limiter_on', en);
    await p.setDouble('al_ceiling', c);
  }

  Future<void> setReverb({
    bool? enabled,
    String? preset,
    double? mix,
    double? roomSize,
    double? damping,
    double? width,
    double? preDelayMs,
    double? lowCutHz,
  }) async {
    final en = enabled ?? state.reverbEnabled;
    final pr = preset ?? state.reverbPreset;
    final mx = mix ?? state.reverbMix;
    final rm = roomSize ?? state.reverbRoomSize;
    final dm = damping ?? state.reverbDamping;
    final wd = width ?? state.reverbWidth;
    final pd = preDelayMs ?? state.reverbPreDelayMs;
    final lc = lowCutHz ?? state.reverbLowCutHz;
    state = state.copyWith(
      reverbEnabled: en,
      reverbPreset: pr,
      reverbMix: mx,
      reverbRoomSize: rm,
      reverbDamping: dm,
      reverbWidth: wd,
      reverbPreDelayMs: pd,
      reverbLowCutHz: lc,
    );
    await cadenzaAudioHandler.applyReverb(enabled: en, preset: pr, mix: mx);
    final p = await SharedPreferences.getInstance();
    await p.setBool('al_reverb_on', en);
    await p.setString('al_reverb_preset', pr);
    await p.setDouble('al_reverb_mix', mx);
    await p.setDouble('al_reverb_room', rm);
    await p.setDouble('al_reverb_damp', dm);
    await p.setDouble('al_reverb_width', wd);
    await p.setDouble('al_reverb_predelay', pd);
    await p.setDouble('al_reverb_lowcut', lc);
  }

  Future<void> applyVibePreset(VibePreset v) async {
    final nextReverbOn = v.pairReverb ? true : state.reverbEnabled;
    final nextReverbPreset = v.reverbPreset ?? state.reverbPreset;
    state = state.copyWith(
      vibePreset: v.name,
      playbackSpeed: v.speed,
      playbackPitch: v.pitch,
      pairWithReverb: v.pairReverb,
      reverbEnabled: nextReverbOn,
      reverbPreset: nextReverbPreset,
    );
    await cadenzaAudioHandler.setPlaybackSpeed(v.speed, pitch: v.pitch);
    await cadenzaAudioHandler.applyReverb(enabled: nextReverbOn, preset: nextReverbPreset);
    final p = await SharedPreferences.getInstance();
    await p.setString('al_vibe', v.name);
    await p.setDouble('al_speed', v.speed);
    await p.setDouble('al_pitch', v.pitch);
    await p.setBool('al_pair_reverb', v.pairReverb);
  }

  /// Custom speed slider (pitch-preserved 1.0x unless a Vibe preset is picked).
  Future<void> setCustomSpeed(double speed) async {
    final clamped = speed.clamp(0.50, 2.00);
    state = state.copyWith(
      vibePreset: (clamped - 1.0).abs() < 0.01 ? 'Normal' : 'Custom',
      playbackSpeed: clamped,
      playbackPitch: 1.0,
    );
    await cadenzaAudioHandler.setPlaybackSpeed(clamped, pitch: 1.0);
    final p = await SharedPreferences.getInstance();
    await p.setDouble('al_speed', clamped);
    await p.setDouble('al_pitch', 1.0);
  }

  Future<void> setPairWithReverb(bool pair) async {
    state = state.copyWith(pairWithReverb: pair, reverbEnabled: pair);
    await cadenzaAudioHandler.applyReverb(enabled: pair, preset: state.reverbPreset);
    final p = await SharedPreferences.getInstance();
    await p.setBool('al_pair_reverb', pair);
    await p.setBool('al_reverb_on', pair);
  }

  Future<void> setTransition({String? mode, int? fadeSeconds}) async {
    final m = mode ?? state.transitionMode;
    final f = fadeSeconds ?? state.fadeSeconds;
    state = state.copyWith(transitionMode: m, fadeSeconds: f);
    cadenzaAudioHandler.setTransition(m, f);
    final p = await SharedPreferences.getInstance();
    await p.setString('al_transition', m);
    await p.setInt('al_fade_secs', f);
  }
}

final audioLabProvider = NotifierProvider<AudioLabController, AudioLabState>(
  AudioLabController.new,
);
