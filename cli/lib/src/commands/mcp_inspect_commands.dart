/// `glue mcp list|tools` — read-only views of the configured servers.
///
/// Everything printed here comes from `config.yaml`; live pool state is only
/// available inside a session (`/mcp …`).
library;

import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/commands/command_helpers.dart';
import 'package:glue/src/commands/config_command.dart' show userConfigPath;
import 'package:glue/src/commands/mcp_list_format.dart';
import 'package:glue/src/commands/mcp_tools_format.dart';

class McpToolsCommand extends Command<int> {
  @override
  String get name => 'tools';

  @override
  String get description =>
      'List tools advertised by configured MCP servers (one-shot).';

  @override
  String get invocation => 'glue mcp tools [<server>]';

  @override
  Future<int> run() async {
    final argResults = this.argResults!;
    if (argResults.rest.length > 1) {
      stderr.writeln('Usage: glue mcp tools [<server>]');
      return 1;
    }

    final config = safeLoadConfig();
    if (config == null) return 1;

    final selected = argResults.rest.isEmpty
        ? config.mcp.servers
        : config.mcp.servers
              .where((s) => s.id == argResults.rest.single)
              .toList();

    if (argResults.rest.isNotEmpty && selected.isEmpty) {
      final serverId = argResults.rest.single;
      stderr.writeln(
        'Server "$serverId" is not in your config. Known: '
        '${config.mcp.servers.map((s) => s.id).join(", ")}.',
      );
      return 1;
    }

    // Single-server form preserves the legacy "disabled → error" UX so
    // scripts can still treat it as a hard failure.
    if (argResults.rest.isNotEmpty && !selected.single.enabled) {
      final serverId = selected.single.id;
      stderr.writeln(
        'Server "$serverId" is disabled — enable it with '
        '"glue mcp enable $serverId" before listing its tools.',
      );
      return 1;
    }

    if (selected.isEmpty) {
      stdout.writeln(formatMcpToolsByServer(const []));
      return 0;
    }

    // Pool is built from `selected` (not just enabled) so the snapshots
    // we read back cover every server we plan to print — disabled ones
    // included. `connectAll()` skips disabled specs internally.
    final pool = McpClientPool(
      config: McpConfig(servers: selected),
      credentials: config.credentials,
    );
    pool.connectAll();

    final pending = selected.where((s) => s.enabled).map((s) => s.id).toSet();
    if (pending.isNotEmpty) {
      try {
        await pool.events
            .where((e) {
              if (e is McpPoolServerConnectedEvent) pending.remove(e.serverId);
              if (e is McpPoolServerErrorEvent) pending.remove(e.serverId);
              return pending.isEmpty;
            })
            .first
            .timeout(const Duration(seconds: 10));
      } on TimeoutException {
        // Print whatever we got; servers still pending will show as
        // connecting/dead per their last snapshot.
      }
    }

    final listings = selected
        .map((spec) => pool.server(spec.id))
        .whereType<McpServerSnapshot>()
        .map(listingFromSnapshot)
        .toList();
    stdout.writeln(formatMcpToolsByServer(listings));
    await pool.close();
    return 0;
  }
}

class McpListCommand extends Command<int> {
  @override
  String get name => 'list';

  @override
  String get description => 'List configured MCP servers.';

  @override
  Future<int> run() async {
    final config = safeLoadConfig();
    if (config == null) return 1;

    final rows = config.mcp.servers
        .map(
          (spec) => McpServerListRow(
            id: spec.id,
            kind: switch (spec) {
              McpStdioServerSpec() => 'stdio',
              McpUrlServerSpec(:final isWebSocket) =>
                isWebSocket ? 'websocket' : 'http+sse',
            },
            enabled: spec.enabled,
          ),
        )
        .toList();
    stdout.writeln(
      formatMcpServerList(
        rows,
        configPath: userConfigPath(Environment.detect()),
      ),
    );
    return 0;
  }
}

// ─── auth subcommands ──────────────────────────────────────────────────────
