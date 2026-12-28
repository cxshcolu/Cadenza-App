import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/player_provider.dart';
import '../providers/prefs_provider.dart';
import '../providers/toast_provider.dart';
import '../services/discord_rpc_service.dart';
import '../services/innertube_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_daily_mix_cover.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/glass_surface.dart';
import '../widgets/song_context_sheet.dart';
import 'artist_screen.dart';
import 'collection_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});

  @override
  ConsumerState<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends ConsumerState<HomeScreen> {
  static const _mixColors = <Color>[
    Color(0xFFF5A623), // MIX 01 Amber
    Color(0xFF7C9BFF), // MIX 02 Periwinkle
    Color(0xFFF48FB1), // MIX 03 Rose
    Color(0xFF6EE7B7), // MIX 04 Mint
    Color(0xFFFDBA74), // MIX 05 Peach
    Color(0xFFC4B5FD), // MIX 06 Lavender
  ];

  List<SongItem> _buildShuffleMixQueue(List<SongItem> feedSongs, LibraryState lib) {
    final seen = <String>{};
    final base = <SongItem>[
      for (final s in [...lib.likedSongs, ...lib.recent, ...feedSongs])
        if (s.id.isNotEmpty && seen.add(s.id)) s,
    ];
    base.shuffle();
    return base;
  }

  List<SongItem> _buildQuickPicks(List<SongItem> feedSongs, LibraryState lib, String? excludeId) {
    final seen = <String>{};
    if (excludeId != null && excludeId.isNotEmpty) seen.add(excludeId);
    final out = <SongItem>[];
    for (final s in [...lib.recent, ...lib.likedSongs, ...feedSongs]) {
      if (s.id.isEmpty || !seen.add(s.id)) continue;
      out.add(s);
      if (out.length >= 6) break;
    }
    return out;
  }

  String _eyebrowForShelf(String title) {
    final lower = title.toLowerCase();
    if (lower.startsWith('because you like')) return 'YOUR FAVORITE ARTISTS';
    if (lower.startsWith('because you listen to')) return 'CURATED FOR YOUR TASTE';
    if (lower.contains('more like')) return 'SIMILAR ARTISTS';
    return 'DISCOVERY';
  }

  @override
  Widget build(BuildContext context) {
    final feedAsync = ref.watch(homeFeedProvider);
    final lib = ref.watch(libraryProvider);
    final theme = ref.watch(themeSettingsProvider);
    final accent = theme.accent;
    final rounding = theme.coverRounding;
    final playingId = ref.watch(playerProvider).current?.id;
    final prefs = ref.watch(appPrefsProvider);
    final discord = ref.watch(discordRpcProvider);
    final top = MediaQuery.of(context).padding.top;

    final userName = prefs.profileName.isNotEmpty
        ? prefs.profileName
        : (discord.displayName ?? discord.username ?? '');

    return RefreshIndicator(
      color: accent,
      backgroundColor: CadenzaColors.surface,
      displacement: top + 36,
      onRefresh: () async {
        ref.invalidate(homeFeedProvider);
        await ref.read(homeFeedProvider.future);
      },
      child: CustomScrollView(
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 16, CadenzaMetrics.gutter, 20),
            sliver: SliverToBoxAdapter(
              child: feedAsync.when(
                loading: () => _buildHomeHero(
                  userName: userName,
                  accent: accent,
                  lib: lib,
                  feedSongs: const [],
                  onShuffleMix: null,
                ),
                error: (_, _) => _buildHomeHero(
                  userName: userName,
                  accent: accent,
                  lib: lib,
                  feedSongs: const [],
                  onShuffleMix: () => ref.invalidate(homeFeedProvider),
                ),
                data: (sections) {
                  final songs = sections
                      .expand((s) => s.items)
                      .where((i) => i.song != null)
                      .map((i) => i.song!)
                      .toList();
                  return _buildHomeHero(
                    userName: userName,
                    accent: accent,
                    lib: lib,
                    feedSongs: songs,
                    onShuffleMix: (songs.isEmpty && lib.likedSongs.isEmpty)
                        ? null
                        : () {
                            final queue = _buildShuffleMixQueue(songs, lib);
                            if (queue.isNotEmpty) {
                              ref.read(playerProvider.notifier).playList(queue, 0);
                              ref.read(toastProvider.notifier).show('Playing Shuffle Mix');
                            }
                          },
                  );
                },
              ),
            ),
          ),

          feedAsync.when(
            loading: () => SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircularProgressIndicator(color: accent, strokeWidth: 2.5),
                    const SizedBox(height: 12),
                    const Text('Tuning your mixes…', style: TextStyle(color: CadenzaColors.textSecondary, fontSize: 13)),
                  ],
                ),
              ),
            ),
            error: (_, _) => SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 28),
                  child: GlassSurface(
                    borderRadius: 20,
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text('Couldn’t reach YouTube Music', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
                        const SizedBox(height: 6),
                        const Text('Pull down or tap Retry to reconnect.', style: TextStyle(color: CadenzaColors.textSecondary, fontSize: 13)),
                        const SizedBox(height: 14),
                        FilledButton(
                          onPressed: () => ref.invalidate(homeFeedProvider),
                          style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                          child: const Text('Retry', style: TextStyle(fontWeight: FontWeight.w700)),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            data: (sections) {
              final poolSeen = <String>{};
              final pool = <SongItem>[];
              for (final s in [
                ...sections.expand((sec) => sec.items).where((i) => i.song != null).map((i) => i.song!),
                ...lib.likedSongs,
                ...lib.recent,
              ]) {
                if (s.id.isNotEmpty && poolSeen.add(s.id)) pool.add(s);
              }

              // Exact Desktop strided 30-track Daily Mixes (`home.rs:145`)
              final mixes = <List<SongItem>>[];
              if (pool.isNotEmpty) {
                final mixCount = 6.clamp(1, pool.length);
                final target = 30.clamp(1, pool.length);
                for (var b = 0; b < mixCount; b++) {
                  final bucket = <SongItem>[];
                  final inMix = <String>{};
                  final stride = b * 2 + 3;
                  var cursor = (b * 7 + 5) % pool.length;
                  for (var step = 0; step < pool.length && bucket.length < target; step++) {
                    final cand = pool[cursor];
                    if (inMix.add(cand.id)) bucket.add(cand);
                    cursor = (cursor + stride) % pool.length;
                  }
                  if (bucket.isNotEmpty) mixes.add(bucket);
                }
              }

              return SliverList(
                delegate: SliverChildListDelegate([
                  // Your Mixes (MIX 01..MIX 06)
                  if (mixes.isNotEmpty) ...[
                    const Padding(
                      padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 0, CadenzaMetrics.gutter, 12),
                      child: Text(
                        'Your Mixes',
                        style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: CadenzaColors.text, letterSpacing: -0.3),
                      ),
                    ),
                    SizedBox(
                      height: 214,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                        itemCount: mixes.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (_, idx) {
                          final songs = mixes[idx];
                          final color = _mixColors[idx % _mixColors.length];
                          final artists = songs
                              .map((s) => s.artist)
                              .where((a) => a.isNotEmpty)
                              .toSet()
                              .take(3)
                              .join(', ');
                          return _DailyMixCard(
                            number: idx + 1,
                            color: color,
                            thumbnail: songs.first.thumbnail,
                            artists: artists.isEmpty ? 'Tuned for you' : artists,
                            rounding: rounding,
                            onTap: () => Navigator.of(context).push(
                              cadenzaCollectionRoute<void>(
                                (routeAnim) => CollectionScreen(
                                  browseId: 'daily-mix-${idx + 1}',
                                  initialTitle: 'Daily Mix ${idx + 1}',
                                  initialSubtitle: 'Made for you by Cadenza · ${artists.isEmpty ? 'Tuned for you' : artists}',
                                  initialThumb: songs.first.thumbnail,
                                  preloadedSongs: songs,
                                  heroTag: 'collection-art-daily-mix-${idx + 1}',
                                  routeAnimation: routeAnim,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 20),
                  ],

                  // Horizontal Shelves with uppercase Eyebrow Labels (matching Desktop & Screenshot 1)
                  for (final sec in sections) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 2, CadenzaMetrics.gutter, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _eyebrowForShelf(sec.title),
                            style: const TextStyle(
                              fontSize: 10.5,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.0,
                              color: CadenzaColors.textSecondary,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  sec.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    fontSize: 19,
                                    fontWeight: FontWeight.w800,
                                    color: CadenzaColors.text,
                                    letterSpacing: -0.3,
                                  ),
                                ),
                              ),
                              const Icon(Icons.chevron_right_rounded, color: CadenzaColors.textSecondary, size: 20),
                            ],
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      height: 204,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                        itemCount: sec.items.length,
                        separatorBuilder: (_, _) => const SizedBox(width: 14),
                        itemBuilder: (context, idx) {
                          final item = sec.items[idx];
                          final active = item.song != null && item.song!.id == playingId;
                          return _ShelfCard(
                            item: item,
                            active: active,
                            accent: accent,
                            rounding: rounding,
                            onTap: () => _handleItemTap(context, ref, item),
                            onLongPress: item.song != null
                                ? () => showSongContextSheet(context, ref, item.song!)
                                : null,
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 18),
                  ],

                  const SizedBox(height: 150),
                ]),
              );
            },
          ),
        ],
      ),
    );
  }

  Widget _buildHomeHero({
    required String userName,
    required Color accent,
    required LibraryState lib,
    required List<SongItem> feedSongs,
    required VoidCallback? onShuffleMix,
  }) {
    final playerState = ref.watch(playerProvider);
    final current = playerState.current;
    final resumeSong = current ?? (lib.recent.isNotEmpty ? lib.recent.first : (lib.likedSongs.isNotEmpty ? lib.likedSongs.first : null));
    final isPlayingResume = current != null && playerState.playing;
    final progress = current != null ? playerState.progress : 0.0;
    final quickPicks = _buildQuickPicks(feedSongs, lib, resumeSong?.id);
    final onAccent = accent.computeLuminance() > 0.65 ? const Color(0xFF0A0D14) : Colors.white;

    final h = DateTime.now().hour;
    final suffix = h < 12 ? 'ready for today?' : (h < 18 ? 'what’s the vibe?' : 'time to unwind.');
    final greetLine = userName.isNotEmpty ? '${_greeting()}, $userName — $suffix' : '${_greeting()} — $suffix';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: Text(
                greetLine,
                style: const TextStyle(
                  fontSize: 23,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.55,
                  height: 1.18,
                ),
              ),
            ),
            if (onShuffleMix != null) ...[
              const SizedBox(width: 10),
              SpringTap(
                pressedScale: 0.94,
                onTap: onShuffleMix,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: accent.withValues(alpha: 0.36)),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.shuffle_rounded, size: 15, color: accent),
                      const SizedBox(width: 5),
                      Text(
                        'Shuffle',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: accent),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),

        // Continue Listening Hero Card
        if (resumeSong != null)
          SpringTap(
            pressedScale: 0.985,
            onTap: () {
              if (current != null && current.id == resumeSong.id) {
                ref.read(playerProvider.notifier).togglePlay();
              } else {
                playSongWithRadio(ref, resumeSong);
              }
            },
            child: GlassSurface(
              borderRadius: 22,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      accent.withValues(alpha: 0.16),
                      Colors.transparent,
                    ],
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(14),
                          child: SizedBox(
                            width: 64,
                            height: 64,
                            child: resumeSong.thumbnail.isNotEmpty
                                ? CachedNetworkImage(imageUrl: resumeSong.thumbnail, fit: BoxFit.cover)
                                : Container(
                                    color: CadenzaColors.surfaceElevated,
                                    alignment: Alignment.center,
                                    child: CadenzaMark(size: 26, arcColor: accent),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  CadenzaMark.mono(size: 12, color: accent),
                                  const SizedBox(width: 5),
                                  Text(
                                    isPlayingResume ? 'NOW PLAYING' : 'CONTINUE LISTENING',
                                    style: TextStyle(
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 0.9,
                                      color: accent,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                resumeSong.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 17,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: -0.3,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                resumeSong.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          width: 44,
                          height: 44,
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.30),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(
                            isPlayingResume ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: onAccent,
                            size: 25,
                          ),
                        ),
                      ],
                    ),
                    if (current != null && progress > 0.0) ...[
                      const SizedBox(height: 12),
                      ClipRRect(
                        borderRadius: BorderRadius.circular(3),
                        child: LinearProgressIndicator(
                          value: progress,
                          minHeight: 3.5,
                          backgroundColor: Colors.white.withValues(alpha: 0.12),
                          valueColor: AlwaysStoppedAnimation<Color>(accent),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          )
        else
          GlassSurface(
            borderRadius: 22,
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                Container(
                  width: 52,
                  height: 52,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(14),
                  ),
                  alignment: Alignment.center,
                  child: CadenzaMark(size: 26, arcColor: accent),
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('Jump into your mix', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
                      SizedBox(height: 2),
                      Text('Start listening to personalize Cadenza', style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary)),
                    ],
                  ),
                ),
                if (onShuffleMix != null)
                  FilledButton(
                    onPressed: onShuffleMix,
                    style: FilledButton.styleFrom(backgroundColor: accent, foregroundColor: onAccent),
                    child: const Text('Play', style: TextStyle(fontWeight: FontWeight.w800)),
                  ),
              ],
            ),
          ),

        // Quick Picks 2x3 Compact Grid
        if (quickPicks.isNotEmpty) ...[
          const SizedBox(height: 14),
          GridView.builder(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            padding: EdgeInsets.zero,
            gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
              crossAxisCount: 2,
              mainAxisSpacing: 8,
              crossAxisSpacing: 8,
              mainAxisExtent: 56,
            ),
            itemCount: quickPicks.length,
            itemBuilder: (_, i) {
              final s = quickPicks[i];
              final isCur = current?.id == s.id;
              return SpringTap(
                pressedScale: 0.96,
                onTap: () {
                  if (isCur) {
                    ref.read(playerProvider.notifier).togglePlay();
                  } else {
                    playSongWithRadio(ref, s);
                  }
                },
                child: Container(
                  decoration: BoxDecoration(
                    color: isCur ? accent.withValues(alpha: 0.16) : Colors.white.withValues(alpha: 0.065),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(
                      color: isCur ? accent.withValues(alpha: 0.45) : Colors.white.withValues(alpha: 0.09),
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 56,
                        height: 56,
                        child: s.thumbnail.isNotEmpty
                            ? CachedNetworkImage(imageUrl: s.thumbnail, fit: BoxFit.cover)
                            : Container(
                                color: CadenzaColors.surfaceElevated,
                                alignment: Alignment.center,
                                child: CadenzaMark(size: 18, arcColor: accent),
                              ),
                      ),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                s.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: isCur ? accent : Colors.white,
                                ),
                              ),
                              Text(
                                s.artist,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11, color: CadenzaColors.textSecondary),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ],
    );
  }

  void _handleItemTap(BuildContext context, WidgetRef ref, BrowseItem item) {
    if (item.song != null) {
      playSongWithRadio(ref, item.song!);
    } else if (item.kind == 'artist') {
      Navigator.of(context).push(
        cadenzaLiquidRevealRoute<void>(
          ArtistScreen(
            browseId: item.id,
            initialName: item.title,
            initialThumb: item.thumbnail,
          ),
        ),
      );
    } else if (item.kind == 'album' || item.kind == 'playlist') {
      Navigator.of(context).push(
        cadenzaCollectionRoute<void>(
          (routeAnim) => CollectionScreen(
            browseId: item.id,
            initialTitle: item.title,
            initialThumb: item.thumbnail,
            heroTag: 'collection-art-${item.id}',
            routeAnimation: routeAnim,
          ),
        ),
      );
    }
  }

  String _greeting() {
    final h = DateTime.now().hour;
    if (h < 12) return 'Good morning';
    if (h < 18) return 'Good afternoon';
    return 'Good evening';
  }
}

class _DailyMixCard extends StatelessWidget {
  final int number;
  final Color color;
  final String thumbnail;
  final String artists;
  final double rounding;
  final VoidCallback onTap;

  const _DailyMixCard({
    required this.number,
    required this.color,
    required this.thumbnail,
    required this.artists,
    required this.rounding,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return SpringTap(
      pressedScale: 0.94,
      onTap: onTap,
      child: SizedBox(
        width: 152,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Hero(
              tag: 'collection-art-daily-mix-$number',
              child: CadenzaDailyMixCover(
                number: number,
                color: color,
                thumbnail: thumbnail,
                size: 152,
                borderRadius: rounding,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Daily Mix $number',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: CadenzaColors.text),
            ),
            const SizedBox(height: 1),
            Text(
              artists,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}

class _ShelfCard extends StatelessWidget {
  final BrowseItem item;
  final bool active;
  final Color accent;
  final double rounding;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _ShelfCard({
    required this.item,
    required this.active,
    required this.accent,
    required this.rounding,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    final isArtist = item.kind == 'artist';
    return SpringTap(
      pressedScale: 0.96,
      onTap: onTap,
      onLongPress: onLongPress,
      child: SizedBox(
        width: 146,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            () {
              final art = ClipRRect(
                borderRadius: BorderRadius.circular(isArtist ? 73 : rounding),
                child: SizedBox(
                  width: 146,
                  height: 146,
                  child: item.thumbnail.isNotEmpty
                      ? CachedNetworkImage(imageUrl: item.thumbnail, fit: BoxFit.cover)
                      : Container(
                          color: CadenzaColors.surfaceElevated,
                          alignment: Alignment.center,
                          child: CadenzaMark(size: 36, arcColor: accent),
                        ),
                ),
              );
              return (item.kind == 'album' || item.kind == 'playlist')
                  ? Hero(tag: 'collection-art-${item.id}', child: art)
                  : art;
            }(),
            const SizedBox(height: 8),
            Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600, color: active ? accent : CadenzaColors.text),
            ),
            const SizedBox(height: 2),
            Text(
              item.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
            ),
          ],
        ),
      ),
    );
  }
}
