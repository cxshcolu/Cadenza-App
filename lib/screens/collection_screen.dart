import 'dart:async';
import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/player_provider.dart';
import '../providers/toast_provider.dart';
import '../services/innertube_service.dart';
import '../services/library_db.dart';
import '../services/local_music_service.dart';
import '../services/playlist_share_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_daily_mix_cover.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/glass_surface.dart';
import '../widgets/song_context_sheet.dart';

class CollectionScreen extends ConsumerStatefulWidget {
  final String browseId;
  final String initialTitle;
  final String initialThumb;
  final String? initialSubtitle;
  final List<SongItem>? preloadedSongs;
  final String? userPlaylistId;
  final bool openAddInitially;
  final String? heroTag;
  final Animation<double>? routeAnimation;

  const CollectionScreen({
    super.key,
    required this.browseId,
    required this.initialTitle,
    required this.initialThumb,
    this.initialSubtitle,
    this.preloadedSongs,
    this.userPlaylistId,
    this.openAddInitially = false,
    this.heroTag,
    this.routeAnimation,
  });

  @override
  ConsumerState<CollectionScreen> createState() => _CollectionScreenState();
}

class _CollectionScreenState extends ConsumerState<CollectionScreen> {
  static const _displayFont = 'Outfit';
  static const _bodyFont = 'PlusJakartaSans';

  late bool _addingSongs;
  bool _searchExpanded = false;
  final ScrollController _scrollCtrl = ScrollController();
  final TextEditingController _addQueryCtrl = TextEditingController();
  final TextEditingController _filterCtrl = TextEditingController();
  final FocusNode _filterFocus = FocusNode();
  String _sortMode = 'default'; // 'default' | 'title' | 'artist' | 'duration'
  List<SongItem> _ytHits = const [];
  bool _searchingYt = false;

  final ValueNotifier<double> _headerCollapseT = ValueNotifier<double>(0.0);
  String? _extractedCoverKey;
  Color? _coverWashColor;
  bool _routeSettled = false;
  bool _routeListenerAttached = false;
  Timer? _settleFallbackTimer;

  @override
  void initState() {
    super.initState();
    _addingSongs = widget.openAddInitially;
    _scrollCtrl.addListener(_onScroll);
    if (widget.browseId.startsWith('daily-mix-')) {
      final num = int.tryParse(widget.browseId.replaceFirst('daily-mix-', '')) ?? 1;
      _coverWashColor = CadenzaDailyMixCover.colorForNumber(num);
    }
    _settleFallbackTimer = Timer(const Duration(milliseconds: 280), _markRouteSettled);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_routeListenerAttached) return;
    _routeListenerAttached = true;
    final anim = widget.routeAnimation ?? ModalRoute.of(context)?.animation;
    if (anim == null || anim.status == AnimationStatus.completed) {
      _markRouteSettled();
    } else {
      void onStatus(AnimationStatus status) {
        if (status == AnimationStatus.completed) {
          anim.removeStatusListener(onStatus);
          _markRouteSettled();
        }
      }
      anim.addStatusListener(onStatus);
    }
  }

  void _markRouteSettled() {
    if (_routeSettled || !mounted) return;
    _settleFallbackTimer?.cancel();
    setState(() => _routeSettled = true);
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final t = ((_scrollCtrl.offset - 210.0) / 70.0).clamp(0.0, 1.0);
    if ((t - _headerCollapseT.value).abs() > 0.015) {
      _headerCollapseT.value = t;
    }
  }

  @override
  void dispose() {
    _settleFallbackTimer?.cancel();
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _headerCollapseT.dispose();
    _addQueryCtrl.dispose();
    _filterCtrl.dispose();
    _filterFocus.dispose();
    super.dispose();
  }

  void _scheduleCoverColorExtract(String cover) {
    if (!_routeSettled) return;
    if (widget.browseId.startsWith('daily-mix-')) return;
    if (cover.isEmpty || cover == _extractedCoverKey) return;
    _extractedCoverKey = cover;
    Future.microtask(() async {
      try {
        final ImageProvider provider;
        if (cover.startsWith('http')) {
          provider = ResizeImage(CachedNetworkImageProvider(cover), width: 96);
        } else if (File(cover).existsSync()) {
          provider = ResizeImage(FileImage(File(cover)), width: 96);
        } else {
          return;
        }
        final scheme = await ColorScheme.fromImageProvider(
          provider: provider,
          brightness: Brightness.dark,
        );
        final hsl = HSLColor.fromColor(scheme.primary);
        final wash = hsl
            .withSaturation(hsl.saturation.clamp(0.35, 0.78))
            .withLightness(hsl.lightness.clamp(0.38, 0.56))
            .toColor();
        if (mounted && _extractedCoverKey == cover) {
          setState(() => _coverWashColor = wash);
        }
      } catch (_) {}
    });
  }

  Future<void> _searchYtToAdd(String q) async {
    final trimmed = q.trim();
    if (trimmed.isEmpty) {
      setState(() => _ytHits = const []);
      return;
    }
    setState(() => _searchingYt = true);
    try {
      final hits = await ref.read(innerTubeProvider).search(trimmed, filter: 'songs');
      if (mounted) {
        setState(() {
          _ytHits = hits.where((b) => b.song != null).map((b) => b.song!).take(8).toList();
          _searchingYt = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _searchingYt = false);
    }
  }

  String _formatTrackSummary(List<SongItem> songs) {
    final count = songs.length;
    final trackLabel = '$count ${count == 1 ? 'track' : 'tracks'}';
    final totalSecs = songs.fold<int>(0, (sum, s) => sum + (s.durationSecs ?? 0));
    if (totalSecs <= 0) return trackLabel;
    final totalMins = (totalSecs / 60).round();
    final hours = totalMins ~/ 60;
    final mins = totalMins % 60;
    if (hours > 0) {
      return mins > 0 ? '$trackLabel · ${hours}h ${mins}m' : '$trackLabel · ${hours}h';
    }
    return '$trackLabel · ${mins > 0 ? mins : 1}m';
  }

  Future<void> _shareCollection(CollectionData col, UserPlaylist? livePlaylist) async {
    final String shareText;
    if (livePlaylist != null) {
      final trackLines = col.songs
          .take(12)
          .map((s) => '• ${s.title} — ${s.artist}')
          .join('\n');
      final more = col.songs.length > 12 ? '\n…and ${col.songs.length - 12} more' : '';
      shareText = '${col.title} (${_formatTrackSummary(col.songs)})\n$trackLines$more';
    } else if (widget.browseId.startsWith('VL') || widget.browseId.startsWith('PL') || widget.browseId.startsWith('RD')) {
      final listId = widget.browseId.startsWith('VL') ? widget.browseId.substring(2) : widget.browseId;
      shareText = 'https://music.youtube.com/playlist?list=$listId';
    } else if (widget.browseId.startsWith('MPRE') || widget.browseId.startsWith('OLAK')) {
      shareText = 'https://music.youtube.com/browse/${widget.browseId}';
    } else {
      shareText = '${col.title} — ${_formatTrackSummary(col.songs)}';
    }
    await Clipboard.setData(ClipboardData(text: shareText));
    if (mounted) {
      ref.read(toastProvider.notifier).show('Copied link to clipboard');
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    final libCtrl = ref.read(libraryProvider.notifier);
    final localTracks = ref.watch(localMusicProvider);
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final playingId = ref.watch(playerProvider.select((p) => p.current?.id));
    final isPlaying = ref.watch(playerProvider.select((p) => p.playing));
    final ctrl = ref.read(playerProvider.notifier);

    final UserPlaylist? livePlaylist = widget.userPlaylistId != null
        ? lib.playlists.where((p) => p.id == widget.userPlaylistId).firstOrNull
        : null;
    final bool isOwnPlaylist = widget.userPlaylistId != null;

    final AsyncValue<CollectionData> asyncData;
    if (livePlaylist != null) {
      asyncData = AsyncValue.data(CollectionData(
        id: widget.browseId,
        title: livePlaylist.name,
        subtitle: (livePlaylist.description != null && livePlaylist.description!.trim().isNotEmpty)
            ? livePlaylist.description!.trim()
            : '',
        thumbnail: (livePlaylist.coverPath != null && livePlaylist.coverPath!.isNotEmpty)
            ? livePlaylist.coverPath!
            : (livePlaylist.songs.isNotEmpty ? livePlaylist.songs.first.thumbnail : widget.initialThumb),
        songs: livePlaylist.songs,
      ));
    } else if (widget.preloadedSongs != null) {
      asyncData = AsyncValue.data(CollectionData(
        id: widget.browseId,
        title: widget.initialTitle,
        subtitle: widget.initialSubtitle ?? '',
        thumbnail: widget.initialThumb,
        songs: widget.preloadedSongs!,
      ));
    } else {
      asyncData = ref.watch(collectionProvider(widget.browseId));
    }

    final isSavedToLibrary = !isOwnPlaylist &&
        lib.playlists.any((p) => p.id == 'saved_${widget.browseId}');
    final downloadedIds = lib.downloadedIds;
    final downloadingIds = lib.downloadingIds;

    final anim = widget.routeAnimation ?? const AlwaysStoppedAnimation<double>(1.0);
    final bgAnim = CurvedAnimation(
      parent: anim,
      curve: const Interval(0.0, 0.58, curve: Curves.easeOut),
    );
    final headerAnim = CurvedAnimation(
      parent: anim,
      curve: const Interval(0.24, 0.80, curve: CadenzaCurves.ios),
    );
    final listAnim = CurvedAnimation(
      parent: anim,
      curve: const Interval(0.38, 1.0, curve: CadenzaCurves.ios),
    );

    final effectiveHeroTag = widget.heroTag ?? 'collection-art-${widget.browseId}';
    final resolvedCover = asyncData.maybeWhen(
      data: (col) => col.thumbnail.isNotEmpty ? col.thumbnail : widget.initialThumb,
      orElse: () => (livePlaylist?.coverPath != null && livePlaylist!.coverPath!.isNotEmpty)
          ? livePlaylist.coverPath!
          : (livePlaylist != null && livePlaylist.songs.isNotEmpty && livePlaylist.songs.first.thumbnail.isNotEmpty)
              ? livePlaylist.songs.first.thumbnail
              : widget.initialThumb,
    );
    _scheduleCoverColorExtract(resolvedCover);

    final blurOn = ref.watch(themeSettingsProvider.select((t) => t.blurEnabled));
    final oledMode = ref.watch(themeSettingsProvider.select((t) => t.oledMode));
    final baseBg = oledMode ? Colors.black : CadenzaColors.bg;
    final washColor = _coverWashColor ?? accent;

    final Widget backdropLayer = _buildAtmosphericBackdrop(
      cover: resolvedCover,
      washColor: washColor,
      baseBg: baseBg,
      blurOn: blurOn,
    );

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          RepaintBoundary(
            child: FadeTransition(
              opacity: bgAnim,
              child: DecoratedBox(
                decoration: BoxDecoration(color: baseBg),
                child: backdropLayer,
              ),
            ),
          ),

          asyncData.when(
            loading: () => _loadingView(context, accent, effectiveHeroTag, headerAnim, blurOn),
            error: (e, _) => _errorView(context, e.toString(), accent, blurOn),
            data: (col) {
              final cover = col.thumbnail.isNotEmpty ? col.thumbnail : widget.initialThumb;
              final downloadedCount = col.songs.where((s) => downloadedIds.contains(s.id)).length;
              final allDownloaded = col.songs.isNotEmpty && downloadedCount == col.songs.length;
              final isPlaylistDownloading = col.songs.any((s) => downloadingIds.contains(s.id));
              final dlProgress = col.songs.isNotEmpty
                  ? (downloadedCount / col.songs.length).clamp(0.0, 1.0)
                  : 0.0;

              final eyebrow = widget.browseId.startsWith('daily-mix-')
                  ? 'DAILY MIX'
                  : widget.browseId.startsWith('smart-')
                      ? 'SMART PLAYLIST'
                      : isOwnPlaylist
                          ? 'PLAYLIST'
                          : widget.browseId.startsWith('MPRE')
                              ? 'ALBUM'
                              : 'COLLECTION';

              final List<SongItem> dedupedPlaylistSongs;
              final int dupCount;
              if (livePlaylist != null) {
                final seenIds = <String>{};
                final seenKeys = <String>{};
                final kept = <SongItem>[];
                for (final s in livePlaylist.songs) {
                  final normKey = '${s.title.toLowerCase().trim()}|${s.artist.toLowerCase().trim()}';
                  if (seenIds.add(s.id) && seenKeys.add(normKey)) {
                    kept.add(s);
                  }
                }
                dedupedPlaylistSongs = kept;
                dupCount = livePlaylist.songs.length - kept.length;
              } else {
                dedupedPlaylistSongs = const [];
                dupCount = 0;
              }

              return CustomScrollView(
                controller: _scrollCtrl,
                cacheExtent: 600,
                physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                slivers: [
                  SliverAppBar(
                    backgroundColor: Colors.transparent,
                    surfaceTintColor: Colors.transparent,
                    elevation: 0,
                    pinned: true,
                    centerTitle: true,
                    toolbarHeight: 58,
                    leadingWidth: 64,
                    flexibleSpace: ValueListenableBuilder<double>(
                      valueListenable: _headerCollapseT,
                      builder: (_, t, _) => t > 0.02
                          ? ColoredBox(color: baseBg.withValues(alpha: 0.82 * t))
                          : const SizedBox.shrink(),
                    ),
                    leading: FadeTransition(
                      opacity: headerAnim,
                      child: Center(
                        child: _FrostedCircleButton(
                          icon: Icons.arrow_back_ios_new_rounded,
                          iconSize: 17,
                          blurOn: _routeSettled && blurOn,
                          onTap: () => Navigator.of(context).maybePop(),
                        ),
                      ),
                    ),
                    title: ValueListenableBuilder<double>(
                      valueListenable: _headerCollapseT,
                      builder: (_, t, child) => Opacity(opacity: t, child: child),
                      child: Text(
                        col.title,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: const TextStyle(
                          fontFamily: _displayFont,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          color: CadenzaColors.text,
                          letterSpacing: -0.2,
                        ),
                      ),
                    ),
                    actions: [
                      FadeTransition(
                        opacity: headerAnim,
                        child: Padding(
                          padding: const EdgeInsets.only(right: 12),
                          child: Center(
                            child: _FrostedCircleButton(
                              icon: Icons.more_horiz_rounded,
                              iconSize: 20,
                              blurOn: _routeSettled && blurOn,
                              onTap: () => _openCollectionMenu(
                                context,
                                col: col,
                                cover: cover,
                                livePlaylist: livePlaylist,
                                isOwnPlaylist: isOwnPlaylist,
                                isSavedToLibrary: isSavedToLibrary,
                                allDownloaded: allDownloaded,
                                isPlaylistDownloading: isPlaylistDownloading,
                                libCtrl: libCtrl,
                                accent: accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),

                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
                      child: Column(
                        children: [
                          Hero(
                            tag: effectiveHeroTag,
                            flightShuttleBuilder: (ctx, flightAnim, dir, fromCtx, toCtx) {
                              return Material(
                                type: MaterialType.transparency,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(20),
                                  child: toCtx.widget,
                                ),
                              );
                            },
                            child: Container(
                              width: 210,
                              height: 210,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(20),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  width: 0.9,
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: washColor.withValues(alpha: 0.30),
                                    blurRadius: 38,
                                    spreadRadius: -6,
                                    offset: const Offset(0, 14),
                                  ),
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.56),
                                    blurRadius: 28,
                                    offset: const Offset(0, 16),
                                  ),
                                ],
                              ),
                              child: widget.browseId.startsWith('daily-mix-')
                                  ? CadenzaDailyMixCover(
                                      number: int.tryParse(widget.browseId.replaceFirst('daily-mix-', '')) ?? 1,
                                      color: CadenzaDailyMixCover.colorForNumber(
                                        int.tryParse(widget.browseId.replaceFirst('daily-mix-', '')) ?? 1,
                                      ),
                                      thumbnail: cover,
                                      size: 210,
                                      borderRadius: 20,
                                    )
                                  : ClipRRect(
                                      borderRadius: BorderRadius.circular(19),
                                      child: _buildCoverWidget(cover, col.title, accent),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 18),

                          AnimatedBuilder(
                            animation: headerAnim,
                            builder: (_, child) => Opacity(
                              opacity: headerAnim.value,
                              child: Transform.translate(
                                offset: Offset(0, 16 * (1.0 - headerAnim.value)),
                                child: child,
                              ),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  eyebrow,
                                  style: TextStyle(
                                    fontFamily: _bodyFont,
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.5,
                                    color: accent.withValues(alpha: 0.90),
                                  ),
                                ),
                                const SizedBox(height: 5),
                                Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 6),
                                  child: Text(
                                    col.title,
                                    textAlign: TextAlign.center,
                                    maxLines: 2,
                                    overflow: TextOverflow.fade,
                                    style: const TextStyle(
                                      fontFamily: _displayFont,
                                      fontSize: 26,
                                      fontWeight: FontWeight.w800,
                                      color: CadenzaColors.text,
                                      letterSpacing: -0.5,
                                      height: 1.15,
                                    ),
                                  ),
                                ),
                                if (col.subtitle.isNotEmpty) ...[
                                  const SizedBox(height: 5),
                                  Padding(
                                    padding: const EdgeInsets.symmetric(horizontal: 10),
                                    child: Text(
                                      col.subtitle,
                                      textAlign: TextAlign.center,
                                      maxLines: 2,
                                      overflow: TextOverflow.fade,
                                      style: const TextStyle(
                                        fontFamily: _bodyFont,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w500,
                                        color: CadenzaColors.textSecondary,
                                        height: 1.32,
                                      ),
                                    ),
                                  ),
                                ],
                                if (col.songs.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    _formatTrackSummary(col.songs),
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontFamily: _bodyFont,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                      color: CadenzaColors.textTertiary,
                                      letterSpacing: 0.1,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 20),

                                // Cohesive Action Bar: Primary Play pill, frosted Shuffle pill, compact circular glass icons
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  child: Row(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    children: [
                                      SpringTap(
                                        pressedScale: 0.94,
                                        onTap: col.songs.isEmpty
                                            ? null
                                            : () => ctrl.playList(col.songs, 0),
                                        child: Container(
                                          height: 42,
                                          padding: const EdgeInsets.symmetric(horizontal: 19),
                                          decoration: BoxDecoration(
                                            color: col.songs.isEmpty
                                                ? Colors.white.withValues(alpha: 0.12)
                                                : accent,
                                            borderRadius: BorderRadius.circular(999),
                                            boxShadow: col.songs.isEmpty
                                                ? null
                                                : [
                                                    BoxShadow(
                                                      color: accent.withValues(alpha: 0.36),
                                                      blurRadius: 18,
                                                      offset: const Offset(0, 6),
                                                    ),
                                                  ],
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.play_arrow_rounded,
                                                color: col.songs.isEmpty
                                                    ? CadenzaColors.textSecondary
                                                    : Colors.black,
                                                size: 21,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Play',
                                                style: TextStyle(
                                                  fontFamily: _bodyFont,
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w800,
                                                  color: col.songs.isEmpty
                                                      ? CadenzaColors.textSecondary
                                                      : Colors.black,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      SpringTap(
                                        pressedScale: 0.94,
                                        onTap: col.songs.isEmpty
                                            ? null
                                            : () {
                                                final list = List<SongItem>.of(col.songs)..shuffle();
                                                ctrl.playList(list, 0);
                                              },
                                        child: GlassSurface(
                                          borderRadius: 999,
                                          fallbackColor: Colors.white.withValues(alpha: 0.10),
                                          padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 10),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(Icons.shuffle_rounded, size: 16.5, color: Colors.white),
                                              SizedBox(width: 5),
                                              Text(
                                                'Shuffle',
                                                style: TextStyle(
                                                  fontFamily: _bodyFont,
                                                  fontSize: 13.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                      if (livePlaylist != null)
                                        _ActionCircleGlassButton(
                                          icon: _addingSongs ? Icons.close_rounded : Icons.add_rounded,
                                          active: _addingSongs,
                                          accent: accent,
                                          tooltip: 'Add songs',
                                          onTap: () => setState(() => _addingSongs = !_addingSongs),
                                        )
                                      else
                                        _ActionCircleGlassButton(
                                          icon: isSavedToLibrary
                                              ? Icons.library_add_check_rounded
                                              : Icons.library_add_outlined,
                                          active: isSavedToLibrary,
                                          accent: accent,
                                          tooltip: isSavedToLibrary ? 'Saved' : 'Save to library',
                                          onTap: col.songs.isEmpty
                                              ? null
                                              : () async {
                                                  final saved = await libCtrl.toggleSaveCollection(
                                                    collectionId: widget.browseId,
                                                    title: col.title,
                                                    subtitle: col.subtitle,
                                                    coverUrl: cover,
                                                    songs: col.songs,
                                                  );
                                                  ref.read(toastProvider.notifier).show(
                                                        saved
                                                            ? 'Saved "${col.title}" to Library'
                                                            : 'Removed "${col.title}" from Library',
                                                      );
                                                },
                                        ),
                                      const SizedBox(width: 7),
                                      _ActionCircleGlassButton(
                                        icon: allDownloaded
                                            ? Icons.cloud_done_rounded
                                            : Icons.download_rounded,
                                        active: allDownloaded,
                                        accent: accent,
                                        tooltip: allDownloaded ? 'Downloaded' : 'Download offline',
                                        loading: isPlaylistDownloading,
                                        progress: dlProgress,
                                        onTap: col.songs.isEmpty || isPlaylistDownloading
                                            ? null
                                            : () => _handleDownloadToggle(col.songs, allDownloaded, libCtrl),
                                      ),
                                      const SizedBox(width: 7),
                                      _ActionCircleGlassButton(
                                        icon: Icons.ios_share_rounded,
                                        accent: accent,
                                        tooltip: 'Share playlist',
                                        onTap: col.songs.isEmpty
                                            ? null
                                            : () => PlaylistShareService.showShareSheet(
                                                  context,
                                                  name: col.title,
                                                  songs: col.songs,
                                                  accent: accent,
                                                  onToast: (m) => ref.read(toastProvider.notifier).show(m),
                                                ),
                                      ),
                                      const SizedBox(width: 7),
                                      _ActionCircleGlassButton(
                                        icon: Icons.more_horiz_rounded,
                                        accent: accent,
                                        tooltip: 'More options',
                                        onTap: () => _openCollectionMenu(
                                          context,
                                          col: col,
                                          cover: cover,
                                          livePlaylist: livePlaylist,
                                          isOwnPlaylist: isOwnPlaylist,
                                          isSavedToLibrary: isSavedToLibrary,
                                          allDownloaded: allDownloaded,
                                          isPlaylistDownloading: isPlaylistDownloading,
                                          libCtrl: libCtrl,
                                          accent: accent,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),

                                if (livePlaylist != null && dupCount > 0) ...[
                                  const SizedBox(height: 12),
                                  SpringTap(
                                    pressedScale: 0.94,
                                    onTap: () async {
                                      await ref.read(libraryDbProvider).upsertCloudPlaylistLocal(
                                            id: livePlaylist.id,
                                            name: livePlaylist.name,
                                            description: livePlaylist.description,
                                            cover: livePlaylist.coverPath,
                                            isPinned: livePlaylist.isPinned,
                                            songs: dedupedPlaylistSongs,
                                          );
                                      await libCtrl.updatePlaylistMeta(
                                        livePlaylist.id,
                                        name: livePlaylist.name,
                                      );
                                      ref.read(toastProvider.notifier).show(
                                            'Cleaned $dupCount duplicate ${dupCount == 1 ? 'track' : 'tracks'}',
                                          );
                                    },
                                    child: Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFFF59E0B).withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(999),
                                        border: Border.all(
                                          color: const Color(0xFFF59E0B).withValues(alpha: 0.55),
                                        ),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(
                                            Icons.cleaning_services_rounded,
                                            size: 14.5,
                                            color: Color(0xFFFBBF24),
                                          ),
                                          const SizedBox(width: 6),
                                          Text(
                                            'Clean duplicates ($dupCount)',
                                            style: const TextStyle(
                                              fontFamily: _bodyFont,
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w800,
                                              color: Color(0xFFFBBF24),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ],

                                // Add songs panel for own playlists
                                if (livePlaylist != null && _addingSongs) ...[
                                  const SizedBox(height: 18),
                                  _buildAddSongsPanel(livePlaylist, lib, localTracks, libCtrl, accent),
                                ],
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),

                  if (col.songs.isEmpty)
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(28, 28, 28, 170),
                        child: Center(
                          child: Text(
                            livePlaylist != null
                                ? 'No songs yet — tap + to build your playlist.'
                                : 'No songs in this collection.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              fontFamily: _bodyFont,
                              color: CadenzaColors.textSecondary,
                              fontSize: 13.5,
                            ),
                          ),
                        ),
                      ),
                    )
                  else ...[
                    // Sleek Collapsible Search & Sort Bar
                    SliverToBoxAdapter(
                      child: Builder(
                        builder: (_) {
                          final showSearchField = _searchExpanded || _filterCtrl.text.isNotEmpty;

                          return Padding(
                            padding: const EdgeInsets.fromLTRB(18, 2, 18, 12),
                            child: Column(
                              children: [
                                AnimatedSize(
                                  duration: const Duration(milliseconds: 220),
                                  curve: CadenzaCurves.ios,
                                  child: showSearchField
                                      ? Padding(
                                          padding: const EdgeInsets.only(bottom: 10),
                                          child: Container(
                                            height: 40,
                                            padding: const EdgeInsets.symmetric(horizontal: 12),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withValues(alpha: 0.08),
                                              borderRadius: BorderRadius.circular(14),
                                              border: Border.all(
                                                color: Colors.white.withValues(alpha: 0.14),
                                                width: 0.9,
                                              ),
                                            ),
                                            child: Row(
                                              children: [
                                                const Icon(
                                                  Icons.search_rounded,
                                                  size: 17,
                                                  color: CadenzaColors.textSecondary,
                                                ),
                                                const SizedBox(width: 8),
                                                Expanded(
                                                  child: TextField(
                                                    controller: _filterCtrl,
                                                    focusNode: _filterFocus,
                                                    onChanged: (_) => setState(() {}),
                                                    style: const TextStyle(
                                                      fontFamily: _bodyFont,
                                                      color: Colors.white,
                                                      fontSize: 13.5,
                                                    ),
                                                    decoration: InputDecoration(
                                                      isDense: true,
                                                      contentPadding: EdgeInsets.zero,
                                                      hintText: 'Find in ${col.songs.length} tracks...',
                                                      hintStyle: const TextStyle(
                                                        fontFamily: _bodyFont,
                                                        color: CadenzaColors.textTertiary,
                                                        fontSize: 13,
                                                      ),
                                                      border: InputBorder.none,
                                                    ),
                                                  ),
                                                ),
                                                GestureDetector(
                                                  onTap: () {
                                                    _filterCtrl.clear();
                                                    _filterFocus.unfocus();
                                                    setState(() => _searchExpanded = false);
                                                  },
                                                  child: const Padding(
                                                    padding: EdgeInsets.all(4),
                                                    child: Icon(
                                                      Icons.close_rounded,
                                                      size: 16,
                                                      color: CadenzaColors.textSecondary,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        )
                                      : const SizedBox.shrink(),
                                ),
                                SizedBox(
                                  height: 32,
                                  child: ListView(
                                    scrollDirection: Axis.horizontal,
                                    children: [
                                      SpringTap(
                                        pressedScale: 0.93,
                                        onTap: () {
                                          setState(() => _searchExpanded = !showSearchField);
                                          if (!showSearchField) {
                                            Future.microtask(() => _filterFocus.requestFocus());
                                          } else {
                                            _filterCtrl.clear();
                                            _filterFocus.unfocus();
                                          }
                                        },
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 11),
                                          alignment: Alignment.center,
                                          decoration: BoxDecoration(
                                            color: showSearchField
                                                ? accent.withValues(alpha: 0.20)
                                                : Colors.white.withValues(alpha: 0.07),
                                            borderRadius: BorderRadius.circular(999),
                                            border: Border.all(
                                              color: showSearchField
                                                  ? accent.withValues(alpha: 0.75)
                                                  : Colors.white.withValues(alpha: 0.11),
                                            ),
                                          ),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.search_rounded,
                                                size: 14,
                                                color: showSearchField ? accent : CadenzaColors.textSecondary,
                                              ),
                                              const SizedBox(width: 4),
                                              Text(
                                                'Search',
                                                style: TextStyle(
                                                  fontFamily: _bodyFont,
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: showSearchField ? accent : CadenzaColors.textSecondary,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 7),
                                      for (final (k, lbl) in const [
                                        ('default', 'Default'),
                                        ('title', 'Title'),
                                        ('artist', 'Artist'),
                                        ('duration', 'Duration'),
                                      ]) ...[
                                        SpringTap(
                                          pressedScale: 0.93,
                                          onTap: () => setState(() => _sortMode = k),
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(horizontal: 12),
                                            alignment: Alignment.center,
                                            decoration: BoxDecoration(
                                              color: _sortMode == k
                                                  ? accent.withValues(alpha: 0.20)
                                                  : Colors.white.withValues(alpha: 0.06),
                                              borderRadius: BorderRadius.circular(999),
                                              border: Border.all(
                                                color: _sortMode == k
                                                    ? accent.withValues(alpha: 0.80)
                                                    : Colors.white.withValues(alpha: 0.10),
                                              ),
                                            ),
                                            child: Text(
                                              lbl,
                                              style: TextStyle(
                                                fontFamily: _bodyFont,
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w700,
                                                color: _sortMode == k ? accent : CadenzaColors.textSecondary,
                                              ),
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 7),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),

                    // Polished Track Rows
                    Builder(
                      builder: (_) {
                        final q = _filterCtrl.text.trim().toLowerCase();
                        final visibleSongs = col.songs.where((s) {
                          if (q.isEmpty) return true;
                          return s.title.toLowerCase().contains(q) || s.artist.toLowerCase().contains(q);
                        }).toList();
                        if (_sortMode == 'title') {
                          visibleSongs.sort((a, b) => a.title.toLowerCase().compareTo(b.title.toLowerCase()));
                        } else if (_sortMode == 'artist') {
                          visibleSongs.sort((a, b) => a.artist.toLowerCase().compareTo(b.artist.toLowerCase()));
                        } else if (_sortMode == 'duration') {
                          visibleSongs.sort((a, b) => (b.durationSecs ?? 0).compareTo(a.durationSecs ?? 0));
                        }

                        if (visibleSongs.isEmpty) {
                          return SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(24, 32, 24, 48),
                              child: Center(
                                child: Text(
                                  'No tracks matching "${_filterCtrl.text.trim()}"',
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontFamily: _bodyFont,
                                    color: CadenzaColors.textSecondary,
                                    fontSize: 13.5,
                                  ),
                                ),
                              ),
                            ),
                          );
                        }

                        return SliverList.builder(
                          itemCount: visibleSongs.length,
                          itemBuilder: (context, i) {
                            final s = visibleSongs[i];
                            final active = s.id == playingId;
                            final isDownloading = downloadingIds.contains(s.id);
                            final isDownloaded = downloadedIds.contains(s.id);

                            return RepaintBoundary(
                              child: FadeTransition(
                                opacity: listAnim,
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
                                child: SpringTap(
                                  pressedScale: 0.975,
                                  onTap: () => ctrl.playList(visibleSongs, i),
                                  child: GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onLongPress: () => showSongContextSheet(context, ref, s),
                                    child: AnimatedContainer(
                                      duration: const Duration(milliseconds: 200),
                                      padding: const EdgeInsets.fromLTRB(8, 7, 4, 7),
                                      decoration: BoxDecoration(
                                        color: active
                                            ? accent.withValues(alpha: 0.11)
                                            : Colors.transparent,
                                        borderRadius: BorderRadius.circular(14),
                                        border: active
                                            ? Border.all(
                                                color: accent.withValues(alpha: 0.24),
                                                width: 0.8,
                                              )
                                            : null,
                                      ),
                                      child: Row(
                                        children: [
                                          ClipRRect(
                                            borderRadius: BorderRadius.circular(10),
                                            child: Container(
                                              width: 48,
                                              height: 48,
                                              decoration: BoxDecoration(
                                                color: CadenzaColors.surfaceElevated,
                                                border: Border.all(
                                                  color: Colors.white.withValues(alpha: 0.08),
                                                  width: 0.6,
                                                ),
                                              ),
                                              child: Stack(
                                                fit: StackFit.expand,
                                                children: [
                                                  if (s.thumbnail.isNotEmpty)
                                                    CachedNetworkImage(
                                                      imageUrl: s.thumbnail,
                                                      fit: BoxFit.cover,
                                                      memCacheWidth: 144,
                                                      memCacheHeight: 144,
                                                    )
                                                  else
                                                    const Icon(
                                                      Icons.music_note_rounded,
                                                      size: 20,
                                                      color: CadenzaColors.textTertiary,
                                                    ),
                                                  if (active)
                                                    Container(
                                                      color: Colors.black.withValues(alpha: 0.50),
                                                      alignment: Alignment.center,
                                                      child: PlayingBarsIcon(
                                                        playing: isPlaying,
                                                        color: accent,
                                                        size: 16,
                                                      ),
                                                    ),
                                                ],
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 12),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment: CrossAxisAlignment.start,
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Row(
                                                  children: [
                                                    Expanded(
                                                      child: Text(
                                                        s.title,
                                                        maxLines: 1,
                                                        softWrap: false,
                                                        overflow: TextOverflow.fade,
                                                        style: TextStyle(
                                                          fontFamily: _bodyFont,
                                                          fontSize: 14.5,
                                                          fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                                                          color: active ? accent : CadenzaColors.text,
                                                          letterSpacing: -0.1,
                                                        ),
                                                      ),
                                                    ),
                                                    if (s.isLocal)
                                                      Container(
                                                        margin: const EdgeInsets.only(left: 6),
                                                        padding: const EdgeInsets.symmetric(
                                                          horizontal: 5.5,
                                                          vertical: 1.5,
                                                        ),
                                                        decoration: BoxDecoration(
                                                          color: accent.withValues(alpha: 0.16),
                                                          borderRadius: BorderRadius.circular(5),
                                                          border: Border.all(
                                                            color: accent.withValues(alpha: 0.35),
                                                            width: 0.6,
                                                          ),
                                                        ),
                                                        child: Text(
                                                          'LOCAL',
                                                          style: TextStyle(
                                                            fontFamily: _bodyFont,
                                                            fontSize: 8.5,
                                                            fontWeight: FontWeight.w800,
                                                            letterSpacing: 0.4,
                                                            color: accent,
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                                const SizedBox(height: 3),
                                                Row(
                                                  children: [
                                                    if (isDownloading) ...[
                                                      SizedBox(
                                                        width: 11,
                                                        height: 11,
                                                        child: CircularProgressIndicator(
                                                          strokeWidth: 1.7,
                                                          color: accent,
                                                        ),
                                                      ),
                                                      const SizedBox(width: 6),
                                                    ] else if (isDownloaded) ...[
                                                      Icon(
                                                        Icons.arrow_circle_down_rounded,
                                                        size: 13.5,
                                                        color: accent,
                                                      ),
                                                      const SizedBox(width: 5),
                                                    ],
                                                    Expanded(
                                                      child: Text(
                                                        s.artist,
                                                        maxLines: 1,
                                                        softWrap: false,
                                                        overflow: TextOverflow.fade,
                                                        style: const TextStyle(
                                                          fontFamily: _bodyFont,
                                                          color: CadenzaColors.textSecondary,
                                                          fontSize: 12.5,
                                                          fontWeight: FontWeight.w500,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                          ),
                                          const SizedBox(width: 6),
                                          if (s.formattedDuration.isNotEmpty)
                                            Padding(
                                              padding: const EdgeInsets.only(right: 2),
                                              child: Text(
                                                s.formattedDuration,
                                                style: const TextStyle(
                                                  fontFamily: _bodyFont,
                                                  color: CadenzaColors.textTertiary,
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w600,
                                                  fontFeatures: [FontFeature.tabularFigures()],
                                                ),
                                              ),
                                            ),
                                          if (livePlaylist != null)
                                            IconButton(
                                              visualDensity: VisualDensity.compact,
                                              padding: const EdgeInsets.all(6),
                                              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                              icon: const Icon(
                                                Icons.remove_circle_outline_rounded,
                                                size: 17.5,
                                                color: CadenzaColors.textTertiary,
                                              ),
                                              onPressed: () {
                                                libCtrl.removeSongFromPlaylist(livePlaylist.id, s.id);
                                                ref.read(toastProvider.notifier).show('Removed "${s.title}"');
                                              },
                                            ),
                                          IconButton(
                                            visualDensity: VisualDensity.compact,
                                            padding: const EdgeInsets.all(6),
                                            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
                                            icon: const Icon(
                                              Icons.more_horiz_rounded,
                                              size: 19,
                                              color: CadenzaColors.textSecondary,
                                            ),
                                            onPressed: () => showSongContextSheet(context, ref, s),
                                          ),
                                        ],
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
                  ],
                  const SliverPadding(padding: EdgeInsets.only(bottom: 170)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildAtmosphericBackdrop({
    required String cover,
    required Color washColor,
    required Color baseBg,
    required bool blurOn,
  }) {
    Widget? coverImage;
    if (cover.isNotEmpty && cover.startsWith('http')) {
      coverImage = CachedNetworkImage(
        imageUrl: cover,
        fit: BoxFit.cover,
        memCacheWidth: 160,
        memCacheHeight: 160,
      );
    } else if (cover.isNotEmpty && File(cover).existsSync()) {
      coverImage = Image.file(
        File(cover),
        fit: BoxFit.cover,
        cacheWidth: 160,
        cacheHeight: 160,
      );
    }

    return Stack(
      fit: StackFit.expand,
      children: [
        // Top blurred cover wash
        if (coverImage != null)
          Align(
            alignment: Alignment.topCenter,
            child: RepaintBoundary(
              child: SizedBox(
                height: 430,
                width: double.infinity,
                child: ShaderMask(
                  shaderCallback: (rect) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    stops: [0.0, 0.45, 0.85, 1.0],
                    colors: [
                      Color(0x99FFFFFF),
                      Color(0x55FFFFFF),
                      Color(0x14FFFFFF),
                      Colors.transparent,
                    ],
                  ).createShader(rect),
                  blendMode: BlendMode.dstIn,
                  child: blurOn
                      ? ImageFiltered(
                          imageFilter: ImageFilter.blur(sigmaX: 22, sigmaY: 22),
                          child: Transform.scale(
                            scale: 1.18,
                            child: coverImage,
                          ),
                        )
                      : coverImage,
                ),
              ),
            ),
          ),

        // Dynamic cover-accent gradient dissolve
        AnimatedContainer(
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOut,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              stops: const [0.0, 0.34, 0.62, 1.0],
              colors: [
                washColor.withValues(alpha: 0.34),
                washColor.withValues(alpha: 0.14),
                baseBg.withValues(alpha: 0.88),
                baseBg,
              ],
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _handleDownloadToggle(
    List<SongItem> songs,
    bool allDownloaded,
    LibraryController libCtrl,
  ) async {
    if (allDownloaded) {
      final n = await libCtrl.removePlaylistDownloads(songs);
      ref.read(toastProvider.notifier).show(
            'Removed $n offline ${n == 1 ? 'download' : 'downloads'}',
          );
    } else {
      ref.read(toastProvider.notifier).show(
            'Downloading to Cadenza Downloaded Songs...',
          );
      final n = await libCtrl.downloadPlaylist(songs);
      ref.read(toastProvider.notifier).show(
            n > 0
                ? 'Downloaded $n ${n == 1 ? 'song' : 'songs'} offline!'
                : 'Could not download tracks right now',
            isError: n == 0,
          );
    }
  }

  Widget _buildCoverWidget(String cover, String title, Color accent) {
    if (cover.isNotEmpty && !cover.startsWith('http') && File(cover).existsSync()) {
      return Image.file(File(cover), fit: BoxFit.cover, cacheWidth: 540);
    }
    if (cover.isNotEmpty && cover.startsWith('http')) {
      return CachedNetworkImage(
        imageUrl: cover,
        fit: BoxFit.cover,
        memCacheWidth: 540,
        memCacheHeight: 540,
      );
    }
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF4C3378), Color(0xFF1F1633)],
        ),
      ),
      alignment: Alignment.center,
      child: CadenzaMark(size: 56, arcColor: accent),
    );
  }

  /// Desktop-matched "Add songs to playlist" card: instant suggestions from Recent, Liked & Local
  /// plus live filtering and YouTube Music search!
  Widget _buildAddSongsPanel(
    UserPlaylist playlist,
    LibraryState lib,
    List<SongItem> localTracks,
    LibraryController libCtrl,
    Color accent,
  ) {
    final existingIds = playlist.songs.map((s) => s.id).toSet();
    final q = _addQueryCtrl.text.trim().toLowerCase();

    final seen = <String>{...existingIds};
    final pool = <SongItem>[];
    for (final list in [lib.recent, lib.likedSongs, localTracks]) {
      for (final s in list) {
        if (s.id.isNotEmpty && seen.add(s.id)) {
          if (q.isEmpty ||
              s.title.toLowerCase().contains(q) ||
              s.artist.toLowerCase().contains(q)) {
            pool.add(s);
          }
        }
      }
    }

    final displaySongs = <SongItem>[
      ...pool.take(8),
      if (q.isNotEmpty)
        for (final yt in _ytHits)
          if (seen.add(yt.id)) yt,
    ];

    return GlassSurface(
      borderRadius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Text(
                'Add songs to playlist',
                style: TextStyle(
                  fontFamily: _displayFont,
                  fontSize: 15,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              Spacer(),
              Text(
                'Recent, liked & local',
                style: TextStyle(
                  fontFamily: _bodyFont,
                  fontSize: 11,
                  color: CadenzaColors.textSecondary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
            ),
            child: Row(
              children: [
                const Icon(Icons.search_rounded, size: 17, color: CadenzaColors.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _addQueryCtrl,
                    style: const TextStyle(
                      fontFamily: _bodyFont,
                      color: Colors.white,
                      fontSize: 13.5,
                    ),
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
                      hintText: 'Search your recent, liked, or YouTube...',
                      hintStyle: TextStyle(
                        fontFamily: _bodyFont,
                        color: CadenzaColors.textTertiary,
                        fontSize: 13,
                      ),
                      border: InputBorder.none,
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: _searchYtToAdd,
                  ),
                ),
                if (_searchingYt)
                  const SizedBox(
                    width: 15,
                    height: 15,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                  )
                else if (_addQueryCtrl.text.isNotEmpty)
                  GestureDetector(
                    onTap: () => _searchYtToAdd(_addQueryCtrl.text),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: Text(
                        'Search',
                        style: TextStyle(
                          fontFamily: _bodyFont,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          color: Colors.white,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (displaySongs.isEmpty)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Center(
                child: Text(
                  'Play or like songs — or press Search to find tracks on YouTube Music.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: _bodyFont,
                    fontSize: 12,
                    color: CadenzaColors.textSecondary,
                  ),
                ),
              ),
            )
          else
            for (final s in displaySongs.take(8))
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 5),
                child: Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(8),
                      child: SizedBox(
                        width: 40,
                        height: 40,
                        child: s.thumbnail.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: s.thumbnail,
                                fit: BoxFit.cover,
                                memCacheWidth: 120,
                                memCacheHeight: 120,
                              )
                            : Container(color: CadenzaColors.surfaceElevated),
                      ),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.title,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: const TextStyle(
                              fontFamily: _bodyFont,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                          Text(
                            s.artist,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: const TextStyle(
                              fontFamily: _bodyFont,
                              fontSize: 11.5,
                              color: CadenzaColors.textSecondary,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    SpringTap(
                      pressedScale: 0.92,
                      onTap: () async {
                        await libCtrl.addSongToPlaylist(playlist.id, s);
                        ref.read(toastProvider.notifier).show('Added "${s.title}"');
                      },
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                        ),
                        child: const Text(
                          '+ Add',
                          style: TextStyle(
                            fontFamily: _bodyFont,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  void _openCollectionMenu(
    BuildContext context, {
    required CollectionData col,
    required String cover,
    required UserPlaylist? livePlaylist,
    required bool isOwnPlaylist,
    required bool isSavedToLibrary,
    required bool allDownloaded,
    required bool isPlaylistDownloading,
    required LibraryController libCtrl,
    required Color accent,
  }) {
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => RepaintBoundary(
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: GlassSurface(
            borderRadius: 24,
            isModal: true,
            padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (livePlaylist != null) ...[
                ListTile(
                  leading: const Icon(Icons.edit_outlined),
                  title: const Text(
                    'Edit playlist',
                    style: TextStyle(fontFamily: _bodyFont, fontWeight: FontWeight.w700),
                  ),
                  subtitle: const Text(
                    'Name, description & cover photo',
                    style: TextStyle(
                      fontFamily: _bodyFont,
                      fontSize: 12,
                      color: CadenzaColors.textSecondary,
                    ),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _openEditPlaylistModal(context, livePlaylist, libCtrl);
                  },
                ),
                ListTile(
                  leading: const Icon(Icons.add_rounded),
                  title: const Text(
                    'Add songs',
                    style: TextStyle(fontFamily: _bodyFont, fontWeight: FontWeight.w700),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    setState(() => _addingSongs = true);
                  },
                ),
                ListTile(
                  leading: Icon(livePlaylist.isPinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
                  title: Text(
                    livePlaylist.isPinned ? 'Unpin playlist' : 'Pin to top',
                    style: const TextStyle(fontFamily: _bodyFont, fontWeight: FontWeight.w700),
                  ),
                  onTap: () {
                    libCtrl.updatePlaylistMeta(livePlaylist.id, isPinned: !livePlaylist.isPinned);
                    Navigator.of(ctx).pop();
                  },
                ),
              ],
              if (!isOwnPlaylist && col.songs.isNotEmpty)
                ListTile(
                  leading: Icon(
                    isSavedToLibrary ? Icons.library_add_check_rounded : Icons.library_add_outlined,
                    color: isSavedToLibrary ? accent : Colors.white,
                  ),
                  title: Text(
                    isSavedToLibrary ? 'Remove from Library' : 'Save to Library',
                    style: const TextStyle(fontFamily: _bodyFont, fontWeight: FontWeight.w700),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    final saved = await libCtrl.toggleSaveCollection(
                      collectionId: widget.browseId,
                      title: col.title,
                      subtitle: col.subtitle,
                      coverUrl: cover,
                      songs: col.songs,
                    );
                    ref.read(toastProvider.notifier).show(
                          saved
                              ? 'Saved "${col.title}" to Library'
                              : 'Removed "${col.title}" from Library',
                        );
                  },
                ),
              if (col.songs.isNotEmpty && !isPlaylistDownloading)
                ListTile(
                  leading: Icon(
                    allDownloaded ? Icons.cloud_done_rounded : Icons.download_rounded,
                    color: allDownloaded ? accent : Colors.white,
                  ),
                  title: Text(
                    allDownloaded ? 'Remove offline downloads' : 'Download all offline',
                    style: const TextStyle(fontFamily: _bodyFont, fontWeight: FontWeight.w700),
                  ),
                  onTap: () {
                    Navigator.of(ctx).pop();
                    _handleDownloadToggle(col.songs, allDownloaded, libCtrl);
                  },
                ),
              ListTile(
                leading: const Icon(Icons.ios_share_rounded),
                title: const Text(
                  'Share link',
                  style: TextStyle(fontFamily: _bodyFont, fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Copy shareable link to clipboard',
                  style: TextStyle(
                    fontFamily: _bodyFont,
                    fontSize: 12,
                    color: CadenzaColors.textSecondary,
                  ),
                ),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _shareCollection(col, livePlaylist);
                },
              ),
              if (livePlaylist != null)
                ListTile(
                  leading: const Icon(Icons.delete_outline_rounded, color: CadenzaColors.coral),
                  title: const Text(
                    'Delete playlist',
                    style: TextStyle(
                      fontFamily: _bodyFont,
                      color: CadenzaColors.coral,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  onTap: () async {
                    Navigator.of(ctx).pop();
                    await libCtrl.deletePlaylist(livePlaylist.id);
                    ref.read(toastProvider.notifier).show('Deleted "${livePlaylist.name}"');
                    if (mounted) Navigator.of(this.context).pop();
                  },
                ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  /// Desktop-matched "Edit playlist" Liquid Glass modal (Upload photo + Name + Description + Save changes).
  void _openEditPlaylistModal(BuildContext context, UserPlaylist pl, LibraryController libCtrl) {
    final nameCtrl = TextEditingController(text: pl.name);
    final descCtrl = TextEditingController(text: pl.description ?? '');
    String? coverPath = pl.coverPath;

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final liveTitle = nameCtrl.text.trim().isEmpty ? 'Untitled playlist' : nameCtrl.text.trim();
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          return RepaintBoundary(
            child: Padding(
              padding: EdgeInsets.fromLTRB(12, 0, 12, bottomInset + 14),
              child: GlassSurface(
                borderRadius: 26,
                isModal: true,
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        width: 34,
                        height: 34,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.10),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                        ),
                        child: const Icon(Icons.edit_outlined, size: 18, color: Colors.white),
                      ),
                      const SizedBox(width: 11),
                      const Text(
                        'Edit playlist',
                        style: TextStyle(
                          fontFamily: _displayFont,
                          fontSize: 19,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () => Navigator.of(ctx).pop(),
                        child: Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            size: 17,
                            color: CadenzaColors.textSecondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.05),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(
                            width: 92,
                            height: 92,
                            child: (coverPath != null &&
                                    coverPath!.isNotEmpty &&
                                    !coverPath!.startsWith('http') &&
                                    File(coverPath!).existsSync())
                                ? Image.file(File(coverPath!), fit: BoxFit.cover, cacheWidth: 240)
                                : (coverPath != null && coverPath!.startsWith('http'))
                                    ? CachedNetworkImage(
                                        imageUrl: coverPath!,
                                        fit: BoxFit.cover,
                                        memCacheWidth: 240,
                                        memCacheHeight: 240,
                                      )
                                    : Container(
                                        decoration: const BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topLeft,
                                            end: Alignment.bottomRight,
                                            colors: [Color(0xFF4E2D8C), Color(0xFF1D1333)],
                                          ),
                                        ),
                                        padding: const EdgeInsets.all(9),
                                        alignment: Alignment.bottomLeft,
                                        child: Text(
                                          liveTitle,
                                          maxLines: 2,
                                          overflow: TextOverflow.fade,
                                          style: const TextStyle(
                                            fontFamily: _displayFont,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w800,
                                            color: Colors.white,
                                          ),
                                        ),
                                      ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                liveTitle,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(
                                  fontFamily: _displayFont,
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Adapts automatically to your playlist artwork',
                                style: TextStyle(
                                  fontFamily: _bodyFont,
                                  fontSize: 12,
                                  color: CadenzaColors.textSecondary,
                                  height: 1.3,
                                ),
                              ),
                              const SizedBox(height: 10),
                              SpringTap(
                                pressedScale: 0.94,
                                onTap: () async {
                                  final picked = await FilePicker.platform.pickFiles(
                                    type: FileType.custom,
                                    allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
                                  );
                                  final p = picked?.files.single.path;
                                  if (p != null && p.isNotEmpty) {
                                    setSheetState(() => coverPath = p);
                                  }
                                },
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.album_outlined, size: 15, color: Colors.white),
                                      SizedBox(width: 6),
                                      Text(
                                        'Upload photo',
                                        style: TextStyle(
                                          fontFamily: _bodyFont,
                                          fontSize: 12.5,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  const Text(
                    'PLAYLIST NAME',
                    style: TextStyle(
                      fontFamily: _bodyFont,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                      color: CadenzaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                    ),
                    child: TextField(
                      controller: nameCtrl,
                      style: const TextStyle(
                        fontFamily: _bodyFont,
                        color: Colors.white,
                        fontSize: 14.5,
                      ),
                      decoration: const InputDecoration(border: InputBorder.none),
                      onChanged: (_) => setSheetState(() {}),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text(
                    'DESCRIPTION',
                    style: TextStyle(
                      fontFamily: _bodyFont,
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                      color: CadenzaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.06),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                    ),
                    child: TextField(
                      controller: descCtrl,
                      style: const TextStyle(
                        fontFamily: _bodyFont,
                        color: Colors.white,
                        fontSize: 14,
                      ),
                      decoration: const InputDecoration(
                        hintText: 'Optional mood, vibe, or notes',
                        hintStyle: TextStyle(
                          fontFamily: _bodyFont,
                          color: CadenzaColors.textTertiary,
                          fontSize: 13.5,
                        ),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      SpringTap(
                        pressedScale: 0.94,
                        onTap: () => Navigator.of(ctx).pop(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(13),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(
                              fontFamily: _bodyFont,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SpringTap(
                          pressedScale: 0.96,
                          onTap: nameCtrl.text.trim().isEmpty
                              ? null
                              : () async {
                                  await libCtrl.updatePlaylistMeta(
                                    pl.id,
                                    name: nameCtrl.text.trim(),
                                    description: descCtrl.text.trim(),
                                    coverPath: coverPath,
                                  );
                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                  ref.read(toastProvider.notifier).show('Playlist updated');
                                },
                          child: Container(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: const Text(
                              'Save changes',
                              style: TextStyle(
                                fontFamily: _bodyFont,
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: Colors.black,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
            ),
          );
        },
      ),
    );
  }

  Widget _loadingView(
    BuildContext context,
    Color accent,
    String effectiveHeroTag,
    Animation<double> headerAnim,
    bool blurOn,
  ) {
    final eyebrow = widget.browseId.startsWith('daily-mix-')
        ? 'DAILY MIX'
        : widget.userPlaylistId != null
            ? 'PLAYLIST'
            : widget.browseId.startsWith('MPRE')
                ? 'ALBUM'
                : 'COLLECTION';
    return CustomScrollView(
      physics: const NeverScrollableScrollPhysics(),
      slivers: [
        SliverAppBar(
          backgroundColor: Colors.transparent,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          pinned: true,
          centerTitle: true,
          toolbarHeight: 58,
          leadingWidth: 64,
          leading: Center(
            child: _FrostedCircleButton(
              icon: Icons.arrow_back_ios_new_rounded,
              iconSize: 17,
              blurOn: _routeSettled && blurOn,
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
        ),
        SliverToBoxAdapter(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(22, 8, 22, 18),
            child: Column(
              children: [
                Hero(
                  tag: effectiveHeroTag,
                  child: Container(
                    width: 210,
                    height: 210,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                        width: 0.9,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.50),
                          blurRadius: 28,
                          offset: const Offset(0, 14),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(19),
                      child: widget.initialThumb.isNotEmpty
                          ? CachedNetworkImage(
                              imageUrl: widget.initialThumb,
                              fit: BoxFit.cover,
                              memCacheWidth: 540,
                              memCacheHeight: 540,
                            )
                          : Container(
                              color: CadenzaColors.surfaceElevated,
                              alignment: Alignment.center,
                              child: CadenzaMark(size: 56, arcColor: accent),
                            ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                FadeTransition(
                  opacity: headerAnim,
                  child: Column(
                    children: [
                      Text(
                        eyebrow,
                        style: TextStyle(
                          fontFamily: _bodyFont,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 1.5,
                          color: accent.withValues(alpha: 0.90),
                        ),
                      ),
                      const SizedBox(height: 5),
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 6),
                        child: Text(
                          widget.initialTitle,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(
                            fontFamily: _displayFont,
                            fontSize: 26,
                            fontWeight: FontWeight.w800,
                            color: CadenzaColors.text,
                            letterSpacing: -0.5,
                            height: 1.15,
                          ),
                        ),
                      ),
                      if (widget.initialSubtitle != null && widget.initialSubtitle!.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(
                          widget.initialSubtitle!,
                          textAlign: TextAlign.center,
                          maxLines: 2,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(
                            fontFamily: _bodyFont,
                            fontSize: 13,
                            fontWeight: FontWeight.w500,
                            color: CadenzaColors.textSecondary,
                            height: 1.32,
                          ),
                        ),
                      ],
                      const SizedBox(height: 20),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Container(
                            width: 96,
                            height: 42,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            width: 102,
                            height: 42,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.07),
                              borderRadius: BorderRadius.circular(999),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            width: 42,
                            height: 42,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.07),
                              shape: BoxShape.circle,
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
        SliverPadding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          sliver: SliverList.builder(
            itemCount: 6,
            itemBuilder: (_, i) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Row(
                children: [
                  Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(10),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          height: 12,
                          width: i.isEven ? 170 : 140,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.09),
                            borderRadius: BorderRadius.circular(6),
                          ),
                        ),
                        const SizedBox(height: 7),
                        Container(
                          height: 10,
                          width: 100,
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.05),
                            borderRadius: BorderRadius.circular(5),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _errorView(BuildContext context, String err, Color accent, bool blurOn) => SafeArea(
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              child: Row(
                children: [
                  _FrostedCircleButton(
                    icon: Icons.arrow_back_ios_new_rounded,
                    iconSize: 17,
                    blurOn: _routeSettled && blurOn,
                    onTap: () => Navigator.of(context).maybePop(),
                  ),
                ],
              ),
            ),
            Expanded(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        'Could not load "${widget.initialTitle}"',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontFamily: _displayFont,
                          fontSize: 17,
                          fontWeight: FontWeight.w700,
                          color: CadenzaColors.text,
                        ),
                      ),
                      const SizedBox(height: 14),
                      FilledButton(
                        onPressed: () => ref.invalidate(collectionProvider(widget.browseId)),
                        style: FilledButton.styleFrom(
                          backgroundColor: accent,
                          foregroundColor: Colors.black,
                          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                          shape: const StadiumBorder(),
                        ),
                        child: const Text(
                          'Retry',
                          style: TextStyle(fontFamily: _bodyFont, fontWeight: FontWeight.w800),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      );
}

class _FrostedCircleButton extends StatelessWidget {
  final IconData icon;
  final double iconSize;
  final bool blurOn;
  final VoidCallback onTap;

  const _FrostedCircleButton({
    required this.icon,
    required this.iconSize,
    required this.blurOn,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final inner = Container(
      width: 40,
      height: 40,
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.34),
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.18),
          width: 0.9,
        ),
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: Colors.white),
    );

    return RepaintBoundary(
      child: SpringTap(
        pressedScale: 0.90,
        onTap: onTap,
        child: ClipOval(
          child: blurOn
              ? BackdropFilter(
                  filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                  child: inner,
                )
              : inner,
        ),
      ),
    );
  }
}

class _ActionCircleGlassButton extends StatelessWidget {
  final IconData icon;
  final Color accent;
  final bool active;
  final bool loading;
  final double progress;
  final String? tooltip;
  final VoidCallback? onTap;

  const _ActionCircleGlassButton({
    required this.icon,
    required this.accent,
    this.active = false,
    this.loading = false,
    this.progress = 0.0,
    this.tooltip,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final btn = SpringTap(
      pressedScale: 0.92,
      onTap: onTap,
      child: GlassSurface(
        borderRadius: 999,
        fallbackColor: active
            ? accent.withValues(alpha: 0.18)
            : Colors.white.withValues(alpha: 0.09),
        padding: EdgeInsets.zero,
        child: SizedBox(
          width: 42,
          height: 42,
          child: Center(
            child: loading
                ? SizedBox(
                    width: 19,
                    height: 19,
                    child: CircularProgressIndicator(
                      value: progress > 0.02 ? progress : null,
                      strokeWidth: 2.2,
                      color: accent,
                      backgroundColor: Colors.white.withValues(alpha: 0.16),
                    ),
                  )
                : Icon(
                    icon,
                    size: 19,
                    color: active ? accent : Colors.white,
                  ),
          ),
        ),
      ),
    );

    if (tooltip != null) {
      return Tooltip(message: tooltip!, child: btn);
    }
    return btn;
  }
}
