import 'dart:async';
import 'dart:io';

import 'package:glue/src/acp/cli_acp_delegate.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_server/glue_server.dart';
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
}
