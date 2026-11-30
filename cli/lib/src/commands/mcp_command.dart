/// Top-level `glue mcp …` subcommands.
///
/// CLI-side surface is intentionally light — without a running session we can
/// only inspect config + credentials, not live pool state. The `/mcp …` slash
/// commands (`commands/slash/mcp.dart`) mirror these but show live pool state
/// because they run inside the TUI.
///
/// Subcommands are grouped by responsibility, one file each.
library;

import 'package:args/command_runner.dart';

import 'package:glue/src/commands/mcp_add_command.dart';
import 'package:glue/src/commands/mcp_auth_commands.dart';
import 'package:glue/src/commands/mcp_inspect_commands.dart';
import 'package:glue/src/commands/mcp_server_commands.dart';

export 'package:glue/src/commands/mcp_credentials.dart' show McpCredentialKeys;

class McpCommand extends Command<int> {
  McpCommand() {
    addSubcommand(McpAddCommand());
    addSubcommand(McpRemoveCommand());
    addSubcommand(McpEnableCommand());
    addSubcommand(McpDisableCommand());
    addSubcommand(McpListCommand());
    addSubcommand(McpToolsCommand());
    addSubcommand(McpAuthCommand());
  }

  @override
  String get name => 'mcp';

  @override
  String get description => 'Manage Model Context Protocol (MCP) servers.';
}

// ─── add / remove / enable / disable ───────────────────────────────────────

/// Server-id grammar: lowercase alphanumeric + `_` / `-`, starting with an
/// alphanumeric. Same shape we use to namespace tools (`<id>.<tool>`) and
/// credentials (`mcp:<id>`).
