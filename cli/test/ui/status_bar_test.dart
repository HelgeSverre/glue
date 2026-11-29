import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/ui/status_bar.dart';
import 'package:test/test.dart';

/// Splits the right half back into its segments for assertions.
List<String> segmentsOf(StatusLine line) =>
    line.right.trim().split(statusSegmentSeparator);

StatusLine compose({
  String modelLabel = 'claude',
  String tokenLabel = '0 tokens',
  String? reasoningLabel,
  String? contextGauge,
  int scrollOffset = 0,
  int mcpUnhealthy = 0,
  int mcpAwaitingAuth = 0,
  String cwd = '/tmp/project',
}) {
  return StatusLine.compose(
    modeLabel: 'Ready',
    approvalLabel: 'confirm',
    modelLabel: modelLabel,
    cwd: cwd,
    tokenLabel: tokenLabel,
    reasoningLabel: reasoningLabel,
    contextGauge: contextGauge,
    scrollOffset: scrollOffset,
    mcpUnhealthy: mcpUnhealthy,
    mcpAwaitingAuth: mcpAwaitingAuth,
  );
}

void main() {
  group('left half', () {
    test('bolds the mode indicator with surrounding padding', () {
      expect(compose().left, ' \x1b[1mReady\x1b[22m ');
    });
  });

  group('right half', () {
    test('carries the baseline segments in order', () {
      expect(segmentsOf(compose()), [
        'claude',
        '[confirm]',
        '/tmp/project',
        '0 tokens',
      ]);
    });

    test('adds the reasoning segment after the model', () {
      expect(segmentsOf(compose(reasoningLabel: 'R:high+thoughts')), [
        'claude',
        'R:high+thoughts',
        '[confirm]',
        '/tmp/project',
        '0 tokens',
      ]);
    });

    test('adds the context gauge before the token count', () {
      expect(segmentsOf(compose(contextGauge: '12k/200k')), [
        'claude',
        '[confirm]',
        '/tmp/project',
        '12k/200k',
        '0 tokens',
      ]);
    });

    test('truncates a long cwd to 30 columns', () {
      final line = compose(cwd: '/very/long/${'x' * 60}');
      final cwd = segmentsOf(line)[2];
      expect(visibleLength(cwd), lessThanOrEqualTo(30));
    });
  });

  group('scroll indicator', () {
    test('is absent at the tail', () {
      expect(segmentsOf(compose()), isNot(contains('↑0')));
    });

    test('shows how far back the user scrolled', () {
      expect(segmentsOf(compose(scrollOffset: 7)), contains('↑7'));
    });
  });

  group('MCP health', () {
    test('is silent when every server is healthy', () {
      expect(segmentsOf(compose()), isNot(contains(startsWith('MCP:'))));
    });

    test('shows the warning glyph when some server is broken', () {
      expect(segmentsOf(compose(mcpUnhealthy: 2)), contains('MCP:2⚠'));
    });

    test('shows the key glyph when every failure is an auth wait', () {
      expect(
        segmentsOf(compose(mcpUnhealthy: 2, mcpAwaitingAuth: 2)),
        contains('MCP:2🔑'),
      );
    });

    test('prefers the warning when only some failures are auth waits', () {
      expect(
        segmentsOf(compose(mcpUnhealthy: 2, mcpAwaitingAuth: 1)),
        contains('MCP:2⚠'),
      );
    });
  });

  group('formatReasoningLabel', () {
    test('omits the thoughts suffix when hidden', () {
      expect(formatReasoningLabel('low', showThoughts: false), 'R:low');
    });

    test('includes the thoughts suffix when shown', () {
      expect(
        formatReasoningLabel('high', showThoughts: true),
        'R:high+thoughts',
      );
    });
  });
}
