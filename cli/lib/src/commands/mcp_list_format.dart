/// Formatter for `glue mcp list` — thin-rule headered table matching
/// `glue catalog show` and `glue session list`.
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

  Map<String, Object?> toJson() => {
    'id': id,
    'transport': kind,
    'enabled': enabled,
  };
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
      cliHint(
        'Run glue mcp add <id> --transport stdio|http ... (or edit mcp.servers in $configPath).',
        ansiEnabled: ansi,
      ),
    ].join('\n');
  }

  final table = formatHeaderedTable(
    headers: const ['SERVER', 'TRANSPORT', 'STATUS'],
    rows: [
      for (final r in rows) [r.id, r.kind, _stateCell(r, ansi: ansi)],
    ],
    styles: [
      (value) => styledOrPlain(value, (s) => s.bold, ansiEnabled: ansi),
      (value) => styledOrPlain(value, (s) => s.gray, ansiEnabled: ansi),
    ],
    ansiEnabled: ansi,
  );

  return [
    cliHeader('MCP servers', ansiEnabled: ansi),
    '',
    table,
    '',
    cliHint(
      'Use /mcp inside a Glue session for live connection state.',
      ansiEnabled: ansi,
    ),
  ].join('\n');
}

String _stateCell(McpServerListRow row, {required bool ansi}) {
  final marker = row.enabled
      ? markerOkFor(ansiEnabled: ansi)
      : markerInfoFor(ansiEnabled: ansi);
  final label = styledOrPlain(
    row.enabled ? 'enabled' : 'disabled',
    row.enabled ? (s) => s.green : (s) => s.gray,
    ansiEnabled: ansi,
  );
  return '$marker $label';
}
