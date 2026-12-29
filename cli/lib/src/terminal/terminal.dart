import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:glue/src/terminal/capabilities.dart';
import 'package:glue/src/terminal/protocol_parser.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:meta/meta.dart';

export 'package:glue/src/terminal/capabilities.dart'
    show CursorShape, TerminalThemeScheme;
export 'package:glue/src/terminal/protocol_parser.dart'
    show
        ColorSchemeEvent,
        DecrqmReply,
        FocusEvent,
        KittyGraphicsReply,
        KittyKeyboardReply,
        Osc22Reply,
        Osc5522DataEvent,
        Osc5522PasteEvent,
        Osc7771Reply,
        Osc99Reply,
        PixelResizeEvent,
        PrimaryDeviceAttributesReply,
        ProtocolReplyEvent,
        XtVersionReply,
        XtgettcapReply;

// ---------------------------------------------------------------------------
// Event types
// ---------------------------------------------------------------------------

/// Enumerates known special keys parsed from terminal input.
enum Key {
  escape,
  enter,
  backspace,
  tab,
  shiftTab,
  up,
  down,
  left,
  right,
  home,
  end,
  pageUp,
  pageDown,
  delete,
  ctrlA,
  ctrlC,
  ctrlD,
  ctrlE,
  ctrlK,
  ctrlL,
  ctrlU,
  ctrlW,

  /// Ctrl+Shift+C — distinct from [ctrlC] because Ctrl+C must keep
  /// cancelling in-flight work. Modern terminals emit this through the
  /// modifyOtherKeys / Kitty CSI-u protocols (raw byte 3 carries no
  /// modifier info, so it would otherwise be indistinguishable).
  ctrlShiftC,

  unknown,
}

/// Base class for all terminal input events.
///
/// Kept `abstract` rather than `sealed` so extended protocol events can be
/// introduced before downstream switch sites handle them explicitly.
abstract class TerminalEvent {}

/// A recognised special-key press.
class KeyEvent extends TerminalEvent {
  final Key key;
  final bool ctrl;
  final bool alt;
  final bool shift;
  final int? charCode;
  KeyEvent(
    this.key, {
    this.ctrl = false,
    this.alt = false,
    this.shift = false,
    this.charCode,
  });

  @override
  String toString() =>
      'KeyEvent($key${ctrl ? ', ctrl' : ''}${alt ? ', alt' : ''}${shift ? ', shift' : ''})';
}

/// A printable character (may be multi-byte UTF-8).
class CharEvent extends TerminalEvent {
  final String char;
  final bool alt;
  CharEvent(this.char, {this.alt = false});

  @override
  String toString() => 'CharEvent($char${alt ? ', alt' : ''})';
}

/// The terminal was resized.
class ResizeEvent extends TerminalEvent {
  final int cols;
  final int rows;
  ResizeEvent(this.cols, this.rows);

  @override
  String toString() => 'ResizeEvent(${cols}x$rows)';
}

/// A mouse event (if mouse reporting is enabled).
///
/// The SGR `button` byte encodes a lot at once: low bits hold the button
/// number (or wheel direction), bits 2–4 hold the Shift/Alt/Ctrl modifier
/// state, bit 5 marks motion reports (drag events emitted by `?1002`),
/// and bit 6 distinguishes wheel events. Convenience getters expose these
/// without forcing every caller to do the bit twiddling.
class MouseEvent extends TerminalEvent {
  final int x;
  final int y;
  final int button;
  final bool isDown;
  MouseEvent(this.x, this.y, this.button, {this.isDown = true});

  /// Whether this is a scroll-wheel event (up or down).
  bool get isScroll => (button & 64) != 0;

  /// Whether the scroll direction is upward. Only meaningful when [isScroll] is true.
  bool get isScrollUp => isScroll && (button & 1) == 0;

  /// Whether this report is a motion (drag) event under `?1002`/`?1003`.
  /// When true, [isDown] also reads true on most terminals — the motion bit
  /// fires while a button is held.
  bool get isMotion => (button & 32) != 0;

  /// SGR modifier bits.
  bool get shift => (button & 4) != 0;
  bool get alt => (button & 8) != 0;
  bool get ctrl => (button & 16) != 0;

  /// Button number with modifier/motion/wheel bits stripped.
  /// 0 = left, 1 = middle, 2 = right, 3 = release-untracked.
  int get buttonNumber => button & 0x03;

  @override
  String toString() =>
      'MouseEvent($x, $y, button=$button, isDown=$isDown${isMotion ? ', motion' : ''}${shift ? ', shift' : ''}${alt ? ', alt' : ''}${ctrl ? ', ctrl' : ''})';
}

/// Bracketed paste content from the terminal.
class PasteEvent extends TerminalEvent {
  final String content;
  PasteEvent(this.content);

  @override
  String toString() => 'PasteEvent(${content.length} chars)';
}

// ---------------------------------------------------------------------------
// ANSI styles
// ---------------------------------------------------------------------------

/// A pair of ANSI escape sequences that bracket styled text.
class AnsiStyle {
  final String open;
  final String close;
  const AnsiStyle(this.open, this.close);

  static const bold = AnsiStyle('\x1b[1m', '\x1b[22m');
  static const dim = AnsiStyle('\x1b[2m', '\x1b[22m');
  static const italic = AnsiStyle('\x1b[3m', '\x1b[23m');
  static const underline = AnsiStyle('\x1b[4m', '\x1b[24m');
  static const inverse = AnsiStyle('\x1b[7m', '\x1b[27m');
  static const red = AnsiStyle('\x1b[31m', '\x1b[39m');
  static const green = AnsiStyle('\x1b[32m', '\x1b[39m');
  static const yellow = AnsiStyle('\x1b[33m', '\x1b[39m');
  static const blue = AnsiStyle('\x1b[34m', '\x1b[39m');
  static const magenta = AnsiStyle('\x1b[35m', '\x1b[39m');
  static const cyan = AnsiStyle('\x1b[36m', '\x1b[39m');
  static const gray = AnsiStyle('\x1b[90m', '\x1b[39m');
}

// ---------------------------------------------------------------------------
// Terminal controller
// ---------------------------------------------------------------------------

/// Low-level terminal controller.
///
/// Takes over raw stdin/stdout, parses byte sequences into semantic
/// [TerminalEvent]s, and exposes ANSI helpers for cursor movement, styling,
/// and screen management.
class Terminal {
  final _inputController = StreamController<TerminalEvent>.broadcast();
  StreamSubscription<List<int>>? _stdinSub;
  StreamSubscription<ProcessSignal>? _sigwinchSub;
  bool _isRaw = false;
  List<int> _pending = [];
  Timer? _escTimer;
  bool _inPaste = false;
  List<int> _pasteBytes = [];
  StringBuffer? _frameBuffer;
  final ProtocolInputParser _protocolParser = ProtocolInputParser();
  final List<String> _disableOnRestore = [];
  bool _cursorShapeModified = false;
  bool _pointerShapeModified = false;

  /// Stream of parsed terminal input events.
  Stream<TerminalEvent> get events => _inputController.stream;

  /// Current terminal width in columns.
  ///
  /// Falls back to `$COLUMNS` (then `80`) when a PTY reports `0×0` or has not
  /// yet received `TIOCSWINSZ` (common on Linux/Docker/SSH/tmux startup).
  int get columns {
    try {
      final cols = stdout.terminalColumns;
      if (cols > 0) return cols;
    } on StdoutException {
      // Unsized PTY — fall back below.
    }
    final envCols = int.tryParse(Environment.detect().vars['COLUMNS'] ?? '');
    return (envCols != null && envCols > 0) ? envCols : 80;
  }

  /// Current terminal height in rows.
  ///
  /// Falls back to `$LINES` (then `24`) when a PTY reports `0×0` or has not
  /// yet received `TIOCSWINSZ`.
  int get rows {
    try {
      final lines = stdout.terminalLines;
      if (lines > 0) return lines;
    } on StdoutException {
      // Unsized PTY — fall back below.
    }
    final envLines = int.tryParse(Environment.detect().vars['LINES'] ?? '');
    return (envLines != null && envLines > 0) ? envLines : 24;
  }

  /// Whether the terminal is currently in raw mode.
  bool get isRaw => _isRaw;

  /// Guard all adds to [_inputController] against post-close calls.
  void _emit(TerminalEvent event) {
    if (!_inputController.isClosed) _inputController.add(event);
  }

  // ── Raw mode ────────────────────────────────────────────────────────────

  /// Enters raw mode — the terminal now owns every byte from stdin.
  void enableRawMode() {
    if (_isRaw) return;
    stdin.echoMode = false;
    stdin.lineMode = false;
    _isRaw = true;

    // Enable bracketed paste mode so we can distinguish pasted text.
    stdout.write('\x1b[?2004h');

    _stdinSub = stdin.listen(_parseInput);

    _sigwinchSub = ProcessSignal.sigwinch.watch().listen((_) {
      _emit(ResizeEvent(columns, rows));
    });
  }

  /// Restores normal terminal mode and disables any active progressive modes.
  void disableRawMode() {
    if (!_isRaw) return;
    restoreProgressiveModes();
    // Disable bracketed paste mode before restoring terminal.
    stdout.write('\x1b[?2004l');
    stdin.echoMode = true;
    stdin.lineMode = true;
    _isRaw = false;
    _inPaste = false;
    _pasteBytes = [];
    _protocolParser.reset();
    _stdinSub?.cancel();
    _sigwinchSub?.cancel();
  }

  /// Disables any active progressive modes in LIFO order and restores
  /// cursor and pointer shapes.
  @visibleForTesting
  void restoreProgressiveModes() {
    while (_disableOnRestore.isNotEmpty) {
      write(_disableOnRestore.removeLast());
    }
    if (_cursorShapeModified) setCursorShape(CursorShape.defaultShape);
    if (_pointerShapeModified) setPointerShape('');
  }

  /// Releases all resources.
  void dispose() {
    _escTimer?.cancel();
    disableRawMode();
    _inputController.close();
  }

  // ── Input parsing ───────────────────────────────────────────────────────

  /// Feeds raw input bytes directly into the parser (for unit tests).
  @visibleForTesting
  void feedInputBytes(List<int> bytes) => _parseInput(bytes);

  /// Feeds a UTF-8 encoded string directly into the parser (for unit tests).
  @visibleForTesting
  void feedInput(String input) => _parseInput(utf8.encode(input));

  void _parseInput(List<int> bytes) {
    _escTimer?.cancel();
    _escTimer = null;
    final data = [..._pending, ...bytes];
    _pending = [];
    var i = 0;

    // If we're inside a bracketed paste, accumulate bytes until the
    // closing marker ESC[201~ arrives.
    if (_inPaste) {
      i = _accumulatePaste(data, 0);
      if (_inPaste) {
        // Still pasting — entire chunk consumed; wait for more.
        return;
      }
      // Paste ended; fall through to parse any remaining bytes.
    }

    while (i < data.length) {
      if (data[i] == 0x1b) {
        // If ESC is last byte, it might be start of a sequence — buffer
        // it briefly. If no follow-up arrives within 50ms, emit as
        // standalone Escape.
        if (i + 1 >= data.length) {
          _pending = data.sublist(i);
          _escTimer = Timer(const Duration(milliseconds: 50), () {
            if (_pending.isNotEmpty && _pending[0] == 0x1b) {
              _pending = _pending.sublist(1);
              _emit(KeyEvent(Key.escape));
              if (_pending.isNotEmpty) _parseInput([]);
            }
          });
          return;
        }
        if (data[i + 1] == 0x5b) {
          final csi = ProtocolInputParser.parseCsiSafe(data, i + 2);
          if (!csi.complete) {
            _pending = data.sublist(i);
            return;
          }
          if (csi.startPaste) {
            _inPaste = true;
            _pasteBytes = [];
            i = _accumulatePaste(data, csi.next);
            if (_inPaste) return;
            continue;
          }
          if (csi.event != null) _emit(csi.event!);
          i = csi.next;
          continue;
        }
        // OSC (`]`), DCS (`P`), or APC (`_`) sequence
        if (data[i + 1] == 0x5d || data[i + 1] == 0x50 || data[i + 1] == 0x5f) {
          final next = _protocolParser.tryConsumeStringSequence(data, i, _emit);
          if (next == null) {
            _pending = data.sublist(i);
            return;
          }
          i = next;
          continue;
        }
        // ESC + CR (0x0d) = Shift+Enter (iTerm2 encoding)
        if (data[i + 1] == 0x0d) {
          _emit(KeyEvent(Key.enter, shift: true));
          i += 2;
          continue;
        }
        // ESC + LF (0x0a) = Shift+Enter (alternate iTerm2 encoding)
        if (data[i + 1] == 0x0a) {
          _emit(KeyEvent(Key.enter, shift: true));
          i += 2;
          continue;
        }
        // ESC + 0x7f = Alt+Backspace
        if (data[i + 1] == 0x7f) {
          _emit(KeyEvent(Key.backspace, alt: true));
          i += 2;
          continue;
        }
        // ESC + printable byte = Alt+char (e.g. Alt+f, Alt+b)
        if (data[i + 1] >= 0x20 && data[i + 1] < 0x7f) {
          _emit(CharEvent(String.fromCharCode(data[i + 1]), alt: true));
          i += 2;
          continue;
        }
        _emit(KeyEvent(Key.escape));
        i++;
      } else if (data[i] < 0x20 || data[i] == 0x7f) {
        _emit(_controlChar(data[i]));
        i++;
      } else {
        final (char, len, complete) = _decodeUtf8CharSafe(data, i);
        if (!complete) {
          _pending = data.sublist(i);
          return;
        }
        _emit(CharEvent(char));
        i += len;
      }
    }
  }

  /// Accumulate paste bytes starting at [start] in [data].
  /// Scans for the closing marker ESC[201~ and emits a PasteEvent when found.
  /// Returns the index after the consumed bytes.
  int _accumulatePaste(List<int> data, int start) {
    // Closing marker: ESC [ 2 0 1 ~ = [0x1b, 0x5b, 0x32, 0x30, 0x31, 0x7e]
    const marker = [0x1b, 0x5b, 0x32, 0x30, 0x31, 0x7e];
    for (var i = start; i < data.length; i++) {
      if (data[i] == 0x1b && i + marker.length <= data.length) {
        var found = true;
        for (var j = 0; j < marker.length; j++) {
          if (data[i + j] != marker[j]) {
            found = false;
            break;
          }
        }
        if (found) {
          // End of paste — emit everything accumulated so far.
          _pasteBytes.addAll(data.sublist(start, i));
          final content = utf8.decode(_pasteBytes, allowMalformed: true);
          _inPaste = false;
          _pasteBytes = [];
          _emit(PasteEvent(content));
          return i + marker.length;
        }
      }
      // If we might be at the start of an incomplete marker at the end
      // of data, buffer remaining bytes.
      if (data[i] == 0x1b && i + marker.length > data.length) {
        _pasteBytes.addAll(data.sublist(start, i));
        _pending = data.sublist(i);
        return data.length;
      }
    }
    // No marker found — accumulate everything.
    _pasteBytes.addAll(data.sublist(start));
    return data.length;
  }

  KeyEvent _controlChar(int byte) => switch (byte) {
    0x01 => KeyEvent(Key.ctrlA),
    0x03 => KeyEvent(Key.ctrlC, ctrl: true),
    0x04 => KeyEvent(Key.ctrlD, ctrl: true),
    0x05 => KeyEvent(Key.ctrlE),
    0x0a => KeyEvent(Key.enter), // LF — some terminals send this instead of CR
    0x0b => KeyEvent(Key.ctrlK, ctrl: true),
    0x0c => KeyEvent(Key.ctrlL, ctrl: true),
    0x0d => KeyEvent(Key.enter),
    0x09 => KeyEvent(Key.tab),
    0x15 => KeyEvent(Key.ctrlU, ctrl: true),
    0x17 => KeyEvent(Key.ctrlW, ctrl: true),
    0x7f => KeyEvent(Key.backspace),
    _ => KeyEvent(Key.unknown, ctrl: true, charCode: byte),
  };

  /// Decode a single UTF-8 character starting at [offset].
  /// Returns (character, bytesConsumed, complete). If [complete] is false,
  /// there aren't enough bytes yet and the caller should buffer.
  (String, int, bool) _decodeUtf8CharSafe(List<int> bytes, int offset) {
    final first = bytes[offset];
    int len;
    if (first < 0x80) {
      len = 1;
    } else if (first < 0xe0) {
      len = 2;
    } else if (first < 0xf0) {
      len = 3;
    } else {
      len = 4;
    }

    if (offset + len > bytes.length) {
      return ('', 0, false);
    }

    final charBytes = bytes.sublist(offset, offset + len);
    final decoded = utf8.decode(charBytes, allowMalformed: true);
    return (decoded, len, true);
  }

  // ── ANSI output helpers ─────────────────────────────────────────────────

  /// Low-level output sink. Overridden by tests that inspect atomic flushes.
  void writeRaw(String s) => stdout.write(s);

  /// Writes raw text to stdout (or appends to the active atomic frame buffer
  /// when inside [beginFrame]/[endFrame] / [frame]).
  void write(String s) {
    final buf = _frameBuffer;
    if (buf != null) {
      buf.write(s);
    } else {
      writeRaw(s);
    }
  }

  /// Begins a buffered, DEC-2026 synchronized frame (`CSI ? 2026 h`).
  ///
  /// All subsequent [write] calls accumulate in memory until [endFrame]
  /// flushes the entire frame in a single atomic `stdout.write` call so the
  /// terminal never rasterizes mid-frame cursor moves or line clears.
  void beginFrame() {
    if (_frameBuffer != null) return;
    _frameBuffer = StringBuffer('\x1b[?2026h');
  }

  /// Closes the synchronized frame (`CSI ? 2026 l`) and flushes it atomically.
  void endFrame() {
    final buf = _frameBuffer;
    if (buf == null) return;
    buf.write('\x1b[?2026l');
    _frameBuffer = null;
    write(buf.toString());
  }

  /// Runs [paint] inside a guaranteed [beginFrame]/[endFrame] pair.
  void frame(void Function() paint) {
    beginFrame();
    try {
      paint();
    } finally {
      endFrame();
    }
  }

  /// Moves the cursor to (1-indexed) [row], [col].
  void moveTo(int row, int col) => write('\x1b[$row;${col}H');

  /// Clears the entire screen.
  void clearScreen() => write('\x1b[2J');

  /// Clears the current line.
  void clearLine() => write('\x1b[2K');

  /// Hides the cursor.
  void hideCursor() => write('\x1b[?25l');

  /// Shows the cursor.
  void showCursor() => write('\x1b[?25h');

  /// Saves the cursor position (DEC private).
  void saveCursor() => write('\x1b7');

  /// Restores the cursor position (DEC private).
  void restoreCursor() => write('\x1b8');

  /// Enters the alternate screen buffer.
  void enableAltScreen() => write('\x1b[?1049h');

  /// Leaves the alternate screen buffer.
  void disableAltScreen() => write('\x1b[?1049l');

  /// Enables mouse reporting: X10 button-press + SGR coordinates +
  /// `?1002` button-event tracking (motion while a button is held).
  ///
  /// `?1002` is required for drag-to-select. It does *not* enable
  /// arbitrary hover motion (that would be `?1003`, which floods Terminal.app
  /// and tmux). Shift-drag is generally passed through by terminals as a
  /// native-selection escape hatch even with capture on, but consumers must
  /// also explicitly ignore Shift-modified motion events.
  void enableMouse() => write('\x1b[?1000h\x1b[?1002h\x1b[?1006h');

  /// Disables mouse reporting (clear every mode `enableMouse` set).
  void disableMouse() => write('\x1b[?1000l\x1b[?1002l\x1b[?1006l');

  /// Sets the hardware scroll region to rows [top] through [bottom] (1-indexed).
  void setScrollRegion(int top, int bottom) => write('\x1b[$top;${bottom}r');

  /// Resets the scroll region to the full terminal height.
  void resetScrollRegion() => write('\x1b[r');

  /// Writes [text] wrapped in the given ANSI [style].
  void writeStyled(String text, {AnsiStyle? style}) {
    if (style != null) {
      write('${style.open}$text${style.close}');
    } else {
      write(text);
    }
  }

  // ── Progressive terminal protocol modes & capability probing ────────────

  void _enableMode(String enableSeq, String disableSeq) {
    if (_disableOnRestore.contains(disableSeq)) return;
    _disableOnRestore.add(disableSeq);
    write(enableSeq);
  }

  void _disableMode(String disableSeq) {
    if (!_disableOnRestore.remove(disableSeq)) return;
    write(disableSeq);
  }

  /// Pushes Kitty keyboard disambiguation flags (`CSI > 1 u`).
  void enableKittyKeyboard() => _enableMode('\x1b[>1u', '\x1b[<u');

  /// Pops Kitty keyboard flags (`CSI < u`).
  void disableKittyKeyboard() => _disableMode('\x1b[<u');

  /// Enables terminal window focus reporting (`CSI ? 1004 h`).
  void enableFocusReporting() => _enableMode('\x1b[?1004h', '\x1b[?1004l');

  /// Disables terminal window focus reporting (`CSI ? 1004 l`).
  void disableFocusReporting() => _disableMode('\x1b[?1004l');

  /// Enables in-band pixel resize notifications (`CSI ? 2048 h`).
  void enableInBandResize() => _enableMode('\x1b[?2048h', '\x1b[?2048l');

  /// Disables in-band pixel resize notifications (`CSI ? 2048 l`).
  void disableInBandResize() => _disableMode('\x1b[?2048l');

  /// Enables terminal color scheme change reporting (`CSI ? 2031 h`).
  void enableColorSchemeReporting() =>
      _enableMode('\x1b[?2031h', '\x1b[?2031l');

  /// Disables terminal color scheme change reporting (`CSI ? 2031 l`).
  void disableColorSchemeReporting() => _disableMode('\x1b[?2031l');

  /// Enables Kitty Mode 5522 paste announcements (`CSI ? 5522 h`).
  void enableKittyPasteEvents() => _enableMode('\x1b[?5522h', '\x1b[?5522l');

  /// Disables Kitty Mode 5522 paste announcements (`CSI ? 5522 l`).
  void disableKittyPasteEvents() => _disableMode('\x1b[?5522l');

  /// Sets the terminal cursor shape via DECSCUSR.
  void setCursorShape(CursorShape shape) {
    _cursorShapeModified = shape != CursorShape.defaultShape;
    write(shape.decscusrSequence);
  }

  /// Sets the Kitty mouse pointer shape (`OSC 22 ; <shape> ST`).
  ///
  /// Passing an empty string resets to the terminal default.
  void setPointerShape(String shape) {
    final clean = shape.replaceAll(RegExp(r'[\x00-\x1f\x7f;]'), '');
    _pointerShapeModified = clean.isNotEmpty;
    write('\x1b]22;$clean\x1b\\');
  }

  /// Requests [mimeType] from the terminal clipboard via OSC 5522.
  ///
  /// Sends both `name=<b64>` and `pw=<b64>` as required by Helge Terminal.
  void requestOsc5522Read({
    required String mimeType,
    required String password,
    String clientName = 'glue',
  }) {
    final encodedName = base64Encode(utf8.encode(clientName));
    final encodedMime = base64Encode(utf8.encode(mimeType));
    final pwPart = password.isNotEmpty
        ? ':pw=${base64Encode(utf8.encode(password))}'
        : '';
    write('\x1b]5522;type=read:name=$encodedName$pwPart;$encodedMime\x1b\\');
  }

  /// Sends a single batched capability probe fenced by `DA1` and awaits replies.
  ///
  /// In non-raw, dumb, or headless/test terminals where no `DA1` reply arrives,
  /// times out cleanly after [timeout] and returns the environment baseline.
  Future<TerminalCapabilities> probeCapabilities({
    Duration timeout = const Duration(milliseconds: 80),
    Map<String, String>? environment,
    List<int> checkCodePoints = TerminalCapabilityProbe.defaultProbeCodePoints,
  }) async {
    final env = environment ?? Environment.detect().vars;
    final baseline = TerminalCapabilities.fromEnvironment(env);

    if (_inputController.isClosed || env['TERM'] == 'dumb') {
      return baseline;
    }

    final parser = TerminalCapabilityProbeParser(
      baseline: baseline,
      queriedCodePoints: checkCodePoints,
    );
    final completer = Completer<TerminalCapabilities>();
    Timer? timer;
    final sub = events.listen(
      (event) {
        parser.addEvent(event);
        if (parser.isComplete && !completer.isCompleted) {
          completer.complete(parser.finalize());
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete(parser.finalize());
        }
      },
    );

    try {
      timer = Timer(timeout, () {
        if (!completer.isCompleted) {
          completer.complete(parser.finalize());
        }
      });
      write(
        TerminalCapabilityProbe.buildProbeSequence(
          checkCodePoints: checkCodePoints,
        ),
      );
      return await completer.future;
    } finally {
      timer?.cancel();
      await sub.cancel();
    }
  }
}
