/// The bottom status footer (B2 minimal style): hairline above the prompt,
/// quiet un-filled metadata row underneath.
///
/// The surface gathers the state (mode, model, cwd, MCP health, token count)
/// because it owns it; this module owns the composition and styling.
library;

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/styled.dart';

/// Separator between status segments.
const String statusSegmentSeparator = ' · ';

/// High-context warning threshold (percentage of context window).
const int _highContextThresholdPct = 75;

final RegExp _contextPercentPattern = RegExp(r'\((\d+)%\)$');

/// Visual tone for the leading status dot/spinner.
enum StatusTone { ready, active, confirm, error }

/// A composed status line, ready to hand to `Layout.paintStatus`.
class StatusLine {
  const StatusLine({required this.left, required this.right});

  /// Left half: status dot/mode, active model, and reasoning effort.
  final String left;

  /// Right half: approval mode, cwd, scroll/MCP alerts, context gauge, tokens.
  final String right;

  /// Composes both halves for the minimal B2 footer.
  ///
  /// [modeLabel] is the human word for the current mode (`Ready`,
  /// `⠙ Generating`, `⠙ Tool`, `? Approve`, …). [cwd] is truncated to 30
  /// columns here so the rule lives in one place.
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
    int queuedCount = 0,
    int attachedImageCount = 0,
    StatusTone? tone,
  }) {
    final resolvedTone = tone ?? _inferTone(modeLabel);
    final sep = statusSegmentSeparator.styled.fg256(240).toString();

    final leftParts = <String>[
      _formatMode(modeLabel, resolvedTone),
      modelLabel.styled.fg256(245).toString(),
      if (reasoningLabel != null) reasoningLabel.styled.fg256(240).toString(),
    ];

    final mcp = _mcpSegment(mcpUnhealthy, mcpAwaitingAuth);
    final rightParts = <String>[
      approvalLabel.styled.fg256(240).toString(),
      ansiTruncate(cwd, 30).styled.fg256(240).toString(),
      if (attachedImageCount > 0)
        '$attachedImageCount img'.styled.yellow.toString(),
      if (queuedCount > 0) '$queuedCount queued'.styled.yellow.toString(),
      if (scrollOffset > 0) '↑$scrollOffset'.styled.yellow.toString(),
      if (mcp != null) mcp.styled.fg256(214).toString(),
      if (contextGauge != null) _styleContextGauge(contextGauge),
      tokenLabel.styled.fg256(240).toString(),
    ];

    return StatusLine(
      left: ' ${leftParts.join(sep)} ',
      right: ' ${rightParts.join(sep)} ',
    );
  }

  static StatusTone _inferTone(String modeLabel) {
    if (modeLabel == 'Ready') return StatusTone.ready;
    if (modeLabel.startsWith('?')) return StatusTone.confirm;
    if (modeLabel.startsWith('✗')) return StatusTone.error;
    return StatusTone.active;
  }

  static String _formatMode(String modeLabel, StatusTone tone) {
    final trimmed = modeLabel.trim();
    if (tone == StatusTone.ready) {
      return '${'●'.styled.fg256(78)} ${trimmed.styled.fg256(252)}';
    }
    if (tone == StatusTone.error) {
      return '${'●'.styled.red} ${trimmed.styled.red}';
    }
    if (tone == StatusTone.confirm) {
      final clean = trimmed.startsWith('?')
          ? trimmed.substring(1).trimLeft()
          : trimmed;
      return '${'?'.styled.yellow} ${clean.styled.fg256(252)}';
    }
    // Active (generating / tool running / bash running): if the caller passed
    // a leading spinner glyph, tint just the glyph yellow; otherwise add ●.
    final spaceIdx = trimmed.indexOf(' ');
    if (spaceIdx > 0 && spaceIdx <= 2) {
      final glyph = trimmed.substring(0, spaceIdx);
      final rest = trimmed.substring(spaceIdx + 1);
      return '${glyph.styled.yellow} ${rest.styled.fg256(252)}';
    }
    return '${'●'.styled.yellow} ${trimmed.styled.fg256(252)}';
  }

  static String _styleContextGauge(String gauge) {
    final match = _contextPercentPattern.firstMatch(gauge);
    final pct = match != null ? int.tryParse(match.group(1)!) : null;
    if (pct != null && pct >= _highContextThresholdPct) {
      return gauge.styled.fg256(214).toString();
    }
    return gauge.styled.fg256(245).toString();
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
