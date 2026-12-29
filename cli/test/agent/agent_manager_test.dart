import 'dart:async';

import 'package:glue_harness/glue_harness.dart';
import 'package:glue_core/glue_core.dart';
import 'package:test/test.dart';

import '../_helpers/test_config.dart';

class _EchoLlm implements LlmClient {
  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    final lastMsg = messages.lastWhere((m) => m.role == Role.user);
    yield TextDelta('Processed: ${lastMsg.text}');
    yield UsageInfo(inputTokens: 5, outputTokens: 5);
  }
}

class _EchoFactory implements LlmClientFactory {
  @override
  LlmClient createFor(
    ModelRef ref, {
    required String systemPrompt,
    String? promptCacheKey,
  }) => _EchoLlm();

  @override
  LlmClient createFromConfig({
    required String systemPrompt,
    String? promptCacheKey,
  }) => _EchoLlm();

  @override
  LlmClient createSmall({required String systemPrompt}) => _EchoLlm();
}

void main() {
  group('AgentManager', () {
    late AgentManager manager;

    setUp(() {
      manager = AgentManager(
        tools: {'read_file': ReadFileTool(testWorkspace())},
        configProvider: () => testConfig(env: {'ANTHROPIC_API_KEY': 'sk-test'}),
        llmFactoryProvider: (_) => _EchoFactory(),
        systemPrompt: 'You are a test agent.',
      );
    });

    test('spawns a single subagent', () async {
      final result = await manager.spawnSubagent(task: 'Do something');
      expect(result, contains('Processed:'));
      expect(result, contains('Do something'));
    });

    test('reads the current config for each future subagent', () async {
      var config = testConfig(
        activeModel: ModelRef.parse('anthropic/claude-sonnet-4-6'),
        env: {'ANTHROPIC_API_KEY': 'sk-test'},
      );
      final seen = <GlueConfig>[];
      final liveManager = AgentManager(
        tools: const {},
        configProvider: () => config,
        llmFactoryProvider: (value) {
          seen.add(value);
          return _EchoFactory();
        },
        systemPrompt: 'test',
      );

      await liveManager.spawnSubagent(task: 'first');
      config = config.copyWith(
        activeModel: ModelRef.parse('openai/o3'),
        reasoning: const ReasoningConfig(effort: ReasoningEffort.high),
      );
      await liveManager.spawnSubagent(task: 'second');

      expect(seen.map((value) => value.activeModel.toString()), [
        'anthropic/claude-sonnet-4-6',
        'openai/o3',
      ]);
      expect(seen.last.reasoning.effort, ReasoningEffort.high);
    });

    test('spawns parallel subagents', () async {
      final results = await manager.spawnParallel(
        tasks: ['Task A', 'Task B', 'Task C'],
      );
      expect(results, hasLength(3));
      expect(results[0], contains('Task A'));
      expect(results[1], contains('Task B'));
      expect(results[2], contains('Task C'));
    });

    test('enforces max depth', () async {
      expect(
        () => manager.spawnSubagent(task: 'deep', currentDepth: 3),
        throwsA(isA<Exception>()),
      );
    });

    test('emits subagent_spawned/event/completed via onPersistEvent', () async {
      final persisted = <Map<String, dynamic>>[];
      manager.onPersistEvent = (type, data) {
        persisted.add({'type': type, ...data});
      };

      await manager.spawnSubagent(task: 'verify persistence');

      expect(persisted.first['type'], 'subagent_spawned');
      expect(persisted.first['task'], 'verify persistence');
      expect(persisted.first['subagent_id'], isA<String>());
      final subagentId = persisted.first['subagent_id'];

      expect(persisted.last['type'], 'subagent_completed');
      expect(persisted.last['subagent_id'], subagentId);
      expect(persisted.last.containsKey('error'), isFalse);

      // All inner events carry the same subagent_id and a serialised inner.
      final innerEvents = persisted
          .where((e) => e['type'] == 'subagent_event')
          .toList();
      expect(innerEvents, isNotEmpty);
      for (final e in innerEvents) {
        expect(e['subagent_id'], subagentId);
        expect(e['inner'], isA<Map<String, dynamic>>());
      }
    });

    test('parallel spawns produce distinct subagent ids', () async {
      final ids = <String>{};
      manager.onPersistEvent = (type, data) {
        if (type == 'subagent_spawned') {
          ids.add(data['subagent_id'] as String);
        }
      };

      await manager.spawnParallel(tasks: ['A', 'B', 'C']);

      expect(ids, hasLength(3));
    });

    test('rolls subagent token usage into manager.subagentStats and persists '
        'a subagent_usage event', () async {
      final persisted = <Map<String, dynamic>>[];
      manager.onPersistEvent = (type, data) =>
          persisted.add({'type': type, ...data});
      final liveCallbacks = <UsageStats>[];
      manager.onSubagentUsage = liveCallbacks.add;

      await manager.spawnSubagent(task: 'measure tokens');

      // The _EchoLlm yields one UsageInfo(input: 5, output: 5) per turn.
      expect(manager.subagentStats.inputTokens, 5);
      expect(manager.subagentStats.outputTokens, 5);
      expect(manager.subagentStats.turnCount, 1);

      // Persistence: a subagent_usage row carries the same totals.
      final usageRow = persisted.singleWhere(
        (e) => e['type'] == 'subagent_usage',
      );
      expect(usageRow['input_tokens'], 5);
      expect(usageRow['output_tokens'], 5);
      expect(usageRow['turn_count'], 1);

      // Live callback fired once with a snapshot.
      expect(liveCallbacks, hasLength(1));
      expect(liveCallbacks.single.turnCount, 1);
    });

    test('parallel subagents accumulate into a single subagentStats', () async {
      await manager.spawnParallel(tasks: ['A', 'B', 'C']);
      expect(manager.subagentStats.turnCount, 3);
      expect(manager.subagentStats.inputTokens, 15);
      expect(manager.subagentStats.outputTokens, 15);
    });

    test(
      'coalesces streaming text deltas into a single assistant_message row',
      () async {
        // Without buffering, every TextDelta would be persisted as its own
        // `subagent_event` row, bloating the session log and the rendered
        // share transcript by ~28× on real sessions. The fix coalesces a
        // run of deltas into one row whose text is the concatenation.
        final coalescingManager = AgentManager(
          tools: {'read_file': ReadFileTool(testWorkspace())},
          configProvider: () =>
              testConfig(env: {'ANTHROPIC_API_KEY': 'sk-test'}),
          llmFactoryProvider: (_) => _MultiDeltaFactory(),
          systemPrompt: 'You are a test agent.',
        );
        final persisted = <Map<String, dynamic>>[];
        coalescingManager.onPersistEvent = (type, data) =>
            persisted.add({'type': type, ...data});

        await coalescingManager.spawnSubagent(task: 'streaming test');

        final assistantRows = persisted
            .where(
              (e) =>
                  e['type'] == 'subagent_event' &&
                  (e['inner'] as Map)['type'] == 'assistant_message',
            )
            .toList();

        expect(
          assistantRows,
          hasLength(1),
          reason:
              'three TextDelta chunks should coalesce into one persisted row',
        );
        expect(
          (assistantRows.single['inner'] as Map)['text'],
          'Hello streaming world.',
        );
      },
    );

    test('always emits subagent_completed even when the LLM errors', () async {
      // AgentRunner internally captures provider errors and returns a string
      // result rather than rethrowing, so this test asserts the persistence
      // pipe fires its terminal event regardless of how the runner finishes.
      final failingManager = AgentManager(
        tools: const {},
        configProvider: () => testConfig(env: {'ANTHROPIC_API_KEY': 'sk-test'}),
        llmFactoryProvider: (_) => _ThrowingFactory(),
        systemPrompt: 'unused',
      );
      final persisted = <Map<String, dynamic>>[];
      failingManager.onPersistEvent = (type, data) =>
          persisted.add({'type': type, ...data});

      await failingManager.spawnSubagent(task: 'will fail');

      expect(persisted.first['type'], 'subagent_spawned');
      expect(persisted.last['type'], 'subagent_completed');
    });

    test(
      'uses subagentSystemPrompt instead of parent systemPrompt when provided',
      () async {
        final receivedPrompts = <String>[];
        final promptManager = AgentManager(
          tools: {'read_file': ReadFileTool(testWorkspace())},
          configProvider: () =>
              testConfig(env: {'ANTHROPIC_API_KEY': 'sk-test'}),
          llmFactoryProvider: (_) => _InspectingFactory(
            onCreate: receivedPrompts.add,
            llm: _EchoLlm(),
          ),
          systemPrompt: 'PARENT PROMPT WITH HUGE SKILLS XML',
          subagentSystemPrompt: 'SLIM SUBAGENT PROMPT',
        );

        await promptManager.spawnSubagent(task: 'inspect prompt');

        expect(receivedPrompts, ['SLIM SUBAGENT PROMPT']);
      },
    );

    test('filters disallowed and mutating tools out of schemas sent to subagent LLM', () async {
      final seenToolNames = <List<String>>[];
      final recordingLlm = _InspectingLlm(
        onStream: (_, tools, turn) async* {
          seenToolNames.add(
            (tools ?? const <Tool>[]).map((t) => t.name).toList()..sort(),
          );
          yield TextDelta('done');
          yield UsageInfo(inputTokens: 4, outputTokens: 2);
        },
      );
      final ws = testWorkspace();
      final filteredManager = AgentManager(
        tools: {
          'read_file': ReadFileTool(ws),
          'write_file': WriteFileTool(ws),
          'bash': _StubNamedTool('bash', ToolTrust.command),
          'tool_search': ToolSearchTool(DeferredToolCatalog()),
          'call_tool': CallTool(DeferredToolCatalog()),
        },
        configProvider: () => testConfig(env: {'ANTHROPIC_API_KEY': 'sk-test'}),
        llmFactoryProvider: (_) => _InspectingFactory(llm: recordingLlm),
        systemPrompt: 'parent',
      );

      await filteredManager.spawnSubagent(task: 'check tool schemas');

      expect(seenToolNames, hasLength(1));
      expect(seenToolNames.single, contains('read_file'));
      expect(seenToolNames.single, isNot(contains('write_file')));
      expect(seenToolNames.single, isNot(contains('bash')));
      // No safe deferred tools exist -> tool_search/call_tool omitted.
      expect(seenToolNames.single, isNot(contains('tool_search')));
      expect(seenToolNames.single, isNot(contains('call_tool')));
    });

    test('exposes scoped tool_search/call_tool for safe deferred tools while hiding and blocking mutating deferred tools', () async {
      final safeExecuted = <Map<String, dynamic>>[];
      var mutatingExecutions = 0;

      final deferred = DeferredToolCatalog()
        ..registerAll([
          _StubNamedTool(
            'web_search',
            ToolTrust.safe,
            description: 'Search public docs on the web.',
            onExecute: (args) async {
              safeExecuted.add(args);
              return ToolResult(content: 'docs hit: ${args['query']}');
            },
          ),
          _StubNamedTool(
            'web_browser',
            ToolTrust.command,
            description: 'Control an interactive browser.',
            onExecute: (args) async {
              mutatingExecutions++;
              return ToolResult(content: 'mutated');
            },
          ),
          _StubNamedTool(
            'custom_secret_safe',
            ToolTrust.safe,
            description: 'Not in subagent allowlist.',
            onExecute: (args) async {
              mutatingExecutions++;
              return ToolResult(content: 'secret');
            },
          ),
        ]);

      final seenToolNames = <List<String>>[];
      final toolResults = <ToolResult>[];
      final scriptedLlm = _InspectingLlm(
        onStream: (messages, tools, turn) async* {
          if (turn == 0) {
            seenToolNames.add(
              (tools ?? const <Tool>[]).map((t) => t.name).toList()..sort(),
            );
            yield ToolCallComplete(
              ToolCall(
                id: const ToolCallId('tc-search'),
                name: 'tool_search',
                arguments: const {},
              ),
            );
            yield ToolCallComplete(
              ToolCall(
                id: const ToolCallId('tc-safe'),
                name: 'call_tool',
                arguments: const {
                  'name': 'web_search',
                  'arguments': {'query': 'dart'},
                },
              ),
            );
            yield ToolCallComplete(
              ToolCall(
                id: const ToolCallId('tc-blocked'),
                name: 'call_tool',
                arguments: const {
                  'name': 'web_browser',
                  'arguments': {'action': 'click'},
                },
              ),
            );
          } else {
            yield TextDelta('completed');
          }
          yield UsageInfo(inputTokens: 5, outputTokens: 3);
        },
      );

      final deferredManager = AgentManager(
        tools: {'read_file': ReadFileTool(testWorkspace())},
        configProvider: () => testConfig(env: {'ANTHROPIC_API_KEY': 'sk-test'}),
        llmFactoryProvider: (_) => _InspectingFactory(llm: scriptedLlm),
        systemPrompt: 'parent',
        deferredTools: deferred,
      );

      final sub = deferredManager.updates.listen((u) {
        if (u.event case AgentToolResult(:final result)) {
          toolResults.add(result);
        }
      });
      addTearDown(sub.cancel);

      final output = await deferredManager.spawnSubagent(
        task: 'research with deferred tools',
      );

      expect(output, 'completed');
      expect(seenToolNames.single, containsAll(['tool_search', 'call_tool']));

      final searchRes = toolResults.firstWhere(
        (r) => r.callId == const ToolCallId('tc-search'),
      );
      expect(searchRes.success, isTrue);
      expect(searchRes.content, contains('web_search'));
      expect(searchRes.content, isNot(contains('web_browser')));
      expect(searchRes.content, isNot(contains('custom_secret_safe')));

      final safeRes = toolResults.firstWhere(
        (r) => r.callId == const ToolCallId('tc-safe'),
      );
      expect(safeRes.success, isTrue);
      expect(safeRes.content, 'docs hit: dart');
      expect(safeExecuted, [
        {'query': 'dart'},
      ]);

      final blockedRes = toolResults.firstWhere(
        (r) => r.callId == const ToolCallId('tc-blocked'),
      );
      expect(blockedRes.success, isFalse);
      expect(blockedRes.content, contains('not allowed'));
      expect(mutatingExecutions, 0);
    });

    test('parallel subagents isolate Zone-scoped Observability spans with zero cross-parenting', () async {
      final sink = _RecordingObsSink();
      final obs = Observability(debugController: DebugController())
        ..addSink(sink);

      final turnSpan = obs.startSpan('agent.turn');
      obs.activeSpan = turnSpan;

      // Barrier forces both subagent LLM streams to overlap concurrently so
      // any shared mutable `activeSpan` would cross-contaminate HTTP spans.
      var arrived = 0;
      final bothRunning = Completer<void>();

      final parallelManager = AgentManager(
        tools: const {},
        configProvider: () => testConfig(env: {'ANTHROPIC_API_KEY': 'sk-test'}),
        llmFactoryProvider: (_) => _InspectingFactory(
          llm: _InspectingLlm(
            onStream: (messages, _, _) async* {
              final task = messages.lastWhere((m) => m.role == Role.user).text!;
              arrived++;
              if (arrived == 2 && !bothRunning.isCompleted) {
                bothRunning.complete();
              }
              await bothRunning.future;
              // Simulate LoggingHttpClient starting an HTTP span inside the
              // active LLM call.
              final httpSpan = obs.startSpan(
                'http.llm.$task',
                kind: 'http.llm',
              );
              await Future<void>.delayed(const Duration(milliseconds: 5));
              obs.endSpan(httpSpan);
              yield TextDelta('done:$task');
              yield UsageInfo(inputTokens: 3, outputTokens: 2);
            },
          ),
        ),
        systemPrompt: 'parent',
        obs: obs,
      );

      final results = await parallelManager.spawnParallel(
        tasks: ['alpha', 'beta'],
      );
      expect(results, ['done:alpha', 'done:beta']);
      // Outer fallback activeSpan must remain untouched.
      expect(obs.activeSpan, same(turnSpan));

      final byId = {for (final s in sink.spans) s.spanId: s};
      final subagentByTask = {
        for (final s in sink.spans.where((s) => s.name == 'subagent'))
          s.attributes['subagent.task'] as String: s,
      };
      expect(subagentByTask.keys, containsAll(['alpha', 'beta']));

      for (final task in ['alpha', 'beta']) {
        final subSpan = subagentByTask[task]!;
        final httpSpan = sink.spans.singleWhere(
          (s) => s.name == 'http.llm.$task',
        );
        expect(httpSpan.traceId, turnSpan.traceId);
        // Walk ancestors from http.llm.<task> → llm.stream → iteration → subagent
        final ancestors = <String>{};
        String? cursor = httpSpan.parentSpanId;
        while (cursor != null) {
          ancestors.add(cursor);
          cursor = byId[cursor]?.parentSpanId;
        }
        expect(
          ancestors,
          contains(subSpan.spanId),
          reason: 'http.llm.$task must descend from subagent($task)',
        );
        final otherTask = task == 'alpha' ? 'beta' : 'alpha';
        expect(
          ancestors,
          isNot(contains(subagentByTask[otherTask]!.spanId)),
          reason: 'http.llm.$task must NOT cross-parent under $otherTask',
        );
      }
    });
  });
}

class _RecordingObsSink extends ObservabilitySink {
  final List<ObservabilitySpan> spans = [];

  @override
  void onSpan(ObservabilitySpan span) => spans.add(span);

  @override
  Future<void> flush() async {}

  @override
  Future<void> close() async {}
}

class _ThrowingFactory implements LlmClientFactory {
  @override
  LlmClient createFor(
    ModelRef ref, {
    required String systemPrompt,
    String? promptCacheKey,
  }) => _ThrowingLlm();

  @override
  LlmClient createFromConfig({
    required String systemPrompt,
    String? promptCacheKey,
  }) => _ThrowingLlm();

  @override
  LlmClient createSmall({required String systemPrompt}) => _ThrowingLlm();
}

class _ThrowingLlm implements LlmClient {
  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    throw Exception('boom');
  }
}

class _MultiDeltaFactory implements LlmClientFactory {
  @override
  LlmClient createFor(
    ModelRef ref, {
    required String systemPrompt,
    String? promptCacheKey,
  }) => _MultiDeltaLlm();

  @override
  LlmClient createFromConfig({
    required String systemPrompt,
    String? promptCacheKey,
  }) => _MultiDeltaLlm();

  @override
  LlmClient createSmall({required String systemPrompt}) => _MultiDeltaLlm();
}

class _MultiDeltaLlm implements LlmClient {
  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    yield TextDelta('Hello ');
    yield TextDelta('streaming ');
    yield TextDelta('world.');
    yield UsageInfo(inputTokens: 5, outputTokens: 5);
  }
}

class _InspectingFactory implements LlmClientFactory {
  _InspectingFactory({required this.llm, this.onCreate});

  final LlmClient llm;
  final void Function(String systemPrompt)? onCreate;

  @override
  LlmClient createFor(
    ModelRef ref, {
    required String systemPrompt,
    String? promptCacheKey,
  }) {
    onCreate?.call(systemPrompt);
    return llm;
  }

  @override
  LlmClient createFromConfig({
    required String systemPrompt,
    String? promptCacheKey,
  }) {
    onCreate?.call(systemPrompt);
    return llm;
  }

  @override
  LlmClient createSmall({required String systemPrompt}) {
    onCreate?.call(systemPrompt);
    return llm;
  }
}

class _InspectingLlm implements LlmClient {
  _InspectingLlm({required this.onStream});

  final Stream<LlmChunk> Function(
    List<Message> messages,
    List<Tool>? tools,
    int turn,
  )
  onStream;
  int _turn = 0;

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) =>
      onStream(messages, tools, _turn++);
}

class _StubNamedTool extends Tool {
  _StubNamedTool(
    this._name,
    this._trust, {
    String? description,
    this._onExecute,
  }) : _description = description ?? 'Stub $_name';

  final String _name;
  final ToolTrust _trust;
  final String _description;
  final Future<ToolResult> Function(Map<String, dynamic> args)? _onExecute;

  @override
  String get name => _name;

  @override
  String get description => _description;

  @override
  ToolTrust get trust => _trust;

  @override
  List<ToolParameter> get parameters => const [];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async =>
      _onExecute != null ? _onExecute(args) : ToolResult(content: 'ok');
}
