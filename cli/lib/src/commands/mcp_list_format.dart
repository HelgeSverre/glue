/// Formatter for `glue mcp list` — shape mirrors `mcp_tools_format.dart`.
/// Takes a list of simple value rows so the command stays thin and the
/// output is unit-testable without a real config.
library;

import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';

class McpServerListRow {
  const McpServerListRow({
    required this.id,
    required this.kind,
    required this.enabled,
  });
  final String id;
  final String kind;
  final bool enabled;
}

String formatMcpServerList(
  List<McpServerListRow> rows, {
  required String configPath,
  bool? ansiEnabled,
}) {
  final ansi = ansiEnabled ?? stdoutSupportsAnsi();

  if (rows.isEmpty) {
    return [
      'No MCP servers configured.',
      'Add a server under `mcp.servers:` in $configPath.',
    ].join('\n');
  }

  final dot = ansi ? '$brandDot ' : '';
  final header =
      '$dot${styledOrPlain('MCP servers', (s) => s.bold, ansiEnabled: ansi)}';

  final table = formatColumns(
    [
      for (final r in rows) [r.id, r.kind, _stateCell(r, ansi: ansi)],
    ],
    styles: [
      (value) => styledOrPlain(value, (s) => s.bold, ansiEnabled: ansi),
      (value) => styledOrPlain(value, (s) => s.gray, ansiEnabled: ansi),
    ],
  );

  return [
    header,
    table,
    '',
    styledOrPlain(
      'Use `/mcp` inside a Glue session for live connection state.',
      (s) => s.gray,
      ansiEnabled: ansi,
    ),
  ].join('\n');
}

String _stateCell(McpServerListRow row, {required bool ansi}) {
  final marker = ansi ? '${row.enabled ? markerOk : markerInfo} ' : '';
  final label = styledOrPlain(
    row.enabled ? 'enabled' : 'disabled',
    row.enabled ? (s) => s.green : (s) => s.gray,
    ansiEnabled: ansi,
  );
  return '$marker$label';
}
