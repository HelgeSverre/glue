import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/acp/cli_acp_delegate.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_server/glue_server.dart';

/// `glue acp` — expose Glue's harness over an external protocol.
///
/// Today: ACP over stdio (`--stdio`, the default) and WebSocket (`--port`).
/// Planned: other ACP transports and MCP-facing integration work. See:
///   docs/plans/2026-02-27-acp-webui.md
///   docs/plans/2026-04-29-mcp-client.md
///
/// Wires `AcpServer` (in glue_server) to a `CliAcpDelegate` that owns
/// per-session [AgentCore] instances, runs prompts through the harness,
/// and routes `PermissionGate` "ask" decisions through ACP's
/// `session/request_permission`.
class AcpCommand extends Command<int> {
  AcpCommand() {
    argParser
      ..addFlag(
        'stdio',
        defaultsTo: true,
        help:
            'Speak ACP over stdin/stdout (line-delimited JSON-RPC). '
            'This is the default and is what editors expect.',
      )
      ..addOption(
        'port',
        abbr: 'p',
        help:
            'Run the ACP server over WebSocket on the given port '
            '(implies --no-stdio). 0 binds an ephemeral port.',
      )
      ..addOption(
        'host',
        defaultsTo: '127.0.0.1',
        help:
            'Bind address for --port mode. Defaults to loopback; '
            'pass 0.0.0.0 to expose on all interfaces (use with care).',
      )
      ..addOption(
        'ws-path',
        defaultsTo: '/acp',
        help:
            'HTTP path that accepts the WebSocket upgrade. Use `*` to '
            'accept any path.',
      )
      ..addOption(
        'token',
        help:
            'Require this bearer token on every WS connection (sent as '
            '`Authorization: Bearer …` header or `?token=…` query). '
            'Required when --host is non-loopback.',
      )
      ..addOption(
        'protocol',
        defaultsTo: 'acp',
        allowed: ['acp'],
        help:
            'Protocol to serve. ACP only for now; MCP-client support '
            'lives in glue_strategies — see '
            'docs/plans/2026-04-29-mcp-client.md.',
      )
      ..addFlag(
        'persist',
        defaultsTo: false,
        help:
            'Persist ACP conversations to ~/.glue/sessions/ on first prompt '
            'so they appear in `glue session list`, `glue --resume`, and '
            '`glue web` (ephemeral by default per ADR-0002).',
      )
      ..addOption('model', abbr: 'm', help: 'LLM model to use.')
      ..addOption(
        'reasoning',
        allowed: ReasoningEffort.values.map((effort) => effort.name),
        help: 'Reasoning effort for supported models.',
      )
      ..addFlag(
        'debug',
        abbr: 'd',
        negatable: false,
        help: 'Enable debug observability sinks for the agent loop.',
      );
  }

  @override
  String get name => 'acp';

  @override
  String get description =>
      'Serve Glue\'s harness as an ACP agent over stdio or WebSocket.';

  @override
  String get usageFooter =>
      '\n'
      'glue acp speaks ACP (Agent Client Protocol) — it is meant to be\n'
      'spawned by an editor or notebook client, not run interactively.\n'
      '\n'
      'Editor setup (Zed, VS Code, JetBrains, Neovim, Emacs, marimo):\n'
      '  https://getglue.dev/docs/advanced/acp-server';

  @override
  Future<int> run() async {
    final portRaw = argResults!.option('port');
    final persistSessions = argResults!.flag('persist');
    final model = argResults!.option('model') ?? globalResults?.option('model');
    final reasoning =
        argResults!.option('reasoning') ?? globalResults?.option('reasoning');
    final debug =
        argResults!.flag('debug') || (globalResults?.flag('debug') ?? false);

    // Build process-wide harness services once with requireCredentials: false
    // so fresh-install ACP clients (Zed, JetBrains Air, VS Code, etc.) can
    // complete `initialize` and inspect `authMethods` before credentials exist.
    final services = await ServiceLocator.create(
      model: model,
      reasoning: reasoning,
      debug: debug,
      requireCredentials: false,
    );

    if (portRaw != null) {
      return _runWebSocket(
        services,
        portRaw,
        argResults!.option('host')!,
        argResults!.option('ws-path')!,
        argResults!.option('token'),
        persistSessions: persistSessions,
      );
    }
    return _runStdio(services, persistSessions: persistSessions);
  }

  Future<int> _runStdio(
    AppServices services, {
    required bool persistSessions,
  }) async {
    final delegate = CliAcpDelegate(
      services: services,
      persistSessions: persistSessions,
    );
    final transport = LineDelimitedTransport(input: stdin, output: stdout);
    final server = AcpServer(
      transport: transport,
      delegate: delegate,
      config: _config(),
    );
    try {
      await server.serve();
    } finally {
      await delegate.dispose();
      await transport.close();
      await services.obs.close();
    }
    return 0;
  }

  Future<int> _runWebSocket(
    AppServices services,
    String portRaw,
    String host,
    String wsPath,
    String? token, {
    required bool persistSessions,
  }) async {
    final port = int.tryParse(portRaw);
    if (port == null || port < 0 || port > 65535) {
      stderr.writeln('Error: --port must be an integer in 0..65535');
      return ExitCodes.usage;
    }
    final address = await _resolveBindAddress(host);
    if (address == null) {
      stderr.writeln('Error: could not resolve --host "$host"');
      return ExitCodes.usage;
    }
    // Refuse to bind a non-loopback address without a token: this is
    // the safety guarantee the docs promise.
    final isLoopback = address.isLoopback;
    if (!isLoopback && (token == null || token.isEmpty)) {
      stderr.writeln(
        'Error: --host ${address.host} requires --token. Refusing to '
        'bind a non-loopback address without an auth token.',
      );
      return ExitCodes.usage;
    }
    final activeDelegates = <CliAcpDelegate>[];
    final httpHost = AcpHttpHost(
      delegateFactory: () {
        final d = CliAcpDelegate(
          services: services,
          persistSessions: persistSessions,
        );
        activeDelegates.add(d);
        return d;
      },
      config: _config(),
      path: wsPath,
      bearerToken: (token != null && token.isNotEmpty) ? token : null,
    );
    final boundPort = await httpHost.start(address: address, port: port);
    final url =
        'ws://${address.host}:$boundPort'
        '${wsPath == '*' ? '' : wsPath}';
    // stderr is the human banner channel here because stdout is reserved
    // for the ACP/JSON-RPC stream. Check stderr's TTY status directly so
    // piped stdout doesn't drop stderr styling and `2>err.log` stays clean.
    final errAnsi = stderrSupportsAnsi();
    stderr.writeln(
      cliHeader('glue acp', meta: 'ACP over WebSocket', ansiEnabled: errAnsi),
    );
    stderr.writeln();
    stderr.writeln(
      '  ${markerOkFor(ansiEnabled: errAnsi)} '
      '${styledOrPlain('url ', (s) => s.gray, ansiEnabled: errAnsi)}  $url',
    );
    if (httpHost.bearerToken != null) {
      stderr.writeln(
        '  ${markerWarnFor(ansiEnabled: errAnsi)} '
        '${styledOrPlain('auth', (s) => s.gray, ansiEnabled: errAnsi)}  '
        '${styledOrPlain('bearer token required', (s) => s.yellow, ansiEnabled: errAnsi)}',
      );
    }
    stderr.writeln(
      '  ${markerInfoFor(ansiEnabled: errAnsi)} '
      '${styledOrPlain('docs', (s) => s.gray, ansiEnabled: errAnsi)}  '
      'https://getglue.dev/docs/advanced/acp-server',
    );
    stderr.writeln(
      '  ${markerInfoFor(ansiEnabled: errAnsi)} '
      '${styledOrPlain('stop', (s) => s.gray, ansiEnabled: errAnsi)}  Ctrl+C',
    );

    // Run until SIGINT.
    final exitSignal = Completer<void>();
    final sigintSub = ProcessSignal.sigint.watch().listen((_) {
      if (!exitSignal.isCompleted) exitSignal.complete();
    });
    try {
      await exitSignal.future;
    } finally {
      await sigintSub.cancel();
      await httpHost.stop();
      for (final d in activeDelegates) {
        await d.dispose();
      }
      await services.obs.close();
    }
    return 0;
  }

  AcpServerConfig _config() => const AcpServerConfig(
    protocolVersion: 1,
    agentInfo: AgentInfo(
      name: 'glue',
      title: 'Glue',
      version: AppConstants.version,
    ),
    agentCapabilities: {
      'promptCapabilities': {
        'image': true,
        'audio': false,
        'embeddedContext': false,
      },
      'sessionCapabilities': {'close': {}},
    },
    authMethods: [
      AuthMethod(
        id: 'glue-terminal-setup',
        name: 'Run Glue setup',
        description: 'Open a terminal setup flow for Glue configuration and provider credentials.',
        type: 'terminal',
        args: ['setup', '--check'],
      ),
    ],
  );
}

Future<InternetAddress?> _resolveBindAddress(String host) async {
  if (host == '0.0.0.0') return InternetAddress.anyIPv4;
  if (host == '::') return InternetAddress.anyIPv6;
  final asLiteral = InternetAddress.tryParse(host);
  if (asLiteral != null) return asLiteral;
  try {
    final lookups = await InternetAddress.lookup(host);
    return lookups.isEmpty ? null : lookups.first;
  } on SocketException {
    return null;
  }
}
