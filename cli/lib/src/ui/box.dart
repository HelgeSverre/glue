import 'dart:math';

/// Immutable set of box-drawing characters for rectangular borders.
///
/// Inspired by Rich's `Box` class — pure data with rendering helpers.
/// Separates character definitions (what to draw) from color (how to style).
class Box {
  final String topLeft, top, topRight;
  final String left, right;
  final String bottomLeft, bottom, bottomRight;

  const Box({
    required this.topLeft,
    required this.top,
    required this.topRight,
    required this.left,
    required this.right,
    required this.bottomLeft,
    required this.bottom,
    required this.bottomRight,
  });

  /// Light box-drawing: ┌─┐│└┘
  static const light = Box(
    topLeft: '┌',
    top: '─',
    topRight: '┐',
    left: '│',
    right: '│',
    bottomLeft: '└',
    bottom: '─',
    bottomRight: '┘',
  );

  /// Heavy/double box-drawing: ╔═╗║╚╝
  static const heavy = Box(
    topLeft: '╔',
    top: '═',
    topRight: '╗',
    left: '║',
    right: '║',
    bottomLeft: '╚',
    bottom: '═',
    bottomRight: '╝',
  );

  /// Rounded box-drawing: ╭─╮│╰╯
  static const rounded = Box(
    topLeft: '╭',
    top: '─',
    topRight: '╮',
    left: '│',
    right: '│',
    bottomLeft: '╰',
    bottom: '─',
    bottomRight: '╯',
  );

  /// Render a complete border frame: top line with title, empty interior rows,
  /// and bottom line. Returns [height] lines, each [width] visible columns.
  ///
  /// [color] is the ANSI escape for the border characters (defaulting to dim
  /// hairline `fg256(238)`); [titleColor] styles the title (defaulting to
  /// `bold.brightWhite`). Optional [background] paints a continuous surface
  /// fill across every frame row and closes cleanly with `\x1b[49m`. Uses
  /// targeted fg/intensity close codes (`\x1b[39m\x1b[22m`) instead of raw
  /// `\x1b[0m` so borders compose cleanly on obsidian surfaces without
  /// wiping outer backgrounds. The `PanelStyle` borders in `panel_modal.dart`
  /// delegate here so there is one rectangular-frame renderer.
  List<String> renderFrame(
    int width,
    int height,
    String title, {
    String color = '\x1b[38;5;238m',
    String titleColor = '\x1b[1m\x1b[97m',
    String? background,
  }) {
    const fgRst = '\x1b[39m\x1b[22m';
    final bgOpen = background ?? '';
    final bgClose = background != null ? '\x1b[49m' : '';
    final innerWidth = width - 2;
    final titleStr = ' $title ';
    final fillCount = max(innerWidth - titleStr.length - 1, 0);

    final lines = <String>[];

    // Top border with title
    lines.add(
      '$bgOpen$color$topLeft$top$fgRst'
      '$titleColor$titleStr$fgRst'
      '$color${top * fillCount}$topRight$fgRst$bgClose',
    );

    // Interior (empty rows with side borders)
    final interior =
        '$bgOpen$color$left$fgRst'
        '${' ' * innerWidth}'
        '$color$right$fgRst$bgClose';
    for (var i = 1; i < height - 1; i++) {
      lines.add(interior);
    }

    // Bottom border
    lines.add(
      '$bgOpen$color$bottomLeft${bottom * innerWidth}$bottomRight$fgRst$bgClose',
    );
    return lines;
  }

  /// ANSI-styled left and right border strings for content rows.
  ///
  /// Uses targeted fg/intensity close codes (`\x1b[39m\x1b[22m`) so surrounding
  /// surface backgrounds remain intact.
  (String, String) styledSides({String color = '\x1b[38;5;238m'}) {
    const fgRst = '\x1b[39m\x1b[22m';
    return ('$color$left$fgRst', '$color$right$fgRst');
  }
}
