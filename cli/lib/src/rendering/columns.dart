/// Column and thin-rule table layout helpers for non-interactive CLI output.
///
/// Every `glue <noun> list` / KV formatter shares these helpers so alignment,
/// indentation, header rules, and trailing-whitespace trimming stay uniform
/// across the entire CLI surface.
library;

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/tty_style.dart';

/// Lays [rows] out in aligned columns.
///
/// - Widths are measured on the **plain** cell values, so styling applied
///   afterwards cannot shift a column.
/// - [styles] are applied per column *after* padding; a `null` entry leaves
///   that column unstyled.
/// - The final column is never padded — it runs to the end of the line — and
///   trailing whitespace is trimmed, so a row whose last cell is empty does
///   not emit trailing spaces.
String formatColumns(
  List<List<String>> rows, {
  List<String Function(String)?>? styles,
  List<bool>? rightAlign,
  String gap = '  ',
  String indent = '  ',
}) {
  if (rows.isEmpty) return '';
  final columnCount = rows
      .map((row) => row.length)
      .reduce((a, b) => a > b ? a : b);
  if (columnCount == 0) return '';

  final widths = List<int>.filled(columnCount, 0);
  for (final row in rows) {
    for (var column = 0; column < row.length; column++) {
      final isLast = column == columnCount - 1;
      final alignedRight =
          rightAlign != null &&
          column < rightAlign.length &&
          rightAlign[column];
      if (isLast && !alignedRight) continue;
      final width = visibleLength(row[column]);
      if (width > widths[column]) widths[column] = width;
    }
  }

  final lines = <String>[];
  for (final row in rows) {
    final cells = <String>[];
    for (var column = 0; column < row.length; column++) {
      final raw = row[column];
      final isLast = column == columnCount - 1;
      final alignedRight =
          rightAlign != null &&
          column < rightAlign.length &&
          rightAlign[column];
      final pad = widths[column] - visibleLength(raw);
      final style = styles != null && column < styles.length
          ? styles[column]
          : null;
      final styled = style == null ? raw : style(raw);

      if (pad > 0) {
        if (alignedRight) {
          cells.add('${' ' * pad}$styled');
        } else if (!isLast) {
          cells.add('$styled${' ' * pad}');
        } else {
          cells.add(styled);
        }
      } else {
        cells.add(styled);
      }
    }
    lines.add('$indent${cells.join(gap)}'.trimRight());
  }
  return lines.join('\n');
}

/// Renders a minimal uppercase-header + thin-rule (`─`) table matching
/// `glue catalog show`.
///
/// Padding is applied *outside* ANSI spans so trailing spaces never leak inside
/// colored cells when the final column is empty.
String formatHeaderedTable({
  required List<String> headers,
  required List<List<String>> rows,
  List<String Function(String)?>? styles,
  List<bool>? rightAlign,
  List<String>? footerRow,
  List<String Function(String)?>? footerStyles,
  bool? ansiEnabled,
  String gap = '  ',
  String indent = '  ',
}) {
  final columnCount = headers.length;
  final widths = List<int>.generate(
    columnCount,
    (i) => visibleLength(headers[i]),
  );

  void measureRow(List<String> row) {
    for (var col = 0; col < row.length && col < columnCount; col++) {
      final w = visibleLength(row[col]);
      if (w > widths[col]) widths[col] = w;
    }
  }

  for (final row in rows) {
    measureRow(row);
  }
  if (footerRow != null) {
    measureRow(footerRow);
  }

  String padCell(
    String raw,
    int col, {
    String Function(String)? style,
    bool isLast = false,
  }) {
    final alignedRight =
        rightAlign != null && col < rightAlign.length && rightAlign[col];
    final pad = widths[col] - visibleLength(raw);
    final styled = style == null ? raw : style(raw);
    if (pad <= 0) return styled;
    if (alignedRight) return '${' ' * pad}$styled';
    if (isLast) return styled;
    return '$styled${' ' * pad}';
  }

  final headerCells = [
    for (var col = 0; col < columnCount; col++)
      padCell(
        headers[col],
        col,
        style: (s) =>
            styledOrPlain(s, (st) => st.gray, ansiEnabled: ansiEnabled),
        isLast: col == columnCount - 1,
      ),
  ];

  final ruleWidth =
      widths.fold<int>(0, (a, b) => a + b) + gap.length * (columnCount - 1);
  final rule = styledOrPlain(
    '─' * ruleWidth,
    (s) => s.dim,
    ansiEnabled: ansiEnabled,
  );

  final out = <String>[
    '$indent${headerCells.join(gap)}'.trimRight(),
    '$indent$rule',
  ];

  for (final row in rows) {
    final cells = [
      for (var col = 0; col < row.length && col < columnCount; col++)
        padCell(
          row[col],
          col,
          style: styles != null && col < styles.length ? styles[col] : null,
          isLast: col == columnCount - 1,
        ),
    ];
    out.add('$indent${cells.join(gap)}'.trimRight());
  }

  if (footerRow != null) {
    out.add('$indent$rule');
    final cells = [
      for (var col = 0; col < footerRow.length && col < columnCount; col++)
        padCell(
          footerRow[col],
          col,
          style: footerStyles != null && col < footerStyles.length
              ? footerStyles[col]
              : null,
          isLast: col == columnCount - 1,
        ),
    ];
    out.add('$indent${cells.join(gap)}'.trimRight());
  }

  return out.join('\n');
}
