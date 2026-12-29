/// Inline terminal graphics encoders and session image store.
///
/// Supports Kitty Unicode Placeholders (`U+10EEEE` + virtual placements `U=1`),
/// iTerm2 inline images (`OSC 1337`), and Sixel (`DCS q`) aligned with Helge
/// Terminal's decoders.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

// ── Image dimension sniffer ────────────────────────────────────────────────

/// Inspects raw image header [bytes] and returns pixel dimensions plus
/// canonical format (`'png'`, `'jpeg'`, `'gif'`, `'webp'`), or `null` if
/// unsupported or truncated. Optional [mimeType] hints which parser runs first.
({int width, int height, String format})? sniffImageDimensions(
  List<int> bytes, {
  String? mimeType,
}) {
  if (bytes.length < 10) return null;
  final hint = mimeType?.split(';').first.trim().toLowerCase();
  if (hint != null) {
    final hinted = switch (hint) {
      'image/png' => _sniffPng(bytes),
      'image/jpeg' || 'image/jpg' => _sniffJpeg(bytes),
      'image/gif' => _sniffGif(bytes),
      'image/webp' => _sniffWebp(bytes),
      _ => null,
    };
    if (hinted != null) return hinted;
  }
  return _sniffPng(bytes) ??
      _sniffJpeg(bytes) ??
      _sniffGif(bytes) ??
      _sniffWebp(bytes);
}

bool _hasAscii(List<int> b, int o, String s) {
  if (o + s.length > b.length) return false;
  for (var i = 0; i < s.length; i++) {
    if ((b[o + i] & 0xFF) != s.codeUnitAt(i)) return false;
  }
  return true;
}

({int width, int height, String format})? _sniffPng(List<int> b) {
  if (b.length < 24 ||
      (b[0] & 0xFF) != 0x89 ||
      !_hasAscii(b, 1, 'PNG\r\n\x1A\n') ||
      !_hasAscii(b, 12, 'IHDR')) {
    return null;
  }
  final w = _u32be(b, 16), h = _u32be(b, 20);
  return w > 0 && h > 0 ? (width: w, height: h, format: 'png') : null;
}

({int width, int height, String format})? _sniffGif(List<int> b) {
  if (b.length < 10 ||
      (!_hasAscii(b, 0, 'GIF87a') && !_hasAscii(b, 0, 'GIF89a'))) {
    return null;
  }
  final w = _u16le(b, 6), h = _u16le(b, 8);
  return w > 0 && h > 0 ? (width: w, height: h, format: 'gif') : null;
}

({int width, int height, String format})? _sniffWebp(List<int> b) {
  if (b.length < 25 || !_hasAscii(b, 0, 'RIFF') || !_hasAscii(b, 8, 'WEBP')) {
    return null;
  }
  if (_hasAscii(b, 12, 'VP8X') && b.length >= 30) {
    final w = (b[24] | (b[25] << 8) | (b[26] << 16)) + 1;
    final h = (b[27] | (b[28] << 8) | (b[29] << 16)) + 1;
    return w > 0 && h > 0 ? (width: w, height: h, format: 'webp') : null;
  }
  if (_hasAscii(b, 12, 'VP8L') && b[20] == 0x2F) {
    final bits = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
    final w = (bits & 0x3FFF) + 1, h = ((bits >> 14) & 0x3FFF) + 1;
    return w > 0 && h > 0 ? (width: w, height: h, format: 'webp') : null;
  }
  if (_hasAscii(b, 12, 'VP8 ') &&
      b.length >= 30 &&
      (b[20] & 0x01) == 0 &&
      (b[23] & 0xFF) == 0x9D &&
      (b[24] & 0xFF) == 0x01 &&
      (b[25] & 0xFF) == 0x2A) {
    final w = _u16le(b, 26) & 0x3FFF, h = _u16le(b, 28) & 0x3FFF;
    return w > 0 && h > 0 ? (width: w, height: h, format: 'webp') : null;
  }
  return null;
}

({int width, int height, String format})? _sniffJpeg(List<int> b) {
  if (b.length < 4 || b[0] != 0xFF || b[1] != 0xD8) return null;
  for (var o = 2; o < b.length;) {
    if (b[o] != 0xFF) return null;
    while (o < b.length && b[o] == 0xFF) {
      o++;
    }
    if (o >= b.length) return null;
    final m = b[o++];
    if (m == 0xD9 || m == 0xDA) return null;
    if (m == 0x01 || m == 0xD8 || (m >= 0xD0 && m <= 0xD7)) continue;
    if (o + 2 > b.length) return null;
    final len = _u16be(b, o);
    if (len < 2 || o + len > b.length) return null;
    final isSof =
        (m >= 0xC0 && m <= 0xC3) ||
        (m >= 0xC5 && m <= 0xC7) ||
        (m >= 0xC9 && m <= 0xCB) ||
        (m >= 0xCD && m <= 0xCF);
    if (isSof) {
      if (len < 7) return null;
      final h = _u16be(b, o + 3), w = _u16be(b, o + 5);
      return w > 0 && h > 0 ? (width: w, height: h, format: 'jpeg') : null;
    }
    o += len;
  }
  return null;
}

int _u16be(List<int> b, int o) => ((b[o] & 0xFF) << 8) | (b[o + 1] & 0xFF);
int _u16le(List<int> b, int o) => (b[o] & 0xFF) | ((b[o + 1] & 0xFF) << 8);
int _u32be(List<int> b, int o) =>
    ((b[o] & 0xFF) << 24) |
    ((b[o + 1] & 0xFF) << 16) |
    ((b[o + 2] & 0xFF) << 8) |
    (b[o + 3] & 0xFF);

// ── Aspect-ratio cell grid calculator ──────────────────────────────────────

/// Computes a terminal cell grid `(cols, rows)` preserving visual aspect ratio
/// without upscaling tiny images, bounded within `[1..maxCols]` × `[1..maxRows]`.
({int cols, int rows}) computeImageGrid({
  required int imageWidth,
  required int imageHeight,
  double cellPixelWidth = 9.0,
  double cellPixelHeight = 18.0,
  int maxCols = 44,
  int maxRows = 10,
}) {
  final capCols = max(1, maxCols), capRows = max(1, maxRows);
  if (imageWidth <= 0 || imageHeight <= 0) return (cols: 1, rows: 1);
  final cw = cellPixelWidth > 0 ? cellPixelWidth : 9.0;
  final ch = cellPixelHeight > 0 ? cellPixelHeight : 18.0;
  final scale = min(
    1.0,
    min((capCols * cw) / imageWidth, (capRows * ch) / imageHeight),
  );
  return (
    cols: (imageWidth * scale / cw).round().clamp(1, capCols),
    rows: (imageHeight * scale / ch).round().clamp(1, capRows),
  );
}

// ── Kitty Unicode Placeholder encoder ──────────────────────────────────────

/// Kitty graphics protocol encoder using virtual placements (`U=1`) and
/// `U+10EEEE` Unicode placeholder cells matching Helge Terminal's decoders.
abstract final class KittyPlaceholderGraphics {
  static const int placeholderCodePoint = 0x10EEEE;
  static const String placeholderChar = '\u{10EEEE}';

  /// Official 297-entry Kitty row/column combining diacritics table
  /// (`gen/rowcolumn-diacritics.txt`, matching `KittyPlaceholders.swift`).
  // dart format off
  static const List<int> diacritics = <int>[
    0x0305, 0x030D, 0x030E, 0x0310, 0x0312, 0x033D, 0x033E, 0x033F, 0x0346, 0x034A, 0x034B, 0x034C,
    0x0350, 0x0351, 0x0352, 0x0357, 0x035B, 0x0363, 0x0364, 0x0365, 0x0366, 0x0367, 0x0368, 0x0369,
    0x036A, 0x036B, 0x036C, 0x036D, 0x036E, 0x036F, 0x0483, 0x0484, 0x0485, 0x0486, 0x0487, 0x0592,
    0x0593, 0x0594, 0x0595, 0x0597, 0x0598, 0x0599, 0x059C, 0x059D, 0x059E, 0x059F, 0x05A0, 0x05A1,
    0x05A8, 0x05A9, 0x05AB, 0x05AC, 0x05AF, 0x05C4, 0x0610, 0x0611, 0x0612, 0x0613, 0x0614, 0x0615,
    0x0616, 0x0617, 0x0657, 0x0658, 0x0659, 0x065A, 0x065B, 0x065D, 0x065E, 0x06D6, 0x06D7, 0x06D8,
    0x06D9, 0x06DA, 0x06DB, 0x06DC, 0x06DF, 0x06E0, 0x06E1, 0x06E2, 0x06E4, 0x06E7, 0x06E8, 0x06EB,
    0x06EC, 0x0730, 0x0732, 0x0733, 0x0735, 0x0736, 0x073A, 0x073D, 0x073F, 0x0740, 0x0741, 0x0743,
    0x0745, 0x0747, 0x0749, 0x074A, 0x07EB, 0x07EC, 0x07ED, 0x07EE, 0x07EF, 0x07F0, 0x07F1, 0x07F3,
    0x0816, 0x0817, 0x0818, 0x0819, 0x081B, 0x081C, 0x081D, 0x081E, 0x081F, 0x0820, 0x0821, 0x0822,
    0x0823, 0x0825, 0x0826, 0x0827, 0x0829, 0x082A, 0x082B, 0x082C, 0x082D, 0x0951, 0x0953, 0x0954,
    0x0F82, 0x0F83, 0x0F86, 0x0F87, 0x135D, 0x135E, 0x135F, 0x17DD, 0x193A, 0x1A17, 0x1A75, 0x1A76,
    0x1A77, 0x1A78, 0x1A79, 0x1A7A, 0x1A7B, 0x1A7C, 0x1B6B, 0x1B6D, 0x1B6E, 0x1B6F, 0x1B70, 0x1B71,
    0x1B72, 0x1B73, 0x1CD0, 0x1CD1, 0x1CD2, 0x1CDA, 0x1CDB, 0x1CE0, 0x1DC0, 0x1DC1, 0x1DC3, 0x1DC4,
    0x1DC5, 0x1DC6, 0x1DC7, 0x1DC8, 0x1DC9, 0x1DCB, 0x1DCC, 0x1DD1, 0x1DD2, 0x1DD3, 0x1DD4, 0x1DD5,
    0x1DD6, 0x1DD7, 0x1DD8, 0x1DD9, 0x1DDA, 0x1DDB, 0x1DDC, 0x1DDD, 0x1DDE, 0x1DDF, 0x1DE0, 0x1DE1,
    0x1DE2, 0x1DE3, 0x1DE4, 0x1DE5, 0x1DE6, 0x1DFE, 0x20D0, 0x20D1, 0x20D4, 0x20D5, 0x20D6, 0x20D7,
    0x20DB, 0x20DC, 0x20E1, 0x20E7, 0x20E9, 0x20F0, 0x2CEF, 0x2CF0, 0x2CF1, 0x2DE0, 0x2DE1, 0x2DE2,
    0x2DE3, 0x2DE4, 0x2DE5, 0x2DE6, 0x2DE7, 0x2DE8, 0x2DE9, 0x2DEA, 0x2DEB, 0x2DEC, 0x2DED, 0x2DEE,
    0x2DEF, 0x2DF0, 0x2DF1, 0x2DF2, 0x2DF3, 0x2DF4, 0x2DF5, 0x2DF6, 0x2DF7, 0x2DF8, 0x2DF9, 0x2DFA,
    0x2DFB, 0x2DFC, 0x2DFD, 0x2DFE, 0x2DFF, 0xA66F, 0xA67C, 0xA67D, 0xA6F0, 0xA6F1, 0xA8E0, 0xA8E1,
    0xA8E2, 0xA8E3, 0xA8E4, 0xA8E5, 0xA8E6, 0xA8E7, 0xA8E8, 0xA8E9, 0xA8EA, 0xA8EB, 0xA8EC, 0xA8ED,
    0xA8EE, 0xA8EF, 0xA8F0, 0xA8F1, 0xAAB0, 0xAAB2, 0xAAB3, 0xAAB7, 0xAAB8, 0xAABE, 0xAABF, 0xAAC1,
    0xFE20, 0xFE21, 0xFE22, 0xFE23, 0xFE24, 0xFE25, 0xFE26, 0x10A0F, 0x10A38, 0x1D185, 0x1D186, 0x1D187,
    0x1D188, 0x1D189, 0x1D1AA, 0x1D1AB, 0x1D1AC, 0x1D1AD, 0x1D242, 0x1D243, 0x1D244,
  ];
  // dart format on

  static final List<String> _diacriticChars = List<String>.unmodifiable(
    diacritics.map(String.fromCharCode),
  );

  /// Encodes a chunked `APC G` PNG virtual placement upload (`U=1,q=2`).
  /// Non-final chunks align to 4-char Base64 boundaries for canonical decoders.
  static String encodeVirtualUpload({
    required int imageId,
    required int placementId,
    required List<int> pngBytes,
    required int cols,
    required int rows,
    int chunkBytes = 4096,
  }) {
    RangeError.checkValueInInterval(imageId, 1, 0xFFFFFFFF, 'imageId');
    RangeError.checkValueInInterval(placementId, 0, 0xFFFFFF, 'placementId');
    RangeError.checkValueInInterval(cols, 1, 4096, 'cols');
    RangeError.checkValueInInterval(rows, 1, 4096, 'rows');

    final encoded = base64.encode(pngBytes);
    final head = 'a=T,f=100,U=1,i=$imageId,p=$placementId,c=$cols,r=$rows,q=2';
    if (encoded.isEmpty) return '\x1b_G$head,m=0;\x1b\\';

    final step = chunkBytes < 4 ? 4 : (chunkBytes & ~3);
    final buf = StringBuffer();
    for (var o = 0; o < encoded.length; o += step) {
      final end = min(o + step, encoded.length);
      final more = end < encoded.length ? 1 : 0;
      final slice = encoded.substring(o, end);
      buf.write(
        o == 0
            ? '\x1b_G$head,m=$more;$slice\x1b\\'
            : '\x1b_Gm=$more;$slice\x1b\\',
      );
    }
    return buf.toString();
  }

  /// Builds [rows] lines of `U+10EEEE` placeholder cells with 24-bit fg
  /// [imageId], optional 24-bit underline [placementId], explicit row+col
  /// diacritics on every cell, and `\x1b[39m\x1b[59m` resets on each row.
  static List<String> buildPlaceholderLines({
    required int imageId,
    required int placementId,
    required int cols,
    required int rows,
    String indent = '   ',
  }) {
    RangeError.checkValueInInterval(imageId, 1, 0xFFFFFFFF, 'imageId');
    RangeError.checkValueInInterval(placementId, 0, 0xFFFFFF, 'placementId');
    if (cols <= 0 || rows <= 0) return const <String>[];

    final fg =
        '\x1b[38;2;${(imageId >> 16) & 0xFF};'
        '${(imageId >> 8) & 0xFF};${imageId & 0xFF}m';
    final ul = placementId > 0
        ? '\x1b[58;2;${(placementId >> 16) & 0xFF};'
              '${(placementId >> 8) & 0xFF};${placementId & 0xFF}m'
        : '';
    final msb = (imageId >> 24) & 0xFF;
    final msbMark = msb > 0 && msb < _diacriticChars.length
        ? _diacriticChars[msb]
        : '';

    return List<String>.generate(min(rows, _diacriticChars.length), (row) {
      final rowMark = _diacriticChars[row];
      final buf = StringBuffer(indent)
        ..write(fg)
        ..write(ul);
      for (var col = 0; col < cols; col++) {
        buf.write(placeholderChar);
        if (col < _diacriticChars.length) {
          buf
            ..write(rowMark)
            ..write(_diacriticChars[col]);
          if (msbMark.isNotEmpty) buf.write(msbMark);
        }
      }
      buf.write('\x1b[39m\x1b[59m');
      return buf.toString();
    });
  }

  /// Encodes a quiet Kitty delete-by-image-id command (`a=d,d=i`).
  static String encodeDeleteImage(int imageId) =>
      '\x1b_Ga=d,d=i,i=$imageId,q=2;\x1b\\';

  /// Encodes a quiet Kitty delete-and-free-image-data command (`a=d,d=I`).
  static String encodeFreeImage(int imageId) =>
      '\x1b_Ga=d,d=I,i=$imageId,q=2;\x1b\\';

  /// Encodes a quiet Kitty delete-all command (`a=d,d=a`).
  static String encodeDeleteAll() => '\x1b_Ga=d,d=a,q=2;\x1b\\';
}

// ── iTerm2 inline image encoder ────────────────────────────────────────────

/// iTerm2 `OSC 1337` inline image encoder.
abstract final class Iterm2InlineGraphics {
  static String encodeInline({
    required List<int> bytes,
    required int cols,
    required int rows,
    String? name,
  }) {
    final nameParam = name != null && name.isNotEmpty
        ? ';name=${base64.encode(utf8.encode(name))}'
        : '';
    return '\x1b]1337;File=inline=1;width=$cols;height=$rows;'
        'preserveAspectRatio=1;size=${bytes.length}$nameParam:'
        '${base64.encode(bytes)}\x07';
  }
}

// ── Sixel encoder ──────────────────────────────────────────────────────────

/// Pure-Dart DCS Sixel encoder with median-cut quantization and RLE output.
abstract final class SixelGraphics {
  static String encodeRgba({
    required List<int> rgba,
    required int width,
    required int height,
    int maxColors = 64,
  }) {
    if (width < 0 || height < 0) {
      throw ArgumentError('width and height must be non-negative');
    }
    if (width == 0 || height == 0) return '\x1bPq"1;1;0;0\x1b\\';
    final pixels = width * height;
    if (rgba.length < pixels * 4) {
      throw ArgumentError.value(rgba.length, 'rgba.length', 'buffer too short');
    }

    final (:palette, :indices) = _quantizeRgba(
      rgba,
      pixels,
      maxColors.clamp(1, 256),
    );
    final buf = StringBuffer('\x1bPq"1;1;$width;$height');
    for (var i = 0; i < palette.length; i++) {
      final rgb = palette[i];
      buf.write(
        '#$i;2;${(((rgb >> 16) & 0xFF) * 100 + 127) ~/ 255};'
        '${(((rgb >> 8) & 0xFF) * 100 + 127) ~/ 255};'
        '${((rgb & 0xFF) * 100 + 127) ~/ 255}',
      );
    }

    final seen = <int>[];
    final present = Uint8List(palette.length);
    final rowBits = Uint8List(width);
    for (var bandY = 0; bandY < height; bandY += 6) {
      final bandH = min(6, height - bandY);
      seen.clear();
      for (var dy = 0; dy < bandH; dy++) {
        for (var x = 0; x < width; x++) {
          final idx = indices[(bandY + dy) * width + x];
          if (idx >= 0 && present[idx] == 0) {
            present[idx] = 1;
            seen.add(idx);
          }
        }
      }
      seen.sort();
      for (var ci = 0; ci < seen.length; ci++) {
        final c = seen[ci];
        present[c] = 0;
        if (ci > 0) buf.write(r'$');
        buf.write('#$c');
        var last = -1;
        for (var x = 0; x < width; x++) {
          var bits = 0;
          for (var dy = 0; dy < bandH; dy++) {
            if (indices[(bandY + dy) * width + x] == c) bits |= 1 << dy;
          }
          rowBits[x] = bits;
          if (bits != 0) last = x;
        }
        if (last >= 0) _writeRle(buf, rowBits, last + 1);
      }
      if (bandY + 6 < height) buf.write('-');
    }
    buf.write('\x1b\\');
    return buf.toString();
  }

  static void _writeRle(StringBuffer buf, Uint8List bits, int length) {
    for (var i = 0; i < length;) {
      final v = bits[i];
      var run = 1;
      while (i + run < length && bits[i + run] == v) {
        run++;
      }
      final ch = String.fromCharCode(0x3F + v);
      buf.write(run >= 3 ? '!$run$ch' : ch * run);
      i += run;
    }
  }
}

class _Bucket {
  _Bucket(this.key);
  final int key;
  int count = 0, sumR = 0, sumG = 0, sumB = 0;
  int channel(int c) => switch (c) {
    0 => sumR ~/ count,
    1 => sumG ~/ count,
    _ => sumB ~/ count,
  };
}

int _rgb555(List<int> rgba, int o) =>
    (((rgba[o] & 0xFF) >> 3) << 10) |
    (((rgba[o + 1] & 0xFF) >> 3) << 5) |
    ((rgba[o + 2] & 0xFF) >> 3);

({List<int> palette, Int16List indices}) _quantizeRgba(
  List<int> rgba,
  int pixels,
  int maxColors,
) {
  final indices = Int16List(pixels);
  final exactMap = <int, int>{};
  final exactPalette = <int>[];
  var overflowed = false;
  for (var p = 0; p < pixels; p++) {
    final o = p * 4;
    if ((rgba[o + 3] & 0xFF) < 128) {
      indices[p] = -1;
      continue;
    }
    final rgb =
        ((rgba[o] & 0xFF) << 16) |
        ((rgba[o + 1] & 0xFF) << 8) |
        (rgba[o + 2] & 0xFF);
    final idx = exactMap[rgb];
    if (idx != null) {
      indices[p] = idx;
    } else if (exactPalette.length < maxColors) {
      indices[p] = exactMap[rgb] = exactPalette.length;
      exactPalette.add(rgb);
    } else {
      overflowed = true;
      break;
    }
  }
  if (!overflowed) return (palette: exactPalette, indices: indices);

  final buckets = <int, _Bucket>{};
  for (var p = 0; p < pixels; p++) {
    final o = p * 4;
    if ((rgba[o + 3] & 0xFF) < 128) continue;
    final key = _rgb555(rgba, o);
    buckets.putIfAbsent(key, () => _Bucket(key))
      ..count += 1
      ..sumR += rgba[o] & 0xFF
      ..sumG += rgba[o + 1] & 0xFF
      ..sumB += rgba[o + 2] & 0xFF;
  }
  final boxes = <List<_Bucket>>[buckets.values.toList()];
  while (boxes.length < maxColors) {
    var splitIdx = -1, bestSpan = -1, splitCh = 0;
    for (var i = 0; i < boxes.length; i++) {
      final box = boxes[i];
      if (box.length < 2) continue;
      for (var ch = 0; ch < 3; ch++) {
        var lo = 255, hi = 0;
        for (final b in box) {
          final v = b.channel(ch);
          lo = min(lo, v);
          hi = max(hi, v);
        }
        if (hi - lo > bestSpan) {
          bestSpan = hi - lo;
          splitCh = ch;
          splitIdx = i;
        }
      }
    }
    if (splitIdx < 0) break;
    final box = boxes.removeAt(splitIdx)
      ..sort((a, b) => a.channel(splitCh).compareTo(b.channel(splitCh)));
    final mid = box.length >> 1;
    boxes
      ..add(box.sublist(0, mid))
      ..add(box.sublist(mid));
  }
  final keyToIdx = <int, int>{};
  final palette = List<int>.generate(boxes.length, (i) {
    var count = 0, sumR = 0, sumG = 0, sumB = 0;
    for (final b in boxes[i]) {
      count += b.count;
      sumR += b.sumR;
      sumG += b.sumG;
      sumB += b.sumB;
      keyToIdx[b.key] = i;
    }
    return ((sumR ~/ count) << 16) | ((sumG ~/ count) << 8) | (sumB ~/ count);
  });
  for (var p = 0; p < pixels; p++) {
    final o = p * 4;
    indices[p] = (rgba[o + 3] & 0xFF) < 128 ? -1 : keyToIdx[_rgb555(rgba, o)]!;
  }
  return (palette: palette, indices: indices);
}

// ── Bounded LRU inline image store ─────────────────────────────────────────

/// Metadata and placeholder builder for a registered inline image.
class InlineImageEntry {
  const InlineImageEntry({
    required this.imageId,
    required this.placementId,
    required this.cols,
    required this.rows,
    required this.label,
    required this.byteLength,
    this.imageWidth,
    this.imageHeight,
  });

  final int imageId, placementId, cols, rows, byteLength;
  final String label;
  final int? imageWidth, imageHeight;

  List<String> placeholderLines({String indent = '   '}) =>
      KittyPlaceholderGraphics.buildPlaceholderLines(
        imageId: imageId,
        placementId: placementId,
        cols: cols,
        rows: rows,
        indent: indent,
      );
}

/// Bounded LRU store tracking live Kitty virtual-placement images for a TUI
/// session (defaults `24` images / `24 MiB`, under Helge Terminal's 64/64 MiB).
class InlineImageStore {
  InlineImageStore({this.maxImages = 24, this.maxTotalBytes = 24 * 1024 * 1024})
    : assert(maxImages > 0, 'maxImages must be positive'),
      assert(maxTotalBytes > 0, 'maxTotalBytes must be positive');

  final int maxImages, maxTotalBytes;
  final Map<int, InlineImageEntry> _entries = <int, InlineImageEntry>{};
  final List<String> _pending = <String>[];
  int _totalBytes = 0, _nextImageId = 1, _nextPlacementId = 1;

  int get length => _entries.length;
  int get totalBytes => _totalBytes;
  bool get hasPendingControlSequences => _pending.isNotEmpty;
  Iterable<InlineImageEntry> get entries => _entries.values;

  InlineImageEntry? get(int imageId) {
    final entry = _entries.remove(imageId);
    if (entry != null) _entries[imageId] = entry;
    return entry;
  }

  /// Registers PNG [bytes] as a Kitty virtual placement, evicting LRU entries
  /// (`a=d,d=i`) as needed and queueing upload control bytes.
  InlineImageEntry registerPng({
    required List<int> bytes,
    required String label,
    required int maxCols,
    required int maxRows,
    double cellPixelWidth = 9.0,
    double cellPixelHeight = 18.0,
    int chunkBytes = 4096,
  }) {
    final dims = sniffImageDimensions(bytes, mimeType: 'image/png');
    final grid = dims != null
        ? computeImageGrid(
            imageWidth: dims.width,
            imageHeight: dims.height,
            cellPixelWidth: cellPixelWidth,
            cellPixelHeight: cellPixelHeight,
            maxCols: maxCols,
            maxRows: maxRows,
          )
        : (cols: max(1, maxCols), rows: max(1, maxRows));

    final incomingBytes = bytes.length;
    while (_entries.isNotEmpty &&
        (_entries.length >= maxImages ||
            _totalBytes + incomingBytes > maxTotalBytes)) {
      final evicted = _entries.remove(_entries.keys.first)!;
      _totalBytes -= evicted.byteLength;
      _pending.add(KittyPlaceholderGraphics.encodeDeleteImage(evicted.imageId));
    }

    final imageId = _allocateImageId(), placementId = _allocatePlacementId();
    _pending.add(
      KittyPlaceholderGraphics.encodeVirtualUpload(
        imageId: imageId,
        placementId: placementId,
        pngBytes: bytes,
        cols: grid.cols,
        rows: grid.rows,
        chunkBytes: chunkBytes,
      ),
    );
    final entry = InlineImageEntry(
      imageId: imageId,
      placementId: placementId,
      cols: grid.cols,
      rows: grid.rows,
      label: label,
      byteLength: incomingBytes,
      imageWidth: dims?.width,
      imageHeight: dims?.height,
    );
    _entries[imageId] = entry;
    _totalBytes += incomingBytes;
    return entry;
  }

  bool remove(int imageId) {
    final removed = _entries.remove(imageId);
    if (removed == null) return false;
    _totalBytes -= removed.byteLength;
    _pending.add(KittyPlaceholderGraphics.encodeDeleteImage(imageId));
    return true;
  }

  /// Returns and clears queued upload/delete sequences for `terminal.frame`.
  List<String> drainPendingControlSequences() {
    if (_pending.isEmpty) return const <String>[];
    final drained = List<String>.of(_pending);
    _pending.clear();
    return drained;
  }

  /// Clears all entries and queues Kitty `a=d,d=I` for every active image ID
  /// followed by `a=d,d=a` so Helge Terminal immediately frees virtual
  /// placements and image memory.
  void clear() {
    final activeIds = _entries.keys.toList(growable: false);
    _entries.clear();
    _totalBytes = 0;
    _pending.clear();
    for (final id in activeIds) {
      _pending.add(KittyPlaceholderGraphics.encodeFreeImage(id));
    }
    _pending.add(KittyPlaceholderGraphics.encodeDeleteAll());
  }

  int _allocateImageId() {
    for (var i = 0; i < 0xFFFFFF; i++) {
      final id = _nextImageId;
      _nextImageId = _nextImageId >= 0xFFFFFF ? 1 : _nextImageId + 1;
      if (!_entries.containsKey(id)) return id;
    }
    return 1;
  }

  int _allocatePlacementId() {
    final id = _nextPlacementId;
    _nextPlacementId = _nextPlacementId >= 0xFFFFFF ? 1 : _nextPlacementId + 1;
    return id;
  }
}
