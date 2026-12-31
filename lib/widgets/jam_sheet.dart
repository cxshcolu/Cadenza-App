import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/toast_provider.dart';
import '../services/jam_service.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_motion.dart';
import 'glass_surface.dart';

/// Opens the Liquid Glass **Listen Together (Jam Mode)** bottom sheet.
Future<void> showJamSheet(BuildContext context, WidgetRef ref) {
  return showModalBottomSheet<void>(
    context: context,
      useRootNavigator: true,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.56),
    builder: (_) => const _JamBottomSheet(),
  );
}

class _JamBottomSheet extends ConsumerStatefulWidget {
  const _JamBottomSheet();

  @override
  ConsumerState<_JamBottomSheet> createState() => _JamBottomSheetState();
}

class _JamBottomSheetState extends ConsumerState<_JamBottomSheet> {
  final TextEditingController _codeCtrl = TextEditingController();

  @override
  void dispose() {
    _codeCtrl.dispose();
    super.dispose();
  }

  Future<void> _copyCode(String code) async {
    await Clipboard.setData(ClipboardData(text: code));
    if (!mounted) return;
    ref.read(toastProvider.notifier).show('Copied Jam code $code');
  }

  Future<void> _pasteCode() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = JamService.normalizeCode(data?.text ?? '');
    if (text.isNotEmpty) {
      _codeCtrl.text = text;
      setState(() {});
    }
  }

  Future<void> _join() async {
    final raw = _codeCtrl.text.trim();
    if (raw.isEmpty) {
      ref.read(toastProvider.notifier).show('Paste a 6-character Jam code first.', isError: true);
      return;
    }
    final ok = await ref.read(jamProvider.notifier).joinJam(raw);
    if (!mounted) return;
    if (ok) {
      ref.read(toastProvider.notifier).show('Joined Jam · ${JamService.normalizeCode(raw)}');
    } else {
      final err = ref.read(jamProvider).error ?? 'Could not join Jam room.';
      ref.read(toastProvider.notifier).show(err, isError: true);
    }
  }

  @override
  Widget build(BuildContext context) {
    final jam = ref.watch(jamProvider);
    final theme = ref.watch(themeSettingsProvider);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final bottomPad = MediaQuery.of(context).padding.bottom;

    return Padding(
      padding: EdgeInsets.fromLTRB(12, 0, 12, bottomInset + bottomPad + 12),
      child: GlassSurface(
        borderRadius: 28,
        isModal: true,
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.24),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    color: theme.accent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(13),
                    border: Border.all(color: theme.accent.withValues(alpha: 0.40)),
                  ),
                  child: Icon(Icons.group_rounded, color: theme.accent, size: 21),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Flexible(
                            child: Text(
                              'Listen Together',
                              maxLines: 1,
                              softWrap: false,
                              overflow: TextOverflow.fade,
                              style: TextStyle(
                                fontFamily: 'Outfit',
                                fontSize: 19,
                                fontWeight: FontWeight.w800,
                                color: Colors.white,
                                letterSpacing: -0.3,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                            decoration: BoxDecoration(
                              color: theme.accent.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(6),
                              border: Border.all(color: theme.accent.withValues(alpha: 0.45)),
                            ),
                            child: Text(
                              'BETA',
                              style: TextStyle(
                                fontFamily: 'PlusJakartaSans',
                                fontSize: 9.5,
                                fontWeight: FontWeight.w800,
                                letterSpacing: 0.6,
                                color: theme.accent,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        jam.isActive
                            ? (jam.isHost ? 'Hosting live Jam room · Beta' : 'Synced with ${jam.hostName} · Beta')
                            : 'Beta: may have slight sync delay on pause or seek.',
                        maxLines: 1,
                        softWrap: false,
                        overflow: TextOverflow.fade,
                        style: const TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 12.5,
                          color: CadenzaColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                if (jam.isActive)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                      color: CadenzaColors.emerald.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: CadenzaColors.emerald.withValues(alpha: 0.45)),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(Icons.circle, size: 7, color: CadenzaColors.emerald),
                        const SizedBox(width: 5),
                        Text(
                          '${jam.listenerCount} LISTENING',
                          style: const TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            color: CadenzaColors.emerald,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 18),

            if (jam.isActive) ...[
              // Active Jam Room Card
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: theme.accent.withValues(alpha: 0.34)),
                ),
                child: Column(
                  children: [
                    Text(
                      jam.isHost ? 'SHARE THIS ROOM CODE' : 'CONNECTED ROOM',
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.1,
                        color: Colors.white.withValues(alpha: 0.60),
                      ),
                    ),
                    const SizedBox(height: 8),
                    SpringTap(
                      onTap: () => _copyCode(jam.roomCode!),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                        decoration: BoxDecoration(
                          color: Colors.black.withValues(alpha: 0.30),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              jam.roomCode!,
                              style: TextStyle(
                                fontFamily: 'Outfit',
                                fontSize: 28,
                                fontWeight: FontWeight.w900,
                                letterSpacing: 4.5,
                                color: theme.accent,
                              ),
                            ),
                            const SizedBox(width: 12),
                            Icon(Icons.copy_rounded, size: 18, color: Colors.white.withValues(alpha: 0.78)),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(
                          jam.isHost ? Icons.sensors_rounded : Icons.headphones_rounded,
                          size: 14,
                          color: CadenzaColors.emerald,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          jam.isHost
                              ? 'Broadcasting track & position every 3s'
                              : 'Auto-syncing playback with ${jam.hostName}',
                          maxLines: 1,
                          softWrap: false,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 12,
                            color: CadenzaColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                    if (jam.syncedSong != null) ...[
                      const SizedBox(height: 14),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.05),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                        ),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(9),
                              child: SizedBox(
                                width: 42,
                                height: 42,
                                child: jam.syncedSong!.thumbnail.isNotEmpty
                                    ? CachedNetworkImage(
                                        imageUrl: jam.syncedSong!.thumbnail,
                                        fit: BoxFit.cover,
                                        memCacheWidth: 120,
                                      )
                                    : Container(
                                        color: theme.accent.withValues(alpha: 0.2),
                                        child: Icon(Icons.music_note_rounded, color: theme.accent),
                                      ),
                              ),
                            ),
                            const SizedBox(width: 11),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    jam.syncedSong!.title,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.fade,
                                    style: const TextStyle(
                                      fontFamily: 'PlusJakartaSans',
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.white,
                                    ),
                                  ),
                                  Text(
                                    jam.syncedSong!.artist,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.fade,
                                    style: const TextStyle(
                                      fontFamily: 'PlusJakartaSans',
                                      fontSize: 12,
                                      color: CadenzaColors.textSecondary,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            Icon(
                              jam.isPlaying ? Icons.graphic_eq_rounded : Icons.pause_circle_outline_rounded,
                              color: jam.isPlaying ? theme.accent : CadenzaColors.textSecondary,
                              size: 20,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: SpringTap(
                      onTap: () => _copyCode(jam.roomCode!),
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(15),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                        ),
                        alignment: Alignment.center,
                        child: const Text(
                          'Copy Code',
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SpringTap(
                      onTap: () {
                        ref.read(jamProvider.notifier).leaveJam();
                        ref.read(toastProvider.notifier).show(
                              jam.isHost ? 'Jam room ended' : 'Left Jam room',
                            );
                      },
                      child: Container(
                        height: 46,
                        decoration: BoxDecoration(
                          color: CadenzaColors.coral.withValues(alpha: 0.20),
                          borderRadius: BorderRadius.circular(15),
                          border: Border.all(color: CadenzaColors.coral.withValues(alpha: 0.48)),
                        ),
                        alignment: Alignment.center,
                        child: Text(
                          jam.isHost ? 'End Jam' : 'Leave Jam',
                          style: const TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: CadenzaColors.coral,
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ] else ...[
              // Host a Jam CTA
              SpringTap(
                onTap: jam.isLoading
                    ? null
                    : () async {
                        final code = await ref.read(jamProvider.notifier).hostJam();
                        if (!mounted || code == null) return;
                        ref.read(toastProvider.notifier).show('Hosting Jam · $code');
                      },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        theme.accent,
                        theme.accent.withValues(alpha: 0.82),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      const Icon(Icons.podcasts_rounded, color: Color(0xFF0A0D14), size: 20),
                      const SizedBox(width: 9),
                      Text(
                        jam.isLoading ? 'Starting Jam...' : 'Host a Jam',
                        style: const TextStyle(
                          fontFamily: 'PlusJakartaSans',
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF0A0D14),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(child: Divider(color: Colors.white.withValues(alpha: 0.12))),
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    child: Text(
                      'OR JOIN A ROOM',
                      style: TextStyle(
                        fontFamily: 'PlusJakartaSans',
                        fontSize: 10.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.0,
                        color: Colors.white.withValues(alpha: 0.45),
                      ),
                    ),
                  ),
                  Expanded(child: Divider(color: Colors.white.withValues(alpha: 0.12))),
                ],
              ),
              const SizedBox(height: 14),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.06),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _codeCtrl,
                        textCapitalization: TextCapitalization.characters,
                        maxLength: 10,
                        style: const TextStyle(
                          fontFamily: 'Outfit',
                          fontSize: 17,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 2.2,
                          color: Colors.white,
                        ),
                        decoration: const InputDecoration(
                          counterText: '',
                          hintText: 'K7P9Q2',
                          hintStyle: TextStyle(
                            fontFamily: 'Outfit',
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 2.2,
                            color: CadenzaColors.textTertiary,
                          ),
                          border: InputBorder.none,
                        ),
                        onSubmitted: (_) => _join(),
                      ),
                    ),
                    IconButton(
                      tooltip: 'Paste code',
                      onPressed: _pasteCode,
                      icon: const Icon(Icons.content_paste_rounded, size: 18, color: CadenzaColors.textSecondary),
                    ),
                    SpringTap(
                      onTap: jam.isLoading ? null : _join,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
                        ),
                        child: const Text(
                          'Join',
                          style: TextStyle(
                            fontFamily: 'PlusJakartaSans',
                            fontSize: 13.5,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (jam.error != null && jam.error!.isNotEmpty) ...[
                const SizedBox(height: 10),
                Text(
                  jam.error!,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontFamily: 'PlusJakartaSans',
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: CadenzaColors.coral,
                  ),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}
