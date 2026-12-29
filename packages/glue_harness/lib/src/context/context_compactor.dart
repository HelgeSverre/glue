import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/context/artifact_ledger.dart';
import 'package:glue_harness/src/context/compaction_prompt.dart';
import 'package:glue_harness/src/context/context_budget.dart';
import 'package:glue_harness/src/context/context_estimator.dart';
import 'package:glue_strategies/glue_strategies.dart';

/// Input bundle passed to a [CompactionStrategy].
class CompactionRequest {
  const CompactionRequest({
    required this.activeClient,
    required this.activeViewBeforeCut,
    required this.messagesToSummarize,
    required this.keptMessages,
    required this.budget,
    required this.reason,
    required this.isSplitTurn,
    required this.tools,
    required this.systemPrompt,
    this.previousRecord,
    this.customInstructions,
    this.transcriptPath,
  });

  /// Active session LLM client (used for cache-safe in-place compaction by
  /// default).
  final LlmClient activeClient;

  /// Full current active view sent to the LLM before compaction (used as the
  /// warm cache prefix on Attempt 1).
  final List<Message> activeViewBeforeCut;

  /// Newly compacted messages (`fullConversation[prevFirstKept .. newFirstKept)`).
  final List<Message> messagesToSummarize;

  /// Messages retained verbatim after the new checkpoint.
  final List<Message> keptMessages;

  final ContextBudget budget;

  /// `'auto'`, `'manual'`, or `'overflow'`.
  final String reason;

  final bool isSplitTurn;
  final List<Tool> tools;
  final String systemPrompt;
  final CompactionRecord? previousRecord;
  final String? customInstructions;
  final String? transcriptPath;
}

/// Output produced by a [CompactionStrategy] before the manager wraps it into
/// a [CompactionRecord].
class CompactionSummaryOutput {
  const CompactionSummaryOutput({
    required this.summary,
    required this.ledger,
    required this.usedInPlaceCache,
    this.usage,
  });

  final String summary;
  final ArtifactLedger ledger;
  final bool usedInPlaceCache;
  final UsageInfo? usage;
}

/// Pluggable compaction strategy seam.
///
/// [StructuredContextCompactor] is the universal implementation (cache-safe
/// in-place summarization + progressive-shrink flattened fallback). Provider-
/// native strategies (e.g. Anthropic `compact-2026-09-04`, OpenAI Responses
/// `compaction_trigger`) can implement this same interface without modifying
/// `ContextManager` or `AgentCore`.
abstract interface class CompactionStrategy {
  Future<CompactionSummaryOutput> summarize(CompactionRequest request);
}

/// Universal 2026 SOTA structured compactor.
///
/// Execution order:
/// 1. **Cache-safe in-place prefix compaction** (when no explicit override
///    client is set, `reason != 'overflow'`, and the warm prefix fits inside
///    [ContextBudget.summarizerInputCeiling]): appends the structured
///    compaction prompt onto the exact warm conversation prefix (reusing
///    Anthropic/OpenAI prompt caches and `malm`'s KV prefix cache).
/// 2. **Flattened progressive-shrink fallback** (when over budget, reactive
///    `overflow`, an override client is configured, or Attempt 1 emitted tool
///    calls / overflowed): renders a standalone `<conversation>` prompt across
///    4 degradation levels and up to 4 reactive shrink factors
///    (`[1.0, 0.85, 0.65, 0.45]`).
/// 3. **Deterministic artifact ledger**: appends `<read-files>`,
///    `<modified-files>`, `<active-skills>`, and `<transcript-path>` blocks
///    extracted programmatically from tool calls and merged with prior records.
class StructuredContextCompactor implements CompactionStrategy {
  StructuredContextCompactor({
    required this.estimator,
    this.overrideClientFactory,
    this.standaloneClientFactory,
  });

  final ContextEstimator estimator;

  /// Optional override model client (from `context.compaction_model`). When
  /// provided, bypasses in-place active-model compaction and uses this client
  /// with [CompactionPrompt.standaloneSystemPrompt].
  final LlmClient? Function()? overrideClientFactory;

  /// Optional standalone client on the active model (same model, standalone
  /// summarization system prompt) used for Attempt 2 fallback when available.
  final LlmClient? Function()? standaloneClientFactory;

  static const List<double> _shrinkFactors = [1.0, 0.85, 0.65, 0.45];

  @override
  Future<CompactionSummaryOutput> summarize(CompactionRequest request) async {
    final usageTotals = _UsageAccumulator();
    final overrideClient = overrideClientFactory?.call();

    String? rawSummary;
    var usedInPlace = false;

    if (overrideClient == null && request.reason != 'overflow') {
      final inPlace = await _tryInPlace(request, usageTotals);
      if (inPlace != null) {
        rawSummary = inPlace;
        usedInPlace = true;
      }
    }

    if (rawSummary == null) {
      final fallbackClient =
          overrideClient ??
          standaloneClientFactory?.call() ??
          request.activeClient;
      rawSummary = await _runFlattened(request, fallbackClient, usageTotals);
    }

    final ledger = ArtifactLedger.extract(
      request.messagesToSummarize,
      previous: request.previousRecord,
    );
    final finalSummary = ledger.appendToSummary(
      rawSummary,
      transcriptPath: request.transcriptPath,
    );

    return CompactionSummaryOutput(
      summary: finalSummary,
      ledger: ledger,
      usedInPlaceCache: usedInPlace,
      usage: usageTotals.build(),
    );
  }

  /// Attempt 1: cache-safe in-place prefix compaction on the active model.
  ///
  /// Drops an unanswered trailing `Role.user` message (which was not yet in
  /// the warm prefix cache anyway) so the appended compaction prompt never
  /// creates consecutive `user` messages and preserves 100% cache alignment
  /// with the previous completed turn.
  Future<String?> _tryInPlace(
    CompactionRequest request,
    _UsageAccumulator usageTotals,
  ) async {
    var prefix = request.activeViewBeforeCut;
    if (prefix.isNotEmpty && prefix.last.role == Role.user) {
      prefix = prefix.sublist(0, prefix.length - 1);
    }
    if (prefix.isEmpty) return null;

    final prompt = CompactionPrompt.buildInPlacePrompt(
      isUpdate: request.previousRecord != null,
      isSplitTurn: request.isSplitTurn,
      hasKeptTail: request.keptMessages.isNotEmpty,
      customInstructions: request.customInstructions,
    );
    final promptTokens = ContextEstimator.estimateText(prompt);
    final estimatedPrefix = estimator.estimateMessages(
      prefix,
      systemPrompt: request.systemPrompt,
      toolSchemaTokens: estimator.estimateToolSchemas(request.tools),
    );
    if (estimatedPrefix + promptTokens >
        request.budget.summarizerInputCeiling) {
      return null;
    }

    final messages = <Message>[...prefix, Message.user(prompt)];
    try {
      final first = await _collectResponse(
        request.activeClient,
        messages,
        tools: request.tools,
        usageTotals: usageTotals,
      );
      // If the model mistakenly tried to call a tool, fall through cleanly to
      // the tool-less flattened fallback.
      if (first.sawToolCall) return null;
      if (!first.truncated &&
          CompactionPrompt.hasExpectedStructure(first.text)) {
        return first.text.trim();
      }

      // One lightweight nudge retry if the reply missed the markdown template.
      if (first.text.trim().isNotEmpty && !first.truncated) {
        final nudge = await _collectResponse(
          request.activeClient,
          <Message>[
            ...messages,
            Message.assistant(text: first.text),
            Message.user(CompactionPrompt.structureNudgePrompt),
          ],
          tools: request.tools,
          usageTotals: usageTotals,
        );
        if (!nudge.sawToolCall &&
            !nudge.truncated &&
            CompactionPrompt.hasExpectedStructure(nudge.text)) {
          return nudge.text.trim();
        }
        // Accept non-empty prose if nudge returned clean text.
        if (!nudge.sawToolCall &&
            !nudge.truncated &&
            nudge.text.trim().isNotEmpty) {
          return nudge.text.trim();
        }
      }
      return null;
    } on Object catch (e) {
      // Overflow or transient failure on the full-prefix attempt falls back to
      // the progressive-shrink flattened path; non-overflow fatal auth/network
      // errors also propagate if fallback fails.
      if (OverflowClassifier.classify(e) != null) return null;
      return null;
    }
  }

  /// Attempt 2: standalone flattened transcript with progressive degradation
  /// and reactive shrink factors (`[1.0, 0.85, 0.65, 0.45]`).
  Future<String> _runFlattened(
    CompactionRequest request,
    LlmClient client,
    _UsageAccumulator usageTotals,
  ) async {
    final previousSummary = request.previousRecord != null
        ? ArtifactLedger.stripLedgerBlocks(request.previousRecord!.summary)
        : null;
    final baseCeiling = request.budget.summarizerInputCeiling;
    final startLevel = request.reason == 'overflow'
        ? TranscriptDegradationLevel.outputsClipped
        : TranscriptDegradationLevel.full;

    Object? lastError;
    for (final factor in _shrinkFactors) {
      final targetTokens = (baseCeiling * factor).round().clamp(
        512,
        baseCeiling,
      );
      final prompt = CompactionPrompt.buildFlattenedPrompt(
        request.messagesToSummarize,
        targetTokens: targetTokens,
        previousSummary: previousSummary,
        isSplitTurn: request.isSplitTurn,
        customInstructions: request.customInstructions,
        minLevel: startLevel,
      );

      try {
        final res = await _collectResponse(
          client,
          [Message.user(prompt)],
          tools: const [],
          usageTotals: usageTotals,
        );
        if (res.text.trim().isEmpty) {
          lastError = StateError('Compaction model returned an empty summary.');
          continue;
        }
        if (CompactionPrompt.hasExpectedStructure(res.text)) {
          return res.text.trim();
        }

        // One structure nudge retry on flattened path.
        final nudge = await _collectResponse(
          client,
          [
            Message.user(prompt),
            Message.assistant(text: res.text),
            Message.user(CompactionPrompt.structureNudgePrompt),
          ],
          tools: const [],
          usageTotals: usageTotals,
        );
        if (nudge.text.trim().isNotEmpty) {
          return nudge.text.trim();
        }
        return res.text.trim();
      } on Object catch (e) {
        lastError = e;
        if (OverflowClassifier.classify(e) != null) {
          // Shrink target and retry at next factor.
          continue;
        }
        rethrow;
      }
    }

    throw lastError ??
        StateError('Compaction failed after progressive shrink retries.');
  }

  Future<_CollectedReply> _collectResponse(
    LlmClient client,
    List<Message> messages, {
    required List<Tool> tools,
    required _UsageAccumulator usageTotals,
  }) async {
    final buffer = StringBuffer();
    var sawToolCall = false;
    var truncated = false;

    await for (final chunk in client.stream(messages, tools: tools)) {
      switch (chunk) {
        case TextDelta(:final text):
          buffer.write(text);
        case ToolCallStart():
        case ToolCallComplete():
          sawToolCall = true;
        case LlmNoticeChunk(:final message):
          if (message.toLowerCase().contains('finish_reason=length') ||
              message.toLowerCase().contains('truncated at max output')) {
            truncated = true;
          }
        case final UsageInfo usage:
          usageTotals.add(usage);
        case ThinkingDelta():
        case ReasoningArtifactChunk():
          break;
      }
    }
    return _CollectedReply(
      text: buffer.toString(),
      sawToolCall: sawToolCall,
      truncated: truncated,
    );
  }
}

class _CollectedReply {
  const _CollectedReply({
    required this.text,
    required this.sawToolCall,
    required this.truncated,
  });

  final String text;
  final bool sawToolCall;
  final bool truncated;
}

class _UsageAccumulator {
  int _input = 0;
  int _output = 0;
  int _cacheRead = 0;
  int _cacheCreation = 0;
  int _reasoning = 0;
  bool _sawAny = false;
  bool _sawCacheRead = false;
  bool _sawCacheCreation = false;
  bool _sawReasoning = false;

  void add(UsageInfo u) {
    _sawAny = true;
    _input += u.inputTokens;
    _output += u.outputTokens;
    if (u.cacheReadTokens != null) {
      _cacheRead += u.cacheReadTokens!;
      _sawCacheRead = true;
    }
    if (u.cacheCreationTokens != null) {
      _cacheCreation += u.cacheCreationTokens!;
      _sawCacheCreation = true;
    }
    if (u.reasoningTokens != null) {
      _reasoning += u.reasoningTokens!;
      _sawReasoning = true;
    }
  }

  UsageInfo? build() {
    if (!_sawAny) return null;
    return UsageInfo(
      inputTokens: _input,
      outputTokens: _output,
      cacheReadTokens: _sawCacheRead ? _cacheRead : null,
      cacheCreationTokens: _sawCacheCreation ? _cacheCreation : null,
      reasoningTokens: _sawReasoning ? _reasoning : null,
    );
  }
}
