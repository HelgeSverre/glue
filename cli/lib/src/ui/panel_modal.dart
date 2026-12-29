import 'dart:async';
import 'dart:math';

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/box.dart';
import 'package:glue/src/ui/surface_palette.dart';

enum PanelStyle { tape, simple, heavy }

enum BarrierStyle { dim, obscure, none }

sealed class PanelSize {
  int resolve(int available);
}

class PanelFixed extends PanelSize {
  final int size;
  PanelFixed(this.size);

  @override
  int resolve(int available) => min(size, available);
}

class PanelFluid extends PanelSize {
  final double maxPercent;
  final int minSize;
  final int margin;
  PanelFluid(this.maxPercent, this.minSize, {this.margin = 2});

  @override
  int resolve(int available) {
    if (available <= 0) return 0;
    final percent = (available * maxPercent).floor();
    if (percent >= minSize) {
      return min(percent, available);
    }
    // Floor hit. Only fall back to (available - margin) when the floor
    // dominates the terminal (> 75% of available width). Otherwise the
    // caller explicitly wanted a small panel in a big terminal; respect
    // that and return the floor.
    if (minSize * 4 > available * 3) {
      if (available - margin >= minSize) {
        return available - margin;
      }
      return available; // too tiny even for a margin
    }
    return minSize;
  }
}

const String _fgReset = '\x1b[39m\x1b[22m';
const String _bgReset = '\x1b[49m';

/// Re-applies 256-color background [bgCode] after any inner full reset
/// (`\x1b[0m`) or background close (`\x1b[49m`) so embedded styled spans
/// (such as table headers or truncated rows) never punch holes in a panel's
/// surface or selection fill. Foreground closes (`\x1b[39m`) naturally
/// preserve the active background and are left untouched.
String restoreSurfaceBg(String text, int bgCode) {
  final bgSeq = '\x1b[48;5;${bgCode}m';
  return text
      .replaceAll('\x1b[0m', '\x1b[0;48;5;${bgCode}m')
      .replaceAll('\x1b[49m', bgSeq);
}

List<String> renderBorder(
  PanelStyle style,
  int width,
  int height,
  String title,
) {
  final p = SurfacePalette.active;
  return switch (style) {
    // Rectangular frames all come from [Box]; all use the active surface
    // palette with hairline borders and crisp bold titles.
    PanelStyle.simple => Box.light.renderFrame(
      width,
      height,
      title,
      color: p.fgBorderCode,
      titleColor: p.titleStyleCode,
      background: p.bgSurfaceCode,
    ),
    PanelStyle.heavy => Box.heavy.renderFrame(
      width,
      height,
      title,
      color: p.fgBorderCode,
      titleColor: p.titleStyleCode,
      background: p.bgSurfaceCode,
    ),
    PanelStyle.tape => _renderTape(width, height, title),
  };
}

List<String> _renderTape(int width, int height, String title) {
  final p = SurfacePalette.active;
  final lines = <String>[];
  final innerWidth = width - 2;

  final titleStr = ' $title ';
  const tapePattern = '▚▞';
  const prefixLen = 2;
  final suffixLen = max(width - titleStr.length - prefixLen, 0);
  final prefixTape = _repeatTape(tapePattern, prefixLen);
  final suffixTape = _repeatTape(tapePattern, suffixLen);
  final top =
      '${p.bgSurfaceCode}${p.fgBorderCode}$prefixTape$_fgReset'
      '${p.bgSelectionCode}${p.titleStyleCode}$titleStr$_fgReset'
      '${p.bgSurfaceCode}${p.fgBorderCode}$suffixTape$_fgReset$_bgReset';
  lines.add(top);

  final interior =
      '${p.bgSurfaceCode}${p.fgBorderCode}│$_fgReset'
      '${' ' * innerWidth}'
      '${p.fgBorderCode}│$_fgReset$_bgReset';
  for (var i = 1; i < height - 1; i++) {
    lines.add(interior);
  }

  final bottomTape = _repeatTape(tapePattern, width);
  final bottom =
      '${p.bgSurfaceCode}${p.fgBorderCode}$bottomTape$_fgReset$_bgReset';
  lines.add(bottom);
  return lines;
}

String _repeatTape(String pattern, int length) {
  final buf = StringBuffer();
  for (var i = 0; i < length; i++) {
    buf.write(pattern[i % pattern.length]);
  }
  return buf.toString();
}

List<String> applyBarrier(BarrierStyle style, List<String> lines) {
  return switch (style) {
    BarrierStyle.none => lines,
    BarrierStyle.dim =>
      lines.map((line) => '${stripAnsi(line).styled.dim}').toList(),
    BarrierStyle.obscure => lines.map((line) {
      final len = visibleLength(line);
      return ('░' * len).styled.gray.toString();
    }).toList(),
  };
}

/// Style a single plain-text background slice for the given barrier [style].
/// Used by the floating panels when compositing overlay rows over a dimmed
/// background.
String applyBarrierStyle(BarrierStyle style, String text) {
  if (text.isEmpty) return text;
  return switch (style) {
    BarrierStyle.dim => '${text.styled.dim}',
    BarrierStyle.obscure => '${text.styled.gray}',
    BarrierStyle.none => text,
  };
}

/// Splice a `current/total` page indicator into the bottom [borderLine] of a
/// panel, right-aligned with a two-column gutter. Returns [borderLine]
/// unchanged when there isn't room for the indicator.
String splicePageIndicator(
  String borderLine,
  int currentPage,
  int totalPages, {
  String? borderColor,
}) {
  final p = SurfacePalette.active;
  final resolvedBorderColor = borderColor ?? p.fgBorderCode;
  final indicator = '$currentPage/$totalPages';
  final insertPos = stripAnsi(borderLine).length - indicator.length - 2;
  if (insertPos <= 0) return borderLine;
  final before = borderLine.substring(
    0,
    ansiColumnToIndex(borderLine, insertPos),
  );
  final after = borderLine.substring(
    ansiColumnToIndex(borderLine, insertPos + indicator.length),
  );
  final styledIndicator =
      '${p.fgSecondaryCode}$indicator\x1b[39m$resolvedBorderColor';
  return '$before$styledIndicator$after';
}

abstract class PanelOverlay {
  bool get isComplete;
  bool handleEvent(TerminalEvent event);
  List<String> render(
    int termWidth,
    int termHeight,
    List<String> backgroundLines,
  );
  void cancel();
}

class PanelModal implements PanelOverlay {
  final String title;
  final List<String> Function(int contentWidth) linesBuilder;
  final Box box;
  final String? borderColor;
  final BarrierStyle barrier;
  final PanelSize _width;
  final PanelSize _height;
  final bool dismissable;
  final bool selectable;
  final FutureOr<void> Function()? onOpenInEditor;

  int _scrollOffset = 0;
  int _selectedIndex;
  final Completer<void> _completer = Completer<void>();
  final Completer<int?> _selectionCompleter = Completer<int?>();
  int _lastVisibleHeight = 0;
  List<String> _lastLines = const [];

  PanelModal({
    required this.title,
    required List<String> lines,
    this.box = Box.light,
    this.borderColor,
    this.barrier = BarrierStyle.dim,
    PanelSize? width,
    PanelSize? height,
    this.dismissable = true,
    this.selectable = false,
    this.onOpenInEditor,
    int initialIndex = 0,
  }) : linesBuilder = ((_) => lines),
       _lastLines = lines,
       _width = width ?? PanelFluid(0.7, 40),
       _height = height ?? PanelFluid(0.7, 10),
       _selectedIndex = initialIndex {
    if (_height case PanelFixed(:final size)) {
      _lastVisibleHeight = size - 2;
    }
  }

  PanelModal.responsive({
    required this.title,
    required this.linesBuilder,
    this.box = Box.light,
    this.borderColor,
    this.barrier = BarrierStyle.dim,
    PanelSize? width,
    PanelSize? height,
    this.dismissable = true,
    this.selectable = false,
    this.onOpenInEditor,
    int initialIndex = 0,
  }) : _lastLines = linesBuilder(80),
       _width = width ?? PanelFluid(0.7, 40),
       _height = height ?? PanelFluid(0.7, 10),
       _selectedIndex = initialIndex {
    if (_height case PanelFixed(:final size)) {
      _lastVisibleHeight = size - 2;
    }
  }

  int get scrollOffset => _scrollOffset;
  @override
  bool get isComplete => _completer.isCompleted;
  Future<void> get result => _completer.future;
  int get selectedIndex => selectable ? _selectedIndex : -1;
  Future<int?> get selection =>
      selectable ? _selectionCompleter.future : Future.value(null);

  void dismiss() {
    if (!_completer.isCompleted) _completer.complete();
    if (selectable && !_selectionCompleter.isCompleted) {
      _selectionCompleter.complete(null);
    }
  }

  @override
  void cancel() => dismiss();

  @override
  bool handleEvent(TerminalEvent event) {
    if (isComplete) return false;

    final visibleH = max<int>(_lastVisibleHeight, 1);
    final maxScroll = max<int>(0, _lastLines.length - visibleH);

    switch (event) {
      case KeyEvent(key: Key.escape):
        if (dismissable) dismiss();
        return true;
      case KeyEvent(key: Key.enter):
        if (selectable) {
          if (!_selectionCompleter.isCompleted) {
            _selectionCompleter.complete(_selectedIndex);
          }
          if (!_completer.isCompleted) _completer.complete();
        }
        return true;
      case KeyEvent(key: Key.ctrlE):
        if (onOpenInEditor != null) {
          Future.sync(onOpenInEditor!);
        }
        return true;
      case KeyEvent(key: Key.up):
        if (selectable) {
          _selectedIndex = max<int>(0, _selectedIndex - 1);
          if (_selectedIndex < _scrollOffset) {
            _scrollOffset = _selectedIndex;
          }
        } else {
          _scrollOffset = max<int>(0, _scrollOffset - 1);
        }
        return true;
      case KeyEvent(key: Key.down):
        if (selectable) {
          _selectedIndex = min<int>(_lastLines.length - 1, _selectedIndex + 1);
          if (_selectedIndex >= _scrollOffset + visibleH) {
            _scrollOffset = _selectedIndex - visibleH + 1;
          }
        } else {
          _scrollOffset = min<int>(maxScroll, _scrollOffset + 1);
        }
        return true;
      case KeyEvent(key: Key.pageUp):
        if (selectable) {
          _selectedIndex = max<int>(0, _selectedIndex - visibleH);
          _scrollOffset = max<int>(0, _scrollOffset - visibleH);
        } else {
          _scrollOffset = max<int>(0, _scrollOffset - visibleH);
        }
        return true;
      case KeyEvent(key: Key.pageDown):
        if (selectable) {
          _selectedIndex = min<int>(
            _lastLines.length - 1,
            _selectedIndex + visibleH,
          );
          _scrollOffset = min<int>(maxScroll, _scrollOffset + visibleH);
        } else {
          _scrollOffset = min<int>(maxScroll, _scrollOffset + visibleH);
        }
        return true;
      case CharEvent(char: 'e', alt: false):
        if (onOpenInEditor != null) {
          Future.sync(onOpenInEditor!);
        }
        return true;
      default:
        return true;
    }
  }

  @override
  List<String> render(
    int termWidth,
    int termHeight,
    List<String> backgroundLines,
  ) {
    final panelW = _width.resolve(termWidth);
    final panelH = _height.resolve(termHeight);
    final visibleContentH = panelH - 2;
    _lastVisibleHeight = visibleContentH;

    final contentW = panelW - 4;
    _lastLines = linesBuilder(contentW);

    final maxScroll = max(0, _lastLines.length - visibleContentH);
    _scrollOffset = min(_scrollOffset, maxScroll);

    final dimmed = applyBarrier(barrier, backgroundLines);
    final grid = List<String>.generate(
      termHeight,
      (i) => i < dimmed.length ? dimmed[i] : '',
    );

    final p = SurfacePalette.active;
    final resolvedBorderColor = borderColor ?? p.fgBorderCode;
    final border = box.renderFrame(
      panelW,
      panelH,
      title,
      color: resolvedBorderColor,
      titleColor: p.titleStyleCode,
      background: p.bgSurfaceCode,
    );
    final (leftBorder, rightBorder) = box.styledSides(
      color: resolvedBorderColor,
    );

    final topRow = (termHeight - panelH) ~/ 2;
    final leftCol = (termWidth - panelW) ~/ 2;

    final visibleLines = _lastLines.sublist(
      _scrollOffset,
      min(_scrollOffset + visibleContentH, _lastLines.length),
    );

    final hasOverflow = _lastLines.length > visibleContentH;
    final totalPages =
        (_lastLines.length + visibleContentH - 1) ~/ visibleContentH;
    final currentPage = (_scrollOffset ~/ max(visibleContentH, 1)) + 1;

    final panelLines = <String>[];
    for (var r = 0; r < panelH; r++) {
      if (r == 0) {
        panelLines.add(border.first);
      } else if (r == panelH - 1) {
        panelLines.add(
          hasOverflow
              ? splicePageIndicator(
                  border.last,
                  currentPage,
                  totalPages,
                  borderColor: resolvedBorderColor,
                )
              : border.last,
        );
      } else {
        final contentIdx = r - 1;
        final raw = contentIdx < visibleLines.length
            ? visibleLines[contentIdx]
            : '';
        final padded = ansiFit(raw, contentW);

        final isSelected =
            selectable && (contentIdx + _scrollOffset) == _selectedIndex;
        if (isSelected) {
          final inner = restoreSurfaceBg(padded, p.selectionBg);
          final gutter = p.accentGlyph('▸');
          panelLines.add(
            '${p.bgSurfaceCode}$leftBorder${p.bgSelectionCode}$gutter$inner ${p.bgSurfaceCode}$rightBorder$_bgReset',
          );
        } else {
          final inner = restoreSurfaceBg(padded, p.surfaceBg);
          panelLines.add(
            '${p.bgSurfaceCode}$leftBorder $inner $rightBorder$_bgReset',
          );
        }
      }
    }

    for (var r = 0; r < panelH; r++) {
      final gridRow = topRow + r;
      if (gridRow < 0 || gridRow >= termHeight) continue;
      grid[gridRow] = spliceOverlayRow(
        grid[gridRow],
        leftCol,
        panelW,
        panelLines[r],
        termWidth,
        barrierNone: barrier == BarrierStyle.none,
        styleBarrier: (plain) => applyBarrierStyle(barrier, plain),
      );
    }

    return grid;
  }
}

String _borderedRow(String content, int innerW) {
  final p = SurfacePalette.active;
  final fitted = restoreSurfaceBg(ansiFit(content, innerW), p.surfaceBg);
  return '${p.bgSurfaceCode}${p.fgBorderCode}│$_fgReset$fitted${p.fgBorderCode}│$_fgReset$_bgReset';
}

/// Paint [content] inside a simple bordered panel and center it over
/// [background], returning a full [termHeight]-row frame.
///
/// The one-shot overlays (`DeviceCodePanel`, `ApiKeyPromptPanel`) use this
/// instead of [PanelModal]: they own their own input loop and only need the
/// frame. Interactive modals composite per-row via [spliceOverlayRow], which
/// also restyles the barrier.
List<String> composeModal({
  required String title,
  required int panelW,
  required int panelH,
  required List<String> content,
  required List<String> background,
  required int termWidth,
  required int termHeight,
}) {
  final bordered = renderBorder(PanelStyle.simple, panelW, panelH, title);
  final innerW = max(1, panelW - 2);

  final painted = [
    bordered.first,
    for (var i = 1; i < bordered.length - 1; i++)
      _borderedRow(i - 1 < content.length ? content[i - 1] : '', innerW),
    bordered.last,
  ];

  final topPad = max(0, (termHeight - panelH) ~/ 2);
  final leftPad = max(0, (termWidth - panelW) ~/ 2);
  final out = List<String>.from(background);
  while (out.length < termHeight) {
    out.add('');
  }
  for (var i = 0; i < panelH && topPad + i < out.length; i++) {
    final bg = out[topPad + i];
    final bgLen = visibleLength(bg);
    final leftBg = bgLen >= leftPad
        ? ansiTruncate(bg, leftPad)
        : bg + ' ' * (leftPad - bgLen);
    out[topPad + i] = '$leftBg${painted[i]}';
  }
  return out;
}
