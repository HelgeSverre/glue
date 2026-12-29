import 'dart:async';
import 'dart:io';

import 'package:glue/src/acp/cli_acp_delegate.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_server/glue_server.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

/// Minimal LLM stub: pops one queued list of chunks per [stream] call.
class _MockLlmClient extends LlmClient {
  final List<List<LlmChunk>> responses = [];

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    if (responses.isEmpty) return;
    for (final chunk in responses.removeAt(0)) {
      yield chunk;
    }
  }
}

/// A mutating tool so the [PermissionGate] returns `ask` in confirm mode.
class _MutatingTool extends Tool {
  @override
  String get name => 'danger';

  @override
  String get description => 'A mutating tool that needs confirmation';

  @override
  List<ToolParameter> get parameters => const [];

  @override
  ToolTrust get trust => ToolTrust.command;

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async =>
      ToolResult(content: 'ran');
}

void main() {
  group('session ownership (ADR-0002)', () {
    test('createSession persists nothing to the session store', () async {
      // ACP sessions are ephemeral by decision: the editor client owns the
      // transcript, and persisting here would litter the human session store
      // and fight over its advisory lock. Fails if createSession starts
      // writing through SessionManager.
      final tempDir = Directory.systemTemp.createTempSync('acp_ephemeral_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final env = Environment.test(
        home: tempDir.path,
        cwd: tempDir.path,
        vars: {'ANTHROPIC_API_KEY': 'sk-test-fake-for-validation'},
      );
      env.ensureDirectories();

      final services = await ServiceLocator.create(environment: env);
      addTearDown(() async => services.obs.close());
      final delegate = CliAcpDelegate(services: services);

      final id = await delegate.createSession(
        const SessionNewParams(cwd: '/tmp'),
      );

      expect(id, isNotEmpty);
      expect(
        SessionStore.listSessions(env.sessionsDir),
        isEmpty,
        reason: 'ACP sessions must not appear in `glue session list`',
      );
    });

    test('persistSessions: true lazily writes transcript on prompt and releases lock on close', () async {
      final tempDir = Directory.systemTemp.createTempSync('acp_persist_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final env = Environment.test(
        home: tempDir.path,
        cwd: tempDir.path,
        vars: {'ANTHROPIC_API_KEY': 'sk-test-fake-for-validation'},
      );
      env.ensureDirectories();

      final llm = _MockLlmClient()
        ..responses.add([
          ThinkingDelta('thinking carefully'),
          TextDelta('hello from acp'),
          UsageInfo(inputTokens: 40, outputTokens: 12),
        ]);
      final agent = AgentCore(llm: llm, tools: const {});
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: const {},
        cwd: tempDir.path,
      );
      final manager = SessionManager(environment: env);
      final delegate = CliAcpDelegate.forTest(persistSessions: true)
        ..debugInstallSession(
          's-persist',
          agent: agent,
          gate: gate,
          sessionManager: manager,
          cwd: tempDir.path,
          modelRef: 'anthropic/claude-sonnet-5-6',
        );

      // Before the first prompt, nothing is persisted yet.
      expect(SessionStore.listSessions(env.sessionsDir), isEmpty);

      final events = await delegate
          .prompt(
            sessionId: 's-persist',
            userMessage: 'hi acp',
            requestPermission: (_) async => false,
          )
          .toList()
          .timeout(const Duration(seconds: 5));

      expect(
        events.whereType<AgentTextDelta>().map((e) => e.delta).join(),
        'hello from acp',
      );

      await delegate.closeSession('s-persist');

      final persisted = SessionStore.listSessions(env.sessionsDir);
      expect(persisted, hasLength(1));
      expect(
        persisted.single.terminationStatus,
        SessionTerminationStatus.completed,
      );
      final records = SessionStore.loadConversation(
        env.sessionDir(persisted.single.id),
      );
      expect(records.any((r) => r['type'] == 'user_message'), isTrue);
      expect(records.any((r) => r['type'] == 'assistant_thinking'), isTrue);
      expect(records.any((r) => r['type'] == 'assistant_message'), isTrue);
      expect(records.any((r) => r['type'] == 'usage'), isTrue);
    });
  });

  test(
    'permission-request error maps to a denial and unblocks the agent (H8)',
    () async {
      final call = ToolCall(
        id: const ToolCallId('tc-1'),
        name: 'danger',
        arguments: const {},
      );
      final tools = <String, Tool>{'danger': _MutatingTool()};
      final llm = _MockLlmClient()
        // First turn: the model asks to run the mutating tool.
        ..responses.add([ToolCallComplete(call)])
        // Second turn (after the denied result feeds back): plain text.
        ..responses.add([TextDelta('ok')]);
      final agent = AgentCore(llm: llm, tools: tools);
      final gate = PermissionGate(
        approvalMode: ApprovalMode.confirm,
        trustedTools: const {},
        tools: tools,
        cwd: '/tmp',
      );

      final delegate = CliAcpDelegate.forTest()
        ..debugInstallSession('s1', agent: agent, gate: gate);

      // requestPermission throws — mirrors the server error-completing the
      // pending permission when the client sends an error reply or drops.
      final events = await delegate
          .prompt(
            sessionId: 's1',
            userMessage: 'go',
            requestPermission: (_) async =>
                throw StateError('client error reply'),
          )
          .toList()
          .timeout(const Duration(seconds: 5));

      // The prompt completed (no hang) with a denied tool result, then the
      // agent's next turn produced text and finished.
      final results = events.whereType<AgentToolResult>().toList();
      expect(results, isNotEmpty);
      expect(
        results.every((r) => !r.result.success),
        isTrue,
        reason: 'the thrown permission request must resolve to a denial',
      );
      expect(
        events.whereType<AgentTextDelta>().map((e) => e.delta).join(),
        'ok',
      );
      expect(events.last, isA<AgentDone>());
    },
  );

  group('parseAcpMcpServers', () {
    test('parses stdio specs with ACP env list and map formats', () {
      final specs = parseAcpMcpServers([
        {
          'name': 'fs',
          'command': '/usr/bin/mcp-fs',
          'args': ['--root', '/tmp'],
          'env': [
            {'name': 'TOKEN', 'value': 'secret'},
            {'name': 'MODE', 'value': 'ro'},
          ],
          'cwd': '/workspace',
        },
        {
          'type': 'stdio',
          'id': 'git',
          'command': 'mcp-git',
          'env': {'GIT_DIR': '/repo/.git'},
        },
      ]);

      expect(specs, hasLength(2));
      final fs = specs[0] as McpStdioServerSpec;
      expect(fs.id, 'fs');
      expect(fs.command, '/usr/bin/mcp-fs');
      expect(fs.args, ['--root', '/tmp']);
      expect(fs.env, {'TOKEN': 'secret', 'MODE': 'ro'});
      expect(fs.workingDirectory, '/workspace');

      final git = specs[1] as McpStdioServerSpec;
      expect(git.id, 'git');
      expect(git.command, 'mcp-git');
      expect(git.args, isEmpty);
      expect(git.env, {'GIT_DIR': '/repo/.git'});
    });

    test('parses http and sse specs with ACP headers list and map formats', () {
      final specs = parseAcpMcpServers([
        {
          'type': 'http',
          'name': 'api',
          'url': 'https://mcp.example.com/v1',
          'headers': [
            {'name': 'Authorization', 'value': 'Bearer tok-123'},
            {'name': 'X-Tenant', 'value': 'acme'},
          ],
        },
        {
          'type': 'sse',
          'id': 'events',
          'url': 'https://events.example.com/sse',
          'headers': {'X-Api-Key': 'k-999'},
        },
      ]);

      expect(specs, hasLength(2));
      final api = specs[0] as McpUrlServerSpec;
      expect(api.id, 'api');
      expect(api.url, Uri.parse('https://mcp.example.com/v1'));
      expect(api.isWebSocket, isFalse);
      expect(api.headers, {
        'Authorization': 'Bearer tok-123',
        'X-Tenant': 'acme',
      });
      expect(api.auth, isA<McpBearerAuth>());
      expect((api.auth as McpBearerAuth).token, 'tok-123');

      final events = specs[1] as McpUrlServerSpec;
      expect(events.id, 'events');
      expect(events.url, Uri.parse('https://events.example.com/sse'));
      expect(events.headers, {'X-Api-Key': 'k-999'});
      expect(events.auth, isA<McpNoAuth>());
    });

    test('skips malformed entries gracefully while keeping valid ones', () {
      final specs = parseAcpMcpServers([
        // Missing name/id
        {'command': 'echo'},
        // Empty name
        {'name': '   ', 'command': 'echo'},
        // Neither command nor url
        {'name': 'empty'},
        // Ambiguous command + url with no type
        {'name': 'both', 'command': 'echo', 'url': 'https://example.com'},
        // Invalid args type
        {'name': 'bad-args', 'command': 'echo', 'args': 'not-a-list'},
        // Invalid url scheme / host
        {'type': 'http', 'name': 'bad-url', 'url': 'not a url'},
        {'type': 'http', 'name': 'ftp-url', 'url': 'ftp://example.com/mcp'},
        // Unsupported type
        {'type': 'grpc', 'name': 'grpc-srv', 'url': 'https://example.com'},
        // Valid entry survives
        {
          'name': 'good',
          'command': 'mcp-good',
          'args': ['--ok'],
        },
        // Duplicate id skipped
        {'name': 'good', 'command': 'mcp-dup'},
      ]);

      expect(specs, hasLength(1));
      final good = specs.single as McpStdioServerSpec;
      expect(good.id, 'good');
      expect(good.command, 'mcp-good');
      expect(good.args, ['--ok']);
    });
  });

  group('per-session ACP mcpServers lifecycle', () {
    test('createSession connects params.mcpServers, registers tools, and dispose closes pools', () async {
      final tempDir = Directory.systemTemp.createTempSync('acp_mcp_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final env = Environment.test(
        home: tempDir.path,
        cwd: tempDir.path,
        vars: {'ANTHROPIC_API_KEY': 'sk-test-fake-for-validation'},
      );
      env.ensureDirectories();

      final services = await ServiceLocator.create(environment: env);
      addTearDown(() async => services.obs.close());

      final createdTransports = <_FakeMcpTransport>[];
      final delegate = CliAcpDelegate(
        services: services,
        mcpClientFactory: (spec, _) async {
          final transport = _FakeMcpTransport(
            serverName: spec.id,
            tools: [
              {
                'name': 'ping',
                'description': 'Ping ${spec.id}',
                'inputSchema': {'type': 'object'},
              },
            ],
          );
          createdTransports.add(transport);
          return McpClient(transport: transport);
        },
      );
      addTearDown(delegate.dispose);

      final sessionId = await delegate.createSession(
        const SessionNewParams(
          cwd: '/tmp',
          mcpServers: [
            {
              'name': 'demo',
              'command': '/fake/mcp-demo',
              'args': ['--stdio'],
            },
            // Malformed entry must not crash session/new.
            {'name': 'broken'},
          ],
        ),
      );

      final tools = delegate.debugSessionTools(sessionId);
      expect(tools, isNotNull);
      expect(tools!.containsKey('demo__ping'), isTrue);
      expect(createdTransports, hasLength(1));
      expect(createdTransports.single.closed, isFalse);

      // Execute the registered MCP tool directly to verify wiring.
      final toolResult = await tools['demo__ping']!.execute(const {});
      expect(toolResult.success, isTrue);
      expect(toolResult.content, 'pong:demo');

      // dispose() closes the per-session pool and underlying transport.
      await delegate.dispose();
      expect(createdTransports.single.closed, isTrue);
      expect(delegate.debugSessionMcpPool(sessionId), isNull);
    });

    test('createSession bounds slow MCP server startup and cleans up on closeSession', () async {
      final tempDir = Directory.systemTemp.createTempSync('acp_mcp_timeout_');
      addTearDown(() => tempDir.deleteSync(recursive: true));
      final env = Environment.test(
        home: tempDir.path,
        cwd: tempDir.path,
        vars: {'ANTHROPIC_API_KEY': 'sk-test-fake-for-validation'},
      );
      env.ensureDirectories();

      final services = await ServiceLocator.create(environment: env);
      addTearDown(() async => services.obs.close());

      final createdTransports = <_FakeMcpTransport>[];
      final delegate = CliAcpDelegate(
        services: services,
        mcpConnectTimeout: const Duration(milliseconds: 50),
        mcpClientFactory: (spec, _) async {
          final transport = _FakeMcpTransport(
            serverName: spec.id,
            neverRespond: spec.id == 'hanging',
            tools: [
              {
                'name': 'ok',
                'description': 'Fast tool',
                'inputSchema': {'type': 'object'},
              },
            ],
          );
          createdTransports.add(transport);
          return McpClient(transport: transport);
        },
      );
      addTearDown(delegate.dispose);

      final sw = Stopwatch()..start();
      final sessionId = await delegate.createSession(
        const SessionNewParams(
          cwd: '/tmp',
          mcpServers: [
            {'name': 'fast', 'command': '/fake/fast'},
            {'name': 'hanging', 'command': '/fake/hanging'},
          ],
        ),
      );
      sw.stop();

      expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
      final tools = delegate.debugSessionTools(sessionId)!;
      expect(tools.containsKey('fast__ok'), isTrue);

      await delegate.closeSession(sessionId);
      expect(createdTransports.every((t) => t.closed), isTrue);
    });
  });
}

class _FakeMcpTransport implements JsonRpcTransport {
  _FakeMcpTransport({
    required this.serverName,
    this.tools = const [],
    this.neverRespond = false,
  });

  final String serverName;
  final List<Map<String, Object?>> tools;
  final bool neverRespond;
  final _incoming = StreamController<JsonRpcMessage>.broadcast();
  bool closed = false;

  @override
  Stream<JsonRpcMessage> get incoming => _incoming.stream;

  @override
  void send(JsonRpcMessage message) {
    if (closed || neverRespond) return;
    if (message is! JsonRpcRequest) return;
    scheduleMicrotask(() {
      if (closed) return;
      switch (message.method) {
        case McpMethod.initialize:
          _incoming.add(
            JsonRpcResponse(
              id: message.id,
              result: {
                'protocolVersion': mcpProtocolVersion,
                'serverInfo': {'name': serverName, 'version': '1.0.0'},
                'capabilities': const {
                  'tools': {'listChanged': false},
                },
              },
            ),
          );
        case McpMethod.toolsList:
          _incoming.add(
            JsonRpcResponse(id: message.id, result: {'tools': tools}),
          );
        case McpMethod.toolsCall:
          _incoming.add(
            JsonRpcResponse(
              id: message.id,
              result: {
                'content': [
                  {'type': 'text', 'text': 'pong:$serverName'},
                ],
                'isError': false,
              },
            ),
          );
      }
    });
  }

  @override
  Future<void> close() async {
    if (closed) return;
    closed = true;
    await _incoming.close();
  }
}
