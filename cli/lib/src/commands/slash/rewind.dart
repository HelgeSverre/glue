import 'package:glue/src/commands/slash_command_context.dart';
import 'package:glue/src/commands/slash_commands.dart';
import 'package:glue/src/extensions/time_ago.dart';
import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/ui/panel_modal.dart';
import 'package:glue/src/ui/select_panel.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

/// `/rewind` — undo file edits from recent turns by restoring pre-turn
/// snapshots captured by [TurnCheckpointTracker].
class RewindCommand extends SlashCommand {
  RewindCommand(this.ctx);

  final SlashCommandContext ctx;

  @override
  String get name => 'rewind';

  @override
  String get description =>
      'Undo file edits from recent turns (restore pre-turn snapshots)';

  @override
  SlashArgCompleter get argCompleter => (priorArgs, partial) {
    if (priorArgs.isNotEmpty) return const [];
    final checkpoints = ctx.agent.checkpointTracker?.checkpoints ?? const [];
    final candidates = <SlashArgCandidate>[
      if ('last'.startsWith(partial))
        const SlashArgCandidate(
          value: 'last',
          description: 'Rewind the most recent file-edit turn',
        ),
      for (final cp in checkpoints.reversed)
        if (cp.id.toString().startsWith(partial))
          SlashArgCandidate(
            value: cp.id.toString(),
            description:
                '#${cp.id} · ${cp.fileCount} ${cp.fileCount == 1 ? 'file' : 'files'} · ${cp.label}',
          ),
    ];
    return candidates;
  };

  @override
  String execute(List<String> args) {
    if (!ctx.isIdle) {
      return 'Wait for the current turn to finish before rewinding.';
    }

    final tracker = ctx.agent.checkpointTracker;
    final checkpoints = tracker?.checkpoints ?? const <TurnCheckpoint>[];
    if (tracker == null || checkpoints.isEmpty) {
      return '· No file-edit checkpoints in this session yet.';
    }

    if (args.isEmpty) {
      _openPicker(tracker, checkpoints);
      return '';
    }

    if (args.length > 1) {
      return 'Usage: /rewind [last | <checkpoint-id>]';
    }

    final target = args.first.trim();
    if (target.toLowerCase() == 'last') {
      _performRewindLast(tracker);
      return '';
    }

    final normalized = target.startsWith('#') ? target.substring(1) : target;
    final id = int.tryParse(normalized);
    if (id == null) {
      return 'Usage: /rewind [last | <checkpoint-id>]';
    }

    if (tracker.findById(id) == null) {
      final available = checkpoints.map((c) => '#${c.id}').join(', ');
      return '! Checkpoint #$id not found. Available: $available';
    }

    _performRewind(tracker, id);
    return '';
  }

  Workspace _resolveWorkspace() =>
      ctx.workspace ?? LocalWorkspace(WorkspaceMapping.host(ctx.cwd));

  void _openPicker(
    TurnCheckpointTracker tracker,
    List<TurnCheckpoint> checkpoints,
  ) {
    final newestFirst = checkpoints.reversed.toList(growable: false);
    final options = <SelectOption<TurnCheckpoint>>[
      for (final cp in newestFirst)
        SelectOption.responsive(
          value: cp,
          build: (width) => _formatCheckpointRow(cp, width),
          searchText: '#${cp.id} ${cp.label} ${cp.files.keys.join(' ')}',
        ),
    ];

    final panel = SelectPanel<TurnCheckpoint>(
      title: 'Rewind Checkpoint',
      options: options,
      searchHint: 'filter checkpoints',
      emptyText: 'No matching checkpoints.',
      barrier: BarrierStyle.dim,
      width: PanelFluid(0.8, 44),
      height: PanelFluid(0.6, 10),
    );
    ctx.panels.push(panel);
    panel.selection.then((selected) {
      ctx.panels.dismiss(panel);
      if (selected == null) return;
      _performRewind(tracker, selected.id);
    });
  }

  String _formatCheckpointRow(TurnCheckpoint cp, int contentWidth) {
    final sep = ' · '.styled.fg256(240).toString();
    final idRaw = '#${cp.id}';
    final filesRaw = cp.fileCount == 1 ? '1 file' : '${cp.fileCount} files';
    final ageRaw = cp.timestamp.timeAgo;
    final labelRaw = cp.label.isEmpty ? '(untitled turn)' : cp.label;

    final fixedWidth = idRaw.length + filesRaw.length + ageRaw.length + 9;
    final labelMax = (contentWidth - fixedWidth).clamp(12, contentWidth);
    final truncatedLabel = ansiTruncate(labelRaw, labelMax);

    final idStyled = idRaw.styled.yellow.toString();
    final filesStyled = filesRaw.styled.fg256(245).toString();
    final labelStyled = truncatedLabel.styled.fg256(252).toString();
    final ageStyled = ageRaw.styled.fg256(240).toString();

    return '$idStyled$sep$filesStyled$sep$labelStyled$sep$ageStyled';
  }

  void _performRewind(TurnCheckpointTracker tracker, int id) {
    if (!ctx.isIdle) {
      ctx.conversation.notify(
        'Wait for the current turn to finish before rewinding.',
      );
      return;
    }
    tracker
        .rewindToCheckpoint(id, _resolveWorkspace())
        .then((result) {
          ctx.conversation.notify(result.formatSummary());
        })
        .catchError((Object e) {
          ctx.conversation.notify('! Rewind failed: $e');
        });
  }

  void _performRewindLast(TurnCheckpointTracker tracker) {
    if (!ctx.isIdle) {
      ctx.conversation.notify(
        'Wait for the current turn to finish before rewinding.',
      );
      return;
    }
    tracker
        .rewindLast(_resolveWorkspace())
        .then((result) {
          if (result == null) {
            ctx.conversation.notify(
              '· No file-edit checkpoints in this session yet.',
            );
            return;
          }
          ctx.conversation.notify(result.formatSummary());
        })
        .catchError((Object e) {
          ctx.conversation.notify('! Rewind failed: $e');
        });
  }
}
