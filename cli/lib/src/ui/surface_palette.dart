import 'package:glue/src/terminal/styled.dart';

/// Adaptive dark/light 256-color surface palette for Glue's TUI chrome.
///
/// Defaults to [SurfacePalette.dark], matching Glue's exact obsidian/slate
/// 256-color codes (`234`/`237`/`236`/`238`). When the host terminal reports a
/// light background via `CSI ? 996 n` / `CSI ? 2031 h` (`ColorSchemeEvent`),
/// `App` updates [SurfacePalette.active] via [forIsDark] so every panel,
/// modal, autocomplete overlay, and status line flips seamlessly to crisp
/// light stone surfaces with zero cyan chrome or colored accent stripes.
class SurfacePalette {
  const SurfacePalette({
    required this.isLight,
    required this.surfaceBg,
    required this.selectionBg,
    required this.chipBg,
    required this.borderFg,
    required this.textPrimary,
    required this.textSecondary,
    required this.textSecondarySelected,
    required this.textMuted,
    required this.textBody,
    required this.accentFg,
    required this.successFg,
    required this.warningFg,
    required this.dangerFg,
  });

  /// Whether this palette targets a light terminal background.
  final bool isLight;

  /// Primary panel/card surface fill (`bg256`).
  final int surfaceBg;

  /// Highlighted/selected row fill (`bg256`).
  final int selectionBg;

  /// Quiet badge/chip/unselected-pill fill (`bg256`).
  final int chipBg;

  /// Hairline divider and box border foreground (`fg256`).
  final int borderFg;

  /// High-contrast body/item text (`fg256`).
  final int textPrimary;

  /// Secondary metadata and sub-labels (`fg256`).
  final int textSecondary;

  /// Secondary metadata on a selected autocomplete row (`fg256`).
  final int textSecondarySelected;

  /// Quiet hints, keycap prompts, and muted dividers (`fg256`).
  final int textMuted;

  /// Prose/description body text (`fg256`).
  final int textBody;

  /// Restrained amber accent index used on light surfaces (`fg256`).
  final int accentFg;

  /// Success indicator foreground (`fg256`).
  final int successFg;

  /// Warning / high-context / diagnostic indicator foreground (`fg256`).
  final int warningFg;

  /// Error / danger indicator foreground (`fg256`).
  final int dangerFg;

  /// Default dark obsidian surface palette (matches legacy Glue dark chrome).
  static const SurfacePalette dark = SurfacePalette(
    isLight: false,
    surfaceBg: 234,
    selectionBg: 237,
    chipBg: 236,
    borderFg: 238,
    textPrimary: 252,
    textSecondary: 245,
    textSecondarySelected: 250,
    textMuted: 240,
    textBody: 248,
    accentFg: 3,
    successFg: 78,
    warningFg: 214,
    dangerFg: 203,
  );

  /// Light stone/paper surface palette for light terminal themes.
  static const SurfacePalette light = SurfacePalette(
    isLight: true,
    surfaceBg: 255,
    selectionBg: 253,
    chipBg: 254,
    borderFg: 250,
    textPrimary: 235,
    textSecondary: 241,
    textSecondarySelected: 238,
    textMuted: 245,
    textBody: 238,
    accentFg: 136,
    successFg: 28,
    warningFg: 136,
    dangerFg: 160,
  );

  /// Live active palette read by TUI panels, overlays, modals, and status bar.
  static SurfacePalette active = dark;

  /// Returns [dark] when [isDark] is true, and [light] otherwise.
  static SurfacePalette forIsDark(bool isDark) => isDark ? dark : light;

  // -- Raw ANSI escape open codes ------------------------------------------

  String get bgSurfaceCode => '\x1b[48;5;${surfaceBg}m';
  String get bgSelectionCode => '\x1b[48;5;${selectionBg}m';
  String get bgChipCode => '\x1b[48;5;${chipBg}m';
  String get fgBorderCode => '\x1b[38;5;${borderFg}m';
  String get fgSecondaryCode => '\x1b[38;5;${textSecondary}m';

  /// Bold title open code for box/tape frames (`bold.brightWhite` on dark,
  /// `bold.fg256(233)` on light).
  String get titleStyleCode =>
      isLight ? '\x1b[1m\x1b[38;5;233m' : '\x1b[1m\x1b[97m';

  // -- Semantic foreground & component helpers -----------------------------

  String fgBorder(String s) => s.styled.fg256(borderFg).toString();
  String fgPrimary(String s) => s.styled.fg256(textPrimary).toString();
  String fgSecondary(String s) => s.styled.fg256(textSecondary).toString();
  String fgSecondarySelected(String s) =>
      s.styled.fg256(textSecondarySelected).toString();
  String fgMuted(String s) => s.styled.fg256(textMuted).toString();
  String fgBody(String s) => s.styled.fg256(textBody).toString();
  String fgSuccess(String s) => s.styled.fg256(successFg).toString();
  String fgWarning(String s) => s.styled.fg256(warningFg).toString();
  String fgDanger(String s) => s.styled.fg256(dangerFg).toString();

  /// Restrained brand accent glyph (`yellow` on dark, amber `fg256(136)` on light).
  String accentGlyph(String s) => isLight
      ? s.styled.fg256(accentFg).toString()
      : s.styled.yellow.toString();

  /// Prominent panel/row title (`bold.brightWhite` on dark, `bold.fg256(233)` on light).
  String titleText(String s) => isLight
      ? s.styled.bold.fg256(233).toString()
      : s.styled.bold.brightWhite.toString();

  /// Inverted high-contrast choice pill for confirmation modals.
  String selectedPill(String s) => isLight
      ? s.styled.bold.fg256(surfaceBg).bg256(textPrimary).toString()
      : s.styled.bold.black.bg256(textPrimary).toString();
}
