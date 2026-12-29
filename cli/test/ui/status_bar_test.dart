import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/ui/status_bar.dart';
import 'package:test/test.dart';

/// Splits either half back into plain-text segments for assertions.
List<String> leftSegmentsOf(StatusLine line) =>
    stripAnsi(line.left).trim().split(statusSegmentSeparator);

List<String> rightSegmentsOf(StatusLine line) =>
    stripAnsi(line.right).trim().split(statusSegmentSeparator);

StatusLine compose({
  String modeLabel = 'Ready',
  String modelLabel = 'claude',
  String tokenLabel = '0 tokens',
  String? reasoningLabel,
  String? contextGauge,
  int scrollOffset = 0,
  int mcpUnhealthy = 0,
  int mcpAwaitingAuth = 0,
  int queuedCount = 0,
  int attachedImageCount = 0,
  String cwd = '/tmp/project',
}) {
  return StatusLine.compose(
    modeLabel: modeLabel,
    approvalLabel: 'confirm',
    modelLabel: modelLabel,
    cwd: cwd,
    tokenLabel: tokenLabel,
    reasoningLabel: reasoningLabel,
    contextGauge: contextGauge,
    scrollOffset: scrollOffset,
    mcpUnhealthy: mcpUnhealthy,
    mcpAwaitingAuth: mcpAwaitingAuth,
    queuedCount: queuedCount,
    attachedImageCount: attachedImageCount,
  );
}

void main() {
  group('left half (B2 minimal footer)', () {
    test('leads with green dot + mode and model', () {
      final line = compose();
      expect(leftSegmentsOf(line), ['● Ready', 'claude']);
      expect(line.left, contains('\x1b[38;5;78m●'));
    });

    test('adds the reasoning segment after the model', () {
      expect(leftSegmentsOf(compose(reasoningLabel: 'R:high+thoughts')), [
        '● Ready',
        'claude',
        'R:high+thoughts',
      ]);
    });

    test('tints spinner glyph yellow when active', () {
      final line = compose(modeLabel: '⠙ Generating');
      expect(leftSegmentsOf(line).first, '⠙ Generating');
      expect(line.left, contains('\x1b[33m⠙'));
    });
  });

  group('right half', () {
    test('carries the baseline segments in order', () {
      expect(rightSegmentsOf(compose()), [
        'confirm',
        '/tmp/project',
        '0 tokens',
      ]);
    });

    test('adds the context gauge before the token count', () {
      expect(rightSegmentsOf(compose(contextGauge: '12k/200k ctx (6%)')), [
        'confirm',
        '/tmp/project',
        '12k/200k ctx (6%)',
        '0 tokens',
      ]);
    });

    test('highlights context gauge in amber at >= 75%', () {
      final high = compose(contextGauge: '53k/65k ctx (82%)');
      expect(high.right, contains('\x1b[38;5;214m53k/65k ctx (82%)'));

      final normal = compose(contextGauge: '12k/65k ctx (18%)');
      expect(normal.right, isNot(contains('\x1b[38;5;214m')));
    });

    test('truncates a long cwd to 30 columns', () {
      final line = compose(cwd: '/very/long/${'x' * 60}');
      final cwd = rightSegmentsOf(line)[1];
      expect(visibleLength(cwd), lessThanOrEqualTo(30));
    });
  });

  group('scroll indicator', () {
    test('is absent at the tail', () {
      expect(rightSegmentsOf(compose()), isNot(contains('↑0')));
    });

    test('shows how far back the user scrolled', () {
      expect(rightSegmentsOf(compose(scrollOffset: 7)), contains('↑7'));
    });
  });

  group('MCP health', () {
    test('is silent when every server is healthy', () {
      expect(rightSegmentsOf(compose()), isNot(contains(startsWith('MCP:'))));
    });

    test('shows the warning glyph when some server is broken', () {
      expect(rightSegmentsOf(compose(mcpUnhealthy: 2)), contains('MCP:2⚠'));
    });

    test('shows the key glyph when every failure is an auth wait', () {
      expect(
        rightSegmentsOf(compose(mcpUnhealthy: 2, mcpAwaitingAuth: 2)),
        contains('MCP:2🔑'),
      );
    });

    test('prefers the warning when only some failures are auth waits', () {
      expect(
        rightSegmentsOf(compose(mcpUnhealthy: 2, mcpAwaitingAuth: 1)),
        contains('MCP:2⚠'),
      );
    });
  });

  group('queued follow-ups and attached image chips', () {
    test('are omitted when counts are zero', () {
      final segments = rightSegmentsOf(compose());
      expect(segments, ['confirm', '/tmp/project', '0 tokens']);
    });

    test('renders queued chip in yellow with targeted ANSI close', () {
      final line = compose(queuedCount: 2);
      expect(rightSegmentsOf(line), [
        'confirm',
        '/tmp/project',
        '2 queued',
        '0 tokens',
      ]);
      expect(line.right, contains('\x1b[33m2 queued\x1b[39m'));
      expect(line.right, isNot(contains('\x1b[0m')));
    });

    test('renders attached image chip in yellow with targeted ANSI close', () {
      final line = compose(attachedImageCount: 1);
      expect(rightSegmentsOf(line), [
        'confirm',
        '/tmp/project',
        '1 img',
        '0 tokens',
      ]);
      expect(line.right, contains('\x1b[33m1 img\x1b[39m'));
      expect(line.right, isNot(contains('\x1b[0m')));
    });

    test('renders both image and queued chips when both are positive', () {
      final line = compose(attachedImageCount: 3, queuedCount: 1);
      expect(rightSegmentsOf(line), [
        'confirm',
        '/tmp/project',
        '3 img',
        '1 queued',
        '0 tokens',
      ]);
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
