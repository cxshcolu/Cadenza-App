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
import 'package:just_audio/just_audio.dart';
import 'package:video_player/video_player.dart';
import '../models/song.dart';
import '../providers/playback_prefs_provider.dart';
import '../providers/player_provider.dart';
import '../providers/toast_provider.dart';
import '../services/animated_cover_service.dart';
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
      useRootNavigator: true,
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
    with TickerProviderStateMixin {
  final GlobalKey _captureKey = GlobalKey();
  late final ScrollController _selectScroll;
  late final List<GlobalKey> _lineKeys;
  late int _startIdx;
  late int _endIdx;
  _ShareStep _step = _ShareStep.selectLines;

  bool _isVideo = false;
  String _style = 'liquid_card'; // 'liquid_card' | 'cinematic' | 'studio'
  String _bgMode = 'flowing'; // 'flowing' | 'animated_cover' | 'studio' | 'custom_image' | 'solid'
  double _brightness = 0.72;
  Color _solidColor = const Color(0xFF151926);
  String? _customBgPath;
  bool _showRomanized = false;
  bool _showTranslation = false;
  bool _hd1080 = true;

  VideoPlayerController? _ownedAnimCtrl;
  bool _hasAnimatedCover = false;
  String? _animatedCoverUrl;

  AudioPlayer? _previewPlayer;
  bool _previewLoaded = false;
  bool _previewLoading = false;
  bool _mainWasPlaying = false;
  bool _previewPlaying = false;
  Timer? _previewTimer;
  double _previewMs = 0;
  bool _exporting = false;
  double _exportProgress = 0.0;
  String? _exportStatus;
  String? _sheetNotice;
  bool _sheetNoticeError = false;
  Timer? _sheetNoticeTimer;
  Map<String, Uint8List> _installedAppIcons = const {};
  late AnimationController _flowCtrl;
  late AnimationController _morphCtrl;

  @override
  void initState() {
    super.initState();
    final maxIdx = math.max(0, widget.lyrics.lines.length - 1);
    _startIdx = widget.initialLineIndex.clamp(0, maxIdx);
    _endIdx = _startIdx;
    _lineKeys = List.generate(widget.lyrics.lines.length, (_) => GlobalKey());
    _selectScroll = ScrollController(
      initialScrollOffset: math.max(0.0, (_startIdx - 2) * 68.0),
    );
    _flowCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 8))..repeat();
    _morphCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 520))
      ..forward();

    final prefs = ref.read(playbackPrefsProvider);
    _showRomanized = prefs.romanizeLyrics;
    _showTranslation = prefs.lyricsTranslateEnabled && widget.translatedLines.isNotEmpty;

    final existingAnim = AnimatedCoverService.instance.readyControllerFor(widget.song.id);
    if (existingAnim != null) {
      _hasAnimatedCover = true;
      unawaited(_ensureAnimatedCoverPlaying());
    } else {
      unawaited(_probeAnimatedCover());
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _startIdx < _lineKeys.length ? _lineKeys[_startIdx].currentContext : null;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.34,
          duration: Duration.zero,
        );
      }
    });

    _loadInstalledApps();
  }

  Future<void> _probeAnimatedCover() async {
    try {
      final url = await AnimatedCoverService.instance.resolveAnimatedCoverUrl(widget.song);
      if (!mounted || url == null || url.isEmpty) return;
      _animatedCoverUrl = url;
      setState(() => _hasAnimatedCover = true);
      // Pre-warm immediately so tapping "Moving Cover" plays on frame 0!
      unawaited(_ensureAnimatedCoverPlaying());
    } catch (_) {}
  }

  VideoPlayerController? get _activeAnimCtrl {
    if (_ownedAnimCtrl != null && _ownedAnimCtrl!.value.isInitialized) {
      return _ownedAnimCtrl;
    }
    final shared = AnimatedCoverService.instance.readyControllerFor(widget.song.id);
    if (shared != null && shared.value.isInitialized) {
      return shared;
    }
    return null;
  }

  bool _initializingAnim = false;

  Future<void> _ensureAnimatedCoverPlaying() async {
    // Also ensure shared controller keeps playing if we fall back to it briefly
    final shared = AnimatedCoverService.instance.readyControllerFor(widget.song.id);
    if (shared != null && shared.value.isInitialized && !shared.value.isPlaying) {
      unawaited(shared.play());
    }

    if (_ownedAnimCtrl != null) {
      if (_ownedAnimCtrl!.value.isInitialized && !_ownedAnimCtrl!.value.isPlaying) {
        unawaited(_ownedAnimCtrl!.play());
      }
      return;
    }
    if (_initializingAnim) return;
    _initializingAnim = true;
    try {
      final url = _animatedCoverUrl ?? await AnimatedCoverService.instance.resolveAnimatedCoverUrl(widget.song);
      if (!mounted || url == null || url.isEmpty) return;
      _animatedCoverUrl = url;
      final ctrl = VideoPlayerController.networkUrl(
        Uri.parse(url),
        httpHeaders: const {
          'Origin': 'https://music.apple.com',
          'Referer': 'https://music.apple.com/',
        },
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      await ctrl.initialize();
      if (!mounted) {
        unawaited(ctrl.dispose());
        return;
      }
      await ctrl.setLooping(true);
      await ctrl.setVolume(0.0);
      await ctrl.play();
      if (mounted) {
        setState(() {
          _ownedAnimCtrl = ctrl;
          _hasAnimatedCover = true;
        });
      }
    } catch (_) {
    } finally {
      _initializingAnim = false;
    }
  }

  Future<void> _loadInstalledApps() async {
    final apps = await LyricShareService.getInstalledAppIcons();
    if (mounted) setState(() => _installedAppIcons = apps);
  }

  @override
  void dispose() {
    LyricShareService.setExportProgressListener(null);
    _sheetNoticeTimer?.cancel();
    _stopPreview(restoreMain: true);
    _previewPlayer?.dispose();
    _ownedAnimCtrl?.dispose();
    _selectScroll.dispose();
    _flowCtrl.dispose();
    _morphCtrl.dispose();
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
        setState(() {
          _startIdx = idx;
          _endIdx = idx;
        });
      } else {
        setState(() => _startIdx = idx);
      }
    } else if (idx > _endIdx) {
      final newCount = idx - _startIdx + 1;
      if (newCount > kMaxShareLines) {
        setState(() {
          _startIdx = idx;
          _endIdx = idx;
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

  Future<AudioSource?> _resolvePreviewAudioSource() async {
    // 1. Local file or cached audio file on disk
    String? audioPath = widget.song.isLocal ? widget.song.localPath : null;
    if (audioPath == null || audioPath.isEmpty) {
      audioPath = await MediaCacheService.instance.existingCachedAudio(widget.song.id);
    }
    if (audioPath != null && audioPath.isNotEmpty && File(audioPath).existsSync()) {
      return AudioSource.file(audioPath);
    }

    // 2. Localhost chunked Range proxy (instant for currently streaming tracks)
    final proxy = cadenzaAudioHandler.streamProxy;
    if (proxy != null && proxy.port > 0) {
      return AudioSource.uri(proxy.registerSongUrl(widget.song));
    }

    // 3. Direct stream resolver fallback
    final resolver = cadenzaAudioHandler.streamResolver;
    if (resolver != null) {
      final resolved = await resolver(widget.song, forceRefresh: false);
      if (resolved != null && resolved.url.isNotEmpty) {
        if (resolved.isLocalFile && File(resolved.url).existsSync()) {
          return AudioSource.file(resolved.url);
        }
        return AudioSource.uri(
          Uri.parse(resolved.url),
          headers: {
            if (resolved.userAgent.isNotEmpty) 'User-Agent': resolved.userAgent,
          },
        );
      }
    }
    return null;
  }

  Future<void> _togglePreview() async {
    if (_previewPlaying) {
      _stopPreview(restoreMain: true);
      return;
    }
    if (_previewLoading) return;
    final (startMs, endMs) = _selectedTimeRangeMs;
    final offsetMs = ref.read(themeSettingsProvider).lyricsOffsetMs;
    final audioStartMs = math.max(0, startMs - offsetMs);
    setState(() {
      _previewPlaying = true;
      _previewLoading = true;
      _previewMs = startMs.toDouble();
    });

    // Pause main player temporarily without changing its position, and play via a dedicated preview AudioPlayer!
    _mainWasPlaying = cadenzaAudioHandler.player.playing;
    if (_mainWasPlaying) {
      await cadenzaAudioHandler.pause();
    }

    try {
      // Never steal Android AudioFocus or interrupt CadenzaAudioHandler's AudioSession!
      _previewPlayer ??= AudioPlayer(
        handleAudioSessionActivation: false,
        handleInterruptions: false,
      );
      if (!_previewLoaded) {
        final src = await _resolvePreviewAudioSource();
        if (!mounted || !_previewPlaying) return;
        if (src != null) {
          await _previewPlayer!.setAudioSource(src, initialPosition: Duration(milliseconds: audioStartMs));
          _previewLoaded = true;
        }
      } else {
        await _previewPlayer!.seek(Duration(milliseconds: audioStartMs));
      }
      if (!mounted || !_previewPlaying) return;
      if (_previewLoaded) {
        unawaited(_previewPlayer!.play());
      }
    } catch (_) {
      _previewLoaded = false;
    } finally {
      if (mounted) setState(() => _previewLoading = false);
    }

    if (!mounted || !_previewPlaying) return;
    final startedAt = DateTime.now();
    _previewTimer?.cancel();
    _previewTimer = Timer.periodic(const Duration(milliseconds: 24), (_) {
      if (!mounted || !_previewPlaying) return;
      final pp = _previewPlayer;
      int cur;
      if (pp != null && _previewLoaded && pp.playing) {
        final rawPos = pp.position.inMilliseconds;
        // Wait until ExoPlayer settles near audioStartMs before reading its clock
        if ((rawPos - audioStartMs).abs() < (endMs - startMs) + 4000) {
          cur = rawPos + offsetMs;
        } else {
          final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
          cur = startMs + (elapsed % math.max(1000, endMs - startMs));
        }
      } else {
        final elapsed = DateTime.now().difference(startedAt).inMilliseconds;
        final span = math.max(1000, endMs - startMs);
        cur = startMs + (elapsed % span);
      }
      if (cur >= endMs) {
        if (pp != null && _previewLoaded) {
          pp.seek(Duration(milliseconds: audioStartMs));
        }
        setState(() => _previewMs = startMs.toDouble());
      } else {
        setState(() => _previewMs = cur.clamp(startMs, endMs).toDouble());
      }
    });
  }

  void _stopPreview({bool restoreMain = false}) {
    _previewTimer?.cancel();
    _previewTimer = null;
    try {
      _previewPlayer?.pause();
    } catch (_) {}
    if (restoreMain && _mainWasPlaying) {
      _mainWasPlaying = false;
      cadenzaAudioHandler.play();
    }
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

  void _showExportNotice(String message, {bool isError = false}) {
    _sheetNoticeTimer?.cancel();
    ref.read(toastProvider.notifier).show(message, isError: isError);
    if (!mounted) return;
    setState(() {
      _sheetNotice = message;
      _sheetNoticeError = isError;
    });
    _sheetNoticeTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) setState(() => _sheetNotice = null);
    });
  }

  Future<String?> _renderExportFile(ThemeSettings theme) async {
    _stopPreview();
    if (!_isVideo) {
      setState(() {
        _exporting = true;
        _exportProgress = 0.25;
        _exportStatus = 'Capturing high-res lyric card…';
      });
      await Future<void>.delayed(const Duration(milliseconds: 45));
      final boundary = _captureKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
      if (boundary == null) return null;
      final img = await boundary.toImage(pixelRatio: 3.0);
      if (mounted) setState(() => _exportProgress = 0.72);
      final data = await img.toByteData(format: ui.ImageByteFormat.png);
      if (data == null) return null;
      final file = await LyricShareService.saveTempPng(data.buffer.asUint8List());
      if (mounted) {
        setState(() {
          _exportProgress = 1.0;
          _exportStatus = 'Ready!';
        });
      }
      return file.path;
    } else {
      setState(() {
        _exporting = true;
        _exportProgress = 0.02;
        _exportStatus = 'Preparing artwork & audio…';
      });
      LyricShareService.setExportProgressListener((progress, stage) {
        if (!mounted) return;
        setState(() {
          _exportProgress = progress;
          _exportStatus = stage;
        });
      });
      final (startMs, endMs) = _selectedTimeRangeMs;
      final coverPath = await LyricShareService.cacheCoverToFile(widget.song.thumbnail);
      String? audioSource = widget.song.isLocal ? widget.song.localPath : null;
      if (audioSource == null || audioSource.isEmpty) {
        audioSource = await MediaCacheService.instance.existingCachedAudio(widget.song.id);
      }
      if (audioSource == null || audioSource.isEmpty) {
        final proxy = cadenzaAudioHandler.streamProxy;
        if (proxy != null && proxy.port > 0) {
          audioSource = proxy.registerSongUrl(widget.song).toString();
        } else if (cadenzaAudioHandler.streamResolver != null) {
          final resolved = await cadenzaAudioHandler.streamResolver!(widget.song, forceRefresh: false);
          audioSource = resolved?.url;
        }
      }
      String? animUrl = _animatedCoverUrl;
      if (_bgMode == 'animated_cover' && (animUrl == null || animUrl.isEmpty)) {
        animUrl = await AnimatedCoverService.instance.resolveAnimatedCoverUrl(widget.song);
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
        audioStartMs: math.max(0, startMs - theme.lyricsOffsetMs),
        coverPath: coverPath,
        customBgPath: _customBgPath,
        animatedCoverUrl: animUrl,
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
        if (ok) {
          HapticFeedback.heavyImpact();
          _showExportNotice(
            _isVideo ? 'Saved Karaoke Video to Movies/Cadenza' : 'Saved Lyric Card to Pictures/Cadenza',
          );
        } else {
          _showExportNotice('Could not save to gallery', isError: true);
        }
      } else {
        HapticFeedback.lightImpact();
        if (_isVideo) {
          _showExportNotice('Karaoke MP4 ready — opening share sheet');
        }
        await LyricShareService.shareFile(path: path, mime: mime, target: target);
      }
    } catch (e) {
      _showExportNotice('Export failed: $e', isError: true);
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
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: BackdropFilter(
                      filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                      child: Container(
                        color: Colors.black.withValues(alpha: 0.68),
                        alignment: Alignment.center,
                        padding: const EdgeInsets.symmetric(horizontal: 28),
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.fromLTRB(22, 24, 22, 22),
                          decoration: BoxDecoration(
                            color: const Color(0xFF111520).withValues(alpha: theme.liquidGlass ? 0.84 : 0.96),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: accent.withValues(alpha: 0.42),
                              width: 1.3,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.22),
                                blurRadius: 34,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Stack(
                                alignment: Alignment.center,
                                children: [
                                  SizedBox(
                                    width: 78,
                                    height: 78,
                                    child: CircularProgressIndicator(
                                      value: _exportProgress > 0.03 ? _exportProgress : null,
                                      color: accent,
                                      backgroundColor: Colors.white.withValues(alpha: 0.10),
                                      strokeWidth: 4.0,
                                      strokeCap: StrokeCap.round,
                                    ),
                                  ),
                                  ClipOval(
                                    child: SizedBox(
                                      width: 58,
                                      height: 58,
                                      child: widget.song.thumbnail.startsWith('http')
                                          ? CachedNetworkImage(imageUrl: widget.song.thumbnail, fit: BoxFit.cover)
                                          : Container(
                                              color: accent.withValues(alpha: 0.20),
                                              child: Center(child: CadenzaMark(size: 28, arcColor: accent, showBadge: false)),
                                            ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 16),
                              Text(
                                _isVideo ? 'Exporting Karaoke Video' : 'Creating Lyric Card',
                                style: const TextStyle(
                                  fontSize: 16.5,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: -0.3,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                _exportStatus ?? 'Rendering…',
                                style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                              ),
                              const SizedBox(height: 16),
                              ClipRRect(
                                borderRadius: BorderRadius.circular(6),
                                child: LinearProgressIndicator(
                                  value: _exportProgress.clamp(0.02, 1.0),
                                  minHeight: 6,
                                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                                  valueColor: AlwaysStoppedAnimation<Color>(accent),
                                ),
                              ),
                              const SizedBox(height: 10),
                              Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3.5),
                                    decoration: BoxDecoration(
                                      color: accent.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      _isVideo ? (_hd1080 ? '1080p MP4' : '720p MP4') : 'Hi-Res PNG',
                                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: accent),
                                    ),
                                  ),
                                  Text(
                                    '${(_exportProgress * 100).round()}%',
                                    style: const TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w800,
                                      color: Colors.white,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              if (_sheetNotice != null)
                Positioned(
                  top: 16,
                  left: 18,
                  right: 18,
                  child: IgnorePointer(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                      decoration: BoxDecoration(
                        color: (_sheetNoticeError ? const Color(0xFF3A161C) : const Color(0xFF121C18))
                            .withValues(alpha: 0.95),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: _sheetNoticeError
                              ? const Color(0xFFFF5A70).withValues(alpha: 0.70)
                              : accent.withValues(alpha: 0.75),
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.45),
                            blurRadius: 18,
                          ),
                        ],
                      ),
                      child: Row(
                        children: [
                          Icon(
                            _sheetNoticeError ? Icons.error_outline_rounded : Icons.check_circle_rounded,
                            size: 18,
                            color: _sheetNoticeError ? const Color(0xFFFF5A70) : accent,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              _sheetNotice!,
                              style: const TextStyle(
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                color: Colors.white,
                              ),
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
                  overflow: TextOverflow.fade,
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
          child: AnimatedBuilder(
            animation: _morphCtrl,
            builder: (_, _) {
              final mt = CadenzaCurves.ios.transform(_morphCtrl.value);
              return ListView.builder(
                controller: _selectScroll,
                padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
                itemCount: widget.lyrics.lines.length,
                itemBuilder: (_, i) {
                  final line = widget.lyrics.lines[i];
                  final selected = i >= _startIdx && i <= _endIdx;
                  final delta = i - widget.initialLineIndex;
                  final distFactor = (delta.abs().clamp(1, 5)) / 5.0;
                  // Directional morph-in:
                  // - selected line morphs smoothly in place (scale 0.94 -> 1.0)
                  // - lines ABOVE fade in moving UP from the selected lyric (+offset -> 0)
                  // - lines BELOW fade in moving DOWN from the selected lyric (-offset -> 0)
                  final double dy = delta == 0
                      ? 0.0
                      : (delta < 0 ? 34.0 * distFactor * (1.0 - mt) : -34.0 * distFactor * (1.0 - mt));
                  final double itemOpacity = delta == 0
                      ? (0.6 + 0.4 * mt).clamp(0.0, 1.0)
                      : ((mt - 0.10 * distFactor) / (1.0 - 0.10 * distFactor)).clamp(0.0, 1.0);
                  final double itemScale = delta == 0 ? (0.94 + 0.06 * mt) : (0.97 + 0.03 * mt);

                  return Padding(
                    key: _lineKeys[i],
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Opacity(
                      opacity: itemOpacity,
                      child: Transform.translate(
                        offset: Offset(0, dy),
                        child: Transform.scale(
                          scale: itemScale,
                          child: SpringTap(
                            onTap: () => _toggleLine(i),
                            child: AnimatedContainer(
                              duration: const Duration(milliseconds: 220),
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
                        ),
                      ),
                    ),
                  );
                },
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
                      setState(() {
                        _isVideo = false;
                        if (_bgMode == 'animated_cover') _bgMode = 'flowing';
                      });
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

          // Layout Style Visual Cards
          const Text('Style', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _styleCard(
                  label: 'Liquid Card',
                  active: _style == 'liquid_card',
                  accent: accent,
                  liquidGlass: theme.liquidGlass,
                  preview: _miniStyleThumb('liquid_card', accent, theme.liquidGlass),
                  onTap: () => setState(() => _style = 'liquid_card'),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _styleCard(
                  label: 'Cinematic',
                  active: _style == 'cinematic',
                  accent: accent,
                  liquidGlass: theme.liquidGlass,
                  preview: _miniStyleThumb('cinematic', accent, theme.liquidGlass),
                  onTap: () => setState(() => _style = 'cinematic'),
                ),
              ),
              const SizedBox(width: 9),
              Expanded(
                child: _styleCard(
                  label: 'Studio',
                  active: _style == 'studio',
                  accent: accent,
                  liquidGlass: theme.liquidGlass,
                  preview: _miniStyleThumb('studio', accent, theme.liquidGlass),
                  onTap: () => setState(() {
                    _style = 'studio';
                    _bgMode = 'studio';
                  }),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Background Visual Thumbnail Strip
          const Text('Background', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
          const SizedBox(height: 8),
          SizedBox(
            height: 98,
            child: ListView(
              scrollDirection: Axis.horizontal,
              physics: const BouncingScrollPhysics(),
              children: [
                _bgThumbCard(
                  label: _isVideo ? 'Flowing' : 'Blur',
                  active: _bgMode == 'flowing',
                  accent: accent,
                  thumb: _miniBgThumb('flowing', accent),
                  badgeIcon: Icons.waves_rounded,
                  onTap: () => setState(() => _bgMode = 'flowing'),
                ),
                const SizedBox(width: 9),
                _bgThumbCard(
                  label: 'Cover',
                  active: _bgMode == 'cover',
                  accent: accent,
                  thumb: _miniBgThumb('cover', accent),
                  badgeIcon: Icons.album_rounded,
                  onTap: () => setState(() => _bgMode = 'cover'),
                ),
                if (_isVideo && _hasAnimatedCover) ...[
                  const SizedBox(width: 9),
                  _bgThumbCard(
                    label: 'Moving',
                    active: _bgMode == 'animated_cover',
                    accent: accent,
                    thumb: _miniBgThumb('animated_cover', accent),
                    badgeIcon: Icons.motion_photos_on_rounded,
                    onTap: () {
                      setState(() => _bgMode = 'animated_cover');
                      unawaited(_ensureAnimatedCoverPlaying());
                    },
                  ),
                ],
                const SizedBox(width: 9),
                _bgThumbCard(
                  label: 'Studio Glow',
                  active: _bgMode == 'studio',
                  accent: accent,
                  thumb: _miniBgThumb('studio', accent),
                  badgeIcon: Icons.auto_awesome_rounded,
                  onTap: () => setState(() => _bgMode = 'studio'),
                ),
                const SizedBox(width: 9),
                _bgThumbCard(
                  label: 'Solid',
                  active: _bgMode == 'solid',
                  accent: accent,
                  thumb: _miniBgThumb('solid', accent),
                  badgeIcon: Icons.palette_rounded,
                  onTap: () => setState(() => _bgMode = 'solid'),
                ),
                const SizedBox(width: 9),
                _bgThumbCard(
                  label: 'Photo',
                  active: _bgMode == 'custom_image',
                  accent: accent,
                  thumb: _miniBgThumb('custom_image', accent),
                  badgeIcon: Icons.add_photo_alternate_rounded,
                  onTap: _pickCustomImage,
                ),
              ],
            ),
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
    // Only show social apps that actually exist on this phone, using their real Android app logos!
    final targets = <(String, String, Uint8List?, IconData?, Color, bool)>[];
    if (_installedAppIcons.containsKey('instagram')) {
      final ic = _installedAppIcons['instagram'];
      targets.add(('instagram_story', 'IG Story', ic, null, const Color(0xFFE1306C), true));
      targets.add(('instagram', 'Instagram', ic, null, const Color(0xFFC13584), false));
    }
    if (_installedAppIcons.containsKey('facebook')) {
      final ic = _installedAppIcons['facebook'];
      targets.add(('facebook_story', 'FB Story', ic, null, const Color(0xFF1877F2), true));
      targets.add(('facebook', 'Facebook', ic, null, const Color(0xFF1877F2), false));
    }
    if (_installedAppIcons.containsKey('discord')) {
      targets.add(('discord', 'Discord', _installedAppIcons['discord'], null, const Color(0xFF5865F2), false));
    }
    if (_installedAppIcons.containsKey('whatsapp')) {
      targets.add(('whatsapp', 'WhatsApp', _installedAppIcons['whatsapp'], null, const Color(0xFF25D366), false));
    }
    if (_installedAppIcons.containsKey('tiktok')) {
      targets.add(('tiktok', 'TikTok', _installedAppIcons['tiktok'], null, Colors.white, false));
    }
    if (_installedAppIcons.containsKey('messenger')) {
      targets.add(('messenger', 'Messenger', _installedAppIcons['messenger'], null, const Color(0xFF0084FF), false));
    }
    if (_installedAppIcons.containsKey('telegram')) {
      targets.add(('telegram', 'Telegram', _installedAppIcons['telegram'], null, const Color(0xFF26A5E4), false));
    }
    // Always include Save & More
    targets.add(('save', 'Save', null, Icons.download_rounded, accent, false));
    targets.add(('system', 'More', null, Icons.share_rounded, Colors.white70, false));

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
              for (final (key, label, iconBytes, fallbackIcon, col, isStoryRing) in targets)
                SpringTap(
                  onTap: () => _handleShareTarget(key, theme),
                  child: SizedBox(
                    width: 68,
                    child: Column(
                      children: [
                        Container(
                          width: 56,
                          height: 56,
                          padding: EdgeInsets.all(isStoryRing ? 3.0 : 0.0),
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: isStoryRing
                                ? LinearGradient(
                                    begin: Alignment.topRight,
                                    end: Alignment.bottomLeft,
                                    colors: key == 'instagram_story'
                                        ? const [Color(0xFF833AB4), Color(0xFFFD1D1D), Color(0xFFFCAF45)]
                                        : const [Color(0xFF1877F2), Color(0xFF00C6FF)],
                                  )
                                : null,
                            color: iconBytes == null ? col.withValues(alpha: 0.16) : null,
                            border: iconBytes == null
                                ? Border.all(color: col.withValues(alpha: 0.55), width: 1.2)
                                : null,
                          ),
                          child: iconBytes != null
                              ? ClipOval(
                                  child: Image.memory(
                                    iconBytes,
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                  ),
                                )
                              : Icon(fallbackIcon, color: col, size: 24),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
          const SizedBox(height: 20),
          SpringTap(
            onTap: () => _handleShareTarget(_isVideo ? 'save' : 'system', theme),
            child: Container(
              width: double.infinity,
              height: 52,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(16),
              ),
              alignment: Alignment.center,
              child: Text(
                _isVideo ? 'Save Video' : 'Export Card & Share',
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

    // Canonical 360x640 design canvas (exact 0.5x of 720p & 0.333x of 1080p MP4 export -> 100% 1:1!)
    final Widget blurredArt = RepaintBoundary(
      child: ImageFiltered(
        imageFilter: ui.ImageFilter.blur(sigmaX: 18, sigmaY: 18),
        child: widget.song.thumbnail.startsWith('http')
            ? CachedNetworkImage(
                imageUrl: widget.song.thumbnail,
                memCacheWidth: 160,
                memCacheHeight: 160,
                fit: BoxFit.cover,
              )
            : Container(color: const Color(0xFF151926)),
      ),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: FittedBox(
        fit: BoxFit.contain,
        child: SizedBox(
          width: 360,
          height: 640,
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
                  else if (_bgMode == 'animated_cover' &&
                      _activeAnimCtrl != null &&
                      _activeAnimCtrl!.value.isInitialized)
                    Builder(
                      builder: (_) {
                        final ctrl = _activeAnimCtrl!;
                        if (!ctrl.value.isPlaying) {
                          unawaited(ctrl.play());
                        }
                        final sz = ctrl.value.size;
                        return SizedBox.expand(
                          child: FittedBox(
                            fit: BoxFit.cover,
                            clipBehavior: Clip.hardEdge,
                            child: SizedBox(
                              width: sz.width > 0 ? sz.width : 400,
                              height: sz.height > 0 ? sz.height : 400,
                              child: VideoPlayer(ctrl),
                            ),
                          ),
                        );
                      },
                    )
                  else if (_bgMode == 'studio')
                    Container(
                      color: const Color(0xFF090B10),
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: RadialGradient(
                            center: Alignment(math.sin(t) * 0.28, -0.18 + math.cos(t) * 0.18),
                            radius: 1.15,
                            colors: [accent.withValues(alpha: 0.44), Colors.transparent],
                          ),
                        ),
                      ),
                    )
                  else if (_bgMode == 'cover')
                    widget.song.thumbnail.startsWith('http')
                        ? CachedNetworkImage(imageUrl: widget.song.thumbnail, fit: BoxFit.cover)
                        : Container(color: const Color(0xFF151926))
                  else if (_bgMode == 'custom_image' && _customBgPath != null && File(_customBgPath!).existsSync())
                    Image.file(File(_customBgPath!), fit: BoxFit.cover)
                  else
                    Stack(
                      fit: StackFit.expand,
                      children: [
                        Transform.translate(
                          offset: Offset(math.sin(t) * 28.0, math.cos(t * 0.85) * 28.0),
                          child: Transform.rotate(
                            angle: math.sin(t * 0.5) * 0.16,
                            child: Transform.scale(
                              scale: 1.56 + 0.08 * math.sin(t * 1.2),
                              child: blurredArt,
                            ),
                          ),
                        ),
                        DecoratedBox(
                          decoration: BoxDecoration(
                            gradient: RadialGradient(
                              center: Alignment(math.cos(t) * 0.45, math.sin(t * 0.8) * 0.45),
                              radius: 0.95,
                              colors: [accent.withValues(alpha: 0.28), Colors.transparent],
                            ),
                          ),
                        ),
                      ],
                    ),

                  // Brightness / legibility dim veil
                  Container(color: const Color(0xFF07090E).withValues(alpha: dimAlpha)),

                  // 2. Card / Cinematic Content — Liquid Card hugs content & centers vertically (1:1 with MP4!)
                  Builder(
                    builder: (_) {
                      final isLiquidCard = _style == 'liquid_card';
                      final lineGap = _selectedCount <= 3 ? 16.0 : (_selectedCount == 4 ? 13.0 : 10.5);
                      final headerRow = Row(
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 44,
                              height: 44,
                              child: widget.song.thumbnail.startsWith('http')
                                  ? CachedNetworkImage(imageUrl: widget.song.thumbnail, fit: BoxFit.cover)
                                  : Container(color: accent.withValues(alpha: 0.25)),
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  widget.song.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.fade,
                                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white),
                                ),
                                const SizedBox(height: 1),
                                Text(
                                  widget.song.artist,
                                  maxLines: 1,
                                  overflow: TextOverflow.fade,
                                  style: TextStyle(fontSize: 10.5, color: Colors.white.withValues(alpha: 0.72)),
                                ),
                              ],
                            ),
                          ),
                        ],
                      );
                      final footerRow = Row(
                        children: [
                          CadenzaMark(size: 18, arcColor: accent, showBadge: false),
                          const SizedBox(width: 7),
                          Text(
                            'Cadenza',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white.withValues(alpha: 0.88),
                            ),
                          ),
                        ],
                      );
                      final lyricsList = Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (var i = 0; i < lines.length; i++) ...[
                            _buildPreviewLyricLine(i, lines[i], activeMs, accent),
                            if (i + 1 < lines.length) SizedBox(height: lineGap),
                          ],
                        ],
                      );

                      if (isLiquidCard) {
                        return Center(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 19, vertical: 22),
                            child: Container(
                              width: double.infinity,
                              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 22),
                              decoration: BoxDecoration(
                                color: const Color(0xFF10141F).withValues(alpha: theme.liquidGlass ? 0.56 : 0.88),
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: theme.liquidGlass ? 0.23 : 0.10),
                                  width: 1.0,
                                ),
                              ),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  headerRow,
                                  const SizedBox(height: 18),
                                  lyricsList,
                                  const SizedBox(height: 20),
                                  footerRow,
                                ],
                              ),
                            ),
                          ),
                        );
                      }

                      return Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 22),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            headerRow,
                            const SizedBox(height: 16),
                            Expanded(
                              child: Center(
                                child: Align(
                                  alignment: Alignment.centerLeft,
                                  child: lyricsList,
                                ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            footerRow,
                          ],
                        ),
                      );
                    },
                  ),
                ],
              );
            },
          ),
        ),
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
    // Exact 0.5x of 720p MP4 font sizes (54 / 48 / 44 / 37 -> 27 / 24 / 22 / 18.5)!
    final fs = _selectedCount <= 2
        ? 27.0
        : (_selectedCount == 3 ? 24.0 : (_selectedCount == 4 ? 22.0 : 18.5));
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
              height: 1.26,
              letterSpacing: -0.35,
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

  Widget _styleCard({
    required String label,
    required bool active,
    required Color accent,
    required bool liquidGlass,
    required Widget preview,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.all(6),
        decoration: BoxDecoration(
          color: active
              ? accent.withValues(alpha: liquidGlass ? 0.16 : 0.22)
              : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: active ? accent : Colors.white.withValues(alpha: 0.10),
            width: active ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                height: 52,
                width: double.infinity,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    preview,
                    if (active)
                      Positioned(
                        top: 4,
                        right: 4,
                        child: Container(
                          width: 16,
                          height: 16,
                          decoration: BoxDecoration(
                            color: accent,
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.check_rounded, size: 11, color: Color(0xFF0B0D12)),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.fade,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                color: active ? Colors.white : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniStyleThumb(String styleKey, Color accent, bool liquidGlass) {
    final hasArt = widget.song.thumbnail.startsWith('http');
    final artBg = hasArt
        ? ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 6, sigmaY: 6),
            child: CachedNetworkImage(imageUrl: widget.song.thumbnail, fit: BoxFit.cover),
          )
        : Container(color: const Color(0xFF1A2030));

    if (styleKey == 'studio') {
      return Container(
        color: const Color(0xFF090B10),
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(0, -0.2),
                  radius: 1.0,
                  colors: [accent.withValues(alpha: 0.45), Colors.transparent],
                ),
              ),
            ),
            _miniBars(padded: false),
          ],
        ),
      );
    }

    if (styleKey == 'cinematic') {
      return Stack(
        fit: StackFit.expand,
        children: [
          artBg,
          Container(color: Colors.black.withValues(alpha: 0.42)),
          _miniBars(padded: false),
        ],
      );
    }

    // liquid_card
    return Stack(
      fit: StackFit.expand,
      children: [
        artBg,
        Container(color: Colors.black.withValues(alpha: 0.30)),
        Padding(
          padding: const EdgeInsets.all(6),
          child: Container(
            decoration: BoxDecoration(
              color: const Color(0xFF10141F).withValues(alpha: liquidGlass ? 0.62 : 0.88),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: Colors.white.withValues(alpha: 0.24), width: 0.8),
            ),
            child: _miniBars(padded: true),
          ),
        ),
      ],
    );
  }

  Widget _miniBars({required bool padded}) {
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: padded ? 6 : 10, vertical: padded ? 6 : 10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 3.5,
            width: 34,
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 4),
          Container(
            height: 3.5,
            width: 48,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.72), borderRadius: BorderRadius.circular(2)),
          ),
          const SizedBox(height: 4),
          Container(
            height: 3.5,
            width: 24,
            decoration: BoxDecoration(color: Colors.white.withValues(alpha: 0.45), borderRadius: BorderRadius.circular(2)),
          ),
        ],
      ),
    );
  }

  Widget _bgThumbCard({
    required String label,
    required bool active,
    required Color accent,
    required Widget thumb,
    required IconData badgeIcon,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 78,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.05),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: active ? accent : Colors.white.withValues(alpha: 0.10),
            width: active ? 1.8 : 1.0,
          ),
        ),
        child: Column(
          children: [
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    thumb,
                    Positioned(
                      bottom: 4,
                      right: 4,
                      child: Container(
                        width: 20,
                        height: 20,
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.58),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(badgeIcon, size: 12, color: active ? accent : Colors.white),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 5),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.fade,
              style: TextStyle(
                fontSize: 11,
                fontWeight: active ? FontWeight.w800 : FontWeight.w600,
                color: active ? Colors.white : Colors.white70,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _miniBgThumb(String mode, Color accent) {
    final hasArt = widget.song.thumbnail.startsWith('http');
    switch (mode) {
      case 'solid':
        return Container(color: _solidColor);
      case 'studio':
        return Container(
          color: const Color(0xFF090B10),
          child: DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: Alignment.center,
                radius: 0.9,
                colors: [accent.withValues(alpha: 0.65), Colors.transparent],
              ),
            ),
          ),
        );
      case 'custom_image':
        if (_customBgPath != null && File(_customBgPath!).existsSync()) {
          return Image.file(File(_customBgPath!), fit: BoxFit.cover);
        }
        return Container(
          color: Colors.white.withValues(alpha: 0.08),
          alignment: Alignment.center,
          child: Icon(Icons.add_rounded, size: 22, color: Colors.white.withValues(alpha: 0.72)),
        );
      case 'cover':
      case 'animated_cover':
        return hasArt
            ? CachedNetworkImage(imageUrl: widget.song.thumbnail, fit: BoxFit.cover)
            : Container(color: accent.withValues(alpha: 0.25));
      default: // flowing
        return hasArt
            ? ImageFiltered(
                imageFilter: ui.ImageFilter.blur(sigmaX: 7, sigmaY: 7),
                child: CachedNetworkImage(imageUrl: widget.song.thumbnail, fit: BoxFit.cover),
              )
            : Container(color: const Color(0xFF1A2030));
    }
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
