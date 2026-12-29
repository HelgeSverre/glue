import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/context/context_estimator.dart';

/// Result of choosing where to split a conversation slice into
/// `[toSummarize, keptTail]`.
class CutPointResult {
  const CutPointResult({
    required this.cutIndex,
    required this.isSplitTurn,
    required this.turnStartIndex,
  });

  /// Index inside the active tail slice where verbatim kept messages start.
  ///
  /// - `0`: nothing to compact (conversation is already within [keepRecentTokens]).
  /// - `1 .. length - 1`: compact `messages[0..cutIndex)`, keep `messages[cutIndex..]`.
  /// - `length`: compact everything in `messages` (e.g., overflow on a single huge turn).
  final int cutIndex;

  /// True when [cutIndex] lands on a [Role.assistant] message inside a single
  /// multi-tool user turn rather than at a fresh [Role.user] message boundary.
  final bool isSplitTurn;

  /// When [isSplitTurn] is true, the index of the [Role.user] message that
  /// initiated the split turn (or `0` if that user turn was already ahead of
  /// a prior compaction boundary). Otherwise `-1`.
  final int turnStartIndex;
}

/// Token-budgeted compaction cut-point selector (`pi`-style).
///
/// Key invariants:
/// 1. **Never cuts at [Role.toolResult]**, so `tool_call` / `tool_result`
///    pairs are never orphaned across a compaction boundary.
/// 2. **Works on single-user multi-tool turns**: unlike turn-counting schemes,
///    a 1-user-prompt, 40-tool-call coding loop can still cut cleanly at an
///    interior `assistant` boundary (`isSplitTurn == true`).
/// 3. **Preserves an unanswered trailing user prompt**: when auto-compacting
///    right after the user submits a new prompt (before the model replies),
///    that trailing `user` message stays in the kept tail whenever possible.
class CompactionCutPoint {
  const CompactionCutPoint._();

  /// Returns whether index [index] is a structurally valid start of the kept
  /// tail. Tool results can never begin the kept tail because their parent
  /// assistant `tool_use` block would have been summarized away.
  static bool isValidCutPoint(List<Message> messages, int index) {
    if (index < 0 || index >= messages.length) return false;
    final role = messages[index].role;
    return role == Role.user || role == Role.assistant;
  }

  /// Walks backwards from the end of [messages], keeping up to
  /// [keepRecentTokens] of recent messages while stopping at a valid cut point.
  ///
  /// When [allowCompactAll] is `true` (e.g. reactive overflow or `/compact` on
  /// a single giant exchange), may advance [CutPointResult.cutIndex] to
  /// `messages.length` (or preserve only a trailing unanswered `user` message)
  /// so compaction always frees space.
  static CutPointResult select(
    List<Message> messages, {
    required ContextEstimator estimator,
    required int keepRecentTokens,
    bool allowCompactAll = false,
  }) {
    if (messages.isEmpty) {
      return const CutPointResult(
        cutIndex: 0,
        isSplitTurn: false,
        turnStartIndex: -1,
      );
    }

    final validPoints = <int>[
      for (var i = 0; i < messages.length; i++)
        if (isValidCutPoint(messages, i)) i,
    ];

    if (validPoints.isEmpty) {
      return CutPointResult(
        cutIndex: allowCompactAll ? messages.length : 0,
        isSplitTurn: false,
        turnStartIndex: -1,
      );
    }

    // Walk backwards accumulating token estimates until keepRecentTokens is
    // exceeded.
    var accumulated = 0;
    var cutIndex = 0;
    for (var i = messages.length - 1; i >= 0; i--) {
      accumulated += estimator.estimateMessage(messages[i]);
      if (accumulated > keepRecentTokens) {
        // messages[i] pushed the tail past keepRecentTokens, so the kept tail
        // starts at the first valid boundary strictly after i (never cutting
        // on Role.toolResult). When no valid boundary exists after i (e.g. a
        // huge trailing toolResult), either compact all (if forced/overflow)
        // or keep the owning valid boundary at or before i so tool pairs stay
        // intact.
        cutIndex =
            _firstValidAtOrAfter(validPoints, i + 1) ??
            (allowCompactAll
                ? messages.length
                : (_lastValidAtOrBefore(validPoints, i) ?? 0));
        break;
      }
    }

    // If the entire tail fits inside keepRecentTokens (cutIndex == 0):
    // - On normal auto-compact, nothing needs splitting unless we're forced.
    // - On forced/overflow compaction, pick the last valid boundary > 0 (or
    //   compact everything except a brand-new unanswered trailing user turn).
    if (cutIndex == 0 && allowCompactAll) {
      final hasPendingUserPrompt =
          messages.length > 1 && messages.last.role == Role.user;
      if (hasPendingUserPrompt) {
        cutIndex = messages.length - 1;
      } else {
        final nonZeroPoints = validPoints.where((idx) => idx > 0).toList();
        if (nonZeroPoints.isNotEmpty && keepRecentTokens > 0) {
          // Keep just the final assistant/user boundary if smaller than full
          // conversation; if even that is huge, caller can pass keepRecent=0.
          cutIndex = nonZeroPoints.last;
        } else {
          cutIndex = messages.length;
        }
      }
    }

    if (cutIndex <= 0) {
      return const CutPointResult(
        cutIndex: 0,
        isSplitTurn: false,
        turnStartIndex: -1,
      );
    }

    if (cutIndex >= messages.length) {
      return CutPointResult(
        cutIndex: messages.length,
        isSplitTurn: false,
        turnStartIndex: -1,
      );
    }

    final cutMsg = messages[cutIndex];
    final isSplitTurn = cutMsg.role == Role.assistant;
    var turnStart = -1;
    if (isSplitTurn) {
      turnStart = 0;
      for (var i = cutIndex - 1; i >= 0; i--) {
        if (messages[i].role == Role.user) {
          turnStart = i;
          break;
        }
      }
    }

    return CutPointResult(
      cutIndex: cutIndex,
      isSplitTurn: isSplitTurn,
      turnStartIndex: turnStart,
    );
  }

  /// Adjusts an arbitrary [index] (for example, restored from a persisted
  /// `conversation.jsonl` replay) to a safe boundary inside `[0, messages.length]`
  /// that never lands on a [Role.toolResult].
  static int clampToValidBoundary(List<Message> messages, int index) {
    if (messages.isEmpty || index <= 0) return 0;
    if (index >= messages.length) return messages.length;
    if (isValidCutPoint(messages, index)) return index;
    // Advance past trailing tool results to the next valid boundary.
    for (var i = index + 1; i < messages.length; i++) {
      if (isValidCutPoint(messages, i)) return i;
    }
    return messages.length;
  }

  static int? _firstValidAtOrAfter(List<int> validPoints, int target) {
    for (final idx in validPoints) {
      if (idx >= target) return idx;
    }
    return null;
  }

  static int? _lastValidAtOrBefore(List<int> validPoints, int target) {
    for (var i = validPoints.length - 1; i >= 0; i--) {
      if (validPoints[i] <= target) return validPoints[i];
    }
    return null;
  }
}
