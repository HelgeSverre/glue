import 'dart:io';
import 'dart:typed_data';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const _validStructuredSummary = '''
## Objective
- Fix context compaction for long multi-turn sessions.

## Constraints & Preferences
- Keep active prefix append-only to preserve KV/prompt caching.

## Progress
### Done
- [x] Audited PR #24 and researched pi/opencode V2.
### In Progress
- [ ] Implementing durable checkpoints.

## Key Decisions
- **Cache-safe in-place compaction**: Appends prompt onto active prefix by default.

## Next Steps
1. Wire CLI /compact command and verify end-to-end.

## Critical Context
- Malm runs Qwen4-35B-A3B at 65536 context window.
''';

class _RecordingLlm implements LlmClient {
  _RecordingLlm(this.handler);

  final Stream<LlmChunk> Function(
    List<Message> messages,
    List<Tool>? tools,
    int callIndex,
  )
  handler;

  final List<List<Message>> recordedMessages = [];
  final List<List<Tool>?> recordedTools = [];

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) {
    final idx = recordedMessages.length;
    recordedMessages.add(List<Message>.from(messages));
    recordedTools.add(tools == null ? null : List<Tool>.from(tools));
    return handler(messages, tools, idx);
  }
}

class _DummyTool extends Tool {
  _DummyTool(this.name, this.onExecute);

  @override
  final String name;
  final Future<ToolResult> Function(Map<String, dynamic> args) onExecute;

  @override
  String get description => 'Dummy test tool $name';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(name: 'path', type: 'string', description: 'Target path'),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) => onExecute(args);
}

void main() {
  group('ContextBudget', () {
    test(
      'scales sensibly across 64K local, 200K cloud, and 8K small windows',
      () {
        final malm = ContextBudget.resolve(
          modelDef: const ModelDef(
            id: 'qwen4-35b-a3b',
            name: 'Qwen4',
            contextWindow: 65536,
            maxOutputTokens: 8192,
          ),
        );
        expect(malm.reserveTokens, 16000);
        expect(malm.compactAt, 65536 - 16000);
        expect(malm.keepRecentTokens, 16384);

        final claude = ContextBudget.resolve(
          modelDef: const ModelDef(
            id: 'claude-sonnet-5',
            name: 'Claude',
            contextWindow: 200000,
            maxOutputTokens: 16384,
          ),
        );
        expect(claude.reserveTokens, 30000); // 15% of 200K
        expect(claude.compactAt, 170000);
        expect(claude.keepRecentTokens, 20000);

        final small8k = ContextBudget.resolve(
          modelDef: const ModelDef(
            id: 'tiny-8k',
            name: 'Tiny',
            contextWindow: 8192,
            maxOutputTokens: 8192,
          ),
        );
        expect(small8k.compactAt, greaterThan(0));
        expect(small8k.reserveTokens, lessThan(small8k.contextWindowTokens));
        expect(small8k.keepRecentTokens, greaterThan(0));
      },
    );

    test('honors explicit ContextConfig reserve and keep overrides', () {
      final custom = ContextBudget.resolve(
        modelDef: const ModelDef(
          id: 'qwen4',
          name: 'Qwen4',
          contextWindow: 65536,
        ),
        config: const ContextConfig(
          reserveTokens: 12000,
          keepRecentTokens: 8000,
        ),
      );
      expect(custom.reserveTokens, 12000);
      expect(custom.compactAt, 53536);
      expect(custom.keepRecentTokens, 8000);
    });
  });

  group('ContextEstimator', () {
    test(
      'anchors on full billed usage including cache reads and adds delta',
      () {
        final est = ContextEstimator();
        // Anthropic prompt caching: inputTokens=500 uncached, cacheRead=49500!
        est.recordProviderUsage(
          UsageInfo(
            inputTokens: 500,
            outputTokens: 300,
            cacheReadTokens: 49500,
            cacheCreationTokens: 200,
          ),
          sentMessageCount: 2,
        );
        expect(est.anchorTokens, 50500);

        final messages = [
          Message.user('turn 1'),
          Message.assistant(text: 'reply 1'),
          Message.assistant(text: 'reply 2'), // anchored index = 3
          Message.user('a' * 400), // trailing delta = ~104 tokens
        ];
        final current = est.estimateCurrentContext(messages);
        expect(current, greaterThanOrEqualTo(50600));
        expect(current, lessThan(50700));

        est.invalidateAnchor();
        expect(est.anchorTokens, isNull);
      },
    );

    test('counts image contentParts in local estimates', () {
      final est = ContextEstimator();
      final textOnly = est.estimateMessage(Message.user('look'));
      final withImg = est.estimateMessage(
        Message.user(
          'look',
          contentParts: [
            ImagePart(
              bytes: Uint8List.fromList([1, 2, 3, 4]),
              mimeType: 'image/png',
            ),
          ],
        ),
      );
      expect(withImg - textOnly, ContextEstimator.imageTokenEstimate);
    });
  });

  group('ArtifactLedger', () {
    test(
      'extracts read/modified/skills disjointly and merges across cycles',
      () {
        const prior = CompactionRecord(
          summary: 'prior',
          firstKeptMessageIndex: 2,
          tokensBefore: 1000,
          tokensAfter: 200,
          reason: 'auto',
          readFiles: ['a.dart', 'b.dart'],
          modifiedFiles: ['old.dart'],
          activeSkills: ['tdd'],
        );
        final msgs = [
          Message.assistant(
            toolCalls: [
              ToolCall(
                id: const ToolCallId('tc1'),
                name: 'read_file',
                arguments: {'path': 'c.dart'},
              ),
              ToolCall(
                id: const ToolCallId('tc2'),
                name: 'edit_file',
                arguments: {
                  'path': 'b.dart',
                }, // upgrades b.dart from read -> modified
              ),
              ToolCall(
                id: const ToolCallId('tc3'),
                name: 'skill',
                arguments: {'name': 'idiomatic-rust'},
              ),
            ],
          ),
        ];

        final ledger = ArtifactLedger.extract(msgs, previous: prior);
        expect(ledger.readFiles, ['a.dart', 'c.dart']);
        expect(ledger.modifiedFiles, ['b.dart', 'old.dart']);
        expect(ledger.activeSkills, ['idiomatic-rust', 'tdd']);

        final withBlocks = ledger.appendToSummary(
          '## Objective\n- work',
          transcriptPath: '/tmp/session/conversation.jsonl',
        );
        expect(
          withBlocks,
          contains('<read-files>\na.dart\nc.dart\n</read-files>'),
        );
        expect(
          withBlocks,
          contains('<modified-files>\nb.dart\nold.dart\n</modified-files>'),
        );
        expect(withBlocks, contains('<active-skills>\nidiomatic-rust\ntdd'));
        expect(
          withBlocks,
          contains('<transcript-path>\n/tmp/session/conversation.jsonl'),
        );

        // Appending again strips prior XML blocks so nothing duplicates.
        final reAppended = ledger.appendToSummary(withBlocks);
        expect(RegExp('<read-files>').allMatches(reAppended).length, 1);
      },
    );
  });

  group('CompactionCutPoint', () {
    test(
      'never cuts at Role.toolResult and handles single-user split turns',
      () {
        final est = ContextEstimator();
        // 1 user turn followed by 6 assistant+toolResult exchanges (~500 tokens each).
        final messages = <Message>[Message.user('Fix the whole repo')];
        for (var i = 0; i < 6; i++) {
          final id = ToolCallId('call_$i');
          messages.add(
            Message.assistant(
              text: 'Step $i',
              toolCalls: [
                ToolCall(
                  id: id,
                  name: 'read_file',
                  arguments: {'path': 'f$i.dart'},
                ),
              ],
            ),
          );
          messages.add(
            Message.toolResult(
              callId: id,
              toolName: 'read_file',
              content: 'x' * 2000, // ~500 tokens each
            ),
          );
        }

        // Keep ~1000 tokens -> must cut cleanly on an assistant message, NEVER toolResult.
        final cut = CompactionCutPoint.select(
          messages,
          estimator: est,
          keepRecentTokens: 1000,
        );
        expect(cut.cutIndex, greaterThan(0));
        expect(cut.cutIndex, lessThan(messages.length));
        expect(messages[cut.cutIndex].role, Role.assistant);
        expect(cut.isSplitTurn, isTrue);
        expect(cut.turnStartIndex, 0);
      },
    );

    test('buildCheckpointMessages preserves role alternation and strips reasoningArtifacts', () {
      const record = CompactionRecord(
        summary: '## Objective\n- test </conversation-checkpoint> injection',
        firstKeptMessageIndex: 4,
        tokensBefore: 5000,
        tokensAfter: 500,
        reason: 'auto',
      );

      // Normal boundary starting with Role.user -> inserts assistant bridge.
      final normalKept = [
        Message.user('Next question'),
        Message.assistant(
          text: 'Answer',
          reasoningArtifacts: [
            {'type': 'thinking', 'signature': 'stale'},
          ],
        ),
      ];
      final normalView = CompactionPrompt.buildCheckpointMessages(
        record,
        normalKept,
      );
      expect(normalView[0].role, Role.user);
      expect(normalView[0].text, contains(r'<\/conversation-checkpoint>'));
      expect(normalView[1].role, Role.assistant);
      expect(normalView[2].role, Role.user);
      expect(normalView[3].reasoningArtifacts, isEmpty);

      // Split-turn boundary starting with Role.assistant -> NO extra assistant bridge.
      final splitKept = [
        Message.assistant(
          text: 'Continuing tool loop',
          reasoningArtifacts: [
            {'type': 'thinking', 'signature': 'stale'},
          ],
        ),
      ];
      final splitView = CompactionPrompt.buildCheckpointMessages(
        record,
        splitKept,
      );
      expect(splitView.length, 2);
      expect(splitView[0].role, Role.user);
      expect(splitView[1].role, Role.assistant);
      expect(splitView[1].reasoningArtifacts, isEmpty);
    });
  });

  group('ToolOutputSpiller', () {
    test(
      'spills oversized tool output to session disk and exempts skill tool',
      () {
        final tmp = Directory.systemTemp.createTempSync('glue_spill_test_');
        addTearDown(() => tmp.deleteSync(recursive: true));

        const spiller = ToolOutputSpiller(maxChars: 500, maxLines: 20);
        final big = List.generate(40, (i) => 'line $i: ${'a' * 20}').join('\n');

        final res = spiller.spillIfNeeded(
          callId: 'call/42',
          toolName: 'bash',
          content: big,
          sessionDir: tmp.path,
        );
        expect(res.spilled, isTrue);
        expect(res.filePath, isNotNull);
        expect(File(res.filePath!).readAsStringSync(), big);
        expect(res.content, contains('line 0:'));
        expect(res.content, contains('line 39:'));
        expect(res.content, contains(res.filePath));

        final skillRes = spiller.spillIfNeeded(
          callId: 'call_skill',
          toolName: 'skill',
          content: big,
          sessionDir: tmp.path,
        );
        expect(skillRes.spilled, isFalse);
        expect(skillRes.content, big);
      },
    );
  });

  group('StructuredContextCompactor', () {
    test(
      'uses cache-safe in-place prefix and strips trailing unanswered user msg',
      () async {
        final llm = _RecordingLlm((messages, tools, callIndex) async* {
          yield TextDelta(_validStructuredSummary);
          yield UsageInfo(
            inputTokens: 100,
            outputTokens: 80,
            cacheReadTokens: 900,
          );
        });

        final est = ContextEstimator();
        final compactor = StructuredContextCompactor(estimator: est);
        final budget = ContextBudget.resolve(
          modelDef: const ModelDef(
            id: 'qwen4',
            name: 'Qwen4',
            contextWindow: 65536,
            maxOutputTokens: 8192,
          ),
        );

        final conv = [
          Message.user('Build feature X'),
          Message.assistant(text: 'Done part 1.'),
          Message.user('Now do part 2'), // unanswered trailing user prompt
        ];
        final out = await compactor.summarize(
          CompactionRequest(
            activeClient: llm,
            activeViewBeforeCut: conv,
            messagesToSummarize: conv.sublist(0, 2),
            keptMessages: [conv.last],
            budget: budget,
            reason: 'auto',
            isSplitTurn: false,
            tools: const [],
            systemPrompt: 'sys',
          ),
        );

        expect(out.usedInPlaceCache, isTrue);
        expect(llm.recordedMessages.length, 1);
        // Prefix should be [user0, assistant0, user(inPlacePrompt)] — never [user, user]!
        final sent = llm.recordedMessages.first;
        expect(sent.length, 3);
        expect(sent[0].role, Role.user);
        expect(sent[1].role, Role.assistant);
        expect(sent[2].role, Role.user);
        expect(sent[2].text, contains('STOP normal execution'));
        expect(out.usage?.cacheReadTokens, 900);
      },
    );

    test(
      'falls back to progressive-shrink flattened prompt on overflow',
      () async {
        var callCount = 0;
        final llm = _RecordingLlm((messages, tools, idx) async* {
          callCount++;
          if (callCount == 1) {
            throw Exception('context_length_exceeded: prompt exceeds 65536');
          }
          yield TextDelta(_validStructuredSummary);
          yield UsageInfo(inputTokens: 400, outputTokens: 100);
        });

        final est = ContextEstimator();
        final compactor = StructuredContextCompactor(estimator: est);
        final budget = ContextBudget.resolve(
          modelDef: const ModelDef(
            id: 'qwen4',
            name: 'Qwen4',
            contextWindow: 4096,
            maxOutputTokens: 512,
          ),
        );
        final hugeMsgs = [
          Message.user('u' * 8000),
          Message.assistant(text: 'a' * 8000),
        ];

        final out = await compactor.summarize(
          CompactionRequest(
            activeClient: llm,
            activeViewBeforeCut: hugeMsgs,
            messagesToSummarize: hugeMsgs,
            keptMessages: const [],
            budget: budget,
            reason: 'overflow',
            isSplitTurn: false,
            tools: const [],
            systemPrompt: '',
          ),
        );

        expect(out.usedInPlaceCache, isFalse);
        expect(callCount, 2);
        expect(llm.recordedTools[0], isEmpty);
        expect(out.summary, contains('## Objective'));
      },
    );
  });

  group('ContextManager + AgentCore + SessionReplay integration', () {
    test('auto-compacts once durably, does not re-compact next turn, and replays cleanly', () async {
      var llmCalls = 0;
      final llm = _RecordingLlm((messages, tools, idx) async* {
        llmCalls++;
        final lastText = messages.last.text ?? '';
        if (lastText.contains('STOP normal execution') ||
            lastText.contains('<conversation>')) {
          yield TextDelta(_validStructuredSummary);
          yield UsageInfo(inputTokens: 500, outputTokens: 120);
          return;
        }
        yield TextDelta('Reply #$llmCalls');
        // Report high occupancy on turn 1 so turn 2 triggers auto-compaction.
        yield UsageInfo(
          inputTokens: llmCalls == 1 ? 4200 : 800,
          outputTokens: 100,
        );
      });

      const budget = ContextBudget(
        contextWindowTokens: 5000,
        maxOutputTokens: 500,
        reserveTokens: 1000, // compactAt = 4000
        keepRecentTokens: 200,
      );
      final persistedEvents = <Map<String, dynamic>>[];
      final cm = ContextManager.standard(
        budget: budget,
        onCompacted: (record) =>
            persistedEvents.add({'type': 'compaction', ...record.toJson()}),
      );

      final agent = AgentCore(llm: llm, tools: {});
      agent.contextManager = cm;

      // Turn 1: below threshold locally; provider reports 4,200 + 100 = 4,300 tokens.
      await for (final _ in agent.run('First long turn ${'word ' * 300}')) {}
      expect(cm.activeCompaction, isNull);
      expect(persistedEvents, isEmpty);

      // Turn 2: anchor (4300) >= compactAt (4000) -> auto-compacts ONCE, then answers.
      final turn2Events = <AgentEvent>[];
      await for (final e in agent.run('Second turn')) {
        turn2Events.add(e);
      }
      expect(cm.activeCompaction, isNotNull);
      expect(persistedEvents.length, 1);
      expect(
        turn2Events.whereType<AgentNotice>().any(
          (n) => n.message.contains('Compacted context'),
        ),
        isTrue,
      );

      // Turn 3: active view is now small (~800 tokens) -> MUST NOT re-compact!
      final compactionsBeforeTurn3 = persistedEvents.length;
      await for (final _ in agent.run('Third turn')) {}
      expect(persistedEvents.length, compactionsBeforeTurn3);

      // Replay into a fresh AgentCore with persisted events -> restores checkpoint!
      final replayLog = <Map<String, dynamic>>[
        {'type': 'user_message', 'text': 'First long turn'},
        {'type': 'assistant_message', 'text': 'Reply #1'},
        ...persistedEvents,
        {'type': 'user_message', 'text': 'Second turn'},
        {'type': 'assistant_message', 'text': 'Reply #3'},
      ];
      final restoredAgent = AgentCore(llm: llm, tools: {});
      final restoredCm = ContextManager.standard(budget: budget);
      restoredAgent.contextManager = restoredCm;

      final replay = replayEventsIntoAgent(replayLog, restoredAgent);
      expect(
        replay.entries.any(
          (e) => e.kind == NormalizedSessionEventKind.compaction,
        ),
        isTrue,
      );
      expect(restoredCm.activeCompaction, isNotNull);
      expect(restoredCm.activeCompaction!.summary, contains('## Objective'));
      // Full raw conversation is still intact while active view starts at checkpoint.
      expect(restoredAgent.conversation.length, 4);
      final activeView = restoredCm.buildActiveView(restoredAgent.conversation);
      expect(activeView.first.text, contains('<conversation-checkpoint>'));
    });

    test('reactive overflow compacts and retries once cleanly', () async {
      var normalAttempts = 0;
      final llm = _RecordingLlm((messages, tools, idx) async* {
        final lastText = messages.last.text ?? '';
        if (lastText.contains('<conversation>') ||
            lastText.contains('STOP normal execution')) {
          yield TextDelta(_validStructuredSummary);
          yield UsageInfo(inputTokens: 300, outputTokens: 80);
          return;
        }
        normalAttempts++;
        if (normalAttempts == 1) {
          throw Exception(
            'OpenAI API error 400: prompt exceeds 65536 token context window '
            '(context_length_exceeded)',
          );
        }
        yield TextDelta('Recovered after compaction.');
        yield UsageInfo(inputTokens: 400, outputTokens: 20);
      });

      const budget = ContextBudget(
        contextWindowTokens: 65536,
        maxOutputTokens: 8192,
        reserveTokens: 16000,
        keepRecentTokens: 100,
      );
      final agent = AgentCore(llm: llm, tools: {});
      agent.contextManager = ContextManager.standard(
        budget: budget,
        config: const ContextConfig(autoCompact: false),
      );
      agent.addMessage(Message.user('Earlier context ' * 400));
      agent.addMessage(Message.assistant(text: 'Earlier reply ' * 400));

      final events = <AgentEvent>[];
      await for (final e in agent.run('Continue')) {
        events.add(e);
      }

      expect(normalAttempts, 2);
      expect(events.any((e) => e is AgentDone), isTrue);
      expect(events.any((e) => e is AgentError), isFalse);
      expect(agent.contextManager!.activeCompaction, isNotNull);
      expect(agent.contextManager!.activeCompaction!.reason, 'overflow');
    });

    test(
      'spills oversized tool outputs at execution time inside AgentCore',
      () async {
        final tmp = Directory.systemTemp.createTempSync('glue_agent_spill_');
        addTearDown(() => tmp.deleteSync(recursive: true));

        final bigOutput = List.generate(
          80,
          (i) => 'row $i: ${'z' * 40}',
        ).join('\n');
        final tool = _DummyTool(
          'read_file',
          (_) async => ToolResult(content: bigOutput),
        );

        var turn = 0;
        final llm = _RecordingLlm((messages, tools, idx) async* {
          turn++;
          if (turn == 1) {
            yield ToolCallComplete(
              ToolCall(
                id: const ToolCallId('tc_big'),
                name: 'read_file',
                arguments: {'path': 'huge.log'},
              ),
            );
            yield UsageInfo(inputTokens: 100, outputTokens: 20);
          } else {
            yield TextDelta('Inspected truncated preview.');
            yield UsageInfo(inputTokens: 250, outputTokens: 20);
          }
        });

        final agent = AgentCore(llm: llm, tools: {'read_file': tool});
        agent.contextManager = ContextManager.standard(
          budget: ContextBudget.resolve(),
          config: const ContextConfig(
            toolOutputMaxChars: 600,
            toolOutputMaxLines: 20,
          ),
          sessionDirProvider: () => tmp.path,
        );

        await for (final e in agent.run('Read huge.log')) {
          if (e is AgentToolCall) {
            final res = await agent.executeTool(e.call);
            agent.completeToolCall(res);
          }
        }

        final toolMsg = agent.conversation.firstWhere(
          (m) => m.role == Role.toolResult,
        );
        expect(toolMsg.text, contains('tool output truncated'));
        expect(
          toolMsg.text,
          contains(p.join(tmp.path, 'tool-outputs', 'tc_big.txt')),
        );
        expect(
          File(p.join(tmp.path, 'tool-outputs', 'tc_big.txt'))
              .readAsStringSync(),
          bigOutput,
        );
      },
    );
  });
}
