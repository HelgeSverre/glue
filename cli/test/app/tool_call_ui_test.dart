import 'package:glue/src/app/tool_call_ui.dart';
import 'package:glue/src/rendering/block_renderer.dart';
import 'package:glue_core/glue_core.dart';
import 'package:test/test.dart';

const _id = ToolCallId('tc-1');

void main() {
  group('ToolCallUiState', () {
    test('starts preparing with no arguments', () {
      final state = ToolCallUiState(id: _id, name: 'bash');
      expect(state.phase, ToolPhase.preparing);
      expect(state.args, isNull);
      expect(state.isInFlight, isTrue);
    });

    test('is in flight only until it settles', () {
      final state = ToolCallUiState(id: _id, name: 'bash');
      for (final settled in [
        ToolPhase.done,
        ToolPhase.denied,
        ToolPhase.cancelled,
        ToolPhase.error,
      ]) {
        state.phase = settled;
        expect(state.isInFlight, isFalse, reason: '$settled is terminal');
      }
    });

    test('projects every phase onto the render phase', () {
      final state = ToolCallUiState(id: _id, name: 'bash');
      const expected = {
        ToolPhase.preparing: ToolCallPhase.preparing,
        ToolPhase.awaitingApproval: ToolCallPhase.awaitingApproval,
        ToolPhase.running: ToolCallPhase.running,
        ToolPhase.done: ToolCallPhase.done,
        ToolPhase.denied: ToolCallPhase.denied,
        ToolPhase.cancelled: ToolCallPhase.cancelled,
        ToolPhase.error: ToolCallPhase.error,
      };
      for (final entry in expected.entries) {
        state.phase = entry.key;
        expect(state.toRenderState().phase, entry.value);
      }
    });

    test('carries the name and arguments into the render state', () {
      final state = ToolCallUiState(id: _id, name: 'grep')
        ..args = const {'pattern': 'x'};
      final rendered = state.toRenderState();
      expect(rendered.name, 'grep');
      expect(rendered.args, const {'pattern': 'x'});
    });
  });

  group('ToolCallUiRegistry', () {
    test('announce creates once and is idempotent', () {
      final registry = ToolCallUiRegistry();
      final first = registry.announce(_id, 'bash');
      registry.setPhase(_id, ToolPhase.running);
      final second = registry.announce(_id, 'bash');
      expect(identical(first, second), isTrue);
      expect(
        registry[_id]!.phase,
        ToolPhase.running,
        reason: 'a repeated pending event must not reset progress',
      );
      expect(registry.length, 1);
    });

    test('setPhase and setArgs are no-ops for unknown calls', () {
      final registry = ToolCallUiRegistry();
      registry
        ..setPhase(_id, ToolPhase.done)
        ..setArgs(_id, const {'a': 1});
      expect(registry[_id], isNull);
      expect(registry.renderStateFor(_id), isNull);
    });

    test('renderStateFor projects the tracked call', () {
      final registry = ToolCallUiRegistry()..announce(_id, 'read_file');
      registry
        ..setArgs(_id, const {'path': 'a.txt'})
        ..setPhase(_id, ToolPhase.running);
      final rendered = registry.renderStateFor(_id)!;
      expect(rendered.name, 'read_file');
      expect(rendered.phase, ToolCallPhase.running);
    });

    test('cancelInFlight settles only unfinished calls', () {
      final registry = ToolCallUiRegistry();
      registry
        ..announce(const ToolCallId('a'), 'x')
        ..announce(const ToolCallId('b'), 'y')
        ..announce(const ToolCallId('c'), 'z');
      registry.setPhase(const ToolCallId('a'), ToolPhase.done);
      registry.setPhase(const ToolCallId('b'), ToolPhase.running);

      final cancelled = registry.cancelInFlight();
      expect(cancelled, hasLength(2));
      expect(registry[const ToolCallId('a')]!.phase, ToolPhase.done);
      expect(registry[const ToolCallId('b')]!.phase, ToolPhase.cancelled);
      expect(
        registry[const ToolCallId('c')]!.phase,
        ToolPhase.cancelled,
        reason: 'preparing calls are in flight too',
      );
    });

    test('clear drops everything', () {
      final registry = ToolCallUiRegistry()
        ..announce(_id, 'bash')
        ..clear();
      expect(registry.length, 0);
      expect(registry[_id], isNull);
    });

    test(
      'recordResult updates call in place with metadata, duration, and phase',
      () {
        final registry = ToolCallUiRegistry()..announce(_id, 'read_file');
        registry
          ..setArgs(_id, const {'path': 'lib/main.dart'})
          ..setPhase(_id, ToolPhase.running);
        expect(registry[_id]!.startedAt, isNotNull);

        registry.recordResult(
          ToolResult(
            callId: _id,
            success: true,
            content: 'void main() {}\n',
            summary: 'Read lib/main.dart (1 lines, 15 bytes)',
            metadata: const {
              'path': 'lib/main.dart',
              'line_count': 1,
              'bytes': 15,
            },
          ),
        );

        final rendered = registry.renderStateFor(_id)!;
        expect(rendered.phase, ToolCallPhase.done);
        expect(rendered.resultSuccess, isTrue);
        expect(rendered.duration, isNotNull);
        expect(rendered.resultMetadata['line_count'], 1);
      },
    );

    test('recordResult transitions failed tool results to error phase', () {
      final registry = ToolCallUiRegistry()..announce(_id, 'bash');
      registry
        ..setArgs(_id, const {'command': 'false'})
        ..setPhase(_id, ToolPhase.running)
        ..recordResult(
          ToolResult(
            callId: _id,
            success: false,
            content: 'STDERR: boom\nExit code: 1\n',
            metadata: const {'exit_code': 1},
          ),
        );

      final rendered = registry.renderStateFor(_id)!;
      expect(rendered.phase, ToolCallPhase.error);
      expect(rendered.resultSuccess, isFalse);
      expect(rendered.resultMetadata['exit_code'], 1);
    });
  });
}
