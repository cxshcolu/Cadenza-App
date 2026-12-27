import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/playback_prefs_provider.dart';
import '../services/lyrics_service.dart';
import '../services/romanize.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_motion.dart';
import 'share_lyrics_sheet.dart';

const double kBackingScale = 21.0 / 32.0;

double _smoothstep(double t) {
  final c = t.clamp(0.0, 1.0);
  return c * c * (3.0 - 2.0 * c);
}

/// Desktop `backing_presence` (0..1): opens smoothly 0.35s before ad-lib starts, lingers 0.60s after.
double backingPresence(Duration start, Duration end, Duration pos) {
  final now = pos.inMilliseconds / 1000.0;
  final s = start.inMilliseconds / 1000.0;
  final e = end.inMilliseconds / 1000.0;
  if (now < s - 0.35 || now > e + 0.60) return 0.0;
  if (now < s) return _smoothstep((now - (s - 0.35)) / 0.35);
  if (now > e) return 1.0 - _smoothstep((now - e) / 0.60);
  return 1.0;
}

(String, String?) splitTrailingAdlib(String text) {
  final trimmed = text.trim();
  if (!trimmed.endsWith(')') || trimmed.length < 6) return (trimmed, null);
  final openIdx = trimmed.lastIndexOf('(');
  if (openIdx <= 1) return (trimmed, null);
  final lead = trimmed.substring(0, openIdx).trim();
  final adlib = trimmed.substring(openIdx).trim();
  if (lead.isEmpty || adlib.length < 3) return (trimmed, null);
  return (lead, adlib);
}

/// Desktop `split_line`: separates lead vocals from timed backing/ad-lib vocals (both word-synced & line-synced).
(LyricLine, LyricLine?) splitLineBacking(LyricLine line, Duration lineEnd) {
  if (line.backing != null) {
    final b = line.backing!;
    final bText = b.text.trim();
    return (
      line,
      LyricLine(
        time: b.time,
        endTime: b.endTime ?? lineEnd,
        text: bText,
        words: b.words,
        agent: b.agent ?? line.agent,
        isBackground: true,
      ),
    );
  }

  final (leadText, adlibText) = splitTrailingAdlib(line.text);
  if (adlibText == null) return (line, null);

  if (line.hasWordSync) {
    final leadWords = <LyricWord>[];
    final backWords = <LyricWord>[];
    bool inParen = false;
    for (final w in line.words) {
      final t = w.text;
      if (!inParen && t.contains('(')) {
        inParen = true;
        final idx = t.indexOf('(');
        final before = t.substring(0, idx).trim();
        final after = t.substring(idx);
        if (before.isNotEmpty) {
          leadWords.add(LyricWord(text: '$before ', start: w.start, end: w.end));
        }
        if (after.trim().isNotEmpty) {
          backWords.add(LyricWord(text: after, start: w.start, end: w.end));
        }
      } else if (inParen) {
        backWords.add(w);
        if (t.contains(')')) inParen = false;
      } else {
        leadWords.add(w);
      }
    }
    if (backWords.isNotEmpty && leadWords.isNotEmpty) {
      final bText = backWords.map((w) => w.text).join().trim();
      return (
        LyricLine(
          time: line.time,
          endTime: leadWords.last.end,
          text: leadWords.map((w) => w.text).join().trim(),
          words: leadWords,
          agent: line.agent,
          isBackground: line.isBackground,
        ),
        LyricLine(
          time: backWords.first.start,
          endTime: backWords.last.end,
          text: bText,
          words: backWords,
          agent: line.agent,
          isBackground: true,
        ),
      );
    }
  }

  final spanMs = (lineEnd.inMilliseconds - line.time.inMilliseconds).clamp(600, 9000);
  final bStart = line.time + Duration(milliseconds: (spanMs * 0.56).round());
  return (
    LyricLine(
      time: line.time,
      endTime: lineEnd,
      text: leadText,
      agent: line.agent,
      isBackground: line.isBackground,
    ),
    LyricLine(
      time: bStart,
      endTime: lineEnd,
      text: adlibText,
      agent: line.agent,
      isBackground: true,
    ),
  );
}

List<LyricWord> effectiveWordSpans(LyricLine line, Duration lineEnd) {
  if (line.hasWordSync) return line.words;
  final raw = line.text.trim();
  if (raw.isEmpty) return const [];
  final parts = raw.split(RegExp(r'\s+'));
  final weights = parts.map((p) => p.runes.length.clamp(1, 40).toDouble()).toList();
  final totalWeight = weights.fold<double>(0, (a, b) => a + b).clamp(1.0, 99999.0);
  final startMs = line.time.inMilliseconds.toDouble();
  final spanMs = (lineEnd.inMilliseconds - line.time.inMilliseconds).clamp(450, 9000).toDouble();

  final out = <LyricWord>[];
  var cursor = startMs;
  for (var i = 0; i < parts.length; i++) {
    final dur = spanMs * (weights[i] / totalWeight);
    final wStart = Duration(milliseconds: cursor.round());
    cursor += dur;
    final wEnd = Duration(milliseconds: cursor.round());
    out.add(LyricWord(
      text: i + 1 < parts.length ? '${parts[i]} ' : parts[i],
      start: wStart,
      end: wEnd,
    ));
  }
  return out;
}

class SmoothKaraokeLine extends StatelessWidget {
  final LyricLine line;
  final Duration lineEnd;
  final Duration position;
  final double fontSize;
  final TextAlign textAlign;
  final bool bloom;
  final Color accent;
  final int? maxLines;

  const SmoothKaraokeLine({
    super.key,
    required this.line,
    required this.lineEnd,
    required this.position,
    required this.fontSize,
    this.textAlign = TextAlign.left,
    this.bloom = true,
    this.accent = Colors.white,
    this.maxLines,
  });

  @override
  Widget build(BuildContext context) {
    final spans = effectiveWordSpans(line, lineEnd);
    if (spans.isEmpty) {
      return Text(
        line.text,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: maxLines != null ? TextOverflow.ellipsis : null,
        style: TextStyle(
          fontSize: fontSize,
          fontWeight: FontWeight.w800,
          height: 1.26,
          letterSpacing: -0.35,
          color: Colors.white,
        ),
      );
    }

    final posMs = position.inMilliseconds.toDouble();
    final wrapAlign = switch (textAlign) {
      TextAlign.center => WrapAlignment.center,
      TextAlign.right || TextAlign.end => WrapAlignment.end,
      _ => WrapAlignment.start,
    };

    return Wrap(
      alignment: wrapAlign,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final w in spans) _buildFillingWord(w, posMs),
      ],
    );
  }

  Widget _buildFillingWord(LyricWord w, double posMs) {
    final startMs = w.start.inMilliseconds.toDouble();
    final endMs = w.end.inMilliseconds.toDouble();
    final durMs = (endMs - startMs).clamp(65.0, 8000.0);
    final rawP = ((posMs - startMs) / durMs).clamp(0.0, 1.0);
    // Smoothstep lift as the sweep passes over the word
    final lift = rawP * rawP * (3.0 - 2.0 * rawP);
    final isFilling = rawP > 0.0 && rawP < 1.0;

    // Soft feathered sweep edge gliding from left (-0.16) to right (1.16)
    final sweep = -0.16 + rawP * 1.32;
    final stopA = (sweep - 0.14).clamp(0.0, 1.0);
    final stopB = (sweep + 0.14).clamp(0.0, 1.0);

    final textStyle = TextStyle(
      fontSize: fontSize,
      fontWeight: FontWeight.w800,
      height: 1.26,
      letterSpacing: -0.35,
      color: Colors.white,
      shadows: bloom && rawP > 0.02
          ? [
              Shadow(
                color: Colors.white.withValues(alpha: isFilling ? 0.42 : 0.18),
                blurRadius: isFilling ? 14 : 7,
              ),
            ]
          : null,
    );

    final Widget filled;
    if (rawP <= 0.001) {
      filled = Text(
        w.text,
        style: textStyle.copyWith(color: Colors.white.withValues(alpha: 0.34)),
      );
    } else if (rawP >= 0.999) {
      filled = Text(w.text, style: textStyle);
    } else {
      filled = ShaderMask(
        blendMode: BlendMode.srcIn,
        shaderCallback: (bounds) => LinearGradient(
          begin: Alignment.centerLeft,
          end: Alignment.centerRight,
          colors: [
            Colors.white,
            Colors.white,
            Colors.white.withValues(alpha: 0.34),
            Colors.white.withValues(alpha: 0.34),
          ],
          stops: [0.0, stopA, stopB, 1.0],
        ).createShader(bounds),
        child: Text(w.text, style: textStyle),
      );
    }

    return Transform.translate(
      offset: Offset(0, -1.8 * lift),
      child: filled,
    );
  }
}

class SyncedLyricsView extends ConsumerStatefulWidget {
  final SongItem? song;
  final LyricsResult lyrics;
  final Duration position;
  final bool playing;
  final Color accent;
  final ValueChanged<Duration> onSeek;

  const SyncedLyricsView({
    super.key,
    this.song,
    required this.lyrics,
    required this.position,
    this.playing = true,
    required this.accent,
    required this.onSeek,
  });

  @override
  ConsumerState<SyncedLyricsView> createState() => _SyncedLyricsViewState();
}

class _SyncedLyricsViewState extends ConsumerState<SyncedLyricsView>
    with TickerProviderStateMixin {
  final ScrollController _scroll = ScrollController();
  final GlobalKey _contentKey = GlobalKey();
  late final Ticker _ticker;
  late final AnimationController _slimeCtrl;
  late List<GlobalKey> _keys;

  int _lastActive = -1;
  DateTime _userScrolledAt = DateTime.fromMillisecondsSinceEpoch(0);
  double _fromTop = 0.0;
  double _fromHeight = 0.0;
  double _pillTop = 0.0;
  double _pillHeight = 0.0;
  bool _pillMeasured = false;

  Duration _anchorPos = Duration.zero;
  DateTime _anchorTime = DateTime.now();
  Duration _smoothPos = Duration.zero;

  @override
  void initState() {
    super.initState();
    _keys = List.generate(widget.lyrics.lines.length, (_) => GlobalKey());
    _anchorPos = widget.position;
    _smoothPos = widget.position;
    _anchorTime = DateTime.now();
    _slimeCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 560),
      value: 1.0,
    );
    _ticker = createTicker(_onTick);
    if (widget.playing && widget.lyrics.synced) {
      _ticker.start();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.lyrics.synced) return;
      final offsetMs = ref.read(themeSettingsProvider).lyricsOffsetMs;
      final active = _activeIndex(offsetMs);
      if (active >= 0) {
        _lastActive = active;
        _measureAndSyncPill(active);
        _scrollToLine(active, instant: true);
      }
    });
  }

  void _onTick(Duration _) {
    if (!mounted || !widget.playing) return;
    final elapsed = DateTime.now().difference(_anchorTime);
    final next = _anchorPos + elapsed;
    if ((next - _smoothPos).inMilliseconds.abs() >= 16) {
      final offsetMs = ref.read(themeSettingsProvider).lyricsOffsetMs;
      final active = _activeIndexFor(next, offsetMs);
      final lineChanged = widget.lyrics.synced && active != _lastActive && active >= 0;
      setState(() => _smoothPos = next);
      if (lineChanged) {
        _lastActive = active;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _measureAndSyncPill(active);
          final recentlyTouched =
              DateTime.now().difference(_userScrolledAt) < const Duration(seconds: 4);
          if (!recentlyTouched) {
            _scrollToLine(active, instant: false);
          }
        });
      } else if (active >= 0) {
        // Keep liquid border smoothly tracking ad-lib height expansion/collapse
        _measureAndSyncPill(active);
      }
    }
  }

  @override
  void didUpdateWidget(covariant SyncedLyricsView old) {
    super.didUpdateWidget(old);
    if (old.lyrics.lines.length != widget.lyrics.lines.length) {
      _keys = List.generate(widget.lyrics.lines.length, (_) => GlobalKey());
      _lastActive = -1;
      _pillMeasured = false;
    }
    if (old.position != widget.position) {
      _anchorPos = widget.position;
      _anchorTime = DateTime.now();
      _smoothPos = widget.position;
    }
    final wantTick = widget.playing && widget.lyrics.synced;
    if (wantTick && !_ticker.isActive) {
      _anchorTime = DateTime.now();
      _ticker.start();
    } else if (!wantTick && _ticker.isActive) {
      _ticker.stop();
    }

    final offsetMs = ref.read(themeSettingsProvider).lyricsOffsetMs;
    final active = _activeIndex(offsetMs);
    if (widget.lyrics.synced && active != _lastActive && active >= 0) {
      _lastActive = active;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _measureAndSyncPill(active);
        final recentlyTouched =
            DateTime.now().difference(_userScrolledAt) < const Duration(seconds: 4);
        if (!recentlyTouched) {
          _scrollToLine(active, instant: false);
        }
      });
    }
  }

  Duration _adjustedPos(int offsetMs) =>
      _smoothPos + Duration(milliseconds: offsetMs + 100);

  int _activeIndex(int offsetMs) => _activeIndexFor(_smoothPos, offsetMs);

  int _activeIndexFor(Duration basePos, int offsetMs) {
    if (!widget.lyrics.synced) return -1;
    final target = basePos + Duration(milliseconds: offsetMs + 100);
    int idx = -1;
    for (var i = 0; i < widget.lyrics.lines.length; i++) {
      if (widget.lyrics.lines[i].time <= target) {
        idx = i;
      } else {
        break;
      }
    }
    return idx;
  }

  void _measureAndSyncPill(int idx) {
    if (!mounted || idx < 0 || idx >= _keys.length) return;
    final itemBox = _keys[idx].currentContext?.findRenderObject() as RenderBox?;
    final contentBox = _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (itemBox == null || contentBox == null || !itemBox.hasSize) return;
    final relOffset = itemBox.localToGlobal(Offset.zero, ancestor: contentBox);
    final newTop = relOffset.dy;
    final newHeight = itemBox.size.height;
    if (!_pillMeasured) {
      setState(() {
        _fromTop = newTop;
        _fromHeight = newHeight;
        _pillTop = newTop;
        _pillHeight = newHeight;
        _pillMeasured = true;
      });
      _slimeCtrl.value = 1.0;
    } else if ((newTop - _pillTop).abs() > 0.8 || (newHeight - _pillHeight).abs() > 0.8) {
      // Snapshot current interpolated rect as the new slime origin so mid-flight changes stay silky
      final t = _slimeCtrl.value;
      final curTop = _fromTop + (_pillTop - _fromTop) * t;
      final curHeight = _fromHeight + (_pillHeight - _fromHeight) * t;
      final movedFar = (newTop - _pillTop).abs() > 14.0;
      setState(() {
        _fromTop = curTop;
        _fromHeight = curHeight;
        _pillTop = newTop;
        _pillHeight = newHeight;
      });
      _slimeCtrl.duration = Duration(milliseconds: movedFar ? 560 : 280);
      _slimeCtrl.forward(from: 0.0);
    }
  }

  void _scrollToLine(int idx, {bool instant = false}) {
    if (!mounted || !_scroll.hasClients || idx < 0 || idx >= _keys.length) return;
    final itemBox = _keys[idx].currentContext?.findRenderObject() as RenderBox?;
    final contentBox = _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (itemBox == null || contentBox == null || !itemBox.hasSize) return;
    final relY = itemBox.localToGlobal(Offset.zero, ancestor: contentBox).dy;
    final viewportH = _scroll.position.viewportDimension;
    final desired = (relY - viewportH * 0.30).clamp(0.0, _scroll.position.maxScrollExtent);
    if ((desired - _scroll.offset).abs() < 4.0) return;
    if (instant) {
      _scroll.jumpTo(desired);
    } else {
      _scroll.animateTo(
        desired,
        duration: const Duration(milliseconds: 680),
        curve: Curves.easeInOutCubic,
      );
    }
  }

  @override
  void dispose() {
    _slimeCtrl.dispose();
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final romanizeOn = ref.watch(playbackPrefsProvider.select((s) => s.romanizeLyrics));
    final translateOn = ref.watch(playbackPrefsProvider.select((s) => s.lyricsTranslateEnabled));
    final translatedLines = (translateOn && widget.song != null)
        ? (ref.watch(songLyricsTranslationProvider((widget.song!, widget.lyrics))).asData?.value ?? const <String>[])
        : const <String>[];
    final theme = ref.watch(themeSettingsProvider);
    final pos = _adjustedPos(theme.lyricsOffsetMs);
    final activeIdx = _activeIndex(theme.lyricsOffsetMs);
    final showIntroDots = widget.lyrics.synced &&
        widget.lyrics.lines.isNotEmpty &&
        activeIdx == -1 &&
        widget.lyrics.lines.first.time > const Duration(milliseconds: 1600);

    // Detect if we are currently in a long instrumental pause after the active line
    bool inInstrumentalPause = showIntroDots;
    if (!inInstrumentalPause &&
        widget.lyrics.synced &&
        activeIdx >= 0 &&
        activeIdx + 1 < widget.lyrics.lines.length) {
      final cur = widget.lyrics.lines[activeIdx];
      final next = widget.lyrics.lines[activeIdx + 1];
      final curEnd = cur.end ?? (cur.time + const Duration(seconds: 3));
      final gapMs = next.time.inMilliseconds - curEnd.inMilliseconds;
      if (gapMs >= 4000 &&
          pos >= curEnd + const Duration(milliseconds: 450) &&
          pos <= next.time - const Duration(milliseconds: 250)) {
        inInstrumentalPause = true;
      }
    }
    final showLiquidBorder =
        widget.lyrics.synced && activeIdx >= 0 && _pillMeasured && !inInstrumentalPause;

    return NotificationListener<UserScrollNotification>(
      onNotification: (_) {
        _userScrolledAt = DateTime.now();
        return false;
      },
      child: ShaderMask(
        shaderCallback: (bounds) => const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.white, Colors.white, Colors.transparent],
          stops: [0.0, 0.11, 0.87, 1.0],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: SingleChildScrollView(
          controller: _scroll,
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          padding: const EdgeInsets.fromLTRB(18, 44, 18, 160),
          child: Stack(
            key: _contentKey,
            children: [
              // Organic slime-morphing liquid border that stretches & oozes from lyric to lyric
              // (expands smoothly for ad-libs, and dissolves cleanly during instrumental pauses!)
              Positioned.fill(
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 340),
                    curve: CadenzaCurves.ios,
                    opacity: showLiquidBorder ? 1.0 : 0.0,
                    child: AnimatedBuilder(
                      animation: _slimeCtrl,
                      builder: (_, _) => CustomPaint(
                        painter: _SlimeLyricBorderPainter(
                          fromTop: _fromTop,
                          fromHeight: _fromHeight,
                          toTop: _pillTop,
                          toHeight: _pillHeight,
                          t: _slimeCtrl.value,
                          accent: widget.accent,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (showIntroDots)
                    Padding(
                      padding: const EdgeInsets.only(left: 14, bottom: 18),
                      child: WavyPauseDots(
                        progress: (pos.inMilliseconds /
                                widget.lyrics.lines.first.time.inMilliseconds.clamp(1, 999999))
                            .clamp(0.0, 1.0),
                        timeSec: pos.inMilliseconds / 1000.0,
                        playing: widget.playing,
                      ),
                    ),
                  for (var i = 0; i < widget.lyrics.lines.length; i++) ...[
                    _buildLine(
                      i,
                      widget.lyrics.lines[i],
                      activeIdx,
                      inInstrumentalPause,
                      pos,
                      theme,
                      romanizeOn,
                      i < translatedLines.length ? translatedLines[i] : null,
                      translatedLines,
                    ),
                    if (widget.lyrics.synced && i == activeIdx && i + 1 < widget.lyrics.lines.length)
                      _buildPauseDotsIfNeeded(widget.lyrics.lines[i], widget.lyrics.lines[i + 1], pos),
                  ],
                  const SizedBox(height: 24),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: Row(
                      children: [
                        Text(
                          'Lyrics via ${widget.lyrics.source}',
                          style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textTertiary),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            widget.lyrics.isWordSynced
                                ? 'Word'
                                : (widget.lyrics.synced ? 'Smooth' : 'Plain'),
                            style: const TextStyle(
                              fontSize: 10,
                              fontWeight: FontWeight.w700,
                              color: CadenzaColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPauseDotsIfNeeded(LyricLine cur, LyricLine next, Duration pos) {
    final curEnd = cur.end ?? (cur.time + const Duration(seconds: 3));
    final gapMs = next.time.inMilliseconds - curEnd.inMilliseconds;
    if (gapMs < 4200) return const SizedBox.shrink();
    final pauseStart = curEnd + const Duration(milliseconds: 500);
    final pauseEnd = next.time - const Duration(milliseconds: 300);
    if (pos < pauseStart || pos > pauseEnd) return const SizedBox.shrink();
    final progress = ((pos.inMilliseconds - pauseStart.inMilliseconds) /
            (pauseEnd.inMilliseconds - pauseStart.inMilliseconds).clamp(1, 999999))
        .clamp(0.0, 1.0);
    return Padding(
      padding: const EdgeInsets.only(top: 6, bottom: 14),
      child: WavyPauseDots(
        progress: progress,
        timeSec: pos.inMilliseconds / 1000.0,
        playing: widget.playing,
      ),
    );
  }

  Widget _buildLine(
    int i,
    LyricLine line,
    int activeIdx,
    bool inInstrumentalPause,
    Duration pos,
    ThemeSettings theme,
    bool romanizeOn,
    String? translatedLine,
    List<String> allTranslatedLines,
  ) {
    final active = i == activeIdx && !inInstrumentalPause;
    final past = widget.lyrics.synced && activeIdx >= 0 && (i < activeIdx || (i == activeIdx && inInstrumentalPause));
    final distance = activeIdx >= 0 ? (i - activeIdx).abs() : 0;
    final scale = theme.lyricsTextScale;

    final nextTime = (i + 1 < widget.lyrics.lines.length)
        ? widget.lyrics.lines[i + 1].time
        : line.time + const Duration(seconds: 4);
    final lineEnd = line.end ?? nextTime;

    final opacity = !widget.lyrics.synced
        ? 0.88
        : active
            ? 1.0
            : past
                ? 0.28
                : (0.54 - distance * 0.06).clamp(0.24, 0.54);

    // Distance-fade depth without spawning 20+ per-line GPU ImageFiltered blur passes
    // (only apply lightweight blur to the 2 nearest lines when distanceBlur is on)
    final blurSigma = (theme.distanceBlur && widget.lyrics.synced && !active && distance <= 2)
        ? (distance * 0.9).clamp(0.0, 2.0)
        : 0.0;

    final (displayLine, backingLine) = splitLineBacking(line, lineEnd);
    final double bPres = backingLine != null
        ? backingPresence(backingLine.time, backingLine.end ?? lineEnd, pos)
        : 0.0;

    // Duet alignment: if the song has >= 2 distinct singers, align secondary voice right
    final distinctAgents = widget.lyrics.lines
        .where((l) => !l.isBackground && l.agent != null && l.agent!.isNotEmpty)
        .map((l) => l.agent!)
        .toSet()
        .toList();
    final isSecondaryVoice = distinctAgents.length >= 2 &&
        line.agent != null &&
        line.agent != distinctAgents.first;
    final align = isSecondaryVoice ? TextAlign.right : TextAlign.left;
    final crossAlign = isSecondaryVoice ? CrossAxisAlignment.end : CrossAxisAlignment.start;
    final bgScale = line.isBackground ? 0.80 : 1.0;

    final Widget leadWidget;
    if (active && widget.lyrics.synced) {
      leadWidget = SmoothKaraokeLine(
        line: displayLine,
        lineEnd: lineEnd,
        position: pos,
        fontSize: 22.5 * scale * bgScale,
        textAlign: align,
        bloom: theme.highBloom && !line.isBackground,
        accent: widget.accent,
      );
    } else {
      leadWidget = Text(
        displayLine.text,
        textAlign: align,
        style: TextStyle(
          fontSize: 22.5 * scale * bgScale,
          fontWeight: line.isBackground
              ? FontWeight.w600
              : (active ? FontWeight.w800 : FontWeight.w700),
          height: 1.26,
          letterSpacing: -0.35,
          color: Colors.white.withValues(alpha: line.isBackground ? 0.72 : 1.0),
        ),
      );
    }

    final Widget textWidget = backingLine == null
        ? leadWidget
        : Column(
            crossAxisAlignment: crossAlign,
            children: [
              leadWidget,
              AnimatedSize(
                duration: const Duration(milliseconds: 300),
                curve: Curves.easeOutCubic,
                alignment: isSecondaryVoice ? Alignment.topRight : Alignment.topLeft,
                child: bPres > 0.01
                    ? Padding(
                        padding: EdgeInsets.only(top: 5 * bPres),
                        child: Opacity(
                          opacity: bPres.clamp(0.0, 1.0),
                          child: SmoothKaraokeLine(
                            line: backingLine,
                            lineEnd: backingLine.end ?? lineEnd,
                            position: pos,
                            fontSize: (24.5 * scale * kBackingScale).clamp(13.5, 22.0),
                            textAlign: align,
                            bloom: false,
                            accent: widget.accent,
                          ),
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ],
          );

    final roman = romanizeOn ? romanizeIfNonLatin(line.text) : null;
    final cleanTrans = (translatedLine != null &&
            translatedLine.trim().isNotEmpty &&
            translatedLine.trim().toLowerCase() != line.text.trim().toLowerCase())
        ? translatedLine.trim()
        : null;
    final Widget bodyWithRoman = (roman == null && cleanTrans == null)
        ? textWidget
        : Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              textWidget,
              if (roman != null) ...[
                const SizedBox(height: 4),
                Text(
                  roman,
                  style: TextStyle(
                    fontSize: (active ? 14.0 : 12.5) * scale,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: active ? 0.72 : 0.42),
                  ),
                ),
              ],
              if (cleanTrans != null) ...[
                const SizedBox(height: 3),
                Text(
                  cleanTrans,
                  style: TextStyle(
                    fontSize: (active ? 14.0 : 12.5) * scale,
                    fontWeight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: active ? 0.76 : 0.42),
                  ),
                ),
              ],
            ],
          );

    // Constant layout geometry + GPU Transform.scale only -> ZERO layout reflow jumps!
    final targetScale = active ? 1.02 : (past ? 0.93 : 0.96);
    Widget content = AnimatedScale(
      scale: targetScale,
      alignment: isSecondaryVoice ? Alignment.centerRight : Alignment.centerLeft,
      duration: const Duration(milliseconds: 480),
      curve: CadenzaCurves.ios,
      child: AnimatedOpacity(
        opacity: opacity,
        duration: const Duration(milliseconds: 480),
        curve: CadenzaCurves.ios,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
          child: SizedBox(width: double.infinity, child: bodyWithRoman),
        ),
      ),
    );

    if (blurSigma > 0.2) {
      content = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: content,
      );
    }

    return GestureDetector(
      key: _keys[i],
      behavior: HitTestBehavior.opaque,
      onTap: widget.lyrics.synced
          ? () {
              _userScrolledAt = DateTime.fromMillisecondsSinceEpoch(0);
              widget.onSeek(line.time);
            }
          : null,
      onLongPress: widget.song != null
          ? () => showShareLyricsSheet(
                context,
                song: widget.song!,
                lyrics: widget.lyrics,
                initialLineIndex: i,
                translatedLines: allTranslatedLines,
              )
          : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: content,
      ),
    );
  }
}

class _SlimeLyricBorderPainter extends CustomPainter {
  final double fromTop;
  final double fromHeight;
  final double toTop;
  final double toHeight;
  final double t;
  final Color accent;

  _SlimeLyricBorderPainter({
    required this.fromTop,
    required this.fromHeight,
    required this.toTop,
    required this.toHeight,
    required this.t,
    required this.accent,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (toHeight <= 1.0 || size.width <= 1.0) return;
    final p = t.clamp(0.0, 1.0);
    final movingDown = toTop >= fromTop;
    final travel = (toTop - fromTop).abs();

    // Asymmetric sticky-slime timing: leading edge reaches out first while trailing edge sticks & snaps after
    final leadT = Curves.easeOutCubic.transform(p);
    final trailT = math.pow(p, 1.85).toDouble();

    final fromBottom = fromTop + fromHeight;
    final toBottom = toTop + toHeight;

    final double top = movingDown
        ? fromTop + (toTop - fromTop) * trailT
        : fromTop + (toTop - fromTop) * leadT;
    final double bottom = movingDown
        ? fromBottom + (toBottom - fromBottom) * leadT
        : fromBottom + (toBottom - fromBottom) * trailT;

    final h = (bottom - top).clamp(18.0, 600.0);
    final w = size.width;

    // Mid-flight organic hourglass waist pinch + soft jelly landing bulge
    final stretchFrac = (travel / 70.0).clamp(0.0, 1.0);
    final pinch = math.sin(math.pi * p) * 14.0 * stretchFrac;
    final landBulge = p > 0.62
        ? math.sin(math.pi * ((p - 0.62) / 0.38).clamp(0.0, 1.0)) * 2.2 * stretchFrac
        : 0.0;
    final inset = (pinch - landBulge).clamp(-3.0, 18.0);
    final r = (20.0 + pinch * 0.45).clamp(16.0, h * 0.48);

    final path = Path();
    // Top-left corner -> top edge -> top-right corner
    path.moveTo(r, top);
    path.lineTo(w - r, top);
    path.quadraticBezierTo(w, top, w, top + r);
    // Right organic slime curve (pinches inward mid-flight, plumps out on landing)
    path.cubicTo(
      w - inset,
      top + h * 0.33,
      w - inset,
      top + h * 0.67,
      w,
      bottom - r,
    );
    // Bottom-right corner -> bottom edge -> bottom-left corner
    path.quadraticBezierTo(w, bottom, w - r, bottom);
    path.lineTo(r, bottom);
    path.quadraticBezierTo(0, bottom, 0, bottom - r);
    // Left organic slime curve
    path.cubicTo(
      inset,
      top + h * 0.67,
      inset,
      top + h * 0.33,
      0,
      top + r,
    );
    path.quadraticBezierTo(0, top, r, top);
    path.close();

    final rect = Rect.fromLTWH(0, top, w, h);

    // Translucent liquid glass slime fill
    final fillPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: 0.14),
          accent.withValues(alpha: 0.07),
          Colors.white.withValues(alpha: 0.05),
        ],
      ).createShader(rect);
    canvas.drawPath(path, fillPaint);

    // Specular rim stroke hugging the morphing slime contour
    final strokePaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: [
          Colors.white.withValues(alpha: 0.26),
          Colors.white.withValues(alpha: 0.10),
        ],
      ).createShader(rect);
    canvas.drawPath(path, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _SlimeLyricBorderPainter old) =>
      old.fromTop != fromTop ||
      old.fromHeight != fromHeight ||
      old.toTop != toTop ||
      old.toHeight != toHeight ||
      old.t != t ||
      old.accent != accent;
}

/// Desktop `InterludeState` wavy 3-dot intro / long pause indicator (`• • •`):
/// Smoothly opens in, then slowly fills each dot one by one (0-33%, 33-66%, 66-100%)
/// with a gentle sinusoidal wave bob and finale glow before the next lyric enters.
class WavyPauseDots extends StatelessWidget {
  final double progress;
  final double timeSec;
  final bool playing;
  final double dotSize;
  final MainAxisAlignment alignment;

  const WavyPauseDots({
    super.key,
    required this.progress,
    required this.timeSec,
    this.playing = true,
    this.dotSize = 9.0,
    this.alignment = MainAxisAlignment.start,
  });

  @override
  Widget build(BuildContext context) {
    final p = progress.clamp(0.0, 1.0);
    // Smooth open at start (first 8%) and smooth collapse at end (last 6%)
    final openFade = _smoothstep(p / 0.08);
    final closeFade = 1.0 - _smoothstep((p - 0.94) / 0.06);
    final envelope = (openFade * closeFade).clamp(0.0, 1.0);
    final finale = p > 0.88 ? math.sin(math.pi * ((p - 0.88) / 0.12).clamp(0.0, 1.0)) * 0.65 : 0.0;

    return Opacity(
      opacity: envelope,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        mainAxisAlignment: alignment,
        children: List.generate(3, (k) {
          // Each dot fills slowly one by one across its 1/3 slice of the pause
          final segStart = k / 3.0;
          final segLen = 1.0 / 3.0;
          final fill = _smoothstep((p - segStart) / (segLen * 0.88));
          final wave = playing
              ? math.sin((timeSec * math.pi * 2.0 / 2.6) + k * 0.9)
              : 0.0;
          final dy = -3.4 * wave * envelope;
          final sz = dotSize * (0.76 + 0.30 * fill);
          final alpha = (0.20 + 0.80 * fill).clamp(0.18, 1.0);
          final glowAlpha = ((fill * 0.42) + finale * 0.35).clamp(0.0, 0.85);
          return Transform.translate(
            offset: Offset(0, dy),
            child: Container(
              margin: EdgeInsets.symmetric(horizontal: dotSize * 0.38),
              width: sz,
              height: sz,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withValues(alpha: alpha),
                boxShadow: glowAlpha > 0.08
                    ? [
                        BoxShadow(
                          color: Colors.white.withValues(alpha: glowAlpha),
                          blurRadius: 10,
                        ),
                      ]
                    : null,
              ),
            ),
          );
        }),
      ),
    );
  }
}
