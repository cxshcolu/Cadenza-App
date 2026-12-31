import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import '../providers/library_provider.dart';
import '../services/library_db.dart';
import '../services/lyric_share_service.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_mark.dart';
import 'cadenza_motion.dart';
import 'glass_surface.dart';

Future<void> showShareStatsSheet(
  BuildContext context, {
  required ListeningStats stats,
  required int likedCount,
  required String monthLabel,
}) {
  return showModalBottomSheet<void>(
    context: context,
      useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _ShareStatsSheet(
      stats: stats,
      likedCount: likedCount,
      monthLabel: monthLabel,
    ),
  );
}

class _ShareStatsSheet extends ConsumerStatefulWidget {
  final ListeningStats stats;
  final int likedCount;
  final String monthLabel;

  const _ShareStatsSheet({
    required this.stats,
    required this.likedCount,
    required this.monthLabel,
  });

  @override
  ConsumerState<_ShareStatsSheet> createState() => _ShareStatsSheetState();
}

class _ShareStatsSheetState extends ConsumerState<_ShareStatsSheet> {
  final GlobalKey _captureKey = GlobalKey();
  String _style = 'studio'; // 'studio' | 'liquid' | 'obsidian'
  bool _exporting = false;
  String? _notice;
  bool _noticeError = false;
  Map<String, Uint8List> _installedIcons = {};

  @override
  void initState() {
    super.initState();
    unawaited(_loadApps());
  }

  Future<void> _loadApps() async {
    final apps = await LyricShareService.getInstalledAppIcons();
    if (mounted) setState(() => _installedIcons = apps);
  }

  void _showNotice(String msg, {bool error = false}) {
    if (!mounted) return;
    setState(() {
      _notice = msg;
      _noticeError = error;
    });
    Future<void>.delayed(const Duration(seconds: 3), () {
      if (mounted && _notice == msg) setState(() => _notice = null);
    });
  }

  Future<String?> _capturePng() async {
    final boundary = _captureKey.currentContext?.findRenderObject() as RenderRepaintBoundary?;
    if (boundary == null) return null;
    final img = await boundary.toImage(pixelRatio: 3.0);
    final byteData = await img.toByteData(format: ui.ImageByteFormat.png);
    img.dispose();
    if (byteData == null) return null;
    final dir = await getTemporaryDirectory();
    final file = File('${dir.path}/cadenza_stats_${DateTime.now().millisecondsSinceEpoch}.png');
    await file.writeAsBytes(byteData.buffer.asUint8List(), flush: true);
    return file.path;
  }

  Future<void> _handleTarget(String target) async {
    if (_exporting) return;
    HapticFeedback.mediumImpact();
    setState(() => _exporting = true);
    try {
      final path = await _capturePng();
      if (path == null || !mounted) return;
      if (target == 'save') {
        final ok = await LyricShareService.saveToGallery(
          path: path,
          mime: 'image/png',
          filename: 'Cadenza_Stats_${DateTime.now().millisecondsSinceEpoch}.png',
        );
        if (ok) {
          HapticFeedback.heavyImpact();
          _showNotice('Saved Stats Card to Pictures/Cadenza');
        } else {
          _showNotice('Could not save to gallery', error: true);
        }
      } else {
        await LyricShareService.shareFile(path: path, mime: 'image/png', target: target);
      }
    } catch (e) {
      _showNotice('Export failed: $e', error: true);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = ref.watch(themeSettingsProvider);
    final accent = theme.accent;
    final h = MediaQuery.of(context).size.height;

    final targets = <(String, String, Uint8List?, IconData?, Color, bool)>[];
    if (_installedIcons.containsKey('instagram')) {
      final ic = _installedIcons['instagram'];
      targets.add(('instagram_story', 'IG Story', ic, null, const Color(0xFFE1306C), true));
      targets.add(('instagram', 'Instagram', ic, null, const Color(0xFFC13584), false));
    }
    if (_installedIcons.containsKey('facebook')) {
      final ic = _installedIcons['facebook'];
      targets.add(('facebook_story', 'FB Story', ic, null, const Color(0xFF1877F2), true));
      targets.add(('facebook', 'Facebook', ic, null, const Color(0xFF1877F2), false));
    }
    if (_installedIcons.containsKey('discord')) {
      targets.add(('discord', 'Discord', _installedIcons['discord'], null, const Color(0xFF5865F2), false));
    }
    if (_installedIcons.containsKey('whatsapp')) {
      targets.add(('whatsapp', 'WhatsApp', _installedIcons['whatsapp'], null, const Color(0xFF25D366), false));
    }
    if (_installedIcons.containsKey('tiktok')) {
      targets.add(('tiktok', 'TikTok', _installedIcons['tiktok'], null, Colors.white, false));
    }
    if (_installedIcons.containsKey('telegram')) {
      targets.add(('telegram', 'Telegram', _installedIcons['telegram'], null, const Color(0xFF26A5E4), false));
    }
    targets.add(('save', 'Save', null, Icons.download_rounded, accent, false));
    targets.add(('system', 'More', null, Icons.share_rounded, Colors.white70, false));

    return SizedBox(
      height: h * 0.88,
      child: GlassSurface(
        isModal: true,
        borderRadius: 28,
        fallbackColor: const Color(0xFF0E1119),
        child: SafeArea(
          top: false,
          child: Stack(
            children: [
              Column(
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 40,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.24),
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 12, 8),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Share Stats Card',
                            style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800),
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded),
                          onPressed: () => Navigator.of(context).pop(),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.fromLTRB(18, 4, 18, 20),
                      child: Column(
                        children: [
                          SizedBox(
                            width: 248,
                            child: AspectRatio(
                              aspectRatio: 9 / 16,
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(22),
                                child: FittedBox(
                                  fit: BoxFit.contain,
                                  child: RepaintBoundary(
                                    key: _captureKey,
                                    child: SizedBox(
                                      width: 360,
                                      height: 640,
                                      child: _buildStatsCard(accent),
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          const SizedBox(height: 16),
                          Wrap(
                            alignment: WrapAlignment.center,
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              for (final (id, label) in const [
                                ('studio', 'Studio Glow'),
                                ('wrapped', 'Wrapped'),
                                ('liquid', 'Liquid Card'),
                                ('obsidian', 'Obsidian'),
                              ])
                                SpringTap(
                                  onTap: () => setState(() => _style = id),
                                  child: Container(
                                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 8),
                                    decoration: BoxDecoration(
                                      color: _style == id
                                          ? accent.withValues(alpha: 0.22)
                                          : Colors.white.withValues(alpha: 0.07),
                                      borderRadius: BorderRadius.circular(12),
                                      border: Border.all(
                                        color: _style == id ? accent : Colors.white.withValues(alpha: 0.12),
                                      ),
                                    ),
                                    child: Text(
                                      label,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w700,
                                        color: _style == id ? accent : Colors.white70,
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 18),
                          Wrap(
                            spacing: 14,
                            runSpacing: 14,
                            alignment: WrapAlignment.center,
                            children: [
                              for (final (key, label, iconBytes, fallbackIcon, col, isStoryRing) in targets)
                                SpringTap(
                                  onTap: () => _handleTarget(key),
                                  child: SizedBox(
                                    width: 64,
                                    child: Column(
                                      children: [
                                        Container(
                                          width: 52,
                                          height: 52,
                                          padding: EdgeInsets.all(isStoryRing ? 2.5 : 0),
                                          decoration: BoxDecoration(
                                            shape: BoxShape.circle,
                                            gradient: isStoryRing
                                                ? LinearGradient(
                                                    colors: key == 'instagram_story'
                                                        ? const [Color(0xFF833AB4), Color(0xFFFD1D1D), Color(0xFFFCAF45)]
                                                        : const [Color(0xFF1877F2), Color(0xFF00C6FF)],
                                                  )
                                                : null,
                                            color: iconBytes == null ? col.withValues(alpha: 0.16) : null,
                                            border: iconBytes == null
                                                ? Border.all(color: col.withValues(alpha: 0.55), width: 1.2)
                                                : null,
                                          ),
                                          child: iconBytes != null
                                              ? ClipOval(child: Image.memory(iconBytes, fit: BoxFit.cover))
                                              : Icon(fallbackIcon, color: col, size: 22),
                                        ),
                                        const SizedBox(height: 5),
                                        Text(
                                          label,
                                          maxLines: 1,
                                          overflow: TextOverflow.fade,
                                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w600),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
              if (_notice != null)
                Positioned(
                  left: 20,
                  right: 20,
                  bottom: 18,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
                    decoration: BoxDecoration(
                      color: _noticeError ? const Color(0xE67F1D1D) : const Color(0xE6141925),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: _noticeError ? CadenzaColors.coral : accent.withValues(alpha: 0.65),
                      ),
                    ),
                    child: Text(
                      _notice!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildStatsCard(Color accent) {
    final s = widget.stats;
    final hours = s.totalMinutes ~/ 60;
    final remMins = s.totalMinutes % 60;
    final timeStr = hours > 0 ? '${hours}h ${remMins}m' : '${remMins}m';
    final topArtists = s.topArtists.take(3).toList();
    final topTracks = s.topTracks.take(4).toList();
    final maxPlays = topArtists.isNotEmpty ? topArtists.first.plays.clamp(1, 999999) : 1;

    // Always alpha-blend onto an opaque dark Studio Slate base so exported PNGs are 100% opaque
    // and match the preview 1:1 (even when the user's accent color is pure White).
    const baseDark = Color(0xFF0A0D14);
    const midDark = Color(0xFF121623);
    final isBrightAccent = accent.computeLuminance() > 0.55;
    final studioGlowCol = Color.alphaBlend(
      accent.withValues(alpha: isBrightAccent ? 0.17 : 0.30),
      midDark,
    );
    final liquidTopCol = Color.alphaBlend(
      accent.withValues(alpha: isBrightAccent ? 0.16 : 0.28),
      const Color(0xFF141827),
    );

    final BoxDecoration bgDeco = switch (_style) {
      'obsidian' => const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFF0A0C12), Color(0xFF12151F), Color(0xFF090B10)],
          ),
        ),
      'wrapped' => BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color.alphaBlend(accent.withValues(alpha: 0.42), const Color(0xFF161326)),
              const Color(0xFF141122),
              const Color(0xFF090B12),
            ],
          ),
        ),
      'liquid' => BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              liquidTopCol,
              const Color(0xFF121624),
              baseDark,
            ],
          ),
        ),
      _ => BoxDecoration(
          gradient: RadialGradient(
            center: const Alignment(0.0, -1.05),
            radius: 1.15,
            colors: [
              studioGlowCol,
              midDark,
              baseDark,
            ],
            stops: const [0.0, 0.52, 1.0],
          ),
        ),
    };

    final cardFill = Color.alphaBlend(
      Colors.white.withValues(alpha: _style == 'liquid' ? 0.08 : 0.05),
      const Color(0xFF111521),
    );

    return Container(
      decoration: bgDeco,
      padding: const EdgeInsets.fromLTRB(22, 26, 22, 22),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CadenzaMark(size: 24, arcColor: accent),
              const SizedBox(width: 8),
              const Text(
                'LISTENING RECAP',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.4,
                  color: Colors.white70,
                ),
              ),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                ),
                child: Text(
                  widget.monthLabel,
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: accent),
                ),
              ),
            ],
          ),
          const SizedBox(height: 18),

          // Hero KPI Row
          Row(
            children: [
              Expanded(child: _miniStatBox('TIME LISTENED', timeStr, accent, cardFill)),
              const SizedBox(width: 8),
              Expanded(child: _miniStatBox('TOTAL PLAYS', '${s.totalPlays}', Colors.white, cardFill)),
              const SizedBox(width: 8),
              Expanded(child: _miniStatBox('LIKED SONGS', '${widget.likedCount}', Colors.white, cardFill)),
            ],
          ),
          const SizedBox(height: 16),

          // Top Artists Block
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardFill,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'TOP ARTISTS',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                    color: Colors.white60,
                  ),
                ),
                const SizedBox(height: 10),
                if (topArtists.isEmpty)
                  const Text('Listen more to fill your top artists', style: TextStyle(fontSize: 12, color: Colors.white54))
                else
                  for (var i = 0; i < topArtists.length; i++) ...[
                    Row(
                      children: [
                        Text(
                          '#${i + 1}',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w900,
                            color: i == 0 ? accent : Colors.white60,
                          ),
                        ),
                        const SizedBox(width: 8),
                        ClipOval(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: topArtists[i].thumbnail.isNotEmpty
                                ? CachedNetworkImage(
                                    imageUrl: topArtists[i].thumbnail,
                                    memCacheWidth: 72,
                                    memCacheHeight: 72,
                                    fit: BoxFit.cover,
                                    errorWidget: (_, _, _) => Container(color: Colors.white12),
                                  )
                                : Container(
                                    color: Colors.white12,
                                    alignment: Alignment.center,
                                    child: Text(
                                      topArtists[i].title.isNotEmpty ? topArtists[i].title[0].toUpperCase() : '♪',
                                      style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white70),
                                    ),
                                  ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            topArtists[i].title,
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.white),
                          ),
                        ),
                        Text(
                          '${topArtists[i].plays}×',
                          style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.white60),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: (topArtists[i].plays / maxPlays).clamp(0.10, 1.0),
                        minHeight: 4,
                        backgroundColor: Colors.white.withValues(alpha: 0.10),
                        valueColor: AlwaysStoppedAnimation<Color>(i == 0 ? accent : Colors.white70),
                      ),
                    ),
                    if (i != topArtists.length - 1) const SizedBox(height: 9),
                  ],
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Top Tracks Block (compact & balanced with up to 4 tracks)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: cardFill,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'MOST PLAYED TRACKS',
                  style: TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.1,
                    color: Colors.white60,
                  ),
                ),
                const SizedBox(height: 10),
                if (topTracks.isEmpty)
                  const Text('Your top songs will appear here', style: TextStyle(fontSize: 12, color: Colors.white54))
                else
                  for (var i = 0; i < topTracks.length; i++) ...[
                    Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: 34,
                            height: 34,
                            child: topTracks[i].thumbnail.isNotEmpty
                                ? CachedNetworkImage(imageUrl: topTracks[i].thumbnail, fit: BoxFit.cover)
                                : Container(color: Colors.white12),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                topTracks[i].title,
                                maxLines: 1,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800, color: Colors.white),
                              ),
                              Text(
                                topTracks[i].subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.fade,
                                style: const TextStyle(fontSize: 10.5, color: Colors.white60),
                              ),
                            ],
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.10),
                            borderRadius: BorderRadius.circular(7),
                          ),
                          child: Text(
                            '${topTracks[i].plays}×',
                            style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: Colors.white),
                          ),
                        ),
                      ],
                    ),
                    if (i != topTracks.length - 1) const SizedBox(height: 8),
                  ],
              ],
            ),
          ),
          const Spacer(),

          // Footer
          Row(
            children: [
              CadenzaMark(size: 18, arcColor: accent),
              const SizedBox(width: 7),
              const Text(
                'Cadenza',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.white),
              ),
              const Spacer(),
              const Text(
                'My Listening Stats',
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white54),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _miniStatBox(String label, String value, Color valColor, Color fill) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 11),
      decoration: BoxDecoration(
        color: fill,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.fade,
            style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w800, letterSpacing: 0.6, color: Colors.white60),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            maxLines: 1,
            overflow: TextOverflow.fade,
            style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900, color: valColor, letterSpacing: -0.4),
          ),
        ],
      ),
    );
  }
}
