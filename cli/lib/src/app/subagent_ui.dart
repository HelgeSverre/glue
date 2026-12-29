import 'package:glue/src/conversation/entry.dart';
import 'package:glue_harness/glue_harness.dart';

/// Applies a live [SubagentUpdate] onto [subagentGroups] and [blocks], calling
/// [render] whenever visible state changes.
void applySubagentUpdate({
  required SubagentUpdate update,
  required Map<String, SubagentGroup> subagentGroups,
  required List<ConversationEntry> blocks,
  required void Function() render,
}) {
  final groupKey = '${update.task}:${update.index ?? 0}';
  final group = subagentGroups.putIfAbsent(groupKey, () {
    final g = SubagentGroup(
      task: update.task,
      index: update.index,
      total: update.total,
    );
    blocks.add(ConversationEntry.subagentGroup(g));
    return g;
  });

  final prefix = update.index != null
      ? '↳ [${update.index! + 1}/${update.total}]'
      : '↳';

  switch (update.event) {
    case AgentToolCall(:final call):
      group.currentTool = call.name;
      final argsPreview = call.arguments.entries
          .take(2)
          .map((e) => '${e.key}: ${e.value}')
          .join(', ');
      group.entries.add(SubagentEntry('$prefix ▶ ${call.name}  $argsPreview'));
      render();
    case AgentToolResult(:final result):
      final display =
          result.summary ??
          (result.content.length > 80
              ? '${result.content.substring(0, 80)}…'
              : result.content);
      group.entries.add(
        SubagentEntry(
          '$prefix ✓ ${display.replaceAll('\n', ' ')}',
          rawContent: result.summary != null || result.content.length > 80
              ? result.content
              : null,
        ),
      );
      render();
    case AgentError(:final error):
      group.entries.add(SubagentEntry('$prefix ✗ Error: $error'));
      render();
    case AgentToolCallPending():
      break;
    case AgentTextDelta():
      break;
    case AgentThinkingDelta():
      // Subagent reasoning isn't rendered in the parent's live UI;
      // matches the AgentRunner policy of dropping it for headless flows.
      break;
    case AgentUsage():
      // Subagent usage is rolled up by AgentManager and persisted via
      // onSubagentUsage. The transient render path doesn't display it.
      break;
    case AgentDone():
      group.done = true;
      group.currentTool = null;
      render();
    case AgentNotice(:final message, :final kind):
      // Subagent emitted a notice (e.g. its own model lacks tools and
      // it's running chat-only). Surface inside the subagent group
      // fold so the parent transcript shows the soft degradation.
      final glyph = kind == 'warning' ? '!' : '·';
      group.entries.add(SubagentEntry('$prefix $glyph $message'));
      render();
  }
}
