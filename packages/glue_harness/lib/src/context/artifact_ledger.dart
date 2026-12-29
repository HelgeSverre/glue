import 'package:glue_core/glue_core.dart';

/// Deterministic harness-owned file and skill ledger extracted from tool calls.
///
/// Factory's compression benchmark showed LLM prose summaries score weakest on
/// artifact trails (2.19–2.45/5). Like `pi` (`utils.ts`) and Claude Code's
/// post-compaction rehydration, Glue tracks read/modified files and activated
/// skills deterministically across compaction cycles and appends them as
/// structured XML blocks after the LLM summary.
class ArtifactLedger {
  const ArtifactLedger({
    this.readFiles = const [],
    this.modifiedFiles = const [],
    this.activeSkills = const [],
  });

  static const int maxReadFiles = 40;
  static const int maxModifiedFiles = 40;
  static const int maxActiveSkills = 12;

  static const Set<String> _readTools = {
    'read_file',
    'view_file',
    'list_files',
    'find_files',
    'glob',
    'grep',
    'read',
  };

  static const Set<String> _writeTools = {
    'write_file',
    'edit_file',
    'multi_edit',
    'patch_file',
    'delete_file',
    'create_file',
    'write',
    'edit',
  };

  static const Set<String> _skillTools = {'skill', 'activate_skill'};

  final List<String> readFiles;
  final List<String> modifiedFiles;
  final List<String> activeSkills;

  bool get isEmpty =>
      readFiles.isEmpty && modifiedFiles.isEmpty && activeSkills.isEmpty;

  /// Extracts file and skill operations from [messages] and merges them with
  /// [previous] (if any).
  ///
  /// Any path present in `modifiedFiles` is removed from `readFiles` so the
  /// two lists remain disjoint. Results are sorted deterministically and
  /// capped so the ledger never bloats context on mega-sessions.
  factory ArtifactLedger.extract(
    List<Message> messages, {
    CompactionRecord? previous,
  }) {
    final read = <String>{...?previous?.readFiles};
    final modified = <String>{...?previous?.modifiedFiles};
    final skills = <String>{...?previous?.activeSkills};

    for (final msg in messages) {
      if (msg.role != Role.assistant) continue;
      for (final tc in msg.toolCalls) {
        final name = tc.name.toLowerCase();
        if (_writeTools.contains(name)) {
          for (final path in _extractPaths(tc.arguments)) {
            modified.add(path);
          }
        } else if (_readTools.contains(name)) {
          for (final path in _extractPaths(tc.arguments)) {
            read.add(path);
          }
        } else if (_skillTools.contains(name)) {
          final skillName = _extractSkillName(tc.arguments);
          if (skillName != null) skills.add(skillName);
        }
      }
    }

    // Disjoint: modified files supersede read-only entries.
    read.removeAll(modified);

    final sortedRead = read.toList()..sort();
    final sortedModified = modified.toList()..sort();
    final sortedSkills = skills.toList()..sort();

    return ArtifactLedger(
      readFiles: _cap(sortedRead, maxReadFiles),
      modifiedFiles: _cap(sortedModified, maxModifiedFiles),
      activeSkills: _cap(sortedSkills, maxActiveSkills),
    );
  }

  /// Appends deterministic `<read-files>`, `<modified-files>`,
  /// `<active-skills>`, and `<transcript-path>` blocks to [summary] (stripping
  /// any older copies first so repeated compactions never duplicate blocks).
  String appendToSummary(String summary, {String? transcriptPath}) {
    final cleaned = stripLedgerBlocks(summary).trimRight();
    final buf = StringBuffer(cleaned);

    if (readFiles.isNotEmpty) {
      buf.write('\n\n<read-files>\n${readFiles.join('\n')}\n</read-files>');
    }
    if (modifiedFiles.isNotEmpty) {
      buf.write(
        '\n\n<modified-files>\n${modifiedFiles.join('\n')}\n</modified-files>',
      );
    }
    if (activeSkills.isNotEmpty) {
      buf.write(
        '\n\n<active-skills>\n${activeSkills.join('\n')}\n</active-skills>',
      );
    }
    if (transcriptPath != null && transcriptPath.isNotEmpty) {
      buf.write('\n\n<transcript-path>\n$transcriptPath\n</transcript-path>');
    }

    return buf.toString();
  }

  /// Removes previously appended deterministic XML ledger blocks from a
  /// summary before passing it back into an iterative update prompt.
  static String stripLedgerBlocks(String summary) {
    return summary
        .replaceAll(_ledgerBlockPattern, '')
        .replaceAll(RegExp(r'\n{3,}'), '\n\n')
        .trim();
  }

  static final RegExp _ledgerBlockPattern = RegExp(
    r'\n*<(?:read-files|modified-files|active-skills|transcript-path)>[\s\S]*?</(?:read-files|modified-files|active-skills|transcript-path)>\n*',
  );

  static Iterable<String> _extractPaths(Map<String, dynamic> args) sync* {
    for (final key in const ['path', 'file_path', 'filePath', 'target_file']) {
      final value = args[key];
      if (value is String) {
        final trimmed = value.trim();
        if (trimmed.isNotEmpty) yield trimmed;
      }
    }
    final files = args['files'] ?? args['paths'];
    if (files is List) {
      for (final item in files) {
        if (item is String && item.trim().isNotEmpty) {
          yield item.trim();
        }
      }
    }
  }

  static String? _extractSkillName(Map<String, dynamic> args) {
    for (final key in const ['name', 'skill', 'skill_name']) {
      final value = args[key];
      if (value is String && value.trim().isNotEmpty) {
        return value.trim();
      }
    }
    return null;
  }

  static List<String> _cap(List<String> items, int limit) {
    if (items.length <= limit) return items;
    return items.sublist(items.length - limit);
  }
}
