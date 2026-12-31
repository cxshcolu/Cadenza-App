import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../models/song.dart';
import '../providers/account_provider.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/toast_provider.dart';
import '../services/library_db.dart';
import '../services/lyric_share_service.dart';
import '../services/lyrics_service.dart';
import '../services/wrapped_soundtrack_player.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_badges.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/wrapped_art.dart';

/// Returns days left in the current calendar month (0 on last day, 2 three days before).
int daysRemainingInMonth([DateTime? now]) {
  final dt = now ?? DateTime.now();
  final lastDay = DateTime(dt.year, dt.month + 1, 0).day;
  return (lastDay - dt.day).clamp(0, 31);
}

bool isMonthlyWrappedUnlocked([DateTime? now]) => daysRemainingInMonth(now) <= 3;

String currentWrappedMonthName([DateTime? now]) {
  final dt = now ?? DateTime.now();
  const months = [
    'January', 'February', 'March', 'April', 'May', 'June',
    'July', 'August', 'September', 'October', 'November', 'December',
  ];
  return months[dt.month - 1];
}

class _GenreScore {
  final String name;
  final int percent;
  final Color color;
  final String tagline;

  const _GenreScore(this.name, this.percent, this.color, this.tagline);
}

class WrappedScreen extends ConsumerStatefulWidget {
  final ListeningStats stats;
  final List<CadenzaBadge> badges;
  final int likedCount;
  final int? wrappedYear;
  final int? wrappedMonth;

  const WrappedScreen({
    super.key,
    required this.stats,
    required this.badges,
    required this.likedCount,
    this.wrappedYear,
    this.wrappedMonth,
  });

  @override
  ConsumerState<WrappedScreen> createState() => _WrappedScreenState();
}

class _WrappedScreenState extends ConsumerState<WrappedScreen>
    with TickerProviderStateMixin {
  static const int _slideCount = 10;

  static const List<int> _slideDurationsMs = [
    4400, // 0: Personal Opening
    5600, // 1: Listening Time & Peak Clock
    6000, // 2: Top Genre Spectrum
    4200, // 3: Mystery Vinyl Build-Up (Spoiler-Free)
    7400, // 4: Your #1 Track + Lyric Quote
    8400, // 5: Top 5 Tracks (Tap to preview)
    7400, // 6: Top Artists
    6200, // 7: Listening Rhythm Bento
    6600, // 8: Your Sound & Badges
    0,    // 9: 4 Swipeable Savable Cards
  ];

  int _index = 0;
  int _direction = 1;
  bool _paused = false;
  bool _muted = false;
  String _posterEdition = 'midnight'; // 'midnight' | 'vibrant' | 'light'
  int _cardIndex = 0;
  bool _exporting = false;
  String? _topLyricLine;
  String? _topArtistPhotoUrl;
  SongItem? _playingSong;
  Color? _coverAccent;

  late final WrappedSoundtrackPlayer _soundtrack;
  late final AnimationController _progressCtrl;
  late final AnimationController _ambientCtrl;
  late final AnimationController _slideAnimCtrl;
  late final PageController _cardPageCtrl;
  late final List<GlobalKey> _cardKeys;
  late final List<_GenreScore> _topGenres;

  int get _plays => widget.stats.monthPlays > 0 ? widget.stats.monthPlays : widget.stats.totalPlays;
  int get _minutes => widget.stats.monthMinutes > 0 ? widget.stats.monthMinutes : widget.stats.totalMinutes;
  List<StatEntry> get _topTracks =>
      widget.stats.monthTopTracks.isNotEmpty ? widget.stats.monthTopTracks : widget.stats.topTracks;
  List<StatEntry> get _topArtists =>
      widget.stats.monthTopArtists.isNotEmpty ? widget.stats.monthTopArtists : widget.stats.topArtists;

  @override
  void initState() {
    super.initState();
    _cardPageCtrl = PageController(viewportFraction: 0.92);
    _cardKeys = List<GlobalKey>.generate(4, (_) => GlobalKey());
    _topGenres = _computeTopGenres();

    _progressCtrl = AnimationController(vsync: this)
      ..addStatusListener((status) {
        if (status == AnimationStatus.completed && mounted && _index < _slideCount - 1) {
          _goTo(_index + 1);
        }
      });
    _ambientCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 20),
    )..repeat();
    _slideAnimCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2000),
    );

    _soundtrack = WrappedSoundtrackPlayer();
    unawaited(_soundtrack.suspendMainPlayer());
    final chapterSongs = <SongItem>[
      for (final s in const [0, 3, 5, 6])
        if (_soundtrackForSlide(s) != null) _soundtrackForSlide(s)!,
    ];
    _soundtrack.preloadChapters(chapterSongs);

    _loadTopLyricQuote();
    _loadTopArtistPhoto();
    _extractCoverAccent();

    // Initialize slide 0 directly without calling setState() inside initState()
    _playingSong = _soundtrackForSlide(0);
    _slideAnimCtrl.forward(from: 0.0);
    final ms0 = _slideDurationsMs[0];
    if (ms0 > 0) {
      _progressCtrl.duration = Duration(milliseconds: ms0);
      _progressCtrl.forward(from: 0.0);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _syncSoundtrackForSlide(0);
      }
    });
  }

  Future<void> _loadTopArtistPhoto() async {
    if (_topArtists.isEmpty) return;
    final name = _topArtists.first.title.trim();
    if (name.isEmpty) return;
    try {
      final hits = await ref.read(innerTubeProvider).search(name, filter: 'artists');
      if (!mounted) return;
      final want = name.toLowerCase();
      final exact = hits.where((h) => h.kind == 'artist' && h.title.trim().toLowerCase() == want && h.thumbnail.isNotEmpty).firstOrNull;
      final pick = exact ?? hits.where((h) => h.kind == 'artist' && h.thumbnail.isNotEmpty).firstOrNull;
      if (pick != null && pick.thumbnail.isNotEmpty) {
        setState(() => _topArtistPhotoUrl = pick.thumbnail);
      }
    } catch (_) {}
  }

  List<_GenreScore> _computeTopGenres() {
    const rules = <String, (List<String>, Color, String)>{
      'Hip-Hop & Trap': (
        [
          'drake', 'kendrick', 'travis', 'tecca', 'carti', 'future', 'metro',
          'kanye', 'ye', 'uzi', '21 savage', 'gunna', 'baby', 'yeat', 'ken carson',
          'destroy lonely', 'asap', 'a\$ap', 'tyler', 'cole', 'eminem', 'post malone',
          'central cee', 'dave', 'don toliver', 'quavo', 'offset', 'young thug',
          'playboi', 'juice wrld', 'xxxtentacion', 'pop smoke', 'polo g', 'rod wave',
          'lil ', 'nba ', 'yb', 'chief keef', 'kodak', 'denzel', 'j.i.d', 'jid',
          'freestyle', 'cypher', 'drill', 'trap', 'rap',
        ],
        Color(0xFFF59E0B),
        'Heavy 808s, sharp flows, and late-night bounce led your month.',
      ),
      'R&B & Soul': (
        [
          'weeknd', 'sza', 'frank ocean', 'brent faiyaz', 'bryson tiller', 'daniel caesar',
          'giveon', 'partynextdoor', 'pnd', 'summer walker', 'kehlani', 'h.e.r',
          'chris brown', 'usher', 'miguel', 'kali uchis', 'steve lacy', 'jhene',
          'lucky daye', 'tory lanez', 'the marías', 'sade', 'd\'angelo', 'erykah',
          'velvet', 'midnight', 'soul', 'r&b',
        ],
        Color(0xFFEC4899),
        'Velvet vocals and after-hours emotion defined your sessions.',
      ),
      'Pop': (
        [
          'taylor swift', 'ariana', 'billie eilish', 'olivia rodrigo', 'sabrina carpenter',
          'dua lipa', 'bruno mars', 'harry styles', 'justin bieber', 'shawn mendes',
          'charli xcx', 'chappell roan', 'tate mcrae', 'gracie abrams', 'lorde',
          'lana del rey', 'doja cat', 'the kid laroi', 'conan gray', 'troye sivan',
          'katy perry', 'rihanna', 'beyonce', 'beyoncé', 'lady gaga', 'adele',
          'ed sheeran', 'coldplay', 'maroon 5', 'charlie puth', 'pop',
        ],
        Color(0xFF38BDF8),
        'Hook-first anthems and melodies stayed in heavy rotation.',
      ),
      'Indie & Alt': (
        [
          'arctic monkeys', 'tame impala', 'clairo', 'beabadoobee', 'mac demarco',
          'cigarettes after sex', 'the neighbourhood', 'neighbourhood', 'tv girl',
          'men i trust', 'mitski', 'laufey', 'phoebe bridgers', 'boygenius',
          'rex orange', 'wallows', 'djo', 'faye webster', 'wave to earth',
          'dominic fike', 'omar apollo', 'pinkpantheress', 'blood orange',
          'the 1975', 'radiohead', 'gorillaz', 'cage the elephant', 'indie',
        ],
        Color(0xFFA78BFA),
        'Dreamy guitars and left-of-center gems led the way.',
      ),
      'K-Pop': (
        [
          'newjeans', 'njz', 'blackpink', 'bts', 'jungkook', 'jimin', 'v ', 'twice',
          'aespa', 'le sserafim', 'ive', 'stray kids', 'enhypen', 'seventeen',
          'illit', 'babymonster', 'red velvet', 'itzy', 'txt', 'nct', 'exo',
          'kiss of life', 'jennie', 'rosé', 'rose', 'lisa', 'jisoo', 'g-dragon',
          'bigbang', 'k-pop', 'kpop',
        ],
        Color(0xFFF472B6),
        'Razor-sharp production and infectious hooks took over.',
      ),
      'Electronic': (
        [
          'fred again', 'skrillex', 'daft punk', 'calvin harris', 'martin garrix',
          'flume', 'kaytranada', 'disclosure', 'odesza', 'porter robinson',
          'madeon', 'illenium', 'zedd', 'avicii', 'kygo', 'tiesto', 'anyma',
          'peggy gou', 'dom dolla', 'john summit', 'fisher', 'house', 'techno',
          'edm', 'remix', 'club', 'dnb', 'phonk',
        ],
        Color(0xFF2DD4BF),
        'Kinetic synths and four-on-the-floor pulse kept the energy high.',
      ),
      'Rock & Metal': (
        [
          'nirvana', 'linkin park', 'deftones', 'metallica', 'queen', 'fleetwood mac',
          'pink floyd', 'green day', 'blink-182', 'paramore', 'my chemical',
          'foo fighters', 'red hot chili', 'system of a down', 'slipknot',
          'bring me the horizon', 'bad omens', 'sleep token', 'pierce the veil',
          'oasis', 'the strokes', 'weezer', 'rock', 'metal', 'punk',
        ],
        Color(0xFFEF4444),
        'Loud guitars and raw drums powered your queue.',
      ),
      'OPM': (
        [
          'ben&ben', 'cup of joe', 'arthur nery', 'zack tabudlo', 'moira',
          'december avenue', 'iv of spades', 'unique', 'tj monterde', 'maki',
          'dionela', 'healy after dark', 'silent sanctuary', 'parokya', 'eraserheads',
          'sb19', 'bini', 'al james', 'shanti dope', 'flow g', 'hev abi',
          'earl agustin', 'rob deniel', 'sunkissed lola', 'dilaw',
        ],
        Color(0xFF34D399),
        'Heartfelt Pinoy lyricism and warm melodies hit closest to home.',
      ),
      'J-Pop & Anime': (
        [
          'yoasobi', 'ado', 'kenshi yonezu', 'fujii kaze', 'vaundy', 'imase',
          'official hige', 'king gnu', 'radwimps', 'eve', 'aimer',
          'milet', 'creepy nuts', 'tatsuya kitani', 'natori', 'yorushika',
          'j-pop', 'anime', 'ost',
        ],
        Color(0xFFFB7185),
        'Cinematic hooks and electric Japanese arrangements stood out.',
      ),
    };

    final scores = <String, int>{};
    void scoreText(String text, int weight) {
      final lower = text.toLowerCase();
      for (final entry in rules.entries) {
        for (final kw in entry.value.$1) {
          if (lower.contains(kw)) {
            scores[entry.key] = (scores[entry.key] ?? 0) + weight;
            break;
          }
        }
      }
    }

    for (final a in _topArtists) {
      scoreText(a.title, math.max(2, a.plays * 2));
    }
    for (final t in _topTracks) {
      scoreText('${t.title} ${t.subtitle}', math.max(1, t.plays));
    }

    if (scores.isEmpty) {
      scores['Indie & Alt'] = 46;
      scores['R&B & Soul'] = 28;
      scores['Pop'] = 16;
      scores['Electronic'] = 10;
    } else if (scores.length == 1) {
      final only = scores.keys.first;
      scores[only] = (scores[only]! * 7).clamp(62, 74);
      scores[only == 'Hip-Hop & Trap' ? 'R&B & Soul' : 'Indie & Alt'] = 20;
      scores[only == 'Pop' ? 'Electronic' : 'Pop'] = 12;
    }

    final sorted = scores.entries.toList()..sort((a, b) => b.value.compareTo(a.value));
    final top4 = sorted.take(4).toList();
    final total = top4.fold<int>(0, (s, e) => s + e.value).clamp(1, 1000000);

    var rem = 100;
    final result = <_GenreScore>[];
    for (var i = 0; i < top4.length; i++) {
      final e = top4[i];
      final pct = (i == top4.length - 1)
          ? rem.clamp(1, 100)
          : ((e.value / total) * 100).round().clamp(5, rem - (top4.length - 1 - i));
      rem -= pct;
      final meta = rules[e.key];
      result.add(_GenreScore(
        e.key,
        pct,
        meta?.$2 ?? const Color(0xFFA78BFA),
        meta?.$3 ?? 'A blend of sounds that defined your month.',
      ));
    }
    return result;
  }

  Future<void> _extractCoverAccent() async {
    if (_topTracks.isEmpty) return;
    final url = _topTracks.first.thumbnail;
    if (url.isEmpty) return;
    try {
      final scheme = await ColorScheme.fromImageProvider(
        provider: ResizeImage(NetworkImage(url), width: 96),
        brightness: Brightness.dark,
      );
      if (!mounted) return;
      final hsl = HSLColor.fromColor(scheme.primary);
      final vibrant = hsl
          .withSaturation(hsl.saturation.clamp(0.52, 0.88))
          .withLightness(hsl.lightness.clamp(0.58, 0.72))
          .toColor();
      setState(() => _coverAccent = vibrant);
    } catch (_) {}
  }

  Future<void> _loadTopLyricQuote() async {
    if (_topTracks.isEmpty) return;
    final top = _topTracks.first;
    final song = SongItem(
      id: top.id,
      title: top.title,
      artist: top.subtitle,
      thumbnail: top.thumbnail,
    );
    try {
      final res = await LyricsService().fetch(song);
      if (!mounted || res == null || res.lines.isEmpty) return;
      final candidates = res.lines
          .map((l) => l.text.trim())
          .where((t) => t.length >= 14 && t.length <= 68 && !t.startsWith('[') && !t.startsWith('('))
          .toList();
      if (candidates.isNotEmpty) {
        setState(() => _topLyricLine = candidates[candidates.length ~/ 3]);
      }
    } catch (_) {}
  }

  SongItem? _soundtrackForSlide(int slide) {
    if (_topTracks.isEmpty) return null;
    StatEntry pick;
    if (slide <= 2) {
      pick = _topTracks.length >= 3 ? _topTracks[2] : _topTracks.last;
    } else if (slide <= 4) {
      pick = _topTracks[0];
    } else if (slide == 5) {
      pick = _topTracks.length >= 2 ? _topTracks[1] : _topTracks[0];
    } else {
      pick = _topTracks.length >= 4 ? _topTracks[3] : _topTracks[0];
    }
    return SongItem(
      id: pick.id,
      title: pick.title,
      artist: pick.subtitle,
      thumbnail: pick.thumbnail,
    );
  }

  Future<void> _syncSoundtrackForSlide(int slide) async {
    final song = _soundtrackForSlide(slide);
    if (song == null) return;
    if (mounted && _playingSong?.id != song.id) {
      setState(() => _playingSong = song);
    }
    if (_muted) {
      unawaited(_soundtrack.switchTo(song));
      return;
    }
    final hookOffset = switch (slide) {
      0 || 1 || 2 => const Duration(seconds: 22),
      3 || 4 => const Duration(seconds: 30),
      5 => const Duration(seconds: 26),
      _ => const Duration(seconds: 24),
    };
    await _soundtrack.switchTo(song, hookOffset: hookOffset);
  }

  void _startSlide(int idx) {
    final nextIdx = idx.clamp(0, _slideCount - 1);
    final changed = nextIdx != _index;
    setState(() {
      _direction = nextIdx >= _index ? 1 : -1;
      _index = nextIdx;
      _paused = false;
    });
    unawaited(_soundtrack.setDucked(false));
    if (nextIdx == 4 || nextIdx == 6) {
      HapticFeedback.mediumImpact();
    } else if (changed || nextIdx > 0) {
      HapticFeedback.selectionClick();
    }
    _syncSoundtrackForSlide(nextIdx);

    _slideAnimCtrl.forward(from: 0.0);

    _progressCtrl.stop();
    final ms = _slideDurationsMs[_index];
    if (ms <= 0) {
      _progressCtrl.value = 1.0;
    } else {
      _progressCtrl.duration = Duration(milliseconds: ms);
      _progressCtrl.forward(from: 0.0);
    }
  }

  void _goTo(int next) {
    if (next < 0) {
      _startSlide(0);
    } else if (next >= _slideCount) {
      Navigator.of(context).pop();
    } else {
      _startSlide(next);
    }
  }

  void _setPaused(bool p) {
    if (_paused == p) return;
    setState(() => _paused = p);
    unawaited(_soundtrack.setDucked(p));
    if (p) {
      _progressCtrl.stop();
      if (_slideAnimCtrl.isAnimating) _slideAnimCtrl.stop();
    } else {
      if (_slideDurationsMs[_index] > 0 && _progressCtrl.value < 1.0) {
        _progressCtrl.forward();
      }
      if (_slideAnimCtrl.value < 1.0) {
        _slideAnimCtrl.forward();
      }
    }
  }

  void _toggleMute() {
    HapticFeedback.selectionClick();
    setState(() => _muted = !_muted);
    unawaited(_soundtrack.setMuted(_muted));
  }

  String _personaTitle() {
    final topTrackPlays = _topTracks.isNotEmpty ? _topTracks.first.plays : 0;
    final avgMins = _plays > 0 ? (_minutes / _plays) : 0.0;
    if (widget.stats.peakHour >= 22 || widget.stats.peakHour < 4) return 'Night Owl';
    if (_plays >= 10 && topTrackPlays / _plays >= 0.16) return 'Repeat Loyalist';
    if (widget.stats.uniqueArtists >= 18) return 'Sound Explorer';
    if (avgMins >= 3.6) return 'Deep Listener';
    return 'Steady Curator';
  }

  String _personaNote() {
    switch (_personaTitle()) {
      case 'Night Owl':
        return 'Your best sessions happen after dark — ${widget.stats.peakWindowLabel}.';
      case 'Repeat Loyalist':
        return 'When a song clicks, you keep it on repeat until every word sticks.';
      case 'Sound Explorer':
        return '${widget.stats.uniqueArtists} different artists rotated through your month.';
      case 'Deep Listener':
        return 'Unhurried full-track sessions averaging ${(_plays > 0 ? _minutes / _plays : 0).toStringAsFixed(1)} min per play.';
      default:
        return 'Intentional listening across $_plays plays and ${widget.likedCount} liked tracks.';
    }
  }

  String _formatHour(int h) {
    final hr = h % 24;
    if (hr == 0) return '12 AM';
    if (hr == 12) return '12 PM';
    return hr > 12 ? '${hr - 12} PM' : '$hr AM';
  }

  String _resolveUserHandle(AccountState acc) {
    if (acc.discordUsername != null && acc.discordUsername!.trim().isNotEmpty) {
      return '@${acc.discordUsername!.trim()}';
    }
    if (acc.discordDisplayName != null && acc.discordDisplayName!.trim().isNotEmpty) {
      return acc.discordDisplayName!.trim();
    }
    if (acc.googleName != null && acc.googleName!.trim().isNotEmpty) {
      return acc.googleName!.trim();
    }
    return acc.activeCadenzaId;
  }

  String _resolveUserName(AccountState acc) {
    if (acc.discordDisplayName != null && acc.discordDisplayName!.trim().isNotEmpty) {
      return acc.discordDisplayName!.trim();
    }
    if (acc.discordUsername != null && acc.discordUsername!.trim().isNotEmpty) {
      return acc.discordUsername!.trim();
    }
    if (acc.googleName != null && acc.googleName!.trim().isNotEmpty) {
      return acc.googleName!.trim();
    }
    return 'You';
  }

  String? _resolveAvatarUrl(AccountState acc) {
    if (acc.discordAvatarUrl != null && acc.discordAvatarUrl!.isNotEmpty) {
      return acc.discordAvatarUrl;
    }
    if (acc.googleAvatarUrl != null && acc.googleAvatarUrl!.isNotEmpty) {
      return acc.googleAvatarUrl;
    }
    return null;
  }

  Future<void> _saveWrappedPlaylist() async {
    if (_topTracks.isEmpty) return;
    HapticFeedback.mediumImpact();
    final now = DateTime.now();
    final name = '${currentWrappedMonthName(now)} ${now.year} Wrapped';
    final songs = _topTracks
        .take(15)
        .map((e) => SongItem(id: e.id, title: e.title, artist: e.subtitle, thumbnail: e.thumbnail))
        .toList();
    await ref.read(libraryProvider.notifier).saveQueueAsPlaylist(name, songs);
    if (mounted) {
      ref.read(toastProvider.notifier).show('Saved "$name" (${songs.length} tracks)');
    }
  }

  static const _cardNames = ['Summary', 'Top 5', '#1 Track', 'Passport'];

  Future<String?> _captureCardPng(int cardIdx) async {
    final boundary = _cardKeys[cardIdx].currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final img = await boundary.toImage(pixelRatio: 3.0);
    final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (bytes == null) return null;
    final dir = await getTemporaryDirectory();
    final tag = _cardNames[cardIdx].toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final path = '${dir.path}/cadenza_${tag}_${DateTime.now().millisecondsSinceEpoch}.png';
    await File(path).writeAsBytes(bytes.buffer.asUint8List(), flush: true);
    return path;
  }

  Future<void> _exportCurrentCard({required bool saveOnly}) async {
    if (_exporting) return;
    HapticFeedback.mediumImpact();
    setState(() => _exporting = true);
    try {
      final path = await _captureCardPng(_cardIndex);
      if (path == null) return;
      final cardName = _cardNames[_cardIndex];
      if (saveOnly) {
        final ok = await LyricShareService.saveToGallery(
          path: path,
          mime: 'image/png',
          filename: 'Cadenza_${currentWrappedMonthName()}_$cardName.png',
        );
        if (mounted) {
          ref.read(toastProvider.notifier).show(
                ok ? 'Saved $cardName card to Pictures/Cadenza' : 'Could not save card.',
              );
        }
      } else {
        await LyricShareService.shareFile(path: path, mime: 'image/png', target: 'system');
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Future<void> _saveAllCards() async {
    if (_exporting) return;
    HapticFeedback.mediumImpact();
    setState(() => _exporting = true);
    var saved = 0;
    final origPage = _cardIndex;
    try {
      for (var i = 0; i < 4; i++) {
        if (!mounted) break;
        if (_cardPageCtrl.hasClients) {
          await _cardPageCtrl.animateToPage(
            i,
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
          await Future<void>.delayed(const Duration(milliseconds: 90));
        }
        final path = await _captureCardPng(i);
        if (path != null) {
          final ok = await LyricShareService.saveToGallery(
            path: path,
            mime: 'image/png',
            filename: 'Cadenza_${currentWrappedMonthName()}_${_cardNames[i]}.png',
          );
          if (ok) saved++;
        }
      }
      if (mounted && _cardPageCtrl.hasClients) {
        unawaited(_cardPageCtrl.animateToPage(
          origPage,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOutCubic,
        ));
      }
      if (mounted) {
        ref.read(toastProvider.notifier).show(
              saved > 0 ? 'Saved $saved / 4 cards to Pictures/Cadenza' : 'Could not save cards.',
            );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  void dispose() {
    unawaited(_soundtrack.dispose());
    _cardPageCtrl.dispose();
    _progressCtrl.dispose();
    _ambientCtrl.dispose();
    _slideAnimCtrl.dispose();
    super.dispose();
  }

  TextStyle _kicker(Color color, {double size = 10.5}) => TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontSize: size,
        fontWeight: FontWeight.w800,
        letterSpacing: 1.4,
        color: color,
      );

  TextStyle _display(Color color, {double size = 40, FontWeight weight = FontWeight.w800}) => TextStyle(
        fontFamily: 'Outfit',
        fontSize: size,
        fontWeight: weight,
        height: 1.0,
        letterSpacing: -0.9,
        color: color,
      );

  TextStyle _tabular(Color color, {double size = 12, FontWeight weight = FontWeight.w700}) => TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontSize: size,
        fontWeight: weight,
        fontFeatures: const [ui.FontFeature.tabularFigures()],
        color: color,
      );

  (Color, Color) _paletteForSlide(int idx, Color primary) {
    final genreColor = _topGenres.first.color;
    return switch (idx) {
      0 => (primary, const Color(0xFF6366F1)),
      1 => (primary, const Color(0xFF38BDF8)),
      2 => (genreColor, primary),
      3 => (primary, const Color(0xFFEC4899)),
      4 => (primary, genreColor),
      5 => (const Color(0xFFF43F5E), primary),
      6 => (const Color(0xFFEC4899), const Color(0xFF8B5CF6)),
      7 => (const Color(0xFF38BDF8), primary),
      8 => (const Color(0xFFA78BFA), primary),
      _ => (primary, genreColor),
    };
  }

  String? _backdropCoverForSlide(int idx) {
    final topTrack = _topTracks.isNotEmpty ? _topTracks.first.thumbnail : null;
    final topArtist = _topArtistPhotoUrl ??
        (_topArtists.isNotEmpty && _topArtists.first.thumbnail.isNotEmpty
            ? _topArtists.first.thumbnail
            : topTrack);
    return idx == 6 ? topArtist : topTrack;
  }

  Color _lightAccent(Color accent) {
    final hsl = HSLColor.fromColor(accent);
    return hsl.withSaturation(hsl.saturation.clamp(0.58, 0.88)).withLightness(0.38).toColor();
  }

  @override
  Widget build(BuildContext context) {
    final userAccent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final acc = ref.watch(accountProvider);
    final userHandle = _resolveUserHandle(acc);
    final userName = _resolveUserName(acc);
    final avatarUrl = _resolveAvatarUrl(acc);
    final baseAccent = _coverAccent ?? userAccent;
    final (accent, secAccent) = _paletteForSlide(_index, baseAccent);
    final pad = MediaQuery.of(context).padding;
    final screenW = MediaQuery.of(context).size.width;
    final targetDt = (widget.wrappedYear != null && widget.wrappedMonth != null)
        ? DateTime(widget.wrappedYear!, widget.wrappedMonth!, 1)
        : DateTime.now();
    final monthName = currentWrappedMonthName(targetDt);
    final targetYear = targetDt.year;

    final showSoundtrackPill =
        _index < _slideCount - 1 && _index != 3 && !_muted && _playingSong != null;

    return Scaffold(
      backgroundColor: const Color(0xFF08090D),
      body: DefaultTextStyle.merge(
        style: const TextStyle(fontFamily: 'PlusJakartaSans', color: Colors.white),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onLongPressStart: (_) => _setPaused(true),
          onLongPressEnd: (_) => _setPaused(false),
          onVerticalDragEnd: (d) {
            if ((d.primaryVelocity ?? 0) > 480) Navigator.of(context).pop();
          },
          onTapUp: (d) {
            if (_index == _slideCount - 1) return;
            if (d.localPosition.dx < screenW * 0.34) {
              _goTo(_index - 1);
            } else {
              _goTo(_index + 1);
            }
          },
          child: Stack(
            fit: StackFit.expand,
            children: [
              // Continuous living color-field canvas (zero cuts, zero flashes!)
              CadenzaStudioBackdrop(
                coverUrl: _backdropCoverForSlide(_index),
                ambient: _ambientCtrl,
                accent: accent,
                secondaryAccent: secAccent,
              ),

              const WrappedFilmGrain(),

              // Motion-graphics depth-zoom + vertical flow transition (never looks like a slideshow!)
              SafeArea(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    22,
                    58,
                    22,
                    _index < _slideCount - 1 ? 56 : 14,
                  ),
                  child: AnimatedSwitcher(
                    duration: const Duration(milliseconds: 440),
                    switchInCurve: Curves.easeOutCubic,
                    switchOutCurve: Curves.easeInCubic,
                    layoutBuilder: (currentChild, previousChildren) => Stack(
                      fit: StackFit.expand,
                      children: [
                        ...previousChildren,
                        ?currentChild,
                      ],
                    ),
                    transitionBuilder: (child, anim) {
                      final isIncoming = child.key == ValueKey(_index);
                      final curved = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
                      final scale = isIncoming
                          ? Tween<double>(begin: 1.045, end: 1.0).animate(curved)
                          : Tween<double>(begin: 0.94, end: 1.0).animate(curved);
                      final slide = isIncoming
                          ? Tween<Offset>(begin: Offset(0, 0.045 * _direction), end: Offset.zero).animate(curved)
                          : Tween<Offset>(begin: Offset(0, -0.045 * _direction), end: Offset.zero).animate(curved);
                      return FadeTransition(
                        opacity: curved,
                        child: SlideTransition(
                          position: slide,
                          child: ScaleTransition(scale: scale, child: child),
                        ),
                      );
                    },
                    child: KeyedSubtree(
                      key: ValueKey(_index),
                      child: switch (_index) {
                        0 => _slideOpening(monthName, targetYear, accent, userName, acc.customAvatarPath, avatarUrl),
                        1 => _slideListeningClock(monthName, accent),
                        2 => _slideTopGenre(accent),
                        3 => _slideMysteryBuildUp(accent),
                        4 => _slideTopTrack(accent),
                        5 => _slideTopFive(accent),
                        6 => _slideTopArtists(accent),
                        7 => _slideListeningRhythm(accent),
                        8 => _slideYourSound(accent, userHandle),
                        _ => _slideCollectorGallery(
                            monthName,
                            targetYear,
                            baseAccent,
                            userHandle,
                            acc.customAvatarPath,
                            avatarUrl,
                          ),
                      },
                    ),
                  ),
                ),
              ),

              // Floating Live Soundtrack Pill (hidden on Build-Up & Final Gallery)
              Positioned(
                left: 22,
                right: 22,
                bottom: pad.bottom + 12,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    duration: const Duration(milliseconds: 280),
                    opacity: showSoundtrackPill ? 1.0 : 0.0,
                    child: showSoundtrackPill
                        ? Center(
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(999),
                              child: BackdropFilter(
                                filter: ui.ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                                child: Container(
                                  constraints: BoxConstraints(maxWidth: screenW - 44),
                                  padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 6),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.42),
                                    borderRadius: BorderRadius.circular(999),
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.graphic_eq_rounded, size: 13, color: accent),
                                      const SizedBox(width: 7),
                                      Flexible(
                                        child: FitText(
                                          '${_playingSong!.title} · ${_playingSong!.artist}',
                                          style: TextStyle(
                                            fontFamily: 'PlusJakartaSans',
                                            fontSize: 11.5,
                                            fontWeight: FontWeight.w600,
                                            color: Colors.white.withValues(alpha: 0.88),
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
              ),

              // Top Progress Bars (tap any segment to jump directly to that chapter) + Header
              Positioned(
                top: pad.top + 2,
                left: 18,
                right: 18,
                child: Column(
                  children: [
                    Row(
                      children: List.generate(_slideCount, (i) {
                        final isCurrent = i == _index;
                        return Expanded(
                          child: GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () => _startSlide(i),
                            child: Padding(
                              padding: EdgeInsets.fromLTRB(
                                0,
                                8,
                                i + 1 < _slideCount ? 4 : 0,
                                8,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(2),
                                child: SizedBox(
                                  height: isCurrent ? 3.0 : 2.4,
                                  child: AnimatedBuilder(
                                    animation: _progressCtrl,
                                    builder: (_, _) {
                                      final v = i < _index
                                          ? 1.0
                                          : (isCurrent ? _progressCtrl.value : 0.0);
                                      return LinearProgressIndicator(
                                        value: v,
                                        backgroundColor: Colors.white.withValues(alpha: 0.20),
                                        valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ),
                        );
                      }),
                    ),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        CadenzaMark(size: 18, arcColor: accent, barsColor: Colors.white),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FitText(
                            '${monthName.toUpperCase()} WRAPPED',
                            style: _kicker(Colors.white.withValues(alpha: 0.72), size: 10),
                          ),
                        ),
                        if (_paused)
                          Padding(
                            padding: const EdgeInsets.only(right: 8),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text('PAUSED', style: _kicker(Colors.white, size: 8.5)),
                            ),
                          ),
                        SpringTap(
                          pressedScale: 0.88,
                          onTap: _toggleMute,
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.11),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              _muted ? Icons.volume_off_rounded : Icons.volume_up_rounded,
                              size: 16,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        SpringTap(
                          pressedScale: 0.88,
                          onTap: () => Navigator.of(context).pop(),
                          child: Container(
                            width: 32,
                            height: 32,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.11),
                              shape: BoxShape.circle,
                            ),
                            child: const Icon(Icons.close_rounded, size: 17, color: Colors.white),
                          ),
                        ),
                      ],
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

  // ---------------------------------------------------------------------------
  // SLIDE 0 — PERSONAL OPENING
  // ---------------------------------------------------------------------------
  Widget _slideOpening(
    String month,
    int year,
    Color accent,
    String userName,
    String? localAvatar,
    String? netAvatar,
  ) {
    final topCover = _topTracks.isNotEmpty ? _topTracks.first.thumbnail : '';
    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxHeight < 580;
        final sleeveSize = compact ? 148.0 : 182.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.0,
              end: 0.28,
              child: Row(
                children: [
                  WrappedAvatar(
                    localPath: localAvatar,
                    networkUrl: netAvatar,
                    fallbackLetter: userName,
                    size: 26,
                    accent: accent,
                    fg: Colors.white,
                  ),
                  const SizedBox(width: 9),
                  Expanded(
                    child: FitText(
                      'MADE FOR ${userName.toUpperCase()}',
                      style: _kicker(Colors.white70, size: 10),
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            Center(
              child: VinylSleeveReveal(
                coverUrl: topCover,
                sleeveSize: sleeveSize,
                ambient: _ambientCtrl,
                slideAnim: _slideAnimCtrl,
                accent: accent,
              ),
            ),
            const Spacer(),
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.14,
              end: 0.44,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('MONTHLY WRAPPED', style: _kicker(accent)),
                  const SizedBox(height: 6),
                  FitText('$month $year', style: _display(Colors.white, size: 52, weight: FontWeight.w900)),
                  const SizedBox(height: 8),
                  Text(
                    'Every late-night queue, every favorite genre, and every track you couldn’t stop playing.',
                    style: TextStyle(fontSize: 14, height: 1.4, color: Colors.white.withValues(alpha: 0.72)),
                  ),
                ],
              ),
            ),
            SizedBox(height: compact ? 14 : 22),
            AudioPulseRibbon(ambient: _ambientCtrl, color: accent, height: 22),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // SLIDE 1 — LISTENING TIME & 24-HOUR PEAK CLOCK (Zero Overflow!)
  // ---------------------------------------------------------------------------
  Widget _slideListeningClock(String month, Color accent) {
    final hours = _minutes ~/ 60;
    final rem = _minutes % 60;

    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxHeight < 580;
        final dialSize = compact ? 186.0 : 230.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.0,
              end: 0.28,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('LISTENING TIME', style: _kicker(accent)),
                  const SizedBox(height: 6),
                  FitText('Your peak hours.', style: _display(Colors.white, size: compact ? 32 : 40)),
                ],
              ),
            ),
            const Spacer(),
            Center(
              child: ListeningClockDial(
                peakHour: widget.stats.peakHour,
                size: dialSize,
                slideAnim: _slideAnimCtrl,
                ambient: _ambientCtrl,
                accent: accent,
                centerLabel: _formatHour(widget.stats.peakHour),
                centerSub: 'PEAK HOUR',
              ),
            ),
            const Spacer(),
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.18,
              end: 0.50,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('TIME IN ${month.toUpperCase()}', style: _kicker(Colors.white54, size: 9)),
                          const SizedBox(height: 4),
                          KineticRollingCounter(
                            value: _minutes,
                            suffix: ' min',
                            animation: _slideAnimCtrl,
                            startInterval: 0.08,
                            endInterval: 0.56,
                            style: _display(Colors.white, size: 34, weight: FontWeight.w900),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      flex: 5,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.end,
                        children: [
                          FitText(
                            widget.stats.peakWindowLabel,
                            alignment: Alignment.centerRight,
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: accent),
                          ),
                          const SizedBox(height: 4),
                          FitText(
                            '${hours}h ${rem}m · $_plays plays',
                            alignment: Alignment.centerRight,
                            style: _tabular(Colors.white70, size: 12, weight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // SLIDE 2 — TOP GENRE SPECTRUM
  // ---------------------------------------------------------------------------
  Widget _slideTopGenre(Color accent) {
    final topGenre = _topGenres.first;
    final spectrumData = _topGenres.map((g) => (g.name, g.percent, g.color)).toList();

    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxHeight < 580;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.0,
              end: 0.30,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('YOUR #1 GENRE', style: _kicker(topGenre.color)),
                  const SizedBox(height: 8),
                  FitText(
                    topGenre.name,
                    style: _display(Colors.white, size: compact ? 44 : 54, weight: FontWeight.w900),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    topGenre.tagline,
                    style: TextStyle(fontSize: 14.5, height: 1.4, color: Colors.white.withValues(alpha: 0.76)),
                  ),
                ],
              ),
            ),
            const Spacer(),
            GenreSpectrumBar(genres: spectrumData, slideAnim: _slideAnimCtrl, height: 14),
            const SizedBox(height: 18),
            for (var i = 0; i < _topGenres.length; i++)
              MaskedRise(
                anim: _slideAnimCtrl,
                start: 0.14 + i * 0.07,
                end: 0.42 + i * 0.07,
                distance: 16,
                child: Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: i == 0 ? 0.10 : 0.05),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: i == 0 ? _topGenres[i].color.withValues(alpha: 0.45) : Colors.white.withValues(alpha: 0.08),
                      ),
                    ),
                    child: Row(
                      children: [
                        Container(
                          width: 10,
                          height: 10,
                          decoration: BoxDecoration(color: _topGenres[i].color, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: FitText(
                            _topGenres[i].name,
                            style: TextStyle(
                              fontSize: 15,
                              fontWeight: i == 0 ? FontWeight.w800 : FontWeight.w600,
                              color: Colors.white,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${_topGenres[i].percent}%',
                          style: _tabular(
                            i == 0 ? _topGenres[i].color : Colors.white70,
                            size: 14,
                            weight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // SLIDE 3 — MYSTERY BUILD-UP (Spoiler-Free)
  // ---------------------------------------------------------------------------
  Widget _slideMysteryBuildUp(Color accent) {
    final topCover = _topTracks.isNotEmpty ? _topTracks.first.thumbnail : '';
    final topPlays = _topTracks.isNotEmpty ? _topTracks.first.plays : 0;

    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxHeight < 580;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.0,
              end: 0.25,
              child: Text('YOUR #1 TRACK', style: _kicker(accent)),
            ),
            const Spacer(),
            Center(
              child: Builder(
                builder: (_) {
                  final teaserSize = compact ? 196.0 : 238.0;
                  final ringSize = teaserSize * 1.48;
                  return SizedBox(
                    width: teaserSize,
                    height: teaserSize,
                    child: Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        Positioned(
                          left: (teaserSize - ringSize) / 2,
                          top: (teaserSize - ringSize) / 2,
                          child: SonicPulseRings(
                            size: ringSize,
                            ambient: _ambientCtrl,
                            color: accent,
                            ringCount: 3,
                            intensity: 1.05,
                          ),
                        ),
                        MysteryCoverTeaser(
                          coverUrl: topCover,
                          size: teaserSize,
                          ambient: _ambientCtrl,
                          slideAnim: _slideAnimCtrl,
                          accent: accent,
                        ),
                      ],
                    ),
                  );
                },
              ),
            ),
            const Spacer(),
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.16,
              end: 0.46,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('$_plays PLAYS · ${math.max(1, widget.stats.uniqueArtists)} ARTISTS', style: _kicker(Colors.white54, size: 9.5)),
                  const SizedBox(height: 8),
                  Text(
                    topPlays > 1
                        ? 'One song hit $topPlays plays — nothing else came close.'
                        : 'One song ran away with your month.',
                    style: _display(Colors.white, size: compact ? 30 : 36, weight: FontWeight.w800),
                  ),
                ],
              ),
            ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // SLIDE 4 — YOUR #1 TRACK + LYRIC QUOTE
  // ---------------------------------------------------------------------------
  Widget _slideTopTrack(Color accent) {
    if (_topTracks.isEmpty) {
      return Center(
        child: Text(
          'Play a few songs to unlock your #1 track.',
          style: TextStyle(fontSize: 15, color: Colors.white.withValues(alpha: 0.72)),
        ),
      );
    }

    final top = _topTracks.first;
    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxHeight < 600;
        final sleeveSize = compact ? 152.0 : 186.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Spacer(),
            Center(
              child: Stack(
                alignment: Alignment.center,
                clipBehavior: Clip.none,
                children: [
                  Positioned.fill(
                    child: OverflowBox(
                      maxWidth: sleeveSize * 1.95,
                      maxHeight: sleeveSize * 1.95,
                      child: Center(
                        child: SonicPulseRings(
                          size: sleeveSize * 1.80,
                          ambient: _ambientCtrl,
                          color: accent,
                          ringCount: 3,
                          intensity: 0.92,
                        ),
                      ),
                    ),
                  ),
                  VinylSleeveReveal(
                    coverUrl: top.thumbnail,
                    sleeveSize: sleeveSize,
                    ambient: _ambientCtrl,
                    slideAnim: _slideAnimCtrl,
                    accent: accent,
                    peekFraction: 0.46,
                  ),
                ],
              ),
            ),
            SizedBox(height: compact ? 20 : 28),
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.14,
              end: 0.44,
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('YOUR #1 TRACK', style: _kicker(accent)),
                        const SizedBox(height: 6),
                        FitText(
                          top.title,
                          style: _display(Colors.white, size: compact ? 30 : 36, weight: FontWeight.w900),
                        ),
                        const SizedBox(height: 4),
                        FitText(
                          top.subtitle,
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600, color: Colors.white.withValues(alpha: 0.72)),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: accent.withValues(alpha: 0.50)),
                      color: accent.withValues(alpha: 0.16),
                    ),
                    child: Column(
                      children: [
                        Text(
                          '${top.plays}',
                          style: _display(accent, size: 28, weight: FontWeight.w900),
                        ),
                        Text(top.plays == 1 ? 'PLAY' : 'PLAYS', style: _kicker(Colors.white70, size: 8.5)),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            if (_topLyricLine != null) ...[
              SizedBox(height: compact ? 14 : 18),
              MaskedRise(
                anim: _slideAnimCtrl,
                start: 0.28,
                end: 0.56,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    color: Colors.white.withValues(alpha: 0.08),
                    border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                  ),
                  child: Text(
                    '“$_topLyricLine”',
                    style: TextStyle(
                      fontFamily: 'Outfit',
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                      height: 1.3,
                      color: Colors.white.withValues(alpha: 0.92),
                    ),
                  ),
                ),
              ),
            ],
            const Spacer(),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // SLIDE 5 — TOP 5 TRACKS (Vibrant Glass Cards, Zero Ellipsis)
  // ---------------------------------------------------------------------------
  Widget _slideTopFive(Color accent) {
    final list = _topTracks.take(5).toList();

    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxHeight < 560;
        final coverSize = compact ? 38.0 : 44.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.0,
              end: 0.26,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('TOP 5 TRACKS', style: _kicker(accent)),
                  const SizedBox(height: 6),
                  FitText('On heavy rotation.', style: _display(Colors.white, size: compact ? 32 : 38, weight: FontWeight.w900)),
                ],
              ),
            ),
            SizedBox(height: compact ? 12 : 16),
            if (list.isEmpty)
              Text(
                'Listen to more tracks to build your Top 5.',
                style: TextStyle(fontSize: 14, color: Colors.white.withValues(alpha: 0.65)),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  physics: const BouncingScrollPhysics(),
                  itemCount: list.length,
                  separatorBuilder: (_, _) => SizedBox(height: compact ? 7 : 9),
                  itemBuilder: (_, i) {
                    final t = list[i];
                    final isPlaying = _playingSong?.id == t.id && !_muted;
                    return MaskedRise(
                      anim: _slideAnimCtrl,
                      start: 0.08 + i * 0.07,
                      end: 0.34 + i * 0.07,
                      distance: 18,
                      child: SpringTap(
                        pressedScale: 0.98,
                        onTap: () {
                          final tapped = SongItem(
                            id: t.id,
                            title: t.title,
                            artist: t.subtitle,
                            thumbnail: t.thumbnail,
                          );
                          setState(() => _playingSong = tapped);
                          unawaited(_soundtrack.switchTo(tapped, hookOffset: const Duration(seconds: 26)));
                        },
                        child: Container(
                          padding: EdgeInsets.symmetric(horizontal: 12, vertical: compact ? 7 : 9),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: i == 0 || isPlaying ? 0.13 : 0.065),
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                              color: isPlaying || i == 0
                                  ? accent.withValues(alpha: 0.55)
                                  : Colors.white.withValues(alpha: 0.09),
                            ),
                          ),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 28,
                                child: Text(
                                  '0${i + 1}',
                                  style: _tabular(
                                    i == 0 || isPlaying ? accent : Colors.white60,
                                    size: 13.5,
                                    weight: FontWeight.w800,
                                  ),
                                ),
                              ),
                              WrappedCoverTile(url: t.thumbnail, size: coverSize, radius: 10, accent: accent),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    FitText(
                                      t.title,
                                      style: TextStyle(
                                        fontSize: compact ? 14 : 15,
                                        fontWeight: FontWeight.w800,
                                        color: isPlaying ? accent : Colors.white,
                                      ),
                                    ),
                                    const SizedBox(height: 1),
                                    FitText(
                                      t.subtitle,
                                      style: TextStyle(fontSize: 12, color: Colors.white.withValues(alpha: 0.65)),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 8),
                              if (isPlaying)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: Icon(Icons.graphic_eq_rounded, size: 14, color: accent),
                                ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                                decoration: BoxDecoration(
                                  color: i == 0 ? accent.withValues(alpha: 0.20) : Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${t.plays}×',
                                  style: _tabular(i == 0 ? accent : Colors.white70, size: 12, weight: FontWeight.w800),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ),
            const SizedBox(height: 10),
            Text(
              'Tap any track to preview',
              style: TextStyle(fontSize: 11.5, color: Colors.white.withValues(alpha: 0.55)),
            ),
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // SLIDE 6 — TOP ARTISTS
  // ---------------------------------------------------------------------------
  Widget _slideTopArtists(Color accent) {
    final list = _topArtists.take(5).toList();
    final top = list.isNotEmpty ? list.first : null;
    final maxPlays = top != null ? top.plays.clamp(1, 999999) : 1;
    final sharePct = (top != null && _plays > 0) ? ((top.plays / _plays) * 100).round().clamp(1, 100) : 0;

    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxHeight < 580;
        final portraitH = compact ? 156.0 : 196.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.0,
              end: 0.26,
              child: Text('TOP ARTISTS', style: _kicker(accent)),
            ),
            const SizedBox(height: 12),
            if (top == null)
              Expanded(
                child: Center(
                  child: Text(
                    'Play a few songs to reveal your top artists.',
                    style: TextStyle(fontSize: 15, color: Colors.white.withValues(alpha: 0.70)),
                  ),
                ),
              )
            else ...[
              MaskedRise(
                anim: _slideAnimCtrl,
                start: 0.08,
                end: 0.38,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Container(
                      width: portraitH * 0.78,
                      height: portraitH,
                      decoration: BoxDecoration(
                        borderRadius: const BorderRadius.vertical(
                          top: Radius.circular(999),
                          bottom: Radius.circular(16),
                        ),
                        border: Border.all(color: accent.withValues(alpha: 0.55), width: 1.6),
                        boxShadow: [
                          BoxShadow(color: accent.withValues(alpha: 0.26), blurRadius: 28, offset: const Offset(0, 10)),
                        ],
                      ),
                      clipBehavior: Clip.antiAlias,
                      child: (_topArtistPhotoUrl ?? top.thumbnail).isNotEmpty
                          ? Image.network(
                              _topArtistPhotoUrl ?? top.thumbnail,
                              fit: BoxFit.cover,
                              errorBuilder: (_, _, _) => WrappedCoverTile(url: '', size: portraitH, accent: accent),
                            )
                          : WrappedCoverTile(url: '', size: portraitH, accent: accent),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.end,
                        children: [
                          if (sharePct > 0)
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.18),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: accent.withValues(alpha: 0.48)),
                              ),
                              child: Text('$sharePct% OF MONTH', style: _kicker(accent, size: 9)),
                            ),
                          const SizedBox(height: 10),
                          FitText(
                            top.title,
                            style: _display(Colors.white, size: compact ? 32 : 38, weight: FontWeight.w900),
                          ),
                          const SizedBox(height: 6),
                          FitText(
                            '${top.plays} plays at #1',
                            style: _tabular(Colors.white70, size: 13, weight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(height: compact ? 14 : 22),
              Text('ALSO IN ROTATION', style: _kicker(Colors.white54, size: 9.5)),
              SizedBox(height: compact ? 8 : 10),
              for (var i = 1; i < list.length; i++)
                MaskedRise(
                  anim: _slideAnimCtrl,
                  start: 0.22 + i * 0.06,
                  end: 0.46 + i * 0.06,
                  distance: 14,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: compact ? 7 : 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            SizedBox(
                              width: 26,
                              child: Text('0${i + 1}', style: _tabular(accent.withValues(alpha: 0.85), size: 11.5)),
                            ),
                            Expanded(
                              child: FitText(
                                list[i].title,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Text('${list[i].plays}', style: _tabular(Colors.white60, size: 12, weight: FontWeight.w600)),
                          ],
                        ),
                        const SizedBox(height: 5),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: (list[i].plays / maxPlays).clamp(0.08, 1.0),
                            minHeight: 4,
                            backgroundColor: Colors.white.withValues(alpha: 0.10),
                            valueColor: AlwaysStoppedAnimation<Color>(accent.withValues(alpha: 0.88)),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ],
        );
      },
    );
  }

  // ---------------------------------------------------------------------------
  // SLIDE 7 — LISTENING RHYTHM BENTO (+ Listening Streak when > 1 day)
  // ---------------------------------------------------------------------------
  Widget _slideListeningRhythm(Color accent) {
    final top5Plays = _topTracks.take(5).fold<int>(0, (s, e) => s + e.plays);
    final loyaltyPct = _plays > 0 ? ((top5Plays / _plays) * 100).round().clamp(1, 100) : 0;
    final avgMin = _plays > 0 ? (_minutes / _plays).toStringAsFixed(1) : '0.0';
    final uniqueArtists = math.max(1, widget.stats.uniqueArtists);
    final longestStreak = widget.stats.longestStreakDays;
    final currentStreak = widget.stats.currentStreakDays;
    final showStreak = longestStreak > 1;

    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxHeight < 580;
        final gap = compact ? 8.0 : 10.0;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.0,
              end: 0.28,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('LISTENING RHYTHM', style: _kicker(accent)),
                  const SizedBox(height: 6),
                  FitText('How you listen.', style: _display(Colors.white, size: compact ? 34 : 40, weight: FontWeight.w900)),
                  const SizedBox(height: 6),
                  Text(
                    loyaltyPct >= 40
                        ? 'You lock into your favorites hard — $loyaltyPct% of your month went to your Top 5.'
                        : 'You kept the queue fresh across $uniqueArtists different artists.',
                    style: TextStyle(fontSize: compact ? 13 : 14, height: 1.38, color: Colors.white.withValues(alpha: 0.74)),
                  ),
                ],
              ),
            ),
            const Spacer(),
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.14,
              end: 0.44,
              child: Row(
                children: [
                  Expanded(child: _bentoTile('REPLAY LOYALTY', '$loyaltyPct%', 'in your Top 5', accent, highlight: true, compact: compact)),
                  SizedBox(width: gap),
                  Expanded(child: _bentoTile('AVG TRACK', '${avgMin}m', 'per play', accent, compact: compact)),
                ],
              ),
            ),
            SizedBox(height: gap),
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.22,
              end: 0.52,
              child: Row(
                children: [
                  Expanded(child: _bentoTile('ARTISTS', '$uniqueArtists', 'in rotation', accent, compact: compact)),
                  SizedBox(width: gap),
                  Expanded(child: _bentoTile('SAVED LIKES', '${widget.likedCount}', 'in your library', accent, compact: compact)),
                ],
              ),
            ),
            if (showStreak) ...[
              SizedBox(height: gap),
              MaskedRise(
                anim: _slideAnimCtrl,
                start: 0.30,
                end: 0.58,
                child: Container(
                  padding: EdgeInsets.symmetric(horizontal: 15, vertical: compact ? 11 : 13),
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(18),
                    gradient: LinearGradient(
                      colors: [
                        accent.withValues(alpha: 0.20),
                        Colors.white.withValues(alpha: 0.06),
                      ],
                      begin: Alignment.centerLeft,
                      end: Alignment.centerRight,
                    ),
                    border: Border.all(color: accent.withValues(alpha: 0.45)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        width: compact ? 34 : 38,
                        height: compact ? 34 : 38,
                        decoration: BoxDecoration(
                          color: accent.withValues(alpha: 0.22),
                          shape: BoxShape.circle,
                        ),
                        child: Icon(Icons.local_fire_department_rounded, size: compact ? 19 : 21, color: accent),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            FitText(
                              currentStreak > 1 ? 'ACTIVE LISTENING STREAK' : 'LONGEST LISTENING STREAK',
                              style: _kicker(accent, size: 8.5),
                            ),
                            const SizedBox(height: 2),
                            FitText(
                              currentStreak > 1
                                  ? '$currentStreak days straight'
                                  : '$longestStreak days in a row',
                              style: _display(Colors.white, size: compact ? 22 : 26, weight: FontWeight.w900),
                            ),
                          ],
                        ),
                      ),
                      if (currentStreak > 1) ...[
                        const SizedBox(width: 10),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.09),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                          ),
                          child: Column(
                            children: [
                              Text('BEST', style: _kicker(Colors.white60, size: 8)),
                              const SizedBox(height: 1),
                              Text('${longestStreak}d', style: _tabular(accent, size: 13, weight: FontWeight.w800)),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
            const Spacer(),
            AudioPulseRibbon(ambient: _ambientCtrl, color: accent, height: 22),
          ],
        );
      },
    );
  }

  Widget _bentoTile(
    String label,
    String value,
    String sub,
    Color accent, {
    bool highlight = false,
    bool compact = false,
  }) {
    return Container(
      padding: EdgeInsets.all(compact ? 12 : 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: highlight ? accent.withValues(alpha: 0.15) : Colors.white.withValues(alpha: 0.065),
        border: Border.all(
          color: highlight ? accent.withValues(alpha: 0.48) : Colors.white.withValues(alpha: 0.12),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FitText(label, style: _kicker(highlight ? accent : Colors.white54, size: 9)),
          SizedBox(height: compact ? 6 : 10),
          FitText(
            value,
            style: _display(highlight ? accent : Colors.white, size: compact ? 28 : 34, weight: FontWeight.w900),
          ),
          const SizedBox(height: 3),
          FitText(sub, style: TextStyle(fontSize: compact ? 11 : 12, color: Colors.white.withValues(alpha: 0.65))),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // SLIDE 8 — YOUR SOUND & BADGES
  // ---------------------------------------------------------------------------
  Widget _slideYourSound(Color accent, String userHandle) {
    final earned = widget.badges.where((b) => b.unlocked).toList();

    return LayoutBuilder(
      builder: (_, c) {
        final compact = c.maxHeight < 580;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.0,
              end: 0.28,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text('YOUR SOUND', style: _kicker(accent)),
                      Text(userHandle, style: _kicker(Colors.white54, size: 10)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  FitText(
                    _personaTitle(),
                    style: _display(Colors.white, size: compact ? 42 : 50, weight: FontWeight.w900),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    _personaNote(),
                    style: TextStyle(fontSize: 14.5, height: 1.42, color: Colors.white.withValues(alpha: 0.78)),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 18),
            MaskedRise(
              anim: _slideAnimCtrl,
              start: 0.14,
              end: 0.44,
              child: Container(
                padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.065),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.11)),
                ),
                child: Row(
                  children: [
                    Expanded(child: _metricCell('TOP GENRE', _topGenres.first.name, accent, Colors.white54)),
                    Container(width: 1, height: 32, color: Colors.white.withValues(alpha: 0.14)),
                    Expanded(child: _metricCell('PEAK', _formatHour(widget.stats.peakHour), Colors.white, Colors.white54)),
                    Container(width: 1, height: 32, color: Colors.white.withValues(alpha: 0.14)),
                    Expanded(child: _metricCell('MINUTES', '$_minutes', Colors.white, Colors.white54)),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 20),
            Text('BADGES · ${earned.length} / ${widget.badges.length} UNLOCKED', style: _kicker(accent, size: 9.5)),
            const SizedBox(height: 10),
            if (earned.isEmpty)
              Text(
                'Keep listening to unlock your first Cadenza badge.',
                style: TextStyle(fontSize: 13, color: Colors.white.withValues(alpha: 0.60)),
              )
            else
              Expanded(
                child: SingleChildScrollView(
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final b in earned)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                          decoration: BoxDecoration(
                            color: accent.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(color: accent.withValues(alpha: 0.40)),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(b.icon, size: 14, color: accent),
                              const SizedBox(width: 6),
                              Text(
                                b.title,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _metricCell(String label, String value, Color valColor, Color subColor) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Column(
        children: [
          FitText(
            value,
            alignment: Alignment.center,
            textAlign: TextAlign.center,
            style: TextStyle(
              fontFamily: 'Outfit',
              fontSize: 19,
              fontWeight: FontWeight.w800,
              height: 1.0,
              fontFeatures: const [ui.FontFeature.tabularFigures()],
              color: valColor,
            ),
          ),
          const SizedBox(height: 4),
          FitText(label, alignment: Alignment.center, style: _kicker(subColor, size: 8.5)),
        ],
      ),
    );
  }

  // ---------------------------------------------------------------------------
  // SLIDE 9 — 4 SWIPEABLE SAVABLE CARDS (Zero Ellipsis, Zero Overflow!)
  // ---------------------------------------------------------------------------
  Widget _slideCollectorGallery(
    String month,
    int year,
    Color accent,
    String userHandle,
    String? localAvatar,
    String? netAvatar,
  ) {
    final isLight = _posterEdition == 'light';
    final isVibrant = _posterEdition == 'vibrant';
    final fg = isLight ? const Color(0xFF101218) : Colors.white;
    final subFg = fg.withValues(alpha: 0.62);
    final cardAccent = isLight ? _lightAccent(accent) : accent;
    final cardBg = isLight
        ? const LinearGradient(
            colors: [Color(0xFFFAF9F6), Color(0xFFECE9E2)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          )
        : isVibrant
            ? LinearGradient(
                colors: [
                  Color.alphaBlend(accent.withValues(alpha: 0.56), const Color(0xFF161324)),
                  Color.alphaBlend(accent.withValues(alpha: 0.22), const Color(0xFF0E1018)),
                  const Color(0xFF090A10),
                ],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              )
            : const LinearGradient(
                colors: [Color(0xFF151720), Color(0xFF0C0D13), Color(0xFF07080C)],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              );

    return Column(
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              'CARD ${_cardIndex + 1} OF 4 · ${_cardNames[_cardIndex].toUpperCase()}',
              style: _kicker(accent, size: 9.5),
            ),
            Row(
              children: List.generate(4, (i) {
                final active = i == _cardIndex;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 220),
                  margin: const EdgeInsets.only(left: 5),
                  width: active ? 18 : 6,
                  height: 6,
                  decoration: BoxDecoration(
                    color: active ? accent : Colors.white.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(3),
                  ),
                );
              }),
            ),
          ],
        ),
        const SizedBox(height: 10),

        Expanded(
          child: PageView(
            controller: _cardPageCtrl,
            physics: const BouncingScrollPhysics(),
            onPageChanged: (i) {
              HapticFeedback.selectionClick();
              setState(() => _cardIndex = i);
            },
            children: [
              _cardFrame(
                key: _cardKeys[0],
                bg: cardBg,
                fg: fg,
                child: _buildCardSummary(month, year, fg, subFg, cardAccent, userHandle, localAvatar, netAvatar),
              ),
              _cardFrame(
                key: _cardKeys[1],
                bg: cardBg,
                fg: fg,
                child: _buildCardTop5(month, year, fg, subFg, cardAccent, userHandle, localAvatar, netAvatar),
              ),
              _cardFrame(
                key: _cardKeys[2],
                bg: cardBg,
                fg: fg,
                child: _buildCardAnthem(month, year, fg, subFg, cardAccent, userHandle, localAvatar, netAvatar),
              ),
              _cardFrame(
                key: _cardKeys[3],
                bg: cardBg,
                fg: fg,
                child: _buildCardPassport(month, year, fg, subFg, cardAccent, userHandle, localAvatar, netAvatar),
              ),
            ],
          ),
        ),

        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            for (final (key, label) in const [
              ('midnight', 'Midnight'),
              ('vibrant', 'Vibrant'),
              ('light', 'Light'),
            ]) ...[
              SpringTap(
                pressedScale: 0.94,
                onTap: () => setState(() => _posterEdition = key),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                  decoration: BoxDecoration(
                    color: _posterEdition == key ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: _posterEdition == key ? accent : Colors.white.withValues(alpha: 0.14),
                    ),
                  ),
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: _posterEdition == key ? accent : Colors.white70,
                    ),
                  ),
                ),
              ),
              if (key != 'light') const SizedBox(width: 8),
            ],
          ],
        ),

        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(
              child: FilledButton.icon(
                onPressed: _exporting ? null : () => _exportCurrentCard(saveOnly: true),
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.13),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                ),
                icon: const Icon(Icons.download_rounded, size: 16),
                label: const FitText('Save Card', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Colors.white)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: _exporting ? null : _saveAllCards,
                style: FilledButton.styleFrom(
                  backgroundColor: Colors.white.withValues(alpha: 0.13),
                  foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                ),
                icon: const Icon(Icons.collections_rounded, size: 16),
                label: const FitText('Save All 4', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Colors.white)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: _exporting ? null : () => _exportCurrentCard(saveOnly: false),
                style: FilledButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: Colors.black,
                  padding: const EdgeInsets.symmetric(vertical: 11),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                ),
                icon: const Icon(Icons.ios_share_rounded, size: 16),
                label: const FitText('Share', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Colors.black)),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              flex: 3,
              child: OutlinedButton.icon(
                onPressed: _topTracks.isEmpty ? null : _saveWrappedPlaylist,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: BorderSide(color: Colors.white.withValues(alpha: 0.20)),
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                ),
                icon: const Icon(Icons.playlist_add_rounded, size: 16),
                label: FitText(
                  'Save $month Playlist',
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              flex: 2,
              child: OutlinedButton.icon(
                onPressed: () => _startSlide(0),
                style: OutlinedButton.styleFrom(
                  foregroundColor: accent,
                  side: BorderSide(color: accent.withValues(alpha: 0.45)),
                  padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 10),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                ),
                icon: const Icon(Icons.replay_rounded, size: 16),
                label: FitText(
                  'Replay Story',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: accent),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _cardFrame({
    required GlobalKey key,
    required Gradient bg,
    required Color fg,
    required Widget child,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 5),
      child: RepaintBoundary(
        key: key,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(22),
          child: Container(
            width: double.infinity,
            decoration: BoxDecoration(
              gradient: bg,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(color: fg.withValues(alpha: 0.14)),
            ),
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
            child: child,
          ),
        ),
      ),
    );
  }

  Widget _cardUserHeader({
    required Color fg,
    required Color subFg,
    required Color accent,
    required String userHandle,
    required String? localAvatar,
    required String? netAvatar,
    required String rightLabel,
  }) {
    return Row(
      children: [
        WrappedAvatar(
          localPath: localAvatar,
          networkUrl: netAvatar,
          fallbackLetter: userHandle,
          size: 24,
          accent: accent,
          fg: fg,
        ),
        const SizedBox(width: 8),
        Expanded(
          child: FitText(
            userHandle,
            style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: fg),
          ),
        ),
        const SizedBox(width: 8),
        FitText(rightLabel, alignment: Alignment.centerRight, style: _kicker(subFg, size: 8.5)),
      ],
    );
  }

  Widget _cardFooter(Color fg, Color subFg, Color accent, String month, int year) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(height: 0.8, color: fg.withValues(alpha: 0.12)),
        const SizedBox(height: 7),
        Row(
          children: [
            CadenzaMark(size: 13, arcColor: accent, barsColor: fg),
            const SizedBox(width: 6),
            Expanded(
              child: FitText(
                'CADENZA · ${month.toUpperCase()} $year',
                style: TextStyle(
                  fontFamily: 'PlusJakartaSans',
                  fontSize: 8.5,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.0,
                  color: fg.withValues(alpha: 0.56),
                ),
              ),
            ),
            const SizedBox(width: 10),
            FitText(
              'cxshcolu.me/cadenza',
              alignment: Alignment.centerRight,
              style: TextStyle(fontFamily: 'PlusJakartaSans', fontSize: 8.5, fontWeight: FontWeight.w600, color: subFg),
            ),
          ],
        ),
      ],
    );
  }

  // Card 1: Summary
  Widget _buildCardSummary(
    String month,
    int year,
    Color fg,
    Color subFg,
    Color accent,
    String userHandle,
    String? localAvatar,
    String? netAvatar,
  ) {
    final top5 = _topTracks.take(5).toList();
    final topArtist = _topArtists.isNotEmpty ? _topArtists.first : null;
    final topCover = top5.isNotEmpty ? top5.first.thumbnail : (topArtist?.thumbnail ?? '');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _cardUserHeader(
          fg: fg,
          subFg: subFg,
          accent: accent,
          userHandle: userHandle,
          localAvatar: localAvatar,
          netAvatar: netAvatar,
          rightLabel: '$_minutes MIN · $_plays PLAYS',
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            VinylSleeveReveal(
              coverUrl: topCover,
              sleeveSize: 64,
              ambient: _ambientCtrl,
              slideAnim: const AlwaysStoppedAnimation(1.0),
              accent: accent,
              peekFraction: 0.34,
              enableParallax: false,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('TOP ARTIST', style: _kicker(subFg, size: 8.5)),
                  const SizedBox(height: 2),
                  FitText(
                    topArtist?.title ?? _personaTitle(),
                    style: _display(fg, size: 26, weight: FontWeight.w900),
                  ),
                  const SizedBox(height: 3),
                  FitText(
                    '${_topGenres.first.name} · ${_personaTitle()}',
                    style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: accent),
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text('TOP 5 TRACKS', style: _kicker(subFg, size: 8.5)),
        const SizedBox(height: 4),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (var i = 0; i < top5.length; i++)
                Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text('0${i + 1}', style: _tabular(i == 0 ? accent : subFg, size: 10.5, weight: FontWeight.w800)),
                    ),
                    Expanded(
                      child: FitText(
                        '${top5[i].title} — ${top5[i].subtitle}',
                        style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: fg),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: fg.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Expanded(child: _metricCell('MINUTES', '$_minutes', accent, subFg)),
              Expanded(child: _metricCell('ARTISTS', '${math.max(1, widget.stats.uniqueArtists)}', fg, subFg)),
              Expanded(child: _metricCell('PEAK', _formatHour(widget.stats.peakHour), fg, subFg)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        AudioPulseRibbon(ambient: _ambientCtrl, color: accent, height: 16, barCount: 36),
        const SizedBox(height: 8),
        _cardFooter(fg, subFg, accent, month, year),
      ],
    );
  }

  // Card 2: Top 5 Tracklist (Overflow-proof via LayoutBuilder!)
  Widget _buildCardTop5(
    String month,
    int year,
    Color fg,
    Color subFg,
    Color accent,
    String userHandle,
    String? localAvatar,
    String? netAvatar,
  ) {
    final top5 = _topTracks.take(5).toList();
    final top5Plays = top5.fold<int>(0, (s, e) => s + e.plays);
    final loyaltyPct = _plays > 0 ? ((top5Plays / _plays) * 100).round().clamp(1, 100) : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _cardUserHeader(
          fg: fg,
          subFg: subFg,
          accent: accent,
          userHandle: userHandle,
          localAvatar: localAvatar,
          netAvatar: netAvatar,
          rightLabel: 'TOP 5 TRACKS',
        ),
        const SizedBox(height: 8),
        FitText('Top 5 · $month', style: _display(fg, size: 28, weight: FontWeight.w900)),
        const SizedBox(height: 8),
        Expanded(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              for (var i = 0; i < top5.length; i++)
                Row(
                  children: [
                    SizedBox(
                      width: 22,
                      child: Text('0${i + 1}', style: _tabular(i == 0 ? accent : subFg, size: 11, weight: FontWeight.w800)),
                    ),
                    WrappedCoverTile(url: top5[i].thumbnail, size: 32, radius: 7, accent: accent),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          FitText(top5[i].title, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: fg)),
                          FitText(top5[i].subtitle, style: TextStyle(fontSize: 10, color: subFg)),
                        ],
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text('${top5[i].plays}×', style: _tabular(i == 0 ? accent : subFg, size: 11, weight: FontWeight.w800)),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
          decoration: BoxDecoration(
            color: fg.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(10),
          ),
          child: FitText(
            '${_topGenres.first.name} · $top5Plays combined plays ($loyaltyPct% of month)',
            style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: accent),
          ),
        ),
        const SizedBox(height: 8),
        _cardFooter(fg, subFg, accent, month, year),
      ],
    );
  }

  // Card 3: #1 Track Anthem
  Widget _buildCardAnthem(
    String month,
    int year,
    Color fg,
    Color subFg,
    Color accent,
    String userHandle,
    String? localAvatar,
    String? netAvatar,
  ) {
    final top = _topTracks.isNotEmpty ? _topTracks.first : null;
    final sharePct = (top != null && _plays > 0) ? ((top.plays / _plays) * 100).round().clamp(1, 100) : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _cardUserHeader(
          fg: fg,
          subFg: subFg,
          accent: accent,
          userHandle: userHandle,
          localAvatar: localAvatar,
          netAvatar: netAvatar,
          rightLabel: '#1 TRACK',
        ),
        const Spacer(),
        Center(
          child: VinylSleeveReveal(
            coverUrl: top?.thumbnail ?? '',
            sleeveSize: 108,
            ambient: _ambientCtrl,
            slideAnim: const AlwaysStoppedAnimation(1.0),
            accent: accent,
            peekFraction: 0.36,
            enableParallax: false,
          ),
        ),
        const SizedBox(height: 12),
        Center(
          child: FitText(
            top?.title ?? 'No Top Track',
            alignment: Alignment.center,
            textAlign: TextAlign.center,
            style: _display(fg, size: 28, weight: FontWeight.w900),
          ),
        ),
        const SizedBox(height: 3),
        Center(
          child: FitText(
            top != null ? '${top.subtitle} · ${_topGenres.first.name}' : '',
            alignment: Alignment.center,
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent),
          ),
        ),
        if (_topLyricLine != null) ...[
          const SizedBox(height: 10),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              color: fg.withValues(alpha: 0.06),
            ),
            child: FitText(
              '“$_topLyricLine”',
              alignment: Alignment.center,
              style: TextStyle(fontFamily: 'Outfit', fontSize: 14, fontWeight: FontWeight.w600, color: fg.withValues(alpha: 0.88)),
            ),
          ),
        ],
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: fg.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Expanded(child: _metricCell('PLAYS', '${top?.plays ?? 0}', accent, subFg)),
              Expanded(child: _metricCell('SHARE', '$sharePct%', fg, subFg)),
              Expanded(child: _metricCell('PEAK', _formatHour(widget.stats.peakHour), fg, subFg)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _cardFooter(fg, subFg, accent, month, year),
      ],
    );
  }

  // Card 4: Sound Passport
  Widget _buildCardPassport(
    String month,
    int year,
    Color fg,
    Color subFg,
    Color accent,
    String userHandle,
    String? localAvatar,
    String? netAvatar,
  ) {
    final earned = widget.badges.where((b) => b.unlocked).toList();
    final spectrumData = _topGenres.map((g) => (g.name, g.percent, g.color)).toList();
    final longestStreak = widget.stats.longestStreakDays;
    final currentStreak = widget.stats.currentStreakDays;
    final showStreak = longestStreak > 1;
    final streakPillLabel = currentStreak > 1 && currentStreak != longestStreak
        ? '${currentStreak}d · Best ${longestStreak}d'
        : '${longestStreak}d streak';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _cardUserHeader(
          fg: fg,
          subFg: subFg,
          accent: accent,
          userHandle: userHandle,
          localAvatar: localAvatar,
          netAvatar: netAvatar,
          rightLabel: 'SOUND PASSPORT',
        ),
        const SizedBox(height: 8),
        Text('TOP GENRE', style: _kicker(subFg, size: 8.5)),
        FitText(_topGenres.first.name, style: _display(fg, size: 26, weight: FontWeight.w900)),
        const SizedBox(height: 7),
        GenreSpectrumBar(genres: spectrumData, slideAnim: const AlwaysStoppedAnimation(1.0), height: 8),
        const SizedBox(height: 7),
        for (final g in _topGenres.take(3))
          Padding(
            padding: const EdgeInsets.only(bottom: 3),
            child: Row(
              children: [
                Container(width: 7, height: 7, decoration: BoxDecoration(color: g.color, shape: BoxShape.circle)),
                const SizedBox(width: 7),
                Expanded(child: FitText(g.name, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: fg))),
                Text('${g.percent}%', style: _tabular(subFg, size: 11)),
              ],
            ),
          ),
        const SizedBox(height: 7),
        Row(
          children: [
            Expanded(child: Text('YOUR VIBE', style: _kicker(subFg, size: 8.5))),
            if (showStreak)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: accent.withValues(alpha: 0.40)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.local_fire_department_rounded, size: 11, color: accent),
                    const SizedBox(width: 3),
                    FitText(
                      streakPillLabel,
                      style: _tabular(accent, size: 9.5, weight: FontWeight.w800),
                    ),
                  ],
                ),
              ),
          ],
        ),
        FitText(_personaTitle(), style: _display(accent, size: 21, weight: FontWeight.w800)),
        const SizedBox(height: 2),
        Text(
          _personaNote(),
          maxLines: 2,
          overflow: TextOverflow.fade,
          style: TextStyle(fontSize: 10.5, height: 1.3, color: fg.withValues(alpha: 0.72)),
        ),
        if (earned.isNotEmpty) ...[
          const SizedBox(height: 6),
          Wrap(
            spacing: 5,
            runSpacing: 4,
            children: [
              for (final b in earned.take(3))
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3.5),
                  decoration: BoxDecoration(
                    color: fg.withValues(alpha: 0.06),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(b.icon, size: 11, color: accent),
                      const SizedBox(width: 4),
                      Text(b.title, style: TextStyle(fontSize: 9.5, fontWeight: FontWeight.w700, color: fg)),
                    ],
                  ),
                ),
            ],
          ),
        ],
        const Spacer(),
        Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: fg.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(12),
          ),
          child: Row(
            children: [
              Expanded(child: _metricCell('MINUTES', '$_minutes', accent, subFg)),
              Expanded(child: _metricCell('PEAK', _formatHour(widget.stats.peakHour), fg, subFg)),
              if (showStreak)
                Expanded(child: _metricCell('STREAK', '${longestStreak}d', accent, subFg)),
              Expanded(child: _metricCell('BADGES', '${earned.length}', fg, subFg)),
            ],
          ),
        ),
        const SizedBox(height: 8),
        _cardFooter(fg, subFg, accent, month, year),
      ],
    );
  }
}
