import 'dart:async';
import 'dart:convert';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/context/context_manager.dart';
import 'package:glue_harness/src/context/turn_checkpoint.dart';
import 'package:glue_harness/src/observability/observability.dart';
import 'package:glue_harness/src/observability/redaction.dart';
import 'package:glue_strategies/glue_strategies.dart' show OverflowClassifier;

// Re-export the data types and event vocabulary that were originally
// declared here. Consumers that import this file continue to get the
// same names; the types now live in `_proposed_core/` so strategies can
// depend on them without crossing the harness layer.
export 'package:glue_core/src/agent_event.dart';
export 'package:glue_core/src/content_part.dart';
export 'package:glue_core/src/llm_client.dart';
export 'package:glue_core/src/message.dart';
export 'package:glue_core/src/tool.dart' show Tool;

// ---------------------------------------------------------------------------
// Agent core
// ---------------------------------------------------------------------------

/// The agent core manages the LLM ↔ tool execution loop.
///
/// It runs independently from the UI, emitting [AgentEvent]s that the
/// application subscribes to. The agentic loop:
///
/// 1. Send messages to the LLM.
/// 2. Stream back text and/or tool calls.
/// 3. If tool calls are present: wait for execution results, add them to
///    the conversation, and go to step 1.
/// 4. If no tool calls: done.
class AgentCore {
  LlmClient llm;
  final Map<String, Tool> tools;
  String modelId;

  /// Hard ceiling on ReAct iterations (LLM↔tool round-trips) within a single
  /// [run]. Guards against a model that keeps calling tools forever — a
  /// headless/subagent run has no Escape key (M5). On exhaustion [run] yields
  /// an [AgentNotice] and stops cleanly with [AgentDone].
  final int maxIterations;

  final List<Message> _conversation = [];

  /// Cumulative usage across every LLM call this core has run. Surfaces
  /// (CLI status bar, ACP `session/usage_summary`, tests) read it
  /// directly via [stats]. The old `tokenCount` field has been removed —
  /// it counted only `input + output` and undercounted heavy-cache
  /// sessions, which the status bar then displayed in conflict with
  /// `/usage`. Use `stats.totalTokens` for the all-buckets total or
  /// `stats.billedInputTokens` to compute hit rate.
  final UsageStats stats = UsageStats();

  /// Billed input tokens of the most recent completed turn (uncached input +
  /// cache reads) — i.e. what the model actually saw. The numerator for the
  /// status-bar context-occupancy gauge. Distinct from [stats], which is the
  /// cumulative lifetime total. Zero until the first turn completes.
  int lastTurnInputTokens = 0;

  /// Optional observability sink. When non-null, tool invocations emit
  /// `tool.<name>` spans and fatal agent errors emit `agent.error` spans.
  final Observability? _obs;
  final ObservabilitySpan? _traceParent;

  /// Optional predicate to exclude tools before sending to the LLM.
  bool Function(Tool)? toolFilter;

  /// Optional durable context-window manager.
  ///
  /// When set, handles pre-call auto-compaction, reactive one-shot overflow
  /// recovery, hybrid provider-anchor token estimation, and execution-time
  /// tool-output spill-to-disk. The raw [_conversation] is never mutated by
  /// compaction — only the LLM-facing projection changes.
  ContextManager? contextManager;

  /// Optional provider returning the on-disk `conversation.jsonl` path so
  /// compaction checkpoints include a `<transcript-path>` recovery pointer.
  String? Function()? transcriptPathProvider;

  /// Optional in-memory per-turn file-edit checkpoint tracker for `/rewind`.
  ///
  /// When set, captures pre-turn file snapshots from successful file-edit tool
  /// results and commits a checkpoint at the end of each turn that modified at
  /// least one file (including cancelled or errored turns).
  TurnCheckpointTracker? checkpointTracker;

  /// Tools to send to the LLM, filtered by [toolFilter] when set.
  List<Tool> get allowedTools {
    if (toolFilter == null) return tools.values.toList();
    return tools.values.where(toolFilter!).toList();
  }

  /// One-shot notices yielded at the start of the first [run] call.
  ///
  /// Set by [ServiceLocator] / [AgentManager] when boot-time inspection of
  /// the model catalog finds something the user should know about — e.g.
  /// "your model doesn't support tool calling; starting in chat-only
  /// mode" or a malformed `~/.glue/models.yaml` overlay. Cleared after they
  /// are yielded once. Surfaces (TUI, ACP, --print) render `AgentNotice`
  /// uniformly.
  final List<AgentNotice> _startupNotices = [];

  /// Queue a one-shot [AgentNotice] to fire at the top of the next
  /// [run]. Overwrites any previously-queued startup notices — use
  /// [addStartupNotice] when multiple boot diagnostics may coexist.
  void setStartupNotice(String message, {String kind = 'info'}) {
    _startupNotices
      ..clear()
      ..add(AgentNotice(message, kind: kind));
  }

  /// Append a one-shot [AgentNotice] to fire at the top of the next [run]
  /// without replacing notices queued earlier during startup.
  void addStartupNotice(String message, {String kind = 'info'}) {
    _startupNotices.add(AgentNotice(message, kind: kind));
  }

  /// Completers keyed by tool call ID for parallel tool execution.
  final Map<ToolCallId, Completer<ToolResult>> _pendingToolResults = {};

  /// Set by [abort] when the current run is cancelled. Checked before the
  /// post-`Future.wait` tool_result append loop so a generator that resumes
  /// after cancellation does not write duplicate tool_result messages.
  bool _aborted = false;

  AgentCore({
    required this.llm,
    required this.tools,
    String? modelId,
    this.maxIterations = 100,
    this.checkpointTracker,
    this._obs,
    this._traceParent,
  }) : modelId = modelId ?? 'unknown';

  /// The full conversation history.
  List<Message> get conversation => List.unmodifiable(_conversation);

  /// Adds a message directly to the conversation history.
  void addMessage(Message message) => _conversation.add(message);

  /// Clear all conversation history (for session fork / `/clear`).
  void clearConversation() {
    _conversation.clear();
    contextManager?.reset();
    checkpointTracker?.clear();
    lastTurnInputTokens = 0;
  }

  /// Runs a [userMessage] through the agent loop.
  ///
  /// Returns a stream of [AgentEvent]s that the UI subscribes to.
  /// Pass [userContentParts] for multimodal input (images, resource
  /// links) — the LLM mappers will serialise them per provider.
  Stream<AgentEvent> run(
    String userMessage, {
    List<ContentPart>? userContentParts,
  }) async* {
    // Drain one-shot startup notices (set by ServiceLocator /
    // AgentManager when boot-time inspection flagged something — e.g.
    // malformed local models.yaml or catalogued tool-less model). Fires
    // once per session.
    if (_startupNotices.isNotEmpty) {
      final notices = List<AgentNotice>.from(_startupNotices);
      _startupNotices.clear();
      for (final notice in notices) {
        yield notice;
      }
    }

    _aborted = false;
    _conversation.add(
      Message.user(userMessage, contentParts: userContentParts),
    );
    checkpointTracker?.beginTurn(
      userMessageIndex: _conversation.length - 1,
      label: userMessage,
    );

    var iterations = 0;
    var overflowRetried = false;
    try {
      while (true) {
        // Max-turn guard (M5). At the top of each pass the conversation is in
        // a valid "ready to send" state (the previous pass appended its tool
        // results), so we can stop cleanly without leaving a dangling
        // tool_use. Do NOT touch the cancel/abort path.
        if (iterations >= maxIterations) {
          yield AgentNotice(
            'Reached the maximum of $maxIterations agent iterations without a '
            'final answer — stopping. Send another message to continue.',
            kind: 'warning',
          );
          break;
        }
        iterations++;

        // Proactive auto-compaction before hitting the provider's hard limit.
        final cm = contextManager;
        if (cm != null &&
            cm.shouldAutoCompact(_conversation, tools: allowedTools)) {
          yield AgentNotice('Compacting conversation context…', kind: 'info');
          try {
            final result = await cm.compact(
              _conversation,
              activeClient: llm,
              tools: allowedTools,
              reason: 'auto',
              transcriptPath: transcriptPathProvider?.call(),
            );
            if (result.usage != null) {
              stats.record(result.usage!);
              yield AgentUsage(result.usage!);
            }
            if (result.compacted) {
              lastTurnInputTokens = 0;
              yield AgentNotice(
                'Compacted context (~${result.tokensBefore} → '
                '~${result.tokensAfter} tokens).',
                kind: 'info',
              );
              if (cm.isThrashingHalted) {
                yield AgentNotice(
                  'Auto-compaction paused because context stayed near capacity '
                  'after compaction. Use /compact or /clear to free space.',
                  kind: 'warning',
                );
              }
            }
          } on Object catch (e) {
            yield AgentNotice(
              'Auto-compaction failed ($e) — continuing with current context.',
              kind: 'warning',
            );
          }
        }

        final prepared = cm?.buildActiveView(_conversation) ?? _conversation;

        final assistantText = StringBuffer();
        final toolCalls = <ToolCall>[];
        final toolFutures = <Future<ToolResult>>[];
        final iterationSpan = _obs?.startSpan(
          'agent.iteration',
          kind: 'agent',
          parent: _traceParent,
          attributes: {
            'openinference.span.kind': 'AGENT',
            'llm.message_count': prepared.length,
            'llm.tool_count': allowedTools.length,
            'llm.model_name': modelId,
          },
        );
        final llmSpan = _obs?.startSpan(
          'llm.stream',
          kind: 'llm',
          parent: iterationSpan,
          attributes: {
            'openinference.span.kind': 'LLM',
            'llm.model_name': modelId,
            'llm.input_messages.count': prepared.length,
            'llm.tools.count': allowedTools.length,
            'input.value': redactBody(
              _conversationSummary(prepared),
              maxBytes: 65536,
            ),
          },
        );
        final previousActive = _obs?.activeSpan;
        if (llmSpan != null) _obs!.activeSpan = llmSpan;
        var inputTokens = 0;
        var outputTokens = 0;
        var cacheReadTokens = 0;
        var cacheCreationTokens = 0;
        var sawCacheStats = false;
        var textDeltaCount = 0;
        var emittedOutput = false;
        var retryAfterOverflow = false;
        UsageInfo? lastUsageThisIteration;
        final reasoningArtifacts = <Map<String, dynamic>>[];

        try {
          await for (final chunk in llm.stream(prepared, tools: allowedTools)) {
            switch (chunk) {
              case TextDelta(:final text):
                emittedOutput = true;
                textDeltaCount++;
                if (textDeltaCount == 1) {
                  llmSpan?.addEvent('llm.first_token');
                }
                assistantText.write(text);
                yield AgentTextDelta(text);
              case ThinkingDelta(:final text):
                // Forward but do NOT append to assistantText. Thinking
                // content stays out of the conversation history we send
                // back to the model.
                yield AgentThinkingDelta(text);
              case ReasoningArtifactChunk(:final artifact):
                reasoningArtifacts.add(artifact);
              case ToolCallStart(:final id, :final name):
                emittedOutput = true;
                llmSpan?.addEvent(
                  'llm.tool_call.start',
                  attributes: {'tool_call.id': id, 'tool.name': name},
                );
                yield AgentToolCallPending(id: id, name: name);
              case ToolCallComplete(:final toolCall):
                emittedOutput = true;
                toolCalls.add(toolCall);
                llmSpan?.addEvent(
                  'llm.tool_call.complete',
                  attributes: {
                    'tool_call.id': toolCall.id,
                    'tool.name': toolCall.name,
                  },
                );
                final completer = Completer<ToolResult>();
                _pendingToolResults[toolCall.id] = completer;
                toolFutures.add(completer.future);
                yield AgentToolCall(toolCall);
              case LlmNoticeChunk(:final message, :final kind):
                yield AgentNotice(message, kind: kind);
              case final UsageInfo usage:
                stats.record(usage);
                lastUsageThisIteration = usage;
                inputTokens += usage.inputTokens;
                outputTokens += usage.outputTokens;
                if (usage.cacheReadTokens != null) {
                  cacheReadTokens += usage.cacheReadTokens!;
                  sawCacheStats = true;
                }
                if (usage.cacheCreationTokens != null) {
                  cacheCreationTokens += usage.cacheCreationTokens!;
                  sawCacheStats = true;
                }
                yield AgentUsage(usage);
            }
          }
        } on ToolsNotSupportedException catch (e) {
          // Soft fallback: this provider rejected our tools payload
          // because the underlying model doesn't support function
          // calling. Disable tools for the rest of the session, tell
          // the user once, and retry this turn — the user message is
          // still at the tail of _conversation and the next iteration
          // resends it without a tools array.
          //
          // The exception is thrown BEFORE any chunk is yielded (the
          // 400 is the first thing the daemon returns) so we haven't
          // emitted any partial assistant text or tool calls to the
          // user; the retry is a clean re-do of this turn.
          toolFilter = (_) => false;
          yield AgentNotice(
            'Model "${e.modelId}" does not support tool calling — '
            'continuing in chat-only mode for this session. '
            'Use /model to switch to a tool-capable model.',
            kind: 'warning',
          );
          continue;
        } on Object catch (e) {
          // Reactive one-shot overflow recovery: if the provider rejected the
          // prompt before any partial output was streamed, compact and retry.
          if (!overflowRetried &&
              !emittedOutput &&
              cm != null &&
              OverflowClassifier.classify(e) != null) {
            overflowRetried = true;
            yield AgentNotice(
              'Context window exceeded — compacting conversation and retrying…',
              kind: 'warning',
            );
            final result = await cm.compact(
              _conversation,
              activeClient: llm,
              tools: allowedTools,
              reason: 'overflow',
              force: true,
              transcriptPath: transcriptPathProvider?.call(),
            );
            if (result.usage != null) {
              stats.record(result.usage!);
              yield AgentUsage(result.usage!);
            }
            if (result.compacted) {
              lastTurnInputTokens = 0;
              yield AgentNotice(
                'Compacted context (~${result.tokensBefore} → '
                '~${result.tokensAfter} tokens); retrying turn.',
                kind: 'info',
              );
              retryAfterOverflow = true;
            } else {
              rethrow;
            }
          } else {
            rethrow;
          }
        } finally {
          // Billed input this turn = what the model saw. Gauge numerator.
          // On retry paths counters are 0, so the next real turn overwrites.
          if (inputTokens > 0 || cacheReadTokens > 0) {
            lastTurnInputTokens = inputTokens + cacheReadTokens;
          }
          if (_obs != null && llmSpan != null && _obs.activeSpan == llmSpan) {
            _obs.activeSpan = previousActive;
          }
          if (llmSpan != null) {
            // Cache savings: cached_read_tokens are billed at ~10× discount
            // on Anthropic and ~50% on OpenAI. The percentage we surface is
            // a coarse "fraction of effective input served from cache" —
            // useful for spotting drops in hit rate, not for billing math.
            final billableInput = inputTokens + cacheReadTokens;
            final cacheSavingsPct = (sawCacheStats && billableInput > 0)
                ? (cacheReadTokens * 100 / billableInput)
                : 0.0;
            _obs!.endSpan(
              llmSpan,
              extra: {
                'llm.token_count.prompt': inputTokens,
                'llm.token_count.completion': outputTokens,
                'llm.token_count.total': inputTokens + outputTokens,
                'llm.output_messages.count': 1,
                'llm.output_text.length': assistantText.length,
                'llm.tool_call_count': toolCalls.length,
                if (sawCacheStats) 'llm.cache_read_tokens': cacheReadTokens,
                if (sawCacheStats)
                  'llm.cache_creation_tokens': cacheCreationTokens,
                if (sawCacheStats)
                  'llm.cache_savings_pct': double.parse(
                    cacheSavingsPct.toStringAsFixed(1),
                  ),
                'output.value': redactBody(
                  assistantText.toString(),
                  maxBytes: 65536,
                ),
              },
            );
          }
        }

        if (retryAfterOverflow) {
          for (final completer in _pendingToolResults.values) {
            if (!completer.isCompleted) {
              completer.completeError(
                StateError('context overflow — retrying after compaction'),
              );
            }
          }
          _pendingToolResults.clear();
          continue;
        }
        overflowRetried = false;

        // Skip a turn that produced neither visible text nor tool calls —
        // e.g. a thinking-only turn (thinking is not appended to
        // assistantText). Appending it would send Anthropic a `content: []`
        // assistant message and 400 the next request (M8).
        final assistantMessageText = assistantText.toString();
        final appendedAssistant =
            assistantMessageText.isNotEmpty || toolCalls.isNotEmpty;
        if (appendedAssistant) {
          _conversation.add(
            Message.assistant(
              text: assistantMessageText,
              toolCalls: toolCalls,
              reasoningArtifacts: reasoningArtifacts,
            ),
          );
        }

        // Anchor hybrid token estimation on authoritative provider usage.
        if (cm != null && lastUsageThisIteration != null) {
          cm.estimator.recordProviderUsage(
            lastUsageThisIteration,
            sentMessageCount: prepared.length,
            assistantMessageAppended: appendedAssistant,
          );
        }

        // No tool calls → turn is complete.
        if (toolCalls.isEmpty) {
          if (iterationSpan != null) {
            _obs!.endSpan(
              iterationSpan,
              extra: {
                'agent.iteration.tool_call_count': 0,
                'agent.iteration.output_text.length': assistantText.length,
              },
            );
          }
          break;
        }

        // Tools may have started executing as soon as they were yielded
        // above, so some futures could already be resolved by the time we
        // get here.
        final results = await Future.wait(toolFutures);

        // If the run was aborted (user cancelled) while tools were in flight,
        // do NOT append tool_result messages here. The caller repairs history
        // via ensureToolResultsComplete(); appending would duplicate the
        // synthetic [cancelled] results and 400 the next request.
        if (_aborted) break;

        // Add results to conversation (spilling oversized outputs at execution
        // time so the active prefix stays strictly append-only) and yield events.
        for (var i = 0; i < toolCalls.length; i++) {
          final rawResult = results[i];
          checkpointTracker?.recordToolResult(rawResult);
          final spilled = cm?.spillToolOutput(
            callId: toolCalls[i].id.value,
            toolName: toolCalls[i].name,
            content: rawResult.content,
          );
          final effectiveResult = (spilled != null && spilled.spilled)
              ? ToolResult(
                  callId: rawResult.callId,
                  content: spilled.content,
                  summary: rawResult.summary,
                  success: rawResult.success,
                  contentParts: rawResult.contentParts,
                  metadata: rawResult.metadata,
                )
              : rawResult;
          _conversation.add(
            Message.toolResult(
              callId: toolCalls[i].id,
              content: effectiveResult.content,
              toolName: toolCalls[i].name,
              contentParts: effectiveResult.contentParts,
            ),
          );
          yield AgentToolResult(effectiveResult);
        }
        if (iterationSpan != null) {
          _obs!.endSpan(
            iterationSpan,
            extra: {
              'agent.iteration.tool_call_count': toolCalls.length,
              'agent.iteration.output_text.length': assistantText.length,
              'agent.iteration.tool_success_count': results
                  .where((r) => r.success)
                  .length,
            },
          );
        }

        // Loop: send tool results back to the LLM.
      }

      checkpointTracker?.commitTurn();
      yield AgentDone();
    } on Object catch (e, st) {
      if (_obs != null) {
        final errorSpan = _obs.startSpan(
          'agent.error',
          kind: 'error',
          attributes: {
            'error': true,
            'error.type': e.runtimeType.toString(),
            'error.message': e.toString(),
            'error.stack': st.toString(),
          },
        );
        _obs.endSpan(errorSpan);
      }
      checkpointTracker?.commitTurn();
      yield AgentError(e);
    } finally {
      checkpointTracker?.commitTurn();
      for (final completer in _pendingToolResults.values) {
        if (!completer.isCompleted) {
          completer.completeError(
            StateError('Agent stream cancelled while awaiting tool result'),
          );
        }
      }
      _pendingToolResults.clear();
    }
  }

  /// Provides a [result] for a pending tool call.
  ///
  /// Called by the application after the user approves (or denies) a tool
  /// invocation.
  void completeToolCall(ToolResult result) {
    if (_aborted) return;
    final completer = _pendingToolResults.remove(result.callId);
    if (completer == null || completer.isCompleted) return;
    checkpointTracker?.recordToolResult(result);
    completer.complete(result);
  }

  /// Aborts the in-flight run so the caller can cancel cleanly.
  ///
  /// Sets the abort flag (checked before the post-`Future.wait` tool_result
  /// append loop in [run]) and error-completes any pending tool-result
  /// completers so a generator parked on `Future.wait` unwinds through its
  /// error path instead of appending results. The caller is responsible for
  /// repairing conversation history via [ensureToolResultsComplete] and for
  /// cancelling the stream subscription.
  void abort() {
    _aborted = true;
    for (final completer in _pendingToolResults.values) {
      if (!completer.isCompleted) {
        completer.completeError(
          StateError('Agent run aborted while awaiting tool result'),
        );
      }
    }
    _pendingToolResults.clear();
  }

  /// Ensures the conversation history is structurally valid for the next
  /// API call.
  ///
  /// When the user cancels (Escape) while a tool is executing, the agent's
  /// stream subscription is cancelled. This kills the generator before it
  /// reaches the code that adds tool_result messages to the conversation.
  /// The conversation is left with an assistant message containing tool_use
  /// blocks but no matching tool_result messages — which the Anthropic and
  /// OpenAI APIs reject as invalid.
  ///
  /// This method scans backwards from the end of the conversation, finds
  /// any unmatched tool_use blocks, and injects synthetic `[cancelled]`
  /// tool_result messages so the next API call succeeds.
  void ensureToolResultsComplete() {
    // Walk backwards to find the last assistant message with tool calls.
    // Skip over any tool_result messages that may already be present.
    for (var i = _conversation.length - 1; i >= 0; i--) {
      final msg = _conversation[i];

      if (msg.role == Role.toolResult) continue;

      if (msg.role == Role.assistant && msg.toolCalls.isNotEmpty) {
        final resultIdsAfter = <ToolCallId>{};
        for (var j = i + 1; j < _conversation.length; j++) {
          if (_conversation[j].role == Role.toolResult) {
            final id = _conversation[j].toolCallId;
            if (id != null) resultIdsAfter.add(ToolCallId(id));
          }
        }

        for (final tc in msg.toolCalls) {
          final alreadyHasResult = resultIdsAfter.contains(tc.id);
          if (!alreadyHasResult) {
            _conversation.add(
              Message.toolResult(
                callId: tc.id,
                content: '[cancelled by user]',
                toolName: tc.name,
              ),
            );
          }
        }
        break;
      }

      // Hit a user message or something else — no unmatched tool_use.
      break;
    }
  }

  /// Executes a [call] directly using the registered tool.
  Future<ToolResult> executeTool(ToolCall call) async {
    final tool = tools[call.name];
    if (tool == null) {
      return ToolResult(
        callId: call.id,
        content: 'Unknown tool: ${call.name}',
        success: false,
      );
    }

    final obs = _obs;
    if (obs == null) {
      try {
        final result = await tool.execute(call.arguments);
        return result.withCallId(call.id);
      } catch (e) {
        return ToolResult(
          callId: call.id,
          content: 'Tool error: $e',
          success: false,
        );
      }
    }

    final encodedArgs = jsonEncode(call.arguments);
    final stopwatch = Stopwatch()..start();
    // Span end-attributes computed inside `body` so the returned ToolResult
    // stays free of span-only metadata. `body` never throws (it converts a
    // tool failure into an error ToolResult) so the span always ends via the
    // success path; `onSuccess` reads the captured extras.
    var spanExtra = const <String, dynamic>{};
    return obs.withSpan(
      'tool.${call.name}',
      kind: 'tool',
      parent: _traceParent,
      attributes: {
        'openinference.span.kind': 'TOOL',
        'tool_call.id': call.id,
        'tool.name': call.name,
        'tool.input_size': encodedArgs.length,
        'tool.input': redactBody(encodedArgs, maxBytes: 65536),
        'input.value': redactBody(encodedArgs, maxBytes: 65536),
      },
      body: (_) async {
        try {
          final result = (await tool.execute(call.arguments))
              .withCallId(call.id);
          stopwatch.stop();
          spanExtra = {
            'tool.duration_ms': stopwatch.elapsedMilliseconds,
            'tool.success': true,
            'tool.output': redactBody(result.content, maxBytes: 65536),
            'output.value': redactBody(result.content, maxBytes: 65536),
            if (result.summary != null) 'tool.summary': result.summary,
            if (result.metadata.isNotEmpty)
              'tool.metadata': jsonEncode(result.metadata),
          };
          return result;
        } catch (e, st) {
          stopwatch.stop();
          spanExtra = {
            'tool.duration_ms': stopwatch.elapsedMilliseconds,
            'tool.success': false,
            'error': true,
            'error.type': e.runtimeType.toString(),
            'error.message': e.toString(),
            'error.stack': st.toString(),
          };
          return ToolResult(
            callId: call.id,
            content: 'Tool error: $e',
            success: false,
          );
        }
      },
      onSuccess: (_) => spanExtra,
    );
  }
}

String _conversationSummary(List<Message> messages) {
  final out = <Map<String, dynamic>>[];
  for (final message in messages) {
    out.add({
      'role': message.role.name,
      if (message.text != null) 'text': message.text,
      if (message.toolCalls.isNotEmpty)
        'tool_calls': [
          for (final call in message.toolCalls)
            {'id': call.id, 'name': call.name, 'arguments': call.arguments},
        ],
      if (message.toolCallId != null) 'tool_call_id': message.toolCallId,
      if (message.toolName != null) 'tool_name': message.toolName,
    });
  }
  return jsonEncode(out);
}
