import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../providers/account_provider.dart';
import '../providers/audio_lab_provider.dart';
import '../providers/library_provider.dart';
import '../providers/prefs_provider.dart';
import '../providers/toast_provider.dart';
import '../services/connect_service.dart';
import '../services/discord_rpc_service.dart';
import '../services/library_db.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_motion.dart';
import 'glass_surface.dart';

enum BadgeCategory {
  milestones,
  streaks,
  devotion,
  library,
  discovery,
  community;

  String get label => switch (this) {
        BadgeCategory.milestones => 'Milestones',
        BadgeCategory.streaks => 'Streaks',
        BadgeCategory.devotion => 'Devotion',
        BadgeCategory.library => 'Library',
        BadgeCategory.discovery => 'Discovery',
        BadgeCategory.community => 'Community',
      };
}

enum BadgeTier {
  bronze,
  silver,
  gold,
  platinum,
  legend;

  String get label => switch (this) {
        BadgeTier.bronze => 'BRONZE',
        BadgeTier.silver => 'SILVER',
        BadgeTier.gold => 'GOLD',
        BadgeTier.platinum => 'PLATINUM',
        BadgeTier.legend => 'LEGEND',
      };

  Color get color => switch (this) {
        BadgeTier.bronze => const Color(0xFFCD7F32),
        BadgeTier.silver => const Color(0xFFCBD5E1),
        BadgeTier.gold => const Color(0xFFFBBF24),
        BadgeTier.platinum => const Color(0xFF67E8F9),
        BadgeTier.legend => const Color(0xFFE879F9),
      };
}

class CadenzaBadge {
  final String id;
  final String title;
  final String requirement;
  final String progressText;
  final IconData icon;
  final bool unlocked;
  final Color tint;
  final double progress;
  final BadgeCategory category;
  final BadgeTier tier;

  const CadenzaBadge({
    required this.id,
    required this.title,
    required this.requirement,
    required this.progressText,
    required this.icon,
    required this.unlocked,
    required this.tint,
    this.progress = 0.0,
    this.category = BadgeCategory.milestones,
    this.tier = BadgeTier.bronze,
  });
}

double _ratio(num current, num target) {
  if (target <= 0) return 0.0;
  return (current / target).clamp(0.0, 1.0).toDouble();
}

List<CadenzaBadge> evaluateCadenzaBadges({
  required ListeningStats stats,
  required int likedCount,
  required int playlistCount,
  required bool hasAccount,
  required bool hasDiscordOrConnect,
  required bool usesLossless,
  int followedArtistsCount = 0,
  int downloadsCount = 0,
  Set<String> syncedUnlockedIds = const {},
}) {
  final topTrackPlays = stats.topTracks.isNotEmpty ? stats.topTracks.first.plays : 0;
  final topArtistPlays = stats.topArtists.isNotEmpty ? stats.topArtists.first.plays : 0;
  final bestStreak = math.max(stats.currentStreakDays, stats.longestStreakDays);
  final totalHours = stats.totalMinutes / 60.0;

  final raw = <CadenzaBadge>[
    // Community & Setup
    CadenzaBadge(
      id: 'early',
      title: 'Early Supporter',
      requirement: 'Signed in with a Cadenza ID',
      progressText: hasAccount ? 'Unlocked' : 'Sign in to unlock',
      icon: Icons.verified_rounded,
      unlocked: hasAccount,
      tint: const Color(0xFFF5A623),
      progress: hasAccount ? 1.0 : 0.0,
      category: BadgeCategory.community,
      tier: BadgeTier.gold,
    ),
    CadenzaBadge(
      id: 'connected',
      title: 'Connected',
      requirement: 'Link Discord or pair PC & Phone',
      progressText: hasDiscordOrConnect ? 'Connected' : 'Link Discord or Connect in Settings',
      icon: Icons.devices_rounded,
      unlocked: hasDiscordOrConnect,
      tint: const Color(0xFF60A5FA),
      progress: hasDiscordOrConnect ? 1.0 : 0.0,
      category: BadgeCategory.community,
      tier: BadgeTier.silver,
    ),
    CadenzaBadge(
      id: 'audiophile',
      title: 'Audiophile',
      requirement: 'Stream music in Lossless FLAC mode',
      progressText: usesLossless ? 'Lossless enabled' : 'Switch quality to Lossless',
      icon: Icons.high_quality_rounded,
      unlocked: usesLossless,
      tint: const Color(0xFF38BDF8),
      progress: usesLossless ? 1.0 : 0.0,
      category: BadgeCategory.community,
      tier: BadgeTier.gold,
    ),

    // Listening Milestones — Plays
    CadenzaBadge(
      id: 'first_spin',
      title: 'First Spin',
      requirement: 'Play your very first track',
      progressText: '${stats.totalPlays.clamp(0, 1)} / 1 play',
      icon: Icons.album_rounded,
      unlocked: stats.totalPlays >= 1,
      tint: const Color(0xFFCD7F32),
      progress: _ratio(stats.totalPlays, 1),
      category: BadgeCategory.milestones,
      tier: BadgeTier.bronze,
    ),
    CadenzaBadge(
      id: 'club_100',
      title: '100 Club',
      requirement: 'Reach 100 total plays',
      progressText: '${stats.totalPlays.clamp(0, 100)} / 100 plays',
      icon: Icons.bolt_rounded,
      unlocked: stats.totalPlays >= 100,
      tint: const Color(0xFFFBBF24),
      progress: _ratio(stats.totalPlays, 100),
      category: BadgeCategory.milestones,
      tier: BadgeTier.bronze,
    ),
    CadenzaBadge(
      id: 'club_250',
      title: '250 Club',
      requirement: 'Reach 250 total plays',
      progressText: '${stats.totalPlays.clamp(0, 250)} / 250 plays',
      icon: Icons.flash_on_rounded,
      unlocked: stats.totalPlays >= 250,
      tint: const Color(0xFFCBD5E1),
      progress: _ratio(stats.totalPlays, 250),
      category: BadgeCategory.milestones,
      tier: BadgeTier.silver,
    ),
    CadenzaBadge(
      id: 'club_500',
      title: '500 Club',
      requirement: 'Reach 500 total plays',
      progressText: '${stats.totalPlays.clamp(0, 500)} / 500 plays',
      icon: Icons.electric_bolt_rounded,
      unlocked: stats.totalPlays >= 500,
      tint: const Color(0xFFFB923C),
      progress: _ratio(stats.totalPlays, 500),
      category: BadgeCategory.milestones,
      tier: BadgeTier.silver,
    ),
    CadenzaBadge(
      id: 'club_1k',
      title: '1K Club',
      requirement: 'Reach 1,000 total plays',
      progressText: '${stats.totalPlays.clamp(0, 1000)} / 1,000 plays',
      icon: Icons.workspace_premium_rounded,
      unlocked: stats.totalPlays >= 1000,
      tint: const Color(0xFFFBBF24),
      progress: _ratio(stats.totalPlays, 1000),
      category: BadgeCategory.milestones,
      tier: BadgeTier.gold,
    ),
    CadenzaBadge(
      id: 'club_2500',
      title: '2.5K Legend',
      requirement: 'Reach 2,500 total plays',
      progressText: '${stats.totalPlays.clamp(0, 2500)} / 2,500 plays',
      icon: Icons.stars_rounded,
      unlocked: stats.totalPlays >= 2500,
      tint: const Color(0xFF67E8F9),
      progress: _ratio(stats.totalPlays, 2500),
      category: BadgeCategory.milestones,
      tier: BadgeTier.platinum,
    ),
    CadenzaBadge(
      id: 'club_5k',
      title: '5K Legend',
      requirement: 'Reach 5,000 total plays',
      progressText: '${stats.totalPlays.clamp(0, 5000)} / 5,000 plays',
      icon: Icons.auto_awesome_rounded,
      unlocked: stats.totalPlays >= 5000,
      tint: const Color(0xFF38BDF8),
      progress: _ratio(stats.totalPlays, 5000),
      category: BadgeCategory.milestones,
      tier: BadgeTier.platinum,
    ),
    CadenzaBadge(
      id: 'club_10k',
      title: '10K Icon',
      requirement: 'Reach 10,000 total plays',
      progressText: '${stats.totalPlays.clamp(0, 10000)} / 10,000 plays',
      icon: Icons.emoji_events_rounded,
      unlocked: stats.totalPlays >= 10000,
      tint: const Color(0xFFE879F9),
      progress: _ratio(stats.totalPlays, 10000),
      category: BadgeCategory.milestones,
      tier: BadgeTier.legend,
    ),

    // Listening Milestones — Hours
    CadenzaBadge(
      id: 'binge_listener',
      title: 'Binge Listener',
      requirement: 'Listen for 10+ total hours',
      progressText: '${totalHours.clamp(0, 10).toStringAsFixed(1)} / 10h listened',
      icon: Icons.headphones_rounded,
      unlocked: stats.totalMinutes >= 600,
      tint: const Color(0xFFCD7F32),
      progress: _ratio(stats.totalMinutes, 600),
      category: BadgeCategory.milestones,
      tier: BadgeTier.bronze,
    ),
    CadenzaBadge(
      id: 'marathoner',
      title: 'Marathoner',
      requirement: 'Listen for 50+ total hours',
      progressText: '${totalHours.clamp(0, 50).toStringAsFixed(1)} / 50h listened',
      icon: Icons.hourglass_top_rounded,
      unlocked: stats.totalMinutes >= 3000,
      tint: const Color(0xFF2DD4BF),
      progress: _ratio(stats.totalMinutes, 3000),
      category: BadgeCategory.milestones,
      tier: BadgeTier.gold,
    ),
    CadenzaBadge(
      id: 'centurion',
      title: 'Centurion',
      requirement: 'Listen for 100+ total hours',
      progressText: '${totalHours.clamp(0, 100).toStringAsFixed(1)} / 100h listened',
      icon: Icons.timelapse_rounded,
      unlocked: stats.totalMinutes >= 6000,
      tint: const Color(0xFF67E8F9),
      progress: _ratio(stats.totalMinutes, 6000),
      category: BadgeCategory.milestones,
      tier: BadgeTier.platinum,
    ),

    // Devotion & Habits
    CadenzaBadge(
      id: 'on_repeat',
      title: 'On Repeat',
      requirement: 'Play one track 25+ times',
      progressText: '${topTrackPlays.clamp(0, 25)} / 25 plays on #1 track',
      icon: Icons.repeat_one_rounded,
      unlocked: topTrackPlays >= 25,
      tint: const Color(0xFFF472B6),
      progress: _ratio(topTrackPlays, 25),
      category: BadgeCategory.devotion,
      tier: BadgeTier.silver,
    ),
    CadenzaBadge(
      id: 'obsessed',
      title: 'Obsessed',
      requirement: 'Play one track 50+ times',
      progressText: '${topTrackPlays.clamp(0, 50)} / 50 plays on #1 track',
      icon: Icons.all_inclusive_rounded,
      unlocked: topTrackPlays >= 50,
      tint: const Color(0xFFFB7185),
      progress: _ratio(topTrackPlays, 50),
      category: BadgeCategory.devotion,
      tier: BadgeTier.gold,
    ),
    CadenzaBadge(
      id: 'loyal_fan',
      title: 'Loyal Fan',
      requirement: 'Play one artist 100+ times',
      progressText: '${topArtistPlays.clamp(0, 100)} / 100 plays on #1 artist',
      icon: Icons.favorite_border_rounded,
      unlocked: topArtistPlays >= 100,
      tint: const Color(0xFF67E8F9),
      progress: _ratio(topArtistPlays, 100),
      category: BadgeCategory.devotion,
      tier: BadgeTier.platinum,
    ),
    CadenzaBadge(
      id: 'night_owl',
      title: 'Night Owl',
      requirement: '20+ plays between 11 PM and 4 AM',
      progressText: '${stats.nightPlays.clamp(0, 20)} / 20 late-night plays',
      icon: Icons.nights_stay_rounded,
      unlocked: stats.nightPlays >= 20,
      tint: const Color(0xFFA78BFA),
      progress: _ratio(stats.nightPlays, 20),
      category: BadgeCategory.devotion,
      tier: BadgeTier.silver,
    ),
    CadenzaBadge(
      id: 'weekend_warrior',
      title: 'Weekend Warrior',
      requirement: 'Rack up 50+ plays this month',
      progressText: '${stats.monthPlays.clamp(0, 50)} / 50 plays this month',
      icon: Icons.weekend_rounded,
      unlocked: stats.monthPlays >= 50,
      tint: const Color(0xFFFB923C),
      progress: _ratio(stats.monthPlays, 50),
      category: BadgeCategory.devotion,
      tier: BadgeTier.silver,
    ),

    // Streaks
    CadenzaBadge(
      id: 'streak_3',
      title: 'Streak Starter',
      requirement: 'Hit a 3-day listening streak',
      progressText: '${bestStreak.clamp(0, 3)} / 3 day streak',
      icon: Icons.local_fire_department_rounded,
      unlocked: bestStreak >= 3,
      tint: const Color(0xFFF97316),
      progress: _ratio(bestStreak, 3),
      category: BadgeCategory.streaks,
      tier: BadgeTier.bronze,
    ),
    CadenzaBadge(
      id: 'streak_7',
      title: 'Dedicated',
      requirement: 'Hit a 7-day listening streak',
      progressText: '${bestStreak.clamp(0, 7)} / 7 day streak',
      icon: Icons.whatshot_rounded,
      unlocked: bestStreak >= 7,
      tint: const Color(0xFFEF4444),
      progress: _ratio(bestStreak, 7),
      category: BadgeCategory.streaks,
      tier: BadgeTier.silver,
    ),
    CadenzaBadge(
      id: 'streak_14',
      title: 'Fortnight Flow',
      requirement: 'Hit a 14-day listening streak',
      progressText: '${bestStreak.clamp(0, 14)} / 14 day streak',
      icon: Icons.bolt_outlined,
      unlocked: bestStreak >= 14,
      tint: const Color(0xFFFBBF24),
      progress: _ratio(bestStreak, 14),
      category: BadgeCategory.streaks,
      tier: BadgeTier.gold,
    ),
    CadenzaBadge(
      id: 'streak_30',
      title: 'Unstoppable',
      requirement: 'Hit a 30-day listening streak',
      progressText: '${bestStreak.clamp(0, 30)} / 30 day streak',
      icon: Icons.military_tech_rounded,
      unlocked: bestStreak >= 30,
      tint: const Color(0xFFE879F9),
      progress: _ratio(bestStreak, 30),
      category: BadgeCategory.streaks,
      tier: BadgeTier.legend,
    ),

    // Library & Curation
    CadenzaBadge(
      id: 'curator',
      title: 'Curator',
      requirement: 'Create 3 or more playlists',
      progressText: '${playlistCount.clamp(0, 3)} / 3 playlists',
      icon: Icons.queue_music_rounded,
      unlocked: playlistCount >= 3,
      tint: const Color(0xFF34D399),
      progress: _ratio(playlistCount, 3),
      category: BadgeCategory.library,
      tier: BadgeTier.bronze,
    ),
    CadenzaBadge(
      id: 'archivist',
      title: 'Archivist',
      requirement: 'Create 10 or more playlists',
      progressText: '${playlistCount.clamp(0, 10)} / 10 playlists',
      icon: Icons.library_music_rounded,
      unlocked: playlistCount >= 10,
      tint: const Color(0xFF10B981),
      progress: _ratio(playlistCount, 10),
      category: BadgeCategory.library,
      tier: BadgeTier.gold,
    ),
    CadenzaBadge(
      id: 'collector',
      title: 'Collector',
      requirement: 'Save 50+ liked songs',
      progressText: '${likedCount.clamp(0, 50)} / 50 liked songs',
      icon: Icons.favorite_rounded,
      unlocked: likedCount >= 50,
      tint: const Color(0xFFF87171),
      progress: _ratio(likedCount, 50),
      category: BadgeCategory.library,
      tier: BadgeTier.silver,
    ),
    CadenzaBadge(
      id: 'hoarder',
      title: 'Hoarder',
      requirement: 'Save 200+ liked songs',
      progressText: '${likedCount.clamp(0, 200)} / 200 liked songs',
      icon: Icons.diamond_rounded,
      unlocked: likedCount >= 200,
      tint: const Color(0xFFEC4899),
      progress: _ratio(likedCount, 200),
      category: BadgeCategory.library,
      tier: BadgeTier.gold,
    ),
    CadenzaBadge(
      id: 'offline_ready',
      title: 'Offline Ready',
      requirement: 'Download 10+ songs for offline play',
      progressText: '${downloadsCount.clamp(0, 10)} / 10 downloaded songs',
      icon: Icons.download_done_rounded,
      unlocked: downloadsCount >= 10,
      tint: const Color(0xFF38BDF8),
      progress: _ratio(downloadsCount, 10),
      category: BadgeCategory.library,
      tier: BadgeTier.silver,
    ),

    // Discovery
    CadenzaBadge(
      id: 'superfan',
      title: 'Superfan',
      requirement: 'Follow 5+ artists',
      progressText: '${followedArtistsCount.clamp(0, 5)} / 5 followed artists',
      icon: Icons.person_add_alt_1_rounded,
      unlocked: followedArtistsCount >= 5,
      tint: const Color(0xFFCD7F32),
      progress: _ratio(followedArtistsCount, 5),
      category: BadgeCategory.discovery,
      tier: BadgeTier.bronze,
    ),
    CadenzaBadge(
      id: 'taste_maker',
      title: 'Taste Maker',
      requirement: 'Follow 10+ artists',
      progressText: '${followedArtistsCount.clamp(0, 10)} / 10 followed artists',
      icon: Icons.auto_awesome_mosaic_rounded,
      unlocked: followedArtistsCount >= 10,
      tint: const Color(0xFFFBBF24),
      progress: _ratio(followedArtistsCount, 10),
      category: BadgeCategory.discovery,
      tier: BadgeTier.gold,
    ),
    CadenzaBadge(
      id: 'explorer',
      title: 'Explorer',
      requirement: 'Listen to 50+ unique artists',
      progressText: '${stats.uniqueArtists.clamp(0, 50)} / 50 unique artists',
      icon: Icons.explore_rounded,
      unlocked: stats.uniqueArtists >= 50,
      tint: const Color(0xFF818CF8),
      progress: _ratio(stats.uniqueArtists, 50),
      category: BadgeCategory.discovery,
      tier: BadgeTier.silver,
    ),
    CadenzaBadge(
      id: 'sonic_voyager',
      title: 'Sonic Voyager',
      requirement: 'Listen to 150+ unique artists',
      progressText: '${stats.uniqueArtists.clamp(0, 150)} / 150 unique artists',
      icon: Icons.public_rounded,
      unlocked: stats.uniqueArtists >= 150,
      tint: const Color(0xFF67E8F9),
      progress: _ratio(stats.uniqueArtists, 150),
      category: BadgeCategory.discovery,
      tier: BadgeTier.platinum,
    ),
  ];

  if (syncedUnlockedIds.isEmpty) return raw;
  return [
    for (final b in raw)
      if (!b.unlocked && syncedUnlockedIds.contains(b.id))
        CadenzaBadge(
          id: b.id,
          title: b.title,
          requirement: b.requirement,
          progressText: 'Unlocked (Synced)',
          icon: b.icon,
          unlocked: true,
          tint: b.tint,
          progress: 1.0,
          category: b.category,
          tier: b.tier,
        )
      else
        b,
  ];
}

void showCadenzaBadgeDetail(BuildContext context, CadenzaBadge b) {
  HapticFeedback.selectionClick();
  final pct = (b.progress.clamp(0.0, 1.0) * 100).round();
  showModalBottomSheet<void>(
    context: context,
      useRootNavigator: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
      child: GlassSurface(
        borderRadius: 24,
        forceBlur: true,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 22),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 38,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.25),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(height: 18),
              Container(
                width: 66,
                height: 66,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: b.unlocked ? b.tint.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.06),
                  border: Border.all(
                    color: b.unlocked ? b.tint.withValues(alpha: 0.72) : Colors.white.withValues(alpha: 0.14),
                    width: 1.6,
                  ),
                  boxShadow: b.unlocked
                      ? [BoxShadow(color: b.tint.withValues(alpha: 0.28), blurRadius: 22)]
                      : null,
                ),
                child: Icon(b.icon, size: 30, color: b.unlocked ? b.tint : Colors.white38),
              ),
              const SizedBox(height: 14),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: b.tier.color.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: b.tier.color.withValues(alpha: 0.45)),
                    ),
                    child: Text(
                      b.tier.label,
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.9,
                        color: b.tier.color,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    b.category.label.toUpperCase(),
                    style: const TextStyle(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.9,
                      color: CadenzaColors.textSecondary,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                b.title,
                style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Colors.white),
              ),
              const SizedBox(height: 4),
              Text(
                b.requirement,
                textAlign: TextAlign.center,
                style: const TextStyle(fontSize: 13, color: CadenzaColors.textSecondary),
              ),
              const SizedBox(height: 14),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: b.unlocked ? 1.0 : b.progress.clamp(0.0, 1.0),
                  minHeight: 6,
                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                  valueColor: AlwaysStoppedAnimation<Color>(
                    b.unlocked ? b.tint : b.tint.withValues(alpha: 0.65),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      b.progressText,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                        color: b.unlocked ? b.tint : Colors.white70,
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    b.unlocked ? 'UNLOCKED' : '$pct%',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.w800,
                      color: b.unlocked ? b.tint : CadenzaColors.textSecondary,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    ),
  );
}

void showCadenzaBadgesSheet(
  BuildContext context, {
  required List<CadenzaBadge> badges,
  required Color accent,
}) {
  HapticFeedback.selectionClick();
  showModalBottomSheet<void>(
    context: context,
      useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => _CadenzaBadgesSheet(badges: badges, accent: accent),
  );
}

enum _BadgeFilter { all, unlocked, locked }

class _CadenzaBadgesSheet extends StatefulWidget {
  final List<CadenzaBadge> badges;
  final Color accent;

  const _CadenzaBadgesSheet({
    required this.badges,
    required this.accent,
  });

  @override
  State<_CadenzaBadgesSheet> createState() => _CadenzaBadgesSheetState();
}

class _CadenzaBadgesSheetState extends State<_CadenzaBadgesSheet> {
  _BadgeFilter _filter = _BadgeFilter.all;

  @override
  Widget build(BuildContext context) {
    final total = widget.badges.length;
    final unlockedCount = widget.badges.where((b) => b.unlocked).length;
    final lockedCount = total - unlockedCount;
    final completion = total > 0 ? unlockedCount / total : 0.0;

    final filtered = widget.badges.where((b) {
      return switch (_filter) {
        _BadgeFilter.all => true,
        _BadgeFilter.unlocked => b.unlocked,
        _BadgeFilter.locked => !b.unlocked,
      };
    }).toList()
      ..sort((a, b) {
        final unlockCmp = (b.unlocked ? 1 : 0).compareTo(a.unlocked ? 1 : 0);
        if (unlockCmp != 0) return unlockCmp;
        return b.progress.compareTo(a.progress);
      });

    final maxH = MediaQuery.of(context).size.height * 0.84;

    return Container(
      constraints: BoxConstraints(maxHeight: maxH),
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: GlassSurface(
        borderRadius: 26,
        forceBlur: true,
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 16),
        child: SafeArea(
          top: false,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 38,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'CADENZA BADGES',
                          style: TextStyle(
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.2,
                            color: CadenzaColors.textSecondary,
                          ),
                        ),
                        SizedBox(height: 2),
                        Text(
                          'Your Trophy Shelf',
                          style: TextStyle(
                            fontSize: 21,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -0.4,
                            color: Colors.white,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                    decoration: BoxDecoration(
                      color: widget.accent.withValues(alpha: 0.16),
                      borderRadius: BorderRadius.circular(11),
                      border: Border.all(color: widget.accent.withValues(alpha: 0.45)),
                    ),
                    child: Text(
                      '$unlockedCount / $total',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w800,
                        color: widget.accent,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(
                  value: completion.clamp(0.0, 1.0),
                  minHeight: 5,
                  backgroundColor: Colors.white.withValues(alpha: 0.10),
                  valueColor: AlwaysStoppedAnimation<Color>(widget.accent),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  _filterChip('All ($total)', _BadgeFilter.all),
                  const SizedBox(width: 8),
                  _filterChip('Unlocked ($unlockedCount)', _BadgeFilter.unlocked),
                  const SizedBox(width: 8),
                  _filterChip('Locked ($lockedCount)', _BadgeFilter.locked),
                ],
              ),
              const SizedBox(height: 12),
              Flexible(
                child: filtered.isEmpty
                    ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 32),
                        child: Center(
                          child: Text(
                            _filter == _BadgeFilter.unlocked
                                ? 'Keep listening to unlock your first badge.'
                                : 'You unlocked every single Cadenza badge!',
                            style: const TextStyle(fontSize: 13.5, color: CadenzaColors.textSecondary),
                          ),
                        ),
                      )
                    : ListView.separated(
                        shrinkWrap: true,
                        itemCount: filtered.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 8),
                        itemBuilder: (ctx, i) => CadenzaBadgeProgressRow(
                          badge: filtered[i],
                          onTap: () => showCadenzaBadgeDetail(ctx, filtered[i]),
                        ),
                      ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _filterChip(String label, _BadgeFilter f) {
    final active = _filter == f;
    return SpringTap(
      pressedScale: 0.94,
      onTap: () {
        HapticFeedback.selectionClick();
        setState(() => _filter = f);
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: active ? widget.accent.withValues(alpha: 0.22) : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: active ? widget.accent : Colors.white.withValues(alpha: 0.12),
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            fontWeight: FontWeight.w700,
            color: active ? widget.accent : CadenzaColors.text,
          ),
        ),
      ),
    );
  }
}

class CadenzaBadgeProgressRow extends StatelessWidget {
  final CadenzaBadge badge;
  final VoidCallback? onTap;

  const CadenzaBadgeProgressRow({
    super.key,
    required this.badge,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final b = badge;
    final pct = (b.progress.clamp(0.0, 1.0) * 100).round();
    return SpringTap(
      pressedScale: 0.98,
      onTap: onTap ?? () => showCadenzaBadgeDetail(context, b),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: b.unlocked ? b.tint.withValues(alpha: 0.10) : Colors.white.withValues(alpha: 0.04),
          borderRadius: BorderRadius.circular(15),
          border: Border.all(
            color: b.unlocked ? b.tint.withValues(alpha: 0.42) : Colors.white.withValues(alpha: 0.08),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 40,
              height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: b.unlocked ? b.tint.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.06),
                border: Border.all(
                  color: b.unlocked ? b.tint.withValues(alpha: 0.65) : Colors.white.withValues(alpha: 0.12),
                ),
              ),
              child: Icon(
                b.icon,
                size: 19,
                color: b.unlocked ? b.tint : Colors.white.withValues(alpha: 0.34),
              ),
            ),
            const SizedBox(width: 11),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Flexible(
                        child: Text(
                          b.title,
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.fade,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: b.unlocked ? Colors.white : Colors.white.withValues(alpha: 0.72),
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: b.tier.color.withValues(alpha: b.unlocked ? 0.18 : 0.08),
                          borderRadius: BorderRadius.circular(5),
                        ),
                        child: Text(
                          b.tier.label,
                          style: TextStyle(
                            fontSize: 8.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                            color: b.unlocked ? b.tier.color : b.tier.color.withValues(alpha: 0.55),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 2),
                  Text(
                    b.requirement,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            value: b.unlocked ? 1.0 : b.progress.clamp(0.0, 1.0),
                            minHeight: 4,
                            backgroundColor: Colors.white.withValues(alpha: 0.09),
                            valueColor: AlwaysStoppedAnimation<Color>(
                              b.unlocked ? b.tint : b.tint.withValues(alpha: 0.65),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Text(
                        b.unlocked ? 'Unlocked' : '$pct%',
                        style: TextStyle(
                          fontSize: 10.5,
                          fontWeight: FontWeight.w700,
                          color: b.unlocked ? b.tint : CadenzaColors.textSecondary,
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
    );
  }
}

class CadenzaBadgesShelf extends StatelessWidget {
  final List<CadenzaBadge> badges;
  final bool compact;

  const CadenzaBadgesShelf({
    super.key,
    required this.badges,
    this.compact = false,
  });

  @override
  Widget build(BuildContext context) {
    final ordered = [...badges]..sort((a, b) => (b.unlocked ? 1 : 0).compareTo(a.unlocked ? 1 : 0));
    if (compact) {
      final earned = ordered.where((b) => b.unlocked).toList();
      if (earned.isEmpty) return const SizedBox.shrink();
      return Wrap(
        spacing: 6,
        runSpacing: 6,
        children: [
          for (final b in earned)
            SpringTap(
              pressedScale: 0.92,
              onTap: () => showCadenzaBadgeDetail(context, b),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(
                  color: b.tint.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(color: b.tint.withValues(alpha: 0.42)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(b.icon, size: 12, color: b.tint),
                    const SizedBox(width: 5),
                    Text(
                      b.title,
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: b.tint),
                    ),
                  ],
                ),
              ),
            ),
        ],
      );
    }

    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final b in ordered)
          SpringTap(
            pressedScale: 0.94,
            onTap: () => showCadenzaBadgeDetail(context, b),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 8),
              decoration: BoxDecoration(
                color: b.unlocked ? b.tint.withValues(alpha: 0.14) : Colors.white.withValues(alpha: 0.04),
                borderRadius: BorderRadius.circular(13),
                border: Border.all(
                  color: b.unlocked ? b.tint.withValues(alpha: 0.48) : Colors.white.withValues(alpha: 0.09),
                ),
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    b.icon,
                    size: 15,
                    color: b.unlocked ? b.tint : Colors.white.withValues(alpha: 0.28),
                  ),
                  const SizedBox(width: 6),
                  Text(
                    b.title,
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: b.unlocked ? Colors.white : Colors.white.withValues(alpha: 0.36),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

/// Lightweight watcher mounted near the root of the app that silently seeds
/// already-unlocked badges on first run (`seen_unlocked_badges_v1`) and
/// announces every newly unlocked badge via [ToastController.showBadgeUnlocked].
class BadgeUnlockWatcher extends ConsumerStatefulWidget {
  final Widget child;
  const BadgeUnlockWatcher({super.key, required this.child});

  @override
  ConsumerState<BadgeUnlockWatcher> createState() => _BadgeUnlockWatcherState();
}

class _BadgeUnlockWatcherState extends ConsumerState<BadgeUnlockWatcher> {
  static const _prefsKey = 'seen_unlocked_badges_v1';

  Set<String>? _seenIds;
  bool _needsInitialSeed = false;
  bool _prefsReady = false;
  bool _seedScheduled = false;
  Timer? _seedTimer;
  List<CadenzaBadge> _latestBadges = const [];

  @override
  void initState() {
    super.initState();
    unawaited(_initPrefs());
  }

  @override
  void dispose() {
    _seedTimer?.cancel();
    super.dispose();
  }

  Future<void> _initPrefs() async {
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getStringList(_prefsKey);
    if (!mounted) return;
    if (saved == null) {
      _needsInitialSeed = true;
      _prefsReady = true;
      _scheduleInitialSeed();
    } else {
      _seenIds = saved.toSet();
      _prefsReady = true;
      _checkNewUnlocks(_latestBadges);
    }
  }

  void _scheduleInitialSeed() {
    if (_seedScheduled) return;
    _seedScheduled = true;
    // Wait briefly so SQLite library hydration completes before seeding.
    _seedTimer?.cancel();
    _seedTimer = Timer(const Duration(milliseconds: 1400), () {
      if (!mounted || !_needsInitialSeed) return;
      final unlockedIds = _latestBadges.where((b) => b.unlocked).map((b) => b.id).toSet();
      _seenIds = unlockedIds;
      _needsInitialSeed = false;
      unawaited(_persistSeen(unlockedIds));
    });
  }

  Future<void> _persistSeen(Set<String> ids) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_prefsKey, ids.toList());
  }

  void _checkNewUnlocks(List<CadenzaBadge> badges) {
    if (!_prefsReady || _needsInitialSeed || _seenIds == null) return;
    final newlyUnlocked = <CadenzaBadge>[];
    for (final b in badges) {
      if (b.unlocked && !_seenIds!.contains(b.id)) {
        _seenIds!.add(b.id);
        newlyUnlocked.add(b);
      }
    }
    if (newlyUnlocked.isEmpty) return;
    final snapshot = Set<String>.of(_seenIds!);
    unawaited(_persistSeen(snapshot));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final notifier = ref.read(toastProvider.notifier);
      for (final badge in newlyUnlocked) {
        notifier.showBadgeUnlocked(badge);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final lib = ref.watch(libraryProvider);
    final appPrefs = ref.watch(appPrefsProvider);
    final acc = ref.watch(accountProvider);
    final dc = ref.watch(discordRpcProvider);
    final connect = ref.watch(connectProvider);
    final audioQuality = ref.watch(audioLabProvider.select((a) => a.audioQuality));

    final badges = evaluateCadenzaBadges(
      stats: lib.stats,
      likedCount: lib.likedSongs.length,
      playlistCount: lib.playlists.length,
      hasAccount: acc.isSignedIn,
      hasDiscordOrConnect: dc.isConnected || connect.devices.length > 1,
      usesLossless: audioQuality.toLowerCase() == 'lossless',
      followedArtistsCount: appPrefs.followedArtists.length,
      downloadsCount: lib.downloads.length,
      syncedUnlockedIds: appPrefs.syncedUnlockedBadges.toSet(),
    );
    final unlockedIds = [for (final b in badges) if (b.unlocked) b.id];
    if (unlockedIds.any((id) => !appPrefs.syncedUnlockedBadges.contains(id))) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          unawaited(ref.read(appPrefsProvider.notifier).mergeUnlockedBadges(unlockedIds));
        }
      });
    }

    _latestBadges = badges;
    if (appPrefs.loaded) {
      if (_needsInitialSeed) {
        _scheduleInitialSeed();
      } else {
        _checkNewUnlocks(badges);
      }
    }

    return widget.child;
  }
}
