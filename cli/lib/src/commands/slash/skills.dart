import 'package:glue_harness/glue_harness.dart';

import 'package:glue/src/commands/arg_completers.dart' as arg_completers;
import 'package:glue/src/commands/slash_command_context.dart';
import 'package:glue/src/commands/slash_commands.dart';
import 'package:glue/src/conversation/entry.dart';
import 'package:glue/src/ui/skills_docked_panel.dart';

/// `/skills` — open a bottom floating obsidian skills sheet, inspect grouped
/// diagnostics (`/skills diagnostics`), or activate a skill by name.
class SkillsCommand extends SlashCommand {
  SkillsCommand(this.ctx);

  final SlashCommandContext ctx;

  @override
  String get name => 'skills';

  @override
  String get description => 'Browse skills or activate one by name';

  @override
  SlashArgCompleter? get argCompleter => (prior, partial) {
    if (prior.isNotEmpty) return const [];
    final candidates = [
      ...arg_completers.skillCandidates(ctx.skills.list(), partial),
      if ('diagnostics'.startsWith(partial))
        const SlashArgCandidate(
          value: 'diagnostics',
          description: 'Show grouped skill discovery diagnostics',
        ),
    ];
    return candidates;
  };

  @override
  String execute(List<String> args) {
    if (args.isEmpty) {
      _openPicker();
      return '';
    }
    final name = args.join(' ').trim();
    if (name.isEmpty) return 'Usage: /skills [skill-name | diagnostics]';
    if (name == 'diagnostics' || name == 'diag') {
      final registry = ctx.skills.refresh();
      return formatGroupedSkillDiagnostics(
        registry.diagnostics(),
        homeDir: ctx.environment.home,
      );
    }
    _activate(name);
    return 'Activating skill "$name"...';
  }

  void _openPicker() {
    final registry = ctx.skills.refresh();
    if (registry.isEmpty) {
      if (registry.diagnostics().isNotEmpty) {
        ctx.conversation.notify(
          formatGroupedSkillDiagnostics(
            registry.diagnostics(),
            homeDir: ctx.environment.home,
          ),
        );
      }
      ctx.conversation.notify(
        'No skills found.\n\n${skillDiscoveryHelpText()}',
      );
      return;
    }
    final panel = _findOrCreatePanel();
    panel.updateSkills(registry.list(), diagnostics: registry.diagnostics());
    if (panel.visible) {
      panel.dismiss();
      return;
    }
    panel.show();
    panel.selection.then((skillName) async {
      if (skillName != null) await _activate(skillName);
    });
  }

  SkillsDockedPanel _findOrCreatePanel() {
    for (final p in ctx.dockManager.panels) {
      if (p is SkillsDockedPanel) return p;
    }
    final panel = SkillsDockedPanel(
      skills: ctx.skills.list(),
      diagnostics: ctx.skills.registry.diagnostics(),
      homeDir: ctx.environment.home,
    );
    ctx.dockManager.add(panel);
    return panel;
  }

  Future<void> _activate(String skillName) async {
    if (!ctx.isIdle) {
      return ctx.conversation.notify(
        'Wait for the current turn to finish before activating a skill.',
      );
    }
    try {
      final activation = await activateSkillIntoConversation(
        agent: ctx.agent,
        skillName: skillName,
      );
      ctx.ensureSession();
      ctx.session.logEvent('tool_call', {
        'name': 'skill',
        'arguments': {'name': skillName},
      });
      ctx.session.logEvent('tool_result', {
        'name': 'skill',
        'content': activation.content,
      });
      final meta = ctx.skills.findByName(skillName);
      final resCount = meta?.resources.length ?? 0;
      final resSuffix = resCount > 0
          ? ' · $resCount resource${resCount == 1 ? '' : 's'}'
          : '';
      ctx.conversation.addEntry(
        ConversationEntry.system('✓ skill  $skillName  (activated$resSuffix)'),
      );
    } on SkillActivationError catch (e) {
      ctx.conversation.notify('! ${e.message}');
    } catch (e) {
      ctx.conversation.notify('✗ Error activating skill "$skillName": $e');
    }
  }
}
