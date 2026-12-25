String? romanizeIfNonLatin(String text) {
  final trimmed = text.trim();
  if (trimmed.isEmpty) return null;

  bool hasHangul = false;
  bool hasKana = false;
  for (final r in trimmed.runes) {
    if (r >= 0xAC00 && r <= 0xD7A3) hasHangul = true;
    if ((r >= 0x3040 && r <= 0x309F) || (r >= 0x30A0 && r <= 0x30FF)) hasKana = true;
  }
  if (!hasHangul && !hasKana) return null;

  final sb = StringBuffer();
  for (final r in trimmed.runes) {
    if (r >= 0xAC00 && r <= 0xD7A3) {
      final code = r - 0xAC00;
      final lead = code ~/ 588;
      final vowel = (code % 588) ~/ 28;
      final tail = code % 28;
      sb.write(_kHangulLead[lead]);
      sb.write(_kHangulVowel[vowel]);
      sb.write(_kHangulTail[tail]);
    } else if (r >= 0x3041 && r <= 0x3096) {
      sb.write(_kHiragana[r] ?? String.fromCharCode(r));
    } else if (r >= 0x30A1 && r <= 0x30F6) {
      // Shift katakana to hiragana range
      final h = r - 0x60;
      sb.write(_kHiragana[h] ?? String.fromCharCode(r));
    } else {
      sb.writeCharCode(r);
    }
  }
  final out = sb.toString().trim();
  return out == trimmed ? null : out;
}

const _kHangulLead = [
  'g', 'kk', 'n', 'd', 'tt', 'r', 'm', 'b', 'pp', 's', 'ss', '', 'j', 'jj', 'ch', 'k', 't', 'p', 'h',
];
const _kHangulVowel = [
  'a', 'ae', 'ya', 'yae', 'eo', 'e', 'yeo', 'ye', 'o', 'wa', 'wae', 'oe', 'yo', 'u', 'wo', 'we', 'wi', 'yu', 'eu', 'ui', 'i',
];
const _kHangulTail = [
  '', 'k', 'k', 'k', 'n', 'n', 'n', 't', 'l', 'k', 'm', 'l', 'l', 'l', 'p', 'l', 'm', 'p', 'p', 't', 't', 'ng', 't', 't', 'k', 't', 'p', 't',
];

const _kHiragana = <int, String>{
  0x3042: 'a', 0x3044: 'i', 0x3046: 'u', 0x3048: 'e', 0x304A: 'o',
  0x304B: 'ka', 0x304D: 'ki', 0x304F: 'ku', 0x3051: 'ke', 0x3053: 'ko',
  0x304C: 'ga', 0x304E: 'gi', 0x3050: 'gu', 0x3052: 'ge', 0x3054: 'go',
  0x3055: 'sa', 0x3057: 'shi', 0x3059: 'su', 0x305B: 'se', 0x305D: 'so',
  0x3056: 'za', 0x3058: 'ji', 0x305A: 'zu', 0x305C: 'ze', 0x305E: 'zo',
  0x305F: 'ta', 0x3061: 'chi', 0x3064: 'tsu', 0x3066: 'te', 0x3068: 'to',
  0x3060: 'da', 0x3062: 'ji', 0x3065: 'zu', 0x3067: 'de', 0x3069: 'do',
  0x306A: 'na', 0x306B: 'ni', 0x306C: 'nu', 0x306D: 'ne', 0x306E: 'no',
  0x306F: 'ha', 0x3072: 'hi', 0x3075: 'fu', 0x3078: 'he', 0x307B: 'ho',
  0x3070: 'ba', 0x3073: 'bi', 0x3076: 'bu', 0x3079: 'be', 0x307C: 'bo',
  0x3071: 'pa', 0x3074: 'pi', 0x3077: 'pu', 0x307A: 'pe', 0x307D: 'po',
  0x307E: 'ma', 0x307F: 'mi', 0x3080: 'mu', 0x3081: 'me', 0x3082: 'mo',
  0x3084: 'ya', 0x3086: 'yu', 0x3088: 'yo',
  0x3089: 'ra', 0x308A: 'ri', 0x308B: 'ru', 0x308C: 're', 0x308D: 'ro',
  0x308F: 'wa', 0x3092: 'wo', 0x3093: 'n',
};
