import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/glass_surface.dart';
import '../widgets/share_stats_sheet.dart';

class StatsScreen extends ConsumerWidget {
  const StatsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lib = ref.watch(libraryProvider);
    final stats = lib.stats;
    final top = MediaQuery.of(context).padding.top;

    final hours = stats.totalMinutes ~/ 60;
    final remMins = stats.totalMinutes % 60;
    final timeLabel = hours > 0 ? '${hours}h ${remMins}m' : '${remMins}m';
    final avgMins = stats.totalPlays > 0 ? (stats.totalSeconds / 60.0 / stats.totalPlays) : 0.0;
    final likedCount = lib.likedSongs.length;
    final maxArtistPlays = stats.topArtists.isNotEmpty ? stats.topArtists.first.plays : 1;
    final monthStr = _monthYear();

    return ListView(
      padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 16, CadenzaMetrics.gutter, 150),
      children: [
        const Text(
          'LISTENING INSIGHTS',
          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800, letterSpacing: 1.2, color: CadenzaColors.textSecondary),
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Statistics',
                style: TextStyle(fontSize: 30, fontWeight: FontWeight.w900, color: CadenzaColors.text, letterSpacing: -0.6),
              ),
            ),
            SpringTap(
              onTap: () => showShareStatsSheet(
                context,
                stats: stats,
                likedCount: likedCount,
                monthLabel: monthStr,
              ),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                decoration: BoxDecoration(
                  color: ref.watch(themeSettingsProvider.select((t) => t.accent)).withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: ref.watch(themeSettingsProvider.select((t) => t.accent)).withValues(alpha: 0.48),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.ios_share_rounded,
                      size: 15,
                      color: ref.watch(themeSettingsProvider.select((t) => t.accent)),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Share Stats',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: ref.watch(themeSettingsProvider.select((t) => t.accent)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),

        // 2x2 Liquid Glass KPI Grid
        GridView.count(
          crossAxisCount: 2,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          padding: EdgeInsets.zero,
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          childAspectRatio: 1.32,
          children: [
            _kpiCard('TOTAL PLAYS', '${stats.totalPlays}', monthStr, Icons.play_arrow_rounded),
            _kpiCard('TIME LISTENED', timeLabel, 'Active playback', Icons.schedule_rounded),
            _kpiCard('AVG PER TRACK', '${avgMins.toStringAsFixed(1)}m', 'Session pace', Icons.bar_chart_rounded),
            _kpiCard('LIKED SONGS', '$likedCount', 'Saved favorites', Icons.favorite_rounded),
          ],
        ),
        const SizedBox(height: 18),

        // Top Artists Card with rank badges & horizontal bars
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Top Artists', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  Text(monthStr, style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
                ],
              ),
              const SizedBox(height: 14),
              if (stats.topArtists.isEmpty)
                const Text('Start listening to build your top artists.', style: TextStyle(color: CadenzaColors.textSecondary, fontSize: 13))
              else
                for (var i = 0; i < stats.topArtists.length; i++) ...[
                  Row(
                    children: [
                      Container(
                        width: 24,
                        height: 24,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(7),
                        ),
                        alignment: Alignment.center,
                        child: Text('${i + 1}', style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800)),
                      ),
                      const SizedBox(width: 10),
                      ClipOval(
                        child: SizedBox(
                          width: 32,
                          height: 32,
                          child: stats.topArtists[i].thumbnail.isNotEmpty
                              ? CachedNetworkImage(
                                  imageUrl: stats.topArtists[i].thumbnail,
                                  memCacheWidth: 96,
                                  memCacheHeight: 96,
                                  fit: BoxFit.cover,
                                  errorWidget: (_, _, _) => Container(
                                    color: CadenzaColors.surfaceElevated,
                                    alignment: Alignment.center,
                                    child: Text(
                                      stats.topArtists[i].title.isNotEmpty
                                          ? stats.topArtists[i].title[0].toUpperCase()
                                          : '♪',
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                    ),
                                  ),
                                )
                              : Container(
                                  color: CadenzaColors.surfaceElevated,
                                  alignment: Alignment.center,
                                  child: Text(
                                    stats.topArtists[i].title.isNotEmpty
                                        ? stats.topArtists[i].title[0].toUpperCase()
                                        : '♪',
                                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800),
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          stats.topArtists[i].title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
                        ),
                      ),
                      Text(
                        '${stats.topArtists[i].plays} plays',
                        style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary),
                      ),
                    ],
                  ),
                  const SizedBox(height: 7),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: (stats.topArtists[i].plays / maxArtistPlays).clamp(0.06, 1.0),
                      minHeight: 4.5,
                      backgroundColor: Colors.white.withValues(alpha: 0.10),
                      valueColor: const AlwaysStoppedAnimation<Color>(Colors.white),
                    ),
                  ),
                  if (i != stats.topArtists.length - 1) const SizedBox(height: 12),
                ],
            ],
          ),
        ),
        const SizedBox(height: 16),

        // Most Played Tracks Card with "Play top" pill
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Most Played Tracks', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                  if (stats.topTracks.isNotEmpty)
                    FilledButton.icon(
                      onPressed: () {
                        final list = stats.topTracks
                            .map((t) => SongItem(
                                  id: t.id,
                                  title: t.title,
                                  artist: t.subtitle,
                                  thumbnail: t.thumbnail,
                                ))
                            .toList();
                        ref.read(playerProvider.notifier).playList(list, 0);
                      },
                      style: FilledButton.styleFrom(
                        backgroundColor: Colors.white,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                        minimumSize: Size.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      icon: const Icon(Icons.play_arrow_rounded, size: 16),
                      label: const Text('Play top', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800)),
                    ),
                ],
              ),
              const SizedBox(height: 12),
              if (stats.topTracks.isEmpty)
                const Text('Your most played songs will appear here.', style: TextStyle(color: CadenzaColors.textSecondary, fontSize: 13))
              else
                for (var i = 0; i < stats.topTracks.length; i++)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    child: Row(
                      children: [
                        SizedBox(
                          width: 20,
                          child: Text(
                            '${i + 1}',
                            style: const TextStyle(color: CadenzaColors.textSecondary, fontWeight: FontWeight.w700, fontSize: 12.5),
                          ),
                        ),
                        const SizedBox(width: 8),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 42,
                            height: 42,
                            child: stats.topTracks[i].thumbnail.isNotEmpty
                                ? CachedNetworkImage(imageUrl: stats.topTracks[i].thumbnail, fit: BoxFit.cover)
                                : Container(color: CadenzaColors.surfaceElevated),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                stats.topTracks[i].title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                              Text(
                                stats.topTracks[i].subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(color: CadenzaColors.textSecondary, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text(
                            '${stats.topTracks[i].plays}×',
                            style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                  ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _kpiCard(String label, String value, String sub, IconData icon) {
    return GlassSurface(
      borderRadius: 18,
      padding: const EdgeInsets.all(13),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, letterSpacing: 0.6, color: CadenzaColors.textSecondary),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: 24,
                height: 24,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(7),
                ),
                child: Icon(icon, size: 14, color: Colors.white),
              ),
            ],
          ),
          Flexible(
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                value,
                maxLines: 1,
                style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w900, color: CadenzaColors.text, letterSpacing: -0.6),
              ),
            ),
          ),
          Text(
            sub,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 11, color: CadenzaColors.textSecondary),
          ),
        ],
      ),
    );
  }

  String _monthYear() {
    const months = ['JANUARY', 'FEBRUARY', 'MARCH', 'APRIL', 'MAY', 'JUNE', 'JULY', 'AUGUST', 'SEPTEMBER', 'OCTOBER', 'NOVEMBER', 'DECEMBER'];
    final now = DateTime.now();
    return '${months[now.month - 1]} ${now.year}';
  }
}
