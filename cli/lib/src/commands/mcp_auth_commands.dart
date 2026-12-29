/// `glue mcp auth status|set|login|logout` — stored credentials for MCP
/// servers.
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/commands/command_helpers.dart';
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue/src/commands/mcp_auth_login.dart';
import 'package:glue/src/commands/mcp_auth_status_format.dart';
import 'package:glue/src/commands/mcp_credentials.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';

class McpAuthCommand extends Command<int> {
  McpAuthCommand() {
    addSubcommand(McpAuthSetCommand());
    addSubcommand(McpAuthLoginCommand());
    addSubcommand(McpAuthLogoutCommand());
    addSubcommand(McpAuthStatusCommand());
  }

  @override
  String get name => 'auth';

  @override
  String get description => 'Manage credentials for MCP servers.';
}

class McpAuthStatusCommand extends Command<int> {
  McpAuthStatusCommand() {
    argParser.addFlag(
      'json',
      negatable: false,
      help: 'Emit credential statuses as JSON instead of styled text.',
    );
  }

  @override
  String get name => 'status';

  @override
  String get description =>
      'Print what credentials are stored for each MCP server.';

  @override
  Future<int> run() async {
    final asJson = argResults!.flag('json');
    final config = safeLoadConfig(asJson: asJson);
    if (config == null) return 1;

    final rows = config.mcp.servers.map((spec) {
      final fields = config.credentials.getFields(
        McpCredentialKeys.providerId(spec.id),
      );
      final (kind, state) = classifyMcpCredential(
        spec: spec,
        hasBearer: fields.containsKey(McpCredentialKeys.bearer),
        hasOAuth: fields.containsKey(McpOAuthFields.accessToken),
      );
      return McpAuthStatusRow(id: spec.id, kind: kind, state: state);
    }).toList();

    if (asJson) {
      stdout.writeln(
        const JsonEncoder.withIndent('  ').convert({
          'servers': [for (final r in rows) r.toJson()],
        }),
      );
      return 0;
    }

    stdout.writeln(formatMcpAuthStatus(rows));
    return 0;
  }
}

class McpAuthSetCommand extends Command<int> {
  McpAuthSetCommand() {
    argParser.addFlag(
      'bearer',
      negatable: false,
      help: 'Store a bearer token. Read from stdin (one line).',
    );
  }

  @override
  String get name => 'set';

  @override
  String get description =>
      'Store a credential for an MCP server (e.g. `glue mcp auth set <server> --bearer`).';

  @override
  String get invocation => 'glue mcp auth set <server> --bearer';

  @override
  Future<int> run() async {
    final argResults = this.argResults!;
    final errAnsi = stderrSupportsAnsi();
    if (argResults.rest.isEmpty) {
      stderr.writeln(
        cliError(
          'Usage: glue mcp auth set <server> --bearer',
          ansiEnabled: errAnsi,
        ),
      );
      return ExitCodes.usage;
    }
    if (argResults.rest.length > 1) {
      stderr.writeln(
        cliError(
          'Too many arguments. Usage: glue mcp auth set <server> --bearer',
          ansiEnabled: errAnsi,
        ),
      );
      return ExitCodes.usage;
    }
    if (!argResults.flag('bearer')) {
      stderr.writeln(
        cliError(
          'At least one auth kind required (e.g. --bearer).',
          ansiEnabled: errAnsi,
        ),
      );
      return ExitCodes.usage;
    }
    final serverId = argResults.rest.single;

    final config = safeLoadConfig();
    if (config == null) return 1;

    final knownIds = config.mcp.servers.map((s) => s.id).toSet();
    if (!knownIds.contains(serverId)) {
      stderr.writeln(
        cliError(
          'Server "$serverId" is not in your config.',
          detail: 'Known: ${knownIds.isEmpty ? '(none)' : knownIds.join(", ")}',
          ansiEnabled: errAnsi,
        ),
      );
      return 1;
    }

    stdout.write('Enter bearer token (input hidden): ');
    final token = _readSecret();
    stdout.writeln('');
    if (token.isEmpty) {
      stderr.writeln(cliError('Empty token. Aborted.', ansiEnabled: errAnsi));
      return 1;
    }

    config.credentials.setFields(McpCredentialKeys.providerId(serverId), {
      McpCredentialKeys.bearer: token,
    });
    stdout.writeln(
      cliOk(
        'Stored bearer token for ${styledOrPlain('"$serverId"', (s) => s.bold)}.',
      ),
    );
    return 0;
  }
}

class McpAuthLoginCommand extends Command<int> {
  @override
  String get name => 'login';

  @override
  String get description =>
      'Run the OAuth flow for an MCP server (opens your browser).';

  @override
  String get invocation => 'glue mcp auth login <server>';

  @override
  Future<int> run() async {
    final argResults = this.argResults!;
    final errAnsi = stderrSupportsAnsi();
    if (argResults.rest.length != 1) {
      stderr.writeln(
        cliError('Usage: glue mcp auth login <server>', ansiEnabled: errAnsi),
      );
      return ExitCodes.usage;
    }
    final serverId = argResults.rest.single;

    final config = safeLoadConfig();
    if (config == null) return 1;

    final matches = config.mcp.servers.where((s) => s.id == serverId).toList();
    if (matches.isEmpty) {
      stderr.writeln(
        cliError(
          'Server "$serverId" is not in your config.',
          detail: 'Known: ${config.mcp.servers.map((s) => s.id).join(", ")}',
          ansiEnabled: errAnsi,
        ),
      );
      return 1;
    }
    final spec = matches.first;
    if (spec is! McpUrlServerSpec) {
      stderr.writeln(
        cliError(
          'OAuth is only supported for HTTP/WS servers. "$serverId" is stdio.',
          ansiEnabled: errAnsi,
        ),
      );
      return ExitCodes.usage;
    }
    final terminal = await runMcpAuthLogin(
      serverId: serverId,
      serverUrl: spec.url,
      credentials: config.credentials,
      environment: Environment.detect(),
      cachedResourceMetadataUrl: spec.resourceMetadataUrl,
      onMessage: stdout.writeln,
    );
    return terminal is McpAuthFlowSuccess ? 0 : 1;
  }
}

class McpAuthLogoutCommand extends Command<int> {
  @override
  String get name => 'logout';

  @override
  String get description => 'Forget stored credentials for an MCP server.';

  @override
  String get invocation => 'glue mcp auth logout <server>';

  @override
  Future<int> run() async {
    final argResults = this.argResults!;
    final errAnsi = stderrSupportsAnsi();
    if (argResults.rest.length != 1) {
      stderr.writeln(
        cliError('Usage: glue mcp auth logout <server>', ansiEnabled: errAnsi),
      );
      return ExitCodes.usage;
    }
    final serverId = argResults.rest.single;

    final config = safeLoadConfig();
    if (config == null) return 1;

    clearMcpCredentials(serverId, config.credentials);
    stdout.writeln(
      cliOk(
        'Forgot credentials for ${styledOrPlain('"$serverId"', (s) => s.bold)}.',
      ),
    );
    return 0;
  }
}

String _readSecret() {
  bool? hadEcho;
  try {
    hadEcho = stdin.echoMode;
    stdin.echoMode = false;
  } catch (_) {
    // Non-TTY (piped) stdin, or a terminal without echoMode support.
  }
  try {
    final line = stdin.readLineSync();
    return line?.trim() ?? '';
  } finally {
    if (hadEcho != null) {
      bestEffortSync(() => stdin.echoMode = hadEcho!);
    }
  }
}
