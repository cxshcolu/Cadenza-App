import 'dart:async';
import 'dart:ui';
import 'package:cached_network_image/cached_network_image.dart';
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

class ArtistScreen extends ConsumerStatefulWidget {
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
  ConsumerState<ArtistScreen> createState() => _ArtistScreenState();
}

class _ArtistScreenState extends ConsumerState<ArtistScreen> {
  static const double _heroExpandedHeight = 328.0;

  final ScrollController _scrollCtrl = ScrollController();
  final ValueNotifier<double> _collapseT = ValueNotifier<double>(0.0);
  Color? _extractedAccent;
  String _extractedFromUrl = '';
  bool _routeSettled = false;
  bool _routeListenerAttached = false;
  Timer? _settleFallbackTimer;

  @override
  void initState() {
    super.initState();
    _scrollCtrl.addListener(_onScroll);
    _settleFallbackTimer = Timer(const Duration(milliseconds: 280), _markRouteSettled);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_routeListenerAttached) return;
    _routeListenerAttached = true;
    final anim = ModalRoute.of(context)?.animation;
    if (anim == null || anim.status == AnimationStatus.completed) {
      _markRouteSettled();
    } else {
      void onStatus(AnimationStatus status) {
        if (status == AnimationStatus.completed) {
          anim.removeStatusListener(onStatus);
          _markRouteSettled();
        }
      }
      anim.addStatusListener(onStatus);
    }
  }

  void _markRouteSettled() {
    if (_routeSettled || !mounted) return;
    _settleFallbackTimer?.cancel();
    setState(() => _routeSettled = true);
    if (widget.initialThumb.isNotEmpty) {
      _extractHeroAccent(widget.initialThumb);
    }
  }

  @override
  void dispose() {
    _settleFallbackTimer?.cancel();
    _scrollCtrl.removeListener(_onScroll);
    _scrollCtrl.dispose();
    _collapseT.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollCtrl.hasClients) return;
    final offset = _scrollCtrl.offset;
    final next = ((offset - 170.0) / 110.0).clamp(0.0, 1.0);
    if ((next - _collapseT.value).abs() > 0.015) {
      _collapseT.value = next;
    }
  }

  Future<void> _extractHeroAccent(String url) async {
    if (!_routeSettled || url.isEmpty || url == _extractedFromUrl) return;
    _extractedFromUrl = url;
    try {
      final scheme = await ColorScheme.fromImageProvider(
        provider: ResizeImage(CachedNetworkImageProvider(url), width: 96),
        brightness: Brightness.dark,
      );
      final hsl = HSLColor.fromColor(scheme.primary);
      final atmospheric = hsl
          .withSaturation(hsl.saturation.clamp(0.38, 0.80))
          .withLightness(hsl.lightness.clamp(0.42, 0.62))
          .toColor();
      if (mounted && _extractedFromUrl == url) {
        setState(() => _extractedAccent = atmospheric);
      }
    } catch (_) {}
  }

  TextStyle _displayStyle({
    required double size,
    FontWeight weight = FontWeight.w800,
    Color color = Colors.white,
    double letterSpacing = -0.5,
    double? height,
  }) =>
      TextStyle(
        fontFamily: 'Outfit',
        fontSize: size,
        fontWeight: weight,
        color: color,
        letterSpacing: letterSpacing,
        height: height,
      );

  TextStyle _bodyStyle({
    required double size,
    FontWeight weight = FontWeight.w500,
    Color color = CadenzaColors.text,
    double? letterSpacing,
    double? height,
    bool tabular = false,
  }) =>
      TextStyle(
        fontFamily: 'PlusJakartaSans',
        fontSize: size,
        fontWeight: weight,
        color: color,
        letterSpacing: letterSpacing,
        height: height,
        fontFeatures: tabular ? const [FontFeature.tabularFigures()] : null,
      );

  @override
  Widget build(BuildContext context) {
    final asyncArtist = ref.watch(_artistProvider(widget.browseId));
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final oledMode = ref.watch(themeSettingsProvider.select((t) => t.oledMode));
    final blurEnabled = ref.watch(themeSettingsProvider.select((t) => t.blurEnabled));
    final playingId = ref.watch(playerProvider.select((p) => p.current?.id));
    final isPlaying = ref.watch(playerProvider.select((p) => p.playing));
    final ctrl = ref.read(playerProvider.notifier);

    final bgColor = oledMode ? Colors.black : CadenzaColors.bg;
    final name = asyncArtist.asData?.value.name ?? widget.initialName;
    final isFollowing = ref.watch(
      appPrefsProvider.select((p) => p.isFollowingArtist(name)),
    );
    final subtitle = asyncArtist.asData?.value.subtitle ?? '';
    final thumb = (asyncArtist.asData?.value.thumbnail.isNotEmpty ?? false)
        ? asyncArtist.asData!.value.thumbnail
        : widget.initialThumb;

    if (_routeSettled && thumb.isNotEmpty && thumb != _extractedFromUrl) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _extractHeroAccent(thumb);
      });
    }

    final heroAtmosphere = _extractedAccent ?? accent;

    return Scaffold(
      backgroundColor: bgColor,
      body: Stack(
        fit: StackFit.expand,
        children: [
          const RepaintBoundary(child: WorkspaceBackdrop()),
          CustomScrollView(
            controller: _scrollCtrl,
            cacheExtent: 600,
            physics: const BouncingScrollPhysics(parent: AlwaysScrollableScrollPhysics()),
            slivers: [
              // Full-Bleed Parallax Hero Banner with sticky frosted top bar
              SliverAppBar(
                expandedHeight: _heroExpandedHeight,
                pinned: true,
                stretch: true,
                elevation: 0,
                scrolledUnderElevation: 0,
                automaticallyImplyLeading: false,
                backgroundColor: Colors.transparent,
                toolbarHeight: 58,
                titleSpacing: 0,
                title: _buildCollapsedBar(
                  context: context,
                  name: name,
                  bgColor: bgColor,
                  blurEnabled: blurEnabled,
                ),
                flexibleSpace: FlexibleSpaceBar(
                  collapseMode: CollapseMode.parallax,
                  stretchModes: const [
                    StretchMode.zoomBackground,
                    StretchMode.fadeTitle,
                  ],
                  background: _buildHeroBackground(
                    name: name,
                    subtitle: subtitle,
                    thumb: thumb,
                    bgColor: bgColor,
                    accent: accent,
                    heroAtmosphere: heroAtmosphere,
                  ),
                ),
              ),

              asyncArtist.when(
                loading: () => const SliverToBoxAdapter(
                  child: RepaintBoundary(child: _ArtistLoadingSkeleton()),
                ),
                error: (_, _) => SliverFillRemaining(
                  hasScrollBody: false,
                  child: _buildErrorState(accent),
                ),
                data: (artist) {
                  final topSongs = artist.topSongs.take(10).toList();
                  final isArtistActive =
                      playingId != null && topSongs.any((s) => s.id == playingId);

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

                  return SliverList(
                    delegate: SliverChildListDelegate([
                      // Tactile Action Pill Row
                      if (artist.topSongs.isNotEmpty)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            CadenzaMetrics.gutter,
                            12,
                            CadenzaMetrics.gutter,
                            24,
                          ),
                          child: _buildActionRow(
                            artist: artist,
                            name: name,
                            accent: accent,
                            isArtistActive: isArtistActive,
                            isPlaying: isPlaying,
                            isFollowing: isFollowing,
                            ctrl: ctrl,
                          ),
                        )
                      else
                        Padding(
                          padding: const EdgeInsets.fromLTRB(
                            CadenzaMetrics.gutter,
                            12,
                            CadenzaMetrics.gutter,
                            20,
                          ),
                          child: Align(
                            alignment: Alignment.centerLeft,
                            child: SizedBox(
                              width: 156,
                              child: _buildFollowButton(
                                name: name,
                                accent: accent,
                                isFollowing: isFollowing,
                              ),
                            ),
                          ),
                        ),

                      // Popular Tracks (01..10)
                      if (topSongs.isNotEmpty) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                          child: _buildSectionHeader(
                            title: 'Popular',
                            trailingLabel: '${topSongs.length} tracks',
                          ),
                        ),
                        const SizedBox(height: 10),
                        for (var i = 0; i < topSongs.length; i++)
                          _PopularTrackRow(
                            rank: i + 1,
                            song: topSongs[i],
                            active: topSongs[i].id == playingId,
                            isPlaying: isPlaying,
                            accent: accent,
                            onTap: () => ctrl.playList(artist.topSongs, i),
                            onMore: () => showSongContextSheet(context, ref, topSongs[i]),
                          ),
                        const SizedBox(height: 26),
                      ],

                      // Latest Release Editorial Spotlight
                      if (latestRelease != null) ...[
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                          child: _buildSectionHeader(title: 'Latest Release'),
                        ),
                        const SizedBox(height: 12),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                          child: _buildLatestReleaseCard(
                            context: context,
                            item: latestRelease,
                            accent: accent,
                          ),
                        ),
                        const SizedBox(height: 28),
                      ],

                      // Smooth Horizontal Shelves (Albums, Singles, Videos, Related Artists)
                      for (final shelf in artist.shelves) ...[
                        if (shelf.items.isNotEmpty) ...[
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                            child: _buildSectionHeader(title: shelf.title),
                          ),
                          const SizedBox(height: 12),
                          _buildShelfCarousel(
                            context: context,
                            shelf: shelf,
                            accent: accent,
                          ),
                          const SizedBox(height: 28),
                        ],
                      ],

                      // Editorial About Card
                      Padding(
                        padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
                        child: _buildAboutCard(
                          name: name,
                          subtitle: subtitle,
                          accent: accent,
                          heroAtmosphere: heroAtmosphere,
                        ),
                      ),

                      // Generous bottom clearance for floating mini-player + bottom navbar
                      const SizedBox(height: 184),
                    ]),
                  );
                },
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCollapsedBar({
    required BuildContext context,
    required String name,
    required Color bgColor,
    required bool blurEnabled,
  }) {
    return ValueListenableBuilder<double>(
      valueListenable: _collapseT,
      builder: (_, collapseT, _) {
        final barBg = bgColor.withValues(alpha: 0.78 * collapseT);
        final borderAlpha = 0.09 * collapseT;

        Widget barContent = Container(
          height: 58,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: barBg,
            border: Border(
              bottom: BorderSide(
                color: Colors.white.withValues(alpha: borderAlpha),
                width: 0.75,
              ),
            ),
          ),
          child: Row(
            children: [
              SpringTap(
                pressedScale: 0.90,
                onTap: () => Navigator.of(context).maybePop(),
                child: Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.black.withValues(alpha: 0.48),
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.16),
                      width: 0.9,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: const Icon(
                    Icons.arrow_back_ios_new_rounded,
                    size: 16,
                    color: Colors.white,
                  ),
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: IgnorePointer(
                  child: Opacity(
                    opacity: collapseT,
                    child: Transform.translate(
                      offset: Offset(0, (1.0 - collapseT) * 6.0),
                      child: Text(
                        name,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: _displayStyle(
                          size: 18,
                          weight: FontWeight.w800,
                          letterSpacing: -0.35,
                        ),
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 38),
            ],
          ),
        );

        if (_routeSettled && blurEnabled && collapseT > 0.05) {
          barContent = ClipRect(
            child: BackdropFilter(
              filter: ImageFilter.blur(
                sigmaX: 14.0 * collapseT,
                sigmaY: 14.0 * collapseT,
              ),
              child: barContent,
            ),
          );
        }

        return barContent;
      },
    );
  }

  Widget _buildHeroBackground({
    required String name,
    required String subtitle,
    required String thumb,
    required Color bgColor,
    required Color accent,
    required Color heroAtmosphere,
  }) {
    return RepaintBoundary(
      child: Stack(
      fit: StackFit.expand,
      children: [
        // Artist Banner Photo
        if (thumb.isNotEmpty)
          CachedNetworkImage(
            imageUrl: thumb,
            fit: BoxFit.cover,
            memCacheWidth: 720,
            fadeInDuration: const Duration(milliseconds: 180),
            alignment: const Alignment(0.0, -0.22),
            placeholder: (_, _) => Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [
                    heroAtmosphere.withValues(alpha: 0.35),
                    CadenzaColors.panel,
                    bgColor,
                  ],
                ),
              ),
            ),
            errorWidget: (_, _, _) => Container(
              color: CadenzaColors.panel,
              alignment: Alignment.center,
              child: CadenzaMark(size: 46, arcColor: accent),
            ),
          )
        else
          Container(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.0, -0.3),
                radius: 1.1,
                colors: [
                  heroAtmosphere.withValues(alpha: 0.35),
                  bgColor,
                ],
              ),
            ),
            alignment: Alignment.center,
            child: CadenzaMark(size: 48, arcColor: accent),
          ),

        // Subtle top vignette so status bar and frosted back button stay crisp
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.black.withValues(alpha: 0.46),
                Colors.transparent,
              ],
              stops: const [0.0, 0.34],
            ),
          ),
        ),

        // Cover-accent atmospheric color wash
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: RadialGradient(
              center: const Alignment(-0.75, 0.85),
              radius: 1.25,
              colors: [
                heroAtmosphere.withValues(alpha: 0.34),
                heroAtmosphere.withValues(alpha: 0.10),
                Colors.transparent,
              ],
              stops: const [0.0, 0.48, 1.0],
            ),
          ),
        ),

        // Multi-stop dark editorial dissolve into page background
        DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Colors.transparent,
                bgColor.withValues(alpha: 0.18),
                bgColor.withValues(alpha: 0.62),
                bgColor.withValues(alpha: 0.92),
                bgColor,
              ],
              stops: const [0.24, 0.50, 0.72, 0.90, 1.0],
            ),
          ),
        ),

        // Editorial Artist Name + Verified Badge + Listener Subtitle anchored bottom-left
        Positioned(
          left: CadenzaMetrics.gutter,
          right: CadenzaMetrics.gutter,
          bottom: 14,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.42),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.14),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.verified_rounded, size: 13, color: accent),
                    const SizedBox(width: 5),
                    Text(
                      'VERIFIED ARTIST',
                      style: _bodyStyle(
                        size: 10,
                        weight: FontWeight.w700,
                        color: Colors.white.withValues(alpha: 0.88),
                        letterSpacing: 1.1,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              Text(
                name,
                maxLines: 2,
                overflow: TextOverflow.fade,
                style: _displayStyle(
                  size: name.length > 18 ? 34 : 40,
                  weight: FontWeight.w800,
                  letterSpacing: -1.0,
                  height: 1.02,
                ),
              ),
              if (subtitle.isNotEmpty) ...[
                const SizedBox(height: 6),
                Text(
                  subtitle,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.fade,
                  style: _bodyStyle(
                    size: 13.5,
                    weight: FontWeight.w500,
                    color: Colors.white.withValues(alpha: 0.72),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
      ),
    );
  }

  Widget _buildFollowButton({
    required String name,
    required Color accent,
    required bool isFollowing,
  }) {
    final followFg = accent.computeLuminance() > 0.55 ? Colors.black : Colors.white;

    return SpringTap(
      pressedScale: 0.94,
      onTap: () async {
        HapticFeedback.lightImpact();
        final nowFollowing =
            await ref.read(appPrefsProvider.notifier).toggleFollowArtist(name);
        if (!mounted) return;
        ref.read(toastProvider.notifier).show(
              nowFollowing ? 'Following $name' : 'Unfollowed $name',
            );
      },
      child: isFollowing
          ? AnimatedContainer(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              height: 48,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.28),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(Icons.check_rounded, size: 18, color: followFg),
                  const SizedBox(width: 6),
                  Text(
                    'Following',
                    style: _bodyStyle(
                      size: 14,
                      weight: FontWeight.w700,
                      color: followFg,
                      letterSpacing: -0.1,
                    ),
                  ),
                ],
              ),
            )
          : GlassSurface(
              borderRadius: 24,
              fallbackColor: Colors.white.withValues(alpha: 0.08),
              child: SizedBox(
                height: 48,
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    const Icon(Icons.add_rounded, size: 19, color: Colors.white),
                    const SizedBox(width: 5),
                    Text(
                      'Follow',
                      style: _bodyStyle(
                        size: 14,
                        weight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _buildActionRow({
    required ArtistData artist,
    required String name,
    required Color accent,
    required bool isArtistActive,
    required bool isPlaying,
    required bool isFollowing,
    required PlayerController ctrl,
  }) {
    final playFg = accent.computeLuminance() > 0.55 ? Colors.black : Colors.white;

    return Row(
      children: [
        // Prominent Accent Play Pill
        Expanded(
          flex: 4,
          child: SpringTap(
            pressedScale: 0.94,
            onTap: () {
              if (isArtistActive) {
                ctrl.togglePlay();
              } else {
                ctrl.playList(artist.topSongs, 0);
              }
            },
            child: Container(
              height: 48,
              decoration: BoxDecoration(
                color: accent,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(
                    color: accent.withValues(alpha: 0.34),
                    blurRadius: 20,
                    offset: const Offset(0, 8),
                  ),
                ],
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(
                    (isArtistActive && isPlaying)
                        ? Icons.pause_rounded
                        : Icons.play_arrow_rounded,
                    color: playFg,
                    size: 24,
                  ),
                  const SizedBox(width: 5),
                  Text(
                    (isArtistActive && isPlaying) ? 'Pause' : 'Play',
                    style: _bodyStyle(
                      size: 15,
                      weight: FontWeight.w700,
                      color: playFg,
                      letterSpacing: -0.1,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 9),

        // Tactile Follow / Following Pill
        Expanded(
          flex: 5,
          child: _buildFollowButton(
            name: name,
            accent: accent,
            isFollowing: isFollowing,
          ),
        ),
        const SizedBox(width: 9),

        // Frosted Glass Shuffle Button
        SpringTap(
          pressedScale: 0.92,
          onTap: () {
            final shuffled = List<SongItem>.of(artist.topSongs)..shuffle();
            ctrl.playList(shuffled, 0);
          },
          child: GlassSurface(
            borderRadius: 24,
            fallbackColor: Colors.white.withValues(alpha: 0.08),
            child: const SizedBox(
              height: 48,
              width: 48,
              child: Center(
                child: Icon(Icons.shuffle_rounded, size: 19, color: Colors.white),
              ),
            ),
          ),
        ),
        const SizedBox(width: 8),

        // Frosted Glass Artist Radio Button
        SpringTap(
          pressedScale: 0.92,
          onTap: () {
            final first = artist.topSongs.first;
            playSongWithRadio(ref, first);
            ref.read(toastProvider.notifier).show('Playing $name Radio');
          },
          child: GlassSurface(
            borderRadius: 24,
            fallbackColor: Colors.white.withValues(alpha: 0.08),
            child: SizedBox(
              height: 48,
              width: 48,
              child: Center(
                child: Icon(
                  Icons.sensors_rounded,
                  size: 20,
                  color: Colors.white.withValues(alpha: 0.92),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildSectionHeader({
    required String title,
    String? trailingLabel,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.fade,
            style: _displayStyle(
              size: 21,
              weight: FontWeight.w800,
              letterSpacing: -0.45,
            ),
          ),
        ),
        if (trailingLabel != null)
          Text(
            trailingLabel,
            style: _bodyStyle(
              size: 12,
              weight: FontWeight.w600,
              color: CadenzaColors.textTertiary,
            ),
          ),
      ],
    );
  }

  Widget _buildLatestReleaseCard({
    required BuildContext context,
    required BrowseItem item,
    required Color accent,
  }) {
    final heroTag = 'artist-latest-${item.id}';
    return RepaintBoundary(
      child: SpringTap(
      pressedScale: 0.98,
      onTap: () => Navigator.of(context).push(
        cadenzaCollectionRoute<void>(
          (routeAnim) => CollectionScreen(
            browseId: item.id,
            initialTitle: item.title,
            initialThumb: item.thumbnail,
            heroTag: heroTag,
            routeAnimation: routeAnim,
          ),
        ),
      ),
      child: GlassSurface(
        borderRadius: 20,
        padding: const EdgeInsets.all(14),
        fallbackColor: Colors.white.withValues(alpha: 0.055),
        child: Row(
          children: [
            Hero(
              tag: heroTag,
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                    width: 0.8,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.36),
                      blurRadius: 14,
                      offset: const Offset(0, 6),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(11.5),
                  child: item.thumbnail.isNotEmpty
                      ? CachedNetworkImage(
                          imageUrl: item.thumbnail,
                          fit: BoxFit.cover,
                          memCacheWidth: 180,
                          memCacheHeight: 180,
                        )
                      : Container(
                          color: CadenzaColors.surfaceElevated,
                          alignment: Alignment.center,
                          child: CadenzaMark(size: 24, arcColor: accent),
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
                    'NEW RELEASE',
                    style: _bodyStyle(
                      size: 10,
                      weight: FontWeight.w700,
                      color: accent,
                      letterSpacing: 1.0,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item.title,
                    maxLines: 2,
                    overflow: TextOverflow.fade,
                    style: _displayStyle(
                      size: 16,
                      weight: FontWeight.w700,
                      letterSpacing: -0.25,
                      height: 1.2,
                    ),
                  ),
                  if (item.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Text(
                      item.subtitle,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: _bodyStyle(
                        size: 12.5,
                        weight: FontWeight.w500,
                        color: CadenzaColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              Icons.chevron_right_rounded,
              size: 22,
              color: Colors.white.withValues(alpha: 0.45),
            ),
          ],
        ),
      ),
      ),
    );
  }

  Future<void> _saveAlbumToPlaylists(BrowseItem item) async {
    final lib = ref.read(libraryProvider);
    final already = lib.playlists.any(
      (p) => p.name.trim().toLowerCase() == item.title.trim().toLowerCase(),
    );
    if (already) {
      ref.read(toastProvider.notifier).show('"${item.title}" is already in your Playlists');
      return;
    }
    HapticFeedback.selectionClick();
    ref.read(toastProvider.notifier).show('Saving "${item.title}" to Playlists...');
    try {
      final col = await ref.read(innerTubeProvider).fetchCollection(item.id);
      if (!mounted) return;
      if (col.songs.isEmpty) {
        ref.read(toastProvider.notifier).show('Could not load tracks for "${item.title}"');
        return;
      }
      final title = col.title.isNotEmpty ? col.title : item.title;
      await ref.read(libraryProvider.notifier).saveQueueAsPlaylist(title, col.songs);
      if (mounted) {
        ref.read(toastProvider.notifier).show('Saved "$title" (${col.songs.length} tracks) to Playlists');
      }
    } catch (_) {
      if (mounted) {
        ref.read(toastProvider.notifier).show('Could not save "${item.title}" right now');
      }
    }
  }

  Widget _buildShelfCarousel({
    required BuildContext context,
    required HomeSection shelf,
    required Color accent,
  }) {
    final lower = shelf.title.toLowerCase();
    final isVideoShelf = lower.contains('video');
    final isArtistShelf =
        lower.contains('fans') || lower.contains('similar') || lower.contains('artist');

    if (isVideoShelf) {
      return SizedBox(
        height: 176,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          physics: const BouncingScrollPhysics(),
          padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
          itemCount: shelf.items.length,
          separatorBuilder: (_, _) => const SizedBox(width: 14),
          itemBuilder: (_, idx) {
            final it = shelf.items[idx];
            return SpringTap(
              pressedScale: 0.96,
              onTap: () {
                if (it.song != null) playSongWithRadio(ref, it.song!);
              },
              child: SizedBox(
                width: 226,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      width: 226,
                      height: 128,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.10),
                          width: 0.9,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.34),
                            blurRadius: 14,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(13.5),
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (it.thumbnail.isNotEmpty)
                              CachedNetworkImage(
                                imageUrl: it.thumbnail,
                                fit: BoxFit.cover,
                                memCacheWidth: 420,
                              )
                            else
                              Container(color: CadenzaColors.surfaceElevated),
                            DecoratedBox(
                              decoration: BoxDecoration(
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    Colors.transparent,
                                    Colors.black.withValues(alpha: 0.52),
                                  ],
                                ),
                              ),
                            ),
                            Positioned(
                              right: 10,
                              bottom: 10,
                              child: Container(
                                width: 30,
                                height: 30,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: Colors.black.withValues(alpha: 0.55),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.22),
                                    width: 0.8,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: const Icon(
                                  Icons.play_arrow_rounded,
                                  size: 18,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      it.title,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: _bodyStyle(
                        size: 13.5,
                        weight: FontWeight.w600,
                        color: Colors.white,
                      ),
                    ),
                    if (it.subtitle.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        it.subtitle,
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: _bodyStyle(
                          size: 11.5,
                          weight: FontWeight.w500,
                          color: CadenzaColors.textSecondary,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            );
          },
        ),
      );
    }

    return SizedBox(
      height: isArtistShelf ? 182 : 204,
      child: ListView.separated(
        scrollDirection: Axis.horizontal,
        physics: const BouncingScrollPhysics(),
        padding: const EdgeInsets.symmetric(horizontal: CadenzaMetrics.gutter),
        itemCount: shelf.items.length,
        separatorBuilder: (_, _) => const SizedBox(width: 14),
        itemBuilder: (_, idx) {
          final it = shelf.items[idx];
          final roundArt = isArtistShelf || it.kind == 'artist';
          final cardSize = roundArt ? 126.0 : 146.0;
          final heroTag = roundArt
              ? 'artist-card-${it.id}-$idx'
              : 'artist-shelf-${shelf.title}-${it.id}-$idx';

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
                      heroTag: heroTag,
                      routeAnimation: routeAnim,
                    ),
                  ),
                );
              }
            },
            child: SizedBox(
              width: cardSize,
              child: Column(
                crossAxisAlignment:
                    roundArt ? CrossAxisAlignment.center : CrossAxisAlignment.start,
                children: [
                  Stack(
                    children: [
                      Hero(
                        tag: heroTag,
                        child: Container(
                          width: cardSize,
                          height: cardSize,
                          decoration: BoxDecoration(
                            shape: roundArt ? BoxShape.circle : BoxShape.rectangle,
                            borderRadius: roundArt ? null : BorderRadius.circular(14),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.10),
                              width: 0.9,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.36),
                                blurRadius: 16,
                                offset: const Offset(0, 7),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(roundArt ? cardSize / 2 : 13.5),
                            child: it.thumbnail.isNotEmpty
                                ? CachedNetworkImage(
                                    imageUrl: it.thumbnail,
                                    fit: BoxFit.cover,
                                    memCacheWidth: 320,
                                    memCacheHeight: 320,
                                  )
                                : Container(
                                    color: CadenzaColors.surfaceElevated,
                                    alignment: Alignment.center,
                                    child: CadenzaMark(size: 30, arcColor: accent),
                                  ),
                          ),
                        ),
                      ),
                      if (!roundArt && it.song == null)
                        Positioned(
                          right: 7,
                          bottom: 7,
                          child: Consumer(
                            builder: (_, cRef, _) {
                              final saved = cRef.watch(libraryProvider.select(
                                (l) => l.playlists.any(
                                  (p) => p.name.trim().toLowerCase() == it.title.trim().toLowerCase(),
                                ),
                              ));
                              return GestureDetector(
                                behavior: HitTestBehavior.opaque,
                                onTap: () => _saveAlbumToPlaylists(it),
                                child: Container(
                                  width: 30,
                                  height: 30,
                                  decoration: BoxDecoration(
                                    color: saved
                                        ? accent
                                        : Colors.black.withValues(alpha: 0.68),
                                    shape: BoxShape.circle,
                                    border: Border.all(
                                      color: saved
                                          ? accent
                                          : Colors.white.withValues(alpha: 0.24),
                                      width: 0.9,
                                    ),
                                  ),
                                  alignment: Alignment.center,
                                  child: Icon(
                                    saved ? Icons.bookmark_rounded : Icons.bookmark_add_outlined,
                                    size: 16,
                                    color: saved ? Colors.black : Colors.white,
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    it.title,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.fade,
                    textAlign: roundArt ? TextAlign.center : TextAlign.start,
                    style: _bodyStyle(
                      size: 13.5,
                      weight: FontWeight.w700,
                      color: Colors.white,
                    ),
                  ),
                  if (it.subtitle.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      it.subtitle,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      textAlign: roundArt ? TextAlign.center : TextAlign.start,
                      style: _bodyStyle(
                        size: 11.5,
                        weight: FontWeight.w500,
                        color: CadenzaColors.textSecondary,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _buildAboutCard({
    required String name,
    required String subtitle,
    required Color accent,
    required Color heroAtmosphere,
  }) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            heroAtmosphere.withValues(alpha: 0.14),
            Colors.white.withValues(alpha: 0.04),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.08),
          width: 0.9,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 15, color: accent),
              const SizedBox(width: 7),
              Text(
                'About $name',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: _displayStyle(
                  size: 17,
                  weight: FontWeight.w800,
                  letterSpacing: -0.3,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Text(
            subtitle.isNotEmpty
                ? '$name · $subtitle'
                : 'Explore top tracks, albums, singles, and curated radio from $name.',
            maxLines: 3,
            overflow: TextOverflow.fade,
            style: _bodyStyle(
              size: 13,
              weight: FontWeight.w500,
              color: CadenzaColors.textSecondary,
              height: 1.45,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildErrorState(Color accent) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 48, 32, 180),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.wifi_off_rounded,
            size: 36,
            color: Colors.white.withValues(alpha: 0.42),
          ),
          const SizedBox(height: 12),
          Text(
            'Could not load artist page',
            style: _displayStyle(size: 18, weight: FontWeight.w700),
          ),
          const SizedBox(height: 6),
          Text(
            'Check your connection and try again.',
            textAlign: TextAlign.center,
            style: _bodyStyle(
              size: 13,
              color: CadenzaColors.textSecondary,
            ),
          ),
          const SizedBox(height: 18),
          SpringTap(
            pressedScale: 0.94,
            onTap: () => ref.invalidate(_artistProvider(widget.browseId)),
            child: GlassSurface(
              borderRadius: 22,
              padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 10),
              child: Text(
                'Retry',
                style: _bodyStyle(
                  size: 13.5,
                  weight: FontWeight.w700,
                  color: accent,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PopularTrackRow extends StatelessWidget {
  final int rank;
  final SongItem song;
  final bool active;
  final bool isPlaying;
  final Color accent;
  final VoidCallback onTap;
  final VoidCallback onMore;

  const _PopularTrackRow({
    required this.rank,
    required this.song,
    required this.active,
    required this.isPlaying,
    required this.accent,
    required this.onTap,
    required this.onMore,
  });

  @override
  Widget build(BuildContext context) {
    final rankText = rank.toString().padLeft(2, '0');
    final durationText = song.formattedDuration;
    final metaLine = (song.album != null && song.album!.trim().isNotEmpty)
        ? song.album!.trim()
        : song.artist;

    return RepaintBoundary(
      child: Padding(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
      child: SpringTap(
        pressedScale: 0.985,
        onTap: onTap,
        onLongPress: onMore,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            color: active ? accent.withValues(alpha: 0.10) : Colors.transparent,
            border: active
                ? Border.all(color: accent.withValues(alpha: 0.22), width: 0.8)
                : null,
          ),
          child: Row(
            children: [
              // Numbered Rank (01..10)
              SizedBox(
                width: 26,
                child: Text(
                  rankText,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: active ? accent : CadenzaColors.textTertiary,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Rounded Square Artwork + Live PlayingBarsIcon overlay
              Container(
                width: 48,
                height: 48,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: active ? 0.22 : 0.08),
                    width: 0.8,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(9.5),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      if (song.thumbnail.isNotEmpty)
                        CachedNetworkImage(
                          imageUrl: song.thumbnail,
                          fit: BoxFit.cover,
                          memCacheWidth: 144,
                          memCacheHeight: 144,
                        )
                      else
                        Container(
                          color: CadenzaColors.surfaceElevated,
                          alignment: Alignment.center,
                          child: CadenzaMark(size: 18, arcColor: accent),
                        ),
                      if (active)
                        Container(
                          color: Colors.black.withValues(alpha: 0.52),
                          alignment: Alignment.center,
                          child: PlayingBarsIcon(
                            playing: isPlaying,
                            color: accent,
                            size: 16,
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(width: 12),

              // Title + Subtitle
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      song.title,
                      maxLines: 1,
                      softWrap: false,
                      overflow: TextOverflow.fade,
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: active ? accent : Colors.white,
                        letterSpacing: -0.15,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Row(
                      children: [
                        if (song.explicit) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
                            margin: const EdgeInsets.only(right: 5),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: const Text(
                              'E',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 9,
                                fontWeight: FontWeight.w800,
                                color: Colors.white70,
                                height: 1.1,
                              ),
                            ),
                          ),
                        ],
                        Expanded(
                          child: Text(
                            metaLine,
                            maxLines: 1,
                            softWrap: false,
                            overflow: TextOverflow.fade,
                            style: const TextStyle(
                              fontFamily: 'PlusJakartaSans',
                              fontSize: 12,
                              fontWeight: FontWeight.w500,
                              color: CadenzaColors.textSecondary,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),

              // Duration
              if (durationText.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text(
                  durationText,
                  style: const TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w500,
                    color: CadenzaColors.textTertiary,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ],

              // Context Menu Button
              const SizedBox(width: 2),
              SpringTap(
                pressedScale: 0.86,
                onTap: onMore,
                child: Padding(
                  padding: const EdgeInsets.all(6),
                  child: Icon(
                    Icons.more_horiz_rounded,
                    size: 20,
                    color: Colors.white.withValues(alpha: 0.56),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      ),
    );
  }
}

/// Smooth dark shimmer/pulse skeleton while ArtistData loads.
class _ArtistLoadingSkeleton extends StatefulWidget {
  const _ArtistLoadingSkeleton();

  @override
  State<_ArtistLoadingSkeleton> createState() => _ArtistLoadingSkeletonState();
}

class _ArtistLoadingSkeletonState extends State<_ArtistLoadingSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, _) {
        final slide = -1.2 + 3.4 * _ctrl.value;
        final shimmerGradient = LinearGradient(
          begin: Alignment(slide - 0.8, -0.2),
          end: Alignment(slide + 0.8, 0.2),
          colors: [
            Colors.white.withValues(alpha: 0.045),
            Colors.white.withValues(alpha: 0.115),
            Colors.white.withValues(alpha: 0.045),
          ],
          stops: const [0.0, 0.5, 1.0],
        );

        Widget bone({
          double? width,
          required double height,
          double radius = 10,
        }) =>
            Container(
              width: width,
              height: height,
              decoration: BoxDecoration(
                gradient: shimmerGradient,
                borderRadius: BorderRadius.circular(radius),
              ),
            );

        return Padding(
          padding: const EdgeInsets.fromLTRB(
            CadenzaMetrics.gutter,
            12,
            CadenzaMetrics.gutter,
            184,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Action Pill Row Skeleton
              Row(
                children: [
                  Expanded(flex: 5, child: bone(height: 48, radius: 24)),
                  const SizedBox(width: 10),
                  Expanded(flex: 4, child: bone(height: 48, radius: 24)),
                  const SizedBox(width: 10),
                  bone(width: 52, height: 48, radius: 24),
                ],
              ),
              const SizedBox(height: 28),

              // Section Title Skeleton
              bone(width: 112, height: 22, radius: 7),
              const SizedBox(height: 16),

              // Popular Track Rows Skeleton
              for (var i = 0; i < 6; i++) ...[
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  child: Row(
                    children: [
                      bone(width: 20, height: 14, radius: 4),
                      const SizedBox(width: 12),
                      bone(width: 48, height: 48, radius: 10),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            bone(
                              width: 145 + (i % 3) * 34.0,
                              height: 14,
                              radius: 5,
                            ),
                            const SizedBox(height: 7),
                            bone(
                              width: 92 + (i % 2) * 28.0,
                              height: 11,
                              radius: 4,
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 12),
                      bone(width: 32, height: 12, radius: 4),
                    ],
                  ),
                ),
              ],
              const SizedBox(height: 26),

              // Shelf Title Skeleton
              bone(width: 138, height: 22, radius: 7),
              const SizedBox(height: 14),

              // Horizontal Album Cards Skeleton
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        bone(height: 142, radius: 14),
                        const SizedBox(height: 10),
                        bone(width: 110, height: 13, radius: 5),
                        const SizedBox(height: 6),
                        bone(width: 72, height: 11, radius: 4),
                      ],
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        bone(height: 142, radius: 14),
                        const SizedBox(height: 10),
                        bone(width: 96, height: 13, radius: 5),
                        const SizedBox(height: 6),
                        bone(width: 64, height: 11, radius: 4),
                      ],
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }
}
