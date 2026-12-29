/// Rebuilding a live conversation from a persisted session transcript.
///
/// A session on disk is a JSONL log of events. Resuming (or forking) means
/// turning that log back into (a) the LLM-facing `Message` history an
/// `AgentCore` needs and (b) the flat replay log a surface renders. Both come
/// from one normalisation pass, so they cannot drift — that is the reason this
/// lives in one function rather than two walkers.
library;

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/agent/agent_core.dart';
import 'package:glue_harness/src/session/session_event_normalizer.dart';
import 'package:glue_harness/src/storage/session_attachments.dart';

/// What a resumed session looks like to the caller.
class SessionReplay {
  /// The events the surface renders, in order.
  final List<NormalizedSessionEvent> entries;

  final int userCount;
  final int assistantCount;
  final String? firstUserMessage;
  final String? latestUserMessage;
  final String? firstAssistantMessage;
  final String? latestAssistantMessage;

  /// Every tool the session called, in call order.
  final List<String> toolNames;

  /// Per-role token totals aggregated from persisted `usage` JSONL rows.
  /// Always non-null but may have an empty `rows` list when no usage was
  /// ever recorded (Ollama session, very old session predating recordUsage).
  final UsageReport totalUsage;

  const SessionReplay({
    required this.entries,
    required this.userCount,
    required this.assistantCount,
    required this.totalUsage,
    this.firstUserMessage,
    this.latestUserMessage,
    this.firstAssistantMessage,
    this.latestAssistantMessage,
    this.toolNames = const [],
  });
}

/// Rebuilds [agent]'s conversation from [events] and returns the replay log.
///
/// Side effect: appends the replayed messages to [agent] and repairs any
/// dangling `tool_use` block (a session that crashed mid-tool would otherwise
/// be rejected by every provider on the next request).
SessionReplay replayEventsIntoAgent(
  List<Map<String, dynamic>> events,
  AgentCore agent, {
  String? sessionDir,
}) {
  // One normalisation pass feeds both the LLM conversation rebuild below
  // and the surface replay log, so the two cannot drift.
  final normalized = normalizeSessionEvents(events).toList();
  var userCount = 0;
  var assistantCount = 0;
  String? firstUserMessage;
  String? latestUserMessage;
  String? firstAssistantMessage;
  String? latestAssistantMessage;
  final toolNames = <String>[];
  CompactionRecord? latestCompaction;

  String? pendingAssistantText;
  var pendingToolCalls = <ToolCall>[];
  var pendingToolResults = <Message>[];

  void flushPending() {
    // Emit the pending assistant turn when it produced *either* visible
    // text *or* tool calls. A turn where the model went straight to tools
    // (no assistant text — H1) still owns an assistant message carrying the
    // tool_use blocks; dropping it would strip the calls + their results
    // from the replayed conversation. All provider mappers accept a
    // tool-use-only assistant message (null/empty text).
    final hasText = pendingAssistantText != null;
    final hasToolCalls = pendingToolCalls.isNotEmpty;
    if (hasText || hasToolCalls) {
      agent.addMessage(
        Message.assistant(
          text: pendingAssistantText,
          toolCalls: pendingToolCalls,
        ),
      );
      // Only surface a replay entry / bump the count for visible assistant
      // text — a tool-only turn already contributes its own toolCall
      // entries and would otherwise render as an empty assistant block.
      if (hasText) assistantCount++;
      for (final tr in pendingToolResults) {
        agent.addMessage(tr);
      }
    }
    pendingAssistantText = null;
    pendingToolCalls = [];
    pendingToolResults = [];
  }

  for (final event in normalized) {
    switch (event.kind) {
      case NormalizedSessionEventKind.user:
        flushPending();
        final displayText = event.visibleText.isNotEmpty
            ? event.visibleText
            : event.images.map((i) => '[attached image: ${i.name}]').join(' ');
        firstUserMessage ??= displayText;
        latestUserMessage = displayText;
        final imageParts = sessionDir != null && event.images.isNotEmpty
            ? SessionAttachmentStore.loadImageParts(
                sessionDir: sessionDir,
                attachments: event.images,
              )
            : const <ImagePart>[];
        agent.addMessage(
          imageParts.isEmpty
              ? Message.user(displayText)
              : Message.user(
                  displayText,
                  contentParts: <ContentPart>[
                    if (displayText.isNotEmpty) TextPart(displayText),
                    ...imageParts,
                  ],
                ),
        );
        userCount++;

      case NormalizedSessionEventKind.assistant:
        flushPending();
        firstAssistantMessage ??= event.visibleText;
        latestAssistantMessage = event.visibleText;
        pendingAssistantText = event.text;

      case NormalizedSessionEventKind.toolCall:
        final name = event.toolName!;
        final id = ToolCallId(
          event.toolCallId ?? 'replay_${pendingToolCalls.length}',
        );
        final args = event.toolArguments ?? const <String, dynamic>{};
        pendingToolCalls.add(ToolCall(id: id, name: name, arguments: args));
        toolNames.add(name);

      case NormalizedSessionEventKind.toolResult:
        final callId = event.toolCallId;
        if (callId != null) {
          pendingToolResults.add(
            Message.toolResult(callId: ToolCallId(callId), content: event.text),
          );
        }

      case NormalizedSessionEventKind.compaction:
        flushPending();
        if (event.compactionRecord != null) {
          latestCompaction = event.compactionRecord;
        }

      case NormalizedSessionEventKind.subagentSpawned:
      case NormalizedSessionEventKind.subagentEvent:
      case NormalizedSessionEventKind.subagentCompleted:
        // Subagent activity is a side channel — it does not enter the
        // parent's conversation history, but it is part of the replay log so
        // the CLI can rebuild its subagent groups.
        flushPending();
    }
  }
  flushPending();

  // A session that crashed mid-tool leaves a dangling `tool_use` block with
  // no matching `tool_result`, which every provider rejects (400) on the
  // next request. Repair the replayed history the same way the cancel path
  // does before we hand it back to the model (H2).
  agent.ensureToolResultsComplete();

  // Restore the latest durable compaction checkpoint so resumed/forked
  // sessions pick up from the compacted projection instead of immediately
  // overflowing on turn 1.
  if (latestCompaction != null) {
    agent.contextManager?.restoreCompaction(latestCompaction);
  }

  return SessionReplay(
    entries: normalized,
    userCount: userCount,
    assistantCount: assistantCount,
    firstUserMessage: firstUserMessage,
    latestUserMessage: latestUserMessage,
    firstAssistantMessage: firstAssistantMessage,
    latestAssistantMessage: latestAssistantMessage,
    toolNames: toolNames,
    totalUsage: buildUsageReport(usageEvents: events),
  );
}
