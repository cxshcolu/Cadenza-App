import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/player_provider.dart';
import '../providers/toast_provider.dart';
import '../services/innertube_service.dart';
import '../services/library_db.dart';
import '../services/local_music_service.dart';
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
  late bool _addingSongs;
  final TextEditingController _addQueryCtrl = TextEditingController();
  List<SongItem> _ytHits = const [];
  bool _searchingYt = false;

  @override
  void initState() {
    super.initState();
    _addingSongs = widget.openAddInitially;
  }

  @override
  void dispose() {
    _addQueryCtrl.dispose();
    super.dispose();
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
            : '${livePlaylist.songs.length} ${livePlaylist.songs.length == 1 ? 'song' : 'songs'} in your library',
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
      curve: const Interval(0.26, 0.82, curve: CadenzaCurves.ios),
    );
    final listAnim = CurvedAnimation(
      parent: anim,
      curve: const Interval(0.40, 1.0, curve: CadenzaCurves.ios),
    );

    final effectiveHeroTag = widget.heroTag ?? 'collection-art-${widget.browseId}';
    final backdropThumb = (livePlaylist?.coverPath != null && livePlaylist!.coverPath!.startsWith('http'))
        ? livePlaylist.coverPath!
        : (livePlaylist != null && livePlaylist.songs.isNotEmpty && livePlaylist.songs.first.thumbnail.isNotEmpty)
            ? livePlaylist.songs.first.thumbnail
            : widget.initialThumb;

    final useLiquid = ref.watch(themeSettingsProvider.select((t) => t.liquidGlass));
    final liquidS = ref.watch(themeSettingsProvider.select((t) => t.liquidStrength)).clamp(0.2, 1.0);
    final blurOn = ref.watch(themeSettingsProvider.select((t) => t.blurEnabled));

    final Widget artworkAura = backdropThumb.isNotEmpty && backdropThumb.startsWith('http')
        ? Align(
            alignment: Alignment.topCenter,
            child: SizedBox(
              height: 360,
              width: double.infinity,
              child: ShaderMask(
                shaderCallback: (rect) => const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0x44FFFFFF), Colors.transparent],
                ).createShader(rect),
                blendMode: BlendMode.dstIn,
                child: CachedNetworkImage(
                  imageUrl: backdropThumb,
                  fit: BoxFit.cover,
                  memCacheWidth: 160,
                ),
              ),
            ),
          )
        : const SizedBox.expand();

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Stack(
        fit: StackFit.expand,
        children: [
          FadeTransition(
            opacity: bgAnim,
            child: useLiquid
                ? GlassContainer(
                    useOwnLayer: true,
                    quality: blurOn ? GlassQuality.premium : GlassQuality.standard,
                    shape: const LiquidRoundedSuperellipse(borderRadius: 0),
                    settings: LiquidGlassSettings(
                      glassColor: const Color(0xFF0C0F18).withValues(alpha: 0.34 + 0.14 * (1.0 - liquidS)),
                      thickness: 14.0 + 8.0 * liquidS,
                      blur: blurOn ? (12.0 + 8.0 * liquidS) : 0.0,
                      refractiveIndex: 1.18 + 0.08 * liquidS,
                      chromaticAberration: 0.008,
                      lightIntensity: 0.25,
                      fresnelStrength: 0.30,
                      rimLight: 0.0,
                      saturation: 1.25 + 0.15 * liquidS,
                      glowIntensity: 0.20,
                      bodyMode: GlassBodyMode.clear,
                    ),
                    child: artworkAura,
                  )
                : DecoratedBox(
                    decoration: const BoxDecoration(color: CadenzaColors.bg),
                    child: artworkAura,
                  ),
          ),

          asyncData.when(
            loading: () => _loadingView(context, accent, effectiveHeroTag, headerAnim),
            error: (e, _) => _errorView(context, e.toString(), accent),
            data: (col) {
              final cover = col.thumbnail.isNotEmpty ? col.thumbnail : widget.initialThumb;
              final downloadedCount = col.songs.where((s) => downloadedIds.contains(s.id)).length;
              final allDownloaded = col.songs.isNotEmpty && downloadedCount == col.songs.length;
              final isPlaylistDownloading = col.songs.any((s) => downloadingIds.contains(s.id));
              final dlProgress = col.songs.isNotEmpty ? (downloadedCount / col.songs.length).clamp(0.0, 1.0) : 0.0;

              return CustomScrollView(
                physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
                slivers: [
                  SliverAppBar(
                    backgroundColor: Colors.transparent,
                    elevation: 0,
                    pinned: true,
                    leading: FadeTransition(
                      opacity: headerAnim,
                      child: Padding(
                        padding: const EdgeInsets.only(left: 8),
                        child: SpringTap(
                          pressedScale: 0.90,
                          onTap: () => Navigator.of(context).pop(),
                          child: Container(
                            margin: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.12),
                              shape: BoxShape.circle,
                              border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                            ),
                            child: const Icon(Icons.arrow_back_ios_new_rounded, size: 17, color: Colors.white),
                          ),
                        ),
                      ),
                    ),
                    actions: [
                      if (livePlaylist != null)
                        FadeTransition(
                          opacity: headerAnim,
                          child: Padding(
                            padding: const EdgeInsets.only(right: 12),
                            child: SpringTap(
                              pressedScale: 0.90,
                              onTap: () => _openPlaylistMenu(context, livePlaylist, libCtrl),
                              child: Container(
                                width: 40,
                                height: 40,
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.12),
                                  shape: BoxShape.circle,
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                                ),
                                child: const Icon(Icons.more_horiz_rounded, size: 20, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 6, 24, 20),
                      child: Column(
                        children: [
                          Hero(
                            tag: effectiveHeroTag,
                            flightShuttleBuilder: (ctx, flightAnim, dir, fromCtx, toCtx) {
                              return Material(
                                type: MaterialType.transparency,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(18),
                                  child: toCtx.widget,
                                ),
                              );
                            },
                            child: Container(
                              width: 210,
                              height: 210,
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(18),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.45),
                                    blurRadius: 28,
                                    offset: const Offset(0, 14),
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
                                      borderRadius: 18,
                                    )
                                  : ClipRRect(
                                      borderRadius: BorderRadius.circular(18),
                                      child: _buildCoverWidget(cover, col.title, accent),
                                    ),
                            ),
                          ),
                          const SizedBox(height: 16),

                          AnimatedBuilder(
                            animation: headerAnim,
                            builder: (_, child) => Opacity(
                              opacity: headerAnim.value,
                              child: Transform.translate(
                                offset: Offset(0, 18 * (1.0 - headerAnim.value)),
                                child: child,
                              ),
                            ),
                            child: Column(
                              children: [
                                Text(
                                  isOwnPlaylist ? 'PLAYLIST' : 'COLLECTION',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.2,
                                    color: CadenzaColors.textSecondary,
                                  ),
                                ),
                                const SizedBox(height: 4),
                                Text(
                                  col.title,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    fontSize: 24,
                                    fontWeight: FontWeight.w800,
                                    color: CadenzaColors.text,
                                    letterSpacing: -0.4,
                                  ),
                                ),
                                if (col.subtitle.isNotEmpty) ...[
                                  const SizedBox(height: 4),
                                  Text(
                                    col.subtitle,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      fontSize: 13,
                                      color: CadenzaColors.textSecondary,
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 18),
                                Wrap(
                                  alignment: WrapAlignment.center,
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    SpringTap(
                                      pressedScale: 0.94,
                                      onTap: col.songs.isEmpty
                                          ? null
                                          : () => ctrl.playList(col.songs, 0),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                                        decoration: BoxDecoration(
                                          color: col.songs.isEmpty
                                              ? Colors.white.withValues(alpha: 0.14)
                                              : accent,
                                          borderRadius: BorderRadius.circular(18),
                                          boxShadow: col.songs.isEmpty
                                              ? null
                                              : [
                                                  BoxShadow(
                                                    color: accent.withValues(alpha: 0.32),
                                                    blurRadius: 16,
                                                    offset: const Offset(0, 6),
                                                  ),
                                                ],
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.play_arrow_rounded,
                                              color: col.songs.isEmpty ? CadenzaColors.textSecondary : Colors.black,
                                              size: 22,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              'Play',
                                              style: TextStyle(
                                                fontWeight: FontWeight.w800,
                                                color: col.songs.isEmpty ? CadenzaColors.textSecondary : Colors.black,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    SpringTap(
                                      pressedScale: 0.94,
                                      onTap: col.songs.isEmpty
                                          ? null
                                          : () {
                                              final list = List<SongItem>.of(col.songs)..shuffle();
                                              ctrl.playList(list, 0);
                                            },
                                      child: GlassSurface(
                                        borderRadius: 18,
                                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                                        child: const Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(Icons.shuffle_rounded, size: 18, color: Colors.white),
                                            SizedBox(width: 6),
                                            Text('Shuffle', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
                                          ],
                                        ),
                                      ),
                                    ),
                                    if (!isOwnPlaylist)
                                      SpringTap(
                                        pressedScale: 0.92,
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
                                        child: GlassSurface(
                                          borderRadius: 18,
                                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                isSavedToLibrary
                                                    ? Icons.library_add_check_rounded
                                                    : Icons.library_add_outlined,
                                                size: 18,
                                                color: isSavedToLibrary ? accent : Colors.white,
                                              ),
                                              const SizedBox(width: 5),
                                              Text(
                                                isSavedToLibrary ? 'Saved' : 'Save',
                                                style: TextStyle(
                                                  fontWeight: FontWeight.w700,
                                                  color: isSavedToLibrary ? accent : Colors.white,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    if (livePlaylist != null)
                                      SpringTap(
                                        pressedScale: 0.92,
                                        onTap: () => setState(() => _addingSongs = !_addingSongs),
                                        child: GlassSurface(
                                          borderRadius: 18,
                                          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                                          child: Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                _addingSongs ? Icons.close_rounded : Icons.add_rounded,
                                                size: 18,
                                                color: Colors.white,
                                              ),
                                              const SizedBox(width: 4),
                                              const Text('Add', style: TextStyle(fontWeight: FontWeight.w700, color: Colors.white)),
                                            ],
                                          ),
                                        ),
                                      ),
                                    SpringTap(
                                      pressedScale: 0.92,
                                      onTap: col.songs.isEmpty || isPlaylistDownloading
                                          ? null
                                          : () async {
                                              if (allDownloaded) {
                                                final n = await libCtrl.removePlaylistDownloads(col.songs);
                                                ref.read(toastProvider.notifier).show(
                                                      'Removed $n offline ${n == 1 ? 'download' : 'downloads'}',
                                                    );
                                              } else {
                                                ref.read(toastProvider.notifier).show(
                                                      'Downloading to Cadenza Downloaded Songs...',
                                                    );
                                                final n = await libCtrl.downloadPlaylist(col.songs);
                                                ref.read(toastProvider.notifier).show(
                                                      n > 0
                                                          ? 'Downloaded $n ${n == 1 ? 'song' : 'songs'} offline!'
                                                          : 'Could not download tracks right now',
                                                      isError: n == 0,
                                                    );
                                              }
                                            },
                                      child: GlassSurface(
                                        borderRadius: 18,
                                        padding: const EdgeInsets.all(12),
                                        child: isPlaylistDownloading
                                            ? SizedBox(
                                                width: 19,
                                                height: 19,
                                                child: CircularProgressIndicator(
                                                  value: dlProgress > 0.02 ? dlProgress : null,
                                                  strokeWidth: 2.2,
                                                  color: accent,
                                                  backgroundColor: Colors.white.withValues(alpha: 0.16),
                                                ),
                                              )
                                            : Icon(
                                                allDownloaded
                                                    ? Icons.cloud_done_rounded
                                                    : Icons.download_rounded,
                                                size: 19,
                                                color: allDownloaded ? accent : Colors.white,
                                              ),
                                      ),
                                    ),
                                  ],
                                ),

                                // Desktop-matched "Add songs to playlist" card with instant Recent/Liked/Local suggestions!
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
                        padding: const EdgeInsets.fromLTRB(24, 24, 24, 140),
                        child: Center(
                          child: Text(
                            livePlaylist != null
                                ? 'No songs yet — tap + Add to build your playlist.'
                                : 'No songs in this collection.',
                            textAlign: TextAlign.center,
                            style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 13.5),
                          ),
                        ),
                      ),
                    )
                  else
                    SliverList.builder(
                      itemCount: col.songs.length,
                      itemBuilder: (context, i) {
                        final s = col.songs[i];
                        final active = s.id == playingId;
                        return AnimatedBuilder(
                          animation: listAnim,
                          builder: (_, child) => Opacity(
                            opacity: listAnim.value,
                            child: Transform.translate(
                              offset: Offset(0, 22 * (1.0 - listAnim.value)),
                              child: child,
                            ),
                          ),
                          child: SpringTap(
                            pressedScale: 0.96,
                            onTap: () => ctrl.playList(col.songs, i),
                            child: ListTile(
                              contentPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 2),
                              leading: ClipRRect(
                                borderRadius: BorderRadius.circular(8),
                                child: SizedBox(
                                  width: 46,
                                  height: 46,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      s.thumbnail.isNotEmpty
                                          ? CachedNetworkImage(imageUrl: s.thumbnail, fit: BoxFit.cover)
                                          : Container(color: CadenzaColors.surfaceElevated),
                                      if (active)
                                        Container(
                                          color: Colors.black.withValues(alpha: 0.45),
                                          alignment: Alignment.center,
                                          child: PlayingBarsIcon(playing: isPlaying, color: accent, size: 15),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                              title: Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontWeight: FontWeight.w600,
                                  color: active ? accent : CadenzaColors.text,
                                ),
                              ),
                              subtitle: Row(
                                children: [
                                  if (downloadingIds.contains(s.id)) ...[
                                    SizedBox(
                                      width: 12,
                                      height: 12,
                                      child: CircularProgressIndicator(strokeWidth: 1.8, color: accent),
                                    ),
                                    const SizedBox(width: 6),
                                  ] else if (downloadedIds.contains(s.id)) ...[
                                    Icon(Icons.arrow_circle_down_rounded, size: 14, color: accent),
                                    const SizedBox(width: 5),
                                  ],
                                  Expanded(
                                    child: Text(
                                      s.artist,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 12.5),
                                    ),
                                  ),
                                ],
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    s.formattedDuration,
                                    style: const TextStyle(color: CadenzaColors.textTertiary, fontSize: 12),
                                  ),
                                  if (livePlaylist != null)
                                    IconButton(
                                      icon: const Icon(Icons.remove_circle_outline_rounded, size: 18, color: CadenzaColors.textTertiary),
                                      onPressed: () {
                                        libCtrl.removeSongFromPlaylist(livePlaylist.id, s.id);
                                        ref.read(toastProvider.notifier).show('Removed "${s.title}"');
                                      },
                                    ),
                                  IconButton(
                                    icon: const Icon(Icons.more_horiz_rounded, size: 19, color: CadenzaColors.textSecondary),
                                    onPressed: () => showSongContextSheet(context, ref, s),
                                  ),
                                ],
                              ),
                              onLongPress: () => showSongContextSheet(context, ref, s),
                            ),
                          ),
                        );
                      },
                    ),
                  const SliverPadding(padding: EdgeInsets.only(bottom: 140)),
                ],
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildCoverWidget(String cover, String title, Color accent) {
    if (cover.isNotEmpty && !cover.startsWith('http') && File(cover).existsSync()) {
      return Image.file(File(cover), fit: BoxFit.cover);
    }
    if (cover.isNotEmpty && cover.startsWith('http')) {
      return CachedNetworkImage(imageUrl: cover, fit: BoxFit.cover);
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

    // Build deduplicated pool from Recent -> Liked -> Local library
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

    // Merge YouTube search hits below local/library matches when user searched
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
          Row(
            children: const [
              Text('Add songs to playlist', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.white)),
              Spacer(),
              Text('Recent, liked & local', style: TextStyle(fontSize: 11, color: CadenzaColors.textSecondary)),
            ],
          ),
          const SizedBox(height: 10),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.22)),
            ),
            child: Row(
              children: [
                const Icon(Icons.search_rounded, size: 17, color: CadenzaColors.textSecondary),
                const SizedBox(width: 8),
                Expanded(
                  child: TextField(
                    controller: _addQueryCtrl,
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    decoration: const InputDecoration(
                      isDense: true,
                      contentPadding: EdgeInsets.symmetric(vertical: 10),
                      hintText: 'Search your recent, liked, or YouTube...',
                      hintStyle: TextStyle(color: CadenzaColors.textTertiary, fontSize: 13),
                      border: InputBorder.none,
                    ),
                    onChanged: (_) => setState(() {}),
                    onSubmitted: _searchYtToAdd,
                  ),
                ),
                if (_searchingYt)
                  const SizedBox(width: 15, height: 15, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                else if (_addQueryCtrl.text.isNotEmpty)
                  GestureDetector(
                    onTap: () => _searchYtToAdd(_addQueryCtrl.text),
                    child: const Padding(
                      padding: EdgeInsets.symmetric(horizontal: 4),
                      child: Text('Search', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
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
                  style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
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
                            ? CachedNetworkImage(imageUrl: s.thumbnail, fit: BoxFit.cover)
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
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                          Text(
                            s.artist,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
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
                        child: const Text('+ Add', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white)),
                      ),
                    ),
                  ],
                ),
              ),
        ],
      ),
    );
  }

  void _openPlaylistMenu(BuildContext context, UserPlaylist pl, LibraryController libCtrl) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: const EdgeInsets.all(14),
        child: GlassSurface(
          borderRadius: 24,
          isModal: true,
          forceBlur: true,
          padding: const EdgeInsets.all(12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Edit playlist', style: TextStyle(fontWeight: FontWeight.w700)),
                subtitle: const Text('Name, description & cover photo', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openEditPlaylistModal(context, pl, libCtrl);
                },
              ),
              ListTile(
                leading: const Icon(Icons.add_rounded),
                title: const Text('Add songs', style: TextStyle(fontWeight: FontWeight.w700)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  setState(() => _addingSongs = true);
                },
              ),
              ListTile(
                leading: Icon(pl.isPinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
                title: Text(pl.isPinned ? 'Unpin playlist' : 'Pin to top', style: const TextStyle(fontWeight: FontWeight.w700)),
                onTap: () {
                  libCtrl.updatePlaylistMeta(pl.id, isPinned: !pl.isPinned);
                  Navigator.of(ctx).pop();
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: CadenzaColors.coral),
                title: const Text('Delete playlist', style: TextStyle(color: CadenzaColors.coral, fontWeight: FontWeight.w700)),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  await libCtrl.deletePlaylist(pl.id);
                  ref.read(toastProvider.notifier).show('Deleted "${pl.name}"');
                  if (mounted) Navigator.of(this.context).pop();
                },
              ),
            ],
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
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final liveTitle = nameCtrl.text.trim().isEmpty ? 'Untitled playlist' : nameCtrl.text.trim();
          final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
          return Padding(
            padding: EdgeInsets.fromLTRB(12, 0, 12, bottomInset + 14),
            child: GlassSurface(
              borderRadius: 26,
              isModal: true,
              forceBlur: true,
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
                      const Text('Edit playlist', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white)),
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
                          child: const Icon(Icons.close_rounded, size: 17, color: CadenzaColors.textSecondary),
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
                            child: (coverPath != null && coverPath!.isNotEmpty && !coverPath!.startsWith('http') && File(coverPath!).existsSync())
                                ? Image.file(File(coverPath!), fit: BoxFit.cover)
                                : (coverPath != null && coverPath!.startsWith('http'))
                                    ? CachedNetworkImage(imageUrl: coverPath!, fit: BoxFit.cover)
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
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800, color: Colors.white),
                                        ),
                                      ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(liveTitle, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white)),
                              const SizedBox(height: 4),
                              const Text('Adapts automatically to your playlist artwork', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary, height: 1.3)),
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
                                      Text('Upload photo', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white)),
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
                  const Text('PLAYLIST NAME', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.9, color: CadenzaColors.textSecondary)),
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
                      style: const TextStyle(color: Colors.white, fontSize: 14.5),
                      decoration: const InputDecoration(border: InputBorder.none),
                      onChanged: (_) => setSheetState(() {}),
                    ),
                  ),
                  const SizedBox(height: 12),
                  const Text('DESCRIPTION', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.9, color: CadenzaColors.textSecondary)),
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
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: const InputDecoration(
                        hintText: 'Optional mood, vibe, or notes',
                        hintStyle: TextStyle(color: CadenzaColors.textTertiary, fontSize: 13.5),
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
                          child: const Text('Cancel', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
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
                            child: const Text('Save changes', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Colors.black)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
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
  ) =>
      SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            const SizedBox(height: 6),
            Hero(
              tag: effectiveHeroTag,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(18),
                child: SizedBox(
                  width: 210,
                  height: 210,
                  child: widget.initialThumb.isNotEmpty
                      ? CachedNetworkImage(imageUrl: widget.initialThumb, fit: BoxFit.cover)
                      : Container(
                          color: CadenzaColors.surfaceElevated,
                          alignment: Alignment.center,
                          child: CadenzaMark(size: 56, arcColor: accent),
                        ),
                ),
              ),
            ),
            const SizedBox(height: 16),
            FadeTransition(
              opacity: headerAnim,
              child: Text(
                widget.initialTitle,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
              ),
            ),
            Expanded(child: Center(child: CircularProgressIndicator(color: accent))),
          ],
        ),
      );

  Widget _errorView(BuildContext context, String err, Color accent) => SafeArea(
        child: Column(
          children: [
            Align(
              alignment: Alignment.centerLeft,
              child: IconButton(
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
                onPressed: () => Navigator.of(context).pop(),
              ),
            ),
            Expanded(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text('Could not load "${widget.initialTitle}"', style: const TextStyle(fontWeight: FontWeight.w600)),
                    const SizedBox(height: 12),
                    FilledButton(
                      onPressed: () => ref.invalidate(collectionProvider(widget.browseId)),
                      style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.black),
                      child: const Text('Retry'),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
}
