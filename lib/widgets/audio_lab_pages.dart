import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/audio_lab_provider.dart';
import '../providers/player_provider.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_motion.dart';
import 'glass_surface.dart';

enum AudioLabPage {
  hub,
  eightD,
  quality,
  equalizer,
  limiter,
  reverb,
  speedVibe,
  transition,
}

class AudioLabSection extends ConsumerStatefulWidget {
  final VoidCallback onBackToSettings;
  final AudioLabPage initialPage;

  const AudioLabSection({
    super.key,
    required this.onBackToSettings,
    this.initialPage = AudioLabPage.hub,
  });

  @override
  ConsumerState<AudioLabSection> createState() => AudioLabSectionState();
}

class AudioLabSectionState extends ConsumerState<AudioLabSection>
    with SingleTickerProviderStateMixin {
  late AudioLabPage _page;
  double _slideDir = 1.0;
  late final AnimationController _meterAnim;
  Timer? _vizTimer;
  List<double> _smoothBands = List<double>.filled(18, 0.06);
  double _liveRmsL = 0.0;
  double _liveRmsR = 0.0;
  bool _hasLiveFft = false;

  /// Returns `true` if handled (popped back to Audio Lab Hub), `false` if already at Hub.
  bool handleBack() {
    if (_page != AudioLabPage.hub) {
      _goPage(AudioLabPage.hub);
      return true;
    }
    return false;
  }

  void openPage(AudioLabPage target) => _goPage(target);

  void _goPage(AudioLabPage target) {
    setState(() {
      _slideDir = target == AudioLabPage.hub ? -1.0 : 1.0;
      _page = target;
    });
  }

  @override
  void initState() {
    super.initState();
    _page = widget.initialPage;
    _meterAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1000),
    )..repeat();
    _vizTimer = Timer.periodic(const Duration(milliseconds: 40), (_) => _pollVisualizer());
  }

  Future<void> _pollVisualizer() async {
    if (!mounted) return;
    if (_page != AudioLabPage.limiter && _page != AudioLabPage.hub) return;
    final playing = ref.read(playerProvider).playing;
    if (!playing) {
      bool changed = false;
      for (var i = 0; i < _smoothBands.length; i++) {
        if (_smoothBands[i] > 0.065) {
          _smoothBands[i] = _smoothBands[i] * 0.72 + 0.06 * 0.28;
          changed = true;
        }
      }
      _liveRmsL *= 0.7;
      _liveRmsR *= 0.7;
      if (changed && mounted) setState(() {});
      return;
    }
    final sample = await cadenzaAudioHandler.pollAudioVisualizer();
    if (!mounted) return;
    if (sample != null && sample['live'] == true && sample['bands'] is List) {
      final raw = sample['bands'] as List;
      _hasLiveFft = true;
      for (var i = 0; i < _smoothBands.length && i < raw.length; i++) {
        final target = ((raw[i] as num).toDouble()).clamp(0.06, 1.0);
        // Fast attack, smooth decay for crisp musical visualizer motion
        final alpha = target > _smoothBands[i] ? 0.65 : 0.28;
        _smoothBands[i] = _smoothBands[i] + (target - _smoothBands[i]) * alpha;
      }
      final rL = ((sample['rmsL'] as num?)?.toDouble() ?? (sample['rms'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      final rR = ((sample['rmsR'] as num?)?.toDouble() ?? (sample['rms'] as num?)?.toDouble() ?? 0.0).clamp(0.0, 1.0);
      _liveRmsL = _liveRmsL * 0.45 + rL * 0.55;
      _liveRmsR = _liveRmsR * 0.45 + rR * 0.55;
      setState(() {});
    } else if (_hasLiveFft) {
      _hasLiveFft = false;
      for (var i = 0; i < _smoothBands.length; i++) {
        _smoothBands[i] = 0.06;
      }
      _liveRmsL = 0.0;
      _liveRmsR = 0.0;
      setState(() {});
    }
  }

  @override
  void dispose() {
    _vizTimer?.cancel();
    cadenzaAudioHandler.stopAudioVisualizer();
    _meterAnim.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final lab = ref.watch(audioLabProvider);
    final labCtrl = ref.read(audioLabProvider.notifier);
    final theme = ref.watch(themeSettingsProvider);
    final playing = ref.watch(playerProvider).playing;
    final mq = MediaQuery.of(context);
    final top = math.max(mq.padding.top, mq.viewPadding.top);

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 300),
      reverseDuration: const Duration(milliseconds: 240),
      switchInCurve: const Cubic(0.22, 1.0, 0.36, 1.0),
      switchOutCurve: Curves.easeInCubic,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        alignment: Alignment.topCenter,
        children: [
          ...previousChildren,
          if (currentChild != null) currentChild,
        ],
      ),
      transitionBuilder: (child, anim) {
        final isIncoming = child.key == ValueKey<AudioLabPage>(_page);
        if (isIncoming) {
          return SlideTransition(
            position: Tween<Offset>(
              begin: Offset(0.26 * _slideDir, 0.0),
              end: Offset.zero,
            ).animate(anim),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.965, end: 1.0).animate(anim),
              child: FadeTransition(
                opacity: Tween<double>(begin: 0.0, end: 1.0).animate(
                  CurvedAnimation(parent: anim, curve: const Interval(0.0, 0.65)),
                ),
                child: child,
              ),
            ),
          );
        }
        return SlideTransition(
          position: Tween<Offset>(
            begin: Offset(-0.10 * _slideDir, 0.0),
            end: Offset.zero,
          ).animate(anim),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.95, end: 1.0).animate(anim),
            child: FadeTransition(opacity: anim, child: child),
          ),
        );
      },
      child: ListView(
        key: ValueKey<AudioLabPage>(_page),
        padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 12, CadenzaMetrics.gutter, 150),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: SpringTap(
              pressedScale: 0.92,
              onTap: _page == AudioLabPage.hub
                  ? widget.onBackToSettings
                  : () => _goPage(AudioLabPage.hub),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.arrow_back_ios_new_rounded, size: 13.5, color: Colors.white),
                    const SizedBox(width: 6),
                    Text(
                      _page == AudioLabPage.hub ? 'Settings' : 'Sound Deck',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),
          ...switch (_page) {
            AudioLabPage.hub => _buildHub(lab),
            AudioLabPage.eightD => _buildEightD(lab, labCtrl, theme.accent, playing),
            AudioLabPage.quality => _buildQuality(lab, labCtrl, theme.accent),
            AudioLabPage.equalizer => _buildEqualizer(lab, labCtrl, theme.accent),
            AudioLabPage.limiter => _buildLimiter(lab, labCtrl, theme.accent, playing),
            AudioLabPage.reverb => _buildReverb(lab, labCtrl, theme.accent),
            AudioLabPage.speedVibe => _buildSpeedVibe(lab, labCtrl, theme.accent),
            AudioLabPage.transition => _buildTransition(lab, labCtrl, theme.accent),
          },
        ],
      ),
    );
  }

  // ===================== HUB (Screenshots 1 & 2) =====================

  List<Widget> _buildHub(AudioLabState lab) {
    return [
      const Text('Sound Deck', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
      const SizedBox(height: 14),
      _hubCard(
        icon: Icons.swap_vert_rounded,
        title: '8D Audio',
        subtitle: lab.eightDEnabled
            ? '${lab.eightDSpeed.toStringAsFixed(2)} Hz · ${(lab.eightDDepth * 100).round()}%'
            : 'Off',
        active: lab.eightDEnabled,
        onTap: () => _goPage(AudioLabPage.eightD),
      ),
      const SizedBox(height: 10),
      _hubCard(
        icon: Icons.auto_awesome_rounded,
        title: 'Audio Quality',
        subtitle: lab.audioQuality,
        active: false,
        onTap: () => _goPage(AudioLabPage.quality),
      ),
      const SizedBox(height: 10),
      _hubCard(
        icon: Icons.volume_up_rounded,
        title: 'Equalizer',
        subtitle: lab.eqEnabled ? 'Active · ${lab.eqPreset}' : 'Off',
        active: lab.eqEnabled,
        preview: SizedBox(
          width: 48,
          height: 22,
          child: CustomPaint(painter: _MiniEqPainter(lab.eqBandsDb, lab.eqEnabled)),
        ),
        onTap: () => _goPage(AudioLabPage.equalizer),
      ),
      const SizedBox(height: 10),
      _hubCard(
        icon: Icons.volume_down_rounded,
        title: 'Peak Limiter & Meters',
        subtitle: lab.limiterEnabled ? 'Ceiling ${lab.ceilingDb.toStringAsFixed(1)} dB' : 'Off',
        active: lab.limiterEnabled,
        preview: SizedBox(
          width: 56,
          height: 20,
          child: CustomPaint(
            painter: _MiniSpectrumPainter(
              bands: _smoothBands,
              active: ref.read(playerProvider).playing && _hasLiveFft,
            ),
          ),
        ),
        onTap: () => _goPage(AudioLabPage.limiter),
      ),
      const SizedBox(height: 10),
      _hubCard(
        icon: Icons.auto_awesome_outlined,
        title: 'Reverb',
        subtitle: lab.reverbEnabled
            ? '${lab.reverbPreset} · ${(lab.reverbMix * 100).round()}%'
            : 'Off',
        active: lab.reverbEnabled,
        preview: SizedBox(
          width: 48,
          height: 22,
          child: CustomPaint(painter: _MiniReverbPainter(lab.reverbMix, lab.reverbEnabled)),
        ),
        onTap: () => _goPage(AudioLabPage.reverb),
      ),
      const SizedBox(height: 10),
      _hubCard(
        icon: Icons.schedule_rounded,
        title: 'Speed & Vibe',
        subtitle: '${lab.playbackSpeed.toStringAsFixed(2)}× · ${lab.reverbEnabled ? 'Reverb On' : lab.vibePreset}',
        active: (lab.playbackSpeed - 1.0).abs() > 0.01,
        onTap: () => _goPage(AudioLabPage.speedVibe),
      ),
      const SizedBox(height: 10),
      _hubCard(
        icon: Icons.compare_arrows_rounded,
        title: 'Transition',
        subtitle: lab.transitionMode == 'Gapless'
            ? 'Gapless'
            : '${lab.transitionMode} · ${lab.fadeSeconds}s',
        active: lab.transitionMode != 'Gapless',
        preview: SizedBox(
          width: 42,
          height: 20,
          child: CustomPaint(painter: _MiniTransitionPainter()),
        ),
        onTap: () => _goPage(AudioLabPage.transition),
      ),
    ];
  }

  Widget _hubCard({
    required IconData icon,
    required String title,
    required String subtitle,
    required bool active,
    Widget? preview,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.97,
      onTap: onTap,
      child: GlassSurface(
        borderRadius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.09),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 18, color: Colors.white),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          title,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                      ),
                      if (active) ...[
                        const SizedBox(width: 6),
                        Container(
                          width: 6.5,
                          height: 6.5,
                          decoration: const BoxDecoration(color: CadenzaColors.emerald, shape: BoxShape.circle),
                        ),
                      ],
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(subtitle, maxLines: 1, overflow: TextOverflow.fade, style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                ],
              ),
            ),
            if (preview != null) ...[
              preview,
              const SizedBox(width: 8),
            ],
            const Icon(Icons.chevron_right_rounded, size: 18, color: CadenzaColors.textTertiary),
          ],
        ),
      ),
    );
  }

  // ===================== 1. 8D AUDIO =====================

  List<Widget> _buildEightD(AudioLabState lab, AudioLabController ctrl, Color accent, bool playing) {
    return [
      const Text('8D Audio', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Enable 8D Audio', style: TextStyle(fontWeight: FontWeight.w700)),
          value: lab.eightDEnabled,
          onChanged: (v) => ctrl.setEightD(enabled: v),
        ),
      ),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(20),
        child: Column(
          children: [
            SizedBox(
              height: 144,
              width: double.infinity,
              child: AnimatedBuilder(
                animation: _meterAnim,
                builder: (_, _) => CustomPaint(
                  painter: _EightDOrbitPainter(
                    phase: cadenzaAudioHandler.eightDPhase,
                    pan: cadenzaAudioHandler.eightDPan,
                    active: lab.eightDEnabled && playing,
                    accent: accent,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 12),
            const Text(
              'Smoothly pans stereo audio around your head. Best on headphones.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
            ),
            const SizedBox(height: 12),
            _slider(
              'Rotation speed',
              '${lab.eightDSpeed.toStringAsFixed(2)} Hz',
              lab.eightDSpeed.clamp(0.04, 0.35),
              0.04,
              0.35,
              (v) => ctrl.setEightD(speed: v),
            ),
            const Divider(height: 12, color: Color(0x18FFFFFF)),
            _slider(
              'Panning depth',
              '${(lab.eightDDepth * 100).round()}%',
              lab.eightDDepth,
              0.0,
              1.0,
              (v) => ctrl.setEightD(depth: v),
            ),
          ],
        ),
      ),
    ];
  }

  // ===================== 2. AUDIO QUALITY (Screenshot 3) =====================

  List<Widget> _buildQuality(AudioLabState lab, AudioLabController ctrl, Color accent) {
    const tiers = [
      ('Lossless', 'Bit-perfect FLAC when available, falls back cleanly', 'FLAC'),
      ('High', 'Highest bitrate Opus / AAC stream', 'OPUS'),
      ('Auto', 'Adapts to your network connection', 'AUTO'),
      ('Low', 'Data-saving stream for slower connections', 'SAVER'),
    ];
    return [
      const Text('Audio Quality', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
      const SizedBox(height: 14),
      const Padding(
        padding: EdgeInsets.only(left: 4, bottom: 8),
        child: Text(
          'STREAMING TIER',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.0,
            color: CadenzaColors.textSecondary,
          ),
        ),
      ),
      GlassSurface(
        borderRadius: 20,
        child: Column(
          children: [
            for (var i = 0; i < tiers.length; i++) ...[
              if (i > 0) const Divider(height: 1, color: Color(0x16FFFFFF)),
              _qualityRow(
                tiers[i].$1,
                tiers[i].$2,
                tiers[i].$3,
                lab.audioQuality,
                accent,
                ctrl.setAudioQuality,
              ),
            ],
          ],
        ),
      ),
      const SizedBox(height: 18),
      const Padding(
        padding: EdgeInsets.only(left: 4, bottom: 8),
        child: Text(
          'LOSSLESS OPTIONS',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.0,
            color: CadenzaColors.textSecondary,
          ),
        ),
      ),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          children: [
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: (lab.losslessVerified ? const Color(0xFF34D399) : accent).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  lab.losslessVerified ? Icons.verified_rounded : Icons.shield_outlined,
                  size: 18,
                  color: lab.losslessVerified ? const Color(0xFF34D399) : accent,
                ),
              ),
              title: const Text('Lossless verification', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              subtitle: Text(
                lab.losslessVerified ? 'Session active — FLAC ready' : 'Quick check needed before FLAC streams',
                style: TextStyle(
                  fontSize: 11.8,
                  color: lab.losslessVerified ? const Color(0xFF34D399) : CadenzaColors.textSecondary,
                ),
              ),
              trailing: SpringTap(
                onTap: () => ctrl.verifyLossless(),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: lab.losslessVerified ? Colors.white.withValues(alpha: 0.10) : accent,
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    lab.losslessVerified ? 'Re-verify' : 'Verify',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w800,
                      color: lab.losslessVerified ? Colors.white : const Color(0xFF0B0D12),
                    ),
                  ),
                ),
              ),
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.music_note_rounded, size: 17, color: Colors.white),
              ),
              title: const Text('Use only studio version', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              value: lab.studioOnly,
              onChanged: ctrl.setStudioOnly,
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.bolt_rounded, size: 17, color: Colors.white),
              ),
              title: const Text(
                'Play standard quality first while lossless loads',
                style: TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
              ),
              value: lab.instantFallback,
              onChanged: ctrl.setInstantFallback,
            ),
            const Divider(height: 1, color: Color(0x16FFFFFF)),
            Padding(
              padding: const EdgeInsets.only(top: 10, bottom: 4),
              child: _slider(
                'Provider wait',
                '${lab.providerWaitSecs}s',
                lab.providerWaitSecs.toDouble().clamp(4.0, 15.0),
                4.0,
                15.0,
                (v) => ctrl.setProviderWaitSecs(v.round()),
              ),
            ),
          ],
        ),
      ),
    ];
  }

  Widget _qualityRow(
    String label,
    String subtitle,
    String badge,
    String current,
    Color accent,
    ValueChanged<String> onPick,
  ) {
    final selected = current == label;
    final isLossless = label == 'Lossless';
    final badgeFg = isLossless ? accent : Colors.white.withValues(alpha: 0.78);
    final badgeBg = isLossless
        ? accent.withValues(alpha: selected ? 0.26 : 0.14)
        : Colors.white.withValues(alpha: selected ? 0.14 : 0.08);
    return InkWell(
      onTap: () => onPick(label),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
        color: selected ? accent.withValues(alpha: 0.10) : Colors.transparent,
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white)),
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6.5, vertical: 2),
                        decoration: BoxDecoration(
                          color: badgeBg,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: badgeFg.withValues(alpha: 0.34), width: 1),
                        ),
                        child: Text(
                          badge,
                          style: TextStyle(
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: badgeFg,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: selected ? accent : CadenzaColors.textTertiary,
                  width: selected ? 6 : 1.6,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  // ===================== 3. EQUALIZER (Screenshots 4 & 5) =====================

  List<Widget> _buildEqualizer(AudioLabState lab, AudioLabController ctrl, Color accent) {
    const labels = ['60 Hz', '230 Hz', '910 Hz', '3.6k Hz', '7.5k Hz', '14k Hz'];
    return [
      const Text('Equalizer', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 18,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.volume_up_rounded, size: 17, color: Colors.white),
          ),
          title: const Text('Enable equalizer (alpha)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
          value: lab.eqEnabled,
          onChanged: ctrl.setEqEnabled,
        ),
      ),
      const SizedBox(height: 12),

      // 15 Presets
      Wrap(
        spacing: 7,
        runSpacing: 7,
        children: [
          for (final preset in kEqPresets.keys)
            GestureDetector(
              onTap: () => ctrl.setEqPreset(preset),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(
                  color: (lab.eqPreset == preset && lab.eqEnabled)
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  preset,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: (lab.eqPreset == preset && lab.eqEnabled) ? Colors.black : Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 14),

      // Live Glowing EQ Frequency Curve Graph
      Container(
        height: 118,
        width: double.infinity,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.48),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
        ),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 14),
        child: CustomPaint(painter: _EqCurvePainter(lab.eqBandsDb, lab.eqEnabled)),
      ),
      const SizedBox(height: 14),

      // 6 Frequency Sliders
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          children: [
            for (var i = 0; i < 6; i++)
              Row(
                children: [
                  SizedBox(
                    width: 52,
                    child: Text(labels[i], style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                  ),
                  Expanded(
                    child: SliderTheme(
                      data: SliderTheme.of(context).copyWith(
                        trackHeight: 3,
                        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 7),
                      ),
                      child: Slider(
                        value: lab.eqBandsDb[i].clamp(-12.0, 12.0),
                        min: -12.0,
                        max: 12.0,
                        activeColor: Colors.white,
                        inactiveColor: Colors.white.withValues(alpha: 0.16),
                        onChanged: (v) => ctrl.setEqBand(i, v),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 54,
                    child: Text(
                      '${lab.eqBandsDb[i] >= 0 ? '+' : ''}${lab.eqBandsDb[i].toStringAsFixed(1)} dB',
                      textAlign: TextAlign.right,
                      style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary),
                    ),
                  ),
                ],
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),

      // Headroom (Auto-preamp + Preamp slider — Screenshot 5)
      const Text('Headroom', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
      const SizedBox(height: 8),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Auto-preamp', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              value: lab.autoPreamp,
              onChanged: (v) => ctrl.setHeadroom(autoPreamp: v),
            ),
            const Divider(height: 8, color: Color(0x18FFFFFF)),
            _slider(
              'Preamp',
              '${lab.preampDb >= 0 ? '+' : ''}${lab.preampDb.toStringAsFixed(1)} dB',
              lab.preampDb,
              -12.0,
              12.0,
              (v) => ctrl.setHeadroom(preampDb: v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          onPressed: ctrl.resetEqToFlat,
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          child: const Text('Reset to Flat', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
        ),
      ),
    ];
  }

  // ===================== 4. PEAK LIMITER & METERS (Screenshot 6) =====================

  List<Widget> _buildLimiter(AudioLabState lab, AudioLabController ctrl, Color accent, bool playing) {
    return [
      const Text('Peak Limiter & Meters', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 14),
        child: Column(
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.10),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(Icons.volume_up_rounded, size: 17, color: Colors.white),
              ),
              title: const Text('Enable peak limiter', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
              value: lab.limiterEnabled,
              onChanged: (v) => ctrl.setLimiter(enabled: v),
            ),
            const Divider(height: 8, color: Color(0x18FFFFFF)),
            _slider(
              'Ceiling',
              '${lab.ceilingDb.toStringAsFixed(1)} dB',
              lab.ceilingDb,
              -12.0,
              0.0,
              (v) => ctrl.setLimiter(ceilingDb: v),
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      const Text('Live Output', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
      const SizedBox(height: 8),
      AnimatedBuilder(
        animation: _meterAnim,
        builder: (_, _) {
          final pan = cadenzaAudioHandler.eightDPan; // -1.0 Left .. +1.0 Right
          final leftWeight = (pan > 0 ? (1.0 - pan * 0.78) : 1.0).clamp(0.15, 1.0);
          final rightWeight = (pan < 0 ? (1.0 + pan * 0.78) : 1.0).clamp(0.15, 1.0);
          final ceilingScale = lab.limiterEnabled ? math.pow(10.0, lab.ceilingDb / 20.0).toDouble() : 1.0;
          final levelL = (playing && _hasLiveFft) ? (_liveRmsL * leftWeight * ceilingScale).clamp(0.0, 0.98) : 0.0;
          final levelR = (playing && _hasLiveFft) ? (_liveRmsR * rightWeight * ceilingScale).clamp(0.0, 0.98) : 0.0;
          final rmsDb = (playing && _hasLiveFft)
              ? (-42.0 + ((levelL + levelR) * 0.5) * 40.0).clamp(-80.0, lab.limiterEnabled ? lab.ceilingDb : 0.0)
              : -80.0;
          final panAlign = pan.clamp(-1.0, 1.0); // -1 = Left, +1 = Right

          return GlassSurface(
            borderRadius: 20,
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Real-time 18-band song PCM audio visualizer weighted by Left <-> Right stereo field
                SizedBox(
                  height: 66,
                  width: double.infinity,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: List.generate(18, (i) {
                      final sideWeight = i < 9
                          ? (leftWeight * (1.0 - (i / 18.0) * 0.25) + rightWeight * (i / 18.0) * 0.25)
                          : (rightWeight * (0.75 + ((i - 9) / 18.0) * 0.25) + leftWeight * (0.25 - ((i - 9) / 18.0) * 0.25));
                      final rawBand = (_hasLiveFft && playing) ? _smoothBands[i] : 0.06;
                      final wave = (_hasLiveFft && playing)
                          ? (rawBand * sideWeight * ceilingScale).clamp(0.06, 0.98)
                          : 0.06;
                      final col = wave > 0.85
                          ? const Color(0xFFEF4444)
                          : (wave > 0.65
                              ? const Color(0xFFF59E0B)
                              : Colors.white.withValues(alpha: (_hasLiveFft && playing) ? 0.88 : 0.18));
                      return Expanded(
                        child: Container(
                          height: 66 * wave,
                          margin: const EdgeInsets.symmetric(horizontal: 2),
                          decoration: BoxDecoration(
                            color: col,
                            borderRadius: BorderRadius.circular(3),
                          ),
                        ),
                      );
                    }),
                  ),
                ),
                const SizedBox(height: 14),
                // Live Stereo Position Indicator (shows exactly where audio is going Left <-> Right)
                Row(
                  children: [
                    Text(
                      'L',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: panAlign < -0.15 ? accent : CadenzaColors.textSecondary,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: SizedBox(
                        height: 12,
                        child: Stack(
                          alignment: Alignment.center,
                          children: [
                            Container(
                              height: 3,
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                            Align(
                              alignment: Alignment(playing ? panAlign : 0.0, 0.0),
                              child: Container(
                                width: 10,
                                height: 10,
                                decoration: BoxDecoration(
                                  color: playing ? accent : Colors.white.withValues(alpha: 0.45),
                                  shape: BoxShape.circle,
                                  boxShadow: playing
                                      ? [BoxShadow(color: accent.withValues(alpha: 0.55), blurRadius: 8)]
                                      : null,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'R',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                        color: panAlign > 0.15 ? accent : CadenzaColors.textSecondary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('L ${(levelL * 100).round()}%', style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary)),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: levelL,
                              minHeight: 4,
                              backgroundColor: Colors.white.withValues(alpha: 0.12),
                              valueColor: AlwaysStoppedAnimation<Color>(panAlign < -0.2 ? accent : Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('R ${(levelR * 100).round()}%', style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary)),
                          const SizedBox(height: 4),
                          ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: levelR,
                              minHeight: 4,
                              backgroundColor: Colors.white.withValues(alpha: 0.12),
                              valueColor: AlwaysStoppedAnimation<Color>(panAlign > 0.2 ? accent : Colors.white),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  'Loudness ${rmsDb.toStringAsFixed(1)} dBFS RMS${_hasLiveFft ? ' · Live FFT' : ''}',
                  style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                ),
              ],
            ),
          );
        },
      ),
    ];
  }

  // ===================== 5. REVERB =====================

  List<Widget> _buildReverb(AudioLabState lab, AudioLabController ctrl, Color accent) {
    return [
      const Text('Reverb', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        child: SwitchListTile(
          contentPadding: EdgeInsets.zero,
          secondary: Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(Icons.auto_awesome_outlined, size: 17, color: Colors.white),
          ),
          title: const Text('Enable reverb', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14.5)),
          value: lab.reverbEnabled,
          onChanged: (v) => ctrl.setReverb(enabled: v),
        ),
      ),
      const SizedBox(height: 12),
      // All 8 Desktop Reverb presets (Screenshot 4)
      Wrap(
        spacing: 7,
        runSpacing: 7,
        children: [
          for (final r in const [
            ('Room', 0.25, 0.32, 0.55),
            ('Studio', 0.28, 0.40, 0.50),
            ('Bathroom', 0.35, 0.28, 0.20),
            ('Plate', 0.40, 0.55, 0.30),
            ('Hall', 0.50, 0.78, 0.35),
            ('Cathedral', 0.62, 0.92, 0.28),
            ('Stadium', 0.55, 0.88, 0.45),
            ('Dreamy', 0.68, 0.95, 0.22),
          ])
            GestureDetector(
              onTap: () => ctrl.setReverb(
                enabled: true,
                preset: r.$1,
                mix: r.$2,
                roomSize: r.$3,
                damping: r.$4,
              ),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 160),
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
                decoration: BoxDecoration(
                  color: (lab.reverbPreset == r.$1 && lab.reverbEnabled)
                      ? Colors.white
                      : Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Text(
                  r.$1,
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: (lab.reverbPreset == r.$1 && lab.reverbEnabled) ? Colors.black : Colors.white,
                  ),
                ),
              ),
            ),
        ],
      ),
      const SizedBox(height: 14),
      // Thick pill-shaped Reverb Decay Envelope Graph (exact match to Screenshot 4)
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
        child: SizedBox(
          height: 82,
          width: double.infinity,
          child: CustomPaint(
            painter: _ReverbDecayPillPainter(
              roomSize: lab.reverbRoomSize,
              damping: lab.reverbDamping,
              active: lab.reverbEnabled,
            ),
          ),
        ),
      ),
      const SizedBox(height: 14),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            _slider(
              'Mix',
              '${(lab.reverbMix * 100).round()}%',
              lab.reverbMix,
              0.0,
              1.0,
              (v) => ctrl.setReverb(mix: v),
            ),
            const Divider(height: 10, color: Color(0x18FFFFFF)),
            _slider(
              'Room size',
              '${(lab.reverbRoomSize * 100).round()}%',
              lab.reverbRoomSize,
              0.0,
              1.0,
              (v) => ctrl.setReverb(roomSize: v),
            ),
            const Divider(height: 10, color: Color(0x18FFFFFF)),
            _slider(
              'Damping',
              '${(lab.reverbDamping * 100).round()}%',
              lab.reverbDamping,
              0.0,
              1.0,
              (v) => ctrl.setReverb(damping: v),
            ),
            const Divider(height: 10, color: Color(0x18FFFFFF)),
            _slider(
              'Stereo width',
              '${(lab.reverbWidth * 100).round()}%',
              lab.reverbWidth,
              0.0,
              1.0,
              (v) => ctrl.setReverb(width: v),
            ),
            const Divider(height: 10, color: Color(0x18FFFFFF)),
            _slider(
              'Pre-delay',
              '${lab.reverbPreDelayMs.round()} ms',
              lab.reverbPreDelayMs,
              0.0,
              100.0,
              (v) => ctrl.setReverb(preDelayMs: v),
            ),
            const Divider(height: 10, color: Color(0x18FFFFFF)),
            _slider(
              'Low cut',
              '${lab.reverbLowCutHz.round()} Hz',
              lab.reverbLowCutHz,
              20.0,
              500.0,
              (v) => ctrl.setReverb(lowCutHz: v),
            ),
          ],
        ),
      ),
    ];
  }

  // ===================== 6. SPEED & VIBE (Screenshot 7) =====================

  List<Widget> _buildSpeedVibe(AudioLabState lab, AudioLabController ctrl, Color accent) {
    return [
      const Text('Speed & Vibe', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
      const SizedBox(height: 12),
      const Text('Vibe presets', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
      const SizedBox(height: 8),
      GridView.builder(
        shrinkWrap: true,
        physics: const NeverScrollableScrollPhysics(),
        padding: EdgeInsets.zero,
        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: 2,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          mainAxisExtent: 74,
        ),
        itemCount: kVibePresets.length,
        itemBuilder: (_, i) {
          final v = kVibePresets[i];
          final active = lab.vibePreset == v.name;
          return GestureDetector(
            onTap: () => ctrl.applyVibePreset(v),
            child: GlassSurface(
              borderRadius: 16,
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          v.name,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: active ? accent : Colors.white,
                          ),
                        ),
                      ),
                      Text(
                        '${v.speed.toStringAsFixed(2)}×',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Text(
                    v.subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    style: const TextStyle(fontSize: 11, color: CadenzaColors.textSecondary),
                  ),
                ],
              ),
            ),
          );
        },
      ),
      const SizedBox(height: 16),
      const Text('Custom speed', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
      const SizedBox(height: 8),
      GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: Column(
          children: [
            _slider(
              'Custom playback speed',
              '${lab.playbackSpeed.toStringAsFixed(2)}×',
              lab.playbackSpeed,
              0.50,
              2.00,
              ctrl.setCustomSpeed,
            ),
            const Divider(height: 10, color: Color(0x18FFFFFF)),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.auto_awesome_rounded, size: 16, color: Colors.white),
              ),
              title: const Text('Pair with Reverb', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
              value: lab.pairWithReverb,
              onChanged: ctrl.setPairWithReverb,
            ),
          ],
        ),
      ),
      const SizedBox(height: 12),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton(
          onPressed: () => ctrl.applyVibePreset(kVibePresets.first),
          style: OutlinedButton.styleFrom(
            foregroundColor: Colors.white,
            side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
          ),
          child: const Text('Reset to Normal (1.00×)', style: TextStyle(fontWeight: FontWeight.w700, fontSize: 12.5)),
        ),
      ),
    ];
  }

  // ===================== 7. TRANSITION (Exact 5 Desktop Cards — Screenshot 5) =====================

  List<Widget> _buildTransition(AudioLabState lab, AudioLabController ctrl, Color accent) {
    const cards = <(String, String, double, int)>[
      ('Gapless', 'Seamless join', 0.04, 0),
      ('Crossfade', 'Custom overlap', 0.42, 6),
      ('Quick Mix', '2.5s DJ blend', 0.24, 3),
      ('Smooth Fade', '8s slow blend', 0.62, 8),
      ('Vinyl Cut', '0.8s crisp dip', 0.12, 1),
    ];

    Widget buildCard((String, String, double, int) c) {
      final selected = lab.transitionMode == c.$1;
      final isCross = c.$1 != 'Gapless';
      return SpringTap(
        pressedScale: 0.97,
        onTap: () => ctrl.setTransition(mode: c.$1, fadeSeconds: c.$4),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF141822).withValues(alpha: selected ? 0.88 : 0.68),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? Colors.white.withValues(alpha: 0.82) : Colors.white.withValues(alpha: 0.10),
              width: selected ? 1.3 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                height: 48,
                width: double.infinity,
                child: CustomPaint(
                  painter: _TransitionEnvelopeCardPainter(
                    overlap: c.$3,
                    crossfade: isCross,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          c.$1,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          c.$2,
                          style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  if (selected)
                    const Icon(Icons.check_rounded, size: 18, color: Colors.white),
                ],
              ),
            ],
          ),
        ),
      );
    }

    return [
      const Text('Transition', style: TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
      const SizedBox(height: 14),
      for (var i = 0; i < cards.length; i++) ...[
        buildCard(cards[i]),
        const SizedBox(height: 10),
      ],
      if (lab.transitionMode != 'Gapless') ...[
        const SizedBox(height: 4),
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: _slider(
            'Fade Duration',
            '${lab.fadeSeconds}s',
            lab.fadeSeconds.toDouble(),
            1,
            12,
            (v) => ctrl.setTransition(fadeSeconds: v.round()),
          ),
        ),
      ],
    ];
  }

  Widget _slider(
    String label,
    String valueLabel,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) {
    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.10),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(valueLabel, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
            ),
          ],
        ),
        Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          activeColor: Colors.white,
          inactiveColor: Colors.white.withValues(alpha: 0.18),
          onChanged: onChanged,
        ),
      ],
    );
  }
}

// ===================== LIVE GRAPHIC PAINTERS =====================

class _EqCurvePainter extends CustomPainter {
  final List<double> bands;
  final bool active;
  _EqCurvePainter(this.bands, this.active);

  @override
  void paint(Canvas canvas, Size size) {
    // Grid lines
    final gridPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.08)
      ..strokeWidth = 1;
    canvas.drawLine(Offset(0, size.height * 0.5), Offset(size.width, size.height * 0.5), gridPaint);
    for (var i = 0; i < bands.length; i++) {
      final x = (i / (bands.length - 1)) * size.width;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }

    final pts = <Offset>[];
    for (var i = 0; i < bands.length; i++) {
      final x = (i / (bands.length - 1)) * size.width;
      final norm = (-bands[i] / 12.0).clamp(-1.0, 1.0);
      final y = size.height * 0.5 + norm * (size.height * 0.40);
      pts.add(Offset(x, y));
    }

    final path = Path()..moveTo(pts.first.dx, pts.first.dy);
    for (var i = 0; i < pts.length - 1; i++) {
      final mid = Offset((pts[i].dx + pts[i + 1].dx) * 0.5, (pts[i].dy + pts[i + 1].dy) * 0.5);
      path.quadraticBezierTo(pts[i].dx, pts[i].dy, mid.dx, mid.dy);
    }
    path.lineTo(pts.last.dx, pts.last.dy);

    final glow = Paint()
      ..color = Colors.white.withValues(alpha: active ? 0.35 : 0.12)
      ..strokeWidth = 6
      ..style = PaintingStyle.stroke
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 5);
    canvas.drawPath(path, glow);

    final line = Paint()
      ..color = Colors.white.withValues(alpha: active ? 0.96 : 0.45)
      ..strokeWidth = 2.2
      ..style = PaintingStyle.stroke;
    canvas.drawPath(path, line);

    final dot = Paint()..color = Colors.white.withValues(alpha: active ? 1.0 : 0.5);
    for (final p in pts) {
      canvas.drawCircle(p, 3.2, dot);
    }
  }

  @override
  bool shouldRepaint(covariant _EqCurvePainter old) => old.bands != bands || old.active != active;
}

class _MiniEqPainter extends CustomPainter {
  final List<double> bands;
  final bool active;
  _MiniEqPainter(this.bands, this.active);

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path();
    for (var i = 0; i < bands.length; i++) {
      final x = (i / (bands.length - 1)) * size.width;
      final y = size.height * 0.5 + (-bands[i] / 12.0).clamp(-1.0, 1.0) * (size.height * 0.38);
      if (i == 0) {
        path.moveTo(x, y);
      } else {
        path.lineTo(x, y);
      }
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white.withValues(alpha: active ? 0.90 : 0.32)
        ..strokeWidth = 1.6
        ..style = PaintingStyle.stroke,
    );
  }

  @override
  bool shouldRepaint(covariant _MiniEqPainter old) => true;
}

class _MiniDotsPainter extends CustomPainter {
  final bool active;
  _MiniDotsPainter(this.active);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()..color = Colors.white.withValues(alpha: active ? 0.65 : 0.25);
    for (var i = 0; i < 10; i++) {
      canvas.drawCircle(Offset(i * (size.width / 10) + 2, size.height * 0.5), 1.3, p);
    }
  }

  @override
  bool shouldRepaint(covariant _MiniDotsPainter old) => old.active != active;
}

class _MiniReverbPainter extends CustomPainter {
  final double mix;
  final bool active;
  final bool big;
  _MiniReverbPainter(this.mix, this.active, {this.big = false});

  @override
  void paint(Canvas canvas, Size size) {
    final bars = big ? 24 : 11;
    final w = size.width / (bars * 1.8);
    final p = Paint()
      ..color = Colors.white.withValues(alpha: active ? 0.88 : 0.28)
      ..strokeWidth = w.clamp(1.6, 3.2)
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < bars; i++) {
      final x = (i / bars) * size.width + 2;
      final decay = math.exp(-i * (big ? 0.14 : 0.28) / (0.45 + mix));
      final h = (size.height * decay).clamp(2.0, size.height);
      canvas.drawLine(Offset(x, size.height), Offset(x, size.height - h), p);
    }
  }

  @override
  bool shouldRepaint(covariant _MiniReverbPainter old) => old.mix != mix || old.active != active;
}

class _MiniTransitionPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white.withValues(alpha: 0.72)
      ..strokeWidth = 1.4
      ..strokeCap = StrokeCap.round;
    for (var i = 0; i < 10; i++) {
      final x = (i / 9) * size.width;
      final h = (i == 4 || i == 5) ? size.height * 0.35 : size.height * 0.75;
      canvas.drawLine(Offset(x, (size.height - h) * 0.5), Offset(x, (size.height + h) * 0.5), p);
    }
  }

  @override
  bool shouldRepaint(covariant _MiniTransitionPainter old) => false;
}

/// Precision studio stereo-field spatializer scope (clean geometry, live L/R channel meters, zero gimmicks).
class _EightDOrbitPainter extends CustomPainter {
  final double phase;
  final double pan;
  final bool active;
  final Color accent;
  _EightDOrbitPainter({
    required this.phase,
    required this.pan,
    required this.active,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final c = Offset(size.width * 0.5, size.height * 0.5);
    final r = math.min(size.width * 0.30, size.height * 0.38);

    // Concentric precision reference rings
    for (final (frac, alpha) in const [(1.0, 0.20), (0.68, 0.10), (0.36, 0.07)]) {
      canvas.drawCircle(
        c,
        r * frac,
        Paint()
          ..color = Colors.white.withValues(alpha: active ? alpha : alpha * 0.55)
          ..style = PaintingStyle.stroke
          ..strokeWidth = frac > 0.95 ? 1.15 : 0.85,
      );
    }

    // Subtle studio crosshair axes (L-R & F-B)
    final axisPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.07)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(c.dx - r - 8, c.dy), Offset(c.dx + r + 8, c.dy), axisPaint);
    canvas.drawLine(Offset(c.dx, c.dy - r - 8), Offset(c.dx, c.dy + r + 8), axisPaint);

    // Flanking vertical L & R live balance meters
    final leftLvl = active ? ((1.0 - pan) * 0.5).clamp(0.10, 1.0) : 0.16;
    final rightLvl = active ? ((1.0 + pan) * 0.5).clamp(0.10, 1.0) : 0.16;

    void drawChannelMeter(String label, double x, double level, double glow) {
      const meterH = 68.0;
      const meterW = 5.0;
      final trackTop = c.dy - meterH * 0.5 + 8;
      final trackRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x - meterW * 0.5, trackTop, meterW, meterH),
        const Radius.circular(2.5),
      );
      canvas.drawRRect(trackRect, Paint()..color = Colors.white.withValues(alpha: 0.08));
      final fillH = (meterH * level).clamp(4.0, meterH);
      final fillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(x - meterW * 0.5, trackTop + (meterH - fillH), meterW, fillH),
        const Radius.circular(2.5),
      );
      canvas.drawRRect(
        fillRect,
        Paint()..color = active ? Color.lerp(accent, Colors.white, 0.22)! : Colors.white.withValues(alpha: 0.25),
      );

      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w800,
            letterSpacing: 0.6,
            color: Color.lerp(Colors.white.withValues(alpha: 0.42), accent, glow.clamp(0.0, 1.0)),
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, Offset(x - tp.width * 0.5, trackTop - tp.height - 6));
    }

    drawChannelMeter('L', c.dx - r - 26, leftLvl, active && pan < 0 ? -pan : 0.0);
    drawChannelMeter('R', c.dx + r + 26, rightLvl, active && pan > 0 ? pan : 0.0);

    // Minimal center reticle
    canvas.drawCircle(c, 5.5, Paint()..color = const Color(0xFF151924));
    canvas.drawCircle(
      c,
      5.5,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.36)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
    canvas.drawCircle(c, 1.8, Paint()..color = Colors.white.withValues(alpha: 0.85));

    // Orbiting spatial vector + clean trailing arc
    final orb = Offset(c.dx + math.cos(phase) * r, c.dy + math.sin(phase) * r);
    if (active) {
      canvas.drawLine(
        c,
        orb,
        Paint()
          ..color = accent.withValues(alpha: 0.28)
          ..strokeWidth = 1.15,
      );
      final sweepPath = Path()
        ..addArc(Rect.fromCircle(center: c, radius: r), phase - 0.95, 0.95);
      canvas.drawPath(
        sweepPath,
        Paint()
          ..color = accent.withValues(alpha: 0.45)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );
    }

    // Crisp minimal acoustic node
    if (active) {
      canvas.drawCircle(
        orb,
        11,
        Paint()
          ..color = accent.withValues(alpha: 0.36)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      );
    }
    canvas.drawCircle(orb, 5.8, Paint()..color = active ? accent : CadenzaColors.textSecondary);
    canvas.drawCircle(orb, 2.2, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(covariant _EightDOrbitPainter old) =>
      old.phase != phase || old.pan != pan || old.active != active;
}

class _TransitionPreviewPainter extends CustomPainter {
  final double overlap;
  final Color accent;
  final bool crossfade;

  _TransitionPreviewPainter({
    required this.overlap,
    required this.accent,
    required this.crossfade,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height * 0.5;
    final barCount = 32;
    final gap = size.width / barCount;
    final split = 0.5;
    final halfOv = overlap * 0.5;

    for (var i = 0; i < barCount; i++) {
      final x = (i + 0.5) * gap;
      final t = i / (barCount - 1);
      final env = 0.35 + 0.55 * math.sin(i * 0.92).abs();

      // Track A (outgoing)
      double alphaA;
      if (!crossfade) {
        alphaA = t < split ? 1.0 : 0.0;
      } else {
        final start = (split - halfOv).clamp(0.0, 1.0);
        final end = (split + halfOv).clamp(0.0, 1.0);
        alphaA = t <= start ? 1.0 : (t >= end ? 0.0 : 1.0 - (t - start) / (end - start));
      }
      if (alphaA > 0.02) {
        final h = size.height * 0.72 * env * (0.25 + 0.75 * alphaA);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(x, midY), width: 3.0, height: h),
            const Radius.circular(2),
          ),
          Paint()..color = Colors.white.withValues(alpha: 0.78 * alphaA),
        );
      }

      // Track B (incoming)
      double alphaB;
      if (!crossfade) {
        alphaB = t >= split ? 1.0 : 0.0;
      } else {
        final start = (split - halfOv).clamp(0.0, 1.0);
        final end = (split + halfOv).clamp(0.0, 1.0);
        alphaB = t <= start ? 0.0 : (t >= end ? 1.0 : (t - start) / (end - start));
      }
      if (alphaB > 0.02) {
        final h = size.height * 0.72 * (0.35 + 0.55 * math.cos(i * 1.15).abs()) * (0.25 + 0.75 * alphaB);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(center: Offset(x + 2.2, midY), width: 3.0, height: h),
            const Radius.circular(2),
          ),
          Paint()..color = accent.withValues(alpha: 0.88 * alphaB),
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _TransitionPreviewPainter old) =>
      old.overlap != overlap || old.crossfade != crossfade || old.accent != accent;
}

class _MiniSpectrumPainter extends CustomPainter {
  final List<double> bands;
  final bool active;

  _MiniSpectrumPainter({required this.bands, required this.active});

  @override
  void paint(Canvas canvas, Size size) {
    const count = 14;
    final step = size.width / count;
    for (var i = 0; i < count; i++) {
      final srcIdx = ((i * bands.length) / count).floor().clamp(0, bands.length - 1);
      final amp = active ? bands[srcIdx].clamp(0.14, 1.0) : 0.16;
      final h = (size.height * amp).clamp(2.5, size.height);
      final x = i * step + step * 0.5;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x - 1.1, size.height - h, 2.2, h),
          const Radius.circular(1.5),
        ),
        Paint()..color = Colors.white.withValues(alpha: active ? 0.84 : 0.28),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _MiniSpectrumPainter old) => true;
}

class _ReverbDecayPillPainter extends CustomPainter {
  final double roomSize;
  final double damping;
  final bool active;

  _ReverbDecayPillPainter({
    required this.roomSize,
    required this.damping,
    required this.active,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const count = 18;
    final gap = 3.0;
    final barW = ((size.width - gap * (count - 1)) / count).clamp(4.0, 22.0);
    final decayRate = 1.6 + (1.0 - roomSize) * 3.0 + damping * 1.8;

    for (var i = 0; i < count; i++) {
      final t = i / (count - 1);
      final env = math.exp(-t * decayRate);
      final h = (size.height * (0.07 + 0.93 * env)).clamp(4.5, size.height);
      final x = i * (barW + gap);
      final y = size.height - h;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(x, y, barW, h),
          Radius.circular(barW * 0.48),
        ),
        Paint()
          ..color = Colors.white.withValues(
            alpha: active ? (0.88 - 0.12 * t) : 0.22,
          ),
      );
    }
  }

  @override
  bool shouldRepaint(covariant _ReverbDecayPillPainter old) =>
      old.roomSize != roomSize || old.damping != damping || old.active != active;
}

class _TransitionEnvelopeCardPainter extends CustomPainter {
  final double overlap;
  final bool crossfade;

  _TransitionEnvelopeCardPainter({required this.overlap, required this.crossfade});

  @override
  void paint(Canvas canvas, Size size) {
    final midY = size.height * 0.5;
    final maxAmp = size.height * 0.44;
    const bars = 68;
    final padX = size.width * 0.04;
    final spanW = size.width - padX * 2;
    final halfOv = crossfade ? (overlap * 0.44).clamp(0.045, 0.38) : 0.016;
    final a = 0.5 - halfOv;
    final b = 0.5 + halfOv;

    // Smooth S-curve crossover factor in [-1.0, +1.0]:
    // +1.0 on Track A side, 0.0 at exact midpoint pinch, -1.0 on Track B side.
    double crossFactor(double t) {
      if (t <= a) return 1.0;
      if (t >= b) return -1.0;
      final u = (t - a) / (b - a);
      return math.cos(u * math.pi);
    }

    // 1. Dense fine vertical waveform bars strictly bounded inside the hourglass envelope
    for (var i = 0; i < bars; i++) {
      final t = i / (bars - 1);
      final x = padX + t * spanW;
      final edgeFade = (t < 0.10 ? t / 0.10 : (t > 0.90 ? (1.0 - t) / 0.10 : 1.0)).clamp(0.08, 1.0);
      final bound = crossFactor(t).abs();
      if (bound < 0.05) continue;

      // Natural musical waveform contour (matches Cadenza Desktop's organic peak profile)
      final contour = 0.56 +
          0.24 * math.sin(i * 0.55 + 0.4) +
          0.14 * math.cos(i * 1.25 - 0.8) +
          0.08 * math.sin(i * 2.3);
      final h = (maxAmp * 1.76 * bound * contour.clamp(0.32, 0.94)).clamp(2.0, maxAmp * 1.82 * bound);
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromCenter(center: Offset(x, midY), width: 1.55, height: h),
          const Radius.circular(1.0),
        ),
        Paint()..color = Colors.white.withValues(alpha: 0.72 * edgeFade),
      );
    }

    // 2. Two continuous hourglass envelope rails crossing cleanly at the midpoint (zero flat center line!)
    final rail1 = Path();
    final rail2 = Path();
    const steps = 96;
    for (var s = 0; s <= steps; s++) {
      final t = s / steps;
      final x = padX + t * spanW;
      final cf = crossFactor(t);
      final y1 = midY - maxAmp * cf;
      final y2 = midY + maxAmp * cf;
      if (s == 0) {
        rail1.moveTo(x, y1);
        rail2.moveTo(x, y2);
      } else {
        rail1.lineTo(x, y1);
        rail2.lineTo(x, y2);
      }
    }
    final railPaint = Paint()
      ..color = Colors.white.withValues(alpha: 0.62)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.25
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(rail1, railPaint);
    canvas.drawPath(rail2, railPaint);
  }

  @override
  bool shouldRepaint(covariant _TransitionEnvelopeCardPainter old) =>
      old.overlap != overlap || old.crossfade != crossfade;
}
