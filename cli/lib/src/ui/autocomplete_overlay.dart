import 'dart:io';

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/ui/surface_palette.dart';
import 'package:glue_core/glue_core.dart';

/// Nerd Font folder glyph (`nf-fa-folder`, U+F07B — single-cell width,
/// supported across Nerd Fonts v2/v3 and Ghostty/WezTerm/Kitty/HelgeTerminal
/// built-in Nerd Font symbol tables).
const String kNerdFontFolderIcon = '\uF07B';

/// OSC 66 text-sizing width-locked Nerd Font folder glyph (`w=2`), preventing
/// ambiguous-width Nerd Font glyphs from colliding with adjacent filenames.
const String kWidthLockedNerdFontFolderIcon =
    '\x1b]66;w=2;$kNerdFontFolderIcon\x07';

/// Emoji fallback folder icon for terminals without Nerd Font glyphs.
const String kEmojiFolderIcon = '📁';

/// Returns the folder icon prefix and matching non-folder indent so directory
/// and file names stay column-aligned in Nerd Font, OSC 66 width-locked, and
/// emoji modes.
///
/// When [useTextSizingWidthLock] is omitted, falls back to
/// [AutocompleteOverlay.useTextSizingWidthLock].
String directoryPrefix({
  required bool isDirectory,
  required bool useNerdFont,
  bool? useTextSizingWidthLock,
}) {
  final widthLock =
      useTextSizingWidthLock ?? AutocompleteOverlay.useTextSizingWidthLock;
  if (useNerdFont) {
    if (widthLock) {
      return isDirectory ? '$kWidthLockedNerdFontFolderIcon ' : '   ';
    }
    return isDirectory ? '$kNerdFontFolderIcon ' : '  ';
  }
  return isDirectory ? '$kEmojiFolderIcon ' : '   ';
}

/// Formats the file/directory icon prefix for autocomplete overlays.
///
/// When [useNerdFont] is true and [useTextSizingWidthLock] is true, wraps the
/// Nerd Font folder glyph (`\uF07B`) in `\x1b]66;w=2;\uF07B\x07` so wide or
/// ambiguous Nerd Font glyphs never overlap filenames.
String formatFileIcon({
  required bool isDirectory,
  required bool useNerdFont,
  bool? useTextSizingWidthLock,
}) => directoryPrefix(
  isDirectory: isDirectory,
  useNerdFont: useNerdFont,
  useTextSizingWidthLock: useTextSizingWidthLock,
);

bool? _cachedLocalNerdFontInstalled;

/// Best-effort detection of Nerd Font support from [envVars] (plus a cached
/// local font scan for terminals that rely on user-installed fonts).
///
/// Explicit overrides win:
/// - `GLUE_NERD_FONTS=1|true|yes` (or `NERD_FONTS`) forces Nerd Font glyphs.
/// - `GLUE_NERD_FONTS=0|false|no` forces the emoji fallback.
bool supportsNerdFont(Map<String, String> envVars, {bool? hasLocalNerdFont}) {
  final rawOverride = (envVars['GLUE_NERD_FONTS'] ?? envVars['NERD_FONTS'])
      ?.trim()
      .toLowerCase();
  if (rawOverride == '1' || rawOverride == 'true' || rawOverride == 'yes') {
    return true;
  }
  if (rawOverride == '0' || rawOverride == 'false' || rawOverride == 'no') {
    return false;
  }

  final term = (envVars['TERM'] ?? '').toLowerCase();
  if (term == 'dumb' || term == 'linux') return false;

  final termProgram = (envVars['TERM_PROGRAM'] ?? '').toLowerCase();
  final bundleId = (envVars['__CFBundleIdentifier'] ?? '').toLowerCase();

  // Terminals with built-in Nerd Font symbol fallback or Helge Terminal.
  if (termProgram == 'helgeterminal' ||
      termProgram == 'ghostty' ||
      termProgram == 'wezterm' ||
      termProgram == 'kitty' ||
      bundleId == 'no.helgesverre.terminal' ||
      envVars.containsKey('HELGE_TERMINAL_INTEGRATION_DIRECTORY') ||
      envVars.containsKey('GHOSTTY_RESOURCES_DIR') ||
      envVars.containsKey('WEZTERM_EXECUTABLE') ||
      envVars.containsKey('KITTY_WINDOW_ID')) {
    return true;
  }

  // Apple Terminal.app uses Menlo/SF Mono without Nerd Font fallback by default.
  if (termProgram == 'apple_terminal') return false;

  // Modern terminals that render user-installed Nerd Fonts cleanly.
  const fontAwareTerminals = {
    'iterm.app',
    'alacritty',
    'warpterminal',
    'vscode',
    'rio',
    'foot',
    'zed',
    'tabby',
    'hyper',
  };
  if (fontAwareTerminals.contains(termProgram)) {
    return hasLocalNerdFont ?? _detectLocalNerdFont(envVars['HOME']);
  }

  return false;
}

bool _detectLocalNerdFont(String? home) {
  final cached = _cachedLocalNerdFontInstalled;
  if (cached != null) return cached;

  final dirs = <String>[
    if (home != null && home.isNotEmpty) ...[
      '$home/Library/Fonts',
      '$home/.local/share/fonts',
      '$home/.fonts',
    ],
    '/Library/Fonts',
    '/usr/local/share/fonts',
    '/usr/share/fonts',
  ];
  final pattern = RegExp(
    r'(?:nerd\s*font|nerdfont|symbols\s*nerd|\bnf(?:mono|propo)?\b|nf(?:italic|bold|regular|medium|light)?\.(?:ttf|otf|ttc)$)',
    caseSensitive: false,
  );

  var found = false;
  for (final path in dirs) {
    final dir = Directory(path);
    if (!dir.existsSync()) continue;
    try {
      for (final entity in dir.listSync(followLinks: false)) {
        final name = entity.uri.pathSegments.lastWhere(
          (s) => s.isNotEmpty,
          orElse: () => '',
        );
        if (pattern.hasMatch(name)) {
          found = true;
          break;
        }
      }
    } on FileSystemException {
      // Skip unreadable font directory.
    }
    if (found) break;
  }
  _cachedLocalNerdFontInstalled = found;
  return found;
}

/// Shared surface row renderer for all autocomplete overlays
/// (`SlashAutocomplete`, `ShellAutocomplete`, `AtFileHint`).
///
/// Adapts automatically to [SurfacePalette.active]: on dark surfaces, selected
/// rows use slate (`bg256(237)`) with a brand-yellow `▸` and unselected rows
/// sit on obsidian (`bg256(234)`); on light surfaces, rows flip to stone
/// (`bg256(253)` / `bg256(255)`) with amber `▸` (`fg256(136)`).
String renderAutocompleteRow({
  required String primary,
  String secondary = '',
  required int width,
  required bool selected,
}) {
  final p = SurfacePalette.active;
  final styledPrimary = selected ? p.titleText(primary) : p.fgPrimary(primary);
  final styledSecondary = secondary.isEmpty
      ? ''
      : selected
      ? ' ${p.fgSecondarySelected(secondary)}'
      : ' ${p.fgSecondary(secondary)}';
  final lead = selected ? ' ${p.accentGlyph('▸')} ' : '   ';
  final fitted = ansiFit('$lead$styledPrimary$styledSecondary', width);
  return selected
      ? fitted.styled.bg256(p.selectionBg).toString()
      : fitted.styled.bg256(p.surfaceBg).toString();
}

/// Result of accepting an autocomplete suggestion.
///
/// Represents the full new buffer contents and the absolute cursor
/// position within it. Each overlay computes its own splicing strategy
/// and returns the result, so the router can apply it uniformly with
/// `editor.setText(result.text, cursor: result.cursor)`.
class AcceptResult {
  final String text;
  final int cursor;
  const AcceptResult(this.text, this.cursor);
}

/// Common contract for in-input autocomplete overlays.
///
/// Three implementations live in `cli/lib/src/ui/`:
/// - [SlashAutocomplete] — command palette triggered by `/`
/// - [ShellAutocomplete] — tab completion triggered inside bash mode
/// - [AtFileHint] — `@file` reference hint
///
/// The router dispatches Up/Down/Tab/Enter/Esc to whichever overlay is
/// currently [active]. Trigger semantics (how an overlay becomes active
/// in the first place) differ per overlay and are NOT part of this
/// interface — each overlay keeps its own `update`/`requestCompletions`
/// entry point.
abstract class AutocompleteOverlay {
  /// Global opt-in for OSC 66 text-sizing width-lock on Nerd Font folder
  /// glyphs (`\x1b]66;w=2;\uF07B\x07`). Defaults to `false`.
  static bool useTextSizingWidthLock = false;

  /// Whether the overlay is currently shown and intercepting input.
  bool get active;

  /// Index of the currently highlighted match.
  int get selected;

  /// Number of matches currently displayed.
  int get matchCount;

  /// Rows the overlay occupies when rendered.
  int get overlayHeight;

  /// Move selection up (wraps).
  void moveUp();

  /// Move selection down (wraps).
  void moveDown();

  /// Accept the current selection, given the editor's current [buffer]
  /// and absolute [cursor] position. Returns the new buffer + cursor,
  /// or null if nothing to accept.
  AcceptResult? accept(String buffer, int cursor);

  /// Hide the overlay and reset state.
  void dismiss();

  /// Render the overlay as styled lines for the given [width].
  List<String> render(int width);
}

/// Selection and viewport state shared by the three overlays.
///
/// They differ entirely in how they build their match list and not at all
/// in how the user moves through it, so [moveUp], [moveDown], the scroll
/// clamp and [overlayHeight] live here. Implementers supply [matchCount]
/// and reset the cursor with [resetSelection] whenever the list changes.
mixin AutocompleteSelection {
  /// Number of matches currently displayed.
  int get matchCount;

  int _selected = 0;
  int _scrollOffset = 0;

  /// Index of the currently highlighted match.
  int get selected => _selected;

  /// First match index visible in the render window.
  int get scrollOffset => _scrollOffset;

  /// Rows the overlay occupies: the match count, capped at one screenful.
  int get overlayHeight => matchCount > AppConstants.maxVisibleDropdownItems
      ? AppConstants.maxVisibleDropdownItems
      : matchCount;

  /// Put the cursor back at the top. Call after rebuilding the match list.
  void resetSelection() {
    _selected = 0;
    _scrollOffset = 0;
  }

  /// Keep the selection in range after the match list was rebuilt, and put
  /// the render window back at the top.
  void clampSelectionToMatches() {
    if (matchCount == 0) return resetSelection();
    _selected = _selected.clamp(0, matchCount - 1);
    _scrollOffset = 0;
    clampScroll();
  }

  void moveUp() {
    if (matchCount == 0) return;
    // Dart's `%` is never negative for a positive divisor, so this wraps
    // to the last entry without a correction step.
    _selected = (_selected - 1) % matchCount;
    clampScroll();
  }

  void moveDown() {
    if (matchCount == 0) return;
    _selected = (_selected + 1) % matchCount;
    clampScroll();
  }

  /// Slide the render window so [selected] stays inside it.
  void clampScroll() {
    const maxVisible = AppConstants.maxVisibleDropdownItems;
    if (_selected < _scrollOffset) {
      _scrollOffset = _selected;
    } else if (_selected >= _scrollOffset + maxVisible) {
      _scrollOffset = _selected - maxVisible + 1;
    }
    _scrollOffset = _scrollOffset.clamp(
      0,
      (matchCount - maxVisible).clamp(0, matchCount),
    );
  }
}
