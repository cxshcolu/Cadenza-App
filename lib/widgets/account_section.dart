import 'dart:io';
import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/account_provider.dart';
import '../providers/audio_lab_provider.dart';
import '../providers/library_provider.dart';
import '../providers/prefs_provider.dart';
import '../providers/toast_provider.dart';
import '../services/discord_rpc_service.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_badges.dart';
import 'cadenza_icon.dart';
import 'cadenza_motion.dart';
import 'glass_surface.dart';
import 'gmail_logo.dart';

enum _AccountConfirm { signOut, unbindDiscord, unbindGoogle }

const _kAllGenres = [
  'Hip-Hop', 'Pop', 'Chill', 'R&B', 'Indie', 'Rock', 'Metal', 'Classical', 'Electronic', 'K-Pop', 'J-Pop', 'Jazz', 'Lo-Fi',
];

class AccountSection extends ConsumerStatefulWidget {
  const AccountSection({super.key});

  @override
  ConsumerState<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends ConsumerState<AccountSection> {
  bool _editingName = false;
  final _nameCtrl = TextEditingController();
  _AccountConfirm? _confirm;

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  Future<void> _pickImage({required bool isBanner}) async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['png', 'jpg', 'jpeg', 'webp', 'gif'],
    );
    final path = res?.files.single.path;
    if (path == null || path.isEmpty) return;
    if (isBanner) {
      await ref.read(accountProvider.notifier).setCustomBanner(path);
      ref.read(toastProvider.notifier).show('Profile banner updated');
    } else {
      await ref.read(accountProvider.notifier).setCustomAvatar(path);
      ref.read(toastProvider.notifier).show('Profile photo updated');
    }
  }

  @override
  Widget build(BuildContext context) {
    final acc = ref.watch(accountProvider);
    final accCtrl = ref.read(accountProvider.notifier);
    final prefs = ref.watch(appPrefsProvider);
    final prefsCtrl = ref.read(appPrefsProvider.notifier);
    final discord = ref.watch(discordRpcProvider);
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));

    ref.listen<AccountState>(accountProvider, (prev, next) {
      if (next.lastNotice != null && next.lastNotice != prev?.lastNotice) {
        ref.read(toastProvider.notifier).show(next.lastNotice!);
      }
    });

    final dcBound = acc.discordBound || discord.isConnected;
    final gBound = acc.googleBound;
    final signedIn = dcBound || gBound;

    final rawProfile = prefs.profileName.trim();
    final hasCustomName = rawProfile.isNotEmpty &&
        rawProfile.toLowerCase() != 'listener' &&
        rawProfile.toLowerCase() != 'cadenza listener';
    final displayName = hasCustomName
        ? rawProfile
        : (acc.discordDisplayName ??
            discord.displayName ??
            acc.googleName ??
            acc.discordUsername ??
            discord.username ??
            acc.googleEmail?.split('@').first ??
            'Cadenza Listener');
    final handle = signedIn ? (acc.discordUsername ?? discord.username ?? acc.googleEmail) : null;
    final subtitleLine = (handle != null && handle.isNotEmpty)
        ? '${handle.contains('@') ? handle : '@$handle'} · Member since ${acc.memberSince}'
        : 'Member since ${acc.memberSince}';
    final initial = displayName.isNotEmpty ? displayName[0].toUpperCase() : 'C';

    final hasCustomBanner = acc.customBannerPath != null && File(acc.customBannerPath!).existsSync();
    final hasCustomAvatar = acc.customAvatarPath != null && File(acc.customAvatarPath!).existsSync();
    final remoteAvatar = signedIn ? (acc.discordAvatarUrl ?? discord.avatarUrl ?? acc.googleAvatarUrl) : null;
    final remoteBannerUrl = signedIn ? (acc.discordBannerUrl ?? discord.bannerUrl) : null;
    final rawDcColor = signedIn ? (acc.discordBannerColor ?? discord.bannerColor) : null;
    final bannerTint = rawDcColor != null ? Color(0xFF000000 | rawDcColor) : prefs.bannerColor;
    final idLabel = signedIn
        ? 'Cadenza ID · ${acc.activeCadenzaId}'
        : 'Guest ID · ${acc.guestId}';

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text('Account', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w800, letterSpacing: -0.5)),
        const SizedBox(height: 14),

        // Hero Profile Card
        GlassSurface(
          borderRadius: 22,
          child: Stack(
            children: [
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // Banner (tappable to change banner)
                  GestureDetector(
                    onTap: () => _pickImage(isBanner: true),
                    child: SizedBox(
                      height: 118,
                      width: double.infinity,
                      child: hasCustomBanner
                          ? Image.file(File(acc.customBannerPath!), fit: BoxFit.cover)
                          : (remoteBannerUrl != null && remoteBannerUrl.isNotEmpty)
                              ? CachedNetworkImage(imageUrl: remoteBannerUrl, fit: BoxFit.cover)
                              : DecoratedBox(
                                  decoration: BoxDecoration(
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: signedIn
                                          ? [
                                              bannerTint.withValues(alpha: 0.85),
                                              bannerTint.withValues(alpha: 0.30),
                                              const Color(0xFF141722),
                                            ]
                                          : const [
                                              Color(0xFF9EA2AA),
                                              Color(0xFF5A5E68),
                                              Color(0xFF1B1E28),
                                            ],
                                    ),
                                  ),
                                ),
                    ),
                  ),

                  // Body under banner
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 12, 16, 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        // Right-aligned Change photo + Sign out row
                        Row(
                          mainAxisAlignment: MainAxisAlignment.end,
                          children: [
                            SpringTap(
                              pressedScale: 0.94,
                              onTap: () => _pickImage(isBanner: false),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.08),
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                                ),
                                child: const Text(
                                  'Change photo',
                                  style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white),
                                ),
                              ),
                            ),
                            if (signedIn) ...[
                              const SizedBox(width: 8),
                              SpringTap(
                                pressedScale: 0.94,
                                onTap: () => setState(() => _confirm = _AccountConfirm.signOut),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                  decoration: BoxDecoration(
                                    color: const Color(0x2EEF4444),
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(color: const Color(0x55F87171)),
                                  ),
                                  child: const Text(
                                    'Sign out',
                                    style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFFFCA5A5)),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        const SizedBox(height: 14),

                        // Editable Display Name + pencil icon
                        if (_editingName)
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: _nameCtrl,
                                  autofocus: true,
                                  style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Colors.white),
                                  decoration: const InputDecoration(
                                    isDense: true,
                                    hintText: 'Display name',
                                    border: UnderlineInputBorder(),
                                  ),
                                  onSubmitted: (v) {
                                    prefsCtrl.setProfileName(v);
                                    setState(() => _editingName = false);
                                  },
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.check_rounded, color: CadenzaColors.emerald),
                                onPressed: () {
                                  prefsCtrl.setProfileName(_nameCtrl.text);
                                  setState(() => _editingName = false);
                                  ref.read(toastProvider.notifier).show('Display name updated');
                                },
                              ),
                            ],
                          )
                        else
                          Row(
                            children: [
                              Flexible(
                                child: Text(
                                  displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.fade,
                                  style: const TextStyle(fontSize: 23, fontWeight: FontWeight.w900, letterSpacing: -0.45),
                                ),
                              ),
                              const SizedBox(width: 7),
                              SpringTap(
                                pressedScale: 0.85,
                                onTap: () {
                                  _nameCtrl.text = displayName;
                                  setState(() => _editingName = true);
                                },
                                child: const Padding(
                                  padding: EdgeInsets.all(4),
                                  child: Icon(Icons.edit_outlined, size: 17, color: CadenzaColors.textSecondary),
                                ),
                              ),
                            ],
                          ),
                        const SizedBox(height: 3),
                        Text(
                          subtitleLine,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary),
                        ),
                        const SizedBox(height: 12),

                        // Cadenza ID / Guest ID pill + Genre chips
                        Wrap(
                          spacing: 7,
                          runSpacing: 7,
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                              decoration: BoxDecoration(
                                color: Colors.white.withValues(alpha: 0.08),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(color: Colors.white.withValues(alpha: 0.24)),
                              ),
                              child: Text(
                                idLabel,
                                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white),
                              ),
                            ),
                            for (final g in (prefs.tasteGenres.isNotEmpty ? prefs.tasteGenres.take(4) : const ['Hip-Hop', 'Pop', 'Chill']))
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                                ),
                                child: Text(
                                  g,
                                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary),
                                ),
                              ),
                            SpringTap(
                              pressedScale: 0.90,
                              onTap: () => _openGenreEditor(context, prefs.tasteGenres, prefsCtrl, accent),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.05),
                                  borderRadius: BorderRadius.circular(9),
                                  border: Border.all(color: Colors.white.withValues(alpha: 0.10)),
                                ),
                                child: const Icon(Icons.add_rounded, size: 14, color: CadenzaColors.textSecondary),
                              ),
                            ),
                          ],
                        ),
                        // Top 3 Unlocked Trophy Badges pinned directly on the Profile Identity Card
                        Builder(
                          builder: (_) {
                            final lib = ref.watch(libraryProvider);
                            final audioQuality = ref.watch(audioLabProvider.select((a) => a.audioQuality));
                            final badges = evaluateCadenzaBadges(
                              stats: lib.stats,
                              likedCount: lib.likedSongs.length,
                              playlistCount: lib.playlists.length,
                              hasAccount: signedIn,
                              hasDiscordOrConnect: dcBound,
                              usesLossless: audioQuality == 'lossless',
                              followedArtistsCount: prefs.followedArtists.length,
                              downloadsCount: lib.downloads.length,
                              syncedUnlockedIds: prefs.syncedUnlockedBadges.toSet(),
                            );
                            final topUnlocked = badges.where((b) => b.unlocked).take(3).toList();
                            if (topUnlocked.isEmpty) return const SizedBox.shrink();
                            return Padding(
                              padding: const EdgeInsets.only(top: 10),
                              child: Wrap(
                                spacing: 7,
                                runSpacing: 7,
                                children: [
                                  for (final b in topUnlocked)
                                    Container(
                                      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                                      decoration: BoxDecoration(
                                        color: b.tint.withValues(alpha: 0.14),
                                        borderRadius: BorderRadius.circular(9),
                                        border: Border.all(color: b.tint.withValues(alpha: 0.38)),
                                      ),
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Icon(b.icon, size: 12.5, color: b.tint),
                                          const SizedBox(width: 5),
                                          Text(
                                            b.title,
                                            style: const TextStyle(
                                              fontSize: 11.5,
                                              fontWeight: FontWeight.w700,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                ],
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ],
              ),

              // Overlapping Rounded-Square Avatar anchored at bottom-left of banner
              Positioned(
                left: 18,
                top: 76,
                child: SpringTap(
                  pressedScale: 0.94,
                  onTap: () => _pickImage(isBanner: false),
                  child: Container(
                    width: 74,
                    height: 74,
                    decoration: BoxDecoration(
                      color: const Color(0xFF232732),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.22), width: 1.5),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.45),
                          blurRadius: 16,
                          offset: const Offset(0, 6),
                        ),
                      ],
                    ),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(16.5),
                      child: hasCustomAvatar
                          ? Image.file(File(acc.customAvatarPath!), fit: BoxFit.cover)
                          : (remoteAvatar != null
                              ? CachedNetworkImage(imageUrl: remoteAvatar, fit: BoxFit.cover)
                              : Center(
                                  child: Text(
                                    initial,
                                    style: const TextStyle(
                                      fontSize: 28,
                                      fontWeight: FontWeight.w900,
                                      color: Colors.white,
                                    ),
                                  ),
                                )),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),

        // Inline confirmation warning box when Sign out or Unbind is tapped
        if (_confirm != null) ...[
          const SizedBox(height: 12),
          _buildConfirmBanner(acc, accCtrl),
        ],

        const SizedBox(height: 22),
        const Text(
          'Account Bindings',
          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: CadenzaColors.textSecondary),
        ),
        const SizedBox(height: 4),
        const Text(
          'Bind Discord and/or Google to the same Cadenza ID. Unbinding one lets you safely swap to another email without mixing accounts.',
          style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary, height: 1.38),
        ),
        const SizedBox(height: 12),

        // Separate Discord Binding Glass Card
        GlassSurface(
          borderRadius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                ),
                alignment: Alignment.center,
                child: const CadenzaIcon(CadenzaIcons.discord, size: 20, color: Colors.white),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Discord', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      dcBound
                          ? 'Bound as @${acc.discordUsername ?? discord.username ?? 'connected'} · Syncs profile avatar, banner & account ID.'
                          : 'Bind your Discord account to sign in, sync playlists, and pull your avatar & banner.',
                      style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary, height: 1.32),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SpringTap(
                pressedScale: 0.94,
                onTap: discord.authorizing
                    ? null
                    : () {
                        if (dcBound) {
                          setState(() => _confirm = _AccountConfirm.unbindDiscord);
                        } else {
                          ref.read(discordRpcProvider.notifier).authorize();
                        }
                      },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                  decoration: BoxDecoration(
                    color: dcBound ? const Color(0x2EEF4444) : Colors.white,
                    borderRadius: BorderRadius.circular(11),
                    border: dcBound ? Border.all(color: const Color(0x55F87171)) : null,
                  ),
                  child: Text(
                    discord.authorizing ? 'Opening…' : (dcBound ? 'Unbind' : 'Bind Discord'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: dcBound ? const Color(0xFFFCA5A5) : Colors.black,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Separate Google Binding Glass Card
        GlassSurface(
          borderRadius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
                ),
                alignment: Alignment.center,
                child: const GmailLogo(size: 21),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('Google', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                    const SizedBox(height: 2),
                    Text(
                      gBound
                          ? 'Bound as ${acc.googleName ?? acc.googleEmail ?? 'connected'} · Syncs your playlists & account ID.'
                          : 'Bind a Google account to sign in and keep playlists synced across devices.',
                      style: const TextStyle(fontSize: 12, color: CadenzaColors.textSecondary, height: 1.32),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              SpringTap(
                pressedScale: 0.94,
                onTap: () {
                  if (gBound) {
                    setState(() => _confirm = _AccountConfirm.unbindGoogle);
                  } else if (acc.googleWaiting) {
                    accCtrl.cancelGoogleBind();
                  } else {
                    accCtrl.startGoogleBind();
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
                  decoration: BoxDecoration(
                    color: gBound ? const Color(0x2EEF4444) : Colors.white,
                    borderRadius: BorderRadius.circular(11),
                    border: gBound ? Border.all(color: const Color(0x55F87171)) : null,
                  ),
                  child: Text(
                    acc.googleWaiting ? 'Cancel' : (gBound ? 'Unbind' : 'Bind Google'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: gBound ? const Color(0xFFFCA5A5) : Colors.black,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildConfirmBanner(AccountState acc, AccountController accCtrl) {
    final (title, body, btnLabel, onConfirm) = switch (_confirm!) {
      _AccountConfirm.signOut => (
          'Sign out of ${acc.activeCadenzaId}?',
          'Your local Guest library (${acc.guestId}) stays safe on this device. You can sign back in anytime.',
          'Sign out',
          () async {
            await ref.read(discordRpcProvider.notifier).disconnect();
            await accCtrl.signOut();
            if (mounted) setState(() => _confirm = null);
          },
        ),
      _AccountConfirm.unbindDiscord => (
          'Unbind Discord?',
          acc.googleBound
              ? 'Your Cadenza ID stays active through Google. You can bind a different Discord account afterward.'
              : 'Discord is your only bound account — unbinding will sign you out into Guest mode (${acc.guestId}).',
          'Unbind Discord',
          () async {
            await ref.read(discordRpcProvider.notifier).disconnect();
            await accCtrl.unbindDiscord();
            if (mounted) setState(() => _confirm = null);
          },
        ),
      _AccountConfirm.unbindGoogle => (
          'Unbind Google?',
          acc.discordBound
              ? 'Your Cadenza ID stays active through Discord. You can bind a different Gmail afterward.'
              : 'Google is your only bound account — unbinding will sign you out into Guest mode (${acc.guestId}).',
          'Unbind Google',
          () async {
            await accCtrl.unbindGoogle();
            if (mounted) setState(() => _confirm = null);
          },
        ),
    };

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: const Color(0x28EF4444),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: const Color(0x66F87171)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800, color: Color(0xFFFECACA))),
          const SizedBox(height: 4),
          Text(body, style: const TextStyle(fontSize: 12.5, color: Color(0xFFE5E7EB), height: 1.35)),
          const SizedBox(height: 12),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              TextButton(
                onPressed: () => setState(() => _confirm = null),
                child: const Text('Cancel', style: TextStyle(color: Colors.white)),
              ),
              const SizedBox(width: 8),
              FilledButton(
                style: FilledButton.styleFrom(
                  backgroundColor: const Color(0xFFEF4444),
                  foregroundColor: Colors.white,
                ),
                onPressed: onConfirm,
                child: Text(btnLabel, style: const TextStyle(fontWeight: FontWeight.w800)),
              ),
            ],
          ),
        ],
      ),
    );
  }

  void _openGenreEditor(
    BuildContext context,
    List<String> current,
    AppPrefsController prefsCtrl,
    Color accent,
  ) {
    final selected = Set<String>.from(current);
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheetState) => Padding(
          padding: const EdgeInsets.all(14),
          child: GlassSurface(
            borderRadius: 24,
            isModal: true,
            forceBlur: true,
            padding: const EdgeInsets.all(18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text('Your music genres', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w800)),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final g in _kAllGenres)
                      FilterChip(
                        label: Text(g),
                        selected: selected.contains(g),
                        selectedColor: Colors.white,
                        backgroundColor: Colors.white.withValues(alpha: 0.08),
                        checkmarkColor: Colors.black,
                        side: BorderSide.none,
                        labelStyle: TextStyle(
                          color: selected.contains(g) ? Colors.black : Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 12.5,
                        ),
                        onSelected: (v) {
                          setSheetState(() {
                            if (v) {
                              selected.add(g);
                            } else {
                              selected.remove(g);
                            }
                          });
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton(
                    style: FilledButton.styleFrom(
                      backgroundColor: Colors.white,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 12),
                    ),
                    onPressed: () {
                      prefsCtrl.setTasteGenres(selected.toList());
                      Navigator.of(ctx).pop();
                    },
                    child: const Text('Save genres', style: TextStyle(fontWeight: FontWeight.w800)),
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
