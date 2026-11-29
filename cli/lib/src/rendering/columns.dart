/// Flat, headerless column layout for non-interactive command output.
///
/// Every `glue <noun> list` formatter used to re-derive its own column widths
/// with a `fold(max)` and then pad with `padRight`, which meant five copies of
/// the same alignment rule and two different answers to "what happens to the
/// last column".
///
/// This is the counterpart to [TableFormatter] (which owns borders, headers and
/// dividers for the interactive pickers): no decoration, just aligned cells.
library;

import 'package:glue/src/rendering/ansi_utils.dart';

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
    for (var column = 0; column < row.length - 1; column++) {
      final width = visibleLength(row[column]);
      if (width > widths[column]) widths[column] = width;
    }
  }

  final lines = <String>[];
  for (final row in rows) {
    final cells = <String>[];
    for (var column = 0; column < row.length; column++) {
      var value = row[column];
      if (column < columnCount - 1) {
        final pad = widths[column] - visibleLength(value);
        if (pad > 0) value = '$value${' ' * pad}';
      }
      final style = styles != null && column < styles.length
          ? styles[column]
          : null;
      cells.add(style == null ? value : style(value));
    }
    lines.add('$indent${cells.join(gap)}'.trimRight());
  }
  return lines.join('\n');
}
