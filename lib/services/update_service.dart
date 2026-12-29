import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

class AppUpdateInfo {
  final String latestTag;
  final String releaseUrl;
  final String? apkUrl;
  final String notes;
  final bool hasUpdate;
  final String currentNotes;
  final String? previousTag;
  final String? previousReleaseUrl;
  final String? previousApkUrl;
  final String previousNotes;

  const AppUpdateInfo({
    required this.latestTag,
    required this.releaseUrl,
    this.apkUrl,
    this.notes = '',
    required this.hasUpdate,
    this.currentNotes = '',
    this.previousTag,
    this.previousReleaseUrl,
    this.previousApkUrl,
    this.previousNotes = '',
  });
}

/// Checks GitHub Releases (`cxshcolu/Cadenza-App`) for updates, current patch notes, and previous version downgrade.
class UpdateService {
  static const currentVersion = '1.2.0';
  static const _releasesApi = 'https://api.github.com/repos/cxshcolu/Cadenza-App/releases?per_page=15';
  static const fallbackReleasesUrl = 'https://github.com/cxshcolu/Cadenza-App/releases';
  static const _snoozeKey = 'upd_snooze_until_ms';

  static Future<bool> isSnoozed() async {
    final p = await SharedPreferences.getInstance();
    final until = p.getInt(_snoozeKey) ?? 0;
    return DateTime.now().millisecondsSinceEpoch < until;
  }

  static Future<void> snooze24Hours() async {
    final p = await SharedPreferences.getInstance();
    final until = DateTime.now().add(const Duration(hours: 24)).millisecondsSinceEpoch;
    await p.setInt(_snoozeKey, until);
  }

  String? _pickApkUrl(dynamic assets) {
    if (assets is! List) return null;
    String? apkUrl;
    for (final a in assets.whereType<Map>()) {
      final name = (a['name'] ?? '').toString().toLowerCase();
      final dl = (a['browser_download_url'] ?? '').toString();
      if (name.endsWith('.apk') && dl.startsWith('http')) {
        apkUrl = dl;
        if (name.contains('arm64') || name.contains('universal')) break;
      }
    }
    return apkUrl;
  }

  Future<AppUpdateInfo?> checkLatest() async {
    try {
      final resp = await http
          .get(
            Uri.parse(_releasesApi),
            headers: const {'Accept': 'application/vnd.github+json', 'User-Agent': 'Cadenza-Mobile'},
          )
          .timeout(const Duration(seconds: 10));
      if (resp.statusCode != 200) return null;
      final decoded = jsonDecode(resp.body);
      if (decoded is! List || decoded.isEmpty) return null;

      Map<String, dynamic>? latestMap;
      String latestClean = '';
      Map<String, dynamic>? currentMap;
      Map<String, dynamic>? prevMap;
      String prevClean = '';

      for (final raw in decoded.whereType<Map<String, dynamic>>()) {
        if (raw['draft'] == true) continue;
        final tag = (raw['tag_name'] ?? '').toString().trim();
        if (tag.isEmpty) continue;
        final clean = tag.replaceFirst(RegExp(r'^[vV]'), '');
        if (latestMap == null || _compareSemver(clean, latestClean) > 0) {
          latestMap = raw;
          latestClean = clean;
        }
        final cmp = _compareSemver(clean, currentVersion);
        if (cmp == 0 && currentMap == null) {
          currentMap = raw;
        } else if (cmp < 0) {
          if (prevMap == null || _compareSemver(clean, prevClean) > 0) {
            prevMap = raw;
            prevClean = clean;
          }
        }
      }

      if (latestMap == null) return null;
      final latestTag = (latestMap['tag_name'] ?? '').toString().trim();
      final htmlUrl = (latestMap['html_url'] ?? fallbackReleasesUrl).toString();
      final isNewer = _compareSemver(latestClean, currentVersion) > 0;

      return AppUpdateInfo(
        latestTag: latestTag,
        releaseUrl: htmlUrl,
        apkUrl: _pickApkUrl(latestMap['assets']),
        notes: _cleanReleaseNotes((latestMap['body'] ?? '').toString().trim()),
        hasUpdate: isNewer,
        currentNotes: currentMap != null
            ? _cleanReleaseNotes((currentMap['body'] ?? '').toString().trim())
            : '',
        previousTag: prevMap != null ? (prevMap['tag_name'] ?? '').toString().trim() : null,
        previousReleaseUrl: prevMap != null ? (prevMap['html_url'] ?? fallbackReleasesUrl).toString() : null,
        previousApkUrl: prevMap != null ? _pickApkUrl(prevMap['assets']) : null,
        previousNotes: prevMap != null
            ? _cleanReleaseNotes((prevMap['body'] ?? '').toString().trim())
            : '',
      );
    } catch (_) {
      return null;
    }
  }

  String _cleanReleaseNotes(String raw) {
    if (raw.isEmpty) return '';
    final lines = raw
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty && !l.startsWith('>'))
        .map((l) {
          var s = l
              .replaceAll(RegExp(r'^#{1,4}\s*'), '')
              .replaceAll('**', '')
              .replaceAll('`', '');
          if (s.startsWith('- ') || s.startsWith('* ')) {
            s = '• ${s.substring(2)}';
          }
          return s;
        })
        .toList();
    return lines.join('\n');
  }

  int _compareSemver(String a, String b) {
    final pa = a.split('.').map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
    final pb = b.split('.').map((e) => int.tryParse(e.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0).toList();
    for (var i = 0; i < 3; i++) {
      final va = i < pa.length ? pa[i] : 0;
      final vb = i < pb.length ? pb[i] : 0;
      if (va != vb) return va.compareTo(vb);
    }
    return 0;
  }
}
