import 'dart:convert';
import 'package:http/http.dart' as http;

class AppUpdateInfo {
  final String latestTag;
  final String releaseUrl;
  final bool hasUpdate;

  const AppUpdateInfo({
    required this.latestTag,
    required this.releaseUrl,
    required this.hasUpdate,
  });
}

/// Checks GitHub Releases (`cxshcolu/Cadenza-App`) for a newer mobile release.
class UpdateService {
  static const currentVersion = '1.0.0';
  static const _releasesApi = 'https://api.github.com/repos/cxshcolu/Cadenza-App/releases/latest';
  static const fallbackReleasesUrl = 'https://github.com/cxshcolu/Cadenza-App/releases';

  Future<AppUpdateInfo?> checkLatest() async {
    try {
      final resp = await http
          .get(
            Uri.parse(_releasesApi),
            headers: const {'Accept': 'application/vnd.github+json', 'User-Agent': 'Cadenza-Mobile'},
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode != 200) return null;
      final j = jsonDecode(resp.body) as Map<String, dynamic>;
      final tag = (j['tag_name'] ?? '').toString().trim();
      final htmlUrl = (j['html_url'] ?? fallbackReleasesUrl).toString();
      if (tag.isEmpty) return null;
      final cleanTag = tag.replaceFirst(RegExp(r'^v'), '');
      final isNewer = cleanTag != currentVersion && _compareSemver(cleanTag, currentVersion) > 0;
      return AppUpdateInfo(latestTag: tag, releaseUrl: htmlUrl, hasUpdate: isNewer);
    } catch (_) {
      return null;
    }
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
