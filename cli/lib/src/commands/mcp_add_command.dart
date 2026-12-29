/// `glue mcp add` — build an [McpServerSpec] from flags and write it into
/// `config.yaml`.
library;

import 'dart:io';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:glue_harness/glue_harness.dart';

import 'package:glue/src/commands/config_command.dart' show userConfigPath;
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';

final _serverIdPattern = RegExp(r'^[a-z0-9][a-z0-9_-]*$');

class McpAddCommand extends Command<int> {
  McpAddCommand() {
    argParser
      ..addOption(
        'transport',
        abbr: 't',
        allowed: ['stdio', 'http', 'ws'],
        help: 'Wire protocol. Required.',
      )
      ..addOption('url', help: 'URL for http/ws transports.')
      ..addOption(
        'auth',
        allowed: ['none', 'bearer', 'oauth'],
        defaultsTo: 'none',
        help:
            'Auth kind for http/ws. Use `glue mcp auth …` to store the '
            'token/run OAuth.',
      )
      ..addMultiOption(
        'env',
        abbr: 'e',
        help:
            'Environment variable to pass to a stdio subprocess '
            '(KEY=value, repeatable).',
      )
      ..addOption('cwd', help: 'Working directory for a stdio subprocess.')
      ..addOption(
        'timeout',
        help:
            'Per-call timeout in seconds. Overrides mcp.call_timeout_seconds.',
      )
      ..addFlag(
        'disabled',
        negatable: false,
        help: 'Start parked. Use `glue mcp enable <id>` to turn on.',
      )
      ..addFlag(
        'force',
        negatable: false,
        help: 'Overwrite an existing server entry with the same id.',
      );
  }

  @override
  String get name => 'add';

  @override
  String get description => [
    'Add a new MCP server entry to ~/.glue/config.yaml.',
    '',
    'Examples:',
    '  # 1. Local stdio via npx (Playwright browser automation)',
    '  glue mcp add playwright --transport stdio \\',
    '    -- npx -y @playwright/mcp@latest',
    '',
    '  # 2. Local stdio via docker (GitHub server, PAT in env)',
    '  glue mcp add github --transport stdio \\',
    '    -e GITHUB_PERSONAL_ACCESS_TOKEN=ghp_xxx \\',
    '    -- docker run -i --rm -e GITHUB_PERSONAL_ACCESS_TOKEN \\',
    '       ghcr.io/github/github-mcp-server',
    '',
    '  # 3. Hosted HTTP, no auth (Context7 docs lookup)',
    '  glue mcp add context7 --transport http \\',
    '    --url https://mcp.context7.com/mcp',
    '',
    '  # 4. Hosted HTTP with a bearer token (GitHub Copilot MCP)',
    '  glue mcp add github-hosted --transport http \\',
    '    --url https://api.githubcopilot.com/mcp/ --auth bearer',
    '  glue mcp auth set github-hosted --bearer    # then store the PAT',
    '',
    '  # 5. Hosted HTTP with OAuth (when the server advertises DCR)',
    '  glue mcp add some-saas --transport http \\',
    '    --url https://mcp.example.com --auth oauth',
    '  glue mcp auth login some-saas               # opens browser',
  ].join('\n');

  @override
  String get invocation =>
      'glue mcp add <id> --transport stdio|http|ws [options] [-- <cmd> <args>...]';

  @override
  Future<int> run() async {
    final results = argResults!;
    final errAnsi = stderrSupportsAnsi();
    if (results.rest.isEmpty) {
      stderr.writeln(cliError('Usage: $invocation', ansiEnabled: errAnsi));
      return ExitCodes.usage;
    }
    final id = results.rest.first;
    final commandRest = results.rest.skip(1).toList();

    if (!_serverIdPattern.hasMatch(id)) {
      stderr.writeln(
        cliError(
          'Invalid id "$id". Use lowercase letters, digits, "_" and "-" '
          '(must start with a letter or digit).',
          ansiEnabled: errAnsi,
        ),
      );
      return ExitCodes.usage;
    }

    final transport = results.option('transport');
    if (transport == null) {
      stderr.writeln(
        cliError(
          '--transport is required (stdio | http | ws).',
          ansiEnabled: errAnsi,
        ),
      );
      return ExitCodes.usage;
    }

    final env = Environment.detect();
    final spec = _buildSpec(id, transport, commandRest, results);
    if (spec == null) {
      return ExitCodes.usage; // _buildSpec already printed reason
    }

    final writer = McpConfigWriter(userConfigPath(env));
    try {
      writer.addServer(spec, overwrite: results.flag('force'));
    } on ConfigWriteError catch (e) {
      stderr.writeln(cliError(e.message, ansiEnabled: errAnsi));
      return 1;
    }

    final shape = switch (spec) {
      McpStdioServerSpec() => 'stdio',
      McpUrlServerSpec(:final isWebSocket) =>
        isWebSocket ? 'websocket' : 'http',
    };
    final boldId = styledOrPlain('"$id"', (s) => s.bold);
    stdout.writeln(cliOk('Added $shape server $boldId.'));
    final hint = !spec.enabled
        ? 'Disabled — enable with glue mcp enable $id.'
        : 'Run glue to load it.';
    stdout.writeln(cliHint(hint));
    if (spec is McpUrlServerSpec && spec.auth is McpBearerAuth) {
      stdout.writeln(
        cliHint(
          'Auth set to bearer — store the token with '
          'glue mcp auth set $id --bearer.',
        ),
      );
    } else if (spec is McpUrlServerSpec && spec.auth is McpOAuthAuth) {
      stdout.writeln(
        cliHint('Auth set to OAuth — sign in with glue mcp auth login $id.'),
      );
    }
    return 0;
  }

  McpServerSpec? _buildSpec(
    String id,
    String transport,
    List<String> commandRest,
    ArgResults results,
  ) {
    final enabled = !results.flag('disabled');
    final timeout = _parseTimeout(results.option('timeout'));
    if (timeout == _timeoutError) return null;

    switch (transport) {
      case 'stdio':
        if (results.option('url') != null) {
          stderr.writeln('--url is only valid for --transport http|ws.');
          return null;
        }
        if (commandRest.isEmpty) {
          stderr.writeln(
            'stdio transport needs a command after `--`. Example:\n'
            '  glue mcp add foo --transport stdio -- node server.js',
          );
          return null;
        }
        final envMap = <String, String>{};
        for (final raw in results.multiOption('env')) {
          final eq = raw.indexOf('=');
          if (eq <= 0) {
            stderr.writeln(
              "Invalid --env '$raw'. Use KEY=value (KEY non-empty).",
            );
            return null;
          }
          envMap[raw.substring(0, eq)] = raw.substring(eq + 1);
        }
        return McpStdioServerSpec(
          id: id,
          command: commandRest.first,
          args: commandRest.skip(1).toList(),
          env: envMap,
          workingDirectory: results.option('cwd'),
          enabled: enabled,
          callTimeoutSeconds: timeout,
        );
      case 'http':
      case 'ws':
        final urlOption = results.option('url');
        if (urlOption == null) {
          stderr.writeln('--url is required for --transport $transport.');
          return null;
        }
        if (commandRest.isNotEmpty) {
          stderr.writeln(
            '$transport transport does not take a positional command. '
            'Drop the `--` separator.',
          );
          return null;
        }
        if (results.multiOption('env').isNotEmpty ||
            results.option('cwd') != null) {
          stderr.writeln(
            '--env and --cwd are only valid for --transport stdio.',
          );
          return null;
        }
        final url = Uri.tryParse(urlOption);
        if (url == null) {
          stderr.writeln("--url '$urlOption' is not a valid URI.");
          return null;
        }
        final isWs = transport == 'ws';
        final schemeOk = isWs
            ? (url.scheme == 'ws' || url.scheme == 'wss')
            : (url.scheme == 'http' || url.scheme == 'https');
        if (!schemeOk) {
          stderr.writeln(
            "--url scheme '${url.scheme}' does not match --transport $transport.",
          );
          return null;
        }
        final auth = switch (results.option('auth')) {
          'bearer' => const McpBearerAuth(),
          'oauth' => const McpOAuthAuth(),
          _ => const McpNoAuth(),
        };
        return McpUrlServerSpec(
          id: id,
          url: url,
          isWebSocket: isWs,
          auth: auth,
          enabled: enabled,
          callTimeoutSeconds: timeout,
        );
    }
    return null;
  }

  static const int _timeoutError = -999;
  int? _parseTimeout(String? raw) {
    if (raw == null) return null;
    final value = int.tryParse(raw);
    if (value == null || value <= 0) {
      stderr.writeln("--timeout must be a positive integer (got '$raw').");
      return _timeoutError;
    }
    return value;
  }
}
