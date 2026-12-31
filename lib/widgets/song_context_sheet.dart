import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/song.dart';
import '../providers/library_provider.dart';
import '../providers/music_provider.dart';
import '../providers/player_provider.dart';
import '../providers/toast_provider.dart';
import '../screens/artist_screen.dart';
import '../screens/collection_screen.dart';
import '../services/innertube_service.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_icon.dart';
import 'glass_surface.dart';

Future<void> showSongContextSheet(
  BuildContext context,
  WidgetRef ref,
  SongItem song,
) async {
  HapticFeedback.mediumImpact();
  final lib = ref.read(libraryProvider);
  final libCtrl = ref.read(libraryProvider.notifier);
  final playerCtrl = ref.read(playerProvider.notifier);
  final liked = lib.likedIds.contains(song.id);
  final downloaded = lib.downloadedIds.contains(song.id);
  final accent = ref.read(themeSettingsProvider).accent;

  await showModalBottomSheet<void>(
    context: context,
      useRootNavigator: true,
    backgroundColor: Colors.transparent,
    isScrollControlled: true,
    builder: (ctx) => RepaintBoundary(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: GlassSurface(
          borderRadius: 24,
          isModal: true,
          padding: const EdgeInsets.all(16),
          child: Material(
            type: MaterialType.transparency,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: SizedBox(
                        width: 48,
                        height: 48,
                        child: song.thumbnail.isNotEmpty
                            ? CachedNetworkImage(
                                imageUrl: song.thumbnail,
                                fit: BoxFit.cover,
                                memCacheWidth: 144,
                                memCacheHeight: 144,
                              )
                            : Container(color: CadenzaColors.surfaceElevated),
                      ),
                    ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        song.title,
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800),
                      ),
                      Text(
                        song.artist,
                        maxLines: 1,
                        overflow: TextOverflow.fade,
                        style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            // 4-Button Frosted Quick-Action Icon Strip (Like · Play Next · Playlist · Share)
            Row(
              children: [
                _quickActionTile(
                  icon: liked ? Icons.favorite_rounded : Icons.favorite_border_rounded,
                  label: liked ? 'Liked' : 'Like',
                  color: liked ? accent : Colors.white,
                  active: liked,
                  accent: accent,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    libCtrl.toggleLike(song);
                    ref.read(toastProvider.notifier).show(
                          liked ? 'Removed from Liked songs' : 'Added to Liked songs',
                        );
                    Navigator.of(ctx).pop();
                  },
                ),
                const SizedBox(width: 8),
                _quickActionTile(
                  icon: Icons.playlist_play_rounded,
                  label: 'Next',
                  color: Colors.white,
                  accent: accent,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    playerCtrl.playNext(song);
                    ref.read(toastProvider.notifier).show('Playing "${song.title}" next');
                    Navigator.of(ctx).pop();
                  },
                ),
                const SizedBox(width: 8),
                _quickActionTile(
                  icon: Icons.playlist_add_rounded,
                  label: 'Playlist',
                  color: Colors.white,
                  accent: accent,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Navigator.of(ctx).pop();
                    _showAddToPlaylistSheet(context, ref, song);
                  },
                ),
                const SizedBox(width: 8),
                _quickActionTile(
                  icon: Icons.ios_share_rounded,
                  label: 'Share',
                  color: Colors.white,
                  accent: accent,
                  onTap: () {
                    HapticFeedback.selectionClick();
                    Clipboard.setData(ClipboardData(text: 'https://cxshcolu.me/cadenza?track=${song.id}'));
                    ref.read(toastProvider.notifier).show('Copied link to "${song.title}"');
                    Navigator.of(ctx).pop();
                  },
                ),
              ],
            ),
            const SizedBox(height: 8),
            ListTile(
              dense: true,
              leading: const CadenzaIcon(CadenzaIcons.queue, size: 18),
              title: const Text('Add to queue'),
              onTap: () {
                playerCtrl.addToQueue(song);
                ref.read(toastProvider.notifier).show('Added "${song.title}" to queue');
                Navigator.of(ctx).pop();
              },
            ),
            ListTile(
              dense: true,
              leading: Icon(downloaded ? Icons.download_done_rounded : Icons.download_rounded, size: 20),
              title: Text(downloaded ? 'Remove offline download' : 'Download offline'),
              onTap: () {
                libCtrl.toggleDownload(song);
                ref.read(toastProvider.notifier).show(
                      downloaded ? 'Removed download' : 'Downloading "${song.title}"...',
                    );
                Navigator.of(ctx).pop();
              },
            ),
            if (!song.isLocal) ...[
              ListTile(
                dense: true,
                leading: const Icon(Icons.album_outlined, size: 20),
                title: const Text('View album'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  var albumId = song.albumId;
                  var albumTitle = song.album ?? song.title;
                  var thumb = song.thumbnail;
                  if (albumId == null || albumId.isEmpty) {
                    final hits = await ref
                        .read(innerTubeProvider)
                        .search('${song.artist} ${song.album ?? song.title}', filter: 'albums')
                        .catchError((_) => const <BrowseItem>[]);
                    final hit = hits.where((i) => i.kind == 'album').firstOrNull;
                    if (hit != null) {
                      albumId = hit.id;
                      albumTitle = hit.title;
                      if (hit.thumbnail.isNotEmpty) thumb = hit.thumbnail;
                    }
                  }
                  if (!context.mounted || albumId == null) return;
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => CollectionScreen(
                        browseId: albumId!,
                        initialTitle: albumTitle,
                        initialThumb: thumb,
                      ),
                    ),
                  );
                },
              ),
              ListTile(
                dense: true,
                leading: const Icon(Icons.person_outline_rounded, size: 20),
                title: const Text('View artist'),
                onTap: () async {
                  Navigator.of(ctx).pop();
                  var artistId = song.artistId;
                  var thumb = song.thumbnail;
                  if (artistId == null || artistId.isEmpty) {
                    final hits = await ref
                        .read(innerTubeProvider)
                        .search(song.artist, filter: 'artists')
                        .catchError((_) => const <BrowseItem>[]);
                    final hit = hits.where((i) => i.kind == 'artist').firstOrNull;
                    if (hit != null) {
                      artistId = hit.id;
                      if (hit.thumbnail.isNotEmpty) thumb = hit.thumbnail;
                    }
                  }
                  if (!context.mounted || artistId == null) return;
                  Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => ArtistScreen(
                        browseId: artistId!,
                        initialName: song.artist,
                        initialThumb: thumb,
                      ),
                    ),
                  );
                },
              ),
            ],
            ListTile(
              dense: true,
              leading: const CadenzaIcon(CadenzaIcons.share, size: 18),
              title: const Text('Share track link'),
              subtitle: const Text('Copies a clean Cadenza link', style: TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary)),
              onTap: () {
                Clipboard.setData(ClipboardData(text: 'https://cxshcolu.me/cadenza?track=${song.id}'));
                ref.read(toastProvider.notifier).show('Copied Cadenza link for "${song.title}"');
                Navigator.of(ctx).pop();
              },
            ),
          ],
        ),
          ),
        ),
      ),
    ),
  );
}

Future<void> _showAddToPlaylistSheet(
  BuildContext context,
  WidgetRef ref,
  SongItem song,
) async {
  final playlists = ref.read(libraryProvider).playlists;
  final nameCtrl = TextEditingController();
  bool creating = false;

  await showModalBottomSheet<void>(
    context: context,
      useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) => StatefulBuilder(
      builder: (ctx, setSheetState) {
        final bottomInset = MediaQuery.of(ctx).viewInsets.bottom;
        return RepaintBoundary(
          child: Padding(
            padding: EdgeInsets.fromLTRB(14, 0, 14, bottomInset + 14),
            child: GlassSurface(
              borderRadius: 24,
              isModal: true,
              padding: const EdgeInsets.all(16),
              child: Material(
                type: MaterialType.transparency,
                child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Add to playlist', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 10),
                if (creating) ...[
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.08),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                    ),
                    child: TextField(
                      controller: nameCtrl,
                      autofocus: true,
                      style: const TextStyle(color: Colors.white, fontSize: 14),
                      decoration: const InputDecoration(
                        hintText: 'New playlist name',
                        hintStyle: TextStyle(color: CadenzaColors.textTertiary),
                        border: InputBorder.none,
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      TextButton(
                        onPressed: () => setSheetState(() => creating = false),
                        child: const Text('Cancel', style: TextStyle(color: CadenzaColors.textSecondary)),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black),
                        onPressed: () async {
                          final name = nameCtrl.text.trim();
                          if (name.isEmpty) return;
                          final libCtrl = ref.read(libraryProvider.notifier);
                          final id = await libCtrl.createPlaylist(name);
                          if (id.isNotEmpty) {
                            await libCtrl.addSongToPlaylist(id, song);
                            ref.read(toastProvider.notifier).show('Added "${song.title}" to "$name"');
                          }
                          if (ctx.mounted) Navigator.of(ctx).pop();
                        },
                        child: const Text('Create & Add', style: TextStyle(fontWeight: FontWeight.w800)),
                      ),
                    ],
                  ),
                ] else ...[
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: Container(
                      width: 38,
                      height: 38,
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.10),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(Icons.add_rounded, color: Colors.white, size: 20),
                    ),
                    title: const Text('New playlist', style: TextStyle(fontWeight: FontWeight.w700)),
                    onTap: () => setSheetState(() => creating = true),
                  ),
                  if (playlists.isNotEmpty) const Divider(height: 12, color: Color(0x18FFFFFF)),
                  ConstrainedBox(
                    constraints: const BoxConstraints(maxHeight: 260),
                    child: ListView.builder(
                      shrinkWrap: true,
                      cacheExtent: 300,
                      itemCount: playlists.length,
                      itemBuilder: (_, i) {
                        final pl = playlists[i];
                        return ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: ClipRRect(
                            borderRadius: BorderRadius.circular(8),
                            child: SizedBox(
                              width: 38,
                              height: 38,
                              child: (pl.songs.isNotEmpty && pl.songs.first.thumbnail.isNotEmpty)
                                  ? CachedNetworkImage(
                                      imageUrl: pl.songs.first.thumbnail,
                                      fit: BoxFit.cover,
                                      memCacheWidth: 120,
                                      memCacheHeight: 120,
                                    )
                                  : Container(
                                      color: Colors.white.withValues(alpha: 0.08),
                                      alignment: Alignment.center,
                                      child: const Icon(Icons.queue_music_rounded, size: 18, color: Colors.white),
                                    ),
                            ),
                          ),
                          title: Text(pl.name, maxLines: 1, overflow: TextOverflow.fade, style: const TextStyle(fontWeight: FontWeight.w700)),
                          subtitle: Text('${pl.songs.length} songs', style: const TextStyle(fontSize: 11.5, color: CadenzaColors.textSecondary)),
                          onTap: () async {
                            await ref.read(libraryProvider.notifier).addSongToPlaylist(pl.id, song);
                            ref.read(toastProvider.notifier).show('Added "${song.title}" to "${pl.name}"');
                            if (ctx.mounted) Navigator.of(ctx).pop();
                          },
                        );
                      },
                    ),
                  ),
                ],
              ],
            ),
              ),
            ),
          ),
        );
      },
    ),
  );
  nameCtrl.dispose();
}

Widget _quickActionTile({
  required IconData icon,
  required String label,
  required Color color,
  required Color accent,
  required VoidCallback onTap,
  bool active = false,
}) {
  return Expanded(
    child: GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 10),
        decoration: BoxDecoration(
          color: active ? accent.withValues(alpha: 0.18) : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: active ? accent.withValues(alpha: 0.50) : Colors.white.withValues(alpha: 0.11),
          ),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 19, color: color),
            const SizedBox(height: 4),
            Text(
              label,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.fade,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: active ? accent : Colors.white.withValues(alpha: 0.88),
              ),
            ),
          ],
        ),
      ),
    ),
  );
}
