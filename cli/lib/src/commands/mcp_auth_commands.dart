/// `glue mcp auth status|set|login|logout` — stored credentials for MCP
/// servers.
///
/// `status` reads config only; `login` runs the OAuth flow the runtime would
/// otherwise trigger mid-session.
library;

import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/commands/command_helpers.dart';
import 'package:glue/src/commands/mcp_auth_login.dart';
import 'package:glue/src/commands/mcp_auth_status_format.dart';
import 'package:glue/src/commands/mcp_credentials.dart';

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
  @override
  String get name => 'status';

  @override
  String get description =>
      'Print what credentials are stored for each MCP server.';

  @override
  Future<int> run() async {
    final config = safeLoadConfig();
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
    if (argResults.rest.isEmpty) {
      stderr.writeln('Usage: glue mcp auth set <server> --bearer');
      return 1;
    }
    if (argResults.rest.length > 1) {
      stderr.writeln(
        'Too many arguments. Usage: glue mcp auth set <server> --bearer',
      );
      return 1;
    }
    if (!argResults.flag('bearer')) {
      stderr.writeln('At least one auth kind required (e.g. --bearer).');
      return 1;
    }
    final serverId = argResults.rest.single;

    final config = safeLoadConfig();
    if (config == null) return 1;

    final knownIds = config.mcp.servers.map((s) => s.id).toSet();
    if (!knownIds.contains(serverId)) {
      stderr.writeln(
        'Server "$serverId" is not in your config. Known servers: '
        '${knownIds.isEmpty ? '(none)' : knownIds.join(", ")}.',
      );
      return 1;
    }

    stdout.write('Enter bearer token (input hidden): ');
    final token = _readSecret();
    stdout.writeln('');
    if (token.isEmpty) {
      stderr.writeln('Empty token. Aborted.');
      return 1;
    }

    config.credentials.setFields(McpCredentialKeys.providerId(serverId), {
      McpCredentialKeys.bearer: token,
    });
    stdout.writeln('Stored bearer token for "$serverId".');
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
    if (argResults.rest.length != 1) {
      stderr.writeln('Usage: glue mcp auth login <server>');
      return 1;
    }
    final serverId = argResults.rest.single;

    final config = safeLoadConfig();
    if (config == null) return 1;

    // Look up without `firstWhere(orElse: throw)` — a raw StateError here
    // sits before the try below and isn't caught by `bin/glue.dart`, so an
    // unknown id would crash with a stack trace (M16).
    final matches = config.mcp.servers.where((s) => s.id == serverId).toList();
    if (matches.isEmpty) {
      stderr.writeln(
        'Server "$serverId" is not in your config. '
        'Known: ${config.mcp.servers.map((s) => s.id).join(", ")}.',
      );
      return 1;
    }
    final spec = matches.first;
    if (spec is! McpUrlServerSpec) {
      stderr.writeln(
        'OAuth is only supported for HTTP/WS servers. "$serverId" is stdio.',
      );
      return 1;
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
    if (argResults.rest.length != 1) {
      stderr.writeln('Usage: glue mcp auth logout <server>');
      return 1;
    }
    final serverId = argResults.rest.single;

    final config = safeLoadConfig();
    if (config == null) return 1;

    clearMcpCredentials(serverId, config.credentials);
    stdout.writeln('Forgot credentials for "$serverId".');
    return 0;
  }
}

// ─── helpers ───────────────────────────────────────────────────────────────

/// Reads a single line from stdin without echoing. Falls back to plain
/// readLineSync on platforms/streams where echoMode isn't available.
///
/// The `echoMode` *getter* itself throws `StdinException` on non-TTY
/// (e.g. piped) stdin, so it must live inside the try — otherwise
/// `glue mcp auth set --bearer` crashes when the token is piped in (M15).
String _readSecret() {
  bool? hadEcho;
  try {
    hadEcho = stdin.echoMode;
    stdin.echoMode = false;
  } catch (_) {
    // Non-TTY (piped) stdin, or a terminal without echoMode support:
    // fall through and read with echo left as-is.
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
