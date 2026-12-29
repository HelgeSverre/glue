import 'dart:async';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;

import 'package:glue/src/commands/slash_command_context.dart';
import 'package:glue/src/commands/slash_commands.dart';
import 'package:glue/src/extensions/token_format.dart';

/// `/compact [focus]` — summarize older conversation turns into a durable
/// checkpoint while keeping recent messages verbatim.
///
/// Runs cache-safe in-place compaction on the active model by default (reusing
/// warm prompt / KV prefix caches) with progressive-shrink fallback. Optional
/// arguments are forwarded as additional focus instructions.
class CompactCommand extends SlashCommand {
  CompactCommand(this.ctx);

  final SlashCommandContext ctx;

  @override
  String get name => 'compact';

  @override
  String get description =>
      'Compact older conversation into a checkpoint (optional focus text)';

  @override
  String execute(List<String> args) {
    if (!ctx.isIdle) {
      return 'Cannot compact while a turn is running. Wait for it to finish or press Esc.';
    }

    final cm = ctx.agent.contextManager;
    if (cm == null) {
      return 'Context compaction is unavailable in this session.';
    }

    final conversation = ctx.agent.conversation;
    if (conversation.length < 2) {
      return 'Not enough conversation yet to compact.';
    }

    final focus = args.isEmpty ? null : args.join(' ').trim();
    unawaited(_run(cm, focus));
    return 'Compacting conversation…';
  }

  Future<void> _run(ContextManager cm, String? focus) async {
    try {
      ctx.ensureSession();
      final sessionDir = ctx.session.currentStore?.sessionDir;
      final transcriptPath = sessionDir != null
          ? p.join(sessionDir, 'conversation.jsonl')
          : null;

      final result = await cm.compact(
        ctx.agent.conversation.toList(),
        activeClient: ctx.agent.llm,
        tools: ctx.agent.allowedTools,
        reason: 'manual',
        customInstructions: focus,
        force: true,
        transcriptPath: transcriptPath,
      );

      if (result.usage != null) {
        ctx.agent.stats.record(result.usage!);
        ctx.session.recordUsage(
          UsageStats()..record(result.usage!),
          role: 'compaction',
        );
      }

      if (result.compacted) {
        ctx.agent.lastTurnInputTokens = 0;
        final before = formatCompactTokens(result.tokensBefore);
        final after = formatCompactTokens(result.tokensAfter);
        final freed = formatCompactTokens(result.removedTokens);
        final record = result.record!;
        final fileCount = record.readFiles.length + record.modifiedFiles.length;
        final filesNote = fileCount > 0
            ? ' · tracked $fileCount file${fileCount == 1 ? '' : 's'}'
            : '';
        ctx.conversation.notify(
          'Compacted context: ~$before → ~$after tokens '
          '(freed ~$freed$filesNote).',
        );
      } else {
        ctx.conversation.notify(
          result.skippedReason ?? 'Conversation already fits cleanly.',
        );
      }
    } on Object catch (e) {
      ctx.conversation.notify('Compaction failed: $e');
    }
  }
}
