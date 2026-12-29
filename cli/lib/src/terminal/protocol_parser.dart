import 'dart:convert';
import 'dart:typed_data';

import 'package:glue/src/terminal/terminal.dart';

// ---------------------------------------------------------------------------
// Extended terminal events
// ---------------------------------------------------------------------------

/// Terminal window focus change (`CSI I` gained, `CSI O` lost).
class FocusEvent extends TerminalEvent {
  final bool focused;
  FocusEvent(this.focused);
  @override
  String toString() => 'FocusEvent(focused=$focused)';
}

/// In-band pixel resize notification (`CSI 48 ; rows ; cols ; heightPx ; widthPx t`).
class PixelResizeEvent extends TerminalEvent {
  final int cols;
  final int rows;
  final int widthPx;
  final int heightPx;

  PixelResizeEvent({
    required this.cols,
    required this.rows,
    required this.widthPx,
    required this.heightPx,
  });

  int? get cellPixelWidth => cols > 0 && widthPx > 0 ? widthPx ~/ cols : null;
  int? get cellPixelHeight =>
      rows > 0 && heightPx > 0 ? heightPx ~/ rows : null;

  @override
  String toString() =>
      'PixelResizeEvent(${cols}x$rows, ${widthPx}x${heightPx}px)';
}

/// Color scheme change or query reply (`CSI ? 997 ; 1/2 n`).
class ColorSchemeEvent extends TerminalEvent {
  final TerminalThemeScheme scheme;
  ColorSchemeEvent(this.scheme);
  @override
  String toString() => 'ColorSchemeEvent(${scheme.name})';
}

/// Kitty Mode 5522 paste announcement carrying MIME types and one-time password.
class Osc5522PasteEvent extends TerminalEvent {
  final List<String> mimeTypes;
  final String password;

  Osc5522PasteEvent({required List<String> mimeTypes, required this.password})
    : mimeTypes = List<String>.unmodifiable(mimeTypes);

  @override
  String toString() =>
      'Osc5522PasteEvent(mimeTypes=$mimeTypes, hasPassword=${password.isNotEmpty})';
}

/// Reassembled payload (or error status) from an OSC 5522 clipboard read.
class Osc5522DataEvent extends TerminalEvent {
  final String mimeType;
  final Uint8List bytes;
  final String? password;
  final String? errorStatus;

  Osc5522DataEvent({
    required this.mimeType,
    required this.bytes,
    this.password,
    this.errorStatus,
  });

  bool get isError => errorStatus != null;

  @override
  String toString() => isError
      ? 'Osc5522DataEvent(error=$errorStatus)'
      : 'Osc5522DataEvent(mime=$mimeType, ${bytes.length} bytes)';
}

// ---------------------------------------------------------------------------
// Protocol reply events (used during startup probing)
// ---------------------------------------------------------------------------

/// Base class for replies emitted in response to terminal capability queries.
sealed class ProtocolReplyEvent extends TerminalEvent {}

/// `XTVERSION` reply (`DCS > | <name> [<version>] ST`).
class XtVersionReply extends ProtocolReplyEvent {
  final String raw;
  final String name;
  final String? version;
  XtVersionReply({required this.raw, required this.name, this.version});
  @override
  String toString() => 'XtVersionReply($raw)';
}

/// Primary Device Attributes (`DA1`) reply (`CSI ? <p1> ; <p2> ... c`).
class PrimaryDeviceAttributesReply extends ProtocolReplyEvent {
  final List<int> params;
  PrimaryDeviceAttributesReply(List<int> params)
    : params = List<int>.unmodifiable(params);
  bool get hasSixel => params.contains(4);
  bool get hasOsc52 => params.contains(52);
  @override
  String toString() => 'PrimaryDeviceAttributesReply($params)';
}

/// `DECRQM` mode report (`CSI ? <mode> ; <pm> $ y`).
class DecrqmReply extends ProtocolReplyEvent {
  final int mode;
  final int status;
  final bool isPrivate;
  DecrqmReply({
    required this.mode,
    required this.status,
    this.isPrivate = true,
  });
  bool get isSupported => status == 1 || status == 2;
  bool get isEnabled => status == 1;
  @override
  String toString() =>
      'DecrqmReply(${isPrivate ? '?' : ''}$mode; status=$status)';
}

/// Kitty Graphics query reply (`APC G <control> ; <message> ST`).
class KittyGraphicsReply extends ProtocolReplyEvent {
  final int? id;
  final bool ok;
  final String message;
  KittyGraphicsReply({required this.ok, required this.message, this.id});
  @override
  String toString() => 'KittyGraphicsReply(id=$id, ok=$ok, message=$message)';
}

/// Kitty Keyboard flags query reply (`CSI ? <flags> u`).
class KittyKeyboardReply extends ProtocolReplyEvent {
  final int flags;
  KittyKeyboardReply(this.flags);
  @override
  String toString() => 'KittyKeyboardReply(flags=$flags)';
}

/// OSC 99 notification capability reply (`OSC 99 ; p=? ; <caps> ST`).
class Osc99Reply extends ProtocolReplyEvent {
  final String raw;
  final Map<String, List<String>> capabilities;
  Osc99Reply({
    required this.raw,
    required Map<String, List<String>> capabilities,
  }) : capabilities = Map<String, List<String>>.unmodifiable(capabilities);
  @override
  String toString() => 'Osc99Reply($raw)';
}

/// OSC 22 pointer shape query reply (`OSC 22 ; 1,1,0 ST`).
class Osc22Reply extends ProtocolReplyEvent {
  final List<bool> supported;
  Osc22Reply(List<bool> supported)
    : supported = List<bool>.unmodifiable(supported);
  @override
  String toString() => 'Osc22Reply($supported)';
}

/// OSC 7771 glyph coverage reply (`OSC 7771 ; ! ; 61563 ; ; 61787 ST`).
class Osc7771Reply extends ProtocolReplyEvent {
  final List<int?> results;
  Osc7771Reply(List<int?> results) : results = List<int?>.unmodifiable(results);
  @override
  String toString() => 'Osc7771Reply($results)';
}

/// `XTGETTCAP` reply (`DCS 1+r <hex>=<hex>;... ST` or `DCS 0+r ST`).
class XtgettcapReply extends ProtocolReplyEvent {
  final bool found;
  final Map<String, String> capabilities;
  XtgettcapReply({
    required this.found,
    required Map<String, String> capabilities,
  }) : capabilities = Map<String, String>.unmodifiable(capabilities);
  @override
  String toString() =>
      'XtgettcapReply(found=$found, keys=${capabilities.keys})';
}

// ---------------------------------------------------------------------------
// Wire sequence scanning & protocol decoding
// ---------------------------------------------------------------------------

typedef StringScanResult = ({List<int>? payload, int next, bool complete});
typedef CsiParseResult = ({
  TerminalEvent? event,
  int next,
  bool complete,
  bool startPaste,
});

/// Scans and decodes CSI, OSC, DCS, and APC terminal input sequences.
class ProtocolInputParser {
  static const int maxStringSequenceBytes = 3 * 1024 * 1024;

  final Osc5522Assembler _osc5522 = Osc5522Assembler();

  void reset() => _osc5522.reset();

  /// Consumes an OSC (`]`), DCS (`P`), or APC (`_`) sequence at [escIndex].
  ///
  /// Returns `null` when the sequence is incomplete and should be buffered.
  int? tryConsumeStringSequence(
    List<int> data,
    int escIndex,
    void Function(TerminalEvent) emit,
  ) {
    final introducer = data[escIndex + 1];
    final allowBel = introducer == 0x5d;
    final scan = scanStringSequence(data, escIndex + 2, allowBel: allowBel);
    if (!scan.complete) return null;
    final payload = scan.payload;
    if (payload != null) {
      if (introducer == 0x5d) {
        handleOsc(payload, emit);
      } else if (introducer == 0x50) {
        final event = parseDcs(payload);
        if (event != null) emit(event);
      } else if (introducer == 0x5f) {
        final event = parseApc(payload);
        if (event != null) emit(event);
      }
    }
    return scan.next;
  }

  /// Scans an OSC (`allowBel: true`), DCS, or APC payload starting at [start].
  static StringScanResult scanStringSequence(
    List<int> data,
    int start, {
    required bool allowBel,
  }) {
    var i = start;
    while (i < data.length) {
      if (i - start > maxStringSequenceBytes) {
        return (payload: null, next: i, complete: true);
      }
      final b = data[i];
      if (allowBel && b == 0x07) {
        return (payload: data.sublist(start, i), next: i + 1, complete: true);
      }
      if (b == 0x18 || b == 0x1a) {
        return (payload: null, next: i + 1, complete: true);
      }
      if (b == 0x1b) {
        if (i + 1 >= data.length) {
          return (payload: null, next: start, complete: false);
        }
        if (data[i + 1] == 0x5c) {
          return (payload: data.sublist(start, i), next: i + 2, complete: true);
        }
        return (payload: null, next: i, complete: true);
      }
      i++;
    }
    return (payload: null, next: start, complete: false);
  }

  /// Parses a complete CSI sequence starting after `ESC [` (standard + extended).
  static CsiParseResult parseCsiSafe(List<int> bytes, int start) {
    var i = start;
    final params = StringBuffer();
    final intermediates = StringBuffer();

    while (i < bytes.length &&
        bytes[i] >= 0x30 &&
        bytes[i] <= 0x3f &&
        i - start < 256) {
      params.writeCharCode(bytes[i++]);
    }
    while (i < bytes.length &&
        bytes[i] >= 0x20 &&
        bytes[i] <= 0x2f &&
        i - start < 256) {
      intermediates.writeCharCode(bytes[i++]);
    }
    if (i >= bytes.length) {
      return (event: null, next: i, complete: false, startPaste: false);
    }

    final finalByte = bytes[i++];
    final paramStr = params.toString();
    final intermediateStr = intermediates.toString();

    final extended = parseExtendedCsi(paramStr, intermediateStr, finalByte);
    if (extended != null) {
      return (event: extended, next: i, complete: true, startPaste: false);
    }

    if (intermediateStr.isEmpty &&
        paramStr.startsWith('<') &&
        (finalByte == 0x4d || finalByte == 0x6d)) {
      return (
        event: _parseSgrMouse(paramStr.substring(1), finalByte == 0x4d),
        next: i,
        complete: true,
        startPaste: false,
      );
    }

    if (finalByte == 0x7e) {
      final parts = paramStr.split(';');
      if (parts.first == '200') {
        return (event: null, next: i, complete: true, startPaste: true);
      }
      return (
        event: _parseTilde(parts),
        next: i,
        complete: true,
        startPaste: false,
      );
    }

    final parts = paramStr.split(';');
    final modifier = parts.length >= 2 ? (int.tryParse(parts.last) ?? 1) : 1;
    final (:shift, :alt, :ctrl) = _decodeModifiers(modifier);

    final event = switch (finalByte) {
      0x41 => KeyEvent(Key.up, alt: alt, ctrl: ctrl, shift: shift),
      0x42 => KeyEvent(Key.down, alt: alt, ctrl: ctrl, shift: shift),
      0x43 => KeyEvent(Key.right, alt: alt, ctrl: ctrl, shift: shift),
      0x44 => KeyEvent(Key.left, alt: alt, ctrl: ctrl, shift: shift),
      0x48 => KeyEvent(Key.home, alt: alt, ctrl: ctrl, shift: shift),
      0x46 => KeyEvent(Key.end, alt: alt, ctrl: ctrl, shift: shift),
      0x5a => KeyEvent(Key.shiftTab),
      0x75 => _parseCsiU(paramStr),
      _ => KeyEvent(Key.unknown, charCode: finalByte),
    };
    return (event: event, next: i, complete: true, startPaste: false);
  }

  /// Decodes extended CSI sequences (focus, resize, DECRQM, DA1, Kitty kbd, scheme).
  static TerminalEvent? parseExtendedCsi(
    String paramStr,
    String intermediates,
    int finalByte,
  ) {
    if (paramStr.isEmpty && intermediates.isEmpty) {
      if (finalByte == 0x49) return FocusEvent(true);
      if (finalByte == 0x4f) return FocusEvent(false);
    }
    if (intermediates == r'$' && finalByte == 0x79) {
      final isPrivate = paramStr.startsWith('?');
      final parts = (isPrivate ? paramStr.substring(1) : paramStr).split(';');
      if (parts.length == 2) {
        final mode = int.tryParse(parts[0]);
        final status = int.tryParse(parts[1]);
        if (mode != null && status != null) {
          return DecrqmReply(mode: mode, status: status, isPrivate: isPrivate);
        }
      }
    }
    if (intermediates.isNotEmpty) return null;

    if (finalByte == 0x75 && paramStr.startsWith('?')) {
      final flags = int.tryParse(paramStr.substring(1));
      if (flags != null) return KittyKeyboardReply(flags);
    }
    if (finalByte == 0x63 && paramStr.startsWith('?')) {
      final params = <int>[];
      for (final part in paramStr.substring(1).split(';')) {
        if (part.isEmpty) continue;
        final value = int.tryParse(part);
        if (value == null) return null;
        params.add(value);
      }
      if (params.isNotEmpty) return PrimaryDeviceAttributesReply(params);
    }
    if (finalByte == 0x6e && paramStr.startsWith('?997;')) {
      final code = int.tryParse(paramStr.substring(5));
      if (code == 1) return ColorSchemeEvent(TerminalThemeScheme.dark);
      if (code == 2) return ColorSchemeEvent(TerminalThemeScheme.light);
    }
    if (finalByte == 0x74 && paramStr.startsWith('48;')) {
      final parts = paramStr.split(';');
      if (parts.length == 5) {
        final rows = int.tryParse(parts[1]);
        final cols = int.tryParse(parts[2]);
        final heightPx = int.tryParse(parts[3]);
        final widthPx = int.tryParse(parts[4]);
        if (rows != null &&
            cols != null &&
            heightPx != null &&
            widthPx != null) {
          return PixelResizeEvent(
            cols: cols,
            rows: rows,
            widthPx: widthPx,
            heightPx: heightPx,
          );
        }
      }
    }
    return null;
  }

  void handleOsc(List<int> payloadBytes, void Function(TerminalEvent) emit) {
    final text = utf8.decode(payloadBytes, allowMalformed: true);
    final semi = text.indexOf(';');
    if (semi < 0) return;
    final command = text.substring(0, semi);
    final body = text.substring(semi + 1);
    switch (command) {
      case '99':
        final event = _parseOsc99(body);
        if (event != null) emit(event);
      case '22':
        final event = _parseOsc22(body);
        if (event != null) emit(event);
      case '7771':
        final event = _parseOsc7771(body);
        if (event != null) emit(event);
      case '5522':
        _osc5522.consume(body, emit);
    }
  }

  TerminalEvent? parseDcs(List<int> payloadBytes) {
    final text = utf8.decode(payloadBytes, allowMalformed: true);
    if (text.startsWith('>|')) return _parseXtVersion(text.substring(2));
    if (text.startsWith('1+r')) {
      return _parseXtgettcap(found: true, body: text.substring(3));
    }
    if (text.startsWith('0+r')) {
      return _parseXtgettcap(found: false, body: text.substring(3));
    }
    return null;
  }

  TerminalEvent? parseApc(List<int> payloadBytes) {
    final text = utf8.decode(payloadBytes, allowMalformed: true);
    if (!text.startsWith('G')) return null;
    final body = text.substring(1);
    final semi = body.indexOf(';');
    final control = semi >= 0 ? body.substring(0, semi) : body;
    final message = semi >= 0 ? body.substring(semi + 1) : '';
    int? id;
    for (final field in control.split(',')) {
      if (field.startsWith('i=')) id = int.tryParse(field.substring(2));
    }
    return KittyGraphicsReply(ok: message == 'OK', id: id, message: message);
  }

  static ({bool shift, bool alt, bool ctrl}) _decodeModifiers(int modifier) => (
    shift: (modifier - 1) & 0x01 != 0,
    alt: (modifier - 1) & 0x02 != 0,
    ctrl: (modifier - 1) & 0x04 != 0,
  );

  static TerminalEvent _keyForKeycode(
    int keycode, {
    required bool shift,
    required bool alt,
    required bool ctrl,
  }) {
    if (ctrl && shift && (keycode == 67 || keycode == 99)) {
      return KeyEvent(Key.ctrlShiftC, ctrl: true, shift: true);
    }
    return switch (keycode) {
      13 => KeyEvent(Key.enter, shift: shift, alt: alt, ctrl: ctrl),
      9 => KeyEvent(Key.tab, shift: shift, alt: alt, ctrl: ctrl),
      27 => KeyEvent(Key.escape, shift: shift, alt: alt, ctrl: ctrl),
      127 => KeyEvent(Key.backspace, shift: shift, alt: alt, ctrl: ctrl),
      _ =>
        keycode >= 32 && keycode < 127
            ? CharEvent(String.fromCharCode(keycode), alt: alt)
            : KeyEvent(Key.unknown, charCode: keycode),
    };
  }

  static TerminalEvent _parseCsiU(String paramStr) {
    final parts = paramStr.split(';');
    final keycode = int.tryParse(parts.first) ?? 0;
    final modifier = parts.length >= 2 ? (int.tryParse(parts[1]) ?? 1) : 1;
    final (:shift, :alt, :ctrl) = _decodeModifiers(modifier);
    return _keyForKeycode(keycode, shift: shift, alt: alt, ctrl: ctrl);
  }

  static TerminalEvent _parseSgrMouse(String params, bool isPress) {
    final parts = params.split(';');
    if (parts.length < 3) return KeyEvent(Key.unknown);
    return MouseEvent(
      int.tryParse(parts[1]) ?? 0,
      int.tryParse(parts[2]) ?? 0,
      int.tryParse(parts[0]) ?? 0,
      isDown: isPress,
    );
  }

  static TerminalEvent _parseTilde(List<String> parts) {
    if (parts.length == 3 && parts[0] == '27') {
      final modifier = int.tryParse(parts[1]) ?? 1;
      final keycode = int.tryParse(parts[2]) ?? 0;
      final (:shift, :alt, :ctrl) = _decodeModifiers(modifier);
      return _keyForKeycode(keycode, shift: shift, alt: alt, ctrl: ctrl);
    }
    return switch (parts.first) {
      '3' => KeyEvent(Key.delete),
      '5' => KeyEvent(Key.pageUp),
      '6' => KeyEvent(Key.pageDown),
      _ => KeyEvent(Key.unknown),
    };
  }

  static XtVersionReply _parseXtVersion(String payload) {
    final raw = payload.trim();
    final paren = RegExp(r'^([^\s(]+)\(([^)]+)\)$').firstMatch(raw);
    if (paren != null) {
      return XtVersionReply(
        raw: raw,
        name: paren.group(1)!,
        version: paren.group(2)!.trim(),
      );
    }
    final space = RegExp(r'^(\S+)\s+(.+)$').firstMatch(raw);
    if (space != null) {
      return XtVersionReply(
        raw: raw,
        name: space.group(1)!,
        version: space.group(2)!.trim(),
      );
    }
    return XtVersionReply(raw: raw, name: raw);
  }

  static XtgettcapReply _parseXtgettcap({
    required bool found,
    required String body,
  }) {
    final caps = <String, String>{};
    for (final entry in body.split(';')) {
      if (entry.isEmpty) continue;
      final eq = entry.indexOf('=');
      if (eq >= 0) {
        final key = _decodeHexUtf8(entry.substring(0, eq));
        final val = _decodeHexUtf8(entry.substring(eq + 1));
        if (key != null && val != null) caps[key] = val;
      } else {
        final key = _decodeHexUtf8(entry);
        if (key != null) caps[key] = '';
      }
    }
    return XtgettcapReply(found: found, capabilities: caps);
  }

  static Osc99Reply? _parseOsc99(String body) {
    final semi = body.indexOf(';');
    if (semi < 0) return null;
    final meta = body.substring(0, semi);
    if (!meta.split(':').contains('p=?')) return null;
    final caps = <String, List<String>>{};
    for (final field in body.substring(semi + 1).split(':')) {
      final eq = field.indexOf('=');
      if (eq <= 0) continue;
      caps[field.substring(0, eq)] = List<String>.unmodifiable(
        field.substring(eq + 1).split(',').where((v) => v.isNotEmpty),
      );
    }
    return Osc99Reply(raw: body, capabilities: caps);
  }

  static Osc22Reply? _parseOsc22(String body) {
    if (body.isEmpty) return null;
    final result = <bool>[];
    for (final field in body.split(',')) {
      if (field == '1') {
        result.add(true);
      } else if (field == '0') {
        result.add(false);
      } else {
        return null;
      }
    }
    return Osc22Reply(result);
  }

  static Osc7771Reply? _parseOsc7771(String body) {
    if (body == '!') return Osc7771Reply(const []);
    if (!body.startsWith('!;')) return null;
    final results = <int?>[];
    for (final field in body.substring(2).split(';')) {
      if (field.isEmpty) {
        results.add(null);
      } else {
        final cp = int.tryParse(field);
        if (cp == null) return null;
        results.add(cp);
      }
    }
    return Osc7771Reply(results);
  }

  static String? _decodeHexUtf8(String hex) {
    if (hex.isEmpty) return '';
    if (hex.length.isOdd) return null;
    final bytes = Uint8List(hex.length ~/ 2);
    for (var i = 0; i < hex.length; i += 2) {
      final byte = int.tryParse(hex.substring(i, i + 2), radix: 16);
      if (byte == null) return null;
      bytes[i ~/ 2] = byte;
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}

/// Reassembles chunked OSC 5522 clipboard read & paste-announcement streams.
class Osc5522Assembler {
  static const int maxPayloadBytes = 2 * 1024 * 1024;

  final List<_MimeChunkBuffer> _items = [];
  String? _password;
  int _totalBytes = 0;
  bool _overflowed = false;

  void reset() {
    _items.clear();
    _password = null;
    _totalBytes = 0;
    _overflowed = false;
  }

  void consume(String body, void Function(TerminalEvent) emit) {
    final semi = body.indexOf(';');
    final meta = semi >= 0 ? body.substring(0, semi) : body;
    final payload = semi >= 0 ? body.substring(semi + 1) : '';
    final fields = <String, String>{};
    for (final part in meta.split(':')) {
      final eq = part.indexOf('=');
      if (eq > 0) fields[part.substring(0, eq)] = part.substring(eq + 1);
    }
    if (fields['type'] != 'read') return;
    final status = fields['status'];
    if (status == null) return;
    final pw = _decodeBase64Utf8(fields['pw']);

    switch (status) {
      case 'OK':
        reset();
        _password = pw;
      case 'DATA':
        _password ??= pw;
        final mime = _decodeBase64Utf8(fields['mime']);
        final chunk = mime == null ? null : _decodeBase64Bytes(payload);
        if (mime == null || chunk == null) return;
        if (_overflowed || _totalBytes + chunk.length > maxPayloadBytes) {
          _overflowed = true;
          return;
        }
        _totalBytes += chunk.length;
        final existing = _items.where((e) => e.mime == mime).firstOrNull;
        if (existing != null) {
          existing.builder.add(chunk);
        } else {
          _items.add(
            _MimeChunkBuffer(mime, BytesBuilder(copy: false)..add(chunk)),
          );
        }
      case 'DONE':
        final finalPw = pw ?? _password;
        if (_overflowed) {
          final firstMime = _items.isNotEmpty ? _items.first.mime : '';
          reset();
          emit(
            Osc5522DataEvent(
              mimeType: firstMime,
              bytes: Uint8List(0),
              password: finalPw,
              errorStatus: 'EFBIG',
            ),
          );
          return;
        }
        final items = List<_MimeChunkBuffer>.of(_items);
        reset();
        if (items.length == 1 &&
            items.first.mime == '.' &&
            finalPw != null &&
            finalPw.isNotEmpty) {
          final listing = utf8.decode(
            items.first.builder.takeBytes(),
            allowMalformed: true,
          );
          final types = listing
              .split(RegExp(r'\s+'))
              .where((t) => t.isNotEmpty)
              .toList();
          emit(Osc5522PasteEvent(mimeTypes: types, password: finalPw));
          return;
        }
        for (final item in items) {
          emit(
            Osc5522DataEvent(
              mimeType: item.mime,
              bytes: item.builder.takeBytes(),
              password: finalPw,
            ),
          );
        }
      default:
        final finalPw = pw ?? _password;
        reset();
        emit(
          Osc5522DataEvent(
            mimeType: '',
            bytes: Uint8List(0),
            password: finalPw,
            errorStatus: status,
          ),
        );
    }
  }

  static String? _decodeBase64Utf8(String? encoded) {
    if (encoded == null) return null;
    final bytes = _decodeBase64Bytes(encoded);
    return bytes == null ? null : utf8.decode(bytes, allowMalformed: true);
  }

  static Uint8List? _decodeBase64Bytes(String encoded) {
    if (encoded.isEmpty) return Uint8List(0);
    try {
      return base64Decode(encoded);
    } on FormatException {
      // Ignore malformed base64 chunks rather than crashing input parsing.
      return null;
    }
  }
}

class _MimeChunkBuffer {
  final String mime;
  final BytesBuilder builder;
  _MimeChunkBuffer(this.mime, this.builder);
}
