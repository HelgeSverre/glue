import 'dart:async';

import 'package:glue/src/commands/mcp_auth_login.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

/// Handles lifecycle and auth events emitted by [McpClientPool] for the
/// interactive TUI surface.
void handleMcpPoolEvent({
  required McpPoolEvent event,
  required GlueConfig? config,
  required McpClientPool mcpPool,
  required Environment environment,
  required bool Function() isDisposed,
  required void Function(String message) addSystemMessage,
  required void Function() render,
}) {
  switch (event) {
    case McpPoolServerConnectedEvent(
      :final serverId,
      :final serverName,
      :final toolNames,
    ):
      final count = toolNames.length;
      addSystemMessage(
        '↳ MCP connected: $serverId ($serverName, $count tool${count == 1 ? '' : 's'})',
      );
    case McpPoolServerDisconnectedEvent(:final serverId, :final reason):
      addSystemMessage('↳ MCP disconnected: $serverId — ${reason.name}');
    case McpPoolServerErrorEvent(:final serverId, :final message):
      addSystemMessage('↳ MCP error ($serverId): $message');
    case McpPoolServerAuthRequiredEvent(
      :final serverId,
      :final reauthCommand,
      :final resourceMetadataUrl,
      :final wwwAuthenticate,
    ):
      _autoOpenAuthFlow(
        serverId: serverId,
        reauthCommand: reauthCommand,
        resourceMetadataUrl: resourceMetadataUrl,
        wwwAuthenticate: wwwAuthenticate,
        config: config,
        mcpPool: mcpPool,
        environment: environment,
        isDisposed: isDisposed,
        addSystemMessage: addSystemMessage,
        render: render,
      );
    case McpPoolToolListChangedEvent(
      :final serverId,
      :final added,
      :final removed,
    ):
      final changes = <String>[
        if (added.isNotEmpty) '+${added.length}',
        if (removed.isNotEmpty) '-${removed.length}',
      ];
      addSystemMessage('↳ MCP tools changed ($serverId): ${changes.join(' ')}');
  }
  render();
}

void _autoOpenAuthFlow({
  required String serverId,
  required String reauthCommand,
  required Uri? resourceMetadataUrl,
  required String? wwwAuthenticate,
  required GlueConfig? config,
  required McpClientPool mcpPool,
  required Environment environment,
  required bool Function() isDisposed,
  required void Function(String message) addSystemMessage,
  required void Function() render,
}) {
  if (config == null) {
    addSystemMessage('↳ MCP re-auth required ($serverId). Run: $reauthCommand');
    return;
  }

  final snapshot = mcpPool.server(serverId);
  final spec = snapshot?.spec;
  final baseUrl = switch (spec) {
    McpUrlServerSpec(:final url) => url,
    _ => null,
  };
  if (baseUrl == null) {
    addSystemMessage('↳ MCP re-auth required ($serverId). Run: $reauthCommand');
    return;
  }

  final cachedMeta =
      resourceMetadataUrl ??
      switch (spec) {
        McpUrlServerSpec(:final resourceMetadataUrl) => resourceMetadataUrl,
        _ => null,
      };

  addSystemMessage('↳ MCP "$serverId" needs auth — starting OAuth flow.');

  unawaited(
    runMcpAuthLogin(
      serverId: serverId,
      serverUrl: baseUrl,
      credentials: config.credentials,
      environment: environment,
      wwwAuthenticate: wwwAuthenticate,
      cachedResourceMetadataUrl: cachedMeta,
      onMessage: (message) {
        if (isDisposed()) return;
        addSystemMessage('  $message');
        render();
      },
      onReconnect: mcpPool.reconnect,
    ),
  );
}
