import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/context/compaction_cut_point.dart';
import 'package:glue_harness/src/context/compaction_prompt.dart';
import 'package:glue_harness/src/context/context_budget.dart';
import 'package:glue_harness/src/context/context_compactor.dart';
import 'package:glue_harness/src/context/context_estimator.dart';
import 'package:glue_harness/src/context/tool_output_spiller.dart';
import 'package:glue_harness/src/observability/observability.dart';

/// Orchestrates durable context-window management for an [AgentCore] session.
///
/// Key properties:
/// - **Strictly append-only active prefix**: never mutates past tool results
///   between compactions; oversized tool outputs are bounded once at execution
///   time via [spillToolOutput].
/// - **Durable checkpoints**: holds the latest [CompactionRecord] so repeated
///   turns and tool iterations reuse the checkpoint instead of re-summarizing
///   every call; persists via [onCompacted] and restores via [restoreCompaction]
///   on `/resume` and `/fork`.
/// - **Safe guards**: verifies that compaction actually reduced context size,
///   resets the estimator anchor after compaction/model switch, and halts
///   auto-compaction via a thrashing circuit breaker if repeated compactions
///   immediately remain above 90% of `compactAt`.
class ContextManager {
  ContextManager({
    required this.budget,
    required this.estimator,
    required this.strategy,
    this.config = const ContextConfig(),
    ToolOutputSpiller? toolSpiller,
    this.observability,
    this.systemPrompt = '',
    this.onCompacted,
    this.sessionDirProvider,
  }) : toolSpiller =
           toolSpiller ??
           ToolOutputSpiller(
             maxChars: config.toolOutputMaxChars,
             maxLines: config.toolOutputMaxLines,
           );

  /// Convenience factory wiring [ContextEstimator] and
  /// [StructuredContextCompactor] with sensible defaults.
  factory ContextManager.standard({
    required ContextBudget budget,
    ContextConfig config = const ContextConfig(),
    LlmClient? Function()? overrideClientFactory,
    LlmClient? Function()? standaloneClientFactory,
    Observability? obs,
    String systemPrompt = '',
    void Function(CompactionRecord record)? onCompacted,
    String? Function()? sessionDirProvider,
  }) {
    final estimator = ContextEstimator();
    return ContextManager(
      budget: budget,
      estimator: estimator,
      strategy: StructuredContextCompactor(
        estimator: estimator,
        overrideClientFactory: overrideClientFactory,
        standaloneClientFactory: standaloneClientFactory,
      ),
      config: config,
      observability: obs,
      systemPrompt: systemPrompt,
      onCompacted: onCompacted,
      sessionDirProvider: sessionDirProvider,
    );
  }

  /// Active token budget (refreshed via [updateBudget] when switching models).
  ContextBudget budget;

  final ContextEstimator estimator;
  final CompactionStrategy strategy;
  final ContextConfig config;
  final ToolOutputSpiller toolSpiller;
  final Observability? observability;

  /// System prompt used in unanchored token estimates and in-place headroom
  /// calculations.
  String systemPrompt;

  /// Invoked after every committed compaction so the session store can append
  /// a durable `compaction` row to `conversation.jsonl`.
  void Function(CompactionRecord record)? onCompacted;

  /// Optional provider returning the active session directory for spilling
  /// oversized tool outputs to `<sessionDir>/tool-outputs/`.
  String? Function()? sessionDirProvider;

  CompactionRecord? _activeCompaction;

  /// The most recent committed compaction checkpoint, or `null` if none has
  /// occurred in this session.
  CompactionRecord? get activeCompaction => _activeCompaction;

  static const int _thrashingLimit = 2;
  int _consecutiveHighPostCompact = 0;
  bool _thrashingHalted = false;

  /// True when auto-compaction was halted by the thrashing circuit breaker
  /// (2 consecutive compactions left context above 90% of `compactAt`).
  bool get isThrashingHalted => _thrashingHalted;

  /// Projects [fullConversation] into the LLM-facing message list.
  ///
  /// When no compaction has occurred, returns [fullConversation] unmodified
  /// (preserving full prefix stability). When [_activeCompaction] is active,
  /// slices from `firstKeptMessageIndex` and prepends the framed checkpoint.
  List<Message> buildActiveView(List<Message> fullConversation) {
    final active = _activeCompaction;
    if (active == null) return fullConversation;

    final safeIndex = CompactionCutPoint.clampToValidBoundary(
      fullConversation,
      active.firstKeptMessageIndex,
    );
    final kept = safeIndex >= fullConversation.length
        ? const <Message>[]
        : fullConversation.sublist(safeIndex);

    return CompactionPrompt.buildCheckpointMessages(active, kept);
  }

  /// Estimates the current context occupancy of [fullConversation] after
  /// applying the active compaction projection.
  int estimateActiveTokens(
    List<Message> fullConversation, {
    List<Tool> tools = const [],
  }) {
    final activeView = buildActiveView(fullConversation);
    return estimator.estimateCurrentContext(
      activeView,
      systemPrompt: systemPrompt,
      tools: tools,
    );
  }

  /// Returns true when automatic pre-call compaction should run.
  bool shouldAutoCompact(
    List<Message> fullConversation, {
    List<Tool> tools = const [],
  }) {
    if (!config.autoCompact || _thrashingHalted) return false;
    if (fullConversation.isEmpty) return false;
    return estimateActiveTokens(fullConversation, tools: tools) >=
        budget.compactAt;
  }

  /// Runs compaction against [fullConversation], commits the resulting
  /// [CompactionRecord] if it genuinely frees context, invalidates the
  /// estimator anchor, and notifies [onCompacted].
  Future<CompactionResult> compact(
    List<Message> fullConversation, {
    required LlmClient activeClient,
    List<Tool> tools = const [],
    String reason = 'auto',
    String? customInstructions,
    bool force = false,
    String? transcriptPath,
  }) async {
    final activeViewBefore = buildActiveView(fullConversation);
    final tokensBefore = estimator.estimateCurrentContext(
      activeViewBefore,
      systemPrompt: systemPrompt,
      tools: tools,
    );
    final localBefore = estimator.estimateMessages(
      activeViewBefore,
      systemPrompt: systemPrompt,
      toolSchemaTokens: estimator.estimateToolSchemas(tools),
    );

    final baseIndex = _activeCompaction == null
        ? 0
        : CompactionCutPoint.clampToValidBoundary(
            fullConversation,
            _activeCompaction!.firstKeptMessageIndex,
          );
    final tailSlice = baseIndex >= fullConversation.length
        ? const <Message>[]
        : fullConversation.sublist(baseIndex);

    if (tailSlice.isEmpty) {
      return CompactionResult(
        tokensBefore: tokensBefore,
        tokensAfter: tokensBefore,
        skippedReason: 'Nothing new to compact since the last checkpoint.',
      );
    }

    // Choose cut point inside tailSlice. On reactive overflow, halve the kept
    // tail (or zero it if needed) so recovery always clears meaningful space.
    final effectiveKeep = reason == 'overflow'
        ? (budget.keepRecentTokens ~/ 2)
        : budget.keepRecentTokens;
    var cut = CompactionCutPoint.select(
      tailSlice,
      estimator: estimator,
      keepRecentTokens: effectiveKeep,
      allowCompactAll: force || reason == 'overflow',
    );
    if (cut.cutIndex == 0 && reason == 'overflow') {
      cut = CompactionCutPoint.select(
        tailSlice,
        estimator: estimator,
        keepRecentTokens: 0,
        allowCompactAll: true,
      );
    }

    if (cut.cutIndex == 0) {
      return CompactionResult(
        tokensBefore: tokensBefore,
        tokensAfter: tokensBefore,
        skippedReason:
            'Conversation tail already fits within the recent-context budget.',
      );
    }

    final toSummarize = tailSlice.sublist(0, cut.cutIndex);
    final keptTail = cut.cutIndex >= tailSlice.length
        ? const <Message>[]
        : tailSlice.sublist(cut.cutIndex);
    final newFirstKept = baseIndex + cut.cutIndex;

    final request = CompactionRequest(
      activeClient: activeClient,
      activeViewBeforeCut: activeViewBefore,
      messagesToSummarize: toSummarize,
      keptMessages: keptTail,
      budget: budget,
      reason: reason,
      isSplitTurn: cut.isSplitTurn,
      tools: tools,
      systemPrompt: systemPrompt,
      previousRecord: _activeCompaction,
      customInstructions: customInstructions,
      transcriptPath: transcriptPath,
    );

    try {
      final output = await strategy.summarize(request);

      final candidate = CompactionRecord(
        summary: output.summary,
        firstKeptMessageIndex: newFirstKept,
        tokensBefore: tokensBefore,
        tokensAfter: 0,
        reason: reason,
        readFiles: output.ledger.readFiles,
        modifiedFiles: output.ledger.modifiedFiles,
        activeSkills: output.ledger.activeSkills,
        isSplitTurn: cut.isSplitTurn,
        transcriptPath: transcriptPath,
      );

      final postView = CompactionPrompt.buildCheckpointMessages(
        candidate,
        keptTail,
      );
      final tokensAfter = estimator.estimateMessages(
        postView,
        systemPrompt: systemPrompt,
        toolSchemaTokens: estimator.estimateToolSchemas(tools),
      );

      // Token-reduction verification: avoid committing a summary that inflated
      // the prompt (unless explicitly forced with custom instructions or
      // recovering from an overflow).
      final baselineForShrink = tokensBefore > localBefore
          ? tokensBefore
          : localBefore;
      if (!force && reason != 'overflow' && tokensAfter >= baselineForShrink) {
        _emitSpan('context.compact_skipped', {
          'context.reason': reason,
          'context.tokens_before': tokensBefore,
          'context.tokens_after': tokensAfter,
          'context.skip_reason': 'inflated_token_count',
        });
        return CompactionResult(
          tokensBefore: tokensBefore,
          tokensAfter: tokensAfter,
          skippedReason:
              'Summary did not reduce context size (~$tokensBefore → ~$tokensAfter tokens).',
          usage: output.usage,
        );
      }

      final committed = CompactionRecord(
        summary: candidate.summary,
        firstKeptMessageIndex: candidate.firstKeptMessageIndex,
        tokensBefore: tokensBefore,
        tokensAfter: tokensAfter,
        reason: reason,
        readFiles: candidate.readFiles,
        modifiedFiles: candidate.modifiedFiles,
        activeSkills: candidate.activeSkills,
        isSplitTurn: candidate.isSplitTurn,
        transcriptPath: transcriptPath,
      );

      _activeCompaction = committed;
      estimator.invalidateAnchor();

      // Update thrashing circuit breaker on auto-compactions; manual /compact
      // resets it so the user can always take control.
      if (reason == 'manual') {
        _consecutiveHighPostCompact = 0;
        _thrashingHalted = false;
      } else {
        final highMark = (budget.compactAt * 0.90).round();
        if (tokensAfter >= highMark) {
          _consecutiveHighPostCompact++;
          if (_consecutiveHighPostCompact >= _thrashingLimit) {
            _thrashingHalted = true;
          }
        } else {
          _consecutiveHighPostCompact = 0;
        }
      }

      onCompacted?.call(committed);

      _emitSpan('context.compact', {
        'context.reason': reason,
        'context.tokens_before': tokensBefore,
        'context.tokens_after': tokensAfter,
        'context.removed_tokens': committed.removedTokens,
        'context.in_place_cache': output.usedInPlaceCache,
        'context.is_split_turn': committed.isSplitTurn,
        'context.first_kept_index': committed.firstKeptMessageIndex,
        'context.read_files_count': committed.readFiles.length,
        'context.modified_files_count': committed.modifiedFiles.length,
      });

      return CompactionResult(
        record: committed,
        tokensBefore: tokensBefore,
        tokensAfter: tokensAfter,
        usage: output.usage,
      );
    } on Object catch (e) {
      _emitSpan('context.compact_failed', {
        'context.reason': reason,
        'context.tokens_before': tokensBefore,
        'context.error': e.toString(),
      });
      rethrow;
    }
  }

  /// Bounds an oversized tool output at execution time (before entering
  /// conversation history) so active prefixes stay strictly append-only.
  ToolOutputSpillResult spillToolOutput({
    required String callId,
    required String content,
    String? toolName,
  }) => toolSpiller.spillIfNeeded(
    callId: callId,
    content: content,
    toolName: toolName,
    sessionDir: sessionDirProvider?.call(),
  );

  /// Restores a persisted compaction checkpoint during session `/resume` or
  /// `/fork` replay.
  void restoreCompaction(CompactionRecord record) {
    _activeCompaction = record;
    estimator.invalidateAnchor();
    _consecutiveHighPostCompact = 0;
    _thrashingHalted = false;
  }

  /// Updates the active budget (e.g., after `/model` switches to a model with
  /// a different context window or max output limit).
  void updateBudget(ContextBudget newBudget, {String? systemPrompt}) {
    budget = newBudget;
    if (systemPrompt != null) this.systemPrompt = systemPrompt;
    estimator.invalidateAnchor();
    _consecutiveHighPostCompact = 0;
    _thrashingHalted = false;
  }

  /// Clears all in-memory compaction state (called on `/clear` or new session).
  void reset() {
    _activeCompaction = null;
    estimator.invalidateAnchor();
    _consecutiveHighPostCompact = 0;
    _thrashingHalted = false;
  }

  void _emitSpan(String name, Map<String, dynamic> attributes) {
    final obs = observability;
    if (obs == null) return;
    final span = obs.startSpan(name, kind: 'internal', attributes: attributes);
    obs.endSpan(span);
  }
}
