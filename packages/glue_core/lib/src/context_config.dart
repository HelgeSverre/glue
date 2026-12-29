/// Pure-data context-window & compaction configuration and record types.
///
/// Lives in `glue_core` so `glue_strategies` (overflow classification),
/// `glue_harness` (context compaction engine & session replay), and surfaces
/// (CLI `/compact`, ACP) share one vocabulary without upward imports.
library;

import 'package:glue_core/src/message.dart';

/// Controls how optional/MCP tool schemas are exposed to the LLM.
///
/// - [auto] (default): MCP tools are always routed through the cache-safe
///   `tool_search` + `call_tool` catalog (so async MCP connections never mutate
///   `tools[]` or bloat context); heavy optional built-ins (`web_browser`,
///   `web_search`, `web_fetch`) are deferred automatically on models with
///   context windows ≤ 64K tokens (e.g. local Malm/Ollama models).
/// - [always]: defer both MCP tools and optional web built-ins on all models.
/// - [never]: register all built-in and MCP tool schemas eagerly (legacy mode).
enum LazyToolsMode { auto, always, never }

/// Controls how discovered Agent Skills are indexed into the system prompt.
///
/// - [auto] (default): inline full `<available_skills>` XML when there are
///   `<= compactSkillThreshold` visible skills (12 by default), and switch to
///   a compact tiered index (1-line project summaries + dense global name list
///   backed by `skill(query: ...)`) above that threshold.
/// - [compact]: always use the compact tiered index.
/// - [full]: always emit full `<available_skills>` XML for every skill.
enum SkillPromptMode { auto, compact, full }

/// User-facing configuration for Glue's context-window management and
/// compaction pipeline.
///
/// All fields default to production-safe values derived from the active
/// model's catalog `context_window` and `max_output_tokens`:
/// - [reserveTokens]: `null` auto-computes `max(floor(window * 0.15), 16_000)`
///   for windows ≥ 32K (smaller proportional reserve for smaller models).
/// - [keepRecentTokens]: `null` auto-computes `min(20_000, round(window * 0.25))`.
/// - [compactionModel]: `null` uses the **active model** with an in-place
///   cache-safe prefix request so cloud prompt caches and local KV prefix
///   caches stay warm.
/// - [toolOutputMaxChars] / [toolOutputMaxLines]: execution-time spill-to-disk
///   ceiling applied *before* tool results enter conversation history, keeping
///   the active prefix strictly append-only between compactions.
class ContextConfig {
  const ContextConfig({
    this.autoCompact = true,
    this.reserveTokens,
    this.keepRecentTokens,
    this.compactionModel,
    this.toolOutputMaxChars = defaultToolOutputMaxChars,
    this.toolOutputMaxLines = defaultToolOutputMaxLines,
    this.lazyTools = LazyToolsMode.auto,
    this.skillPromptMode = SkillPromptMode.auto,
    this.compactSkillThreshold = defaultCompactSkillThreshold,
  });

  /// Default character cap before spilling a single tool result to disk
  /// (~10K tokens, keeping large reads/logs from saturating 64K local windows).
  static const int defaultToolOutputMaxChars = 40000;

  /// Default line cap before spilling a single tool result to disk.
  static const int defaultToolOutputMaxLines = 1500;

  /// Skill count threshold above which [SkillPromptMode.auto] switches from
  /// full XML entries to the compact tiered index backed by `skill(query: ...)`.
  static const int defaultCompactSkillThreshold = 12;

  /// Context-window ceiling (in tokens) at or below which [LazyToolsMode.auto]
  /// also defers optional web built-ins (`web_browser`, `web_search`, `web_fetch`).
  static const int defaultSmallWindowLazyCeiling = 65536;

  /// Whether automatic compaction fires when context approaches the reserve
  /// threshold. Manual `/compact` always works even when `false`.
  final bool autoCompact;

  /// Optional explicit token reserve below `contextWindow` at which auto
  /// compaction triggers. When `null`, scales dynamically with model window.
  final int? reserveTokens;

  /// Optional explicit token budget of newest conversation messages to keep
  /// verbatim after compaction. When `null`, scales dynamically with window.
  final int? keepRecentTokens;

  /// Optional `<provider>/<model>` override used to run summarization.
  /// Leave `null` (recommended) to run cache-safe in-place compaction on the
  /// active model.
  final String? compactionModel;

  /// Maximum characters kept inline for a single tool result before spilling
  /// full output to `<sessionDir>/tool-outputs/`. Set `0` to disable spill.
  final int toolOutputMaxChars;

  /// Maximum lines kept inline for a single tool result before spilling full
  /// output to disk. Set `0` to disable line-based spill.
  final int toolOutputMaxLines;

  /// How optional/MCP tools are exposed (`auto` | `always` | `never`).
  final LazyToolsMode lazyTools;

  /// How discovered skills are indexed into the system prompt (`auto` | `compact` | `full`).
  final SkillPromptMode skillPromptMode;

  /// Maximum visible skills inlined in full XML under [SkillPromptMode.auto].
  final int compactSkillThreshold;

  ContextConfig copyWith({
    bool? autoCompact,
    int? reserveTokens,
    int? keepRecentTokens,
    String? compactionModel,
    int? toolOutputMaxChars,
    int? toolOutputMaxLines,
    LazyToolsMode? lazyTools,
    SkillPromptMode? skillPromptMode,
    int? compactSkillThreshold,
  }) => ContextConfig(
    autoCompact: autoCompact ?? this.autoCompact,
    reserveTokens: reserveTokens ?? this.reserveTokens,
    keepRecentTokens: keepRecentTokens ?? this.keepRecentTokens,
    compactionModel: compactionModel ?? this.compactionModel,
    toolOutputMaxChars: toolOutputMaxChars ?? this.toolOutputMaxChars,
    toolOutputMaxLines: toolOutputMaxLines ?? this.toolOutputMaxLines,
    lazyTools: lazyTools ?? this.lazyTools,
    skillPromptMode: skillPromptMode ?? this.skillPromptMode,
    compactSkillThreshold: compactSkillThreshold ?? this.compactSkillThreshold,
  );
}

/// A durable, append-only compaction checkpoint persisted in
/// `conversation.jsonl` under `type: "compaction"`.
///
/// The full raw conversation history is never deleted — [CompactionRecord]
/// records the checkpoint summary and [firstKeptMessageIndex] so the harness
/// projects `[checkpoint, ...conversation.sublist(firstKeptMessageIndex)]` to
/// the LLM while TUI scrollback, `/history`, `/share`, and `/usage` retain
/// complete fidelity.
class CompactionRecord {
  const CompactionRecord({
    required this.summary,
    required this.firstKeptMessageIndex,
    required this.tokensBefore,
    required this.tokensAfter,
    required this.reason,
    this.readFiles = const [],
    this.modifiedFiles = const [],
    this.activeSkills = const [],
    this.isSplitTurn = false,
    this.transcriptPath,
  });

  /// Structured checkpoint summary (including deterministic file/skill blocks).
  final String summary;

  /// 0-based index into the full `AgentCore.conversation` list where the
  /// verbatim kept tail begins. May equal `conversation.length` when the
  /// entire history up to this point was summarized.
  final int firstKeptMessageIndex;

  /// Estimated context tokens immediately prior to compaction.
  final int tokensBefore;

  /// Estimated context tokens of the projected view immediately after
  /// compaction.
  final int tokensAfter;

  /// Trigger source: `'auto'`, `'manual'`, or `'overflow'`.
  final String reason;

  /// Deterministic ledger of files read (excluding modified files) across all
  /// compacted history up to this checkpoint.
  final List<String> readFiles;

  /// Deterministic ledger of files written/edited/deleted across all compacted
  /// history up to this checkpoint.
  final List<String> modifiedFiles;

  /// Skills activated prior to or up to this checkpoint.
  final List<String> activeSkills;

  /// True when the cut point landed on an `assistant` message inside a single
  /// multi-tool user turn rather than a fresh `user` turn boundary.
  final bool isSplitTurn;

  /// Path to the session's `conversation.jsonl` on disk for recoverable
  /// inspection (`read_file`/`grep`) when the agent needs verbatim detail.
  final String? transcriptPath;

  int get removedTokens =>
      tokensBefore > tokensAfter ? tokensBefore - tokensAfter : 0;

  Map<String, dynamic> toJson() => {
    'summary': summary,
    'first_kept_message_index': firstKeptMessageIndex,
    'tokens_before': tokensBefore,
    'tokens_after': tokensAfter,
    'reason': reason,
    if (readFiles.isNotEmpty) 'read_files': readFiles,
    if (modifiedFiles.isNotEmpty) 'modified_files': modifiedFiles,
    if (activeSkills.isNotEmpty) 'active_skills': activeSkills,
    if (isSplitTurn) 'is_split_turn': true,
    if (transcriptPath != null && transcriptPath!.isNotEmpty)
      'transcript_path': transcriptPath,
  };

  static CompactionRecord? tryFromJson(Map<String, dynamic> json) {
    final summary = json['summary'];
    if (summary is! String || summary.trim().isEmpty) return null;
    final firstKept = (json['first_kept_message_index'] as num?)?.toInt() ?? 0;
    final tokensBefore = (json['tokens_before'] as num?)?.toInt() ?? 0;
    final tokensAfter = (json['tokens_after'] as num?)?.toInt() ?? 0;
    final reason = (json['reason'] as String?) ?? 'auto';
    return CompactionRecord(
      summary: summary,
      firstKeptMessageIndex: firstKept < 0 ? 0 : firstKept,
      tokensBefore: tokensBefore < 0 ? 0 : tokensBefore,
      tokensAfter: tokensAfter < 0 ? 0 : tokensAfter,
      reason: reason,
      readFiles: _stringList(json['read_files']),
      modifiedFiles: _stringList(json['modified_files']),
      activeSkills: _stringList(json['active_skills']),
      isSplitTurn: json['is_split_turn'] == true,
      transcriptPath: json['transcript_path'] as String?,
    );
  }

  static List<String> _stringList(Object? raw) {
    if (raw is! List) return const [];
    return [
      for (final item in raw)
        if (item is String && item.isNotEmpty) item,
    ];
  }
}

/// Outcome of a compaction attempt (`auto`, `manual`, or `overflow`).
class CompactionResult {
  const CompactionResult({
    this.record,
    required this.tokensBefore,
    required this.tokensAfter,
    this.skippedReason,
    this.usage,
  });

  final CompactionRecord? record;
  final int tokensBefore;
  final int tokensAfter;
  final String? skippedReason;
  final UsageInfo? usage;

  bool get compacted => record != null;

  int get removedTokens =>
      tokensBefore > tokensAfter ? tokensBefore - tokensAfter : 0;
}

/// Typed exception representing a provider context-window or payload-size
/// rejection.
class ContextOverflowException implements Exception {
  const ContextOverflowException({
    required this.provider,
    required this.rawMessage,
    this.isPayloadTooLarge = false,
  });

  final String provider;
  final String rawMessage;

  /// True when the error specifically reflects an HTTP payload / byte-size cap
  /// (e.g., `413 request_too_large` or `decoded body exceeds N bytes`).
  final bool isPayloadTooLarge;

  @override
  String toString() =>
      'ContextOverflowException($provider): '
      '${isPayloadTooLarge ? 'request payload too large' : 'context window exceeded'}. '
      '$rawMessage';
}
