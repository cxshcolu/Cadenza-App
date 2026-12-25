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
  bool _vibeOpen = false;
  String _flowSource = 'Your Taste';
  String _flowMood = 'All Vibes';
  String _flowFreshness = 'Balanced';

  static const _sources = ['Your Taste', 'Recommended', 'Discovery Mix', 'Throwbacks'];
  static const _moods = ['All Vibes', 'Chill', 'Late Night', 'Hype', 'Focus', 'R&B', 'Hip-Hop', 'Pop', 'Indie'];
  static const _freshness = ['Familiar', 'Balanced', 'Mostly New'];

  static const _moodKeywords = <String, List<String>>{
    'Chill': ['chill', 'lofi', 'acoustic', 'soft', 'dream', 'slow', 'calm'],
    'Late Night': ['night', 'midnight', 'moon', 'dark', 'after', 'sza', 'weeknd', 'frank', 'brent'],
    'Hype': ['hype', 'remix', 'club', 'trap', 'future', 'travis', 'drake', 'tecca'],
    'Focus': ['focus', 'study', 'piano', 'ambient', 'classical', 'einaudi'],
    'R&B': ['r&b', 'soul', 'sza', 'weeknd', 'brent', 'frank', 'bryson'],
    'Hip-Hop': ['hip', 'rap', 'drake', 'kendrick', 'future', 'travis', 'lil', 'post malone'],
    'Pop': ['pop', 'taylor', 'ariana', 'billie', 'sabrina', 'bruno', 'dua'],
    'Indie': ['indie', 'arctic', 'tame', 'clairo', 'cigarettes'],
  };

  static const _mixColors = <Color>[
    Color(0xFFF5A623), // MIX 01 Amber
    Color(0xFF7C9BFF), // MIX 02 Periwinkle
    Color(0xFFF48FB1), // MIX 03 Rose
    Color(0xFF6EE7B7), // MIX 04 Mint
    Color(0xFFFDBA74), // MIX 05 Peach
    Color(0xFFC4B5FD), // MIX 06 Lavender
  ];

  List<SongItem> _buildFlowQueue(List<SongItem> feedSongs, LibraryState lib) {
    final taste = [...lib.likedSongs, ...lib.recent];
    List<SongItem> base = switch (_flowSource) {
      'Your Taste' => [...taste, ...feedSongs],
      'Recommended' => [...feedSongs, ...taste],
      'Discovery Mix' => feedSongs.where((s) => !lib.likedIds.contains(s.id)).toList(),
      _ => [...lib.recent.reversed, ...feedSongs],
    };
    if (base.isEmpty) base = [...feedSongs, ...taste];

    // Deduplicate
    final seen = <String>{};
    base = base.where((s) => s.id.isNotEmpty && seen.add(s.id)).toList();

    // Filter/prioritize by Mood
    final kws = _moodKeywords[_flowMood];
    if (kws != null && kws.isNotEmpty) {
      final matching = <SongItem>[];
      final rest = <SongItem>[];
      for (final s in base) {
        final hay = '${s.title} ${s.artist}'.toLowerCase();
        if (kws.any(hay.contains)) {
          matching.add(s);
        } else {
          rest.add(s);
        }
      }
      base = [...matching, ...rest];
    }

    if (_flowFreshness == 'Mostly New') {
      final fresh = base.where((s) => !lib.likedIds.contains(s.id)).toList()..shuffle();
      final familiar = base.where((s) => lib.likedIds.contains(s.id)).toList();
      base = [...fresh, ...familiar];
    } else if (_flowFreshness == 'Balanced') {
      base.shuffle();
    }
    return base;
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
                loading: () => _buildFlowHero(
                  userName: userName,
                  accent: accent,
                  onPlayFlow: null,
                ),
                error: (_, _) => _buildFlowHero(
                  userName: userName,
                  accent: accent,
                  onPlayFlow: () => ref.invalidate(homeFeedProvider),
                ),
                data: (sections) {
                  final songs = sections
                      .expand((s) => s.items)
                      .where((i) => i.song != null)
                      .map((i) => i.song!)
                      .toList();
                  return _buildFlowHero(
                    userName: userName,
                    accent: accent,
                    onPlayFlow: (songs.isEmpty && lib.likedSongs.isEmpty)
                        ? null
                        : () {
                            final queue = _buildFlowQueue(songs, lib);
                            if (queue.isNotEmpty) {
                              ref.read(playerProvider.notifier).playList(queue, 0);
                              ref.read(toastProvider.notifier).show('Playing Flow · $_flowSource ($_flowMood)');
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

  Widget _buildFlowHero({
    required String userName,
    required Color accent,
    required VoidCallback? onPlayFlow,
  }) {
    final greetLine = userName.isNotEmpty
        ? '${_greeting()}, $userName — time to unwind.'
        : '${_greeting()} — time to unwind.';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          greetLine,
          style: const TextStyle(
            fontSize: 25,
            fontWeight: FontWeight.w800,
            color: Colors.white,
            letterSpacing: -0.6,
            height: 1.18,
          ),
        ),
        const SizedBox(height: 14),
        GlassSurface(
          borderRadius: 22,
          padding: const EdgeInsets.all(18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Stack(
                children: [
                  Positioned(
                    right: -4,
                    bottom: 0,
                    child: IgnorePointer(
                      child: Opacity(
                        opacity: 0.28,
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            for (final h in const [12.0, 22.0, 34.0, 24.0, 42.0])
                              Container(
                                width: 3,
                                height: h,
                                margin: const EdgeInsets.symmetric(horizontal: 2.2),
                                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(2)),
                              ),
                            const SizedBox(width: 6),
                            const CadenzaMark.mono(size: 46, color: Colors.white),
                          ],
                        ),
                      ),
                    ),
                  ),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Flow',
                        style: TextStyle(fontSize: 28, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: -0.7),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        '$_flowSource · $_flowMood',
                        style: const TextStyle(fontSize: 13, color: CadenzaColors.textSecondary),
                      ),
                      const SizedBox(height: 14),
                      Row(
                        children: [
                          FilledButton.icon(
                            onPressed: onPlayFlow,
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.white,
                              foregroundColor: Colors.black,
                              padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            icon: const Icon(Icons.play_arrow_rounded, size: 20),
                            label: const Text('Play Flow', style: TextStyle(fontWeight: FontWeight.w800)),
                          ),
                          const SizedBox(width: 10),
                          OutlinedButton.icon(
                            onPressed: () => setState(() => _vibeOpen = !_vibeOpen),
                            style: OutlinedButton.styleFrom(
                              foregroundColor: _vibeOpen ? Colors.black : Colors.white,
                              backgroundColor: _vibeOpen ? Colors.white : Colors.white.withValues(alpha: 0.10),
                              side: BorderSide(color: Colors.white.withValues(alpha: 0.24)),
                              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                            ),
                            icon: const Icon(Icons.auto_awesome_rounded, size: 16),
                            label: const Text('Vibe', style: TextStyle(fontWeight: FontWeight.w700)),
                          ),
                        ],
                      ),
                    ],
                  ),
                ],
              ),

              // Expandable Flow Vibe Tuning Drawer (`pages/hero.rs`)
              if (_vibeOpen) ...[
                const SizedBox(height: 16),
                const Divider(height: 1, color: Color(0x1FFFFFFF)),
                const SizedBox(height: 14),
                _vibeGroup('SOURCE', _sources, _flowSource, (v) => setState(() => _flowSource = v)),
                const SizedBox(height: 12),
                _vibeGroup('MOOD', _moods, _flowMood, (v) => setState(() => _flowMood = v)),
                const SizedBox(height: 12),
                _vibeGroup('FRESHNESS', _freshness, _flowFreshness, (v) => setState(() => _flowFreshness = v)),
              ],
            ],
          ),
        ),
      ],
    );
  }

  Widget _vibeGroup(String label, List<String> options, String selected, ValueChanged<String> onPick) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 1.0, color: CadenzaColors.textSecondary),
        ),
        const SizedBox(height: 7),
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final opt in options)
              GestureDetector(
                onTap: () => onPick(opt),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 150),
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: selected == opt ? Colors.white : Colors.white.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(11),
                    border: Border.all(color: Colors.white.withValues(alpha: selected == opt ? 1.0 : 0.14)),
                  ),
                  child: Text(
                    opt,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: selected == opt ? Colors.black : Colors.white,
                    ),
                  ),
                ),
              ),
          ],
        ),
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
