import 'package:cached_network_image/cached_network_image.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';
import '../providers/player_provider.dart';
import '../providers/toast_provider.dart';
import '../services/discord_rpc_service.dart';
import '../services/scrobble_service.dart';
import '../theme/cadenza_theme.dart';
import 'cadenza_icon.dart';
import 'cadenza_mark.dart';
import 'cadenza_motion.dart';
import 'glass_surface.dart';

Widget _integrationsBackPill(VoidCallback onBack) {
  return Align(
    alignment: Alignment.centerLeft,
    child: SpringTap(
      pressedScale: 0.92,
      onTap: onBack,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.arrow_back_rounded, size: 15, color: Colors.white),
            SizedBox(width: 6),
            Text('Integrations', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
          ],
        ),
      ),
    ),
  );
}

Widget _glassInputField({
  required TextEditingController controller,
  required String hint,
  IconData? prefixIcon,
  bool obscureText = false,
  ValueChanged<String>? onChanged,
  ValueChanged<String>? onSubmitted,
}) {
  return Container(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 2),
    decoration: BoxDecoration(
      color: Colors.white.withValues(alpha: 0.06),
      borderRadius: BorderRadius.circular(24),
      border: Border.all(color: Colors.white.withValues(alpha: 0.18)),
    ),
    child: Row(
      children: [
        if (prefixIcon != null) ...[
          Icon(prefixIcon, size: 17, color: CadenzaColors.textSecondary),
          const SizedBox(width: 9),
        ],
        Expanded(
          child: TextField(
            controller: controller,
            obscureText: obscureText,
            style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w500),
            decoration: InputDecoration(
              hintText: hint,
              hintStyle: const TextStyle(color: CadenzaColors.textTertiary, fontSize: 13.5),
              border: InputBorder.none,
              isDense: true,
              contentPadding: const EdgeInsets.symmetric(vertical: 11),
            ),
            onChanged: onChanged,
            onSubmitted: onSubmitted,
          ),
        ),
      ],
    ),
  );
}

// ============================================================================
// 1. DISCORD RICH PRESENCE (1:1 Desktop Parity)
// ============================================================================

class DiscordIntegrationPage extends ConsumerStatefulWidget {
  final VoidCallback onBack;
  const DiscordIntegrationPage({super.key, required this.onBack});

  @override
  ConsumerState<DiscordIntegrationPage> createState() => _DiscordIntegrationPageState();
}

class _DiscordIntegrationPageState extends ConsumerState<DiscordIntegrationPage> {
  late final TextEditingController _topCtrl;
  late final TextEditingController _secondCtrl;
  late final TextEditingController _hoverCtrl;
  late final TextEditingController _appIdCtrl;
  int _activeLineField = 0; // 0 = top, 1 = second, 2 = hover

  @override
  void initState() {
    super.initState();
    final dc = ref.read(discordRpcProvider);
    _topCtrl = TextEditingController(text: dc.topLineTemplate);
    _secondCtrl = TextEditingController(text: dc.secondLineTemplate);
    _hoverCtrl = TextEditingController(text: dc.coverHoverTemplate);
    _appIdCtrl = TextEditingController(text: dc.customAppId);
  }

  @override
  void dispose() {
    _topCtrl.dispose();
    _secondCtrl.dispose();
    _hoverCtrl.dispose();
    _appIdCtrl.dispose();
    super.dispose();
  }

  void _insertToken(String token) {
    final ctrl = switch (_activeLineField) {
      1 => _secondCtrl,
      2 => _hoverCtrl,
      _ => _topCtrl,
    };
    final next = ctrl.text.isEmpty ? token : '${ctrl.text} $token';
    ctrl.text = next;
    ctrl.selection = TextSelection.collapsed(offset: next.length);
    final dcCtrl = ref.read(discordRpcProvider.notifier);
    if (_activeLineField == 1) {
      dcCtrl.setSecondLineTemplate(next);
    } else if (_activeLineField == 2) {
      dcCtrl.setCoverHoverTemplate(next);
    } else {
      dcCtrl.setTopLineTemplate(next);
    }
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final dc = ref.watch(discordRpcProvider);
    final dcCtrl = ref.read(discordRpcProvider.notifier);
    final player = ref.watch(playerProvider);
    final accent = ref.watch(themeSettingsProvider.select((t) => t.accent));
    final song = player.current;
    final top = MediaQuery.of(context).padding.top;

    final previewTop = dc.formatTemplate(dc.topLineTemplate, song);
    final rawSecond = dc.formatTemplate(dc.secondLineTemplate, song);
    final previewSecond = (song != null && !player.playing) ? 'Paused · $rawSecond' : rawSecond;
    final previewThird = dc.formatTemplate(dc.coverHoverTemplate, song);
    final activityHeader = dc.activityType == 0 ? 'PLAYING CADENZA' : 'LISTENING TO CADENZA';

    return ListView(
      padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 12, CadenzaMetrics.gutter, 150),
      children: [
        _integrationsBackPill(widget.onBack),
        const SizedBox(height: 14),
        const Text('Discord Rich Presence', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
        const SizedBox(height: 4),
        const Text(
          'Shows what you’re listening to on your Discord profile using minimal permissions (profile & activity only).',
          style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary, height: 1.38),
        ),
        const SizedBox(height: 16),

        // Live Discord Presence Preview Card (#111214)
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF111214),
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                activityHeader,
                style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, letterSpacing: 0.8, color: Color(0xFFB5BAC1)),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: SizedBox(
                      width: 64,
                      height: 64,
                      child: (song != null && song.thumbnail.isNotEmpty)
                          ? CachedNetworkImage(imageUrl: song.thumbnail, fit: BoxFit.cover)
                          : Container(
                              color: CadenzaColors.surfaceElevated,
                              alignment: Alignment.center,
                              child: CadenzaMark(size: 28, arcColor: accent),
                            ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          previewTop,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(fontWeight: FontWeight.w800, color: Color(0xFFF2F3F5), fontSize: 14.5),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          previewSecond,
                          maxLines: 1,
                          overflow: TextOverflow.fade,
                          style: const TextStyle(color: Color(0xFFB5BAC1), fontSize: 12.5),
                        ),
                        if (previewThird.isNotEmpty) ...[
                          const SizedBox(height: 2),
                          Text(
                            previewThird,
                            maxLines: 1,
                            overflow: TextOverflow.fade,
                            style: const TextStyle(color: Color(0xFF949BA4), fontSize: 12),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
              if (dc.showButtons) ...[
                const SizedBox(height: 12),
                _discordPreviewBtn('Play on YouTube Music'),
                const SizedBox(height: 7),
                _discordPreviewBtn('Get Cadenza'),
              ],
            ],
          ),
        ),
        const SizedBox(height: 6),
        const Padding(
          padding: EdgeInsets.only(left: 2),
          child: Text('Live preview', style: TextStyle(fontSize: 12, color: CadenzaColors.textSecondary)),
        ),
        const SizedBox(height: 14),

        // Discord Account Connection Bar
        GlassSurface(
          borderRadius: 18,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.09),
                  borderRadius: BorderRadius.circular(10),
                ),
                alignment: Alignment.center,
                child: const CadenzaIcon(CadenzaIcons.discord, size: 19, color: Colors.white),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      dc.isConnected
                          ? 'Connected${dc.username != null ? ' · @${dc.username}' : ''}'
                          : (dc.hasTokens ? 'Authorized · Connecting…' : 'Discord App Authorization'),
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: dc.isConnected ? CadenzaColors.emerald : Colors.white,
                      ),
                    ),
                    if (dc.lastError != null && dc.lastError!.isNotEmpty)
                      Text(dc.lastError!, style: const TextStyle(fontSize: 11.5, color: CadenzaColors.coral)),
                  ],
                ),
              ),
              SpringTap(
                pressedScale: 0.94,
                onTap: dc.authorizing ? null : (dc.hasTokens ? dcCtrl.disconnect : dcCtrl.authorize),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: dc.hasTokens ? const Color(0x2EEF4444) : Colors.white,
                    borderRadius: BorderRadius.circular(11),
                    border: dc.hasTokens ? Border.all(color: const Color(0x55F87171)) : null,
                  ),
                  child: Text(
                    dc.authorizing ? 'Opening…' : (dc.hasTokens ? 'Disconnect' : 'Authorize'),
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                      color: dc.hasTokens ? const Color(0xFFFCA5A5) : Colors.black,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),

        // Toggles Glass Card (Show on my profile | Hide while paused | Buttons)
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          child: Column(
            children: [
              _toggleRow(Icons.share_rounded, 'Show on my profile', dc.enabled, accent, dcCtrl.setEnabled),
              const Divider(height: 1, color: Color(0x16FFFFFF)),
              _toggleRow(Icons.pause_rounded, 'Hide while paused', dc.hideWhenPaused, accent, dcCtrl.setHideWhenPaused),
              const Divider(height: 1, color: Color(0x16FFFFFF)),
              _toggleRow(Icons.link_rounded, 'Buttons', dc.showButtons, accent, dcCtrl.setShowButtons),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Activity segmented pill (Listening | Playing)
        const Text('Activity', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
        const SizedBox(height: 8),
        Row(
          children: [
            _activityChip('Listening', dc.activityType == 2, () => dcCtrl.setActivityType(2)),
            const SizedBox(width: 8),
            _activityChip('Playing', dc.activityType == 0, () => dcCtrl.setActivityType(0)),
          ],
        ),
        const SizedBox(height: 18),

        // Lines card ({name}, {artist}, {album} + token chips)
        const Text('Lines', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
        const SizedBox(height: 8),
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Top line', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary)),
              const SizedBox(height: 6),
              Focus(
                onFocusChange: (f) { if (f) _activeLineField = 0; },
                child: _glassInputField(
                  controller: _topCtrl,
                  hint: '{name}',
                  onChanged: dcCtrl.setTopLineTemplate,
                ),
              ),
              const SizedBox(height: 12),
              const Text('Second line', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary)),
              const SizedBox(height: 6),
              Focus(
                onFocusChange: (f) { if (f) _activeLineField = 1; },
                child: _glassInputField(
                  controller: _secondCtrl,
                  hint: '{artist}',
                  onChanged: dcCtrl.setSecondLineTemplate,
                ),
              ),
              const SizedBox(height: 12),
              const Text('Cover hover text', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: CadenzaColors.textSecondary)),
              const SizedBox(height: 6),
              Focus(
                onFocusChange: (f) { if (f) _activeLineField = 2; },
                child: _glassInputField(
                  controller: _hoverCtrl,
                  hint: '{album}',
                  onChanged: dcCtrl.setCoverHoverTemplate,
                ),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 7,
                runSpacing: 7,
                children: [
                  for (final tok in const ['{name}', '{artist}', '{album}', '{app}'])
                    SpringTap(
                      pressedScale: 0.90,
                      onTap: () => _insertToken(tok),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 6),
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.08),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
                        ),
                        child: Text(tok, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 18),

        // Discord app ID card
        const Text('Discord app', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
        const SizedBox(height: 8),
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(14),
          child: _glassInputField(
            controller: _appIdCtrl,
            hint: 'Built in',
            onChanged: dcCtrl.setCustomAppId,
          ),
        ),
      ],
    );
  }

  Widget _discordPreviewBtn(String label) => Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(vertical: 9),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: const Color(0xFF4E5058),
          borderRadius: BorderRadius.circular(8),
        ),
        child: Text(label, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: Colors.white)),
      );

  Widget _toggleRow(IconData icon, String label, bool value, Color accent, ValueChanged<bool> onChanged) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: Colors.white.withValues(alpha: 0.09),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 17, color: Colors.white),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(label, style: const TextStyle(fontSize: 14.5, fontWeight: FontWeight.w700))),
          Switch(
            value: value,
            activeThumbColor: Colors.white,
            activeTrackColor: Colors.white.withValues(alpha: 0.45),
            onChanged: onChanged,
          ),
        ],
      ),
    );
  }

  Widget _activityChip(String label, bool active, VoidCallback onTap) {
    return SpringTap(
      pressedScale: 0.94,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 180),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 9),
        decoration: BoxDecoration(
          color: active ? Colors.white : Colors.white.withValues(alpha: 0.10),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: Colors.white.withValues(alpha: active ? 0.0 : 0.14)),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w800,
            color: active ? Colors.black : Colors.white,
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// 2. SPOTIFY (1:1 Desktop Parity)
// ============================================================================

class SpotifyIntegrationPage extends ConsumerStatefulWidget {
  final VoidCallback onBack;
  const SpotifyIntegrationPage({super.key, required this.onBack});

  @override
  ConsumerState<SpotifyIntegrationPage> createState() => _SpotifyIntegrationPageState();
}

class _SpotifyIntegrationPageState extends ConsumerState<SpotifyIntegrationPage> {
  final _urlCtrl = TextEditingController();

  @override
  void dispose() {
    _urlCtrl.dispose();
    super.dispose();
  }

  Future<void> _importUrl() async {
    final url = _urlCtrl.text.trim();
    if (url.isEmpty) return;
    ref.read(toastProvider.notifier).show('Importing from Spotify...');
    final msg = await ref.read(integrationsProvider.notifier).importSpotifyPlaylist(url);
    ref.read(toastProvider.notifier).show(msg);
    if (mounted) _urlCtrl.clear();
  }

  Future<void> _importFile() async {
    final res = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: ['csv', 'json'],
    );
    final path = res?.files.single.path;
    if (path == null || path.isEmpty) return;
    ref.read(toastProvider.notifier).show('Importing Spotify file...');
    final msg = await ref.read(integrationsProvider.notifier).importExportifyCsv(path);
    ref.read(toastProvider.notifier).show(msg);
  }

  @override
  Widget build(BuildContext context) {
    final integ = ref.watch(integrationsProvider);
    final top = MediaQuery.of(context).padding.top;

    return ListView(
      padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 12, CadenzaMetrics.gutter, 150),
      children: [
        _integrationsBackPill(widget.onBack),
        const SizedBox(height: 14),
        const Text('Spotify', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
        const SizedBox(height: 18),

        const Text('Import by Link', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
        const SizedBox(height: 8),
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                'Paste any public Spotify playlist, album, or track link to import it directly into Cadenza — no Spotify login required.',
                style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary, height: 1.38),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: _glassInputField(
                      controller: _urlCtrl,
                      hint: 'https://open.spotify.com/playlist/...',
                      prefixIcon: Icons.link_rounded,
                      onSubmitted: (_) => _importUrl(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  SpringTap(
                    pressedScale: 0.94,
                    onTap: integ.importingSpotify ? null : _importUrl,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.14),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                      ),
                      child: integ.importingSpotify
                          ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('Import', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.white)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 20),

        const Text('Private Playlists & Liked Songs', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
        const SizedBox(height: 8),
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(
                    width: 40,
                    height: 40,
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.09),
                      borderRadius: BorderRadius.circular(11),
                    ),
                    alignment: Alignment.center,
                    child: const CadenzaIcon(CadenzaIcons.spotify, size: 20, color: Colors.white),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('Exportify & Spotify Files', style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                        SizedBox(height: 3),
                        Text(
                          'Connect Spotify on Exportify to export private playlists or Liked Songs (.csv), or import Spotify’s YourLibrary.json — no Spotify Premium required.',
                          style: TextStyle(fontSize: 12.5, color: CadenzaColors.textSecondary, height: 1.38),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  SpringTap(
                    pressedScale: 0.94,
                    onTap: () => launchUrl(Uri.parse('https://exportify.net'), mode: LaunchMode.externalApplication),
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                      decoration: BoxDecoration(
                        color: Colors.white.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: Colors.white.withValues(alpha: 0.16)),
                      ),
                      child: const Text('Open Exportify', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
                    ),
                  ),
                  const SizedBox(width: 10),
                  SpringTap(
                    pressedScale: 0.94,
                    onTap: integ.importingSpotify ? null : _importFile,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: const Text('Import .csv / .json', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: Colors.black)),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ============================================================================
// 3. LAST.FM (1:1 Desktop Parity)
// ============================================================================

class LastFmIntegrationPage extends ConsumerStatefulWidget {
  final VoidCallback onBack;
  const LastFmIntegrationPage({super.key, required this.onBack});

  @override
  ConsumerState<LastFmIntegrationPage> createState() => _LastFmIntegrationPageState();
}

class _LastFmIntegrationPageState extends ConsumerState<LastFmIntegrationPage> {
  late final TextEditingController _apiKeyCtrl;
  late final TextEditingController _secretCtrl;

  @override
  void initState() {
    super.initState();
    final integ = ref.read(integrationsProvider);
    _apiKeyCtrl = TextEditingController(text: integ.lastFmApiKey);
    _secretCtrl = TextEditingController(text: integ.lastFmSharedSecret);
  }

  @override
  void dispose() {
    _apiKeyCtrl.dispose();
    _secretCtrl.dispose();
    super.dispose();
  }

  void _openConnectSheet(BuildContext context, IntegrationsState integ) {
    final userCtrl = TextEditingController(text: integ.lastFmUsername);
    final keyCtrl = TextEditingController(text: integ.lastFmSessionKey);
    showModalBottomSheet<void>(
      context: context,
      useRootNavigator: true,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
        padding: EdgeInsets.fromLTRB(14, 0, 14, MediaQuery.of(ctx).viewInsets.bottom + 14),
        child: GlassSurface(
          borderRadius: 24,
          isModal: true,
          forceBlur: true,
          padding: const EdgeInsets.all(18),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('Connect Last.fm', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
              const SizedBox(height: 12),
              _glassInputField(controller: userCtrl, hint: 'Last.fm username'),
              const SizedBox(height: 10),
              _glassInputField(controller: keyCtrl, hint: 'Session key (optional)', obscureText: true),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: FilledButton(
                      style: FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: Colors.black, padding: const EdgeInsets.symmetric(vertical: 12)),
                      onPressed: () {
                        ref.read(integrationsProvider.notifier).saveLastFm(userCtrl.text, keyCtrl.text, true);
                        ref.read(toastProvider.notifier).show('Last.fm connected!');
                        Navigator.of(ctx).pop();
                      },
                      child: const Text('Connect', style: TextStyle(fontWeight: FontWeight.w800)),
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

  @override
  Widget build(BuildContext context) {
    final integ = ref.watch(integrationsProvider);
    final integCtrl = ref.read(integrationsProvider.notifier);
    final top = MediaQuery.of(context).padding.top;

    return ListView(
      padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 12, CadenzaMetrics.gutter, 150),
      children: [
        _integrationsBackPill(widget.onBack),
        const SizedBox(height: 14),
        const Text('Last.fm', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
        const SizedBox(height: 18),

        // Connect Last.fm card
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              SpringTap(
                pressedScale: 0.94,
                onTap: () {
                  if (integ.lastFmEnabled) {
                    integCtrl.saveLastFm('', '', false);
                    ref.read(toastProvider.notifier).show('Disconnected Last.fm');
                  } else {
                    _openConnectSheet(context, integ);
                  }
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 11),
                  decoration: BoxDecoration(
                    color: integ.lastFmEnabled ? const Color(0x2EEF4444) : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: integ.lastFmEnabled ? Border.all(color: const Color(0x55F87171)) : null,
                  ),
                  child: Text(
                    integ.lastFmEnabled ? 'Disconnect Last.fm' : 'Connect Last.fm',
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w800,
                      color: integ.lastFmEnabled ? const Color(0xFFFCA5A5) : Colors.black,
                    ),
                  ),
                ),
              ),
              if (integ.lastFmEnabled) ...[
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    'Connected as ${integ.lastFmUsername}',
                    maxLines: 1,
                    overflow: TextOverflow.fade,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: CadenzaColors.emerald),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 20),

        const Text('Your own API key', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700, color: CadenzaColors.textSecondary)),
        const SizedBox(height: 8),
        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(14),
          child: Column(
            children: [
              _glassInputField(
                controller: _apiKeyCtrl,
                hint: 'API key',
                onChanged: (v) => integCtrl.saveLastFmApiKeys(v, _secretCtrl.text),
              ),
              const SizedBox(height: 10),
              _glassInputField(
                controller: _secretCtrl,
                hint: 'Shared secret',
                obscureText: true,
                onChanged: (v) => integCtrl.saveLastFmApiKeys(_apiKeyCtrl.text, v),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

// ============================================================================
// 4. LISTENBRAINZ (1:1 Desktop Parity)
// ============================================================================

class ListenBrainzIntegrationPage extends ConsumerStatefulWidget {
  final VoidCallback onBack;
  const ListenBrainzIntegrationPage({super.key, required this.onBack});

  @override
  ConsumerState<ListenBrainzIntegrationPage> createState() => _ListenBrainzIntegrationPageState();
}

class _ListenBrainzIntegrationPageState extends ConsumerState<ListenBrainzIntegrationPage> {
  late final TextEditingController _tokenCtrl;

  @override
  void initState() {
    super.initState();
    _tokenCtrl = TextEditingController(text: ref.read(integrationsProvider).listenBrainzToken);
  }

  @override
  void dispose() {
    _tokenCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final integ = ref.watch(integrationsProvider);
    final integCtrl = ref.read(integrationsProvider.notifier);
    final top = MediaQuery.of(context).padding.top;

    return ListView(
      padding: EdgeInsets.fromLTRB(CadenzaMetrics.gutter, top + 12, CadenzaMetrics.gutter, 150),
      children: [
        _integrationsBackPill(widget.onBack),
        const SizedBox(height: 14),
        const Text('ListenBrainz', style: TextStyle(fontSize: 26, fontWeight: FontWeight.w900, letterSpacing: -0.5)),
        const SizedBox(height: 18),

        GlassSurface(
          borderRadius: 20,
          padding: const EdgeInsets.all(14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _glassInputField(
                controller: _tokenCtrl,
                hint: 'User token',
                obscureText: true,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  SpringTap(
                    pressedScale: 0.94,
                    onTap: () {
                      if (integ.listenBrainzEnabled && _tokenCtrl.text.trim() == integ.listenBrainzToken) {
                        integCtrl.saveListenBrainz('', false);
                        _tokenCtrl.clear();
                        ref.read(toastProvider.notifier).show('Disconnected ListenBrainz');
                      } else if (_tokenCtrl.text.trim().isNotEmpty) {
                        integCtrl.saveListenBrainz(_tokenCtrl.text, true);
                        ref.read(toastProvider.notifier).show('ListenBrainz connected!');
                      }
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 11),
                      decoration: BoxDecoration(
                        color: integ.listenBrainzEnabled ? const Color(0x2EEF4444) : Colors.white,
                        borderRadius: BorderRadius.circular(12),
                        border: integ.listenBrainzEnabled ? Border.all(color: const Color(0x55F87171)) : null,
                      ),
                      child: Text(
                        integ.listenBrainzEnabled ? 'Disconnect' : 'Connect',
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                          color: integ.listenBrainzEnabled ? const Color(0xFFFCA5A5) : Colors.black,
                        ),
                      ),
                    ),
                  ),
                  if (integ.listenBrainzEnabled) ...[
                    const SizedBox(width: 12),
                    const Text(
                      'Scrobbling active',
                      style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600, color: CadenzaColors.emerald),
                    ),
                  ],
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
