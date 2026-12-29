/// `glue mcp remove|enable|disable` — mutate one entry in `mcp.servers`.
library;

import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/commands/config_command.dart' show userConfigPath;
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue/src/commands/mcp_credentials.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';

class McpRemoveCommand extends Command<int> {
  McpRemoveCommand() {
    argParser.addFlag(
      'keep-credentials',
      negatable: false,
      help: 'Leave stored credentials in place. Default: clear them.',
    );
  }

  @override
  String get name => 'remove';

  @override
  String get description => 'Remove an MCP server entry from config.';

  @override
  String get invocation => 'glue mcp remove <id> [--keep-credentials]';

  @override
  Future<int> run() async {
    final results = argResults!;
    final errAnsi = stderrSupportsAnsi();
    if (results.rest.length != 1) {
      stderr.writeln(cliError('Usage: $invocation', ansiEnabled: errAnsi));
      return ExitCodes.usage;
    }
    final id = results.rest.single;
    final env = Environment.detect();
    final writer = McpConfigWriter(userConfigPath(env));

    try {
      writer.removeServer(id);
    } on ConfigWriteError catch (e) {
      stderr.writeln(cliError(e.message, ansiEnabled: errAnsi));
      return 1;
    }

    final boldId = styledOrPlain('"$id"', (s) => s.bold);
    if (!results.flag('keep-credentials')) {
      final credentials = CredentialStore(
        path: env.credentialsPath,
        env: env.vars,
      );
      clearMcpCredentials(id, credentials);
      stdout.writeln(
        cliOk('Removed server $boldId', detail: '(credentials cleared)'),
      );
    } else {
      stdout.writeln(cliOk('Removed server $boldId.'));
    }
    return 0;
  }
}

class McpEnableCommand extends Command<int> {
  @override
  String get name => 'enable';

  @override
  String get description => 'Enable a configured MCP server.';

  @override
  String get invocation => 'glue mcp enable <id>';

  @override
  Future<int> run() async => _setEnabled(argResults!, enabled: true);
}

class McpDisableCommand extends Command<int> {
  @override
  String get name => 'disable';

  @override
  String get description =>
      'Disable a configured MCP server without removing it.';

  @override
  String get invocation => 'glue mcp disable <id>';

  @override
  Future<int> run() async => _setEnabled(argResults!, enabled: false);
}

Future<int> _setEnabled(ArgResults results, {required bool enabled}) async {
  final errAnsi = stderrSupportsAnsi();
  if (results.rest.length != 1) {
    stderr.writeln(
      cliError(
        'Usage: glue mcp ${enabled ? 'enable' : 'disable'} <id>',
        ansiEnabled: errAnsi,
      ),
    );
    return ExitCodes.usage;
  }
  final id = results.rest.single;
  final env = Environment.detect();
  final writer = McpConfigWriter(userConfigPath(env));
  try {
    writer.setEnabled(id, enabled);
  } on ConfigWriteError catch (e) {
    stderr.writeln(cliError(e.message, ansiEnabled: errAnsi));
    return 1;
  }
  final boldId = styledOrPlain('"$id"', (s) => s.bold);
  if (enabled) {
    stdout.writeln(cliOk('Enabled server $boldId.'));
    stdout.writeln(cliHint('Will connect on next session start.'));
  } else {
    stdout.writeln(cliOk('Disabled server $boldId.'));
  }
  return 0;
}
