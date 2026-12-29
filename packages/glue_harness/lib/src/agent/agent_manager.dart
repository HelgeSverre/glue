import 'dart:async';
import 'dart:math';

import 'package:glue_harness/src/agent/agent_core.dart';
import 'package:glue_harness/src/agent/agent_runner.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/config/glue_config.dart';
import 'package:glue_harness/src/agent/llm_factory.dart';
import 'package:glue_harness/src/observability/observability.dart';
import 'package:glue_harness/src/observability/semconv.dart';
import 'package:glue_harness/src/orchestrator/tool_permissions.dart';
import 'package:glue_harness/src/tools/deferred_tool_catalog.dart';
import 'package:glue_harness/src/tools/subagent_tools.dart';

/// Signature for persisting subagent activity onto the parent session log.
///
/// Wired by surfaces (CLI, ACP server) to `SessionManager.logEvent` so the
/// transcript can be replayed and shared. Three event types are emitted:
/// `subagent_spawned`, `subagent_event`, `subagent_completed`. The
/// `subagent_event` payload nests a serialised inner [AgentEvent] under
/// `inner`.
typedef SubagentEventSink = void Function(
  String type,
  Map<String, dynamic> data,
);

/// An update from a running subagent, forwarded to the UI.
class SubagentUpdate {
  /// Short description of the subagent's task.
  final String task;

  /// Index within a parallel batch (null for single subagent).
  final int? index;

  /// Total number of parallel subagents (null for single).
  final int? total;

  /// The underlying agent event.
  final AgentEvent event;

  SubagentUpdate({
    required this.task,
    this.index,
    this.total,
    required this.event,
  });
}

/// Orchestrates subagent spawning using the manager pattern.
///
/// {@category Agent}
///
/// Creates independent [AgentCore] instances with their own conversation
/// history but shared tool registry. Subagents run headlessly via
/// [AgentRunner] with an allowlist-based approval policy (read-only
/// tools by default).
class AgentManager {
  final Map<String, Tool> tools;
  GlueConfig Function() configProvider;
  final LlmClientFactory Function(GlueConfig)? llmFactoryProvider;
  final String systemPrompt;

  /// Optional slimmed system prompt for subagents (e.g. omitting the parent's
  /// `<available_skills>` index). Falls back to [systemPrompt] when null.
  final String? subagentSystemPrompt;

  /// Optional shared deferred tool catalog so subagents can still discover
  /// and invoke read-only allowlisted tools (like `web_search`/`web_fetch`)
  /// when those built-ins are deferred on smaller context windows.
  final DeferredToolCatalog? deferredTools;

  final Set<String> allowedSubagentTools;
  final Observability? obs;

  /// Optional sink for persisting subagent activity onto the parent session
  /// log. Surfaces wire this to `SessionManager.logEvent` so subagent
  /// transcripts survive resume and feed `/share`. When `null`, subagent
  /// activity remains live-only (the legacy behavior).
  SubagentEventSink? onPersistEvent;

  /// Cumulative usage across every subagent this manager has spawned.
  /// Surfaces (CLI status bar, ACP usage endpoint) read this to attribute
  /// subagent cost separately from the parent agent's own LLM calls.
  final UsageStats subagentStats = UsageStats();

  /// Optional callback invoked when a subagent finishes, with that
  /// subagent's [UsageStats]. Surfaces wire this to
  /// `SessionManager.recordUsage(stats, role: 'subagent')` so the rollup
  /// is also persisted.
  void Function(UsageStats)? onSubagentUsage;

  /// Rich usage callback retaining the model and subagent identity.
  void Function(UsageStats, String modelRef, String subagentId)?
  onSubagentUsageDetailed;

  final _updateController = StreamController<SubagentUpdate>.broadcast();
  final _idRandom = Random();

  /// Stream of updates from running subagents.
  Stream<SubagentUpdate> get updates => _updateController.stream;

  AgentManager({
    required this.tools,
    required this.configProvider,
    this.llmFactoryProvider,
    required this.systemPrompt,
    this.subagentSystemPrompt,
    this.deferredTools,
    Set<String>? allowedSubagentTools,
    this.obs,
    this.onPersistEvent,
  }) : allowedSubagentTools =
           allowedSubagentTools ?? ToolPermissions.subagentSafeTools;

  SubagentId _mintSubagentId() {
    final ts = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    final rand = _idRandom.nextInt(1 << 32).toRadixString(36).padLeft(7, '0');
    return SubagentId('sub-$ts-$rand');
  }

  /// Spawns a single subagent to complete a [task].
  ///
  /// Optionally override [modelOverride] to switch model for this subagent.
  /// [currentDepth] tracks recursion to prevent infinite nesting.
  /// [index] and [total] are set when spawned as part of a parallel batch.
  /// [parentSubagentId] is the id of the subagent that initiated this spawn
  /// (null when spawned by the top-level agent). Persisted on the
  /// `subagent_spawned` row so transcript reconstruction can attach the new
  /// group to the correct parent even when sibling subagents run in
  /// parallel and emit interleaved events.
  Future<String> spawnSubagent({
    required String task,
    ModelRef? modelOverride,
    int currentDepth = 0,
    int? index,
    int? total,
    String? parentSubagentId,
  }) async {
    final config = configProvider();
    if (currentDepth >= config.maxSubagentDepth) {
      throw Exception(
        'Maximum subagent depth (${config.maxSubagentDepth}) exceeded. '
        'Cannot spawn deeper subagents.',
      );
    }

    final ref = modelOverride ?? config.activeModel;
    final llmFactory =
        llmFactoryProvider?.call(config) ?? LlmClientFactory(config);
    final llm = llmFactory.createFor(
      ref,
      systemPrompt: subagentSystemPrompt ?? systemPrompt,
    );

    final subagentId = _mintSubagentId();

    // Only serialize tool schemas that this subagent is actually allowed to
    // call — prevents leaking mutating/MCP schemas into every subagent turn.
    final subagentTools = <String, Tool>{
      for (final entry in tools.entries)
        if (allowedSubagentTools.contains(entry.key) &&
            entry.key != 'tool_search' &&
            entry.key != 'call_tool')
          entry.key: entry.value,
    };

    bool isSafeDeferred(Tool tool) =>
        !tool.isMutating && allowedSubagentTools.contains(tool.name);

    final catalog = deferredTools;
    final hasSafeDeferred = catalog != null && catalog.all.any(isSafeDeferred);
    if (hasSafeDeferred) {
      subagentTools['tool_search'] = ToolSearchTool(
        catalog,
        visibilityFilter: isSafeDeferred,
      );
      subagentTools['call_tool'] = CallTool(
        catalog,
        allowFilter: isSafeDeferred,
      );
    }

    // Give subagents depth-incremented spawning tools if they haven't
    // reached the maximum depth yet. The spawn tools carry this subagent's
    // id forward as the parent id for any further spawns it makes.
    final nextDepth = currentDepth + 1;
    if (nextDepth < config.maxSubagentDepth) {
      subagentTools['spawn_subagent'] = SpawnSubagentTool(
        this,
        depth: nextDepth,
        parentSubagentId: subagentId.value,
      );
      subagentTools['spawn_parallel_subagents'] = SpawnParallelSubagentsTool(
        this,
        depth: nextDepth,
        parentSubagentId: subagentId.value,
      );
    } else {
      subagentTools.removeWhere(
        (name, _) =>
            name == 'spawn_subagent' || name == 'spawn_parallel_subagents',
      );
    }

    // Create a span for the subagent execution.
    final resolvedSubModel = resolveGenAiModel(
      ref.modelId,
      providerId: ref.providerId,
    );
    final span = obs?.startSpan(
      'subagent',
      kind: 'subagent',
      attributes: {
        'openinference.span.kind': 'AGENT',
        'gen_ai.operation.name': 'invoke_agent',
        'gen_ai.agent.name': 'subagent',
        if (resolvedSubModel.provider != null)
          'gen_ai.provider.name': resolvedSubModel.provider,
        'gen_ai.request.model': resolvedSubModel.model,
        'subagent.task': task,
        'subagent.depth': currentDepth,
        'subagent.model': ref.toString(),
        'subagent.index': ?index,
        'subagent.total': ?total,
      },
    );

    onPersistEvent?.call('subagent_spawned', {
      'subagent_id': subagentId.value,
      'parent_subagent_id': ?parentSubagentId,
      'task': task,
      'depth': currentDepth,
      'index': ?index,
      'total': ?total,
      'model_ref': ref.toString(),
    });

    final core = AgentCore(
      llm: llm,
      tools: subagentTools,
      modelId: ref.modelId,
      providerId: ref.providerId,
      agentName: 'subagent',
      obs: obs,
      traceParent: span,
    );

    // Boot-time tool-capability preflight (subagent variant). Same
    // contract as ServiceLocator: catalog says no `tools` → start in
    // chat-only mode, emit a one-shot notice. Subagents with overridden
    // tool-less models won't kill the parent session — they degrade.
    final subagentModelDef =
        config.catalogData.providers[ref.providerId]?.models[ref.modelId];
    if (subagentModelDef != null &&
        subagentModelDef.capabilities.isNotEmpty &&
        !subagentModelDef.capabilities.contains('tools')) {
      core.toolFilter = (_) => false;
      core.setStartupNotice(
        'Subagent model "$ref" does not support tool calling — '
        'running in chat-only mode.',
        kind: 'warning',
      );
    }

    // Streaming text/thinking deltas are coalesced into one persisted row
    // per logical message instead of one row per token. Without this, a
    // subagent that streams thousands of token chunks would produce
    // thousands of `subagent_event` JSONL rows, bloating the session log
    // and the rendered share transcript. The live UI feed below still
    // receives every event unchanged.
    final textBuf = StringBuffer();
    final thinkingBuf = StringBuffer();

    void flushPendingMessages() {
      if (textBuf.isNotEmpty) {
        onPersistEvent?.call('subagent_event', {
          'subagent_id': subagentId.value,
          'inner': {'type': 'assistant_message', 'text': textBuf.toString()},
        });
        textBuf.clear();
      }
      if (thinkingBuf.isNotEmpty) {
        onPersistEvent?.call('subagent_event', {
          'subagent_id': subagentId.value,
          'inner': {
            'type': 'assistant_thinking',
            'text': thinkingBuf.toString(),
          },
        });
        thinkingBuf.clear();
      }
    }

    final effectiveAllowlist = <String>{
      ...allowedSubagentTools,
      if (hasSafeDeferred) 'tool_search',
      if (hasSafeDeferred) 'call_tool',
    };

    final runner = AgentRunner(
      core: core,
      policy: ToolApprovalPolicy.allowlist,
      allowedTools: effectiveAllowlist,
      onEvent: (event) {
        _updateController.add(
          SubagentUpdate(task: task, index: index, total: total, event: event),
        );
        switch (event) {
          case AgentTextDelta(:final delta):
            textBuf.write(delta);
          case AgentThinkingDelta(:final delta):
            thinkingBuf.write(delta);
          default:
            flushPendingMessages();
            onPersistEvent?.call('subagent_event', {
              'subagent_id': subagentId.value,
              'inner': serializeAgentEvent(event),
            });
        }
      },
    );

    final stopwatch = Stopwatch()..start();
    try {
      final result = await (obs != null && span != null
          ? obs!.runWithSpan(span, () => runner.runToCompletion(task))
          : runner.runToCompletion(task));
      flushPendingMessages();
      _finaliseSubagentUsage(subagentId, runner.stats, ref);
      onPersistEvent?.call('subagent_completed', {
        'subagent_id': subagentId.value,
        'status': 'completed',
        'duration_ms': stopwatch.elapsedMilliseconds,
      });
      if (span != null) obs!.endSpan(span);
      return result;
    } catch (e) {
      flushPendingMessages();
      _finaliseSubagentUsage(subagentId, runner.stats, ref);
      onPersistEvent?.call('subagent_completed', {
        'subagent_id': subagentId.value,
        'status': 'failed',
        'duration_ms': stopwatch.elapsedMilliseconds,
        'error': e.toString(),
      });
      if (span != null) obs!.endSpan(span, extra: {'error': e.toString()});
      rethrow;
    }
  }

  void _finaliseSubagentUsage(
    SubagentId subagentId,
    UsageStats subagent,
    ModelRef modelRef,
  ) {
    if (subagent.turnCount == 0) return;
    subagentStats.merge(subagent);
    onPersistEvent?.call('subagent_usage', {
      'subagent_id': subagentId.value,
      'model_ref': modelRef.toString(),
      ...subagent.toJson(),
    });
    final snapshot = subagent.snapshot();
    onSubagentUsage?.call(snapshot);
    onSubagentUsageDetailed?.call(
      snapshot,
      modelRef.toString(),
      subagentId.value,
    );
  }

  /// Spawns [tasks] in parallel, each as independent subagents.
  ///
  /// All subagents run concurrently and results are returned in order.
  ///
  /// **Note:** Parallel subagents share the same file system. Avoid
  /// tasks that write to the same files concurrently, as this can
  /// cause race conditions.
  Future<List<String>> spawnParallel({
    required List<String> tasks,
    ModelRef? modelOverride,
    int currentDepth = 0,
    String? parentSubagentId,
  }) async {
    return Future.wait([
      for (var i = 0; i < tasks.length; i++)
        spawnSubagent(
          task: tasks[i],
          modelOverride: modelOverride,
          currentDepth: currentDepth,
          index: i,
          total: tasks.length,
          parentSubagentId: parentSubagentId,
        ),
    ]);
  }
}

/// Serialises an [AgentEvent] into a JSON-compatible map for persistence
/// in the parent session log under `subagent_event.inner`. The shape mirrors
/// the top-level conversation event types where they overlap (`tool_call`,
/// `tool_result`, `assistant_message`) so the same normaliser can recurse
/// into either.
Map<String, dynamic> serializeAgentEvent(AgentEvent event) {
  return switch (event) {
    AgentTextDelta(:final delta) => {
      'type': 'assistant_message',
      'text': delta,
    },
    AgentThinkingDelta(:final delta) => {
      'type': 'assistant_thinking',
      'text': delta,
    },
    AgentToolCallPending(:final id, :final name) => {
      'type': 'tool_call_pending',
      'id': id.value,
      'name': name,
    },
    AgentToolCall(:final call) => {
      'type': 'tool_call',
      'id': call.id.value,
      'name': call.name,
      'arguments': call.arguments,
    },
    AgentToolResult(:final result) => {
      'type': 'tool_result',
      'call_id': result.callId.value,
      'success': result.success,
      'content': result.content,
      if (result.summary != null) 'summary': result.summary,
    },
    AgentDone() => {'type': 'agent_done'},
    AgentError(:final error) => {
      'type': 'agent_error',
      'error': error.toString(),
    },
    AgentUsage(:final usage) => {
      'type': 'usage',
      'input_tokens': usage.inputTokens,
      'output_tokens': usage.outputTokens,
      if (usage.cacheReadTokens != null)
        'cache_read_tokens': usage.cacheReadTokens,
      if (usage.cacheCreationTokens != null)
        'cache_creation_tokens': usage.cacheCreationTokens,
    },
    AgentNotice(:final message, :final kind) => {
      'type': 'agent_notice',
      'kind': kind,
      'message': message,
    },
  };
}
