/// The bottom status line: which segments appear, in what order, and how they
/// are separated.
///
/// The surface gathers the state (mode, model, cwd, MCP health, token count)
/// because it owns it; this module owns the composition. That used to be ~50
/// lines in the middle of the render loop, which made the rules — when the
/// scroll indicator appears, when MCP collapses to a single segment, where the
/// gauge sits — impossible to test without a terminal.
library;

import 'package:glue/src/rendering/ansi_utils.dart';

/// Separator between right-hand status segments.
const String statusSegmentSeparator = ' · ';

/// A composed status line, ready to hand to `Layout.paintStatus`.
class StatusLine {
  const StatusLine({required this.left, required this.right});

  /// Left half: the bold mode indicator.
  final String left;

  /// Right half: the segment list, space-padded.
  final String right;

  /// Composes both halves.
  ///
  /// [modeLabel] is the human word for the current mode (`Ready`,
  /// `Generating`, `⚙ Tool`, …); the surface picks it because it owns the
  /// mode enum. [cwd] is already shortened; it is truncated to 30 columns
  /// here so the rule lives in one place.
  factory StatusLine.compose({
    required String modeLabel,
    required String approvalLabel,
    required String modelLabel,
    required String cwd,
    required String tokenLabel,
    String? reasoningLabel,
    String? contextGauge,
    int scrollOffset = 0,
    int mcpUnhealthy = 0,
    int mcpAwaitingAuth = 0,
  }) {
    final segments = [
      modelLabel,
      ?reasoningLabel,
      '[$approvalLabel]',
      ansiTruncate(cwd, 30),
      if (scrollOffset > 0) '↑$scrollOffset',
      ?_mcpSegment(mcpUnhealthy, mcpAwaitingAuth),
      ?contextGauge,
      tokenLabel,
    ];
    return StatusLine(
      left: ' \x1b[1m$modeLabel\x1b[22m ',
      right: ' ${segments.join(statusSegmentSeparator)} ',
    );
  }

  /// MCP health is silent when nothing is wrong. When every unhealthy server
  /// is merely waiting for auth, show the key rather than the warning so the
  /// user knows the fix is `/mcp auth` and not a restart.
  static String? _mcpSegment(int unhealthy, int awaitingAuth) {
    if (unhealthy == 0) return null;
    if (unhealthy == awaitingAuth) return 'MCP:$awaitingAuth🔑';
    return 'MCP:$unhealthy⚠';
  }
}

/// The reasoning-effort segment, e.g. `R:high+thoughts`.
String formatReasoningLabel(String effort, {required bool showThoughts}) =>
    'R:$effort${showThoughts ? '+thoughts' : ''}';
