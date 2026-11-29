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
    _calls[id]?.phase = phase;
  }

  /// Attaches the resolved arguments to [id].
  void setArgs(ToolCallId id, Map<String, dynamic> args) {
    _calls[id]?.args = args;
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
