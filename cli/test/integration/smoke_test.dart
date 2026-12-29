import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

import '../_helpers/test_config.dart';

/// Fake LLM that exercises the full stack without network calls.
class _MockLlm implements LlmClient {
  int _calls = 0;

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    _calls++;
    final last = messages.lastWhere((m) => m.role == Role.user);
    final text = last.text ?? '';

    if (_calls == 1 && text.contains('read')) {
      yield TextDelta('I\'ll read that file. ');
      yield ToolCallComplete(
        ToolCall(
          id: ToolCallId('tc_$_calls'),
          name: 'read_file',
          arguments: {'path': 'pubspec.yaml'},
        ),
      );
      yield UsageInfo(inputTokens: 20, outputTokens: 10);
    } else {
      yield TextDelta('Done with the task.');
      yield UsageInfo(inputTokens: 10, outputTokens: 5);
    }
  }
}

class _MockFactory implements LlmClientFactory {
  @override
  LlmClient createFor(
    ModelRef ref, {
    required String systemPrompt,
    String? promptCacheKey,
  }) => _MockLlm();

  @override
  LlmClient createFromConfig({
    required String systemPrompt,
    String? promptCacheKey,
  }) => _MockLlm();

  @override
  LlmClient createSmall({required String systemPrompt}) => _MockLlm();
}

void main() {
  group('End-to-end smoke', () {
    test('AgentRunner completes a tool-using conversation', () async {
      final core = AgentCore(
        llm: _MockLlm(),
        tools: {'read_file': ReadFileTool(testWorkspace())},
        modelId: 'test-model',
      );
      final runner = AgentRunner(
        core: core,
        policy: ToolApprovalPolicy.autoApproveAll,
      );
      final result = await runner.runToCompletion('Please read pubspec.yaml');
      expect(result, contains('Done with the task'));
      expect(core.stats.totalTokens, greaterThan(0));
    });

    test('AgentManager spawns parallel subagents', () async {
      final manager = AgentManager(
        tools: {'read_file': ReadFileTool(testWorkspace())},
        configProvider: () => testConfig(env: {'ANTHROPIC_API_KEY': 'sk-test'}),
        llmFactoryProvider: (_) => _MockFactory(),
        systemPrompt: 'test',
      );

      final results = await manager.spawnParallel(
        tasks: ['Task 1', 'Task 2', 'Task 3'],
      );
      expect(results, hasLength(3));
      for (final r in results) {
        expect(r, contains('Done'));
      }
    });
  });
}
