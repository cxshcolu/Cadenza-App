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
import '../providers/prefs_provider.dart';
import '../providers/toast_provider.dart';
import '../services/innertube_service.dart';
import '../services/library_db.dart';
import '../services/local_music_service.dart';
import '../services/playlist_import_service.dart';
import '../services/playlist_share_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/cadenza_visuals.dart';
import '../widgets/glass_surface.dart';
import 'artist_screen.dart';
import 'collection_screen.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  int _tab = 0; // 0: Playlists, 1: Followed, 2: Liked, 3: History
  UserPlaylist? _openPlaylist;
  bool _openDownloads = false;
  bool _addingSongs = false;
  final TextEditingController _addQueryCtrl = TextEditingController();
  List<BrowseItem> _addSearchHits = const [];
  final Map<String, ({String? browseId, String thumb})> _artistMetaCache = {};
  final Set<String> _artistMetaLoading = {};

  @override
  void dispose() {
    _addQueryCtrl.dispose();
    super.dispose();
  }

  static const _tabs = ['Playlists', 'Followed', 'Liked', 'History'];

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    final localTracks = ref.watch(localMusicProvider);
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final rounding = ref.watch(themeSettingsProvider.select((t) => t.coverRounding));
    final playingId = ref.watch(playerProvider.select((p) => p.current?.id));
    final ctrl = ref.read(playerProvider.notifier);
    final top = MediaQuery.of(context).padding.top;

    Widget activeView;
    String viewKey;
    if (_openDownloads) {
      viewKey = 'downloads';
      activeView = _localAndOfflineView(
        downloads: lib.downloads,
        localTracks: localTracks,
        accent: accent,
        playingId: playingId,
        ctrl: ctrl,
        top: top,
        onBack: () => setState(() => _openDownloads = false),
      );
    } else if (_openPlaylist != null) {
      final live = lib.playlists.where((p) => p.id == _openPlaylist!.id).firstOrNull;
      if (live == null) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _openPlaylist = null);
        });
        viewKey = 'main';
        activeView = const SizedBox.shrink();
      } else {
        viewKey = 'pl-${live.id}';
        activeView = _editablePlaylistDetail(
          playlist: live,
          accent: accent,
          playingId: playingId,
          ctrl: ctrl,
          top: top,
          onBack: () => setState(() {
            _openPlaylist = null;
            _addingSongs = false;
            _addSearchHits = const [];
          }),
        );
      }
    } else {
      viewKey = 'main';
      activeView = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 16, CadenzaMetrics.gutter, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  const Text(
                    'Library',
                    style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: CadenzaColors.text, letterSpacing: -0.6),
                  ),
                  SpringTap(
                    pressedScale: 0.92,
                    onTap: () => _openImportPlaylistDialog(context, accent),
                    child: GlassSurface(
                      borderRadius: 14,
                      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 7),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.link_rounded, size: 15, color: accent),
                          const SizedBox(width: 6),
                          const Text(
                            'Import',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                '${lib.playlists.length} playlists · ${ref.watch(appPrefsProvider.select((p) => p.followedArtists.length))} followed · ${lib.likedSongs.length} liked',
                style: const TextStyle(fontSize: 13, color: CadenzaColors.textSecondary),
              ),
              const SizedBox(height: 14),
              // Sliding spring glass segmented bar (Playlists | Followed | Liked | History)
              SlidingSegmentedBar(
                labels: _tabs,
                selectedIndex: _tab,
                accent: accent,
                onChanged: (i) => setState(() => _tab = i),
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (_tab) {
            0 => _buildPlaylistsGrid(lib, localTracks, accent, rounding),
            1 => _buildFollowedArtistsTab(accent),
            2 => _songListView(lib.likedSongs, 'No liked songs yet', playingId, accent, ctrl),
            _ => _songListView(lib.recent, 'Songs you play will appear here', playingId, accent, ctrl),
          },
        ),
      ],
    );
    }

    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 340),
      switchInCurve: CadenzaCurves.ios,
      switchOutCurve: CadenzaCurves.ios,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 0.06),
            end: Offset.zero,
          ).animate(anim),
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(anim),
            child: child,
          ),
        ),
      ),
      child: KeyedSubtree(key: ValueKey(viewKey), child: activeView),
    );
  }

  Future<void> _openImportPlaylistDialog(BuildContext context, Color accent) async {
    final urlCtrl = TextEditingController();
    bool importing = false;
    String progressStatus = '';
    int progressCurrent = 0;
    int progressTotal = 0;
    String? detectedSource;

    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: const Color(0xFF141824),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(
            children: [
              const Expanded(
                child: Text(
                  'Import Playlist',
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800),
                ),
              ),
              if (detectedSource != null)
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(999),
                    border: Border.all(color: accent.withValues(alpha: 0.48)),
                  ),
                  child: Text(
                    detectedSource!,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w800,
                      color: accent,
                    ),
                  ),
                ),
            ],
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Paste a Spotify, Apple Music, YouTube Music, or Cadenza playlist link.',
                style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary, height: 1.35),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: urlCtrl,
                autofocus: true,
                enabled: !importing,
                onChanged: (v) {
                  final next = PlaylistImportService.detectSource(v);
                  if (next != detectedSource) {
                    setDlgState(() => detectedSource = next);
                  }
                },
                style: const TextStyle(color: Colors.white, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: 'https://open.spotify.com/playlist/...',
                  hintStyle: const TextStyle(color: CadenzaColors.textTertiary, fontSize: 12.5),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.07),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide.none,
                  ),
                ),
              ),
              if (importing) ...[
                const SizedBox(height: 14),
                ClipRRect(
                  borderRadius: BorderRadius.circular(999),
                  child: LinearProgressIndicator(
                    minHeight: 5,
                    backgroundColor: Colors.white.withValues(alpha: 0.10),
                    valueColor: AlwaysStoppedAnimation<Color>(accent),
                    value: progressTotal > 0
                        ? (progressCurrent / progressTotal).clamp(0.0, 1.0)
                        : null,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  progressStatus.isNotEmpty ? progressStatus : 'Starting import...',
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  style: const TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: CadenzaColors.textSecondary,
                  ),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: importing ? null : () => Navigator.of(ctx).pop(),
              child: const Text('Cancel', style: TextStyle(color: CadenzaColors.textSecondary)),
            ),
            FilledButton(
              style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: Colors.black),
              onPressed: importing
                  ? null
                  : () async {
                      final raw = urlCtrl.text.trim();
                      if (raw.isEmpty) return;
                      setDlgState(() {
                        importing = true;
                        progressStatus = 'Inspecting playlist link...';
                        progressCurrent = 0;
                        progressTotal = 0;
                      });
                      try {
                        final libCtrl = ref.read(libraryProvider.notifier);
                        final yt = ref.read(innerTubeProvider);
                        final result = await PlaylistImportService.importFromUrl(
                          raw,
                          yt,
                          onProgress: (status, current, total) {
                            if (ctx.mounted) {
                              setDlgState(() {
                                progressStatus = status;
                                progressCurrent = current;
                                progressTotal = total;
                              });
                            }
                          },
                        );
                        if (result == null) {
                          ref.read(toastProvider.notifier).show(
                                'Unsupported link. Paste a Spotify, Apple Music, YouTube, or Cadenza playlist URL.',
                              );
                          if (ctx.mounted) setDlgState(() => importing = false);
                          return;
                        }
                        if (result.songs.isEmpty) {
                          ref.read(toastProvider.notifier).show(
                                'No playable tracks found in that ${result.source} playlist.',
                              );
                        } else {
                          await libCtrl.saveQueueAsPlaylist(result.name, result.songs);
                          ref.read(toastProvider.notifier).show(
                                'Imported "${result.name}" (${result.songs.length} tracks)',
                              );
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      } catch (_) {
                        ref.read(toastProvider.notifier).show(
                              'Could not import playlist. Make sure it is public.',
                            );
                        if (ctx.mounted) setDlgState(() => importing = false);
                      }
                    },
              child: Text(importing ? 'Importing…' : 'Import', style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        ),
      ),
    );
    urlCtrl.dispose();
  }

  Widget _buildPlaylistsGrid(LibraryState lib, List<SongItem> localTracks, Color accent, double rounding) {
    final topSongs = lib.stats.topTracks
        .map((e) => SongItem(id: e.id, title: e.title, artist: e.subtitle, thumbnail: e.thumbnail))
        .toList();
    final recentAddedSongs = <SongItem>[];
    final seenRecentIds = <String>{};
    for (final s in [...lib.likedSongs, ...lib.recent]) {
      if (s.id.isNotEmpty && seenRecentIds.add(s.id)) {
        recentAddedSongs.add(s);
        if (recentAddedSongs.length >= 30) break;
      }
    }

    final cards = <Widget>[
      // 1. Liked songs (warm amber gradient card with white heart outline)
      _squareCard(
        rounding: rounding,
        title: 'Liked songs',
        subtitle: '${lib.likedSongs.length} songs',
        onTap: () => setState(() => _tab = 2),
        art: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFC29032), Color(0xFF6B4C18)],
            ),
          ),
          alignment: Alignment.center,
          child: const Icon(Icons.favorite_border_rounded, size: 52, color: Colors.white),
        ),
      ),
      // 2. Smart Auto-Playlist: Most Played (amber-gold gradient + chart icon)
      _squareCard(
        rounding: rounding,
        title: 'Most Played',
        subtitle: topSongs.isEmpty ? 'Smart playlist' : '${topSongs.length} top cuts',
        onTap: () {
          Navigator.of(context).push(
            cadenzaCollectionRoute<void>(
              (routeAnim) => CollectionScreen(
                browseId: 'smart-most-played',
                initialTitle: 'Most Played',
                initialSubtitle: 'Smart playlist · Updated automatically from your listening stats',
                initialThumb: topSongs.isNotEmpty ? topSongs.first.thumbnail : '',
                preloadedSongs: topSongs,
                routeAnimation: routeAnim,
              ),
            ),
          );
        },
        art: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFFF59E0B), Color(0xFFB45309), Color(0xFF451A03)],
            ),
          ),
          alignment: Alignment.center,
          child: const Icon(Icons.bar_chart_rounded, size: 54, color: Colors.white),
        ),
      ),
      // 3. Smart Auto-Playlist: Recently Added (sky-blue gradient + clock icon)
      _squareCard(
        rounding: rounding,
        title: 'Recently Added',
        subtitle: recentAddedSongs.isEmpty ? 'Smart playlist' : '${recentAddedSongs.length} latest tracks',
        onTap: () {
          Navigator.of(context).push(
            cadenzaCollectionRoute<void>(
              (routeAnim) => CollectionScreen(
                browseId: 'smart-recently-added',
                initialTitle: 'Recently Added',
                initialSubtitle: 'Smart playlist · Your newest saved & recently played tracks',
                initialThumb: recentAddedSongs.isNotEmpty ? recentAddedSongs.first.thumbnail : '',
                preloadedSongs: recentAddedSongs,
                routeAnimation: routeAnim,
              ),
            ),
          );
        },
        art: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF38BDF8), Color(0xFF0284C7), Color(0xFF0C4A6E)],
            ),
          ),
          alignment: Alignment.center,
          child: const Icon(Icons.schedule_rounded, size: 50, color: Colors.white),
        ),
      ),
      // 4. Offline downloads / Local audio files
      _squareCard(
        rounding: rounding,
        title: 'Local & offline',
        subtitle: '${lib.downloads.length + localTracks.length} on this device',
        onTap: () => setState(() => _openDownloads = true),
        art: Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF3E4452), Color(0xFF1A1E26)],
            ),
          ),
          alignment: Alignment.center,
          child: Container(
            width: 52,
            height: 52,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Icon(Icons.sd_storage_outlined, color: Colors.white, size: 26),
          ),
        ),
      ),
      // 3. User playlists (with Hero cover flight -> top-middle cover just like Daily Mix!)
      for (final pl in lib.playlists)
        _squareCard(
          rounding: rounding,
          title: pl.name,
          subtitle: pl.songs.isEmpty ? 'No songs yet' : '${pl.songs.length} songs',
          onTap: () {
            Navigator.of(context).push(
              cadenzaCollectionRoute<void>(
                (routeAnim) => CollectionScreen(
                  browseId: 'pl-${pl.id}',
                  userPlaylistId: pl.id,
                  initialTitle: pl.name,
                  initialSubtitle: (pl.description ?? '').isNotEmpty
                      ? pl.description!
                      : '${pl.songs.length} songs in your library',
                  initialThumb: (pl.coverPath != null && pl.coverPath!.isNotEmpty)
                      ? pl.coverPath!
                      : (pl.songs.isNotEmpty ? pl.songs.first.thumbnail : ''),
                  heroTag: 'collection-art-pl-${pl.id}',
                  routeAnimation: routeAnim,
                ),
              ),
            );
          },
          art: Hero(
            tag: 'collection-art-pl-${pl.id}',
            child: Builder(
              builder: (_) {
                final hasLocalCover = pl.coverPath != null &&
                    pl.coverPath!.isNotEmpty &&
                    File(pl.coverPath!).existsSync();
                final hasHttpCover = pl.coverPath != null && pl.coverPath!.startsWith('http');
                final collageThumbs = <String>[];
                if (!hasLocalCover && !hasHttpCover) {
                  final seen = <String>{};
                  for (final s in pl.songs) {
                    if (s.thumbnail.isNotEmpty && seen.add(s.thumbnail)) {
                      collageThumbs.add(s.thumbnail);
                      if (collageThumbs.length >= 4) break;
                    }
                  }
                }
                final hasSongThumb = pl.songs.isNotEmpty && pl.songs.first.thumbnail.isNotEmpty;
                final hasCoverImage = hasLocalCover || hasHttpCover || hasSongThumb;
                return Stack(
                  fit: StackFit.expand,
                  children: [
                    if (hasLocalCover)
                      Image.file(File(pl.coverPath!), fit: BoxFit.cover, cacheWidth: 360)
                    else if (hasHttpCover)
                      CachedNetworkImage(
                        imageUrl: pl.coverPath!,
                        fit: BoxFit.cover,
                        memCacheWidth: 360,
                        memCacheHeight: 360,
                      )
                    else if (collageThumbs.length >= 4)
                      Column(
                        children: [
                          Expanded(
                            child: Row(
                              children: [
                                Expanded(
                                  child: CachedNetworkImage(
                                    imageUrl: collageThumbs[0],
                                    fit: BoxFit.cover,
                                    memCacheWidth: 200,
                                    memCacheHeight: 200,
                                  ),
                                ),
                                Expanded(
                                  child: CachedNetworkImage(
                                    imageUrl: collageThumbs[1],
                                    fit: BoxFit.cover,
                                    memCacheWidth: 200,
                                    memCacheHeight: 200,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Expanded(
                            child: Row(
                              children: [
                                Expanded(
                                  child: CachedNetworkImage(
                                    imageUrl: collageThumbs[2],
                                    fit: BoxFit.cover,
                                    memCacheWidth: 200,
                                    memCacheHeight: 200,
                                  ),
                                ),
                                Expanded(
                                  child: CachedNetworkImage(
                                    imageUrl: collageThumbs[3],
                                    fit: BoxFit.cover,
                                    memCacheWidth: 200,
                                    memCacheHeight: 200,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
                      )
                    else if (hasSongThumb)
                      CachedNetworkImage(
                        imageUrl: pl.songs.first.thumbnail,
                        fit: BoxFit.cover,
                        memCacheWidth: 360,
                        memCacheHeight: 360,
                      )
                    else
                      Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF3C2E66), Color(0xFF1A1726)],
                          ),
                        ),
                      ),
                    if (pl.isPinned)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Container(
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.50),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(Icons.push_pin_rounded, size: 13, color: Colors.white),
                        ),
                      ),
                    if (!hasCoverImage)
                      Positioned(
                        left: 12,
                        right: 12,
                        bottom: 12,
                        child: Text(
                          pl.name,
                          maxLines: 2,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                        ),
                      ),
                  ],
                );
              },
            ),
          ),
        ),
      // 4. New playlist +
      _squareCard(
        rounding: rounding,
        title: 'New playlist',
        subtitle: '',
        onTap: () => _showCreatePlaylist(context, accent),
        art: Container(
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.05),
            border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
            borderRadius: BorderRadius.circular(rounding),
          ),
          alignment: Alignment.center,
          child: Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.10),
              shape: BoxShape.circle,
            ),
            child: const Icon(Icons.add_rounded, color: Colors.white, size: 24),
          ),
        ),
      ),
    ];

    return GridView.count(
      crossAxisCount: 2,
      cacheExtent: 450,
      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 2, CadenzaMetrics.gutter, 150),
      mainAxisSpacing: 16,
      crossAxisSpacing: 14,
      childAspectRatio: 0.72,
      children: cards,
    );
  }

  Widget _squareCard({
    required double rounding,
    required String title,
    required String subtitle,
    required Widget art,
    required VoidCallback onTap,
  }) {
    return RepaintBoundary(
      child: GestureDetector(
        onTap: onTap,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            AspectRatio(
              aspectRatio: 1,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(rounding),
                child: art,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              title,
              maxLines: 1,
              overflow: TextOverflow.fade,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: CadenzaColors.text),
            ),
            if (subtitle.isNotEmpty)
              Text(
                subtitle,
                maxLines: 1,
                overflow: TextOverflow.fade,
                style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
              ),
          ],
        ),
      ),
    );
  }

  Future<void> _importLocalAudioFiles() async {
    try {
      final added = await ref.read(localMusicProvider.notifier).pickAudioFiles();
      if (added > 0) {
        ref.read(toastProvider.notifier).show(
              'Added $added local audio ${added == 1 ? 'file' : 'files'}',
            );
      }
    } catch (_) {
      ref.read(toastProvider.notifier).show('Could not import local audio files');
    }
  }

  Widget _localAndOfflineView({
    required List<SongItem> downloads,
    required List<SongItem> localTracks,
    required Color accent,
    required String? playingId,
    required PlayerController ctrl,
    required double top,
    required VoidCallback onBack,
  }) {
    final allSongs = [...localTracks, ...downloads];
    return Column(
      children: [
        Padding(
          padding: EdgeInsets.fromLTRB(8, top + 10, 16, 8),
          child: Row(
            children: [
              IconButton(
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back_ios_new_rounded, size: 20),
              ),
              const Expanded(
                child: Text(
                  'Local & offline',
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
              if (allSongs.isNotEmpty)
                FilledButton.icon(
                  onPressed: () => ctrl.playList(allSongs, 0),
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Play', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 2, 16, 10),
          child: SpringTap(
            pressedScale: 0.97,
            onTap: _importLocalAudioFiles,
            child: GlassSurface(
              borderRadius: 16,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: accent.withValues(alpha: 0.35)),
                    ),
                    child: Icon(Icons.audio_file_rounded, color: accent, size: 20),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Local audio files',
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700, color: CadenzaColors.text),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Import MP3, FLAC, M4A, WAV, OGG or OPUS from device',
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: const Text(
                      'Browse',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        Expanded(
          child: allSongs.isEmpty
              ? const Center(
                  child: Padding(
                    padding: EdgeInsets.symmetric(horizontal: 32),
                    child: Text(
                      'No offline downloads or local audio files yet',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: CadenzaColors.textSecondary),
                    ),
                  ),
                )
              : ListView(
                  cacheExtent: 450,
                  padding: const EdgeInsets.fromLTRB(12, 4, 12, 150),
                  children: [
                    if (localTracks.isNotEmpty) ...[
                      Padding(
                        padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                        child: Text(
                          'LOCAL AUDIO FILES · ${localTracks.length}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                            color: CadenzaColors.textSecondary,
                          ),
                        ),
                      ),
                      for (var i = 0; i < localTracks.length; i++)
                        _localTrackTile(localTracks[i], localTracks, i, playingId, accent, ctrl),
                    ],
                    if (downloads.isNotEmpty) ...[
                      Padding(
                        padding: EdgeInsets.fromLTRB(10, localTracks.isNotEmpty ? 14 : 6, 10, 6),
                        child: Text(
                          'OFFLINE DOWNLOADS · ${downloads.length}',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                            color: CadenzaColors.textSecondary,
                          ),
                        ),
                      ),
                      for (var i = 0; i < downloads.length; i++)
                        _offlineDownloadTile(downloads[i], downloads, i, playingId, accent, ctrl),
                    ],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _localTrackTile(
    SongItem s,
    List<SongItem> queue,
    int index,
    String? playingId,
    Color accent,
    PlayerController ctrl,
  ) {
    final active = s.id == playingId;
    return ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: Container(
          width: 46,
          height: 46,
          color: accent.withValues(alpha: 0.14),
          alignment: Alignment.center,
          child: Icon(Icons.music_note_rounded, size: 22, color: accent),
        ),
      ),
      title: Row(
        children: [
          Expanded(
            child: Text(
              s.title,
              maxLines: 1,
              overflow: TextOverflow.fade,
              style: TextStyle(fontWeight: FontWeight.w600, color: active ? accent : CadenzaColors.text),
            ),
          ),
          Container(
            margin: const EdgeInsets.only(left: 6),
            padding: const EdgeInsets.symmetric(horizontal: 5.5, vertical: 1.5),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: accent.withValues(alpha: 0.35), width: 0.6),
            ),
            child: Text(
              'LOCAL',
              style: TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: 0.4, color: accent),
            ),
          ),
        ],
      ),
      subtitle: Text(
        s.artist,
        maxLines: 1,
        overflow: TextOverflow.fade,
        style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 12.5),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline_rounded, size: 20, color: CadenzaColors.textTertiary),
        onPressed: () {
          if (s.localPath != null) {
            ref.read(localMusicProvider.notifier).removeTrack(s.localPath!);
            ref.read(toastProvider.notifier).show('Removed "${s.title}"');
          }
        },
      ),
      onTap: () => ctrl.playList(queue, index),
    );
  }

  Widget _offlineDownloadTile(
    SongItem s,
    List<SongItem> queue,
    int index,
    String? playingId,
    Color accent,
    PlayerController ctrl,
  ) {
    final active = s.id == playingId;
    return ListTile(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 46,
          height: 46,
          child: s.thumbnail.isNotEmpty
              ? CachedNetworkImage(
                  imageUrl: s.thumbnail,
                  fit: BoxFit.cover,
                  memCacheWidth: 144,
                  memCacheHeight: 144,
                )
              : Container(
                  color: CadenzaColors.surfaceElevated,
                  alignment: Alignment.center,
                  child: CadenzaMark(size: 18, arcColor: accent),
                ),
        ),
      ),
      title: Text(
        s.title,
        maxLines: 1,
        overflow: TextOverflow.fade,
        style: TextStyle(fontWeight: FontWeight.w600, color: active ? accent : CadenzaColors.text),
      ),
      subtitle: Text(
        s.artist,
        maxLines: 1,
        overflow: TextOverflow.fade,
        style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 12.5),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.delete_outline_rounded, size: 20, color: CadenzaColors.textTertiary),
        onPressed: () => ref.read(libraryProvider.notifier).toggleDownload(s),
      ),
      onTap: () => ctrl.playList(queue, index),
    );
  }

  Widget _editablePlaylistDetail({
    required UserPlaylist playlist,
    required Color accent,
    required String? playingId,
    required PlayerController ctrl,
    required double top,
    required VoidCallback onBack,
  }) {
    final libCtrl = ref.read(libraryProvider.notifier);
    final hasFileCover = playlist.coverPath != null &&
        playlist.coverPath!.isNotEmpty &&
        !playlist.coverPath!.startsWith('http') &&
        File(playlist.coverPath!).existsSync();
    final hasHttpCover = playlist.coverPath != null && playlist.coverPath!.startsWith('http');

    return ListView(
      cacheExtent: 450,
      padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 10, CadenzaMetrics.gutter, 150),
      children: [
        Row(
          children: [
            GestureDetector(
              onTap: onBack,
              child: GlassSurface(
                borderRadius: 16,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.arrow_back_rounded, size: 17, color: Colors.white),
                    SizedBox(width: 6),
                    Text('Back', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
                  ],
                ),
              ),
            ),
            const Spacer(),
            GestureDetector(
              onTap: () => _openPlaylistMenu(context, playlist, libCtrl),
              child: GlassSurface(
                borderRadius: 14,
                padding: const EdgeInsets.all(9),
                child: const Icon(Icons.more_horiz_rounded, size: 20, color: Colors.white),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Center(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(18),
            child: SizedBox(
              width: 184,
              height: 184,
              child: hasFileCover
                  ? Image.file(File(playlist.coverPath!), fit: BoxFit.cover, cacheWidth: 460)
                  : hasHttpCover
                      ? CachedNetworkImage(
                          imageUrl: playlist.coverPath!,
                          fit: BoxFit.cover,
                          memCacheWidth: 460,
                          memCacheHeight: 460,
                        )
                      : (playlist.songs.isNotEmpty && playlist.songs.first.thumbnail.isNotEmpty)
                          ? CachedNetworkImage(
                              imageUrl: playlist.songs.first.thumbnail,
                              fit: BoxFit.cover,
                              memCacheWidth: 460,
                              memCacheHeight: 460,
                            )
                          : Container(
                              decoration: const BoxDecoration(
                                gradient: LinearGradient(
                                  colors: [Color(0xFF8C1D28), Color(0xFF28121B)],
                                ),
                              ),
                              alignment: Alignment.center,
                              child: CadenzaMark(size: 52, arcColor: accent),
                            ),
            ),
          ),
        ),
        const SizedBox(height: 14),
        const Center(
          child: Text(
            'PLAYLIST',
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: CadenzaColors.textSecondary),
          ),
        ),
        const SizedBox(height: 4),
        Center(
          child: Text(
            playlist.name,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, letterSpacing: -0.4),
          ),
        ),
        if (playlist.description != null && playlist.description!.trim().isNotEmpty) ...[
          const SizedBox(height: 4),
          Center(
            child: Text(
              playlist.description!,
              textAlign: TextAlign.center,
              style: const TextStyle(fontSize: 13, color: CadenzaColors.textSecondary),
            ),
          ),
        ],
        const SizedBox(height: 16),

        // Action row: Play | Shuffle | Download | + Add songs
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            FilledButton.icon(
              onPressed: playlist.songs.isEmpty ? null : () => ctrl.playList(playlist.songs, 0),
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: Colors.black,
                padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Play', style: TextStyle(fontWeight: FontWeight.w800)),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: playlist.songs.isEmpty
                  ? null
                  : () {
                      final sh = List<SongItem>.from(playlist.songs)..shuffle();
                      ctrl.playList(sh, 0);
                    },
              child: GlassSurface(
                borderRadius: 13,
                padding: const EdgeInsets.all(11),
                child: const Icon(Icons.shuffle_rounded, size: 19, color: Colors.white),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: playlist.songs.isEmpty
                  ? null
                  : () {
                      libCtrl.downloadPlaylist(playlist.songs);
                      ref.read(toastProvider.notifier).show('Downloading ${playlist.songs.length} tracks...');
                    },
              child: GlassSurface(
                borderRadius: 13,
                padding: const EdgeInsets.all(11),
                child: const Icon(Icons.download_rounded, size: 19, color: Colors.white),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: playlist.songs.isEmpty
                  ? null
                  : () => PlaylistShareService.showShareSheet(
                        context,
                        name: playlist.name,
                        songs: playlist.songs,
                        accent: accent,
                        onToast: (m) => ref.read(toastProvider.notifier).show(m),
                      ),
              child: GlassSurface(
                borderRadius: 13,
                padding: const EdgeInsets.all(11),
                child: const Icon(Icons.ios_share_rounded, size: 19, color: Colors.white),
              ),
            ),
            const SizedBox(width: 8),
            GestureDetector(
              onTap: () => setState(() => _addingSongs = !_addingSongs),
              child: GlassSurface(
                borderRadius: 13,
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 11),
                child: Row(
                  children: [
                    Icon(_addingSongs ? Icons.close_rounded : Icons.add_rounded, size: 18, color: Colors.white),
                    const SizedBox(width: 4),
                    const Text('Add', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // Inline "+ Add songs" Search Drawer (port of `collection.rs:add_open`)
        if (_addingSongs) ...[
          GlassSurface(
            borderRadius: 18,
            padding: const EdgeInsets.all(12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                TextField(
                  controller: _addQueryCtrl,
                  style: const TextStyle(color: Colors.white, fontSize: 14),
                  decoration: const InputDecoration(
                    isDense: true,
                    prefixIcon: Icon(Icons.search_rounded, size: 18, color: CadenzaColors.textSecondary),
                    hintText: 'Search songs to add...',
                    border: InputBorder.none,
                  ),
                  onSubmitted: (q) async {
                    if (q.trim().isEmpty) return;
                    final hits = await ref.read(innerTubeProvider).search(q, filter: 'songs');
                    if (mounted) setState(() => _addSearchHits = hits.where((b) => b.song != null).take(6).toList());
                  },
                ),
                for (final hit in _addSearchHits)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: ClipRRect(
                      borderRadius: BorderRadius.circular(7),
                      child: SizedBox(
                        width: 38,
                        height: 38,
                        child: hit.thumbnail.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: hit.thumbnail,
                                fit: BoxFit.cover,
                                memCacheWidth: 120,
                                memCacheHeight: 120,
                              )
                            : ColoredBox(color: CadenzaColors.surfaceElevated),
                      ),
                    ),
                    title: Text(hit.title, maxLines: 1, overflow: TextOverflow.fade, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    subtitle: Text(hit.song!.artist, maxLines: 1, overflow: TextOverflow.fade, style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary)),
                    trailing: IconButton(
                      icon: const Icon(Icons.add_circle_outline_rounded, color: Colors.white),
                      onPressed: () {
                        libCtrl.addSongToPlaylist(playlist.id, hit.song!);
                        ref.read(toastProvider.notifier).show('Added "${hit.title}"');
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 14),
        ],

        if (playlist.songs.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 28),
            child: Center(
              child: Text('No songs yet — tap + Add to build your playlist.', style: TextStyle(color: CadenzaColors.textSecondary)),
            ),
          )
        else
          ReorderableListView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: playlist.songs.length,
            onReorder: (oldIdx, newIdx) => libCtrl.reorderPlaylistSongs(playlist.id, oldIdx, newIdx),
            itemBuilder: (_, i) {
              final s = playlist.songs[i];
              final active = s.id == playingId;
              return ListTile(
                key: ValueKey('pl-${playlist.id}-${s.id}-$i'),
                contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                leading: ClipRRect(
                  borderRadius: BorderRadius.circular(9),
                  child: SizedBox(
                    width: 46,
                    height: 46,
                    child: s.thumbnail.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: s.thumbnail,
                            fit: BoxFit.cover,
                            memCacheWidth: 144,
                            memCacheHeight: 144,
                          )
                        : Container(
                            color: CadenzaColors.surfaceElevated,
                            alignment: Alignment.center,
                            child: CadenzaMark(size: 18, arcColor: accent),
                          ),
                  ),
                ),
                title: Text(
                  s.title,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  style: TextStyle(fontWeight: FontWeight.w700, color: active ? accent : CadenzaColors.text),
                ),
                subtitle: Text(
                  s.artist,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                ),
                trailing: IconButton(
                  icon: const Icon(Icons.remove_circle_outline_rounded, size: 19, color: CadenzaColors.textTertiary),
                  onPressed: () => libCtrl.removeSongFromPlaylist(playlist.id, s.id),
                ),
                onTap: () => ctrl.playList(playlist.songs, i),
              );
            },
          ),
      ],
    );
  }

  void _openPlaylistMenu(BuildContext context, UserPlaylist pl, LibraryController libCtrl) {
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
            padding: const EdgeInsets.all(14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                leading: Icon(pl.isPinned ? Icons.push_pin_outlined : Icons.push_pin_rounded),
                title: Text(pl.isPinned ? 'Unpin playlist' : 'Pin to top'),
                onTap: () {
                  libCtrl.updatePlaylistMeta(pl.id, isPinned: !pl.isPinned);
                  Navigator.of(ctx).pop();
                },
              ),
              ListTile(
                leading: const Icon(Icons.photo_library_outlined),
                title: const Text('Change cover photo'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  final res = await FilePicker.platform.pickFiles(
                    type: FileType.custom,
                    allowedExtensions: ['png', 'jpg', 'jpeg', 'webp'],
                  );
                  final path = res?.files.single.path;
                  if (path != null && path.isNotEmpty) {
                    libCtrl.updatePlaylistMeta(pl.id, coverPath: path);
                  }
                },
              ),
              ListTile(
                leading: const Icon(Icons.edit_outlined),
                title: const Text('Rename & edit description'),
                onTap: () {
                  Navigator.of(ctx).pop();
                  _openEditPlaylistDialog(context, pl, libCtrl);
                },
              ),
              ListTile(
                leading: const Icon(Icons.delete_outline_rounded, color: CadenzaColors.coral),
                title: const Text('Delete playlist', style: TextStyle(color: CadenzaColors.coral)),
                onTap: () {
                  Navigator.of(ctx).pop();
                  setState(() => _openPlaylist = null);
                  libCtrl.deletePlaylist(pl.id);
                  ref.read(toastProvider.notifier).show('Deleted "${pl.name}"');
                },
              ),
            ],
          ),
        ),
        ),
      ),
    );
  }

  void _openEditPlaylistDialog(BuildContext context, UserPlaylist pl, LibraryController libCtrl) {
    final nameTc = TextEditingController(text: pl.name);
    final descTc = TextEditingController(text: pl.description ?? '');
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: CadenzaColors.surface,
        title: const Text('Edit playlist'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(controller: nameTc, decoration: const InputDecoration(hintText: 'Playlist name')),
            const SizedBox(height: 8),
            TextField(controller: descTc, decoration: const InputDecoration(hintText: 'Description')),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
            onPressed: () {
              libCtrl.updatePlaylistMeta(pl.id, name: nameTc.text, description: descTc.text);
              Navigator.of(ctx).pop();
            },
            child: const Text('Save', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  Widget _songListView(
    List<SongItem> songs,
    String emptyText,
    String? playingId,
    Color accent,
    PlayerController ctrl, {
    bool showDeleteDownload = false,
  }) {
    if (songs.isEmpty) {
      return Center(child: Text(emptyText, style: const TextStyle(color: CadenzaColors.textSecondary)));
    }
    return ListView.builder(
      cacheExtent: 450,
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 150),
      itemCount: songs.length,
      itemBuilder: (_, i) {
        final s = songs[i];
        final active = s.id == playingId;
        final isPlaying = ref.watch(playerProvider.select((p) => p.playing));
        final libCtrl = ref.read(libraryProvider.notifier);
        return Dismissible(
          key: ValueKey('lib-song-${s.id}-$i'),
          confirmDismiss: (dir) async {
            HapticFeedback.selectionClick();
            if (dir == DismissDirection.startToEnd) {
              ctrl.playNext(s);
              ref.read(toastProvider.notifier).show('Playing "${s.title}" next');
            } else {
              libCtrl.toggleLike(s);
              final wasLiked = ref.read(libraryProvider).likedIds.contains(s.id);
              ref.read(toastProvider.notifier).show(
                    wasLiked ? 'Added to Liked songs' : 'Removed from Liked songs',
                  );
            }
            return false;
          },
          background: Container(
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.only(left: 18),
            alignment: Alignment.centerLeft,
            decoration: BoxDecoration(
              color: CadenzaColors.emerald.withValues(alpha: 0.20),
              borderRadius: BorderRadius.circular(14),
            ),
            child: const Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.playlist_play_rounded, color: CadenzaColors.emerald, size: 20),
                SizedBox(width: 6),
                Text('Play Next', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CadenzaColors.emerald)),
              ],
            ),
          ),
          secondaryBackground: Container(
            margin: const EdgeInsets.symmetric(vertical: 2),
            padding: const EdgeInsets.only(right: 18),
            alignment: Alignment.centerRight,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.20),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Like', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: accent)),
                const SizedBox(width: 6),
                Icon(Icons.favorite_rounded, color: accent, size: 18),
              ],
            ),
          ),
          child: ListTile(
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
            leading: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: 46,
                height: 46,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    s.thumbnail.isNotEmpty
                        ? CachedNetworkImage(
                            imageUrl: s.thumbnail,
                            fit: BoxFit.cover,
                            memCacheWidth: 144,
                            memCacheHeight: 144,
                          )
                        : Container(
                            color: CadenzaColors.surfaceElevated,
                            alignment: Alignment.center,
                            child: CadenzaMark(size: 18, arcColor: accent),
                          ),
                    if (active)
                      Container(
                        color: Colors.black.withValues(alpha: 0.48),
                        alignment: Alignment.center,
                        child: LiveEqualizerBars(playing: isPlaying, color: accent, size: 15),
                      ),
                  ],
                ),
              ),
            ),
            title: Text(
            s.title,
            maxLines: 1,
            overflow: TextOverflow.fade,
            style: TextStyle(fontWeight: FontWeight.w600, color: active ? accent : CadenzaColors.text),
          ),
          subtitle: Row(
            children: [
              if (ref.watch(libraryProvider.select((l) => l.downloadingIds.contains(s.id)))) ...[
                SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 1.8, color: accent),
                ),
                const SizedBox(width: 6),
              ] else if (ref.watch(libraryProvider.select((l) => l.downloadedIds.contains(s.id)))) ...[
                Icon(Icons.arrow_circle_down_rounded, size: 14, color: accent),
                const SizedBox(width: 5),
              ],
              Expanded(
                child: Text(
                  s.artist,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 12.5),
                ),
              ),
            ],
          ),
          trailing: showDeleteDownload
              ? IconButton(
                  icon: const Icon(Icons.delete_outline_rounded, size: 20, color: CadenzaColors.textTertiary),
                  onPressed: () => ref.read(libraryProvider.notifier).toggleDownload(s),
                )
              : Text(
                  s.formattedDuration,
                  style: const TextStyle(
                    color: CadenzaColors.textTertiary,
                    fontSize: 12,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
            onTap: () => ctrl.playList(songs, i),
          ),
        );
      },
    );
  }

  void _showCreatePlaylist(BuildContext context, Color accent) {
    final nameCtrl = TextEditingController();
    final descCtrl = TextEditingController();
    String? coverPath;

    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final liveTitle = nameCtrl.text.trim().isEmpty
              ? 'Untitled playlist'
              : nameCtrl.text.trim();
          final canCreate = nameCtrl.text.trim().isNotEmpty;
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
                  // Header: [+] Create playlist [x]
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
                        child: const Icon(Icons.add_rounded, size: 19, color: Colors.white),
                      ),
                      const SizedBox(width: 11),
                      const Text(
                        'Create playlist',
                        style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: Colors.white),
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
                            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                          ),
                          child: const Icon(Icons.close_rounded, size: 17, color: CadenzaColors.textSecondary),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),

                  // Preview artwork card with live title + Upload photo button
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
                            width: 96,
                            height: 96,
                            child: coverPath != null && File(coverPath!).existsSync()
                                ? Image.file(File(coverPath!), fit: BoxFit.cover, cacheWidth: 240)
                                : Container(
                                    decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                        begin: Alignment.topLeft,
                                        end: Alignment.bottomRight,
                                        colors: [
                                          const Color(0xFF8C1D28),
                                          const Color(0xFF3E121A),
                                          const Color(0xFF1A0D12),
                                        ],
                                      ),
                                    ),
                                    padding: const EdgeInsets.all(9),
                                    alignment: Alignment.bottomLeft,
                                    child: Text(
                                      liveTitle,
                                      maxLines: 2,
                                      overflow: TextOverflow.fade,
                                      style: const TextStyle(
                                        fontSize: 11.5,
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
                                overflow: TextOverflow.fade,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 4),
                              const Text(
                                'Adapts automatically to your playlist artwork',
                                style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary, height: 1.3),
                              ),
                              const SizedBox(height: 10),
                              GestureDetector(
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
                                        style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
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
                  const SizedBox(height: 16),

                  const Text(
                    'PLAYLIST NAME',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                      color: CadenzaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.07),
                      borderRadius: BorderRadius.circular(13),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                    ),
                    child: TextField(
                      controller: nameCtrl,
                      autofocus: true,
                      style: const TextStyle(color: Colors.white, fontSize: 14.5),
                      decoration: const InputDecoration(
                        hintText: 'Give your playlist a name',
                        hintStyle: TextStyle(color: CadenzaColors.textTertiary, fontSize: 14),
                        border: InputBorder.none,
                      ),
                      onChanged: (_) => setSheetState(() {}),
                    ),
                  ),
                  const SizedBox(height: 14),

                  const Text(
                    'DESCRIPTION',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                      color: CadenzaColors.textSecondary,
                    ),
                  ),
                  const SizedBox(height: 7),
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
                      GestureDetector(
                        onTap: () => Navigator.of(ctx).pop(),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(13),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                          ),
                          child: const Text(
                            'Cancel',
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: SpringTap(
                          pressedScale: 0.96,
                          onTap: canCreate
                              ? () async {
                                  final title = nameCtrl.text.trim();
                                  final desc = descCtrl.text.trim();
                                  final newId = await ref.read(libraryProvider.notifier).createPlaylist(
                                        title,
                                        description: desc.isEmpty ? null : desc,
                                        coverPath: coverPath,
                                      );
                                  if (ctx.mounted) Navigator.of(ctx).pop();
                                  if (!mounted || newId.isEmpty) return;
                                  ref.read(toastProvider.notifier).show('Created "$title"');
                                  final created = ref
                                      .read(libraryProvider)
                                      .playlists
                                      .where((p) => p.id == newId)
                                      .firstOrNull;
                                  if (created != null) {
                                    Navigator.of(this.context).push(
                                      cadenzaCollectionRoute<void>(
                                        (routeAnim) => CollectionScreen(
                                          browseId: 'pl-${created.id}',
                                          userPlaylistId: created.id,
                                          openAddInitially: true,
                                          initialTitle: created.name,
                                          initialSubtitle: created.description ?? '0 songs in your library',
                                          initialThumb: created.coverPath ?? '',
                                          heroTag: 'collection-art-pl-${created.id}',
                                          routeAnimation: routeAnim,
                                        ),
                                      ),
                                    );
                                  }
                                }
                              : null,
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 180),
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: canCreate ? Colors.white : Colors.white.withValues(alpha: 0.10),
                              borderRadius: BorderRadius.circular(13),
                            ),
                            child: Text(
                              'Create playlist',
                              style: TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: canCreate ? Colors.black : CadenzaColors.textTertiary,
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

  void _ensureArtistMeta(String artistName) {
    final key = artistName.trim().toLowerCase();
    if (key.isEmpty || _artistMetaCache.containsKey(key) || _artistMetaLoading.contains(key)) return;
    _artistMetaLoading.add(key);
    ref.read(innerTubeProvider).search(artistName, filter: 'artists').then((hits) {
      final exact = hits
          .where((h) => h.kind == 'artist' && h.title.trim().toLowerCase() == key)
          .firstOrNull;
      final pick = exact ?? hits.where((h) => h.kind == 'artist').firstOrNull;
      if (!mounted) return;
      setState(() {
        _artistMetaCache[key] = (
          browseId: pick?.id,
          thumb: pick?.thumbnail ?? '',
        );
      });
    }).catchError((_) {});
  }

  Future<void> _openFollowedArtist(String artistName) async {
    final key = artistName.trim().toLowerCase();
    var meta = _artistMetaCache[key];
    if (meta == null || meta.browseId == null || meta.browseId!.isEmpty) {
      try {
        final hits = await ref.read(innerTubeProvider).search(artistName, filter: 'artists');
        final exact = hits
            .where((h) => h.kind == 'artist' && h.title.trim().toLowerCase() == key)
            .firstOrNull;
        final pick = exact ?? hits.where((h) => h.kind == 'artist').firstOrNull;
        if (pick != null) {
          meta = (browseId: pick.id, thumb: pick.thumbnail);
          if (mounted) setState(() => _artistMetaCache[key] = meta!);
        }
      } catch (_) {}
    }
    if (!mounted) return;
    if (meta?.browseId != null && meta!.browseId!.isNotEmpty) {
      Navigator.of(context).push(
        cadenzaPageRoute<void>(
          ArtistScreen(
            browseId: meta.browseId!,
            initialName: artistName,
            initialThumb: meta.thumb,
          ),
        ),
      );
    } else {
      ref.read(toastProvider.notifier).show('Could not open "$artistName" right now');
    }
  }

  Widget _buildFollowedArtistsTab(Color accent) {
    final followed = ref.watch(appPrefsProvider.select((p) => p.followedArtists));
    if (followed.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.person_add_alt_1_rounded, size: 42, color: accent.withValues(alpha: 0.55)),
              const SizedBox(height: 12),
              const Text(
                'No followed artists yet',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: CadenzaColors.text),
              ),
              const SizedBox(height: 6),
              const Text(
                'Follow your favorite artists from their profile page to see them here and tune your Home feed.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: CadenzaColors.textSecondary, height: 1.4),
              ),
            ],
          ),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 150),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 2,
        crossAxisSpacing: 12,
        mainAxisSpacing: 14,
        childAspectRatio: 0.78,
      ),
      itemCount: followed.length,
      itemBuilder: (_, idx) {
        final name = followed[idx];
        final key = name.trim().toLowerCase();
        _ensureArtistMeta(name);
        final meta = _artistMetaCache[key];
        final thumb = meta?.thumb ?? '';
        final initial = name.trim().isNotEmpty ? name.trim().substring(0, 1).toUpperCase() : '?';

        return RepaintBoundary(
          child: SpringTap(
            pressedScale: 0.96,
            onTap: () => _openFollowedArtist(name),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                AspectRatio(
                  aspectRatio: 1,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(18),
                    child: Stack(
                      fit: StackFit.expand,
                      children: [
                        if (thumb.isNotEmpty)
                          CachedNetworkImage(
                            imageUrl: thumb,
                            fit: BoxFit.cover,
                            memCacheWidth: 360,
                            memCacheHeight: 360,
                          )
                        else
                          Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  accent.withValues(alpha: 0.28),
                                  CadenzaColors.surfaceElevated,
                                ],
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              initial,
                              style: TextStyle(
                                fontFamily: 'Outfit',
                                fontSize: 42,
                                fontWeight: FontWeight.w900,
                                color: accent,
                              ),
                            ),
                          ),
                        Positioned(
                          top: 8,
                          right: 8,
                          child: GestureDetector(
                            onTap: () async {
                              await ref.read(appPrefsProvider.notifier).toggleFollowArtist(name);
                              ref.read(toastProvider.notifier).show('Unfollowed $name');
                            },
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.62),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.20)),
                              ),
                              child: const Text(
                                'Following',
                                style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.white),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  name,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: CadenzaColors.text),
                ),
                const Text(
                  'Artist · Following',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
