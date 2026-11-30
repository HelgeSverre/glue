import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

/// Unit tests for the transcript → conversation rebuild, independent of the
/// session store. `SessionManager.resumeSession` covers the end-to-end path;
/// these pin the rules that are easy to break when touching the replay.
class _NoopLlm implements LlmClient {
  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {
    yield TextDelta('ok');
  }
}

AgentCore _agent() => AgentCore(llm: _NoopLlm(), tools: const {});

Map<String, dynamic> _user(String text) => {
  'type': 'user_message',
  'text': text,
};
Map<String, dynamic> _assistant(String text) => {
  'type': 'assistant_message',
  'text': text,
};
Map<String, dynamic> _toolCall(String id, String name) => {
  'type': 'tool_call',
  'id': id,
  'name': name,
  'arguments': {'command': 'ls'},
};
Map<String, dynamic> _toolResult(
  String id,
  String content, {
  String? summary,
}) => {
  'type': 'tool_result',
  'call_id': id,
  'content': content,
  'summary': ?summary,
};

void main() {
  group('conversation rebuild', () {
    test('user and assistant turns become messages in order', () {
      final agent = _agent();
      final replay = replayEventsIntoAgent([
        _user('hi'),
        _assistant('hello'),
      ], agent);

      expect(agent.conversation.map((m) => m.role), [
        Role.user,
        Role.assistant,
      ]);
      expect(replay.userCount, 1);
      expect(replay.assistantCount, 1);
      expect(replay.firstUserMessage, 'hi');
      expect(replay.latestUserMessage, 'hi');
      expect(replay.firstAssistantMessage, 'hello');
    });

    test('a tool call and its result are replayed as one assistant turn', () {
      final agent = _agent();
      final replay = replayEventsIntoAgent([
        _user('list files'),
        _assistant('running ls'),
        _toolCall('c1', 'bash'),
        _toolResult('c1', 'a.txt'),
      ], agent);

      final roles = agent.conversation.map((m) => m.role).toList();
      expect(roles, [Role.user, Role.assistant, Role.toolResult]);
      final assistant = agent.conversation[1];
      expect(assistant.toolCalls.single.name, 'bash');
      expect(replay.toolNames, ['bash']);
    });

    test('a tool-only turn still emits an assistant message (H1)', () {
      final agent = _agent();
      final replay = replayEventsIntoAgent([
        _user('list files'),
        _toolCall('c1', 'bash'),
        _toolResult('c1', 'a.txt'),
      ], agent);

      final assistant = agent.conversation.firstWhere(
        (m) => m.role == Role.assistant,
      );
      expect(assistant.toolCalls.single.id, 'c1');
      expect(
        replay.assistantCount,
        0,
        reason: 'no visible text, so no assistant replay entry',
      );
    });

    test('a dangling tool_use is repaired so providers accept it (H2)', () {
      final agent = _agent();
      replayEventsIntoAgent([
        _user('list files'),
        _toolCall('c1', 'bash'),
        // no tool_result: the session crashed mid-tool
      ], agent);

      final hasResult = agent.conversation.any(
        (m) => m.role == Role.toolResult && m.toolCallId == 'c1',
      );
      expect(
        hasResult,
        isTrue,
        reason: 'every provider rejects an unanswered tool_use block',
      );
    });

    test('tool results use the raw content, not the display summary', () {
      final agent = _agent();
      final replay = replayEventsIntoAgent([
        _user('status'),
        _toolCall('c1', 'bash'),
        _toolResult('c1', 'On branch main\nclean', summary: 'clean tree'),
      ], agent);

      final result = agent.conversation.firstWhere(
        (m) => m.role == Role.toolResult,
      );
      expect(result.text, 'On branch main\nclean');
      final entry = replay.entries.firstWhere(
        (e) => e.kind == NormalizedSessionEventKind.toolResult,
      );
      expect(entry.visibleText, 'clean tree');
    });
  });

  group('replay log', () {
    test('every event is preserved for the surface, in order', () {
      final agent = _agent();
      final replay = replayEventsIntoAgent([
        _user('hi'),
        _assistant('hello'),
      ], agent);
      expect(replay.entries.map((e) => e.kind), [
        NormalizedSessionEventKind.user,
        NormalizedSessionEventKind.assistant,
      ]);
    });

    test('subagent activity stays out of the conversation', () {
      final agent = _agent();
      final replay = replayEventsIntoAgent([
        _user('delegate'),
        {
          'type': 'subagent_spawned',
          'subagent_id': 's1',
          'task': 'explore',
          'index': 0,
          'total': 1,
        },
        {
          'type': 'subagent_event',
          'subagent_id': 's1',
          'inner': {'type': 'assistant_message', 'text': 'found it'},
        },
        {'type': 'subagent_completed', 'subagent_id': 's1'},
      ], agent);

      expect(agent.conversation.map((m) => m.role), [
        Role.user,
      ], reason: 'subagents are a side channel');
      expect(
        replay.entries.where(
          (e) => e.kind == NormalizedSessionEventKind.subagentSpawned,
        ),
        hasLength(1),
      );
    });

    test('usage rows aggregate into the report', () {
      final agent = _agent();
      final replay = replayEventsIntoAgent([
        _user('hi'),
        {
          'type': 'usage',
          'role': 'main',
          'turn_count': 1,
          'input_tokens': 10,
          'output_tokens': 5,
          'cache_read_tokens': 0,
          'cache_creation_tokens': 0,
        },
      ], agent);
      expect(replay.totalUsage.totalCalls, 1);
      expect(replay.totalUsage.totalTokens, 15);
    });

    test('an empty transcript replays to nothing', () {
      final agent = _agent();
      final replay = replayEventsIntoAgent(const [], agent);
      expect(replay.entries, isEmpty);
      expect(replay.userCount, 0);
      expect(replay.assistantCount, 0);
      expect(agent.conversation, isEmpty);
    });
  });
}
