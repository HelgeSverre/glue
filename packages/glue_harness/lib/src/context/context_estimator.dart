import 'dart:convert';

import 'package:glue_core/glue_core.dart';

/// Hybrid anchor + trailing-delta token estimator.
///
/// Follows the converged 2026 pattern (`pi`, `opencode` V2, Codex CLI):
/// 1. When the provider reports [UsageInfo] for a turn, anchor on the full
///    billed occupancy (`inputTokens + cacheReadTokens + cacheCreationTokens +
///    outputTokens + reasoningTokens`) at the exact active message count sent.
/// 2. For any messages appended *after* the anchor (e.g., new tool results or
///    the next user prompt), add a conservative `ceil(chars / 4)` + media
///    estimate (`1,500` tokens/image).
/// 3. Invalidate the anchor on compaction, model switch, or conversation reset
///    so stale pre-compaction numbers never skew post-compaction decisions.
class ContextEstimator {
  /// Conservative per-image token estimate (aligned with `opencode` V2 / Codex).
  static const int imageTokenEstimate = 1500;

  /// Structural overhead per message (role header / framing).
  static const int _messageOverheadTokens = 4;

  /// Structural overhead per tool call (name, id, JSON wrapper).
  static const int _toolCallOverheadTokens = 12;

  int? _anchorTokens;
  int _anchorMessageCount = 0;

  /// The last anchored provider occupancy, or `null` when unanchored (before
  /// the first response or right after compaction/model switch).
  int? get anchorTokens => _anchorTokens;

  /// Records authoritative provider usage after a successful turn.
  ///
  /// [activeMessageCount] is the length of the projected message list sent to
  /// the LLM (before appending the new assistant response). After the response
  /// is appended, `_anchorMessageCount` is `activeMessageCount + 1` so the
  /// anchor already covers both the prompt and the assistant's reply.
  void recordProviderUsage(
    UsageInfo usage, {
    required int sentMessageCount,
    bool assistantMessageAppended = true,
  }) {
    final promptTotal =
        usage.inputTokens +
        (usage.cacheReadTokens ?? 0) +
        (usage.cacheCreationTokens ?? 0);
    if (promptTotal <= 0) return;

    final totalOccupancy =
        promptTotal + usage.outputTokens + (usage.reasoningTokens ?? 0);
    _anchorTokens = totalOccupancy;
    _anchorMessageCount = sentMessageCount + (assistantMessageAppended ? 1 : 0);
  }

  /// Drops the cached provider anchor (call after compaction, `/clear`,
  /// session restore, or `/model` switch).
  void invalidateAnchor() {
    _anchorTokens = null;
    _anchorMessageCount = 0;
  }

  /// Estimates total context occupancy for [activeMessages].
  ///
  /// Uses the provider anchor + trailing message delta whenever valid; falls
  /// back to full local estimation over [systemPrompt], [tools], and
  /// [activeMessages] when unanchored.
  int estimateCurrentContext(
    List<Message> activeMessages, {
    String systemPrompt = '',
    List<Tool> tools = const [],
  }) {
    final anchor = _anchorTokens;
    if (anchor != null && activeMessages.length >= _anchorMessageCount) {
      var trailing = 0;
      for (var i = _anchorMessageCount; i < activeMessages.length; i++) {
        trailing += estimateMessage(activeMessages[i]);
      }
      return anchor + trailing;
    }

    return estimateMessages(
      activeMessages,
      systemPrompt: systemPrompt,
      toolSchemaTokens: estimateToolSchemas(tools),
    );
  }

  /// Pure local estimate for [messages] plus optional [systemPrompt] and
  /// [toolSchemaTokens]. Used for cut-point selection, shrink checks, and
  /// unanchored fallback.
  int estimateMessages(
    List<Message> messages, {
    String systemPrompt = '',
    int toolSchemaTokens = 0,
  }) {
    var total = estimateText(systemPrompt) + toolSchemaTokens;
    for (final msg in messages) {
      total += estimateMessage(msg);
    }
    return total;
  }

  /// Estimates tokens for a single [Message], including text, tool calls, and
  /// multimodal [ContentPart]s.
  int estimateMessage(Message msg) {
    var total = _messageOverheadTokens;

    final text = msg.text;
    if (text != null && text.isNotEmpty) {
      total += estimateText(text);
    }

    for (final tc in msg.toolCalls) {
      total += _toolCallOverheadTokens;
      total += estimateText(tc.name);
      if (tc.arguments.isNotEmpty) {
        total += estimateText(jsonEncode(tc.arguments));
      }
    }

    final parts = msg.contentParts;
    if (parts != null) {
      for (final part in parts) {
        switch (part) {
          case TextPart(:final text):
            total += estimateText(text);
          case ImagePart():
            total += imageTokenEstimate;
          case ResourceLinkPart(:final uri, :final name, :final description):
            total +=
                estimateText(uri) +
                estimateText(name ?? '') +
                estimateText(description ?? '') +
                16;
        }
      }
    }

    return total;
  }

  /// Estimates token overhead of the active tool definitions sent alongside
  /// the prompt.
  int estimateToolSchemas(List<Tool> tools) {
    var total = 0;
    for (final tool in tools) {
      total += 16 + estimateText(jsonEncode(tool.toSchema()));
    }
    return total;
  }

  /// Ceiling `chars / 4` heuristic (matches `pi` and Codex CLI).
  static int estimateText(String text) {
    if (text.isEmpty) return 0;
    return (text.length + 3) ~/ 4;
  }
}
