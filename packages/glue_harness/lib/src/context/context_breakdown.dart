import 'dart:math' as math;

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/agent/prompts.dart';
import 'package:glue_harness/src/context/context_budget.dart';
import 'package:glue_harness/src/context/context_estimator.dart';
import 'package:glue_harness/src/context/context_manager.dart';
import 'package:glue_harness/src/tools/deferred_tool_catalog.dart';

/// Attribution snapshot of how the active model's context window is currently
/// spent across system prompt, project instructions, skills index, eager vs
/// deferred tool schemas, and conversation history.
class ContextBreakdown {
  const ContextBreakdown({
    required this.baseSystemTokens,
    required this.guidanceTokens,
    required this.guidanceFiles,
    required this.skillsTokens,
    required this.skillsSavedTokens,
    required this.skillsIndexMode,
    required this.visibleSkillCount,
    required this.deferredHintTokens,
    required this.toolSchemasTokens,
    required this.eagerToolCount,
    required this.deferredToolCount,
    required this.deferredToolsSavedTokens,
    required this.conversationTokens,
    required this.activeMessageCount,
    required this.totalMessageCount,
    required this.hasCompaction,
    required this.contextWindowTokens,
    required this.compactAtTokens,
    required this.reserveTokens,
    this.anchoredProviderTokens,
  });

  final int baseSystemTokens;
  final int guidanceTokens;
  final List<({String label, int tokens})> guidanceFiles;
  final int skillsTokens;
  final int skillsSavedTokens;

  /// `'none'`, `'full'`, or `'compact'`.
  final String skillsIndexMode;
  final int visibleSkillCount;
  final int deferredHintTokens;
  final int toolSchemasTokens;
  final int eagerToolCount;
  final int deferredToolCount;
  final int deferredToolsSavedTokens;
  final int conversationTokens;
  final int activeMessageCount;
  final int totalMessageCount;
  final bool hasCompaction;
  final int contextWindowTokens;
  final int compactAtTokens;
  final int reserveTokens;
  final int? anchoredProviderTokens;

  /// Sum of static prefix components (base system + guidance + skills +
  /// deferred hints + eager tool schemas).
  int get overheadTokens =>
      baseSystemTokens +
      guidanceTokens +
      skillsTokens +
      deferredHintTokens +
      toolSchemasTokens;

  /// Pure local estimate of total occupancy.
  int get localEstimatedTokens => overheadTokens + conversationTokens;

  /// Best current total occupancy (provider anchor when available, else local).
  int get effectiveUsedTokens => anchoredProviderTokens ?? localEstimatedTokens;

  /// Total tokens saved by compact skill indexing + deferred tool schemas.
  int get totalSavedTokens => skillsSavedTokens + deferredToolsSavedTokens;

  int get remainingBeforeCompact =>
      math.max(0, compactAtTokens - effectiveUsedTokens);

  double get usedPercent => contextWindowTokens > 0
      ? (effectiveUsedTokens * 100.0 / contextWindowTokens)
      : 0.0;

  Map<String, Object?> toJson() => {
    'baseSystem': baseSystemTokens,
    'guidance': guidanceTokens,
    'guidanceFiles': [
      for (final f in guidanceFiles) {'label': f.label, 'tokens': f.tokens},
    ],
    'skills': skillsTokens,
    'skillsSaved': skillsSavedTokens,
    'skillsMode': skillsIndexMode,
    'visibleSkillCount': visibleSkillCount,
    'deferredHint': deferredHintTokens,
    'tools': toolSchemasTokens,
    'eagerToolCount': eagerToolCount,
    'deferredToolCount': deferredToolCount,
    'deferredToolsSaved': deferredToolsSavedTokens,
    'conversation': conversationTokens,
    'activeMessages': activeMessageCount,
    'totalMessages': totalMessageCount,
    'hasCompaction': hasCompaction,
    'overhead': overheadTokens,
    'estimated': localEstimatedTokens,
    'effective': effectiveUsedTokens,
    if (anchoredProviderTokens != null) 'anchored': anchoredProviderTokens,
    'totalSaved': totalSavedTokens,
    'contextWindow': contextWindowTokens,
    'compactAt': compactAtTokens,
    'reserve': reserveTokens,
    'remainingBeforeCompact': remainingBeforeCompact,
  };
}

/// Computes a live [ContextBreakdown] from the active prompt metrics,
/// registered tools, deferred catalog, conversation, and context manager.
ContextBreakdown buildContextBreakdown({
  required List<Message> conversation,
  required List<Tool> eagerTools,
  PromptBuildResult? promptBreakdown,
  String fallbackSystemPrompt = '',
  DeferredToolCatalog? deferredTools,
  ContextManager? contextManager,
  ContextBudget? fallbackBudget,
}) {
  final estimator = contextManager?.estimator ?? ContextEstimator();
  final budget =
      contextManager?.budget ?? fallbackBudget ?? ContextBudget.resolve();

  final activeView = contextManager != null
      ? contextManager.buildActiveView(conversation)
      : conversation;
  var convTokens = 0;
  for (final msg in activeView) {
    convTokens += estimator.estimateMessage(msg);
  }

  final eagerToolTokens = estimator.estimateToolSchemas(eagerTools);
  final deferredCount = deferredTools?.length ?? 0;
  final deferredSaved = deferredTools?.estimatedSchemaTokens(estimator) ?? 0;

  final int baseSystemTokens;
  final int guidanceTokens;
  final List<({String label, int tokens})> guidanceFiles;
  final int skillsTokens;
  final int skillsSavedTokens;
  final String skillsIndexMode;
  final int visibleSkillCount;
  final int deferredHintTokens;

  if (promptBreakdown != null) {
    baseSystemTokens = _estChars(promptBreakdown.baseSystemChars);
    guidanceFiles = [
      for (final f in promptBreakdown.guidanceFiles)
        (label: f.label, tokens: _estChars(f.chars)),
    ];
    guidanceTokens = guidanceFiles.fold<int>(0, (sum, f) => sum + f.tokens);
    skillsTokens = _estChars(promptBreakdown.skillsChars);
    skillsSavedTokens = _estChars(promptBreakdown.skillsSavedChars);
    skillsIndexMode = promptBreakdown.skillsIndexMode;
    visibleSkillCount = promptBreakdown.visibleSkillCount;
    deferredHintTokens = _estChars(promptBreakdown.deferredHintChars);
  } else {
    baseSystemTokens = ContextEstimator.estimateText(fallbackSystemPrompt);
    guidanceFiles = const [];
    guidanceTokens = 0;
    skillsTokens = 0;
    skillsSavedTokens = 0;
    skillsIndexMode = 'none';
    visibleSkillCount = 0;
    deferredHintTokens = 0;
  }

  return ContextBreakdown(
    baseSystemTokens: baseSystemTokens,
    guidanceTokens: guidanceTokens,
    guidanceFiles: List.unmodifiable(guidanceFiles),
    skillsTokens: skillsTokens,
    skillsSavedTokens: skillsSavedTokens,
    skillsIndexMode: skillsIndexMode,
    visibleSkillCount: visibleSkillCount,
    deferredHintTokens: deferredHintTokens,
    toolSchemasTokens: eagerToolTokens,
    eagerToolCount: eagerTools.length,
    deferredToolCount: deferredCount,
    deferredToolsSavedTokens: deferredSaved,
    conversationTokens: convTokens,
    activeMessageCount: activeView.length,
    totalMessageCount: conversation.length,
    hasCompaction: contextManager?.activeCompaction != null,
    contextWindowTokens: budget.contextWindowTokens,
    compactAtTokens: budget.compactAt,
    reserveTokens: budget.reserveTokens,
    anchoredProviderTokens: estimator.anchorTokens,
  );
}

/// Formats [breakdown] as a compact structured meta report compatible with
/// Glue's `BlockRenderer.renderSystem` (`·` / `✓` / `!` semantic markers) and
/// Web UI meta rows.
String formatContextBreakdown(
  ContextBreakdown breakdown, {
  String? modelLabel,
}) {
  final pct = breakdown.usedPercent.clamp(0.0, 999.0);
  final headerTitle = modelLabel != null && modelLabel.isNotEmpty
      ? 'Context breakdown · $modelLabel'
      : 'Context breakdown';
  final statusGlyph = pct >= 85 ? '!' : '·';

  final headerLine =
      '$statusGlyph $headerTitle · ${_fmtTok(breakdown.effectiveUsedTokens)} / '
      '${_fmtTok(breakdown.contextWindowTokens)} (${pct.toStringAsFixed(1)}%)';
  final barLine =
      '  · ${_progressBar(pct)}  compact at ${_fmtTok(breakdown.compactAtTokens)} '
      '(${_fmtTok(breakdown.remainingBeforeCompact)} headroom)';
  final lines = <String>[headerLine, barLine];

  void addRow(String label, int tokens, [String note = '']) {
    final pctPart = breakdown.contextWindowTokens > 0
        ? '${(tokens * 100.0 / breakdown.contextWindowTokens).toStringAsFixed(1)}%'
        : '0.0%';
    final suffix = note.isEmpty ? '' : '  ($note)';
    lines.add(
      '  · ${label.padRight(14)} ${_fmtTok(tokens).padLeft(7)}  '
      '${pctPart.padLeft(5)}$suffix',
    );
  }

  addRow('System', breakdown.baseSystemTokens);
  if (breakdown.guidanceTokens > 0 || breakdown.guidanceFiles.isNotEmpty) {
    final fileSummary = breakdown.guidanceFiles.map((f) => f.label).join(', ');
    addRow('Guidance', breakdown.guidanceTokens, fileSummary);
  } else {
    addRow('Guidance', 0, 'none');
  }

  final skillNote = switch (breakdown.skillsIndexMode) {
    'compact' =>
      '${breakdown.visibleSkillCount} skills · compact index'
          '${breakdown.skillsSavedTokens > 0 ? ', saved ~${_fmtTok(breakdown.skillsSavedTokens)}' : ''}',
    'full' => '${breakdown.visibleSkillCount} skills · full XML',
    _ => 'none',
  };
  addRow('Skills', breakdown.skillsTokens, skillNote);

  final toolNote = breakdown.deferredToolCount > 0
      ? '${breakdown.eagerToolCount} eager · ${breakdown.deferredToolCount} deferred'
            '${breakdown.deferredToolsSavedTokens > 0 ? ', saved ~${_fmtTok(breakdown.deferredToolsSavedTokens)}' : ''}'
      : '${breakdown.eagerToolCount} eager';
  addRow(
    'Tools',
    breakdown.toolSchemasTokens + breakdown.deferredHintTokens,
    toolNote,
  );

  final convNote = breakdown.hasCompaction
      ? '${breakdown.activeMessageCount} active of ${breakdown.totalMessageCount} msgs · compacted'
      : '${breakdown.totalMessageCount} msg${breakdown.totalMessageCount == 1 ? '' : 's'}';
  addRow('Conversation', breakdown.conversationTokens, convNote);

  if (breakdown.totalSavedTokens > 0) {
    lines.add(
      '  ✓ Lazy context saved ~${_fmtTok(breakdown.totalSavedTokens)} tokens '
      'on Turn 1 (prefix cache preserved)',
    );
  }

  return lines.join('\n');
}

int _estChars(int chars) => chars <= 0 ? 0 : (chars + 3) ~/ 4;

String _fmtTok(int tokens) {
  if (tokens >= 10000) return '${(tokens / 1000).toStringAsFixed(1)}k';
  if (tokens >= 1000) return '${(tokens / 1000).toStringAsFixed(2)}k';
  return '$tokens';
}

String _progressBar(double pct, {int width = 20}) {
  final filled = ((pct / 100.0) * width).round().clamp(0, width);
  return '${'█' * filled}${'░' * (width - filled)}';
}
