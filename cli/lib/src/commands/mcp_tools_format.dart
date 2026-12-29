/// Shared formatter for `glue mcp tools` (CLI) and `/mcp tools` (slash):
/// renders a single top-level header with bold server sub-headers and aligned
/// tool listings (matching `glue doctor`'s section grammar).
library;

import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/terminal/tty_style.dart';

enum McpServerListingStatus {
  connected,
  connecting,
  reconnecting,
  disconnected,
  needsAuth,
  dead,
  disabled,
}

class McpToolEntry {
  const McpToolEntry({required this.name, this.description = ''});
  final String name;
  final String description;

  Map<String, Object?> toJson() => {
    'name': name,
    if (description.isNotEmpty) 'description': description,
  };
}

class McpServerToolListing {
  const McpServerToolListing({
    required this.id,
    required this.status,
    this.tools = const [],
    this.error,
  });
  final String id;
  final McpServerListingStatus status;
  final List<McpToolEntry> tools;
  final String? error;

  Map<String, Object?> toJson() => {
    'id': id,
    'status': status.name,
    'tools': [for (final t in tools) t.toJson()],
    'error': ?error,
  };
}

String formatMcpToolsByServer(
  Iterable<McpServerToolListing> servers, {
  bool? ansiEnabled,
  bool isCli = true,
}) {
  final ansi = ansiEnabled ?? stdoutSupportsAnsi();
  final list = servers.toList();
  if (list.isEmpty) {
    return 'No MCP servers configured.';
  }
  return [
    cliHeader('MCP tools', ansiEnabled: ansi),
    '',
    list.map((s) => _formatServer(s, ansi: ansi, isCli: isCli)).join('\n\n'),
  ].join('\n');
}

String _formatServer(
  McpServerToolListing server, {
  required bool ansi,
  required bool isCli,
}) {
  final id = styledOrPlain(server.id, (s) => s.bold, ansiEnabled: ansi);
  final annotation = _annotation(server, ansi: ansi);
  final header = annotation.isEmpty ? id : '$id  $annotation';
  if (server.tools.isEmpty) {
    final reason = _emptyReasonLine(server, ansi: ansi, isCli: isCli);
    return '$header\n  $reason';
  }
  final hasDescriptions = server.tools.any((t) => t.description.isNotEmpty);
  final body = hasDescriptions
      ? formatColumns(
          [
            for (final t in server.tools) [t.name, t.description],
          ],
          styles: [
            (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
            (s) => styledOrPlain(s, (st) => st.gray, ansiEnabled: ansi),
          ],
        )
      : server.tools
            .map(
              (t) =>
                  '  ${styledOrPlain(t.name, (s) => s.bold, ansiEnabled: ansi)}',
            )
            .join('\n');
  return '$header\n$body';
}

String _annotation(McpServerToolListing server, {required bool ansi}) {
  if (server.status == McpServerListingStatus.connected &&
      server.tools.isNotEmpty) {
    final count =
        '${server.tools.length} tool${server.tools.length == 1 ? '' : 's'}';
    return styledOrPlain(count, (s) => s.gray, ansiEnabled: ansi);
  }
  final raw = switch (server.status) {
    McpServerListingStatus.connected => '',
    McpServerListingStatus.connecting => 'connecting',
    McpServerListingStatus.reconnecting => 'reconnecting',
    McpServerListingStatus.disconnected => 'not connected',
    McpServerListingStatus.needsAuth => 'needs auth',
    McpServerListingStatus.dead => 'dead',
    McpServerListingStatus.disabled => 'disabled',
  };
  if (raw.isEmpty) return '';
  return styledOrPlain(raw, _annotationStyle(server.status), ansiEnabled: ansi);
}

Styled Function(Styled) _annotationStyle(McpServerListingStatus s) =>
    switch (s) {
      McpServerListingStatus.connected => (x) => x.gray,
      McpServerListingStatus.connecting => (x) => x.yellow,
      McpServerListingStatus.reconnecting => (x) => x.yellow,
      McpServerListingStatus.disconnected => (x) => x.yellow,
      McpServerListingStatus.needsAuth => (x) => x.yellow,
      McpServerListingStatus.dead => (x) => x.red,
      McpServerListingStatus.disabled => (x) => x.gray,
    };

String _emptyReasonLine(
  McpServerToolListing server, {
  required bool ansi,
  required bool isCli,
}) {
  final reason = _emptyReasonText(server, isCli: isCli);
  final marker = switch (server.status) {
    McpServerListingStatus.connected => markerInfoFor(ansiEnabled: ansi),
    McpServerListingStatus.connecting => markerWarnFor(ansiEnabled: ansi),
    McpServerListingStatus.reconnecting => markerWarnFor(ansiEnabled: ansi),
    McpServerListingStatus.disconnected => markerWarnFor(ansiEnabled: ansi),
    McpServerListingStatus.needsAuth => markerWarnFor(ansiEnabled: ansi),
    McpServerListingStatus.dead => markerErrorFor(ansiEnabled: ansi),
    McpServerListingStatus.disabled => markerInfoFor(ansiEnabled: ansi),
  };
  return '$marker ${styledOrPlain(reason, (s) => s.gray, ansiEnabled: ansi)}';
}

String _emptyReasonText(McpServerToolListing server, {required bool isCli}) {
  final error = server.error;
  final loginCmd = isCli
      ? 'glue mcp auth login ${server.id}'
      : '/mcp auth login ${server.id}';
  return switch (server.status) {
    McpServerListingStatus.connected => 'no tools advertised',
    McpServerListingStatus.connecting => 'still connecting; tools unknown',
    McpServerListingStatus.reconnecting => 'reconnecting; tools unknown',
    McpServerListingStatus.disconnected => 'not connected; tools unknown',
    McpServerListingStatus.needsAuth =>
      error == null
          ? 'authentication required — run $loginCmd'
          : 'authentication required: $error',
    McpServerListingStatus.dead =>
      error == null ? 'dead; tools unknown' : 'dead: $error',
    McpServerListingStatus.disabled => 'disabled; enable to list tools',
  };
}

/// Project an [McpServerSnapshot] into the simple value object the
/// formatter takes.
McpServerToolListing listingFromSnapshot(McpServerSnapshot s) {
  return McpServerToolListing(
    id: s.id,
    status: _statusOf(s),
    tools: s.tools
        .map((t) => McpToolEntry(name: t.bareName, description: t.description))
        .toList(),
    error: s.lastError,
  );
}

McpServerListingStatus _statusOf(McpServerSnapshot s) {
  if (!s.enabled) return McpServerListingStatus.disabled;
  return switch (s.state) {
    McpConnected() => McpServerListingStatus.connected,
    McpConnecting() => McpServerListingStatus.connecting,
    McpReconnecting() => McpServerListingStatus.reconnecting,
    McpDead() => McpServerListingStatus.dead,
    McpDisconnected() => McpServerListingStatus.disconnected,
    McpAwaitingAuth() => McpServerListingStatus.needsAuth,
  };
}
