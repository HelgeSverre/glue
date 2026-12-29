import 'package:glue/src/commands/slash_command_context.dart';
import 'package:glue/src/commands/slash_commands.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';

/// `/context` — show token attribution across system prompt, guidance files,
/// skills index, eager vs deferred tool schemas, and conversation history.
class ContextCommand extends SlashCommand {
  ContextCommand(this.ctx);

  final SlashCommandContext ctx;

  @override
  String get name => 'context';

  @override
  String get description =>
      'Show token breakdown across system, guidance, skills, tools, and chat';

  @override
  String execute(List<String> args) {
    final config = ctx.config;
    final activeModel = config?.activeModel;
    final modelDef = activeModel == null
        ? null
        : config
              ?.catalogData
              .providers[activeModel.providerId]
              ?.models[activeModel.modelId];
    final fallbackBudget = ContextBudget.resolve(
      modelDef: modelDef,
      config: config?.contextConfig ?? const ContextConfig(),
    );
    final breakdown = buildContextBreakdown(
      conversation: ctx.agent.conversation,
      eagerTools: ctx.agent.allowedTools,
      promptBreakdown: ctx.promptBreakdown,
      fallbackSystemPrompt: ctx.agent.contextManager?.systemPrompt ?? '',
      deferredTools: ctx.deferredTools,
      contextManager: ctx.agent.contextManager,
      fallbackBudget: fallbackBudget,
    );
    final modelLabel = activeModel?.toString() ?? ctx.modelId;
    return formatContextBreakdown(breakdown, modelLabel: modelLabel);
  }
}
