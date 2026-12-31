import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/account_provider.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/player_provider.dart';
import '../providers/prefs_provider.dart';
import '../providers/toast_provider.dart';
import '../services/connect_service.dart';
import '../services/discord_rpc_service.dart';
import '../services/innertube_service.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_daily_mix_cover.dart';
import '../widgets/cadenza_mark.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/cadenza_visuals.dart';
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
  String _selectedMood = 'All';
  static const _moods = ['All', 'Chill', 'Workout', 'Late Night', 'Focus', 'Hype'];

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

  String _timeOfDayLabel() {
    final h = DateTime.now().hour;
    if (h >= 5 && h < 11) return 'MORNING DRIVE';
    if (h >= 11 && h < 17) return 'MIDDAY FOCUS';
    if (h >= 17 && h < 22) return 'EVENING UNWIND';
    return 'LATE NIGHT';
  }

  bool _matchesMood(String text, String mood) {
    if (mood == 'All') return true;
    final l = text.toLowerCase();
    return switch (mood) {
      'Chill' => l.contains('r&b') || l.contains('indie') || l.contains('chill') || l.contains('soul') || l.contains('lo-fi') || l.contains('acoustic') || l.contains('sza') || l.contains('frank') || l.contains('weeknd'),
      'Workout' => l.contains('hip-hop') || l.contains('trap') || l.contains('rap') || l.contains('gym') || l.contains('energy') || l.contains('future') || l.contains('travis') || l.contains('central') || l.contains('tecca'),
      'Late Night' => l.contains('night') || l.contains('dark') || l.contains('r&b') || l.contains('weeknd') || l.contains('drake') || l.contains('partynextdoor') || l.contains('brent') || l.contains('cigarettes'),
      'Focus' => l.contains('indie') || l.contains('focus') || l.contains('lo-fi') || l.contains('classical') || l.contains('jazz') || l.contains('instrumental') || l.contains('ambient'),
      'Hype' => l.contains('trap') || l.contains('hip-hop') || l.contains('pop') || l.contains('k-pop') || l.contains('dance') || l.contains('carti') || l.contains('kendrick') || l.contains('baby'),
      _ => true,
    };
  }

  String _eyebrowForShelf(String title) {
    final lower = title.toLowerCase();
    if (lower == 'on repeat') return 'HEAVY ROTATION';
    if (lower == 'forgotten favorites') return 'REDISCOVER';
    if (lower.startsWith('because you like')) return 'YOUR FAVORITE ARTISTS';
    if (lower.startsWith('because you listen to')) return 'CURATED FOR YOUR TASTE';
    if (lower.contains('more like')) return 'SIMILAR ARTISTS';
    return _timeOfDayLabel();
  }

  @override
  Widget build(BuildContext context) {
    final feedAsync = ref.watch(homeFeedProvider);
    final lib = ref.watch(libraryProvider);
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final rounding = ref.watch(themeSettingsProvider.select((t) => t.coverRounding));
    final playingId = ref.watch(playerProvider.select((p) => p.current?.id));
    final isPlaying = ref.watch(playerProvider.select((p) => p.playing));
    final otherDevice = ref.watch(
      connectProvider.select((c) => c.devices.where((d) => !d.isMe).firstOrNull),
    );
    final profileName = ref.watch(appPrefsProvider.select((p) => p.profileName)).trim();
    final acc = ref.watch(accountProvider);
    final discordName = ref.watch(
      discordRpcProvider.select((d) => d.displayName ?? d.username ?? ''),
    );
    final top = MediaQuery.of(context).padding.top;

    final hasCustomName = profileName.isNotEmpty &&
        profileName.toLowerCase() != 'listener' &&
        profileName.toLowerCase() != 'cadenza listener';
    final accountName = (acc.discordDisplayName?.trim().isNotEmpty == true)
        ? acc.discordDisplayName!.trim()
        : (discordName.trim().isNotEmpty
            ? discordName.trim()
            : (acc.googleName?.trim().isNotEmpty == true
                ? acc.googleName!.trim()
                : (acc.discordUsername?.trim().isNotEmpty == true
                    ? acc.discordUsername!.trim()
                    : (acc.googleEmail?.split('@').first ?? ''))));
    final userName = hasCustomName ? profileName : accountName;

    final resumeSong = !isPlaying && lib.recent.isNotEmpty ? lib.recent.first : null;

    return RefreshIndicator(
      color: accent,
      backgroundColor: CadenzaColors.surface,
      displacement: top + 36,
      onRefresh: () async {
        await ref.read(homeFeedProvider.notifier).refresh();
      },
      child: CustomScrollView(
        cacheExtent: 450,
        physics: const AlwaysScrollableScrollPhysics(),
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 14, CadenzaMetrics.gutter, 16),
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
            loading: () => SliverPadding(
              padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 4, CadenzaMetrics.gutter, 40),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // 2x3 Quick Picks Shimmer Grid
                    for (var r = 0; r < 3; r++) ...[
                      Row(
                        children: const [
                          Expanded(child: ShimmerSkeleton(height: 54, borderRadius: 14)),
                          SizedBox(width: 10),
                          Expanded(child: ShimmerSkeleton(height: 54, borderRadius: 14)),
                        ],
                      ),
                      const SizedBox(height: 10),
                    ],
                    const SizedBox(height: 14),
                    const ShimmerSkeleton(width: 140, height: 18, borderRadius: 6),
                    const SizedBox(height: 12),
                    Row(
                      children: const [
                        Expanded(child: ShimmerSkeleton(height: 158, borderRadius: 16)),
                        SizedBox(width: 12),
                        Expanded(child: ShimmerSkeleton(height: 158, borderRadius: 16)),
                      ],
                    ),
                    const SizedBox(height: 22),
                    const ShimmerSkeleton(width: 170, height: 18, borderRadius: 6),
                    const SizedBox(height: 12),
                    for (var i = 0; i < 4; i++) ...[
                      const ShimmerSkeleton(height: 56, borderRadius: 12),
                      const SizedBox(height: 8),
                    ],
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
                    borderRadius: 16,
                    padding: const EdgeInsets.all(20),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Text(
                          'Couldn’t reach YouTube Music',
                          style: TextStyle(
                            fontFamily: 'Outfit',
                            fontSize: 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -0.3,
                          ),
                        ),
                        const SizedBox(height: 6),
                        const Text(
                          'Pull down or tap Retry to reconnect.',
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            color: CadenzaColors.textSecondary,
                            fontSize: 13,
                          ),
                        ),
                        const SizedBox(height: 14),
                        FilledButton(
                          onPressed: () => ref.invalidate(homeFeedProvider),
                          style: FilledButton.styleFrom(
                            backgroundColor: Colors.white,
                            foregroundColor: Colors.black,
                            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                          ),
                          child: const Text(
                            'Retry',
                            style: TextStyle(fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w700),
                          ),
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

              // On Repeat (from listening stats) & Forgotten Favorites (older liked tracks)
              final onRepeatItems = lib.stats.topTracks
                  .where((t) => t.id.isNotEmpty)
                  .take(10)
                  .map((t) => BrowseItem(
                        id: t.id,
                        title: t.title,
                        subtitle: '${t.subtitle} · ${t.plays} plays',
                        thumbnail: t.thumbnail,
                        kind: 'song',
                        song: SongItem(id: t.id, title: t.title, artist: t.subtitle, thumbnail: t.thumbnail),
                      ))
                  .toList();

              final recentIds = lib.recent.take(10).map((s) => s.id).toSet();
              final forgottenItems = lib.likedSongs
                  .where((s) => s.id.isNotEmpty && !recentIds.contains(s.id))
                  .take(10)
                  .map((s) => BrowseItem(
                        id: s.id,
                        title: s.title,
                        subtitle: s.artist,
                        thumbnail: s.thumbnail,
                        kind: 'song',
                        song: s,
                      ))
                  .toList();

              final allSections = <HomeSection>[
                if (onRepeatItems.length >= 3)
                  HomeSection(title: 'On Repeat', items: onRepeatItems),
                ...sections,
                if (forgottenItems.length >= 3)
                  HomeSection(title: 'Forgotten Favorites', items: forgottenItems),
              ];

              final filteredSections = _selectedMood == 'All'
                  ? allSections
                  : [
                      for (final sec in allSections)
                        if (_matchesMood(sec.title, _selectedMood))
                          sec
                        else
                          HomeSection(
                            title: sec.title,
                            items: sec.items
                                .where((it) => _matchesMood('${it.title} ${it.subtitle}', _selectedMood))
                                .toList(),
                          ),
                    ].where((s) => s.items.isNotEmpty).toList();
              final displaySections = filteredSections.isNotEmpty ? filteredSections : allSections;

              return SliverList(
                delegate: SliverChildListDelegate([
                  // Time-of-Day Mood Quick-Filter Chips
                  SizedBox(
                    height: 36,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                      itemCount: _moods.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 8),
                      itemBuilder: (_, idx) {
                        final mood = _moods[idx];
                        final active = _selectedMood == mood;
                        return SpringTap(
                          pressedScale: 0.94,
                          onTap: () => setState(() => _selectedMood = mood),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 200),
                            curve: Curves.easeOutCubic,
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                            decoration: BoxDecoration(
                              color: active ? accent.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.055),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: active ? accent.withValues(alpha: 0.80) : Colors.white.withValues(alpha: 0.10),
                                width: active ? 1.0 : 0.75,
                              ),
                            ),
                            alignment: Alignment.center,
                            child: Text(
                              mood,
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 12.5,
                                fontWeight: active ? FontWeight.w700 : FontWeight.w600,
                                letterSpacing: -0.1,
                                color: active ? accent : CadenzaColors.text.withValues(alpha: 0.88),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 14),

                  // Cadenza Connect Handoff Pill (when Desktop / another device is online)
                  if (otherDevice != null) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 0, CadenzaMetrics.gutter, 14),
                      child: SpringTap(
                        pressedScale: 0.98,
                        onTap: () {
                          ref.read(connectProvider.notifier).selectOutputDevice(otherDevice);
                          ref.read(toastProvider.notifier).show('Handing off to ${otherDevice.deviceName}');
                        },
                        child: GlassSurface(
                          borderRadius: 16,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  accent.withValues(alpha: 0.12),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.16),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: accent.withValues(alpha: 0.34), width: 0.8),
                                  ),
                                  child: Icon(
                                    otherDevice.platform == 'desktop' ? Icons.computer_rounded : Icons.smartphone_rounded,
                                    size: 17,
                                    color: accent,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'CADENZA CONNECT · HANDOFF',
                                        style: TextStyle(
                                          fontFamily: 'PlusJakartaSans',
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.0,
                                          color: accent,
                                        ),
                                      ),
                                      const SizedBox(height: 1),
                                      Text(
                                        'Continue on ${otherDevice.deviceName}',
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.fade,
                                        style: const TextStyle(
                                          fontFamily: 'PlusJakartaSans',
                                          fontSize: 13.5,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -0.1,
                                          color: CadenzaColors.text,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  width: 28,
                                  height: 28,
                                  decoration: BoxDecoration(
                                    color: accent.withValues(alpha: 0.14),
                                    borderRadius: BorderRadius.circular(9),
                                  ),
                                  child: Icon(Icons.arrow_forward_rounded, size: 16, color: accent),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ] else if (resumeSong != null) ...[
                    // Pinned Continue Listening Banner when paused/idle
                    Padding(
                      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 0, CadenzaMetrics.gutter, 14),
                      child: SpringTap(
                        pressedScale: 0.98,
                        onTap: () => playSongWithRadio(ref, resumeSong),
                        child: GlassSurface(
                          borderRadius: 16,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  accent.withValues(alpha: 0.10),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                            child: Row(
                              children: [
                                Container(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.7),
                                  ),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: resumeSong.thumbnail.isNotEmpty
                                        ? CachedNetworkImage(
                                            imageUrl: resumeSong.thumbnail,
                                            width: 42,
                                            height: 42,
                                            memCacheWidth: 144,
                                            memCacheHeight: 144,
                                            fit: BoxFit.cover,
                                          )
                                        : Container(width: 42, height: 42, color: CadenzaColors.surface),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'CONTINUE LISTENING · ${_timeOfDayLabel()}',
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.fade,
                                        style: TextStyle(
                                          fontFamily: 'PlusJakartaSans',
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 0.95,
                                          color: accent,
                                        ),
                                      ),
                                      const SizedBox(height: 1.5),
                                      Text(
                                        '${resumeSong.title} · ${resumeSong.artist}',
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.fade,
                                        style: const TextStyle(
                                          fontFamily: 'PlusJakartaSans',
                                          fontSize: 13.2,
                                          fontWeight: FontWeight.w700,
                                          letterSpacing: -0.1,
                                          color: CadenzaColors.text,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    color: accent,
                                    borderRadius: BorderRadius.circular(11),
                                  ),
                                  child: Icon(
                                    Icons.play_arrow_rounded,
                                    size: 20,
                                    color: accent.computeLuminance() > 0.65 ? const Color(0xFF0A0D14) : Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],

                  // Your Mixes (MIX 01..MIX 06)
                  if (mixes.isNotEmpty) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 2, CadenzaMetrics.gutter, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'MADE FOR YOU',
                            style: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.1,
                              color: Colors.white.withValues(alpha: 0.48),
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Your Mixes',
                            style: TextStyle(
                              fontFamily: 'Outfit',
                              fontSize: 21,
                              fontWeight: FontWeight.w800,
                              color: CadenzaColors.text,
                              letterSpacing: -0.4,
                            ),
                          ),
                        ],
                      ),
                    ),
                    RepaintBoundary(
                      child: SizedBox(
                        height: 210,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          cacheExtent: 360,
                          padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                          itemCount: mixes.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 12),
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
                    ),
                    const SizedBox(height: 18),
                  ],

                  // Horizontal Shelves with uppercase Eyebrow Labels
                  for (final sec in displaySections) ...[
                    Padding(
                      padding: const EdgeInsets.fromLTRB(CadenzaMetrics.gutter, 2, CadenzaMetrics.gutter, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            _eyebrowForShelf(sec.title),
                            style: TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 10,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.1,
                              color: Colors.white.withValues(alpha: 0.48),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  sec.title,
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.fade,
                                  style: const TextStyle(
                                    fontFamily: 'Outfit',
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    color: CadenzaColors.text,
                                    letterSpacing: -0.4,
                                  ),
                                ),
                              ),
                              Icon(
                                Icons.chevron_right_rounded,
                                color: Colors.white.withValues(alpha: 0.36),
                                size: 20,
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    RepaintBoundary(
                      child: SizedBox(
                        height: 200,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          cacheExtent: 360,
                          padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                          itemCount: sec.items.length,
                          separatorBuilder: (_, _) => const SizedBox(width: 12),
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
                    ),
                    const SizedBox(height: 16),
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
    final current = ref.watch(playerProvider.select((p) => p.current));
    final isPlayingNow = ref.watch(playerProvider.select((p) => p.playing));
    final resumeSong = current ?? (lib.recent.isNotEmpty ? lib.recent.first : (lib.likedSongs.isNotEmpty ? lib.likedSongs.first : null));
    final isPlayingResume = current != null && isPlayingNow;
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
                  fontFamily: 'Outfit',
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  letterSpacing: -0.4,
                  height: 1.15,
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
                    color: accent.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: accent.withValues(alpha: 0.36), width: 0.8),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.shuffle_rounded, size: 15, color: accent),
                      const SizedBox(width: 5),
                      Text(
                        'Shuffle',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: accent,
                        ),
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
              borderRadius: 16,
              child: Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      accent.withValues(alpha: 0.14),
                      Colors.white.withValues(alpha: 0.015),
                    ],
                  ),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: Colors.white.withValues(alpha: 0.12), width: 0.75),
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(13.2),
                            child: SizedBox(
                              width: 62,
                              height: 62,
                              child: resumeSong.thumbnail.isNotEmpty
                                  ? CachedNetworkImage(
                                      imageUrl: resumeSong.thumbnail,
                                      fit: BoxFit.cover,
                                      memCacheWidth: 168,
                                      memCacheHeight: 168,
                                    )
                                  : Container(
                                      color: CadenzaColors.surfaceElevated,
                                      alignment: Alignment.center,
                                      child: CadenzaMark(size: 26, arcColor: accent),
                                    ),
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
                                  CadenzaMark.mono(size: 11.5, color: accent),
                                  const SizedBox(width: 5),
                                  Text(
                                    isPlayingResume ? 'NOW PLAYING' : 'CONTINUE LISTENING',
                                    style: TextStyle(
                                      fontFamily: 'PlusJakartaSans',
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: 1.0,
                                      color: accent,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 3.5),
                              Text(
                                resumeSong.title,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(
                                  fontFamily: 'Outfit',
                                  fontSize: 17.5,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  letterSpacing: -0.35,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                resumeSong.artist,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w500,
                                  color: CadenzaColors.textSecondary,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Container(
                          width: 42,
                          height: 42,
                          decoration: BoxDecoration(
                            color: accent,
                            borderRadius: BorderRadius.circular(14),
                            boxShadow: [
                              BoxShadow(
                                color: accent.withValues(alpha: 0.28),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(
                            isPlayingResume ? Icons.pause_rounded : Icons.play_arrow_rounded,
                            color: onAccent,
                            size: 24,
                          ),
                        ),
                      ],
                    ),
                    if (current != null)
                      Consumer(
                        builder: (_, pRef, _) {
                          final progress = pRef.watch(playerProvider.select((p) => p.progress));
                          if (progress <= 0.0) return const SizedBox.shrink();
                          return Padding(
                            padding: const EdgeInsets.only(top: 12),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(3),
                              child: LinearProgressIndicator(
                                value: progress,
                                minHeight: 3.0,
                                backgroundColor: Colors.white.withValues(alpha: 0.12),
                                valueColor: AlwaysStoppedAnimation<Color>(accent),
                              ),
                            ),
                          );
                        },
                      ),
                  ],
                ),
              ),
            ),
          )
        else
          GlassSurface(
            borderRadius: 16,
            padding: const EdgeInsets.all(14),
            child: Row(
              children: [
                Container(
                  width: 50,
                  height: 50,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: accent.withValues(alpha: 0.30), width: 0.8),
                  ),
                  alignment: Alignment.center,
                  child: CadenzaMark(size: 24, arcColor: accent),
                ),
                const SizedBox(width: 14),
                const Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Jump into your mix',
                        style: TextStyle(
                          fontFamily: 'Outfit',
                          fontSize: 16.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: -0.3,
                        ),
                      ),
                      SizedBox(height: 2),
                      Text(
                        'Start listening to personalize Cadenza',
                        style: TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12.2,
                          color: CadenzaColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (onShuffleMix != null)
                  FilledButton(
                    onPressed: onShuffleMix,
                    style: FilledButton.styleFrom(
                      backgroundColor: accent,
                      foregroundColor: onAccent,
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    child: const Text(
                      'Play',
                      style: TextStyle(fontFamily: 'PlusJakartaSans', fontWeight: FontWeight.w800),
                    ),
                  ),
              ],
            ),
          ),

        // Quick Picks 2x3 Compact Grid
        if (quickPicks.isNotEmpty) ...[
          const SizedBox(height: 12),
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
                    color: isCur ? accent.withValues(alpha: 0.14) : Colors.white.withValues(alpha: 0.055),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: isCur ? accent.withValues(alpha: 0.48) : Colors.white.withValues(alpha: 0.09),
                      width: isCur ? 1.0 : 0.75,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Row(
                    children: [
                      SizedBox(
                        width: 56,
                        height: 56,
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
                                softWrap: false,
                                overflow: TextOverflow.fade,
                                style: TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: -0.1,
                                  color: isCur ? accent : Colors.white,
                                ),
                              ),
                              const SizedBox(height: 1),
                              Text(
                                s.artist,
                                maxLines: 1,
                                softWrap: false,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(
                                  fontFamily: 'PlusJakartaSans',
                                  fontSize: 11,
                                  fontWeight: FontWeight.w500,
                                  color: CadenzaColors.textSecondary,
                                ),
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
    final radius = rounding.clamp(12.0, 16.0);
    return RepaintBoundary(
      child: SpringTap(
        pressedScale: 0.94,
        onTap: onTap,
        child: SizedBox(
        width: 150,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(radius + 0.5),
                border: Border.all(color: Colors.white.withValues(alpha: 0.11), width: 0.75),
              ),
              child: Hero(
                tag: 'collection-art-daily-mix-$number',
                child: CadenzaDailyMixCover(
                  number: number,
                  color: color,
                  thumbnail: thumbnail,
                  size: 150,
                  borderRadius: radius,
                ),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Daily Mix $number',
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: const TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.15,
                color: CadenzaColors.text,
              ),
            ),
            const SizedBox(height: 1.5),
            Text(
              artists,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: const TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
                color: CadenzaColors.textSecondary,
              ),
            ),
          ],
        ),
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
    final cardRadius = isArtist ? 72.0 : rounding.clamp(12.0, 16.0);
    return RepaintBoundary(
      child: SpringTap(
        pressedScale: 0.96,
        onTap: onTap,
        onLongPress: onLongPress,
        child: SizedBox(
        width: 144,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            () {
              final art = Container(
                width: 144,
                height: 144,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(cardRadius),
                  border: Border.all(
                    color: active ? accent.withValues(alpha: 0.72) : Colors.white.withValues(alpha: 0.10),
                    width: active ? 1.25 : 0.75,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular((cardRadius - 0.75).clamp(0.0, 72.0)),
                  child: item.thumbnail.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: item.thumbnail,
                          fit: BoxFit.cover,
                          memCacheWidth: 360,
                          memCacheHeight: 360,
                        )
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
              softWrap: false,
              overflow: TextOverflow.fade,
              style: TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                letterSpacing: -0.15,
                color: active ? accent : CadenzaColors.text,
              ),
            ),
            const SizedBox(height: 1.5),
            Text(
              item.subtitle,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: const TextStyle(
                fontFamily: 'PlusJakartaSans',
                fontSize: 11.8,
                fontWeight: FontWeight.w500,
                color: CadenzaColors.textSecondary,
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}
