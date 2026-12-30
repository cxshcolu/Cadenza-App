import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/music_provider.dart';
import '../providers/player_provider.dart';
import '../providers/toast_provider.dart';
import '../services/innertube_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/glass_surface.dart';
import '../widgets/song_context_sheet.dart';
import '../widgets/workspace_backdrop.dart';
import 'collection_screen.dart';

final _artistProvider = FutureProvider.family<ArtistData, String>((ref, id) async {
  return ref.read(innerTubeProvider).fetchArtist(id);
});

class ArtistScreen extends ConsumerWidget {
  final String browseId;
  final String initialName;
  final String initialThumb;

  const ArtistScreen({
    super.key,
    required this.browseId,
    required this.initialName,
    required this.initialThumb,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final asyncArtist = ref.watch(_artistProvider(browseId));
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final oledMode = ref.watch(themeSettingsProvider.select((t) => t.oledMode));
    final playingId = ref.watch(playerProvider.select((p) => p.current?.id));
    final isPlaying = ref.watch(playerProvider.select((p) => p.playing));
    final ctrl = ref.read(playerProvider.notifier);
    final top = MediaQuery.of(context).padding.top;

    final name = asyncArtist.asData?.value.name ?? initialName;
    final subtitle = asyncArtist.asData?.value.subtitle ?? '';
    final thumb = (asyncArtist.asData?.value.thumbnail.isNotEmpty ?? false)
        ? asyncArtist.asData!.value.thumbnail
        : initialThumb;

    return Scaffold(
      backgroundColor: oledMode ? Colors.black : CadenzaColors.bg,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const WorkspaceBackdrop(),
          CustomScrollView(
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              // Full-bleed Hero Banner + Circular Avatar + Artist Name + Action Row
              SliverToBoxAdapter(
                child: SizedBox(
                  height: 340 + top,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (thumb.isNotEmpty)
                        ShaderMask(
                          blendMode: BlendMode.dstIn,
                          shaderCallback: (b) => const LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.white, Colors.white, Colors.transparent],
                            stops: [0.0, 0.56, 1.0],
                          ).createShader(b),
                          child: CachedNetworkImage(imageUrl: thumb, fit: BoxFit.cover),
                        ),
                      // Subtle dark scrim so white text pops cleanly
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x380D0F14), Color(0x000D0F14), Color(0xCC0D0F14)],
                            stops: [0.0, 0.42, 1.0],
                          ),
                        ),
                      ),
                      Positioned(
                        top: top + 10,
                        left: 16,
                        child: SpringTap(
                          pressedScale: 0.92,
                          onTap: () => Navigator.of(context).pop(),
                          child: GlassSurface(
                            borderRadius: 18,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.arrow_back_ios_new_rounded, size: 14, color: Colors.white),
                                SizedBox(width: 6),
                                Text('Back', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
                              ],
                            ),
                          ),
                        ),
                      ),
                      Positioned(
                        left: CadenzaMetrics.gutter,
                        right: CadenzaMetrics.gutter,
                        bottom: 16,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // Circular Artist Avatar with accent aura ring
                            Container(
                              width: 86,
                              height: 86,
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                border: Border.all(color: accent.withValues(alpha: 0.55), width: 2.2),
                                boxShadow: [
                                  BoxShadow(
                                    color: accent.withValues(alpha: 0.24),
                                    blurRadius: 28,
                                    spreadRadius: 1,
                                  ),
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.48),
                                    blurRadius: 22,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                              ),
                              child: ClipOval(
                                child: thumb.isNotEmpty
                                    ? CachedNetworkImage(imageUrl: thumb, fit: BoxFit.cover)
                                    : Container(
                                        color: CadenzaColors.surfaceElevated,
                                        alignment: Alignment.center,
                                        child: CadenzaMark(size: 30, arcColor: accent),
                                      ),
                              ),
                            ),
                            const SizedBox(height: 12),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.verified_rounded, size: 13.5, color: accent),
                                const SizedBox(width: 5),
                                Text(
                                  'ARTIST',
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 1.1,
                                    color: Colors.white.withValues(alpha: 0.72),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 4),
                            Text(
                              name,
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 34,
                                fontWeight: FontWeight.w900,
                                letterSpacing: -0.8,
                                height: 1.05,
                                color: Colors.white,
                              ),
                            ),
                            if (subtitle.isNotEmpty) ...[
                              const SizedBox(height: 4),
                              Text(
                                subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w600,
                                  color: Colors.white.withValues(alpha: 0.78),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              asyncArtist.when(
                loading: () => SliverFillRemaining(
                  child: Center(child: CircularProgressIndicator(color: accent, strokeWidth: 2.5)),
                ),
                error: (_, _) => const SliverFillRemaining(
                  child: Center(
                    child: Text('Could not load artist page.', style: TextStyle(color: CadenzaColors.textSecondary)),
                  ),
                ),
                data: (artist) {
                  // Pick latest album/single from artist shelves for the Latest Release Liquid Glass card
                  BrowseItem? latestRelease;
                  for (final s in artist.shelves) {
                    for (final it in s.items) {
                      if (it.kind == 'album' || it.kind == 'playlist') {
                        latestRelease = it;
                        break;
                      }
                    }
                    if (latestRelease != null) break;
                  }

                  return SliverPadding(
                    padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 150),
                    sliver: SliverList(
                      delegate: SliverChildListDelegate([
                        // Action Row: Accent Play Pill + Liquid Glass Shuffle Circle + Liquid Glass Radio Circle
                        if (artist.topSongs.isNotEmpty) ...[
                          Row(
                            children: [
                              SpringTap(
                                pressedScale: 0.94,
                                onTap: () => ctrl.playList(artist.topSongs, 0),
                                child: Container(
                                  height: 46,
                                  padding: const EdgeInsets.symmetric(horizontal: 24),
                                  decoration: BoxDecoration(
                                    color: accent,
                                    borderRadius: BorderRadius.circular(23),
                                    boxShadow: [
                                      BoxShadow(
                                        color: accent.withValues(alpha: 0.30),
                                        blurRadius: 16,
                                        offset: const Offset(0, 6),
                                      ),
                                    ],
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(Icons.play_arrow_rounded, color: Colors.black, size: 22),
                                      SizedBox(width: 6),
                                      Text('Play', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Colors.black)),
                                    ],
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              SpringTap(
                                pressedScale: 0.90,
                                onTap: () {
                                  final shuffled = List<SongItem>.of(artist.topSongs)..shuffle();
                                  ctrl.playList(shuffled, 0);
                                },
                                child: SizedBox(
                                  width: 46,
                                  height: 46,
                                  child: GlassSurface(
                                    borderRadius: 23,
                                    child: const Center(
                                      child: Icon(Icons.shuffle_rounded, size: 20, color: Colors.white),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              SpringTap(
                                pressedScale: 0.90,
                                onTap: () {
                                  final first = artist.topSongs.first;
                                  playSongWithRadio(ref, first);
                                  ref.read(toastProvider.notifier).show('Playing $name Radio');
                                },
                                child: SizedBox(
                                  width: 46,
                                  height: 46,
                                  child: GlassSurface(
                                    borderRadius: 23,
                                    child: const Center(
                                      child: Icon(Icons.sensors_rounded, size: 20, color: Colors.white),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 18),
                        ],

                        // Liquid Glass Latest Release Card + About Card (matching Desktop artist.rs)
                        if (latestRelease != null) ...[
                          SpringTap(
                            pressedScale: 0.98,
                            onTap: () => Navigator.of(context).push(
                              cadenzaCollectionRoute<void>(
                                (routeAnim) => CollectionScreen(
                                  browseId: latestRelease!.id,
                                  initialTitle: latestRelease.title,
                                  initialThumb: latestRelease.thumbnail,
                                  heroTag: 'collection-art-${latestRelease.id}',
                                  routeAnimation: routeAnim,
                                ),
                              ),
                            ),
                            child: GlassSurface(
                              borderRadius: 22,
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Text(
                                    'Latest Release',
                                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                                  ),
                                  const SizedBox(height: 12),
                                  Row(
                                    children: [
                                      Hero(
                                        tag: 'collection-art-${latestRelease.id}',
                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(12),
                                          child: SizedBox(
                                            width: 68,
                                            height: 68,
                                            child: latestRelease.thumbnail.isNotEmpty
                                                ? CachedNetworkImage(imageUrl: latestRelease.thumbnail, fit: BoxFit.cover)
                                                : Container(color: CadenzaColors.surfaceElevated),
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment: CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              latestRelease.title,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Colors.white),
                                            ),
                                            if (latestRelease.subtitle.isNotEmpty) ...[
                                              const SizedBox(height: 3),
                                              Text(
                                                latestRelease.subtitle,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                                              ),
                                            ],
                                          ],
                                        ),
                                      ),
                                      const Icon(Icons.chevron_right_rounded, color: CadenzaColors.textTertiary),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                        ],

                        GlassSurface(
                          borderRadius: 22,
                          padding: const EdgeInsets.all(16),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'About',
                                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                subtitle.isNotEmpty ? '$name · $subtitle' : '$name on YouTube Music.',
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13, height: 1.4, color: CadenzaColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 22),

                        // Top Songs
                        if (artist.topSongs.isNotEmpty) ...[
                          const Row(
                            children: [
                              Text('Top songs', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800)),
                              SizedBox(width: 4),
                              Icon(Icons.chevron_right_rounded, size: 20, color: CadenzaColors.textSecondary),
                            ],
                          ),
                          const SizedBox(height: 8),
                          for (var i = 0; i < artist.topSongs.length && i < 8; i++)
                            _topSongRow(
                              context: context,
                              ref: ref,
                              song: artist.topSongs[i],
                              active: artist.topSongs[i].id == playingId,
                              isPlaying: isPlaying,
                              accent: accent,
                              onTap: () => ctrl.playList(artist.topSongs, i),
                            ),
                          const SizedBox(height: 20),
                        ],

                        // Artist Shelves: Albums, Singles & EPs, 16:9 Videos, Featured on / Playlists, Fans might also like
                        for (final shelf in artist.shelves) ...[
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  shelf.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800),
                                ),
                              ),
                              const Icon(Icons.chevron_right_rounded, size: 20, color: CadenzaColors.textSecondary),
                            ],
                          ),
                          const SizedBox(height: 10),
                          _buildShelfCarousel(context, ref, shelf, accent),
                          const SizedBox(height: 20),
                        ],
                      ]),
                    ),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _topSongRow({
    required BuildContext context,
    required WidgetRef ref,
    required SongItem song,
    required bool active,
    required bool isPlaying,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return ListTile(
      contentPadding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
      leading: ClipRRect(
        borderRadius: BorderRadius.circular(10),
        child: SizedBox(
          width: 48,
          height: 48,
          child: Stack(
            fit: StackFit.expand,
            children: [
              song.thumbnail.isNotEmpty
                  ? CachedNetworkImage(imageUrl: song.thumbnail, fit: BoxFit.cover)
                  : Container(
                      color: CadenzaColors.surfaceElevated,
                      alignment: Alignment.center,
                      child: CadenzaMark(size: 18, arcColor: accent),
                    ),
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
        song.title,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: active ? accent : Colors.white,
        ),
      ),
      subtitle: Text(
        song.artist,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
      ),
      trailing: IconButton(
        icon: const Icon(Icons.more_horiz_rounded, size: 20, color: CadenzaColors.textSecondary),
        onPressed: () => showSongContextSheet(context, ref, song),
      ),
      onTap: onTap,
      onLongPress: () => showSongContextSheet(context, ref, song),
    );
  }

  Widget _buildShelfCarousel(
    BuildContext context,
    WidgetRef ref,
    HomeSection shelf,
    Color accent,
  ) {
    final lower = shelf.title.toLowerCase();
    final isVideoShelf = lower.contains('video');
    final isArtistShelf = lower.contains('fans') || lower.contains('similar') || lower.contains('artist');

    if (isVideoShelf) {
      return SizedBox(
        height: 152,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: shelf.items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 12),
          itemBuilder: (_, idx) {
            final it = shelf.items[idx];
            return SpringTap(
              pressedScale: 0.96,
              onTap: () {
                if (it.song != null) playSongWithRadio(ref, it.song!);
              },
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  width: 224,
                  height: 148,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (it.thumbnail.isNotEmpty)
                        CachedNetworkImage(imageUrl: it.thumbnail, fit: BoxFit.cover)
                      else
                        Container(color: CadenzaColors.surfaceElevated),
                      const DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Color(0x990D0F14), Colors.transparent, Color(0x660D0F14)],
                          ),
                        ),
                      ),
                      Positioned(
                        left: 12,
                        right: 12,
                        top: 10,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              it.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.white),
                            ),
                            if (it.subtitle.isNotEmpty)
                              Text(
                                it.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                              ),
                          ],
                        ),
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

    return SizedBox(
      height: isArtistShelf ? 174 : 196,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        itemCount: shelf.items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 12),
        itemBuilder: (_, idx) {
          final it = shelf.items[idx];
          final roundArt = isArtistShelf || it.kind == 'artist';
          return SpringTap(
            pressedScale: 0.96,
            onTap: () {
              if (it.song != null) {
                playSongWithRadio(ref, it.song!);
              } else if (it.kind == 'artist') {
                Navigator.of(context).push(
                  cadenzaPageRoute<void>(
                    ArtistScreen(
                      browseId: it.id,
                      initialName: it.title,
                      initialThumb: it.thumbnail,
                    ),
                  ),
                );
              } else {
                Navigator.of(context).push(
                  cadenzaCollectionRoute<void>(
                    (routeAnim) => CollectionScreen(
                      browseId: it.id,
                      initialTitle: it.title,
                      initialThumb: it.thumbnail,
                      heroTag: 'collection-art-${it.id}',
                      routeAnimation: routeAnim,
                    ),
                  ),
                );
              }
            },
            child: SizedBox(
              width: roundArt ? 124 : 138,
              child: Column(
                crossAxisAlignment: roundArt ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                children: [
                  Hero(
                    tag: roundArt ? 'artist-card-${it.id}-$idx' : 'collection-art-${it.id}',
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(roundArt ? 62 : 14),
                      child: SizedBox(
                        width: roundArt ? 124 : 138,
                        height: roundArt ? 124 : 138,
                        child: it.thumbnail.isNotEmpty
                            ? CachedNetworkImage(imageUrl: it.thumbnail, fit: BoxFit.cover)
                            : Container(
                                color: CadenzaColors.surfaceElevated,
                                alignment: Alignment.center,
                                child: CadenzaMark(size: 28, arcColor: accent),
                              ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    it.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: roundArt ? TextAlign.center : TextAlign.start,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white),
                  ),
                  if (it.subtitle.isNotEmpty)
                    Text(
                      it.subtitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      textAlign: roundArt ? TextAlign.center : TextAlign.start,
                      style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                    ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
