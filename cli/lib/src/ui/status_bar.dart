/// The bottom status footer (B2 minimal style): hairline above the prompt,
/// quiet un-filled metadata row underneath.
///
/// The surface gathers the state (mode, model, cwd, MCP health, token count)
/// because it owns it; this module owns the composition and styling.
library;

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/ui/surface_palette.dart';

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
    final p = SurfacePalette.active;
    final resolvedTone = tone ?? _inferTone(modeLabel);
    final sep = p.fgMuted(statusSegmentSeparator);

    final leftParts = <String>[
      _formatMode(modeLabel, resolvedTone, p),
      p.fgSecondary(modelLabel),
      if (reasoningLabel != null) p.fgMuted(reasoningLabel),
    ];

    final mcp = _mcpSegment(mcpUnhealthy, mcpAwaitingAuth);
    final rightParts = <String>[
      p.fgMuted(approvalLabel),
      p.fgMuted(ansiTruncate(cwd, 30)),
      if (attachedImageCount > 0) p.accentGlyph('$attachedImageCount img'),
      if (queuedCount > 0) p.accentGlyph('$queuedCount queued'),
      if (scrollOffset > 0) p.accentGlyph('↑$scrollOffset'),
      if (mcp != null) p.fgWarning(mcp),
      if (contextGauge != null) _styleContextGauge(contextGauge, p),
      p.fgMuted(tokenLabel),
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

  static String _formatMode(
    String modeLabel,
    StatusTone tone,
    SurfacePalette p,
  ) {
    final trimmed = modeLabel.trim();
    if (tone == StatusTone.ready) {
      return '${p.fgSuccess('●')} ${p.fgPrimary(trimmed)}';
    }
    if (tone == StatusTone.error) {
      if (p.isLight) {
        return '${p.fgDanger('●')} ${p.fgDanger(trimmed)}';
      }
      return '${'●'.styled.red} ${trimmed.styled.red}';
    }
    if (tone == StatusTone.confirm) {
      final clean = trimmed.startsWith('?')
          ? trimmed.substring(1).trimLeft()
          : trimmed;
      return '${p.accentGlyph('?')} ${p.fgPrimary(clean)}';
    }
    // Active (generating / tool running / bash running): if the caller passed
    // a leading spinner glyph, tint just the glyph; otherwise add ●.
    final spaceIdx = trimmed.indexOf(' ');
    if (spaceIdx > 0 && spaceIdx <= 2) {
      final glyph = trimmed.substring(0, spaceIdx);
      final rest = trimmed.substring(spaceIdx + 1);
      return '${p.accentGlyph(glyph)} ${p.fgPrimary(rest)}';
    }
    return '${p.accentGlyph('●')} ${p.fgPrimary(trimmed)}';
  }

  static String _styleContextGauge(String gauge, SurfacePalette p) {
    final match = _contextPercentPattern.firstMatch(gauge);
    final pct = match != null ? int.tryParse(match.group(1)!) : null;
    if (pct != null && pct >= _highContextThresholdPct) {
      return p.fgWarning(gauge);
    }
    return p.fgSecondary(gauge);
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

/// Renders the footer hairline divider tinted with [SurfacePalette.active].
String statusHairline(int width) =>
    SurfacePalette.active.fgBorder('─' * (width < 0 ? 0 : width));

/// The reasoning-effort segment, e.g. `R:high+thoughts`.
String formatReasoningLabel(String effort, {required bool showThoughts}) =>
    'R:$effort${showThoughts ? '+thoughts' : ''}';
