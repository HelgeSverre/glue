import 'package:glue/src/terminal/terminal.dart';

/// Reported terminal color scheme (`CSI ? 997 ; 1/2 n`).
enum TerminalThemeScheme { dark, light }

/// Best available inline graphics protocol supported by the active terminal.
enum TerminalGraphicsProtocol {
  none,
  kittyPlaceholders,
  kittyDirect,
  iterm2,
  sixel,
}

/// Cursor appearance controlled via DECSCUSR (`CSI Ps SP q`).
enum CursorShape {
  defaultShape('\x1b[0 q'),
  steadyBlock('\x1b[2 q'),
  steadyBar('\x1b[6 q');

  const CursorShape(this.decscusrSequence);
  final String decscusrSequence;
}

/// Immutable snapshot of detected terminal capabilities.
class TerminalCapabilities {
  final String? terminalName;
  final String? terminalVersion;
  final bool probed;
  final bool trueColor;
  final bool kittyGraphics;
  final bool kittyPlaceholders;
  final bool iterm2Images;
  final bool iterm2Downloads;
  final bool sixel;
  final bool kittyKeyboard;
  final bool syncOutput;
  final bool inBandResize;
  final bool colorSchemeReporting;
  final bool kittyPasteEvents;
  final bool osc99Notifications;
  final bool osc99Close;
  final bool osc52Clipboard;
  final bool osc8Hyperlinks;
  final bool decscusr;
  final bool pointerShapes;
  final bool styledUnderlines;
  final bool textSizing;
  final TerminalThemeScheme? themeScheme;
  final int? cellPixelWidth;
  final int? cellPixelHeight;
  final Map<int, bool> glyphCoverage;

  const TerminalCapabilities({
    this.terminalName,
    this.terminalVersion,
    this.probed = false,
    this.trueColor = false,
    this.kittyGraphics = false,
    this.kittyPlaceholders = false,
    this.iterm2Images = false,
    this.iterm2Downloads = false,
    this.sixel = false,
    this.kittyKeyboard = false,
    this.syncOutput = false,
    this.inBandResize = false,
    this.colorSchemeReporting = false,
    this.kittyPasteEvents = false,
    this.osc99Notifications = false,
    this.osc99Close = false,
    this.osc52Clipboard = false,
    this.osc8Hyperlinks = false,
    this.decscusr = false,
    this.pointerShapes = false,
    this.styledUnderlines = false,
    this.textSizing = false,
    this.themeScheme,
    this.cellPixelWidth,
    this.cellPixelHeight,
    this.glyphCoverage = const {},
  });

  /// Conservative baseline inferred from environment variables.
  ///
  /// Active input protocols stay `false` until confirmed by runtime probing.
  factory TerminalCapabilities.fromEnvironment(Map<String, String> env) {
    final term = (env['TERM'] ?? '').trim();
    final lowerTerm = term.toLowerCase();
    if (lowerTerm == 'dumb') return const TerminalCapabilities();

    final colorTerm = (env['COLORTERM'] ?? '').trim().toLowerCase();
    final termProgram = (env['TERM_PROGRAM'] ?? '').trim();
    final termProgramVersion = (env['TERM_PROGRAM_VERSION'] ?? '').trim();
    final inMultiplexer =
        env.containsKey('TMUX') ||
        env.containsKey('STY') ||
        lowerTerm.startsWith('screen') ||
        lowerTerm.startsWith('tmux');

    final name = termProgram.isNotEmpty
        ? termProgram
        : (env.containsKey('KITTY_WINDOW_ID') || lowerTerm == 'xterm-kitty')
        ? 'kitty'
        : (env.containsKey('GHOSTTY_RESOURCES_DIR') ||
              lowerTerm == 'xterm-ghostty')
        ? 'ghostty'
        : env.containsKey('WEZTERM_EXECUTABLE')
        ? 'WezTerm'
        : env.containsKey('ITERM_SESSION_ID')
        ? 'iTerm2'
        : null;
    final version = termProgramVersion.isNotEmpty ? termProgramVersion : null;

    final id = TerminalCapabilities(
      terminalName: name,
      terminalVersion: version,
    );
    final isApple = name?.toLowerCase() == 'apple_terminal';
    final isModern = id._isModern;
    final kittyGfx = !inMultiplexer && id._supportsKittyProtocol;

    return TerminalCapabilities(
      terminalName: name,
      terminalVersion: version,
      probed: false,
      trueColor: colorTerm == 'truecolor' || colorTerm == '24bit' || isModern,
      kittyGraphics: kittyGfx,
      kittyPlaceholders: kittyGfx && id._supportsKittyProtocol,
      iterm2Images: !inMultiplexer && id._supportsIterm2Protocol,
      iterm2Downloads: !inMultiplexer && id._supportsIterm2Protocol,
      syncOutput: isModern,
      osc52Clipboard: isModern,
      osc8Hyperlinks: !isApple && (term.isNotEmpty || isModern),
      decscusr: isModern || (term.isNotEmpty && lowerTerm != 'linux'),
      styledUnderlines: isModern,
      textSizing:
          !inMultiplexer && (id.isHelgeTerminal || id.isKittyAtLeast(0, 40)),
    );
  }

  bool get isHelgeTerminal {
    final lower = terminalName?.toLowerCase();
    return lower == 'helgeterminal' ||
        lower == 'helge-terminal' ||
        lower == 'helge terminal';
  }

  bool get isKitty => terminalName?.toLowerCase() == 'kitty';
  bool get isGhostty => terminalName?.toLowerCase() == 'ghostty';
  bool get isWezTerm => terminalName?.toLowerCase() == 'wezterm';

  bool get isIterm2 {
    final lower = terminalName?.toLowerCase();
    return lower == 'iterm2' || lower == 'iterm.app';
  }

  bool get _supportsKittyProtocol =>
      isHelgeTerminal || isKitty || isGhostty || isWezTerm;
  bool get _supportsIterm2Protocol => isHelgeTerminal || isIterm2 || isWezTerm;
  bool get _isModern => _supportsKittyProtocol || isIterm2;

  /// Whether the terminal is Kitty at or above `[major].[minor]`.
  bool isKittyAtLeast(int major, int minor) {
    if (!isKitty || terminalVersion == null) return false;
    final match = RegExp(r'^(\d+)\.(\d+)').firstMatch(terminalVersion!.trim());
    if (match == null) return false;
    final curMajor = int.tryParse(match.group(1)!) ?? 0;
    final curMinor = int.tryParse(match.group(2)!) ?? 0;
    return curMajor > major || (curMajor == major && curMinor >= minor);
  }

  /// Selects the highest-fidelity inline graphics protocol available.
  TerminalGraphicsProtocol get bestGraphics {
    if (kittyPlaceholders) return TerminalGraphicsProtocol.kittyPlaceholders;
    if (kittyGraphics) return TerminalGraphicsProtocol.kittyDirect;
    if (iterm2Images) return TerminalGraphicsProtocol.iterm2;
    if (sixel) return TerminalGraphicsProtocol.sixel;
    return TerminalGraphicsProtocol.none;
  }

  /// Whether the terminal font covers Unicode code point [cp] (from OSC 7771).
  bool hasGlyph(int cp, {bool fallback = false}) =>
      glyphCoverage[cp] ?? fallback;

  TerminalCapabilities copyWith({
    String? terminalName,
    String? terminalVersion,
    bool? probed,
    bool? trueColor,
    bool? kittyGraphics,
    bool? kittyPlaceholders,
    bool? iterm2Images,
    bool? iterm2Downloads,
    bool? sixel,
    bool? kittyKeyboard,
    bool? syncOutput,
    bool? inBandResize,
    bool? colorSchemeReporting,
    bool? kittyPasteEvents,
    bool? osc99Notifications,
    bool? osc99Close,
    bool? osc52Clipboard,
    bool? osc8Hyperlinks,
    bool? decscusr,
    bool? pointerShapes,
    bool? styledUnderlines,
    bool? textSizing,
    TerminalThemeScheme? themeScheme,
    int? cellPixelWidth,
    int? cellPixelHeight,
    Map<int, bool>? glyphCoverage,
  }) => TerminalCapabilities(
    terminalName: terminalName ?? this.terminalName,
    terminalVersion: terminalVersion ?? this.terminalVersion,
    probed: probed ?? this.probed,
    trueColor: trueColor ?? this.trueColor,
    kittyGraphics: kittyGraphics ?? this.kittyGraphics,
    kittyPlaceholders: kittyPlaceholders ?? this.kittyPlaceholders,
    iterm2Images: iterm2Images ?? this.iterm2Images,
    iterm2Downloads: iterm2Downloads ?? this.iterm2Downloads,
    sixel: sixel ?? this.sixel,
    kittyKeyboard: kittyKeyboard ?? this.kittyKeyboard,
    syncOutput: syncOutput ?? this.syncOutput,
    inBandResize: inBandResize ?? this.inBandResize,
    colorSchemeReporting: colorSchemeReporting ?? this.colorSchemeReporting,
    kittyPasteEvents: kittyPasteEvents ?? this.kittyPasteEvents,
    osc99Notifications: osc99Notifications ?? this.osc99Notifications,
    osc99Close: osc99Close ?? this.osc99Close,
    osc52Clipboard: osc52Clipboard ?? this.osc52Clipboard,
    osc8Hyperlinks: osc8Hyperlinks ?? this.osc8Hyperlinks,
    decscusr: decscusr ?? this.decscusr,
    pointerShapes: pointerShapes ?? this.pointerShapes,
    styledUnderlines: styledUnderlines ?? this.styledUnderlines,
    textSizing: textSizing ?? this.textSizing,
    themeScheme: themeScheme ?? this.themeScheme,
    cellPixelWidth: cellPixelWidth ?? this.cellPixelWidth,
    cellPixelHeight: cellPixelHeight ?? this.cellPixelHeight,
    glyphCoverage: glyphCoverage != null
        ? Map<int, bool>.unmodifiable(glyphCoverage)
        : this.glyphCoverage,
  );

  /// Concise single-line diagnostic summary of detected capabilities.
  String toSummary() {
    final identity = terminalName != null
        ? (terminalVersion != null
              ? '$terminalName $terminalVersion'
              : terminalName!)
        : 'unknown';
    final features = <String>[
      if (!probed) 'env-only',
      'graphics=${bestGraphics.name}',
      if (kittyKeyboard) 'kittyKbd',
      if (syncOutput) 'sync',
      if (inBandResize) 'resize',
      if (themeScheme != null) 'scheme=${themeScheme!.name}',
      if (kittyPasteEvents) 'paste5522',
      if (osc99Notifications) 'osc99',
      if (osc52Clipboard) 'osc52',
      if (pointerShapes) 'pointer',
      if (styledUnderlines) 'underline',
      if (textSizing) 'textSizing',
      if (iterm2Downloads) 'downloads',
      if (cellPixelWidth != null && cellPixelHeight != null)
        'cell=${cellPixelWidth}x$cellPixelHeight',
    ];
    return '$identity (${features.join(', ')})';
  }
}

/// Builds the batched startup capability probe fenced by `DA1` (`\x1b[c`).
class TerminalCapabilityProbe {
  const TerminalCapabilityProbe._();

  /// Folder (`0xF07B`), branch (`0xE0A0`), and file (`0xF15B`) code points.
  static const List<int> defaultProbeCodePoints = [0xF07B, 0xE0A0, 0xF15B];

  /// Kitty Graphics query image ID used in [buildProbeSequence].
  static const int kittyGraphicsQueryId = 31;

  /// Concatenates all startup queries into one write, fenced by `DA1`.
  static String buildProbeSequence({
    List<int> checkCodePoints = defaultProbeCodePoints,
  }) {
    final glyphs = checkCodePoints.isNotEmpty
        ? '\x1b]7771;?;${checkCodePoints.join(';')}\x1b\\'
        : '';
    return '\x1b[>q'
        '\x1b_Gi=$kittyGraphicsQueryId,s=1,v=1,a=q,t=d,f=24;AAAA\x1b\\'
        '\x1b[?u'
        '\x1b[?2026\$p\x1b[?2048\$p\x1b[?2031\$p\x1b[?5522\$p'
        '\x1b[?996n'
        '\x1b]99;p=?;\x1b\\'
        '\x1b]22;?pointer,text,default\x1b\\'
        '$glyphs'
        '\x1bP+q536d756c78;536574756c63\x1b\\'
        '\x1b[c';
  }
}

/// Accumulates protocol replies from a startup probe and merges with [baseline].
class TerminalCapabilityProbeParser {
  final TerminalCapabilities baseline;
  final List<int> _queriedCodePoints;

  bool _sawAnyReply = false;
  bool _sawDa1 = false;
  String? _probedName;
  String? _probedVersion;
  bool? _kittyGraphics;
  bool? _sixel;
  bool? _osc52;
  bool? _kittyKeyboard;
  final Map<int, bool> _decrqm = {};
  bool? _osc99;
  bool? _osc99Close;
  bool? _pointerShapes;
  bool? _styledUnderlines;
  bool _sawXtgettcapMiss = false;
  TerminalThemeScheme? _themeScheme;
  int? _cellPixelWidth;
  int? _cellPixelHeight;
  final Map<int, bool> _glyphCoverage = {};

  TerminalCapabilityProbeParser({
    this.baseline = const TerminalCapabilities(),
    List<int> queriedCodePoints =
        TerminalCapabilityProbe.defaultProbeCodePoints,
  }) : _queriedCodePoints = List<int>.unmodifiable(queriedCodePoints);

  /// Whether the terminating `DA1` fence reply has arrived.
  bool get isComplete => _sawDa1;

  /// Consumes a parsed [TerminalEvent] from the terminal stream.
  void addEvent(TerminalEvent event) {
    switch (event) {
      case XtVersionReply(:final name, :final version):
        _sawAnyReply = true;
        if (name.isNotEmpty) _probedName = name;
        if (version != null && version.isNotEmpty) _probedVersion = version;
      case PrimaryDeviceAttributesReply():
        _sawAnyReply = true;
        _sawDa1 = true;
        _sixel = event.hasSixel;
        _osc52 = event.hasOsc52;
      case DecrqmReply(:final mode, :final isSupported, isPrivate: true):
        _sawAnyReply = true;
        _decrqm[mode] = isSupported;
      case KittyGraphicsReply(:final id, :final ok):
        if (id == null || id == TerminalCapabilityProbe.kittyGraphicsQueryId) {
          _sawAnyReply = true;
          _kittyGraphics = ok;
        }
      case KittyKeyboardReply():
        _sawAnyReply = true;
        _kittyKeyboard = true;
      case Osc99Reply(:final capabilities):
        _sawAnyReply = true;
        _osc99 = true;
        final payloads = capabilities['p'];
        if (payloads != null) {
          _osc99Close = payloads.contains('close');
        }
      case Osc22Reply(:final supported):
        _sawAnyReply = true;
        _pointerShapes = supported.any((flag) => flag);
      case Osc7771Reply(:final results):
        _sawAnyReply = true;
        for (var i = 0; i < results.length; i++) {
          final cp = results[i];
          if (cp != null) {
            _glyphCoverage[cp] = true;
          } else if (i < _queriedCodePoints.length) {
            _glyphCoverage[_queriedCodePoints[i]] = false;
          }
        }
      case XtgettcapReply(:final found, :final capabilities):
        _sawAnyReply = true;
        if (found) {
          if (capabilities.keys.any(
            (k) => k.toLowerCase() == 'smulx' || k.toLowerCase() == 'setulc',
          )) {
            _styledUnderlines = true;
          }
        } else {
          _sawXtgettcapMiss = true;
        }
      case ColorSchemeEvent(:final scheme):
        _sawAnyReply = true;
        _themeScheme = scheme;
      case PixelResizeEvent(:final cellPixelWidth, :final cellPixelHeight):
        if (cellPixelWidth != null) _cellPixelWidth = cellPixelWidth;
        if (cellPixelHeight != null) _cellPixelHeight = cellPixelHeight;
    }
  }

  /// Finalizes accumulated replies into an immutable [TerminalCapabilities].
  TerminalCapabilities finalize() {
    if (!_sawAnyReply) return baseline;

    final name = _probedName ?? baseline.terminalName;
    final version = _probedVersion ?? baseline.terminalVersion;
    final id = TerminalCapabilities(
      terminalName: name,
      terminalVersion: version,
    );
    final isModern = id._isModern;
    final kittyGfx =
        _kittyGraphics ?? (_sawDa1 ? false : baseline.kittyGraphics);

    return TerminalCapabilities(
      terminalName: name,
      terminalVersion: version,
      probed: true,
      trueColor: baseline.trueColor || isModern,
      kittyGraphics: kittyGfx,
      kittyPlaceholders: kittyGfx && id._supportsKittyProtocol,
      iterm2Images: id._supportsIterm2Protocol,
      iterm2Downloads: id._supportsIterm2Protocol,
      sixel: _sixel ?? baseline.sixel,
      kittyKeyboard:
          _kittyKeyboard ?? (_sawDa1 ? false : baseline.kittyKeyboard),
      syncOutput: _decrqm[2026] ?? baseline.syncOutput,
      inBandResize: _decrqm[2048] ?? baseline.inBandResize,
      colorSchemeReporting: _decrqm[2031] ?? baseline.colorSchemeReporting,
      kittyPasteEvents: _decrqm[5522] ?? baseline.kittyPasteEvents,
      osc99Notifications:
          _osc99 ?? (_sawDa1 ? false : baseline.osc99Notifications),
      osc99Close: _osc99Close ?? (_sawDa1 ? false : baseline.osc99Close),
      osc52Clipboard: (_osc52 ?? false) || baseline.osc52Clipboard || isModern,
      osc8Hyperlinks: baseline.osc8Hyperlinks || isModern,
      decscusr: baseline.decscusr || isModern || _sawDa1,
      pointerShapes:
          _pointerShapes ?? (_sawDa1 ? false : baseline.pointerShapes),
      styledUnderlines:
          _styledUnderlines ??
          (_sawXtgettcapMiss ? false : (baseline.styledUnderlines || isModern)),
      textSizing: id.isHelgeTerminal || id.isKittyAtLeast(0, 40),
      themeScheme: _themeScheme ?? baseline.themeScheme,
      cellPixelWidth: _cellPixelWidth ?? baseline.cellPixelWidth,
      cellPixelHeight: _cellPixelHeight ?? baseline.cellPixelHeight,
      glyphCoverage: Map<int, bool>.unmodifiable({
        ...baseline.glyphCoverage,
        ..._glyphCoverage,
      }),
    );
  }
}
