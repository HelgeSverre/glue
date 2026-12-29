/// `glue mcp list|tools` — read-only views of the configured servers.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/commands/command_helpers.dart';
import 'package:glue/src/commands/config_command.dart' show userConfigPath;
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue/src/commands/mcp_list_format.dart';
import 'package:glue/src/commands/mcp_tools_format.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';

const _jsonEncoder = JsonEncoder.withIndent('  ');

class McpToolsCommand extends Command<int> {
  McpToolsCommand() {
    argParser.addFlag(
      'json',
      negatable: false,
      help: 'Emit discovered MCP tools as JSON instead of styled text.',
    );
  }

  @override
  String get name => 'tools';

  @override
  String get description =>
      'List tools advertised by configured MCP servers (one-shot).';

  @override
  String get invocation => 'glue mcp tools [<server>] [--json]';

  @override
  Future<int> run() async {
    final argResults = this.argResults!;
    final asJson = argResults.flag('json');
    final errAnsi = stderrSupportsAnsi();
    if (argResults.rest.length > 1) {
      if (asJson) {
        writeJsonError(
          'Usage: glue mcp tools [<server>]',
          exitCode: ExitCodes.usage,
        );
      } else {
        stderr.writeln(
          cliError('Usage: glue mcp tools [<server>]', ansiEnabled: errAnsi),
        );
      }
      return ExitCodes.usage;
    }

    final config = safeLoadConfig(asJson: asJson);
    if (config == null) return 1;

    final selected = argResults.rest.isEmpty
        ? config.mcp.servers
        : config.mcp.servers
              .where((s) => s.id == argResults.rest.single)
              .toList();

    if (argResults.rest.isNotEmpty && selected.isEmpty) {
      final serverId = argResults.rest.single;
      final msg =
          'Server "$serverId" is not in your config. Known: '
          '${config.mcp.servers.map((s) => s.id).join(", ")}.';
      if (asJson) {
        writeJsonError(msg);
      } else {
        stderr.writeln(cliError(msg, ansiEnabled: errAnsi));
      }
      return 1;
    }

    if (argResults.rest.isNotEmpty && !selected.single.enabled) {
      final serverId = selected.single.id;
      final msg =
          'Server "$serverId" is disabled — enable it with '
          '"glue mcp enable $serverId" before listing its tools.';
      if (asJson) {
        writeJsonError(msg);
      } else {
        stderr.writeln(cliError(msg, ansiEnabled: errAnsi));
      }
      return 1;
    }

    if (selected.isEmpty) {
      if (asJson) {
        stdout.writeln(_jsonEncoder.convert({'servers': const <Object>[]}));
      } else {
        stdout.writeln(formatMcpToolsByServer(const []));
      }
      return 0;
    }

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
        // Print whatever snapshots are available after the timeout.
      }
    }

    final listings = selected
        .map((spec) => pool.server(spec.id))
        .whereType<McpServerSnapshot>()
        .map(listingFromSnapshot)
        .toList();
    if (asJson) {
      stdout.writeln(
        _jsonEncoder.convert({
          'servers': [for (final l in listings) l.toJson()],
        }),
      );
    } else {
      stdout.writeln(formatMcpToolsByServer(listings));
    }
    await pool.close();
    return 0;
  }
}

class McpListCommand extends Command<int> {
  McpListCommand() {
    argParser.addFlag(
      'json',
      negatable: false,
      help: 'Emit configured MCP servers as JSON instead of styled text.',
    );
  }

  @override
  String get name => 'list';

  @override
  String get description => 'List configured MCP servers.';

  @override
  Future<int> run() async {
    final asJson = argResults!.flag('json');
    final config = safeLoadConfig(asJson: asJson);
    if (config == null) return 1;

    final rows = config.mcp.servers
        .map(
          (spec) => McpServerListRow(
            id: spec.id,
            kind: switch (spec) {
              McpStdioServerSpec() => 'stdio',
              McpUrlServerSpec(:final isWebSocket) =>
                isWebSocket ? 'websocket' : 'http',
            },
            enabled: spec.enabled,
          ),
        )
        .toList();
    if (asJson) {
      stdout.writeln(
        _jsonEncoder.convert({
          'servers': [for (final r in rows) r.toJson()],
        }),
      );
      return 0;
    }
    stdout.writeln(
      formatMcpServerList(
        rows,
        configPath: userConfigPath(Environment.detect()),
      ),
    );
    return 0;
  }
}
