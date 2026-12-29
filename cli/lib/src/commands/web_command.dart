import 'dart:async';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue/src/web/web_session_bridge.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_server/glue_server.dart';
import 'package:path/path.dart' as p;

/// `glue web` — launch the local browser-based Glue Web UI.
///
/// Serves the embedded HTML/CSS/JS workspace over loopback HTTP (default port
/// `4583`, spelling G-L-U-E on a phone keypad) and upgrades `/ws` to a
/// same-origin JSON-RPC 2.0 WebSocket bound to Glue's harness.
///
/// Sessions persist to `~/.glue/sessions/` via [SessionManager], sharing
/// history with `glue --resume` and `glue session list`.
class WebCommand extends Command<int> {
  WebCommand() {
    argParser
      ..addOption(
        'port',
        abbr: 'p',
        defaultsTo: '$defaultWebPort',
        help:
            'Port to bind (default: $defaultWebPort). 0 binds an ephemeral port.',
      )
      ..addOption(
        'host',
        defaultsTo: '127.0.0.1',
        help:
            'Bind address. Defaults to loopback (127.0.0.1); non-loopback '
            'addresses require --token.',
      )
      ..addOption(
        'token',
        help:
            'Session auth token. Generated randomly per launch when omitted. '
            'Required when --host is non-loopback.',
      )
      ..addFlag(
        'open',
        defaultsTo: true,
        help: 'Automatically open the Web UI in your default browser.',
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
  String get name => 'web';

  @override
  String get description => 'Launch the local Glue Web UI in your browser.';

  @override
  Future<int> run() async {
    final portRaw = argResults!.option('port')!;
    final host = argResults!.option('host')!;
    final tokenArg = argResults!.option('token');
    final shouldOpen = argResults!.flag('open');
    final model = argResults!.option('model') ?? globalResults?.option('model');
    final reasoning =
        argResults!.option('reasoning') ?? globalResults?.option('reasoning');
    final debug =
        argResults!.flag('debug') || (globalResults?.flag('debug') ?? false);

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

    if (!address.isLoopback && (tokenArg == null || tokenArg.isEmpty)) {
      stderr.writeln(
        'Error: --host ${address.host} requires --token. Refusing to bind '
        'a non-loopback address without an explicit auth token.',
      );
      return ExitCodes.usage;
    }

    // Boot with requireCredentials: false so users can open glue web and
    // connect API-key or OAuth providers straight from the browser UI.
    final services = await ServiceLocator.create(
      model: model,
      reasoning: reasoning,
      debug: debug,
      requireCredentials: false,
    );

    final bridge = WebSessionBridge(services: services);
    final sessionsRoot = p.normalize(services.environment.sessionsDir);
    final webHost = WebHost(
      delegateFactory: bridge.createConnectionDelegate,
      sessionToken: tokenArg,
      attachmentResolver: (sessionId, filename) {
        final mime = mimeTypeForAttachmentFilename(filename);
        if (mime == null) return null;
        final sessionDir = p.normalize(p.join(sessionsRoot, sessionId));
        if (!p.isWithin(sessionsRoot, sessionDir)) return null;
        final bytes = SessionAttachmentStore.readBytesByFilename(
          sessionDir: sessionDir,
          filename: filename,
        );
        if (bytes == null) return null;
        return WebAttachmentData(bytes: bytes, mimeType: mime);
      },
      onError: debug ? stderr.writeln : null,
    );

    final int boundPort;
    try {
      boundPort = await webHost.start(address: address, port: port);
    } on SocketException catch (e) {
      stderr.writeln(
        'Error: failed to bind ${address.host}:$port: ${e.message}',
      );
      await _cleanupServices(bridge, services);
      return ExitCodes.failure;
    }

    final displayHost = address == InternetAddress.anyIPv4
        ? '127.0.0.1'
        : address.host;
    final url = 'http://$displayHost:$boundPort/?token=${webHost.sessionToken}';

    stdout.writeln(cliHeader('glue web', meta: 'local web workspace'));
    stdout.writeln();
    stdout.writeln(
      '  $markerOk ${styledOrPlain('url  ', (s) => s.gray)}  $url',
    );
    stdout.writeln(
      '  $markerInfo ${styledOrPlain('cwd  ', (s) => s.gray)}  '
      '${services.environment.shortenPath(services.environment.cwd)}',
    );
    stdout.writeln(
      '  $markerInfo ${styledOrPlain('model', (s) => s.gray)}  '
      '${services.config.activeModel}',
    );
    stdout.writeln(
      '  $markerInfo ${styledOrPlain('stop ', (s) => s.gray)}  Ctrl+C',
    );

    if (shouldOpen) {
      unawaited(openInBrowser(url));
    }

    final exitSignal = Completer<void>();
    final signalSubs = <StreamSubscription<ProcessSignal>>[];
    for (final sig in const [ProcessSignal.sigint, ProcessSignal.sigterm]) {
      try {
        signalSubs.add(
          sig.watch().listen((_) {
            if (!exitSignal.isCompleted) exitSignal.complete();
          }),
        );
      } on Object {
        // Signal unsupported on this platform; skip cleanly.
      }
    }

    try {
      await exitSignal.future;
    } finally {
      for (final sub in signalSubs) {
        await sub.cancel();
      }
      await webHost.stop();
      await _cleanupServices(bridge, services);
    }
    return 0;
  }

  Future<void> _cleanupServices(
    WebSessionBridge bridge,
    AppServices services,
  ) async {
    await bridge.shutdown();
    for (final tool in services.agent.tools.values) {
      await bestEffort(tool.dispose);
    }
    await bestEffort(services.runtimeSession.close);
    await bestEffort(services.mcpPool.close);
    await bestEffort(services.jobManager.shutdown);
    await bestEffort(services.obs.flush);
    await bestEffort(services.obs.close);
  }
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
