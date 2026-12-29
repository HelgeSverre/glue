/// Per-tool-call UI state for the life of one transcript.
///
/// A tool call becomes visible on three separate events — `pending`
/// (needs approval?), `call` (arguments are now known) and `result` — and the
/// renderer needs whatever the latest of those produced. The bookkeeping was a
/// map plus a phase enum inside the app controller; it is a value registry with
/// no dependency on the terminal, so it lives here and is unit-tested.
library;

import 'package:glue/src/rendering/block_renderer.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';

/// Lifecycle of one tool call as the user sees it.
enum ToolPhase {
  /// Announced by the provider, arguments not yet known.
  preparing,

  /// Blocked on the confirmation modal.
  awaitingApproval,

  /// Executing.
  running,

  /// Finished successfully (or with a tool-level error we are about to show).
  done,

  /// The user declined it.
  denied,

  /// Aborted with the turn.
  cancelled,

  /// The call itself failed before producing a result.
  error,
}

/// Mutable UI state for one tool call.
class ToolCallUiState {
  ToolCallUiState({
    required this.id,
    required this.name,
    this.phase = ToolPhase.preparing,
  });

  final ToolCallId id;
  final String name;
  Map<String, dynamic>? args;
  ToolPhase phase;
  DateTime? startedAt;
  Duration? duration;
  bool? resultSuccess;
  String? resultSummary;
  String? resultContent;
  Map<String, dynamic> resultMetadata = const {};

  /// Whether the call is still in flight (used when a turn is cancelled).
  bool get isInFlight =>
      phase == ToolPhase.preparing ||
      phase == ToolPhase.awaitingApproval ||
      phase == ToolPhase.running;

  /// The render-facing projection.
  ToolCallRenderState toRenderState() => ToolCallRenderState(
    name: name,
    args: args,
    phase: switch (phase) {
      ToolPhase.preparing => ToolCallPhase.preparing,
      ToolPhase.awaitingApproval => ToolCallPhase.awaitingApproval,
      ToolPhase.running => ToolCallPhase.running,
      ToolPhase.done => ToolCallPhase.done,
      ToolPhase.denied => ToolCallPhase.denied,
      ToolPhase.cancelled => ToolCallPhase.cancelled,
      ToolPhase.error => ToolCallPhase.error,
    },
    startedAt: startedAt,
    duration: duration,
    resultSuccess: resultSuccess,
    resultSummary: resultSummary,
    resultContent: resultContent,
    resultMetadata: resultMetadata,
  );
}

/// The tool calls of the current transcript, newest state per call.
class ToolCallUiRegistry {
  final Map<ToolCallId, ToolCallUiState> _calls = {};

  /// Number of tracked calls (for assertions/tests).
  int get length => _calls.length;

  /// State for [id], or `null` when the call is unknown.
  ToolCallUiState? operator [](ToolCallId id) => _calls[id];

  /// The render projection for [id], or `null` when unknown.
  ToolCallRenderState? renderStateFor(ToolCallId id) =>
      _calls[id]?.toRenderState();

  /// Records a call announced without arguments (pending event). Returns the
  /// existing state when the call is already known, so a repeated pending event
  /// does not reset a phase the call has already progressed past.
  ToolCallUiState announce(ToolCallId id, String name) =>
      _calls.putIfAbsent(id, () => ToolCallUiState(id: id, name: name));

  /// Sets the phase for [id] if the call is tracked.
  void setPhase(ToolCallId id, ToolPhase phase) {
    final state = _calls[id];
    if (state == null) return;
    state.phase = phase;
    if (phase == ToolPhase.running) {
      state.startedAt ??= DateTime.now();
    }
  }

  /// Attaches the resolved arguments to [id].
  void setArgs(ToolCallId id, Map<String, dynamic> args) {
    _calls[id]?.args = args;
  }

  /// Settles [result.callId] in place with its final outcome, elapsed duration,
  /// summary, content, and structured tool metadata.
  void recordResult(ToolResult result) {
    final state = _calls[result.callId];
    if (state == null) return;
    state
      ..phase = result.success ? ToolPhase.done : ToolPhase.error
      ..resultSuccess = result.success
      ..resultSummary = result.summary
      ..resultContent = result.content
      ..resultMetadata = result.metadata;
    final started = state.startedAt;
    if (started != null) {
      state.duration = DateTime.now().difference(started);
    }
  }

  /// Marks in-flight calls as cancelled and returns their ids, so the caller can
  /// report which tools were abandoned with the turn.
  List<ToolCallId> cancelInFlight() {
    final cancelled = <ToolCallId>[];
    for (final state in _calls.values) {
      if (!state.isInFlight) continue;
      state.phase = ToolPhase.cancelled;
      cancelled.add(state.id);
    }
    return cancelled;
  }

  /// Drops all tracked calls (transcript reset).
  void clear() => _calls.clear();
}

/// Resolved display identity and argument lines for a tool confirmation modal.
///
/// Unwraps `call_tool` invocations to the real deferred target tool name and
/// its inner `arguments` map so the user reviews — and optionally trusts —
/// the concrete target tool rather than blanket-trusting `call_tool`.
({String toolName, List<String> bodyLines}) describeToolApproval(
  ToolCall call,
  PermissionGate gate,
) {
  final effectiveName = gate.effectiveToolName(call);
  final rawTool = gate.tools[call.name];
  final Map<String, dynamic> displayArgs;
  if (rawTool is CallTool) {
    final inner = call.arguments['arguments'];
    if (inner is Map<String, dynamic>) {
      displayArgs = inner;
    } else if (inner is Map) {
      displayArgs = inner.map((k, v) => MapEntry(k.toString(), v));
    } else {
      displayArgs = const <String, dynamic>{};
    }
  } else {
    displayArgs = call.arguments;
  }
  final bodyLines = displayArgs.entries
      .map((e) => '${e.key}: ${e.value}')
      .toList();
  if (bodyLines.isEmpty) bodyLines.add('(no arguments)');
  return (toolName: effectiveName, bodyLines: bodyLines);
}

/// Appends [name] to `trusted_tools` in the user's config file at [configPath].
/// Returns a user-facing warning message if persistence fails, or `null` on
/// success.
String? persistTrustedToolToConfig({
  required String configPath,
  required String name,
}) {
  try {
    final store = ConfigStore(configPath);
    store.update((c) {
      final tools = (c['trusted_tools'] as List?)?.cast<String>() ?? [];
      if (!tools.contains(name)) {
        tools.add(name);
        c['trusted_tools'] = tools;
      }
    });
    return null;
  } catch (e) {
    // Persistence failed (read-only config, disk full, malformed yaml). The
    // tool stays trusted for this session; tell the user it won't survive a
    // restart rather than swallowing it silently (L15).
    return "Couldn't persist '$name' to trusted tools: $e "
        '(it stays trusted for this session only).';
  }
}

/// Emits a completed `tool.approval` observability span when [obs] is active.
void recordToolApprovalSpan(
  Observability? obs, {
  required ToolCallId callId,
  required String toolName,
  Map<String, dynamic> extra = const {},
}) {
  final span = obs?.startSpan(
    'tool.approval',
    kind: 'tool.approval',
    attributes: {
      'openinference.span.kind': 'TOOL',
      'tool_call.id': callId,
      'tool.name': toolName,
      ...extra,
    },
  );
  if (span == null) return;
  span.setStatus('ok');
  obs!.endSpan(span);
}
