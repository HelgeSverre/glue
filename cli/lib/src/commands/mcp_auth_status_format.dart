/// Formatter for `glue mcp auth status` — one row per configured server
/// showing what credentials are stored and whether they're complete.
library;

import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/terminal/tty_style.dart';

enum McpAuthState { stored, missing, notLoggedIn, none }

(String kind, McpAuthState state) classifyMcpCredential({
  required McpServerSpec spec,
  required bool hasBearer,
  required bool hasOAuth,
}) {
  final authKind = spec is McpUrlServerSpec ? spec.auth : const McpNoAuth();
  return switch (authKind) {
    McpBearerAuth() => (
      'bearer',
      hasBearer ? McpAuthState.stored : McpAuthState.missing,
    ),
    McpOAuthAuth() => (
      'oauth',
      hasOAuth ? McpAuthState.stored : McpAuthState.notLoggedIn,
    ),
    McpNoAuth() => ('none', McpAuthState.none),
  };
}

class McpAuthStatusRow {
  const McpAuthStatusRow({
    required this.id,
    required this.kind,
    required this.state,
  });
  final String id;
  final String kind;
  final McpAuthState state;

  Map<String, Object?> toJson() => {
    'id': id,
    'auth_kind': kind,
    'state': switch (state) {
      McpAuthState.stored => 'stored',
      McpAuthState.missing => 'missing',
      McpAuthState.notLoggedIn => 'not_logged_in',
      McpAuthState.none => 'none',
    },
  };
}

String formatMcpAuthStatus(List<McpAuthStatusRow> rows, {bool? ansiEnabled}) {
  if (rows.isEmpty) return 'No MCP servers configured.';
  final ansi = ansiEnabled ?? stdoutSupportsAnsi();
  return [
    cliHeader('MCP credentials', ansiEnabled: ansi),
    '',
    formatHeaderedTable(
      headers: const ['SERVER', 'AUTH'],
      rows: [
        for (final r in rows) [r.id, _statusCell(r, ansi: ansi)],
      ],
      styles: [
        (value) => styledOrPlain(value, (s) => s.bold, ansiEnabled: ansi),
      ],
      ansiEnabled: ansi,
    ),
  ].join('\n');
}

String _statusCell(McpAuthStatusRow row, {required bool ansi}) {
  final marker = _markerFor(row.state, ansi: ansi);
  final tag = styledOrPlain(
    _tagFor(row),
    _tagStyleFor(row.state),
    ansiEnabled: ansi,
  );
  return '$marker $tag';
}

String _markerFor(McpAuthState s, {required bool ansi}) {
  return switch (s) {
    McpAuthState.stored => markerOkFor(ansiEnabled: ansi),
    McpAuthState.missing => markerWarnFor(ansiEnabled: ansi),
    McpAuthState.notLoggedIn => markerWarnFor(ansiEnabled: ansi),
    McpAuthState.none => markerInfoFor(ansiEnabled: ansi),
  };
}

Styled Function(Styled) _tagStyleFor(McpAuthState s) {
  return switch (s) {
    McpAuthState.stored => (x) => x.green,
    McpAuthState.missing => (x) => x.yellow,
    McpAuthState.notLoggedIn => (x) => x.yellow,
    McpAuthState.none => (x) => x.gray,
  };
}

String _tagFor(McpAuthStatusRow r) {
  return switch (r.state) {
    McpAuthState.stored => '${r.kind} (stored)',
    McpAuthState.missing => '${r.kind} (missing)',
    McpAuthState.notLoggedIn => '${r.kind} (not logged in)',
    McpAuthState.none => 'none',
  };
}
