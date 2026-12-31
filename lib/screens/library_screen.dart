import 'dart:io';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/player_provider.dart';
import '../providers/toast_provider.dart';
import '../services/innertube_service.dart';
import '../services/library_db.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/glass_surface.dart';
import 'collection_screen.dart';

class LibraryScreen extends ConsumerStatefulWidget {
  const LibraryScreen({super.key});

  @override
  ConsumerState<LibraryScreen> createState() => _LibraryScreenState();
}

class _LibraryScreenState extends ConsumerState<LibraryScreen> {
  int _tab = 0; // 0: Playlists, 1: Liked, 2: History
  UserPlaylist? _openPlaylist;
  bool _openDownloads = false;
  bool _addingSongs = false;
  final TextEditingController _addQueryCtrl = TextEditingController();
  List<BrowseItem> _addSearchHits = const [];

  @override
  void dispose() {
    _addQueryCtrl.dispose();
    super.dispose();
  }

  static const _tabs = ['Playlists', 'Liked', 'History'];

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final rounding = ref.watch(themeSettingsProvider.select((t) => t.coverRounding));
    final playingId = ref.watch(playerProvider.select((p) => p.current?.id));
    final ctrl = ref.read(playerProvider.notifier);
    final top = MediaQuery.of(context).padding.top;

    Widget activeView;
    String viewKey;
    if (_openDownloads) {
      viewKey = 'downloads';
      activeView = _detailHeader(
        title: 'Offline downloads',
        songs: lib.downloads,
        empty: 'No offline downloads yet',
        accent: accent,
        playingId: playingId,
        ctrl: ctrl,
        top: top,
        onBack: () => setState(() => _openDownloads = false),
        showDeleteDownload: true,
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
                '${lib.playlists.length} playlists · ${lib.likedSongs.length} liked songs',
                style: const TextStyle(fontSize: 13, color: CadenzaColors.textSecondary),
              ),
              const SizedBox(height: 14),
              // Segmented glass pill bar (Playlists | Liked | History)
              GlassSurface(
                borderRadius: 16,
                padding: const EdgeInsets.all(4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (var i = 0; i < _tabs.length; i++)
                      GestureDetector(
                        onTap: () => setState(() => _tab = i),
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 8),
                          decoration: BoxDecoration(
                            color: _tab == i ? Colors.white : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: Text(
                            _tabs[i],
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w700,
                              color: _tab == i ? Colors.black : CadenzaColors.text,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        Expanded(
          child: switch (_tab) {
            0 => _buildPlaylistsGrid(lib, accent, rounding),
            1 => _songListView(lib.likedSongs, 'No liked songs yet', playingId, accent, ctrl),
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
    await showDialog<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDlgState) => AlertDialog(
          backgroundColor: const Color(0xFF141824),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: const Text('Import Playlist', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Paste a YouTube / YouTube Music playlist URL or a shared Cadenza playlist link.',
                style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: urlCtrl,
                autofocus: true,
                style: const TextStyle(color: Colors.white, fontSize: 13.5),
                decoration: InputDecoration(
                  hintText: 'https://music.youtube.com/playlist?list=...',
                  hintStyle: const TextStyle(color: CadenzaColors.textTertiary, fontSize: 12.5),
                  filled: true,
                  fillColor: Colors.white.withValues(alpha: 0.07),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(12), borderSide: BorderSide.none),
                ),
              ),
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
                      setDlgState(() => importing = true);
                      try {
                        final uri = Uri.tryParse(raw);
                        final libCtrl = ref.read(libraryProvider.notifier);
                        final yt = ref.read(innerTubeProvider);
                        if (uri != null && uri.queryParameters.containsKey('list')) {
                          final listId = uri.queryParameters['list']!;
                          final browseId = listId.startsWith('VL') ? listId : 'VL$listId';
                          final col = await yt.fetchCollection(browseId);
                          if (col.songs.isEmpty) {
                            ref.read(toastProvider.notifier).show('No playable tracks found in that playlist.');
                          } else {
                            final name = col.title.isNotEmpty ? col.title : 'Imported YT Playlist';
                            await libCtrl.saveQueueAsPlaylist(name, col.songs);
                            ref.read(toastProvider.notifier).show('Imported "$name" (${col.songs.length} tracks)');
                          }
                        } else if (uri != null && uri.queryParameters.containsKey('ids')) {
                          final name = (uri.queryParameters['pl'] ?? 'Shared Playlist').replaceAll('+', ' ');
                          final ids = uri.queryParameters['ids']!.split(',').where((s) => s.trim().isNotEmpty).take(50).toList();
                          final songs = <SongItem>[];
                          for (final id in ids) {
                            songs.add(SongItem(id: id.trim(), title: 'Track ${songs.length + 1}', artist: 'Shared Track', thumbnail: 'https://i.ytimg.com/vi/${id.trim()}/hqdefault.jpg'));
                          }
                          if (songs.isNotEmpty) {
                            await libCtrl.saveQueueAsPlaylist(name, songs);
                            ref.read(toastProvider.notifier).show('Imported shared playlist "$name" (${songs.length} tracks)');
                          }
                        } else {
                          ref.read(toastProvider.notifier).show('Unsupported link. Paste a YouTube playlist or Cadenza link.');
                        }
                        if (ctx.mounted) Navigator.of(ctx).pop();
                      } catch (_) {
                        ref.read(toastProvider.notifier).show('Could not import playlist. Make sure it is public.');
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

  Widget _buildPlaylistsGrid(LibraryState lib, Color accent, double rounding) {
    final cards = <Widget>[
      // 1. Liked songs (warm amber gradient card with white heart outline)
      _squareCard(
        rounding: rounding,
        title: 'Liked songs',
        subtitle: '${lib.likedSongs.length} songs',
        onTap: () => setState(() => _tab = 1),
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
      // 2. Offline downloads / Local files
      _squareCard(
        rounding: rounding,
        title: 'Local & offline',
        subtitle: '${lib.downloads.length} on this device',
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
      // 2b. Smart Auto-Playlist: Most Played
      if (lib.stats.topTracks.isNotEmpty)
        _squareCard(
          rounding: rounding,
          title: 'Most played',
          subtitle: '${lib.stats.topTracks.length} top cuts',
          onTap: () {
            final topSongs = lib.stats.topTracks
                .map((e) => SongItem(id: e.id, title: e.title, artist: e.subtitle, thumbnail: e.thumbnail))
                .toList();
            Navigator.of(context).push(
              cadenzaCollectionRoute<void>(
                (routeAnim) => CollectionScreen(
                  browseId: 'smart-most-played',
                  initialTitle: 'Most Played',
                  initialSubtitle: 'Smart playlist · Updated automatically from your listening stats',
                  initialThumb: topSongs.first.thumbnail,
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
                colors: [Color(0xFF7C3AED), Color(0xFF1E1B4B)],
              ),
            ),
            alignment: Alignment.center,
            child: const Icon(Icons.local_fire_department_rounded, size: 50, color: Colors.white),
          ),
        ),
      // 2c. Smart Auto-Playlist: Recently Added
      if (lib.likedSongs.isNotEmpty)
        _squareCard(
          rounding: rounding,
          title: 'Recently added',
          subtitle: 'Latest ${lib.likedSongs.take(25).length} likes',
          onTap: () {
            final latest = lib.likedSongs.take(25).toList();
            Navigator.of(context).push(
              cadenzaCollectionRoute<void>(
                (routeAnim) => CollectionScreen(
                  browseId: 'smart-recently-added',
                  initialTitle: 'Recently Added',
                  initialSubtitle: 'Smart playlist · Your latest saved tracks',
                  initialThumb: latest.first.thumbnail,
                  preloadedSongs: latest,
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
                colors: [Color(0xFF0F766E), Color(0xFF134E4A)],
              ),
            ),
            alignment: Alignment.center,
            child: const Icon(Icons.auto_awesome_rounded, size: 48, color: Colors.white),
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
            child: Stack(
              fit: StackFit.expand,
              children: [
              if (pl.coverPath != null && pl.coverPath!.isNotEmpty && File(pl.coverPath!).existsSync())
                Image.file(File(pl.coverPath!), fit: BoxFit.cover, cacheWidth: 360)
              else if (pl.coverPath != null && pl.coverPath!.startsWith('http'))
                CachedNetworkImage(
                  imageUrl: pl.coverPath!,
                  fit: BoxFit.cover,
                  memCacheWidth: 360,
                  memCacheHeight: 360,
                )
              else if (pl.songs.isNotEmpty && pl.songs.first.thumbnail.isNotEmpty)
                ImageFiltered(
                  imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                  child: CachedNetworkImage(
                    imageUrl: pl.songs.first.thumbnail,
                    fit: BoxFit.cover,
                    memCacheWidth: 240,
                    memCacheHeight: 240,
                    color: Colors.black.withValues(alpha: 0.35),
                    colorBlendMode: BlendMode.darken,
                  ),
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

  Widget _detailHeader({
    required String title,
    required List<SongItem> songs,
    required String empty,
    required Color accent,
    required String? playingId,
    required PlayerController ctrl,
    required double top,
    required VoidCallback onBack,
    bool showDeleteDownload = false,
  }) {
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
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.fade,
                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800),
                ),
              ),
              if (songs.isNotEmpty)
                FilledButton.icon(
                  onPressed: () => ctrl.playList(songs, 0),
                  style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                  icon: const Icon(Icons.play_arrow_rounded, size: 18),
                  label: const Text('Play', style: TextStyle(fontWeight: FontWeight.w800)),
                ),
            ],
          ),
        ),
        Expanded(
          child: _songListView(songs, empty, playingId, accent, ctrl, showDeleteDownload: showDeleteDownload),
        ),
      ],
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
              : Text(s.formattedDuration, style: const TextStyle(color: CadenzaColors.textTertiary, fontSize: 12)),
          onTap: () => ctrl.playList(songs, i),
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
}
