import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/account_provider.dart';
import '../providers/audio_lab_provider.dart';
import '../providers/library_provider.dart';
import '../providers/player_provider.dart';
import '../providers/prefs_provider.dart';
import '../services/connect_service.dart';
import '../services/discord_rpc_service.dart';
import '../services/library_db.dart';
import '../services/wrapped_soundtrack_player.dart';
import '../theme/cadenza_theme.dart';
import '../widgets/cadenza_badges.dart';
import '../widgets/cadenza_motion.dart';
import '../widgets/glass_surface.dart';
import '../widgets/share_stats_sheet.dart';
import 'wrapped_screen.dart';

class StatsScreen extends ConsumerStatefulWidget {
  const StatsScreen({super.key});

  @override
  ConsumerState<StatsScreen> createState() => _StatsScreenState();
}

class _StatsScreenState extends ConsumerState<StatsScreen> {
  ({int year, int month})? _selectedMonth; // null = All Time
  ListeningStats? _monthStats;
  bool _loadingMonth = false;
  bool _badgesExpanded = false;
  ({DateTime date, int count})? _selectedHeatDay;

  static const _shortMonths = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  Future<void> _selectMonth(({int year, int month})? m) async {
    if (_selectedMonth == m) return;
    setState(() {
      _selectedMonth = m;
      if (m == null) {
        _monthStats = null;
        _loadingMonth = false;
      } else {
        _loadingMonth = true;
      }
    });
    if (m != null) {
      final fetched = await LibraryDb().getStatsForMonth(m.year, m.month);
      if (mounted && _selectedMonth == m) {
        setState(() {
          _monthStats = fetched;
          _loadingMonth = false;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    final allStats = lib.stats;
    final stats = (_selectedMonth != null && _monthStats != null) ? _monthStats! : allStats;
    final top = MediaQuery.of(context).padding.top;

    final totalSecs = stats.totalSeconds;
    final days = stats.totalMinutes ~/ 1440;
    final hours = (stats.totalMinutes % 1440) ~/ 60;
    final remMins = stats.totalMinutes % 60;
    final remSecs = totalSecs % 60;
    final timeLabel = days > 0
        ? '${days}d ${hours}h ${remMins}m'
        : hours > 0
            ? '${hours}h ${remMins}m'
            : remMins > 0
                ? '${remMins}m ${remSecs}s'
                : '${remSecs}s';
    final avgMins = stats.totalPlays > 0 ? (totalSecs / 60.0 / stats.totalPlays) : 0.0;
    final timeSub = days > 0
        ? '${(stats.totalMinutes / 60.0).toStringAsFixed(1)}h · Active playback'
        : '${stats.totalMinutes} min · Active playback';
    final likedCount = lib.likedSongs.length;
    final maxArtistPlays = stats.topArtists.isNotEmpty ? stats.topArtists.first.plays : 1;
    final now = DateTime.now();
    final isPastMonth = _selectedMonth != null &&
        (_selectedMonth!.year < now.year ||
            (_selectedMonth!.year == now.year && _selectedMonth!.month < now.month));
    final monthStr = _selectedMonth != null
        ? '${_shortMonths[_selectedMonth!.month - 1]} ${_selectedMonth!.year}'
        : _monthYear();
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final acc = ref.watch(accountProvider);
    final dc = ref.watch(discordRpcProvider);
    final connect = ref.watch(connectProvider);
    final audioQuality = ref.watch(audioLabProvider.select((a) => a.audioQuality));
    final appPrefs = ref.watch(appPrefsProvider);
    final badges = evaluateCadenzaBadges(
      stats: allStats,
      likedCount: likedCount,
      playlistCount: lib.playlists.length,
      hasAccount: acc.isSignedIn,
      hasDiscordOrConnect: dc.isConnected || connect.devices.length > 1,
      usesLossless: audioQuality == 'lossless',
      followedArtistsCount: appPrefs.followedArtists.length,
      downloadsCount: lib.downloads.length,
      syncedUnlockedIds: appPrefs.syncedUnlockedBadges.toSet(),
    );
    final unlockedNow = isPastMonth || isMonthlyWrappedUnlocked();
    if (unlockedNow) {
      final topWrapped = (stats.monthTopTracks.isNotEmpty ? stats.monthTopTracks : stats.topTracks)
          .take(4)
          .map((e) => SongItem(id: e.id, title: e.title, artist: e.subtitle, thumbnail: e.thumbnail))
          .toList();
      if (topWrapped.isNotEmpty) {
        WrappedSoundtrackPlayer.warmUpSongs(topWrapped);
      }
    }
    final wrappedMonth = _selectedMonth != null
        ? currentWrappedMonthName(DateTime(_selectedMonth!.year, _selectedMonth!.month, 1))
        : currentWrappedMonthName();

    void openWrapped() {
      HapticFeedback.mediumImpact();
      Navigator.of(context, rootNavigator: true).push(
        PageRouteBuilder<void>(
          opaque: true,
          transitionDuration: const Duration(milliseconds: 360),
          pageBuilder: (_, _, _) => WrappedScreen(
            stats: stats,
            badges: badges,
            likedCount: likedCount,
            wrappedYear: _selectedMonth?.year,
            wrappedMonth: _selectedMonth?.month,
          ),
          transitionsBuilder: (_, anim, _, child) => FadeTransition(
            opacity: anim,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1.0).animate(
                CurvedAnimation(parent: anim, curve: Curves.easeOutCubic),
              ),
              child: child,
            ),
          ),
        ),
      );
    }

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
        const SizedBox(height: 14),

        // Timeframe & Previous Months Selector + Streak Pill
        SizedBox(
          height: 34,
          child: ListView(
            scrollDirection: Axis.horizontal,
            children: [
              _monthChip(
                label: 'All Time',
                active: _selectedMonth == null,
                accent: accent,
                onTap: () => _selectMonth(null),
              ),
              for (final m in allStats.availableMonths) ...[
                const SizedBox(width: 8),
                _monthChip(
                  label: '${_shortMonths[m.month - 1]} ${m.year}',
                  active: _selectedMonth?.year == m.year && _selectedMonth?.month == m.month,
                  accent: accent,
                  onTap: () => _selectMonth(m),
                ),
              ],
            ],
          ),
        ),
        if (allStats.currentStreakDays > 0 || allStats.longestStreakDays > 1) ...[
          const SizedBox(height: 12),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.055),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
            ),
            child: Row(
              children: [
                Icon(Icons.local_fire_department_rounded, size: 17, color: accent),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${allStats.currentStreakDays}-day listening streak · Best: ${allStats.longestStreakDays} days',
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.text),
                  ),
                ),
                if (_loadingMonth)
                  SizedBox(
                    width: 14,
                    height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: accent),
                  ),
              ],
            ),
          ),
        ],
        const SizedBox(height: 14),

        // Monthly Wrapped Banner (only visible during the last 3 days of the month or when viewing a past month)
        if (unlockedNow)
          _AnimatedWrappedBannerCard(
            wrappedMonth: wrappedMonth,
            accent: accent,
            topTrackThumbs: [
              for (final t in (stats.monthTopTracks.isNotEmpty ? stats.monthTopTracks : stats.topTracks).take(5))
                if (t.thumbnail.isNotEmpty) t.thumbnail,
            ],
            onTap: openWrapped,
          ),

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
            _kpiCard('TIME LISTENED', timeLabel, timeSub, Icons.schedule_rounded),
            _kpiCard('AVG PER TRACK', '${avgMins.toStringAsFixed(1)}m', 'Session pace', Icons.bar_chart_rounded),
            _kpiCard('LIKED SONGS', '$likedCount', 'Saved favorites', Icons.favorite_rounded),
          ],
        ),
        const SizedBox(height: 18),
        _badgesDropdownCard(context, badges, accent),
        const SizedBox(height: 16),
        _listeningHeatmapCard(allStats.dailyPlays, accent),
        if (stats.topArtists.isNotEmpty) ...[
          const SizedBox(height: 16),
          _artistMilestonesStrip(stats, accent),
        ],
        const SizedBox(height: 16),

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
                          overflow: TextOverflow.fade,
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
                                overflow: TextOverflow.fade,
                                style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13.5),
                              ),
                              Text(
                                stats.topTracks[i].subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.fade,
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
                  overflow: TextOverflow.fade,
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
            overflow: TextOverflow.fade,
            style: const TextStyle(fontSize: 11, color: CadenzaColors.textSecondary),
          ),
        ],
      ),
    );
  }

  Widget _monthChip({
    required String label,
    required bool active,
    required Color accent,
    required VoidCallback onTap,
  }) {
    return SpringTap(
      pressedScale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? accent : Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: active ? accent : CadenzaColors.text,
          ),
        ),
      ),
    );
  }

  Widget _badgesDropdownCard(BuildContext context, List<CadenzaBadge> badges, Color accent) {
    final sorted = [...badges]..sort((a, b) {
        final unlockCmp = (b.unlocked ? 1 : 0).compareTo(a.unlocked ? 1 : 0);
        if (unlockCmp != 0) return unlockCmp;
        return b.progress.compareTo(a.progress);
      });
    final unlocked = sorted.where((b) => b.unlocked).toList();
    final previewBadges = unlocked.isNotEmpty
        ? unlocked.take(3).toList()
        : sorted.take(3).toList();
    final total = badges.length;
    final completion = total > 0 ? unlocked.length / total : 0.0;

    return GlassSurface(
      borderRadius: 20,
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              HapticFeedback.selectionClick();
              setState(() => _badgesExpanded = !_badgesExpanded);
            },
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Row(
                        children: [
                          const Flexible(
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                'Cadenza Badges',
                                maxLines: 1,
                                softWrap: false,
                                style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: CadenzaColors.text),
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            flex: 0,
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                              decoration: BoxDecoration(
                                color: accent.withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(8),
                                border: Border.all(color: accent.withValues(alpha: 0.42)),
                              ),
                              child: FittedBox(
                                fit: BoxFit.scaleDown,
                                child: Text(
                                  '${unlocked.length} / $total Unlocked',
                                  maxLines: 1,
                                  softWrap: false,
                                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: accent),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    SpringTap(
                      pressedScale: 0.94,
                      onTap: () => showCadenzaBadgesSheet(context, badges: badges, accent: accent),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.09),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                        ),
                        child: const Text(
                          'View All',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    AnimatedRotation(
                      turns: _badgesExpanded ? 0.5 : 0.0,
                      duration: const Duration(milliseconds: 220),
                      curve: Curves.easeOutCubic,
                      child: Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 20,
                        color: Colors.white.withValues(alpha: 0.72),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    for (var i = 0; i < previewBadges.length; i++) ...[
                      if (i > 0) const SizedBox(width: 7),
                      Tooltip(
                        message: previewBadges[i].title,
                        child: Container(
                          width: 32,
                          height: 32,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: previewBadges[i].unlocked
                                ? previewBadges[i].tint.withValues(alpha: 0.18)
                                : Colors.white.withValues(alpha: 0.06),
                            border: Border.all(
                              color: previewBadges[i].unlocked
                                  ? previewBadges[i].tint.withValues(alpha: 0.62)
                                  : Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                          child: Icon(
                            previewBadges[i].icon,
                            size: 15,
                            color: previewBadges[i].unlocked
                                ? previewBadges[i].tint
                                : Colors.white.withValues(alpha: 0.36),
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          ClipRRect(
                            borderRadius: BorderRadius.circular(3),
                            child: LinearProgressIndicator(
                              value: completion.clamp(0.0, 1.0),
                              minHeight: 5,
                              backgroundColor: Colors.white.withValues(alpha: 0.09),
                              valueColor: AlwaysStoppedAnimation<Color>(accent),
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            _badgesExpanded ? 'Tap to collapse' : 'Tap to peek badges',
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: const TextStyle(fontSize: 10.5, color: CadenzaColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          AnimatedCrossFade(
            firstChild: const SizedBox.shrink(),
            secondChild: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Column(
                children: [
                  Container(height: 1, color: Colors.white.withValues(alpha: 0.08)),
                  const SizedBox(height: 10),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 280),
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: EdgeInsets.zero,
                      itemCount: sorted.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 7),
                      itemBuilder: (ctx, i) => CadenzaBadgeProgressRow(
                        badge: sorted[i],
                        onTap: () => showCadenzaBadgeDetail(ctx, sorted[i]),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            crossFadeState: _badgesExpanded ? CrossFadeState.showSecond : CrossFadeState.showFirst,
            duration: const Duration(milliseconds: 240),
            sizeCurve: Curves.easeOutCubic,
          ),
        ],
      ),
    );
  }

  Widget _listeningHeatmapCard(Map<String, int> dailyPlays, Color accent) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final startDay = today.subtract(const Duration(days: 83));

    var activeDays = 0;
    var peakPlays = 0;
    DateTime? peakDate;
    final grid = List.generate(12, (week) {
      return List.generate(7, (day) {
        final dt = startDay.add(Duration(days: week * 7 + day));
        final iso =
            '${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}';
        final count = dailyPlays[iso] ?? 0;
        if (count > 0) activeDays++;
        if (count > peakPlays) {
          peakPlays = count;
          peakDate = dt;
        }
        return (date: dt, count: count);
      });
    });

    Color cellColor(int count) {
      if (count <= 0) return Colors.white.withValues(alpha: 0.06);
      final maxVal = math.max(1, peakPlays);
      final ratio = count / maxVal;
      if (ratio <= 0.25) return accent.withValues(alpha: 0.26);
      if (ratio <= 0.55) return accent.withValues(alpha: 0.52);
      if (ratio <= 0.80) return accent.withValues(alpha: 0.78);
      return accent;
    }

    final peakSummary = peakDate != null && peakPlays > 0
        ? 'Peak: ${_shortMonths[peakDate!.month - 1]} ${peakDate!.day} ($peakPlays)'
        : 'No peak yet';

    return GlassSurface(
      borderRadius: 20,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Row(
                  children: [
                    Icon(Icons.calendar_view_month_rounded, size: 17, color: accent),
                    const SizedBox(width: 7),
                    const Flexible(
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: Alignment.centerLeft,
                        child: Text(
                          'Listening Activity',
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(fontSize: 16.5, fontWeight: FontWeight.w800, color: CadenzaColors.text),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: _selectedHeatDay != null
                      ? accent.withValues(alpha: 0.16)
                      : Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: _selectedHeatDay != null
                        ? accent.withValues(alpha: 0.45)
                        : Colors.white.withValues(alpha: 0.12),
                  ),
                ),
                child: Text(
                  _selectedHeatDay != null
                      ? '${_shortMonths[_selectedHeatDay!.date.month - 1]} ${_selectedHeatDay!.date.day} · ${_selectedHeatDay!.count} ${_selectedHeatDay!.count == 1 ? 'play' : 'plays'}'
                      : '12 Weeks',
                  style: TextStyle(
                    fontSize: 10.5,
                    fontWeight: FontWeight.w700,
                    color: _selectedHeatDay != null ? accent : CadenzaColors.textSecondary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              const cols = 12;
              const gap = 4.0;
              final cellSize = ((constraints.maxWidth - gap * (cols - 1)) / cols).clamp(10.0, 22.0);
              return Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  for (var w = 0; w < cols; w++)
                    Column(
                      children: [
                        for (var d = 0; d < 7; d++) ...[
                          if (d > 0) const SizedBox(height: gap),
                          GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTap: () {
                              HapticFeedback.selectionClick();
                              final cell = grid[w][d];
                              setState(() {
                                if (_selectedHeatDay != null &&
                                    _selectedHeatDay!.date.year == cell.date.year &&
                                    _selectedHeatDay!.date.month == cell.date.month &&
                                    _selectedHeatDay!.date.day == cell.date.day) {
                                  _selectedHeatDay = null;
                                } else {
                                  _selectedHeatDay = cell;
                                }
                              });
                            },
                            child: Container(
                              width: cellSize,
                              height: cellSize,
                              decoration: BoxDecoration(
                                color: cellColor(grid[w][d].count),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: (_selectedHeatDay != null &&
                                          _selectedHeatDay!.date.year == grid[w][d].date.year &&
                                          _selectedHeatDay!.date.month == grid[w][d].date.month &&
                                          _selectedHeatDay!.date.day == grid[w][d].date.day)
                                      ? Colors.white
                                      : (grid[w][d].count > 0 && grid[w][d].count == peakPlays
                                          ? Colors.white.withValues(alpha: 0.45)
                                          : Colors.white.withValues(alpha: 0.05)),
                                  width: (_selectedHeatDay != null &&
                                          _selectedHeatDay!.date.year == grid[w][d].date.year &&
                                          _selectedHeatDay!.date.month == grid[w][d].date.month &&
                                          _selectedHeatDay!.date.day == grid[w][d].date.day)
                                      ? 1.4
                                      : 0.8,
                                ),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                ],
              );
            },
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  '$activeDays active ${activeDays == 1 ? 'day' : 'days'} · $peakSummary',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary),
                ),
              ),
              const SizedBox(width: 8),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('Less', style: TextStyle(fontSize: 9.5, color: CadenzaColors.textSecondary)),
                  const SizedBox(width: 4),
                  for (final levelColor in [
                    Colors.white.withValues(alpha: 0.06),
                    accent.withValues(alpha: 0.26),
                    accent.withValues(alpha: 0.52),
                    accent.withValues(alpha: 0.78),
                    accent,
                  ]) ...[
                    Container(
                      width: 9,
                      height: 9,
                      margin: const EdgeInsets.symmetric(horizontal: 1.5),
                      decoration: BoxDecoration(
                        color: levelColor,
                        borderRadius: BorderRadius.circular(2.5),
                      ),
                    ),
                  ],
                  const SizedBox(width: 4),
                  const Text('More', style: TextStyle(fontSize: 9.5, color: CadenzaColors.textSecondary)),
                ],
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _artistMilestonesStrip(ListeningStats stats, Color accent) {
    final topArtist = stats.topArtists.first;
    final sharePct = stats.totalPlays > 0
        ? ((topArtist.plays / stats.totalPlays) * 100).round().clamp(1, 100)
        : 0;
    final tierLabel = topArtist.plays >= 100
        ? 'Superfan'
        : topArtist.plays >= 25
            ? 'Top Listener'
            : 'Rising Fan';

    return GlassSurface(
      borderRadius: 18,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 40,
            height: 40,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: accent.withValues(alpha: 0.7), width: 1.6),
            ),
            child: ClipOval(
              child: topArtist.thumbnail.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: topArtist.thumbnail,
                      memCacheWidth: 96,
                      memCacheHeight: 96,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => Container(
                        color: CadenzaColors.surfaceElevated,
                        alignment: Alignment.center,
                        child: Text(
                          topArtist.title.isNotEmpty ? topArtist.title[0].toUpperCase() : '♪',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                        ),
                      ),
                    )
                  : Container(
                      color: CadenzaColors.surfaceElevated,
                      alignment: Alignment.center,
                      child: Text(
                        topArtist.title.isNotEmpty ? topArtist.title[0].toUpperCase() : '♪',
                        style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                      ),
                    ),
            ),
          ),
          const SizedBox(width: 11),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '#1 Artist · ${topArtist.title}',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: CadenzaColors.text),
                ),
                const SizedBox(height: 2),
                Text(
                  '$sharePct% of your listening · ${topArtist.plays} plays',
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.18),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: accent.withValues(alpha: 0.52)),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(Icons.workspace_premium_rounded, size: 13, color: accent),
                const SizedBox(width: 4),
                Text(
                  tierLabel,
                  style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: accent),
                ),
              ],
            ),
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

class _AnimatedWrappedBannerCard extends StatefulWidget {
  final String wrappedMonth;
  final Color accent;
  final List<String> topTrackThumbs;
  final VoidCallback onTap;

  const _AnimatedWrappedBannerCard({
    required this.wrappedMonth,
    required this.accent,
    required this.topTrackThumbs,
    required this.onTap,
  });

  @override
  State<_AnimatedWrappedBannerCard> createState() => _AnimatedWrappedBannerCardState();
}

class _AnimatedWrappedBannerCardState extends State<_AnimatedWrappedBannerCard>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 12),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final accent = widget.accent;
    final hsl = HSLColor.fromColor(accent);
    final secColor = hsl.withHue((hsl.hue + 48) % 360).withSaturation(0.78).withLightness(0.56).toColor();
    final tertColor = hsl.withHue((hsl.hue + 305) % 360).withSaturation(0.74).withLightness(0.52).toColor();
    final thumbs = widget.topTrackThumbs;

    return SpringTap(
      pressedScale: 0.97,
      onTap: widget.onTap,
      child: Container(
        margin: const EdgeInsets.only(bottom: 16),
        height: 116,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(22),
          border: Border.all(color: accent.withValues(alpha: 0.52), width: 1.2),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(alpha: 0.18),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
          ],
        ),
        child: RepaintBoundary(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(21),
            child: AnimatedBuilder(
              animation: _ctrl,
              builder: (context, _) {
                final t = _ctrl.value * 2 * math.pi;
                // Subtly pulsing play halo (3 pulses per 12s loop)
                final pulsePhase = (_ctrl.value * 3.0) % 1.0;
                final haloScale = 1.0 + Curves.easeOut.transform(pulsePhase) * 0.42;
                final haloAlpha = (1.0 - Curves.easeOut.transform(pulsePhase)) * 0.48;
                final btnScale = 1.0 + 0.04 * math.sin(t * 3.0);

                return Stack(
                  fit: StackFit.expand,
                  children: [
                    // 1. Orbiting cover-color aurora glows
                    CustomPaint(
                      painter: _WrappedAuroraPainter(
                        phase: t,
                        primary: accent,
                        secondary: secColor,
                        tertiary: tertColor,
                      ),
                    ),

                    // 2. Floating blurred album-art tiles drifting gently across the card
                    LayoutBuilder(
                      builder: (_, constraints) {
                        final w = constraints.maxWidth;
                        final h = constraints.maxHeight;
                        return Stack(
                          clipBehavior: Clip.none,
                          children: [
                            for (var i = 0; i < 4; i++)
                              _floatingArtTile(
                                index: i,
                                phase: t,
                                width: w,
                                height: h,
                                thumbUrl: thumbs.isNotEmpty ? thumbs[i % thumbs.length] : null,
                                fallbackColor: i.isEven ? accent : secColor,
                              ),
                          ],
                        );
                      },
                    ),

                    // 3. Cinema scrim for crisp typography legibility
                    DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.centerLeft,
                          end: Alignment.centerRight,
                          colors: [
                            const Color(0xFF0A0C14).withValues(alpha: 0.84),
                            const Color(0xFF0A0C14).withValues(alpha: 0.56),
                            const Color(0xFF0A0C14).withValues(alpha: 0.24),
                          ],
                          stops: const [0.0, 0.58, 1.0],
                        ),
                      ),
                    ),

                    // 4. Foreground layout: animated EQ + title + pulsing Play button
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _miniEqualizer(t, accent),
                                    const SizedBox(width: 8),
                                    Flexible(
                                      child: Text(
                                        '${widget.wrappedMonth.toUpperCase()} WRAPPED',
                                        maxLines: 1,
                                        softWrap: false,
                                        overflow: TextOverflow.fade,
                                        style: TextStyle(
                                          fontFamily: 'PlusJakartaSans',
                                          fontSize: 10.5,
                                          fontWeight: FontWeight.w800,
                                          letterSpacing: 1.4,
                                          color: accent,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 8),
                                const FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Text(
                                    'Your monthly story is ready.',
                                    maxLines: 1,
                                    style: TextStyle(
                                      fontFamily: 'Outfit',
                                      fontSize: 22,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 14),
                          SizedBox(
                            width: 54,
                            height: 54,
                            child: Stack(
                              alignment: Alignment.center,
                              children: [
                                Transform.scale(
                                  scale: haloScale,
                                  child: Container(
                                    width: 44,
                                    height: 44,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      border: Border.all(
                                        color: accent.withValues(alpha: haloAlpha),
                                        width: 2.0,
                                      ),
                                    ),
                                  ),
                                ),
                                Transform.scale(
                                  scale: btnScale,
                                  child: Container(
                                    width: 46,
                                    height: 46,
                                    decoration: BoxDecoration(
                                      color: accent,
                                      shape: BoxShape.circle,
                                      boxShadow: [
                                        BoxShadow(
                                          color: accent.withValues(alpha: 0.45),
                                          blurRadius: 16,
                                        ),
                                      ],
                                    ),
                                    child: const Icon(
                                      Icons.play_arrow_rounded,
                                      color: Colors.black,
                                      size: 27,
                                    ),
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
              },
            ),
          ),
        ),
      ),
    );
  }

  Widget _floatingArtTile({
    required int index,
    required double phase,
    required double width,
    required double height,
    required String? thumbUrl,
    required Color fallbackColor,
  }) {
    final basePositions = <(double, double, double, double)>[
      (0.56, -0.06, 62.0, 0.0),
      (0.76, 0.34, 54.0, 1.55),
      (0.38, 0.44, 48.0, 3.1),
      (0.86, -0.14, 50.0, 4.65),
    ];
    final (bx, by, size, offset) = basePositions[index];
    final dx = math.sin(phase + offset) * 16.0;
    final dy = math.cos(phase * 1.2 + offset) * 10.0;
    final angle = math.sin(phase * 0.8 + offset) * 0.14 + (index.isEven ? -0.12 : 0.12);

    return Positioned(
      left: width * bx + dx,
      top: height * by + dy,
      child: Transform.rotate(
        angle: angle,
        child: Opacity(
          opacity: 0.42,
          child: ImageFiltered(
            imageFilter: ui.ImageFilter.blur(sigmaX: 2.0, sigmaY: 2.0),
            child: Container(
              width: size,
              height: size,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.white.withValues(alpha: 0.20), width: 1),
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    fallbackColor.withValues(alpha: 0.65),
                    const Color(0xFF151824),
                  ],
                ),
              ),
              clipBehavior: Clip.antiAlias,
              child: thumbUrl != null && thumbUrl.isNotEmpty
                  ? CachedNetworkImage(
                      imageUrl: thumbUrl,
                      memCacheWidth: 128,
                      memCacheHeight: 128,
                      fit: BoxFit.cover,
                      errorWidget: (_, _, _) => Icon(
                        Icons.album_rounded,
                        color: Colors.white.withValues(alpha: 0.45),
                        size: size * 0.45,
                      ),
                    )
                  : Icon(
                      Icons.music_note_rounded,
                      color: Colors.white.withValues(alpha: 0.45),
                      size: size * 0.45,
                    ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _miniEqualizer(double phase, Color accent) {
    const barCount = 7;
    return SizedBox(
      height: 14,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          for (var i = 0; i < barCount; i++) ...[
            if (i > 0) const SizedBox(width: 2),
            Builder(
              builder: (_) {
                final wave = 0.5 + 0.5 * math.sin(phase * 6.0 + i * 0.95);
                final barH = 3.5 + wave * 9.5;
                return Container(
                  width: 2.4,
                  height: barH,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.72 + wave * 0.28),
                    borderRadius: BorderRadius.circular(2),
                  ),
                );
              },
            ),
          ],
        ],
      ),
    );
  }
}

class _WrappedAuroraPainter extends CustomPainter {
  final double phase;
  final Color primary;
  final Color secondary;
  final Color tertiary;

  const _WrappedAuroraPainter({
    required this.phase,
    required this.primary,
    required this.secondary,
    required this.tertiary,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFF0A0C14),
    );

    void drawOrb(Offset center, double radius, Color color, double alpha) {
      final paint = Paint()
        ..shader = ui.Gradient.radial(
          center,
          radius,
          [
            color.withValues(alpha: alpha),
            color.withValues(alpha: 0.0),
          ],
        );
      canvas.drawCircle(center, radius, paint);
    }

    final c1 = Offset(
      size.width * (0.28 + 0.18 * math.cos(phase)),
      size.height * (0.35 + 0.25 * math.sin(phase)),
    );
    final c2 = Offset(
      size.width * (0.76 + 0.15 * math.sin(phase * 0.9 + 1.2)),
      size.height * (0.62 + 0.28 * math.cos(phase * 1.1)),
    );
    final c3 = Offset(
      size.width * (0.52 + 0.22 * math.cos(phase * 0.7 + 2.6)),
      size.height * (0.22 + 0.26 * math.sin(phase * 1.3 + 0.8)),
    );

    drawOrb(c1, size.width * 0.44, primary, 0.42);
    drawOrb(c2, size.width * 0.40, secondary, 0.34);
    drawOrb(c3, size.width * 0.34, tertiary, 0.26);
  }

  @override
  bool shouldRepaint(covariant _WrappedAuroraPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.primary != primary ||
      oldDelegate.secondary != secondary;
}
