import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/audio_lab_provider.dart';
import '../providers/playback_prefs_provider.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_motion.dart';

/// Opens the redesigned, zero-stutter 4-tab Studio Sound Deck modal sheet.
Future<void> showSoundDeckSheet(BuildContext context) {
  HapticFeedback.selectionClick();
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => const _SoundDeckSheet(),
  );
}

class _SoundDeckSheet extends ConsumerStatefulWidget {
  const _SoundDeckSheet();

  @override
  ConsumerState<_SoundDeckSheet> createState() => _SoundDeckSheetState();
}

class _SoundDeckSheetState extends ConsumerState<_SoundDeckSheet> {
  int _tab = 0; // 0: Vibe & Speed, 1: 8D & Space, 2: Equalizer, 3: Quality & Mix

  static const _tabs = [
    ('Vibe', Icons.speed_rounded),
    ('8D & Space', Icons.spatial_audio_rounded),
    ('Equalizer', Icons.equalizer_rounded),
    ('Quality', Icons.high_quality_rounded),
  ];

  static const _bandLabels = ['60Hz', '230Hz', '910Hz', '3.6kHz', '7.5kHz', '14kHz'];

  @override
  Widget build(BuildContext context) {
    final lab = ref.watch(audioLabProvider);
    final labCtrl = ref.read(audioLabProvider.notifier);
    final pb = ref.watch(playbackPrefsProvider);
    final pbCtrl = ref.read(playbackPrefsProvider.notifier);
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final bottomInset = MediaQuery.paddingOf(context).bottom;
    final maxH = MediaQuery.sizeOf(context).height * 0.80;

    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      margin: const EdgeInsets.fromLTRB(10, 0, 10, 10),
      decoration: BoxDecoration(
        color: const Color(0xF611141E),
        borderRadius: BorderRadius.circular(28),
        border: Border.all(color: Colors.white.withValues(alpha: 0.13), width: 1.0),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.60),
            blurRadius: 32,
            offset: const Offset(0, -6),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: EdgeInsets.fromLTRB(18, 10, 18, bottomInset > 0 ? 8 : 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Drag handle
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.20),
                  borderRadius: BorderRadius.circular(999),
                ),
              ),
              const SizedBox(height: 14),

              // Header: SOUND DECK + active effects count + Reset
              Row(
                children: [
                  Container(
                    width: 34,
                    height: 34,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: accent.withValues(alpha: 0.40)),
                    ),
                    alignment: Alignment.center,
                    child: Icon(Icons.tune_rounded, size: 18, color: accent),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Sound Deck',
                          style: TextStyle(
                            fontFamily: 'Outfit',
                            fontSize: 19,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                            color: Colors.white,
                          ),
                        ),
                        Text(
                          _activeSummary(lab, pb.crossfadeSecs),
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.fade,
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: accent.withValues(alpha: 0.90),
                          ),
                        ),
                      ],
                    ),
                  ),
                  SpringTap(
                    pressedScale: 0.92,
                    onTap: () async {
                      HapticFeedback.mediumImpact();
                      await labCtrl.applyVibePreset(kVibePresets.first);
                      await labCtrl.setEightD(enabled: false);
                      await labCtrl.setReverb(enabled: false);
                      await labCtrl.resetEqToFlat();
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.07),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
                      ),
                      child: const Text(
                        'Reset',
                        style: TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),

              // 4-tab segmented pill bar
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.055),
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                ),
                child: Row(
                  children: [
                    for (var i = 0; i < _tabs.length; i++)
                      Expanded(
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {
                            if (_tab == i) return;
                            HapticFeedback.selectionClick();
                            setState(() => _tab = i);
                          },
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            curve: Curves.easeOutCubic,
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            decoration: BoxDecoration(
                              color: _tab == i ? accent : Colors.transparent,
                              borderRadius: BorderRadius.circular(11),
                            ),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _tabs[i].$2,
                                  size: 16,
                                  color: _tab == i ? Colors.black : Colors.white.withValues(alpha: 0.72),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _tabs[i].$1,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.fade,
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    color: _tab == i ? Colors.black : Colors.white.withValues(alpha: 0.78),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Tab content (scrollable, isolated RepaintBoundary for locked 120fps)
              Flexible(
                child: RepaintBoundary(
                  child: SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    child: switch (_tab) {
                      0 => _buildVibeTab(lab, labCtrl, accent),
                      1 => _buildSpaceTab(lab, labCtrl, accent),
                      2 => _buildEqTab(lab, labCtrl, accent),
                      _ => _buildQualityTab(lab, labCtrl, pb, pbCtrl, accent),
                    },
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  String _activeSummary(AudioLabState lab, int crossfadeSecs) {
    final active = <String>[];
    if (lab.vibePreset != 'Normal') active.add(lab.vibePreset);
    if (lab.eightDEnabled) active.add('8D');
    if (lab.reverbEnabled) active.add(lab.reverbPreset);
    if (lab.eqEnabled) active.add('EQ: ${lab.eqPreset}');
    if (crossfadeSecs > 0) active.add('${crossfadeSecs}s Crossfade');
    return active.isEmpty ? 'Studio Flat · ${lab.audioQuality}' : active.join(' · ');
  }

  // TAB 0: VIBE & SPEED
  Widget _buildVibeTab(AudioLabState lab, AudioLabController ctrl, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Playback Speed',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${lab.playbackSpeed.toStringAsFixed(2)}×',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: accent),
                    ),
                  ),
                ],
              ),
              SliderTheme(
                data: SliderTheme.of(context).copyWith(
                  activeTrackColor: accent,
                  inactiveTrackColor: Colors.white.withValues(alpha: 0.12),
                  thumbColor: Colors.white,
                  overlayColor: accent.withValues(alpha: 0.18),
                  trackHeight: 3.5,
                ),
                child: Slider(
                  min: 0.50,
                  max: 2.00,
                  divisions: 30,
                  value: lab.playbackSpeed.clamp(0.50, 2.00),
                  onChanged: (v) => ctrl.setCustomSpeed(v),
                ),
              ),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (final s in [0.75, 0.85, 1.00, 1.15, 1.25])
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ctrl.setCustomSpeed(s);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: (lab.playbackSpeed - s).abs() < 0.02
                              ? accent
                              : Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '${s.toStringAsFixed(2)}×',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w700,
                            color: (lab.playbackSpeed - s).abs() < 0.02 ? Colors.black : Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        const Padding(
          padding: EdgeInsets.only(left: 2, bottom: 8),
          child: Text(
            'VIBE PRESETS',
            style: TextStyle(
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
              color: CadenzaColors.textSecondary,
            ),
          ),
        ),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final preset in kVibePresets)
              GestureDetector(
                onTap: () {
                  HapticFeedback.selectionClick();
                  ctrl.applyVibePreset(preset);
                },
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
                  decoration: BoxDecoration(
                    color: lab.vibePreset == preset.name
                        ? accent.withValues(alpha: 0.18)
                        : Colors.white.withValues(alpha: 0.055),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: lab.vibePreset == preset.name
                          ? accent.withValues(alpha: 0.65)
                          : Colors.white.withValues(alpha: 0.09),
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        preset.name,
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                          color: lab.vibePreset == preset.name ? accent : Colors.white,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        preset.subtitle,
                        style: const TextStyle(fontSize: 10.5, color: CadenzaColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }

  // TAB 1: 8D & SPACE (REVERB)
  Widget _buildSpaceTab(AudioLabState lab, AudioLabController ctrl, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          '8D Spatial Audio',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                        const SizedBox(height: 2),
                        const Text(
                          'Smooth 360° binaural orbit around your headphones',
                          style: TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: lab.eightDEnabled,
                    activeThumbColor: accent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      ctrl.setEightD(enabled: v);
                    },
                  ),
                ],
              ),
              if (lab.eightDEnabled) ...[
                const SizedBox(height: 8),
                _compactSlider(
                  label: 'Orbit Speed',
                  valueText: '${(lab.eightDSpeed * 100).round()}%',
                  value: lab.eightDSpeed,
                  min: 0.04,
                  max: 0.35,
                  accent: accent,
                  onChanged: (v) => ctrl.setEightD(speed: v),
                ),
                _compactSlider(
                  label: 'Spatial Depth',
                  valueText: '${(lab.eightDDepth * 100).round()}%',
                  value: lab.eightDDepth,
                  min: 0.1,
                  max: 1.0,
                  accent: accent,
                  onChanged: (v) => ctrl.setEightD(depth: v),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Room Reverb',
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Acoustic space simulation for vocals & instrumentals',
                          style: TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: lab.reverbEnabled,
                    activeThumbColor: accent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      ctrl.setReverb(enabled: v);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final room in const ['Small Room', 'Studio', 'Hall', 'Cathedral'])
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ctrl.setReverb(enabled: true, preset: room);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: lab.reverbEnabled && lab.reverbPreset == room
                              ? accent
                              : Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          room,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: lab.reverbEnabled && lab.reverbPreset == room ? Colors.black : Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              if (lab.reverbEnabled) ...[
                const SizedBox(height: 10),
                _compactSlider(
                  label: 'Wet Mix',
                  valueText: '${(lab.reverbMix * 100).round()}%',
                  value: lab.reverbMix,
                  min: 0.05,
                  max: 1.0,
                  accent: accent,
                  onChanged: (v) => ctrl.setReverb(mix: v),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  // TAB 2: EQUALIZER
  Widget _buildEqTab(AudioLabState lab, AudioLabController ctrl, Color accent) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Expanded(
                    child: Text(
                      '6-Band Studio Equalizer',
                      style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white),
                    ),
                  ),
                  Switch(
                    value: lab.eqEnabled,
                    activeThumbColor: accent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      ctrl.setEqEnabled(v);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              SizedBox(
                height: 32,
                child: ListView(
                  scrollDirection: Axis.horizontal,
                  children: [
                    for (final name in kEqPresets.keys) ...[
                      GestureDetector(
                        onTap: () {
                          HapticFeedback.selectionClick();
                          ctrl.setEqPreset(name);
                        },
                        child: Container(
                          margin: const EdgeInsets.only(right: 7),
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                          decoration: BoxDecoration(
                            color: lab.eqEnabled && lab.eqPreset == name
                                ? accent
                                : Colors.white.withValues(alpha: 0.07),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Text(
                            name,
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: lab.eqEnabled && lab.eqPreset == name ? Colors.black : Colors.white,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 12),
              for (var i = 0; i < lab.eqBandsDb.length && i < _bandLabels.length; i++)
                _compactSlider(
                  label: _bandLabels[i],
                  valueText: '${lab.eqBandsDb[i] >= 0 ? '+' : ''}${lab.eqBandsDb[i].toStringAsFixed(1)} dB',
                  value: lab.eqBandsDb[i].clamp(-12.0, 12.0),
                  min: -12.0,
                  max: 12.0,
                  accent: accent,
                  onChanged: (v) => ctrl.setEqBand(i, v),
                ),
            ],
          ),
        ),
      ],
    );
  }

  // TAB 3: QUALITY & MIX
  Widget _buildQualityTab(
    AudioLabState lab,
    AudioLabController ctrl,
    PlaybackPrefsState pb,
    PlaybackPrefsController pbCtrl,
    Color accent,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Streaming Quality',
                style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final q in const ['Lossless', 'High', 'Auto', 'Low'])
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        ctrl.setAudioQuality(q);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                        decoration: BoxDecoration(
                          color: lab.audioQuality == q ? accent : Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          q,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w800,
                            color: lab.audioQuality == q ? Colors.black : Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        _sectionCard(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text(
                    'Crossfade',
                    style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Colors.white),
                  ),
                  Text(
                    pb.crossfadeSecs == 0 ? 'Gapless (Off)' : '${pb.crossfadeSecs}s fade',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final s in const [0, 2, 4, 6, 8, 12])
                    GestureDetector(
                      onTap: () {
                        HapticFeedback.selectionClick();
                        pbCtrl.setCrossfadeSecs(s);
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                        decoration: BoxDecoration(
                          color: pb.crossfadeSecs == s ? accent : Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(
                          s == 0 ? 'Off' : '${s}s',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: pb.crossfadeSecs == s ? Colors.black : Colors.white,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Peak Limiter',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                        Text(
                          'Prevents clipping when EQ or bass boost is high',
                          style: TextStyle(fontSize: 11, color: CadenzaColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  Switch(
                    value: lab.limiterEnabled,
                    activeThumbColor: accent,
                    onChanged: (v) {
                      HapticFeedback.selectionClick();
                      ctrl.setLimiter(enabled: v);
                    },
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionCard({required Widget child}) {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.045),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: child,
    );
  }

  Widget _compactSlider({
    required String label,
    required String valueText,
    required double value,
    required double min,
    required double max,
    required Color accent,
    required ValueChanged<double> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(
          width: 68,
          child: Text(
            label,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: accent,
              inactiveTrackColor: Colors.white.withValues(alpha: 0.12),
              thumbColor: Colors.white,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6.5),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              trackHeight: 3.0,
            ),
            child: Slider(
              min: min,
              max: max,
              value: value.clamp(min, max),
              onChanged: onChanged,
            ),
          ),
        ),
        SizedBox(
          width: 54,
          child: Text(
            valueText,
            textAlign: TextAlign.right,
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
          ),
        ),
      ],
    );
  }
}
