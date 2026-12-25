import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class EmbeddedLyricsReader {
  static Future<String?> readFromFile(String filePath) async {
    try {
      final file = File(filePath);
      if (!await file.exists()) return null;
      final len = await file.length();
      if (len < 16) return null;

      final lower = filePath.toLowerCase();
      // Read up to 2 MB of header/metadata to keep memory low
      final cap = len.clamp(0, 2 * 1024 * 1024);
      final raf = await file.open();
      try {
        final bytes = await raf.read(cap);
        if (bytes.length < 12) return null;

        if (bytes[0] == 0x49 && bytes[1] == 0x44 && bytes[2] == 0x33) {
          // "ID3" header (MP3 / ID3v2)
          final res = _parseId3v2(bytes);
          if (res != null && res.trim().isNotEmpty) return res.trim();
        }
        if (bytes[0] == 0x66 && bytes[1] == 0x4C && bytes[2] == 0x61 && bytes[3] == 0x43) {
          // "fLaC" header
          final res = _parseFlac(bytes);
          if (res != null && res.trim().isNotEmpty) return res.trim();
        }
        if (lower.endsWith('.m4a') ||
            lower.endsWith('.mp4') ||
            lower.endsWith('.aac') ||
            (bytes.length > 8 && bytes[4] == 0x66 && bytes[5] == 0x74 && bytes[6] == 0x79 && bytes[7] == 0x70)) {
          // MP4 / M4A ("ftyp") — also check tail if moov is at end of file
          var res = _parseMp4(bytes);
          if (res == null && len > cap) {
            final tailSize = (len - cap).clamp(0, 2 * 1024 * 1024);
            await raf.setPosition(len - tailSize);
            final tailBytes = await raf.read(tailSize);
            res = _parseMp4(tailBytes);
          }
          if (res != null && res.trim().isNotEmpty) return res.trim();
        }
      } finally {
        await raf.close();
      }
    } catch (_) {}
    return null;
  }

  static String? _parseId3v2(Uint8List b) {
    if (b.length < 10) return null;
    final ver = b[3];
    if (ver < 3 || ver > 4) return null;
    final tagSize = _synchsafe(b, 6);
    final limit = (10 + tagSize).clamp(10, b.length);
    var pos = 10;
    String? plainFallback;

    while (pos + 10 <= limit) {
      if (b[pos] == 0) break;
      final id = ascii.decode(b.sublist(pos, pos + 4), allowInvalid: true);
      final frameSize = ver == 4 ? _synchsafe(b, pos + 4) : _be32(b, pos + 4);
      if (frameSize <= 0 || pos + 10 + frameSize > limit) break;
      final dataStart = pos + 10;
      final dataEnd = dataStart + frameSize;

      if (id == 'SYLT') {
        final parsed = _decodeSylt(b.sublist(dataStart, dataEnd));
        if (parsed != null && parsed.isNotEmpty) return parsed;
      } else if (id == 'USLT') {
        final parsed = _decodeUslt(b.sublist(dataStart, dataEnd));
        if (parsed != null && parsed.isNotEmpty) {
          if (_looksSynced(parsed)) return parsed;
          plainFallback ??= parsed;
        }
      } else if (id == 'TXXX') {
        final parsed = _decodeTxxxLyrics(b.sublist(dataStart, dataEnd));
        if (parsed != null && parsed.isNotEmpty) {
          if (_looksSynced(parsed)) return parsed;
          plainFallback ??= parsed;
        }
      }
      pos = dataEnd;
    }
    return plainFallback;
  }

  static String? _decodeUslt(Uint8List d) {
    if (d.length < 5) return null;
    final enc = d[0];
    var i = 4; // skip encoding (1) + language (3)
    // Skip null-terminated content descriptor
    if (enc == 1 || enc == 2) {
      while (i + 1 < d.length && !(d[i] == 0 && d[i + 1] == 0)) {
        i += 2;
      }
      i += 2;
    } else {
      while (i < d.length && d[i] != 0) {
        i++;
      }
      i += 1;
    }
    if (i >= d.length) return null;
    return _decodeId3String(enc, d.sublist(i));
  }

  static String? _decodeSylt(Uint8List d) {
    if (d.length < 7) return null;
    final enc = d[0];
    final timeFormat = d[4]; // 2 = milliseconds
    if (timeFormat != 2) return null;
    var i = 6; // skip enc(1) + lang(3) + timeFormat(1) + contentType(1)
    if (enc == 1 || enc == 2) {
      while (i + 1 < d.length && !(d[i] == 0 && d[i + 1] == 0)) {
        i += 2;
      }
      i += 2;
    } else {
      while (i < d.length && d[i] != 0) {
        i++;
      }
      i += 1;
    }
    final buf = StringBuffer();
    while (i < d.length) {
      final start = i;
      if (enc == 1 || enc == 2) {
        while (i + 1 < d.length && !(d[i] == 0 && d[i + 1] == 0)) {
          i += 2;
        }
        final textEnd = i;
        i += 2;
        if (i + 4 > d.length) break;
        final ms = _be32(d, i);
        i += 4;
        final txt = _decodeId3String(enc, d.sublist(start, textEnd)).trim();
        if (txt.isNotEmpty) buf.writeln('${_fmtLrcTs(ms)}$txt');
      } else {
        while (i < d.length && d[i] != 0) {
          i++;
        }
        final textEnd = i;
        i += 1;
        if (i + 4 > d.length) break;
        final ms = _be32(d, i);
        i += 4;
        final txt = _decodeId3String(enc, d.sublist(start, textEnd)).trim();
        if (txt.isNotEmpty) buf.writeln('${_fmtLrcTs(ms)}$txt');
      }
    }
    final out = buf.toString().trim();
    return out.isEmpty ? null : out;
  }

  static String? _decodeTxxxLyrics(Uint8List d) {
    if (d.length < 3) return null;
    final enc = d[0];
    var i = 1;
    final descStart = i;
    int descEnd;
    if (enc == 1 || enc == 2) {
      while (i + 1 < d.length && !(d[i] == 0 && d[i + 1] == 0)) {
        i += 2;
      }
      descEnd = i;
      i += 2;
    } else {
      while (i < d.length && d[i] != 0) {
        i++;
      }
      descEnd = i;
      i += 1;
    }
    if (i >= d.length) return null;
    final desc = _decodeId3String(enc, d.sublist(descStart, descEnd)).trim().toUpperCase();
    if (desc == 'LYRICS' || desc == 'UNSYNCEDLYRICS' || desc == 'UNSYNCED LYRICS' || desc == 'SYNCEDLYRICS') {
      return _decodeId3String(enc, d.sublist(i));
    }
    return null;
  }

  static String? _parseFlac(Uint8List b) {
    var pos = 4;
    String? plainFallback;
    while (pos + 4 <= b.length) {
      final header = b[pos];
      final isLast = (header & 0x80) != 0;
      final type = header & 0x7F;
      final size = (b[pos + 1] << 16) | (b[pos + 2] << 8) | b[pos + 3];
      pos += 4;
      if (pos + size > b.length) break;
      if (type == 4) {
        // VORBIS_COMMENT (little-endian lengths)
        var p = pos;
        if (p + 4 > pos + size) break;
        final vendorLen = _le32(b, p);
        p += 4 + vendorLen;
        if (p + 4 > pos + size) break;
        final count = _le32(b, p);
        p += 4;
        for (var i = 0; i < count && p + 4 <= pos + size; i++) {
          final cLen = _le32(b, p);
          p += 4;
          if (cLen < 0 || p + cLen > pos + size) break;
          final comment = utf8.decode(b.sublist(p, p + cLen), allowMalformed: true);
          p += cLen;
          final eq = comment.indexOf('=');
          if (eq <= 0) continue;
          final key = comment.substring(0, eq).trim().toUpperCase();
          if (key == 'LYRICS' || key == 'SYNCEDLYRICS' || key == 'UNSYNCEDLYRICS' || key == 'UNSYNCED LYRICS') {
            final val = comment.substring(eq + 1).trim();
            if (_looksSynced(val)) return val;
            plainFallback ??= val;
          }
        }
      }
      pos += size;
      if (isLast) break;
    }
    return plainFallback;
  }

  static String? _parseMp4(Uint8List b) {
    // Search for "©lyr" (0xA9 0x6C 0x79 0x72) atom followed by "data" child atom
    for (var i = 0; i + 16 < b.length; i++) {
      if (b[i] == 0xA9 && b[i + 1] == 0x6C && b[i + 2] == 0x79 && b[i + 3] == 0x72) {
        final searchEnd = (i + 64).clamp(0, b.length - 12);
        for (var j = i + 4; j < searchEnd; j++) {
          if (b[j] == 0x64 && b[j + 1] == 0x61 && b[j + 2] == 0x74 && b[j + 3] == 0x61) {
            // "data" atom size is 4 bytes before "data"
            if (j < 4) continue;
            final atomSize = _be32(b, j - 4);
            final payloadStart = j + 12; // 4('data') + 4(type) + 4(locale)
            final payloadEnd = (j - 4 + atomSize).clamp(payloadStart, b.length);
            if (payloadEnd > payloadStart) {
              return utf8.decode(b.sublist(payloadStart, payloadEnd), allowMalformed: true);
            }
          }
        }
      }
    }
    return null;
  }

  static String _decodeId3String(int enc, Uint8List bytes) {
    if (enc == 3) return utf8.decode(bytes, allowMalformed: true);
    if (enc == 1 || enc == 2) {
      // UTF-16 (with optional BOM)
      var offset = 0;
      var littleEndian = false;
      if (bytes.length >= 2) {
        if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
          littleEndian = true;
          offset = 2;
        } else if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
          littleEndian = false;
          offset = 2;
        }
      }
      final units = <int>[];
      for (var i = offset; i + 1 < bytes.length; i += 2) {
        final u = littleEndian
            ? (bytes[i] | (bytes[i + 1] << 8))
            : ((bytes[i] << 8) | bytes[i + 1]);
        if (u != 0) units.add(u);
      }
      return String.fromCharCodes(units);
    }
    return latin1.decode(bytes, allowInvalid: true);
  }

  static bool _looksSynced(String text) =>
      RegExp(r'\[\d{1,2}:\d{2}([.:]\d{1,3})?\]').hasMatch(text);

  static String _fmtLrcTs(int ms) {
    final m = (ms ~/ 60000).toString().padLeft(2, '0');
    final s = ((ms % 60000) ~/ 1000).toString().padLeft(2, '0');
    final cs = ((ms % 1000) ~/ 10).toString().padLeft(2, '0');
    return '[$m:$s.$cs]';
  }

  static int _synchsafe(Uint8List b, int off) =>
      ((b[off] & 0x7F) << 21) |
      ((b[off + 1] & 0x7F) << 14) |
      ((b[off + 2] & 0x7F) << 7) |
      (b[off + 3] & 0x7F);

  static int _be32(Uint8List b, int off) =>
      (b[off] << 24) | (b[off + 1] << 16) | (b[off + 2] << 8) | b[off + 3];

  static int _le32(Uint8List b, int off) =>
      b[off] | (b[off + 1] << 8) | (b[off + 2] << 16) | (b[off + 3] << 24);
}
