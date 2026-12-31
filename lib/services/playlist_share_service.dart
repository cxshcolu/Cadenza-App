import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../models/song.dart';

/// Encodes and decodes cross-platform shareable Cadenza playlist links
/// (`https://cxshcolu.me/cadenza?pl=...&ids=...&d=...` and `cadenza://playlist?...`).
class PlaylistShareService {
  static String encodeShareLink({
    required String name,
    required List<SongItem> songs,
  }) {
    final cleanName = name.trim().isEmpty ? 'Shared Playlist' : name.trim();
    final capped = songs.take(50).toList();
    final ids = capped.map((s) => s.id).where((id) => id.isNotEmpty).join(',');

    // Compact metadata payload so importing restores exact track titles & artists instantly
    final metaList = capped
        .where((s) => s.id.isNotEmpty)
        .map((s) => <String, dynamic>{
              'i': s.id,
              't': s.title,
              'a': s.artist,
              if (s.durationSecs != null && s.durationSecs! > 0) 'd': s.durationSecs,
            })
        .toList();
    final payloadBytes = utf8.encode(jsonEncode(metaList));
    final b64 = base64UrlEncode(payloadBytes).replaceAll('=', '');

    final params = <String, String>{
      'pl': cleanName,
      'ids': ids,
      if (b64.length <= 3600) 'd': b64,
    };
    return Uri.https('cxshcolu.me', '/cadenza', params).toString();
  }

  static String formatShareMessage({
    required String name,
    required List<SongItem> songs,
  }) {
    final link = encodeShareLink(name: name, songs: songs);
    final preview = songs.take(5).map((s) => '• ${s.title} - ${s.artist}').join('\n');
    final more = songs.length > 5 ? '\n+${songs.length - 5} more tracks' : '';
    return 'Listen to "$name" (${songs.length} tracks) on Cadenza:\n$preview$more\n\n$link';
  }

  /// Parses a shared Cadenza link (`https://cxshcolu.me/cadenza?...` or `cadenza://playlist?...`)
  /// into a playlist name + list of songs. Returns null if the input is not a Cadenza share link.
  static ({String name, List<SongItem> songs})? decodeShareLink(String raw) {
    final trimmed = raw.trim();
    // Extract URL if user pasted the full share message containing the link
    final urlMatch = RegExp(r'(https?://\S+|cadenza://\S+)').firstMatch(trimmed);
    final candidate = urlMatch?.group(0) ?? trimmed;
    final uri = Uri.tryParse(candidate);
    if (uri == null) return null;

    final name = (uri.queryParameters['pl'] ?? 'Shared Playlist').replaceAll('+', ' ').trim();
    final encodedMeta = uri.queryParameters['d'];
    if (encodedMeta != null && encodedMeta.isNotEmpty) {
      try {
        final padded = encodedMeta.padRight((encodedMeta.length + 3) ~/ 4 * 4, '=');
        final decoded = jsonDecode(utf8.decode(base64Url.decode(padded)));
        if (decoded is List) {
          final songs = <SongItem>[];
          for (final item in decoded.whereType<Map>()) {
            final id = (item['i'] ?? '').toString().trim();
            if (id.isEmpty) continue;
            final title = (item['t'] ?? 'Track ${songs.length + 1}').toString();
            final artist = (item['a'] ?? 'Shared Track').toString();
            final dur = (item['d'] as num?)?.toInt();
            songs.add(SongItem(
              id: id,
              title: title,
              artist: artist,
              thumbnail: 'https://i.ytimg.com/vi/$id/hqdefault.jpg',
              durationSecs: dur,
            ));
          }
          if (songs.isNotEmpty) {
            return (name: name.isEmpty ? 'Shared Playlist' : name, songs: songs);
          }
        }
      } catch (_) {}
    }

    final idsRaw = uri.queryParameters['ids'];
    if (idsRaw != null && idsRaw.isNotEmpty) {
      final ids = idsRaw.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty).take(50).toList();
      if (ids.isNotEmpty) {
        final songs = [
          for (var i = 0; i < ids.length; i++)
            SongItem(
              id: ids[i],
              title: 'Track ${i + 1}',
              artist: 'Shared Track',
              thumbnail: 'https://i.ytimg.com/vi/${ids[i]}/hqdefault.jpg',
            ),
        ];
        return (name: name.isEmpty ? 'Shared Playlist' : name, songs: songs);
      }
    }
    return null;
  }

  /// Copies the share link to clipboard and opens a sleek bottom sheet with Copy Link & Copy Tracklist options.
  static Future<void> showShareSheet(
    BuildContext context, {
    required String name,
    required List<SongItem> songs,
    required Color accent,
    required void Function(String msg) onToast,
  }) async {
    final link = encodeShareLink(name: name, songs: songs);
    final message = formatShareMessage(name: name, songs: songs);
    HapticFeedback.selectionClick();
    await showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: const Color(0xFF141824),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Share "$name"',
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.fade,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                '${songs.length} tracks · Importable on Cadenza Mobile & Desktop',
                style: TextStyle(
                  fontSize: 12.5,
                  color: Colors.white.withValues(alpha: 0.62),
                ),
              ),
              const SizedBox(height: 16),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                ),
                child: Text(
                  link,
                  maxLines: 2,
                  overflow: TextOverflow.fade,
                  style: TextStyle(
                    fontSize: 11.5,
                    color: Colors.white.withValues(alpha: 0.78),
                  ),
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      style: FilledButton.styleFrom(
                        backgroundColor: accent,
                        foregroundColor: Colors.black,
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                      ),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: link));
                        Navigator.of(ctx).pop();
                        onToast('Copied share link for "$name"');
                      },
                      icon: const Icon(Icons.link_rounded, size: 18),
                      label: const Text('Copy Link', style: TextStyle(fontWeight: FontWeight.w800)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: Colors.white,
                        side: BorderSide(color: Colors.white.withValues(alpha: 0.18)),
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(13)),
                      ),
                      onPressed: () {
                        Clipboard.setData(ClipboardData(text: message));
                        Navigator.of(ctx).pop();
                        onToast('Copied playlist & tracklist');
                      },
                      icon: const Icon(Icons.copy_all_rounded, size: 18),
                      label: const Text('Copy Post', style: TextStyle(fontWeight: FontWeight.w700)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
