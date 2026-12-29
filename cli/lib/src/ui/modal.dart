import 'dart:async';

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/surface_palette.dart';

/// A choice in a confirmation modal.
class ModalChoice {
  final String label;
  final String hotkey;

  const ModalChoice(this.label, this.hotkey);
}

/// An inline confirmation prompt rendered in the content flow.
///
/// Displays a highlighted title bar with context, followed by
/// selectable choices. Navigate with ←/→ or press hotkeys directly.
class ConfirmModal {
  final String title;
  final List<String> bodyLines;
  final List<ModalChoice> choices;
  final _completer = Completer<int>();
  int _selected = 0;

  ConfirmModal({
    required this.title,
    required this.bodyLines,
    required this.choices,
  });

  /// The future that resolves with the index of the chosen option.
  Future<int> get result => _completer.future;

  /// Whether the modal has been resolved.
  bool get isComplete => _completer.isCompleted;

  /// The currently selected choice index.
  int get selected => _selected;

  /// Handle a terminal event. Returns true if consumed.
  bool handleEvent(TerminalEvent event) {
    if (_completer.isCompleted) return false;

    switch (event) {
      case KeyEvent(key: Key.left):
        _selected = (_selected - 1).clamp(0, choices.length - 1);
        return true;
      case KeyEvent(key: Key.right) || KeyEvent(key: Key.tab):
        _selected = (_selected + 1) % choices.length;
        return true;
      case KeyEvent(key: Key.enter):
        _completer.complete(_selected);
        return true;
      case KeyEvent(key: Key.escape):
        final noIndex = choices.indexWhere(
          (c) => c.hotkey.toLowerCase() == 'n',
        );
        _completer.complete(noIndex >= 0 ? noIndex : 1);
        return true;
      case CharEvent(char: final c):
        final idx = choices.indexWhere(
          (ch) => ch.hotkey.toLowerCase() == c.toLowerCase(),
        );
        if (idx >= 0) {
          _completer.complete(idx);
          return true;
        }
        return true; // Swallow all input while modal is open
      default:
        return true;
    }
  }

  /// Cancel the modal by completing with the "No"/deny choice.
  void cancel() {
    if (_completer.isCompleted) return;
    final noIndex = choices.indexWhere((c) => c.hotkey.toLowerCase() == 'n');
    _completer.complete(noIndex >= 0 ? noIndex : 1);
  }

  /// Render the modal as a calm confirmation card inline in the flow,
  /// adapting to [SurfacePalette.active].
  List<String> render(int terminalWidth) {
    final p = SurfacePalette.active;
    final safeW = terminalWidth < 4 ? 4 : terminalWidth;
    final cardW = safeW - 2;
    final lines = <String>[];

    // Subtle top hairline divider.
    lines.add(p.fgBorder(' ${'─' * cardW}'));

    // Header row: restrained brand dot + bold title on active surface.
    final header = ' ${p.accentGlyph('●')} ${p.titleText(title)}';
    lines.add(' ${ansiFit(header, cardW).styled.bg256(p.surfaceBg)}');

    // Body lines: command / arguments context.
    for (final line in bodyLines) {
      final clean = stripControlChars(line);
      final body = '   ${p.fgPrimary(clean)}';
      lines.add(' ${ansiFit(body, cardW).styled.bg256(p.surfaceBg)}');
    }

    // Choices row: crisp inverted pill for selected choice, quiet chip for rest.
    final cardBg = p.bgSurfaceCode;
    final choiceBuf = StringBuffer('   ');
    for (var i = 0; i < choices.length; i++) {
      final choice = choices[i];
      final label = ' (${choice.hotkey}) ${choice.label} ';
      if (i == _selected) {
        choiceBuf.write('${p.selectedPill(label)}$cardBg  ');
      } else {
        choiceBuf.write(
          '${label.styled.fg256(p.textSecondary).bg256(p.chipBg)}$cardBg  ',
        );
      }
    }
    lines.add(
      ' ${ansiFit(choiceBuf.toString(), cardW).styled.bg256(p.surfaceBg)}',
    );

    return lines;
  }
}
