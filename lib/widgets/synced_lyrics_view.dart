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
import 'share_lyrics_sheet.dart';

const double kBackingScale = 21.0 / 32.0;

bool _isCenterAgent(String? agent) {
  if (agent == null || agent.isEmpty) return false;
  final a = agent.trim().toLowerCase();
  return a == 'v1000' || a == 'both' || a == 'all' || a == 'group' || a == 'chorus';
}

TextAlign lyricAlignFor(
  LyricLine line,
  List<String> distinctAgents, {
  bool centerSolo = false,
}) {
  if (_isCenterAgent(line.agent)) return TextAlign.center;
  final leadAgents = distinctAgents.where((a) => !_isCenterAgent(a)).toList();
  if (leadAgents.length < 2) {
    return centerSolo ? TextAlign.center : TextAlign.left;
  }
  final secondary = line.agent != null && line.agent != leadAgents.first;
  return secondary ? TextAlign.right : TextAlign.left;
}

CrossAxisAlignment lyricCrossAlignFor(TextAlign align) => switch (align) {
      TextAlign.right => CrossAxisAlignment.end,
      TextAlign.center => CrossAxisAlignment.center,
      _ => CrossAxisAlignment.start,
    };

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
          subText: line.subText,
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
      subText: line.subText,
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

const double _kDropEm = 0.094;
const double _kRiseDoneAt = 0.85;
const double _kLetterShare = 0.55;
const double _kLetterLead = 0.50;
const double _kLetterSpan = 2.50;
const double _kSoft = 0.60;
const double _kFastSecPerChar = 0.10;
const double _kSlowSecPerChar = 0.34;
const double _kHeldZoom = 0.075;
const double _kHeldLiftEm = 0.08;
const double _kUnsungAlpha = 0.54;

// Desktop lyrics_anim.rs resting scale, alpha, recenter & stagger constants
const double _kActiveScale = 1.06;
const double _kUpcomingScale = 0.98;
const double _kPastScale = 0.93;
const double _kUpcomingAlpha = 0.50;
const double _kPastAlpha = 0.24;
const double _kStaggerPerRow = 0.055;
const int _kStaggerRows = 9;
const Curve _kRecenterCurve = Cubic(0.22, 1.0, 0.36, 1.0);

double _heldWeight(double startSec, double endSec, String word) {
  final span = (endSec - startSec).clamp(0.0, 30.0);
  var wLen = 0;
  for (final u in word.runes) {
    final isSyl = (u >= 0x3040 && u <= 0x30FF) ||
        (u >= 0x4E00 && u <= 0x9FFF) ||
        (u >= 0x3400 && u <= 0x4DBF) ||
        (u >= 0xAC00 && u <= 0xD7AF);
    wLen += isSyl ? 3 : 1;
  }
  final secPerChar = span / math.max(1, wLen);
  return _smoothstep((secPerChar - _kFastSecPerChar) / (_kSlowSecPerChar - _kFastSecPerChar));
}

double _noteEnvelope(double startSec, double endSec, double nowSec, double attack, double release) {
  if (endSec <= startSec || nowSec < startSec || nowSec > endSec) return 0.0;
  final p = (nowSec - startSec) / (endSec - startSec);
  final a = attack > 0 ? p / attack : 1.0;
  final r = release > 0 ? (1.0 - p) / release : 1.0;
  return _smoothstep(math.min(a, r).clamp(0.0, 1.0));
}

class _MappedWord {
  final int startChar;
  final int endChar;
  final int letters;
  final double startSec;
  final double endSec;
  final double hold;
  final bool glideSpace;

  const _MappedWord({
    required this.startChar,
    required this.endChar,
    required this.letters,
    required this.startSec,
    required this.endSec,
    required this.hold,
    required this.glideSpace,
  });
}

List<_MappedWord> _mapWordsToText(String fullText, List<LyricWord> spans) {
  final out = <_MappedWord>[];
  var cursor = 0;
  var prevStartSec = -1.0;
  for (var i = 0; i < spans.length; i++) {
    final w = spans[i];
    final clean = w.text.trim();
    if (clean.isEmpty) continue;
    final found = fullText.indexOf(clean, cursor);
    final startIdx = found >= 0 ? found : cursor.clamp(0, fullText.length);
    final endIdx = (startIdx + clean.length).clamp(startIdx, fullText.length);
    cursor = endIdx;
    var startSec = w.start.inMilliseconds / 1000.0;
    if (prevStartSec >= 0.0 && startSec < prevStartSec) {
      startSec = prevStartSec;
    }
    prevStartSec = startSec;
    final endSec = math.max(startSec + 0.06, w.end.inMilliseconds / 1000.0);
    final nextStart = i + 1 < spans.length ? spans[i + 1].start.inMilliseconds / 1000.0 : endSec + 1.0;
    out.add(_MappedWord(
      startChar: startIdx,
      endChar: endIdx,
      letters: math.max(1, endIdx - startIdx),
      startSec: startSec,
      endSec: endSec,
      hold: _heldWeight(startSec, endSec, clean),
      glideSpace: (nextStart - endSec) <= 0.03,
    ));
  }
  return out;
}

class _CachedGlyph {
  final String ch;
  final double left;
  final double top;
  final double width;
  final double height;
  final TextPainter unsungTp;
  final TextPainter sungTp;

  const _CachedGlyph({
    required this.ch,
    required this.left,
    required this.top,
    required this.width,
    required this.height,
    required this.unsungTp,
    required this.sungTp,
  });
}

class _LineLayoutCache {
  final String key;
  final double height;
  final List<_CachedGlyph?> glyphs;
  final Map<int, double> wordCenterX;

  const _LineLayoutCache({
    required this.key,
    required this.height,
    required this.glyphs,
    required this.wordCenterX,
  });
}

final Map<String, _LineLayoutCache> _karaokeLayoutCache = {};

_LineLayoutCache _getOrBuildLayoutCache({
  required String text,
  required TextStyle style,
  required TextAlign textAlign,
  required double maxWidth,
  required int? maxLines,
  required List<_MappedWord> words,
}) {
  final key = '$text|${style.fontSize?.toStringAsFixed(2)}|${maxWidth.toStringAsFixed(1)}|$textAlign|$maxLines';
  final hit = _karaokeLayoutCache[key];
  if (hit != null) return hit;

  if (_karaokeLayoutCache.length > 96) {
    _karaokeLayoutCache.clear();
  }

  final fullTp = TextPainter(
    text: TextSpan(text: text, style: style),
    textAlign: textAlign,
    textDirection: TextDirection.ltr,
    maxLines: maxLines,
  )..layout(minWidth: maxWidth, maxWidth: maxWidth);

  final unsungStyle = style.copyWith(color: Colors.white.withValues(alpha: _kUnsungAlpha));
  final sungStyle = style.copyWith(color: Colors.white);

  final glyphs = List<_CachedGlyph?>.filled(text.length, null);
  final wordCenterX = <int, double>{};

  for (var wi = 0; wi < words.length; wi++) {
    final w = words[wi];
    final wordBoxes = fullTp.getBoxesForSelection(
      TextSelection(baseOffset: w.startChar, extentOffset: w.endChar),
    );
    if (wordBoxes.isNotEmpty) {
      wordCenterX[wi] = (wordBoxes.first.left + wordBoxes.last.right) * 0.5;
    }
    for (var c = 0; c < w.letters; c++) {
      final charIdx = w.startChar + c;
      if (charIdx >= text.length) break;
      final boxes = fullTp.getBoxesForSelection(
        TextSelection(baseOffset: charIdx, extentOffset: charIdx + 1),
      );
      if (boxes.isEmpty) continue;
      final box = boxes.first;
      final ch = text[charIdx];
      final uTp = TextPainter(
        text: TextSpan(text: ch, style: unsungStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      final sTp = TextPainter(
        text: TextSpan(text: ch, style: sungStyle),
        textDirection: TextDirection.ltr,
      )..layout();
      glyphs[charIdx] = _CachedGlyph(
        ch: ch,
        left: box.left,
        top: box.top,
        width: (box.right - box.left).clamp(1.0, 200.0),
        height: (box.bottom - box.top).clamp(1.0, 200.0),
        unsungTp: uTp,
        sungTp: sTp,
      );
    }
  }

  final built = _LineLayoutCache(
    key: key,
    height: fullTp.height,
    glyphs: glyphs,
    wordCenterX: wordCenterX,
  );
  _karaokeLayoutCache[key] = built;
  return built;
}

class SmoothKaraokeLine extends StatelessWidget {
  final LyricLine line;
  final Duration lineEnd;
  final Duration position;
  final double fontSize;
  final TextAlign textAlign;
  final bool bloom;
  final Color accent;
  final String? fontFamily;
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
    this.fontFamily,
    this.maxLines,
  });

  @override
  Widget build(BuildContext context) {
    final fullText = line.text;
    final baseStyle = TextStyle(
      fontFamily: fontFamily,
      fontSize: fontSize,
      fontWeight: FontWeight.w800,
      height: 1.26,
      letterSpacing: fontFamily == 'monospace' ? -0.6 : -0.35,
      color: Colors.white,
    );

    // Line-synced lyrics (without real per-word timestamps): render crisp illuminated text with NO fill-up sweep animation
    if (!line.hasWordSync || fullText.isEmpty) {
      return Text(
        fullText,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: maxLines != null ? TextOverflow.fade : null,
        style: baseStyle.copyWith(
          shadows: bloom
              ? [
                  Shadow(
                    color: Colors.white.withValues(alpha: 0.28),
                    blurRadius: 14,
                  ),
                ]
              : null,
        ),
      );
    }

    final spans = effectiveWordSpans(line, lineEnd);
    if (spans.isEmpty) {
      return Text(
        fullText,
        textAlign: textAlign,
        maxLines: maxLines,
        overflow: maxLines != null ? TextOverflow.fade : null,
        style: baseStyle,
      );
    }

    final mapped = _mapWordsToText(fullText, spans);
    final nowSec = position.inMilliseconds / 1000.0;

    return LayoutBuilder(
      builder: (context, constraints) {
        final maxW = constraints.maxWidth.isFinite ? constraints.maxWidth : 300.0;
        final cache = _getOrBuildLayoutCache(
          text: fullText,
          style: baseStyle,
          textAlign: textAlign,
          maxWidth: maxW,
          maxLines: maxLines,
          words: mapped,
        );

        return SizedBox(
          width: maxW,
          height: cache.height,
          child: CustomPaint(
            painter: _WavyKaraokePainter(
              cache: cache,
              style: baseStyle,
              words: mapped,
              nowSec: nowSec,
              bloom: bloom,
            ),
          ),
        );
      },
    );
  }
}

class _WavyKaraokePainter extends CustomPainter {
  final _LineLayoutCache cache;
  final TextStyle style;
  final List<_MappedWord> words;
  final double nowSec;
  final bool bloom;

  const _WavyKaraokePainter({
    required this.cache,
    required this.style,
    required this.words,
    required this.nowSec,
    required this.bloom,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final fontSize = style.fontSize ?? 22.0;

    for (var wi = 0; wi < words.length; wi++) {
      final w = words[wi];
      final rawP = ((nowSec - w.startSec) / math.max(0.01, w.endSec - w.startSec)).clamp(0.0, 1.0);
      final p = (w.glideSpace && w.letters > 0)
          ? ((rawP * (w.letters + 0.40)) / w.letters).clamp(0.0, 1.0)
          : rawP;
      final head = -_kSoft + p * (w.letters + 2.0 * _kSoft);
      final wordRise = (p / _kRiseDoneAt).clamp(0.0, 1.0);
      final swellEnv = w.hold > 0.0
          ? w.hold * _noteEnvelope(w.startSec, w.endSec, nowSec, 0.20, 0.12)
          : 0.0;
      final glowEnv = w.hold > 0.0
          ? w.hold * _noteEnvelope(w.startSec, w.endSec, nowSec, 0.35, 0.30)
          : 0.0;

      final wordCenterX = cache.wordCenterX[wi] ?? 0.0;

      double meanSwell = 0.0;
      if (swellEnv > 0.002) {
        for (var c = 0; c < w.letters; c++) {
          meanSwell += swellEnv * _smoothstep(((head - c + 0.35) / 1.40).clamp(0.0, 1.0));
        }
        meanSwell /= w.letters;
      }

      for (var c = 0; c < w.letters; c++) {
        final charIdx = w.startChar + c;
        if (charIdx >= cache.glyphs.length) break;
        final g = cache.glyphs[charIdx];
        if (g == null) continue;

        final lit = ((head + _kSoft - c) / (2.0 * _kSoft)).clamp(0.0, 1.0);
        final litEnd = ((head + _kSoft - (c + 1.0)) / (2.0 * _kSoft)).clamp(0.0, 1.0);
        final letterRise = ((head - c + _kLetterLead) / _kLetterSpan).clamp(0.0, 1.0);
        final rise = _smoothstep(wordRise * (1.0 - _kLetterShare) + letterRise * _kLetterShare);
        final rawSwell = swellEnv * _smoothstep(((head - c + 0.35) / 1.40).clamp(0.0, 1.0));
        final swell = rawSwell < 0.002 ? 0.0 : rawSwell;

        final scale = 1.0 + _kHeldZoom * swell;
        final gCenterX = g.left + g.width * 0.5;
        final dx = (gCenterX - wordCenterX) * _kHeldZoom * meanSwell;
        final dy = _kDropEm * fontSize * (1.0 - rise) - _kHeldLiftEm * fontSize * swell;

        final TextPainter ctp;
        if (lit <= 0.001) {
          ctp = g.unsungTp;
        } else if (lit >= 0.999 && litEnd >= 0.999) {
          if (bloom && glowEnv > 0.04) {
            ctp = TextPainter(
              text: TextSpan(
                text: g.ch,
                style: style.copyWith(
                  color: Colors.white,
                  shadows: [
                    Shadow(
                      color: Colors.white.withValues(alpha: (0.16 + glowEnv * 0.44).clamp(0.0, 0.78)),
                      blurRadius: 8.0 + glowEnv * 12.0,
                    ),
                  ],
                ),
              ),
              textDirection: TextDirection.ltr,
            )..layout();
          } else {
            ctp = g.sungTp;
          }
        } else {
          final stopA = (head - _kSoft - c).clamp(0.0, 1.0);
          final stopB = (head + _kSoft - c).clamp(stopA, 1.0);
          final gradPaint = Paint()
            ..shader = LinearGradient(
              begin: Alignment.centerLeft,
              end: Alignment.centerRight,
              colors: [
                Colors.white,
                Colors.white,
                Colors.white.withValues(alpha: _kUnsungAlpha),
                Colors.white.withValues(alpha: _kUnsungAlpha),
              ],
              stops: [0.0, stopA, stopB, 1.0],
            ).createShader(Rect.fromLTWH(0, 0, g.width, g.height));
          ctp = TextPainter(
            text: TextSpan(
              text: g.ch,
              style: style.copyWith(
                color: null,
                foreground: gradPaint,
                shadows: bloom
                    ? [
                        Shadow(
                          color: Colors.white.withValues(alpha: (0.36 + glowEnv * 0.35).clamp(0.0, 0.75)),
                          blurRadius: 11.0 + glowEnv * 10.0,
                        ),
                      ]
                    : null,
              ),
            ),
            textDirection: TextDirection.ltr,
          )..layout();
        }

        // Paint anchored to exact box.left / box.top so characters NEVER overlap!
        canvas.save();
        if ((scale - 1.0).abs() > 0.001) {
          final cx = g.left + g.width * 0.5 + dx;
          final cy = g.top + g.height * 0.5 + dy;
          canvas.translate(cx, cy);
          canvas.scale(scale, scale);
          ctp.paint(canvas, Offset(-g.width * 0.5, -g.height * 0.5));
        } else {
          ctp.paint(canvas, Offset(g.left + dx, g.top + dy));
        }
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WavyKaraokePainter old) =>
      old.nowSec != nowSec ||
      old.cache.key != cache.key ||
      old.bloom != bloom;
}

class SyncedLyricsView extends ConsumerStatefulWidget {
  final SongItem? song;
  final LyricsResult lyrics;
  final Duration position;
  final bool playing;
  final double speed;
  final Color accent;
  final ValueChanged<Duration> onSeek;

  const SyncedLyricsView({
    super.key,
    this.song,
    required this.lyrics,
    required this.position,
    this.playing = true,
    this.speed = 1.0,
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
  late List<GlobalKey> _keys;

  int _lastActive = -1;
  int _prevActive = -1;
  DateTime _lineChangedAt = DateTime.fromMillisecondsSinceEpoch(0);
  DateTime _userScrolledAt = DateTime.fromMillisecondsSinceEpoch(0);

  // Desktop-style elastic chain-trail stagger springs for rows below the active line
  List<double> _rowLags = [];
  List<double> _rowVels = [];
  double _lastScrollOffset = 0.0;
  DateTime _lastTickTime = DateTime.now();

  Duration _anchorPos = Duration.zero;
  DateTime _anchorTime = DateTime.now();
  Duration _smoothPos = Duration.zero;
  int? _holdingIndex;
  int? _longPressedIndex;

  @override
  void initState() {
    super.initState();
    final n = widget.lyrics.lines.length;
    _keys = List.generate(n, (_) => GlobalKey());
    _rowLags = List<double>.filled(n, 0.0);
    _rowVels = List<double>.filled(n, 0.0);
    _anchorPos = widget.position;
    _smoothPos = widget.position;
    _anchorTime = DateTime.now();
    _lastTickTime = DateTime.now();
    _ticker = createTicker(_onTick);
    if (widget.playing && widget.lyrics.synced) {
      _ticker.start();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.lyrics.synced) return;
      final offsetMs = _currentOffsetMs();
      final active = _activeIndex(offsetMs);
      if (active >= 0) {
        _lastActive = active;
        _scrollToLine(active, instant: true);
      }
    });
  }

  int _currentOffsetMs() {
    final pbOffset = ref.read(playbackPrefsProvider).effectiveLyricsOffsetMs(widget.song?.id);
    final themeOffset = ref.read(themeSettingsProvider).lyricsOffsetMs;
    return pbOffset + themeOffset;
  }

  /// Critically-damped spring step matching Desktop `damped_step(x, v, target, smooth_time, dt)`.
  (double, double) _dampedStep(double x, double v, double target, double smoothTime, double dt) {
    final omega = 2.0 / smoothTime.clamp(0.01, 4.0);
    final od = omega * dt;
    final exp = 1.0 / (1.0 + od + 0.48 * od * od + 0.235 * od * od * od);
    final change = x - target;
    final temp = (v + omega * change) * dt;
    final nextV = (v - omega * temp) * exp;
    final nextX = target + (change + temp) * exp;
    return (nextX, nextV);
  }

  void _onTick(Duration _) {
    if (!mounted || !widget.playing) return;
    final now = DateTime.now();
    final dt = (now.difference(_lastTickTime).inMicroseconds / 1e6).clamp(0.001, 0.064);
    _lastTickTime = now;

    // Step elastic chain-trail stagger springs when auto-scrolling
    var staggerMoved = false;
    if (_scroll.hasClients) {
      final curOff = _scroll.offset;
      final delta = curOff - _lastScrollOffset;
      _lastScrollOffset = curOff;
      final recentlyTouched = now.difference(_userScrolledAt) < const Duration(milliseconds: 3500);
      if (!recentlyTouched && delta.abs() > 0.05 && delta.abs() < 120.0 && _lastActive >= 0) {
        final startRow = _lastActive + 1;
        final endRow = math.min(_rowLags.length, startRow + _kStaggerRows * 2);
        for (var r = startRow; r < endRow; r++) {
          _rowLags[r] = (_rowLags[r] + delta * 0.85).clamp(-90.0, 90.0);
        }
      }
    }

    final anchor = _lastActive >= 0 ? _lastActive : 0;
    for (var r = 0; r < _rowLags.length; r++) {
      if (_rowLags[r] == 0.0 && _rowVels[r] == 0.0) continue;
      final k = (r - anchor).clamp(1, _kStaggerRows).toDouble();
      final (nx, nv) = _dampedStep(_rowLags[r], _rowVels[r], 0.0, _kStaggerPerRow * k, dt);
      if (nx.abs() < 0.25 && nv.abs() < 3.0) {
        _rowLags[r] = 0.0;
        _rowVels[r] = 0.0;
      } else {
        _rowLags[r] = nx;
        _rowVels[r] = nv;
        staggerMoved = true;
      }
    }

    final elapsedUs = now.difference(_anchorTime).inMicroseconds;
    final next = _anchorPos + Duration(microseconds: (elapsedUs * widget.speed).round());
    if ((next - _smoothPos).inMilliseconds.abs() >= 16 || staggerMoved) {
      final offsetMs = _currentOffsetMs();
      final active = _activeIndexFor(next, offsetMs);
      final lineChanged = widget.lyrics.synced && active != _lastActive && active >= 0;
      setState(() {
        _smoothPos = next;
        if (lineChanged) {
          _prevActive = _lastActive;
          _lastActive = active;
          _lineChangedAt = now;
        }
      });
      if (lineChanged) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          final recentlyTouched =
              DateTime.now().difference(_userScrolledAt) < const Duration(milliseconds: 3500);
          if (!recentlyTouched) {
            _scrollToLine(active, instant: false);
          }
        });
      }
    }
  }

  @override
  void didUpdateWidget(covariant SyncedLyricsView old) {
    super.didUpdateWidget(old);
    if (old.lyrics.lines.length != widget.lyrics.lines.length) {
      final n = widget.lyrics.lines.length;
      _keys = List.generate(n, (_) => GlobalKey());
      _rowLags = List<double>.filled(n, 0.0);
      _rowVels = List<double>.filled(n, 0.0);
      _lastActive = -1;
      _prevActive = -1;
    }
    if (old.speed != widget.speed) {
      _anchorPos = _smoothPos;
      _anchorTime = DateTime.now();
    }
    if (old.position != widget.position) {
      final deltaMs = widget.position.inMilliseconds - _smoothPos.inMilliseconds;
      final jumpedFar = deltaMs.abs() > 1400 || deltaMs < -450;
      if (jumpedFar || !widget.playing) {
        _anchorPos = widget.position;
        _anchorTime = DateTime.now();
        _smoothPos = widget.position;
      } else if (deltaMs.abs() >= 220) {
        // Softly converge medium drift without hard-snapping backwards during active karaoke playback
        final nudged = Duration(milliseconds: _smoothPos.inMilliseconds + (deltaMs * 0.35).round());
        _anchorPos = nudged;
        _anchorTime = DateTime.now();
        _smoothPos = nudged;
      }
    }
    final wantTick = widget.playing && widget.lyrics.synced;
    if (wantTick && !_ticker.isActive) {
      _anchorTime = DateTime.now();
      _lastTickTime = DateTime.now();
      _ticker.start();
    } else if (!wantTick && _ticker.isActive) {
      _ticker.stop();
    }

    final offsetMs = _currentOffsetMs();
    final active = _activeIndex(offsetMs);
    if (widget.lyrics.synced && active != _lastActive && active >= 0) {
      _prevActive = _lastActive;
      _lastActive = active;
      _lineChangedAt = DateTime.now();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final recentlyTouched =
            DateTime.now().difference(_userScrolledAt) < const Duration(milliseconds: 3500);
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

  void _scrollToLine(int idx, {bool instant = false}) {
    if (!mounted || !_scroll.hasClients || idx < 0 || idx >= _keys.length) return;
    final itemBox = _keys[idx].currentContext?.findRenderObject() as RenderBox?;
    final contentBox = _contentKey.currentContext?.findRenderObject() as RenderBox?;
    if (itemBox == null || contentBox == null || !itemBox.hasSize) return;
    final relY = itemBox.localToGlobal(Offset.zero, ancestor: contentBox).dy;
    final viewportH = _scroll.position.viewportDimension;
    final desired = (relY - viewportH * 0.34).clamp(0.0, _scroll.position.maxScrollExtent);
    if ((desired - _scroll.offset).abs() < 4.0) return;
    final farJump = (desired - _scroll.offset).abs() > viewportH * 0.8;
    if (instant || farJump) {
      for (var r = 0; r < _rowLags.length; r++) {
        _rowLags[r] = 0.0;
        _rowVels[r] = 0.0;
      }
      _scroll.jumpTo(desired);
      _lastScrollOffset = desired;
    } else {
      // Desktop RECENTER_SECS = 950ms on Curve::Recenter
      _scroll.animateTo(
        desired,
        duration: const Duration(milliseconds: 950),
        curve: _kRecenterCurve,
      );
    }
  }

  @override
  void dispose() {
    _ticker.dispose();
    _scroll.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final romanizeOn = ref.watch(playbackPrefsProvider.select((s) => s.romanizeLyrics));
    final translateOn = ref.watch(playbackPrefsProvider.select((s) => s.lyricsTranslateEnabled));
    final subMode = ref.watch(playbackPrefsProvider.select((s) => s.lyricsSubMode));
    final pbOffsetMs = ref.watch(
      playbackPrefsProvider.select((s) => s.effectiveLyricsOffsetMs(widget.song?.id)),
    );
    final wantTranslate =
        subMode == 'translation' || (subMode == 'auto' && translateOn);
    final translatedLines = (wantTranslate && widget.song != null)
        ? (ref.watch(songLyricsTranslationProvider((widget.song!, widget.lyrics))).asData?.value ?? const <String>[])
        : const <String>[];
    final theme = ref.watch(themeSettingsProvider);
    final effectiveOffsetMs = pbOffsetMs + theme.lyricsOffsetMs;
    final pos = _adjustedPos(effectiveOffsetMs);
    final activeIdx = _activeIndex(effectiveOffsetMs);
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
    // Compute distinct duet singers ONCE per build instead of O(N^2) inside _buildLine!
    final distinctAgents = widget.lyrics.lines
        .where((l) => !l.isBackground && l.agent != null && l.agent!.isNotEmpty)
        .map((l) => l.agent!)
        .toSet()
        .toList();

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
          stops: [0.0, 0.14, 0.84, 1.0],
        ).createShader(bounds),
        blendMode: BlendMode.dstIn,
        child: SingleChildScrollView(
          controller: _scroll,
          physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
          padding: const EdgeInsets.fromLTRB(18, 48, 18, 180),
          child: Column(
            key: _contentKey,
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
                      subMode,
                      i < translatedLines.length ? translatedLines[i] : null,
                      translatedLines,
                      distinctAgents,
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
    String subMode,
    String? translatedLine,
    List<String> allTranslatedLines,
    List<String> distinctAgents,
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
                ? _kPastAlpha
                : (_kUpcomingAlpha - (distance - 1).clamp(0, 4) * 0.05).clamp(0.24, _kUpcomingAlpha);

    // Desktop progressive distance blur (soft -> medium -> atmospheric) when user isn't scrolling
    final recentlyScrolled = DateTime.now().difference(_userScrolledAt) < const Duration(milliseconds: 3500);
    final blurSigma = (theme.distanceBlur && widget.lyrics.synced && !active && !recentlyScrolled)
        ? (distance * 1.75).clamp(0.0, 5.5)
        : 0.0;

    final (displayLine, backingLine) = splitLineBacking(line, lineEnd);
    final double bPres = backingLine != null
        ? backingPresence(backingLine.time, backingLine.end ?? lineEnd, pos)
        : 0.0;

    final align = lyricAlignFor(line, distinctAgents);
    final crossAlign = lyricCrossAlignFor(align);
    final bgScale = line.isBackground ? 0.80 : 1.0;

    final lyricFontFamily = switch (theme.lyricsFont) {
      'serif' => 'serif',
      'mono' => 'monospace',
      _ => null,
    };

    final lingeringPrev = i == _prevActive &&
        DateTime.now().difference(_lineChangedAt) < const Duration(milliseconds: 620);
    final Widget leadWidget;
    if ((active || lingeringPrev) && widget.lyrics.synced) {
      leadWidget = SmoothKaraokeLine(
        line: displayLine,
        lineEnd: lineEnd,
        position: pos,
        fontSize: 24.5 * scale * bgScale,
        textAlign: align,
        bloom: theme.highBloom && !line.isBackground && active,
        accent: widget.accent,
        fontFamily: lyricFontFamily,
      );
    } else {
      leadWidget = Text(
        displayLine.text,
        textAlign: align,
        style: TextStyle(
          fontFamily: lyricFontFamily,
          fontSize: 24.5 * scale * bgScale,
          fontWeight: line.isBackground ? FontWeight.w600 : FontWeight.w800,
          height: 1.24,
          letterSpacing: lyricFontFamily == 'monospace' ? -0.6 : -0.35,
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
                alignment: align == TextAlign.right
                    ? Alignment.topRight
                    : (align == TextAlign.center ? Alignment.topCenter : Alignment.topLeft),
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

    // Prefer Apple Music's official embedded translation/sub-line (matching Desktop!),
    // controlled by 1-tap lyricsSubMode ('auto' | 'translation' | 'romanize' | 'off').
    final embeddedSub = (line.subText != null &&
            line.subText!.trim().isNotEmpty &&
            line.subText!.trim().toLowerCase() != line.text.trim().toLowerCase())
        ? line.subText!.trim()
        : null;
    final String? roman;
    final String? cleanTrans;
    if (subMode == 'off') {
      roman = null;
      cleanTrans = null;
    } else if (subMode == 'romanize') {
      roman = romanizeIfNonLatin(line.text) ?? embeddedSub;
      cleanTrans = null;
    } else if (subMode == 'translation') {
      roman = embeddedSub;
      cleanTrans = (translatedLine != null &&
              translatedLine.trim().isNotEmpty &&
              translatedLine.trim().toLowerCase() != line.text.trim().toLowerCase() &&
              translatedLine.trim().toLowerCase() != (roman ?? '').toLowerCase())
          ? translatedLine.trim()
          : null;
    } else {
      roman = romanizeOn ? (embeddedSub ?? romanizeIfNonLatin(line.text)) : embeddedSub;
      cleanTrans = (translatedLine != null &&
              translatedLine.trim().isNotEmpty &&
              translatedLine.trim().toLowerCase() != line.text.trim().toLowerCase() &&
              translatedLine.trim().toLowerCase() != (roman ?? '').toLowerCase())
          ? translatedLine.trim()
          : null;
    }
    final Widget bodyWithRoman = (roman == null && cleanTrans == null)
        ? textWidget
        : Column(
            crossAxisAlignment: crossAlign,
            children: [
              textWidget,
              if (roman != null) ...[
                const SizedBox(height: 5),
                Text(
                  roman,
                  textAlign: align,
                  style: TextStyle(
                    fontSize: (active ? 14.0 : 12.5) * scale,
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                    color: Colors.white.withValues(alpha: active ? 0.74 : 0.44),
                  ),
                ),
              ],
              if (cleanTrans != null) ...[
                const SizedBox(height: 3),
                Text(
                  cleanTrans,
                  textAlign: align,
                  style: TextStyle(
                    fontSize: (active ? 14.0 : 12.5) * scale,
                    fontWeight: FontWeight.w500,
                    height: 1.3,
                    color: Colors.white.withValues(alpha: active ? 0.78 : 0.44),
                  ),
                ),
              ],
            ],
          );

    final isHolding = _holdingIndex == i;
    final isLongPressed = _longPressedIndex == i;
    final borderOn = isHolding || isLongPressed;
    // Desktop anchored scaling (1.06 active / 0.98 upcoming / 0.93 past) over LOOK_SECS = 600ms!
    final targetScale = isLongPressed
        ? 1.07
        : (isHolding ? 1.04 : (active ? _kActiveScale : (past ? _kPastScale : _kUpcomingScale)));
    final lagY = i < _rowLags.length ? _rowLags[i] : 0.0;
    Widget content = Transform.translate(
      offset: Offset(0, lagY),
      child: AnimatedScale(
        scale: targetScale,
        alignment: align == TextAlign.right
            ? Alignment.centerRight
            : (align == TextAlign.center ? Alignment.center : Alignment.centerLeft),
        duration: Duration(milliseconds: isHolding ? 460 : 600),
        curve: Curves.easeOutCubic,
        child: AnimatedOpacity(
          opacity: borderOn ? 1.0 : opacity,
          duration: Duration(milliseconds: isHolding ? 460 : 600),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: Duration(milliseconds: isHolding ? 480 : 240),
            curve: Curves.easeOutCubic,
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
            decoration: BoxDecoration(
              color: borderOn
                  ? widget.accent.withValues(alpha: isLongPressed ? 0.18 : 0.10)
                  : Colors.transparent,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: borderOn
                    ? widget.accent.withValues(alpha: isLongPressed ? 0.92 : 0.65)
                    : Colors.transparent,
                width: 1.6,
              ),
              boxShadow: borderOn
                  ? [
                      BoxShadow(
                        color: widget.accent.withValues(alpha: isLongPressed ? 0.34 : 0.18),
                        blurRadius: 18,
                        spreadRadius: 1,
                      ),
                    ]
                  : null,
            ),
            child: SizedBox(width: double.infinity, child: bodyWithRoman),
          ),
        ),
      ),
    );

    if (blurSigma > 0.25 && !borderOn) {
      content = ImageFiltered(
        imageFilter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: content,
      );
    }

    return RepaintBoundary(
      key: _keys[i],
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: widget.song != null ? (_) => setState(() => _holdingIndex = i) : null,
        onTapUp: (_) {
          if (_holdingIndex == i) setState(() => _holdingIndex = null);
        },
        onTapCancel: () {
          if (_holdingIndex == i) setState(() => _holdingIndex = null);
        },
        onTap: widget.lyrics.synced
            ? () {
                _userScrolledAt = DateTime.fromMillisecondsSinceEpoch(0);
                setState(() {
                  _anchorPos = line.time;
                  _anchorTime = DateTime.now();
                  _smoothPos = line.time;
                });
                widget.onSeek(line.time);
              }
            : null,
        onLongPress: widget.song != null
            ? () async {
                setState(() {
                  _holdingIndex = null;
                  _longPressedIndex = i;
                });
                await showShareLyricsSheet(
                  context,
                  song: widget.song!,
                  lyrics: widget.lyrics,
                  initialLineIndex: i,
                  translatedLines: allTranslatedLines,
                );
                if (mounted) {
                  setState(() => _longPressedIndex = null);
                }
              }
            : null,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: content,
        ),
      ),
    );
  }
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
