import 'package:glue/src/app/transcript_model.dart';
import 'package:glue/src/app/transcript_projection.dart';
import 'package:glue/src/app/transcript_selection.dart';
import 'package:glue/src/conversation/entry.dart';
import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/rendering/block_renderer.dart';
import 'package:glue_core/glue_core.dart';
import 'package:test/test.dart';

TranscriptModel project({
  required List<ConversationEntry> blocks,
  String streamingText = '',
  String streamingThinking = '',
  ToolCallRenderState? Function(ToolCallId)? resolveToolState,
  int bashMaxLines = 50,
}) {
  final model = TranscriptModel()..beginFrame();
  projectTranscript(
    transcript: model,
    blocks: blocks,
    renderer: BlockRenderer(60),
    resolveToolCallState: resolveToolState ?? (_) => null,
    streamingText: streamingText,
    streamingThinking: streamingThinking,
    bashMaxLines: bashMaxLines,
  );
  model.endFrame(const TranscriptViewport(top: 1, bottom: 200, left: 1));
  return model;
}

void main() {
  group('block projection', () {
    test('every block becomes exactly one transcript block', () {
      final blocks = [
        ConversationEntry.user('hi'),
        ConversationEntry.assistant('hello'),
        ConversationEntry.thinking('pondering'),
        ConversationEntry.toolCall('bash', {'command': 'ls'}),
        ConversationEntry.toolResult('a.txt'),
        ConversationEntry.error('boom'),
        ConversationEntry.system('note'),
        ConversationEntry.bash('ls', 'a.txt'),
      ];
      final model = project(blocks: blocks);
      expect(model.blockOrder, blocks.map((b) => b.id).toList());
    });

    test('user and assistant text appear in the laid-out rows', () {
      final model = project(
        blocks: [
          ConversationEntry.user('what is glue'),
          ConversationEntry.assistant('a coding agent'),
        ],
      );
      final plain = model.ansiLines.map(stripAnsi).join('\n');
      expect(plain, contains('what is glue'));
      expect(plain, contains('a coding agent'));
    });

    test('toolCallRef resolves through the callback', () {
      final ref = ConversationEntry.toolCallRef(const ToolCallId('tc-1'));
      final withoutState = project(blocks: [ref]);
      expect(withoutState.blockOrder, [ref.id]);

      final withState = project(
        blocks: [ref],
        resolveToolState: (id) => id.value == 'tc-1'
            ? ToolCallRenderState(
                name: 'grep',
                args: {'pattern': 'x'},
                phase: ToolCallPhase.running,
              )
            : null,
      );
      expect(stripAnsi(withState.ansiLines.join('\n')), contains('grep'));
    });

    test('toolCallRef for a vanished call still renders', () {
      final model = project(
        blocks: [ConversationEntry.toolCallRef(const ToolCallId('gone'))],
        resolveToolState: (_) => null,
      );
      expect(model.blockOrder, hasLength(1));
    });

    test(
      'consecutive toolCallRef entries coalesce into one expanded group',
      () {
        final c1 = ConversationEntry.toolCallRef(const ToolCallId('tc-1'));
        final c2 = ConversationEntry.toolCallRef(const ToolCallId('tc-2'));
        final c3 = ConversationEntry.toolCallRef(const ToolCallId('tc-3'));
        final model = project(
          blocks: [c1, c2, c3],
          resolveToolState: (id) => switch (id.value) {
            'tc-1' => ToolCallRenderState(
              name: 'read_file',
              args: const {'path': 'a.dart'},
              phase: ToolCallPhase.done,
              resultSuccess: true,
              resultMetadata: const {'line_count': 10, 'bytes': 200},
            ),
            'tc-2' => ToolCallRenderState(
              name: 'grep',
              args: const {'pattern': 'foo', 'path': 'lib'},
              phase: ToolCallPhase.done,
              resultSuccess: true,
              resultMetadata: const {'match_count': 4},
            ),
            'tc-3' => ToolCallRenderState(
              name: 'bash',
              args: const {'command': 'dart test'},
              phase: ToolCallPhase.running,
            ),
            _ => null,
          },
        );
        // Coalesced into one tight block anchored to the first entry id.
        expect(model.blockOrder, [c1.id]);
        final plain = model.ansiLines.map(stripAnsi).join('\n');
        expect(plain, contains('3 tool calls'));
        expect(plain, contains('a.dart'));
        expect(plain, contains('4 matches'));
        expect(plain, contains('dart test'));
        expect(plain, contains('running'));
      },
    );

    test('bash blocks honour the max-lines setting', () {
      final output = List.generate(20, (i) => 'line$i').join('\n');
      final collapsed = project(
        blocks: [ConversationEntry.bash('cmd', output)],
        bashMaxLines: 3,
      );
      final expanded = project(
        blocks: [ConversationEntry.bash('cmd', output)],
        bashMaxLines: 50,
      );
      expect(collapsed.lineCount, lessThan(expanded.lineCount));
    });
  });

  group('subagent groups', () {
    test('only group blocks are clickable', () {
      final group = SubagentGroup(task: 'explore', index: 0, total: 2);
      final model = project(
        blocks: [
          ConversationEntry.user('hi'),
          ConversationEntry.subagentGroup(group),
        ],
      );
      final taggedRows = [
        for (var row = 1; row <= model.lineCount; row++)
          if (model.tagAt(row) != null) model.tagAt(row),
      ];
      // Exactly the group's own rows are tagged, and the user block is not.
      expect(taggedRows, isNotEmpty);
      expect(taggedRows.every((tag) => identical(tag, group)), isTrue);
    });

    test('expanding a group adds its entries to the projection', () {
      final group = SubagentGroup(task: 'explore')
        ..entries.add(SubagentEntry('▶ read_file'));

      final collapsed = project(
        blocks: [ConversationEntry.subagentGroup(group)],
      );
      group.expanded = true;
      final expanded = project(
        blocks: [ConversationEntry.subagentGroup(group)],
      );

      expect(expanded.lineCount, greaterThan(collapsed.lineCount));
      expect(stripAnsi(expanded.ansiLines.join('\n')), contains('read_file'));
    });
  });

  group('streaming buffers', () {
    test('streaming thinking renders above streaming assistant text', () {
      final model = project(
        blocks: [ConversationEntry.user('hi')],
        streamingThinking: 'considering',
        streamingText: 'answer',
      );
      expect(model.blockOrder, [
        model.blockOrder.first,
        kStreamingThinkingId,
        kStreamingAssistantId,
      ]);
      final plain = stripAnsi(model.ansiLines.join('\n'));
      expect(plain.indexOf('considering'), lessThan(plain.indexOf('answer')));
    });

    test('no streaming rows when the buffers are empty', () {
      final model = project(blocks: [ConversationEntry.user('hi')]);
      expect(model.blockOrder, isNot(contains(kStreamingAssistantId)));
      expect(model.blockOrder, isNot(contains(kStreamingThinkingId)));
    });
  });

  group('inline image blocks', () {
    test('renders dim caption followed verbatim by placeholder rows as unselectable', () {
      final placeholders = [
        '   \x1b[38;2;0;0;1m\u{10EEEE}\u0305\u0305\x1b[39m\x1b[59m',
        '   \x1b[38;2;0;0;1m\u{10EEEE}\u030D\u0305\x1b[39m\x1b[59m',
      ];
      final model = project(
        blocks: [ConversationEntry.inlineImage('screenshot.png', placeholders)],
      );
      expect(model.blockOrder, isEmpty);
      expect(model.ansiLines.length, greaterThanOrEqualTo(3));
      expect(stripAnsi(model.ansiLines[0]), '   · screenshot.png');
      expect(model.ansiLines[1], placeholders[0]);
      expect(model.ansiLines[2], placeholders[1]);
      // Placeholder rows are unselectable so drag-select cannot corrupt them.
      expect(model.positionAt(4, 2), isNull);
    });
  });
}
