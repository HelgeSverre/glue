import 'dart:convert';
import 'dart:io';

import 'package:glue/glue.dart';
import 'package:glue/src/commands/slash/compact.dart';
import 'package:glue/src/commands/slash_command_context.dart';
import 'package:glue/src/conversation/entry.dart';
import 'package:glue/src/services/approval_state.dart';
import 'package:glue/src/services/conversation_settings_controller.dart';
import 'package:glue/src/services/conversation_view.dart';
import 'package:glue/src/services/lifecycle.dart';
import 'package:glue/src/ui/dock_manager.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _CompactingStubLlm implements LlmClient {
  String? lastPrompt;

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    lastPrompt = messages.last.text;
    yield TextDelta(
      '## Objective\n- Test manual /compact.\n\n'
      '## Progress\n### Done\n- [x] Ran turns.\n\n'
      '## Next Steps\n1. Continue cleanly.\n',
    );
    yield UsageInfo(inputTokens: 200, outputTokens: 60);
  }
}

void main() {
  group('CompactCommand', () {
    late Directory tmpDir;
    late Environment env;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('glue_compact_cmd_');
      env = Environment.test(home: tmpDir.path, cwd: tmpDir.path)
        ..ensureDirectories();
    });

    tearDown(() => tmpDir.deleteSync(recursive: true));

    ConversationView makeConversationView(List<ConversationEntry> blocks) {
      final groups = <String, SubagentGroup>{};
      return ConversationView(
        blocks: blocks,
        subagentGroups: groups,
        streamingTextGetter: () => '',
        render: () {},
        resetStreamingText: () {},
        clearScreen: () {},
        resetScrollOffset: () {},
        clearToolUi: () {},
        clearSubagentGroups: groups.clear,
      );
    }

    SlashCommandContext makeContext({
      required AgentCore agent,
      required SessionManager session,
      required ConversationView conversation,
      bool isIdle = true,
    }) {
      return SlashCommandContext(
        configGetter: () => null,
        llmFactoryGetter: () => null,
        agentGetter: () => agent,
        cwdGetter: () => env.cwd,
        modelIdGetter: () => 'qwen4-35b-a3b',
        isIdleGetter: () => isIdle,
        environment: env,
        session: session,
        skills: SkillRuntime(
          cwd: env.cwd,
          extraPathsProvider: () => const [],
          environment: env,
        ),
        debug: null,
        dockManager: DockManager(),
        editor: TextAreaEditor(),
        mcpPool: McpClientPool(
          config: const McpConfig(),
          credentials: CredentialStore(
            path: env.credentialsPath,
            env: const {},
          ),
        ),
        autoApprovedTools: <String>{},
        ensureSession: () {},
        backfillTitle: (_) {},
        switchModel: (_) => '',
        conversation: conversation,
        approval: ApprovalState(ApprovalMode.confirm),
        lifecycle: Lifecycle(onExit: () {}),
        panels: ModalSurface(panelStack: <PanelOverlay>[], render: () {}),
        commandsGetter: () => const [],
      );
    }

    test('refuses to run while a turn is active', () {
      final llm = _CompactingStubLlm();
      final agent = AgentCore(llm: llm, tools: {});
      agent.contextManager = ContextManager.standard(
        budget: ContextBudget.resolve(),
      );
      final session = SessionManager(environment: env);
      final convView = makeConversationView(<ConversationEntry>[]);

      final cmd = CompactCommand(
        makeContext(
          agent: agent,
          session: session,
          conversation: convView,
          isIdle: false,
        ),
      );
      expect(
        cmd.execute(const []),
        contains('Cannot compact while a turn is running'),
      );
    });

    test('runs manual /compact with focus, persists compaction event, and updates budget on model switch', () async {
      final llm = _CompactingStubLlm();
      final agent = AgentCore(llm: llm, tools: {});
      agent.contextManager = ContextManager.standard(
        budget: const ContextBudget(
          contextWindowTokens: 65536,
          maxOutputTokens: 8192,
          reserveTokens: 16000,
          keepRecentTokens: 100,
        ),
      );
      final store = SessionStore(
        sessionDir: p.join(env.sessionsDir, 'test-compact-session'),
        meta: SessionMeta(
          id: const SessionId('test-compact-session'),
          glueVersion: '0.9.1',
          cwd: env.cwd,
          modelRef: 'malm/qwen4-35b-a3b',
          startTime: DateTime.now().toUtc(),
        ),
      );
      final session = SessionManager(environment: env, sessionStore: store);
      final blocks = <ConversationEntry>[];
      final convView = makeConversationView(blocks);

      final creds = CredentialStore(path: env.credentialsPath, env: const {});
      var cfg = GlueConfig(
        activeModel: ModelRef.parse('openai/gpt-6.2-sol'),
        catalogData: bundledCatalog,
        credentials: creds,
        adapters: buildProviderAdapters(credentialStore: creds),
      );
      final controller = ConversationSettingsController(
        configGetter: () => cfg,
        configSetter: (next) => cfg = next,
        modelIdSetter: (_) {},
        agent: agent,
        session: session,
        systemPrompt: 'sys',
        configWriter: ConversationConfigWriter(env.configYamlPath),
        ensureSession: () {},
        clientBuilder: (_, _) => llm,
      );

      agent.addMessage(Message.user('Old message ' * 120));
      agent.addMessage(Message.assistant(text: 'Old reply ' * 120));
      agent.addMessage(Message.user('Recent message'));
      agent.addMessage(Message.assistant(text: 'Recent reply'));

      final cmd = CompactCommand(
        makeContext(agent: agent, session: session, conversation: convView),
      );

      final immediate = cmd.execute(['preserve', 'API', 'contract']);
      expect(immediate, 'Compacting conversation…');

      await Future<void>.delayed(const Duration(milliseconds: 50));

      expect(llm.lastPrompt, contains('preserve API contract'));
      expect(agent.contextManager!.activeCompaction, isNotNull);
      expect(agent.contextManager!.activeCompaction!.reason, 'manual');

      // Persisted into conversation.jsonl!
      final logFile = File(p.join(store.sessionDir, 'conversation.jsonl'));
      final lines = logFile
          .readAsLinesSync()
          .where((l) => l.trim().isNotEmpty)
          .map((l) => jsonDecode(l) as Map<String, dynamic>)
          .toList();
      expect(lines.any((e) => e['type'] == 'compaction'), isTrue);

      // Switching model via controller refreshes the ContextBudget!
      final switchResult = controller.selectModel(
        ModelRef.parse('anthropic/claude-sonnet-5-6'),
        origin: SettingsChangeOrigin.sessionRestore,
      );
      expect(switchResult.applied, isTrue);
      final sonnetWindow = cfg.resolveModel(cfg.activeModel).def.contextWindow!;
      expect(agent.contextManager!.budget.contextWindowTokens, sonnetWindow);
    });
  });
}
