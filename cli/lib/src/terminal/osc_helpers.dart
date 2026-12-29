import 'dart:convert';

/// Pure encoder for Kitty desktop notifications (OSC 99).
///
/// Sanitizes control bytes (`\x1b`, `\x07`, `\n`, `\r`, `;`, C0/C1 controls)
/// so untrusted text can never terminate or inject escape sequences.
class Osc99Notifier {
  const Osc99Notifier._();

  static const Set<String> _validOccasions = {
    'always',
    'unfocused',
    'invisible',
  };

  /// Builds an OSC 99 notification escape sequence.
  ///
  /// When [body] is non-empty after sanitization, emits a two-chunk sequence:
  /// title (`d=0`) followed by body (`d=1`). When [body] is empty, emits a
  /// single finalized title chunk (`d=1`). Returns an empty string if both
  /// [title] and [body] sanitize to empty strings.
  static String notify({
    required String title,
    String body = '',
    String? id,
    int urgency = 1,
    String occasion = 'unfocused',
    bool focus = true,
  }) {
    final cleanTitle = _sanitizePayload(title);
    final cleanBody = _sanitizePayload(body);
    if (cleanTitle.isEmpty && cleanBody.isEmpty) return '';

    final cleanId = id == null ? null : _sanitizeId(id);
    final idPrefix = cleanId != null ? 'i=$cleanId:' : '';
    final clampedUrgency = urgency.clamp(0, 2);
    final safeOccasion = _validOccasions.contains(occasion)
        ? occasion
        : 'unfocused';
    final action = focus ? 'focus' : '-focus';

    if (cleanBody.isEmpty) {
      return '\x1b]99;${idPrefix}d=1:o=$safeOccasion:u=$clampedUrgency:'
          'a=$action:p=title;$cleanTitle\x1b\\';
    }

    return '\x1b]99;${idPrefix}d=0:o=$safeOccasion:u=$clampedUrgency:'
        'a=$action:p=title;$cleanTitle\x1b\\'
        '\x1b]99;${idPrefix}d=1:p=body;$cleanBody\x1b\\';
  }

  /// Builds an OSC 99 close sequence that dismisses a notification by [id].
  ///
  /// Returns an empty string if [id] contains no valid identifier characters.
  static String dismiss(String id) {
    final cleanId = _sanitizeId(id);
    if (cleanId == null) return '';
    return '\x1b]99;i=$cleanId:p=close;\x1b\\';
  }

  static String? _sanitizeId(String raw) {
    final buf = StringBuffer();
    for (final unit in raw.codeUnits) {
      final valid =
          (unit >= 0x30 && unit <= 0x39) ||
          (unit >= 0x41 && unit <= 0x5a) ||
          (unit >= 0x61 && unit <= 0x7a) ||
          unit == 0x2d ||
          unit == 0x2e ||
          unit == 0x2b ||
          unit == 0x5f;
      if (!valid) continue;
      buf.writeCharCode(unit);
      if (buf.length >= 64) break;
    }
    final result = buf.toString();
    // `i=0` is reserved by the Kitty protocol for "no identifier".
    if (result.isEmpty || result == '0') return null;
    return result;
  }

  static String _sanitizePayload(String raw) {
    final buf = StringBuffer();
    for (final rune in raw.runes) {
      if (rune == 0x0a || rune == 0x0d) {
        buf.write(' ');
        continue;
      }
      if (rune == 0x3b) {
        // Semicolons delimit OSC 99 metadata/payload segments.
        continue;
      }
      if (rune < 0x20 || rune == 0x7f || (rune >= 0x80 && rune <= 0x9f)) {
        continue;
      }
      buf.writeCharCode(rune);
    }
    return buf.toString().trim();
  }
}

/// Pure encoder for Kitty text sizing (OSC 66).
///
/// Passes [text] through unchanged whenever [enabled] is `false`.
class Osc66TextSizing {
  const Osc66TextSizing._();

  /// Renders [text] enlarged by [scale] (clamped to `1..7`).
  ///
  /// When [enabled] is `false`, [text] is empty, or [scale] <= 1, returns
  /// [text] unchanged.
  static String scale(String text, {int scale = 2, required bool enabled}) {
    if (!enabled || text.isEmpty) return text;
    final clamped = scale.clamp(1, 7);
    if (clamped <= 1) return text;
    final clean = _stripControls(text);
    if (clean.isEmpty) return '';
    return '\x1b]66;s=$clamped;$clean\x1b\\';
  }

  /// Renders [text] at half size (`n=1:d=2`).
  static String halfSize(String text, {required bool enabled}) {
    if (!enabled || text.isEmpty) return text;
    final clean = _stripControls(text);
    if (clean.isEmpty) return '';
    return '\x1b]66;n=1:d=2;$clean\x1b\\';
  }

  /// Forces [text] to occupy exactly [width] terminal cells (clamped to `1..7`).
  static String fixedWidth(
    String text, {
    int width = 2,
    required bool enabled,
  }) {
    if (!enabled || text.isEmpty) return text;
    final clamped = width.clamp(1, 7);
    final clean = _stripControls(text);
    if (clean.isEmpty) return '';
    return '\x1b]66;w=$clamped;$clean\x1b\\';
  }

  static String _stripControls(String raw) {
    final buf = StringBuffer();
    for (final rune in raw.runes) {
      if (rune < 0x20 || rune == 0x7f || (rune >= 0x80 && rune <= 0x9f)) {
        continue;
      }
      buf.writeCharCode(rune);
    }
    return buf.toString();
  }
}

/// Pure encoder for iTerm2 / Helge Terminal file downloads (OSC 1337 `File=`).
class Osc1337Download {
  const Osc1337Download._();

  /// Maximum payload size accepted by Helge Terminal / iTerm2 downloads (32 MiB).
  static const int maxBytes = 32 * 1024 * 1024;

  static const Set<int> _bidiControls = {
    0x061c,
    0x200e,
    0x200f,
    0x2028,
    0x2029,
    0x202a,
    0x202b,
    0x202c,
    0x202d,
    0x202e,
    0x2066,
    0x2067,
    0x2068,
    0x2069,
  };

  /// Encodes a file download sequence (`inline=0`), or returns `null` when
  /// [bytes] exceeds [maxBytes].
  static String? buildFileDownload({
    required String filename,
    required List<int> bytes,
  }) {
    if (bytes.length > maxBytes) return null;
    final safeName = sanitizeFilename(filename);
    final encodedName = base64Encode(utf8.encode(safeName));
    final encodedPayload = base64Encode(bytes);
    return '\x1b]1337;File=name=$encodedName;size=${bytes.length};'
        'inline=0:$encodedPayload\x1b\\';
  }

  /// Extracts a safe basename free of path separators, control bytes, and
  /// bidi spoofing scalars, capped to 255 UTF-8 bytes.
  static String sanitizeFilename(String original) {
    final normalized = original.replaceAll(r'\', '/');
    final basename = normalized.split('/').last;
    final buf = StringBuffer();
    var utf8Bytes = 0;

    for (final rune in basename.runes) {
      if (rune < 0x20 ||
          rune == 0x7f ||
          (rune >= 0x80 && rune <= 0x9f) ||
          _bidiControls.contains(rune)) {
        continue;
      }
      final ch = (rune == 0x3a || rune == 0x3b)
          ? '_'
          : String.fromCharCode(rune);
      final nextBytes = utf8.encode(ch).length;
      if (utf8Bytes + nextBytes > 255) break;
      buf.write(ch);
      utf8Bytes += nextBytes;
    }

    final cleaned = buf.toString().trim();
    if (cleaned.isEmpty || cleaned == '.' || cleaned == '..') {
      return 'download';
    }
    return cleaned;
  }
}
