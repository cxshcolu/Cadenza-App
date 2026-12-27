import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/playback_prefs_provider.dart';
import '../providers/player_provider.dart';
import '../services/lyric_share_service.dart';
import '../services/lyrics_service.dart';
import '../services/media_cache_service.dart';
import '../services/romanize.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_mark.dart';
import 'cadenza_motion.dart';
import 'glass_surface.dart';
import 'synced_lyrics_view.dart';

const int kMaxShareLines = 6;

Future<void> showShareLyricsSheet(
  BuildContext context, {
  required SongItem song,
  required LyricsResult lyrics,
  required int initialLineIndex,
  List<String> translatedLines = const [],
}) {
  HapticFeedback.mediumImpact();
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.62),
    builder: (_) => ShareLyricsSheet(
      song: song,
      lyrics: lyrics,
      initialLineIndex: initialLineIndex,
      translatedLines: translatedLines,
    ),
  );
}

enum _ShareStep { selectLines, studio, share }

class ShareLyricsSheet extends ConsumerStatefulWidget {
  final SongItem song;
  final LyricsResult lyrics;
  final int initialLineIndex;
  final List<String> translatedLines;

  const ShareLyricsSheet({
    super.key,
    required this.song,
    required this.lyrics,
    required this.initialLineIndex,
    this.translatedLines = const [],
  });

  @override
  ConsumerState<ShareLyricsSheet> createState() => _ShareLyricsSheetState();
}

class _ShareLyricsSheetState extends ConsumerState<ShareLyricsSheet>
    with SingleTickerProviderStateMixin {
  final GlobalKey _captureKey = GlobalKey();
  late int _startIdx;
  late int _endIdx;
  _ShareStep _step = _ShareStep.selectLines;

  bool _isVideo = false;
  String _style = 'liquid_card'; // 'liquid_card' | 'cinematic' | 'studio'
  String _bgMode = 'flowing'; // 'flowing' | 'studio' | 'custom_image' | 'solid'
  double _brightness = 0.72;
  Color _solidColor = const Color(0xFF151926);
  String? _customBgPath;
  bool _showRomanized = false;
  bool _showTranslation = false;
  bool _hd1080 = true;

  bool _previewPlaying = false;
  Timer? _previewTimer;
  double _previewMs = 0;
  bool _exporting = false;
  String? _exportStatus;
  Map<String, bool> _installedApps = const {};
  late AnimationController _flowCtrl;

  @override
  void initState() {
    super.initState();
    final maxIdx = math.max(0, widget.lyrics.lines.length - 1);
    _startIdx = widget.initialLineIndex.clamp(0, maxIdx);
    _endIdx = _startIdx;
    _flowCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 12))..repeat();

    final prefs = ref.read(playbackPrefsProvider);
    _showRomanized = prefs.romanizeLyrics;
    _showTranslation = prefs.lyricsTranslateEnabled && widget.translatedLines.isNotEmpty;

    _loadInstalledApps();
  }

  Future<void> _loadInstalledApps() async {
    final apps = await LyricShareService.getInstalledApps();
    if (mounted) setState(() => _installedApps = apps);
  }

  @override
  void dispose() {
    _stopPreview();
    _flowCtrl.dispose();
    super.dispose();
  }

  List<LyricLine> get _selectedLines {
    if (widget.lyrics.lines.isEmpty) return const [];
    final s = _startIdx.clamp(0, widget.lyrics.lines.length - 1);
    final e = _endIdx.clamp(s, widget.lyrics.lines.length - 1);
    return widget.lyrics.lines.sublist(s, e + 1);
  }

  int get _selectedCount => (_endIdx - _startIdx + 1).clamp(1, kMaxShareLines);

  (int, int) get _selectedTimeRangeMs {
    final lines = _selectedLines;
    if (lines.isEmpty) return (0, 6000);
    final start = math.max(0, lines.first.time.inMilliseconds - 250);
    final last = lines.last;
    int end;
    if (last.end != null && last.end!.inMilliseconds > last.time.inMilliseconds) {
      end = last.end!.inMilliseconds + 550;
    } else if (_endIdx + 1 < widget.lyrics.lines.length) {
      end = widget.lyrics.lines[_endIdx + 1].time.inMilliseconds + 250;
    } else {
      end = last.time.inMilliseconds + 3200;
    }
    if (end <= start + 1800) end = start + 3500;
    return (start, end);
  }

  void _toggleLine(int idx) {
    HapticFeedback.selectionClick();
    if (idx == _startIdx && idx == _endIdx) return;

    if (idx < _startIdx) {
      final newCount = _endIdx - idx + 1;
      if (newCount > kMaxShareLines) {
        HapticFeedback.heavyImpact();
        setState(() {
          _startIdx = idx;
          _endIdx = idx + kMaxShareLines - 1;
        });
      } else {
        setState(() => _startIdx = idx);
      }
    } else if (idx > _endIdx) {
      final newCount = idx - _startIdx + 1;
      if (newCount > kMaxShareLines) {
        HapticFeedback.heavyImpact();
        setState(() {
          _endIdx = idx;
          _startIdx = idx - kMaxShareLines + 1;
        });
      } else {
        setState(() => _endIdx = idx);
      }
    } else {
      // Tapped inside selected range: trim from nearest edge
      if (idx == _startIdx) {
        setState(() => _startIdx = math.min(_endIdx, _startIdx + 1));
      } else if (idx == _endIdx) {
        setState(() => _endIdx = math.max(_startIdx, _endIdx - 1));
      } else {
        setState(() => _endIdx = idx);
      }
    }
  }

  void _togglePreview() {
    if (_previewPlaying) {
      _stopPreview();
      return;
    }
    final (startMs, endMs) = _selectedTimeRangeMs;
    setState(() {
      _previewPlaying = true;
      _previewMs = startMs.toDouble();
    });
    // Sync live audio player to the selected lyric slice!
    cadenzaAudioHandler.seek(Duration(milliseconds: startMs));
    cadenzaAudioHandler.play();
    _previewTimer?.cancel();
    _previewTimer = Timer.periodic(const Duration(milliseconds: 33), (_) {
      if (!mounted || !_previewPlaying) return;
      final cur = cadenzaAudioHandler.effectivePosition.inMilliseconds;
      if (cur >= endMs) {
        cadenzaAudioHandler.seek(Duration(milliseconds: startMs));
        setState(() => _previewMs = startMs.toDouble());
      } else {
        setState(() => _previewMs = cur.toDouble());
      }
    });
  }

  void _stopPreview() {
    _previewTimer?.cancel();
    _previewTimer = null;
    if (_previewPlaying && mounted) {
      setState(() => _previewPlaying = false);
    } else {
      _previewPlaying = false;
    }
  }

  Future<void> _pickCustomImage() async {
    final res = await FilePicker.platform.pickFiles(type: FileType.image);
    final path = res?.files.single.path;
    if (path != null && path.isNotEmpty && mounted) {
      setState(() {
        _customBgPath = path;
        _bgMode = 'custom_image';
      });
    }
  }

  String? _subLineFor(int absIdx, LyricLine line) {
    if (_showTranslation && absIdx < widget.translatedLines.length) {
      final t = widget.translatedLines[absIdx].trim();
      if (t.isNotEmpty && t.toLowerCase() != line.text.trim().toLowerCase()) {
        return t;
      }
    }
    if (_showRomanized) {
      final r = romanizeIfNonLatin(line.text)?.trim();
      if (r != null && r.isNotEmpty && r != line.text.trim()) return r;
    }
    return null;
  }

  Future<String?> _renderExportFile(ThemeSettings theme) async {
    _stopPreview();
    if (!_isVideo) {
      setState(() {
        _exporting = true;
        _exportStatus = 'Rendering high-res card…';
      });
      await Future<void>.delayed(const Duration(milliseconds: 40));
      final boundary = _captureKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final img = await boundary.toImage(pixelRatio: 3.0);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      final file = await LyricShareService.saveTempPng(data.buffer.asUint8List());
      return file.path;
    } else {
      setState(() {
        _exporting = true;
        _exportStatus = 'Rendering synced karaoke video…';
      });
      final (startMs, endMs) = _selectedTimeRangeMs;
      final coverPath = await LyricShareService.cacheCoverToFile(widget.song.thumbnail);
      String? audioSource = widget.song.isLocal ? widget.song.localPath : null;
      if (audioSource == null || audioSource.isEmpty) {
        audioSource = await MediaCacheService.instance.existingCachedAudio(widget.song.id);
      }
      final lines = _selectedLines;
      final subLines = <String?>[
        for (var i = 0; i < lines.length; i++) _subLineFor(_startIdx + i, lines[i]),
      ];
      return await LyricShareService.exportKaraokeVideo(
        width: _hd1080 ? 1080 : 720,
        height: _hd1080 ? 1920 : 1280,
        title: widget.song.title,
        artist: widget.song.artist,
        style: _style,
        bgMode: _bgMode,
        brightness: _brightness,
        liquidGlass: theme.liquidGlass,
        accentArgb: theme.accent.toARGB32(),
        solidArgb: _solidColor.toARGB32(),
        lines: lines,
        subLines: subLines,
        startMs: startMs,
        endMs: endMs,
        coverPath: coverPath,
        customBgPath: _customBgPath,
        audioSource: audioSource,
      );
    }
  }

  Future<void> _handleShareTarget(String target, ThemeSettings theme) async {
    if (_exporting) return;
    HapticFeedback.mediumImpact();
    try {
      final path = await _renderExportFile(theme);
      if (path == null || !mounted) return;
      final mime = _isVideo ? 'video/mp4' : 'image/png';
      if (target == 'save') {
        final ext = _isVideo ? 'mp4' : 'png';
        final clean = widget.song.title.replaceAll(RegExp(r'[^a-zA-Z0-9]+'), '_');
        final ok = await LyricShareService.saveToGallery(
          path: path,
          mime: mime,
          filename: 'Cadenza_${clean}_${DateTime.now().millisecondsSinceEpoch}.$ext',
        );
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ok ? 'Saved to Gallery (Cadenza folder)' : 'Could not save to gallery')),
          );
        }
      } else {
        await LyricShareService.shareFile(path: path, mime: mime, target: target);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _exporting = false;
          _exportStatus = null;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeSettingsProvider);
    final accent = theme.accent;
    final h = MediaQuery.of(context).size.height;

    return SizedBox(
      height: h * 0.90,
      child: GlassSurface(
        isModal: true,
        borderRadius: 28,
        fallbackColor: const Color(0xFF0E1119),
        child: SafeArea(
          top: false,
          child: Stack(
            children: [
              Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.28),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  _buildTopHeader(accent),
                  Expanded(
                    child: AnimatedSwitcher(
                      duration: const Duration(milliseconds: 260),
                      switchInCurve: CadenzaCurves.ios,
                      child: switch (_step) {
                        _ShareStep.selectLines => _buildSelectStep(theme),
                        _ShareStep.studio => _buildStudioStep(theme),
                        _ShareStep.share => _buildShareStep(theme),
                      },
                    ),
                  ),
                ],
              ),
              if (_exporting)
                Positioned.fill(
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.72),
                      borderRadius: BorderRadius.circular(28),
                    ),
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: accent, strokeWidth: 3),
                          const SizedBox(height: 16),
                          Text(
                            _exportStatus ?? 'Exporting…',
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w600,
                              color: Colors.white,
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
      ),
    );
  }

  Widget _buildTopHeader(Color accent) {
    final title = switch (_step) {
      _ShareStep.selectLines => 'Share Lyrics',
      _ShareStep.studio => 'Lyric Studio',
      _ShareStep.share => 'Share & Export',
    };
    return Padding(
      padding: const EdgeInsets.fromLTRB(18, 12, 14, 10),
      child: Row(
        children: [
          if (_step != _ShareStep.selectLines)
            SpringTap(
              onTap: () {
                _stopPreview();
                setState(() {
                  _step = _step == _ShareStep.share ? _ShareStep.studio : _ShareStep.selectLines;
                });
              },
              child: Container(
                width: 36,
                height: 36,
                margin: const EdgeInsets.only(right: 10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: const Icon(Icons.arrow_back_rounded, size: 18, color: Colors.white),
              ),
            ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: Colors.white,
                  ),
                ),
                Text(
                  '${widget.song.title} · ${widget.song.artist}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
                ),
              ],
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: accent.withValues(alpha: 0.45)),
            ),
            child: Text(
              '$_selectedCount / $kMaxShareLines lines',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: accent),
            ),
          ),
          const SizedBox(width: 6),
          SpringTap(
            onTap: () => Navigator.of(context).pop(),
            child: Container(
              width: 34,
              height: 34,
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.close_rounded, size: 18, color: Colors.white70),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSelectStep(ThemeSettings theme) {
    final accent = theme.accent;
    return Column(
      key: const ValueKey('step-select'),
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 4),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(3),
            child: LinearProgressIndicator(
              value: _selectedCount / kMaxShareLines,
              minHeight: 4,
              backgroundColor: Colors.white.withValues(alpha: 0.10),
              valueColor: AlwaysStoppedAnimation<Color>(accent),
            ),
          ),
        ),
        const Padding(
          padding: EdgeInsets.fromLTRB(18, 4, 18, 8),
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Tap up to 6 connected lines to include in your card or karaoke video.',
              style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
            ),
          ),
        ),
        Expanded(
          child: ListView.builder(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            itemCount: widget.lyrics.lines.length,
            itemBuilder: (_, i) {
              final line = widget.lyrics.lines[i];
              final selected = i >= _startIdx && i <= _endIdx;
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: SpringTap(
                  onTap: () => _toggleLine(i),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 200),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
                    decoration: BoxDecoration(
                      color: selected
                          ? accent.withValues(alpha: theme.liquidGlass ? 0.22 : 0.28)
                          : Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(15),
                      border: Border.all(
                        color: selected
                            ? accent.withValues(alpha: 0.85)
                            : Colors.white.withValues(alpha: 0.08),
                        width: selected ? 1.4 : 1.0,
                      ),
                    ),
                    child: Text(
                      line.text,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        color: selected ? Colors.white : Colors.white.withValues(alpha: 0.65),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(18, 8, 18, 16),
          child: SpringTap(
            onTap: () => setState(() => _step = _ShareStep.studio),
            child: Container(
              width: double.infinity,
              height: 52,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.center,
              child: const Text(
                'Customize',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: Color(0xFF0B0D12)),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildStudioStep(ThemeSettings theme) {
    final accent = theme.accent;
    final hasSynced = widget.lyrics.synced;
    final swatches = <Color>[
      accent,
      const Color(0xFF151926),
      const Color(0xFF1E3A5F),
      const Color(0xFF3A1F47),
      const Color(0xFF143D33),
      const Color(0xFF4A251B),
      const Color(0xFF0B0D12),
    ];

    return SingleChildScrollView(
      key: const ValueKey('step-studio'),
      padding: const EdgeInsets.fromLTRB(18, 4, 18, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Center(
            child: SizedBox(
              width: 224,
              child: AspectRatio(
                aspectRatio: 9 / 16,
                child: Stack(
                  alignment: Alignment.center,
                  children: [
                    RepaintBoundary(
                      key: _captureKey,
                      child: _buildPreviewCard(theme),
                    ),
                    if (_isVideo)
                      SpringTap(
                        onTap: _togglePreview,
                        child: Container(
                          width: 54,
                          height: 54,
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.56),
                            shape: BoxShape.circle,
                            border: Border.all(color: Colors.white.withValues(alpha: 0.30)),
                          ),
                          child: Icon(
                            _previewPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: Colors.white,
                            size: 30,
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Static vs Karaoke Video Segmented Switcher
          Container(
            padding: const EdgeInsets.all(4),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.06),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: _segOption(
                    label: 'Static Image',
                    icon: Icons.image_rounded,
                    active: !_isVideo,
                    accent: accent,
                    onTap: () {
                      _stopPreview();
                      setState(() => _isVideo = false);
                    },
                  ),
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: _segOption(
                    label: hasSynced ? 'Karaoke Video' : 'Video (Sync Needed)',
                    icon: Icons.videocam_rounded,
                    active: _isVideo,
                    accent: accent,
                    onTap: () {
                      if (!hasSynced) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('This track only has plain lyrics — Static Image is available.')),
                        );
                        return;
                      }
                      setState(() => _isVideo = true);
                    },
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Layout Style Chips
          const Text('Style', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
          const SizedBox(height: 8),
          Row(
            children: [
              _chip('Liquid Card', _style == 'liquid_card', accent, () => setState(() => _style = 'liquid_card')),
              const SizedBox(width: 8),
              _chip('Cinematic', _style == 'cinematic', accent, () => setState(() => _style = 'cinematic')),
              const SizedBox(width: 8),
              _chip('Studio', _style == 'studio', accent, () => setState(() {
                _style = 'studio';
                _bgMode = 'studio';
              })),
            ],
          ),
          const SizedBox(height: 14),

          // Background Chips
          const Text('Background', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _chip(_isVideo ? 'Flowing Cover' : 'Album Colors', _bgMode == 'flowing', accent, () => setState(() => _bgMode = 'flowing')),
              _chip('Studio Glow', _bgMode == 'studio', accent, () => setState(() => _bgMode = 'studio')),
              _chip('Solid Color', _bgMode == 'solid', accent, () => setState(() => _bgMode = 'solid')),
              _chip('Custom Photo', _bgMode == 'custom_image', accent, _pickCustomImage),
            ],
          ),
          if (_bgMode == 'solid') ...[
            const SizedBox(height: 12),
            Row(
              children: [
                for (final c in swatches)
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: SpringTap(
                      onTap: () => setState(() => _solidColor = c),
                      child: Container(
                        width: 30,
                        height: 30,
                        decoration: BoxDecoration(
                          color: c,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: _solidColor == c ? Colors.white : Colors.white24,
                            width: _solidColor == c ? 2.4 : 1,
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ],
          const SizedBox(height: 12),

          // Brightness slider
          Row(
            children: [
              const Text('Brightness', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary)),
              const Spacer(),
              Text('${(_brightness * 100).round()}%', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent)),
            ],
          ),
          Slider(
            value: _brightness,
            min: 0.25,
            max: 1.0,
            activeColor: accent,
            inactiveColor: Colors.white12,
            onChanged: (v) => setState(() => _brightness = v),
          ),

          // Romanization & Translation toggles
          Row(
            children: [
              Expanded(
                child: _miniToggle('Romanization', _showRomanized, accent, (v) => setState(() => _showRomanized = v)),
              ),
              if (widget.translatedLines.isNotEmpty) ...[
                const SizedBox(width: 8),
                Expanded(
                  child: _miniToggle('Translation', _showTranslation, accent, (v) => setState(() => _showTranslation = v)),
                ),
              ],
            ],
          ),
          const SizedBox(height: 16),

          SpringTap(
            onTap: () {
              _stopPreview();
              setState(() => _step = _ShareStep.share);
            },
            child: Container(
              width: double.infinity,
              height: 52,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.center,
              child: const Text(
                'Continue to Share',
                style: TextStyle(fontSize: 15.5, fontWeight: FontWeight.w800, color: Color(0xFF0B0D12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildShareStep(ThemeSettings theme) {
    final accent = theme.accent;
    final targets = <(String, String, IconData, Color, bool)>[
      ('instagram_story', 'IG Story', Icons.auto_awesome_rounded, const Color(0xFFE1306C), _installedApps['instagram'] ?? true),
      ('instagram', 'Instagram', Icons.camera_alt_rounded, const Color(0xFFC13584), _installedApps['instagram'] ?? true),
      ('facebook_story', 'FB Story', Icons.amp_stories_rounded, const Color(0xFF1877F2), _installedApps['facebook'] ?? true),
      ('facebook', 'Facebook', Icons.facebook_rounded, const Color(0xFF1877F2), _installedApps['facebook'] ?? true),
      ('discord', 'Discord', Icons.forum_rounded, const Color(0xFF5865F2), _installedApps['discord'] ?? true),
      ('save', 'Save', Icons.download_rounded, accent, true),
      ('system', 'More', Icons.share_rounded, Colors.white70, true),
    ];

    return SingleChildScrollView(
      key: const ValueKey('step-share'),
      padding: const EdgeInsets.fromLTRB(18, 6, 18, 22),
      child: Column(
        children: [
          SizedBox(
            width: 188,
            child: AspectRatio(
              aspectRatio: 9 / 16,
              child: RepaintBoundary(
                key: _captureKey,
                child: _buildPreviewCard(theme),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_isVideo) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Text('Quality', style: TextStyle(fontSize: 13, color: CadenzaColors.textSecondary)),
                const SizedBox(width: 12),
                _chip('1080p', _hd1080, accent, () => setState(() => _hd1080 = true)),
                const SizedBox(width: 8),
                _chip('720p', !_hd1080, accent, () => setState(() => _hd1080 = false)),
              ],
            ),
            const SizedBox(height: 16),
          ],
          const Align(
            alignment: Alignment.centerLeft,
            child: Text(
              'Share to',
              style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary),
            ),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 14,
            runSpacing: 14,
            alignment: WrapAlignment.center,
            children: [
              for (final (key, label, ic, col, installed) in targets)
                SpringTap(
                  onTap: () => _handleShareTarget(key, theme),
                  child: Opacity(
                    opacity: installed ? 1.0 : 0.45,
                    child: SizedBox(
                      width: 68,
                      child: Column(
                        children: [
                          Container(
                            width: 54,
                            height: 54,
                            decoration: BoxDecoration(
                              color: col.withValues(alpha: 0.18),
                              shape: BoxShape.circle,
                              border: Border.all(color: col.withValues(alpha: 0.55)),
                            ),
                            child: Icon(ic, color: col, size: 24),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          SpringTap(
            onTap: () => _handleShareTarget('system', theme),
            child: Container(
              width: double.infinity,
              height: 52,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.center,
              child: Text(
                _isVideo ? 'Export Karaoke Video & Share' : 'Export Card & Share',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF0B0D12)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPreviewCard(ThemeSettings theme) {
    final accent = theme.accent;
    final lines = _selectedLines;
    final (startMs, endMs) = _selectedTimeRangeMs;
    final activeMs = _previewPlaying ? _previewMs : ((startMs + endMs) * 0.45);
    final dimAlpha = (1.0 - _brightness * 0.85).clamp(0.10, 0.82);

    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: AnimatedBuilder(
        animation: _flowCtrl,
        builder: (_, _) {
          final t = _flowCtrl.value * math.pi * 2;
          return Stack(
            fit: StackFit.expand,
            children: [
              // 1. Background Layer
              if (_bgMode == 'solid')
                Container(color: _solidColor)
              else if (_bgMode == 'studio')
                Container(
                  color: const Color(0xFF090B10),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: RadialGradient(
                        center: Alignment(math.sin(t) * 0.25, -0.18 + math.cos(t) * 0.15),
                        radius: 1.15,
                        colors: [accent.withValues(alpha: 0.40), Colors.transparent],
                      ),
                    ),
                  ),
                )
              else if (_bgMode == 'custom_image' && _customBgPath != null && File(_customBgPath!).existsSync())
                Image.file(File(_customBgPath!), fit: BoxFit.cover)
              else
                Transform.scale(
                  scale: _isVideo ? (1.28 + 0.06 * math.sin(t)) : 1.24,
                  child: ImageFiltered(
                    imageFilter: ui.ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                    child: widget.song.thumbnail.startsWith('http')
                        ? CachedNetworkImage(imageUrl: widget.song.thumbnail, fit: BoxFit.cover)
                        : Container(color: const Color(0xFF151926)),
                  ),
                ),

              // Brightness / legibility dim veil
              Container(color: const Color(0xFF07090E).withValues(alpha: dimAlpha)),

              // 2. Card / Cinematic Content
              Padding(
                padding: EdgeInsets.all(_style == 'liquid_card' ? 14 : 16),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: _style == 'liquid_card'
                      ? BoxDecoration(
                          color: const Color(0xFF10141F).withValues(alpha: theme.liquidGlass ? 0.56 : 0.88),
                          borderRadius: BorderRadius.circular(18),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: theme.liquidGlass ? 0.22 : 0.10),
                          ),
                        )
                      : null,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Track header
                      Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(7),
                            child: SizedBox(
                              width: 30,
                              height: 30,
                              child: widget.song.thumbnail.startsWith('http')
                                  ? CachedNetworkImage(imageUrl: widget.song.thumbnail, fit: BoxFit.cover)
                                  : Container(color: accent.withValues(alpha: 0.25)),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: Colors.white),
                                ),
                                Text(
                                  widget.song.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(fontSize: 8.5, color: Colors.white.withValues(alpha: 0.72)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Selected Lyrics (1..6 lines) with live karaoke glow in Video mode
                      Expanded(
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < lines.length; i++) ...[
                              _buildPreviewLyricLine(i, lines[i], activeMs, accent),
                              const SizedBox(height: 6),
                            ],
                          ],
                        ),
                      ),

                      // Authentic Cadenza mark footer
                      Row(
                        children: [
                          CadenzaMark(size: 16, arcColor: accent, showBadge: false),
                          const SizedBox(width: 6),
                          Text(
                            'Cadenza',
                            style: TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              color: Colors.white.withValues(alpha: 0.85),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _buildPreviewLyricLine(int relIdx, LyricLine line, double activeMs, Color accent) {
    final lStart = line.time.inMilliseconds;
    final lines = _selectedLines;
    final lEnd = line.end?.inMilliseconds ??
        (relIdx + 1 < lines.length ? lines[relIdx + 1].time.inMilliseconds : lStart + 2800);
    final isActive = _isVideo && activeMs >= lStart && activeMs <= lEnd;
    final isPast = _isVideo && activeMs > lEnd;
    final fs = _selectedCount <= 3 ? 14.0 : (_selectedCount <= 4 ? 12.2 : 10.5);
    final sub = _subLineFor(_startIdx + relIdx, line);

    final Widget mainLine = isActive
        ? SmoothKaraokeLine(
            line: line,
            lineEnd: Duration(milliseconds: lEnd),
            position: Duration(milliseconds: activeMs.round()),
            fontSize: fs,
            textAlign: TextAlign.left,
            bloom: true,
            accent: accent,
          )
        : Text(
            line.text,
            style: TextStyle(
              fontSize: fs,
              height: 1.22,
              fontWeight: FontWeight.w800,
              color: !_isVideo
                  ? Colors.white
                  : (isPast ? Colors.white.withValues(alpha: 0.85) : Colors.white.withValues(alpha: 0.34)),
            ),
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        mainLine,
        if (sub != null)
          Padding(
            padding: const EdgeInsets.only(top: 1.5),
            child: Text(
              sub,
              style: TextStyle(
                fontSize: (fs * 0.66).clamp(7.5, 10.0),
                color: Colors.white.withValues(alpha: (!_isVideo || isActive) ? 0.78 : 0.35),
              ),
            ),
          ),
      ],
    );
  }

  Widget _segOption({
    required String label,
    required IconData icon,
    required bool active,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        height: 40,
        decoration: BoxDecoration(
          color: active ? accent : Colors.transparent,
          borderRadius: BorderRadius.circular(11),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 16, color: active ? const Color(0xFF0B0D12) : Colors.white70),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w700,
                color: active ? const Color(0xFF0B0D12) : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _chip(String label, bool active, Color accent, VoidCallback onTap) {
    return SpringTap(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(11),
          border: Border.all(
            color: active ? accent : Colors.white.withValues(alpha: 0.10),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w700,
            color: active ? accent : Colors.white70,
          ),
        ),
      ),
    );
  }

  Widget _miniToggle(String label, bool value, Color accent, ValueChanged<bool> onChanged) {
    return SpringTap(
      onTap: () => onChanged(!value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: value ? accent.withValues(alpha: 0.65) : Colors.white12),
        ),
        child: Row(
          children: [
            Expanded(
              child: Text(label, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white)),
            ),
            Icon(
              value ? Icons.check_circle_rounded : Icons.circle_outlined,
              size: 18,
              color: value ? accent : Colors.white38,
            ),
          ],
        ),
      ),
    );
  }
}
