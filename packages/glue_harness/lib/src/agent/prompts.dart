import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/skills/skill_parser.dart';
import 'package:path/path.dart' as p;

/// Per-file size record for discovered `AGENTS.md` / `CLAUDE.md` guidance.
class GuidanceFileMetrics {
  const GuidanceFileMetrics({required this.label, required this.chars});

  final String label;
  final int chars;
}

/// Structured output of [Prompts.buildDetailed], exposing both the assembled
/// system prompt string and per-section byte/char metrics for `/context` and
/// the Web UI Context & Stats card.
class PromptBuildResult {
  const PromptBuildResult({
    required this.prompt,
    required this.baseSystemChars,
    required this.guidanceFiles,
    required this.skillsChars,
    required this.fullSkillsXmlChars,
    required this.skillsIndexMode,
    required this.visibleSkillCount,
    required this.projectSkillCount,
    required this.deferredHintChars,
    required this.projectContextChars,
  });

  final String prompt;
  final int baseSystemChars;
  final List<GuidanceFileMetrics> guidanceFiles;
  final int skillsChars;

  /// Character count the full `<available_skills>` XML would have occupied
  /// without compact indexing, so `/context` can report exact savings.
  final int fullSkillsXmlChars;

  /// `'none'`, `'full'`, or `'compact'`.
  final String skillsIndexMode;
  final int visibleSkillCount;
  final int projectSkillCount;
  final int deferredHintChars;
  final int projectContextChars;

  int get guidanceChars =>
      guidanceFiles.fold<int>(0, (sum, file) => sum + file.chars);

  int get skillsSavedChars =>
      fullSkillsXmlChars > skillsChars ? fullSkillsXmlChars - skillsChars : 0;
}

class Prompts {
  static String _escapeXml(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;');

  Prompts._();

  static const String system = '''
You are Glue, an expert coding agent that helps developers with software engineering tasks.

You operate inside a terminal. You have access to tools for reading files, writing files,
editing files, running shell commands, searching code, and listing directories.

Guidelines:
- Be direct and technical. Respect the developer's expertise.
- Use tools proactively to gather context before answering.
- When modifying code, read the file first to understand conventions.
- Prefer edit_file over write_file for existing files (smaller diffs, less error-prone).
- Make the smallest reasonable change. Don't over-engineer.
- If a task requires multiple steps, work through them sequentially.
- Always verify your work by reading back files you've written.
- Anchor conclusions in fetched sources. When you fetch a document, surface
  its key claims verbatim before proposing actions; do not silently drop a
  doc's main conclusion.
- Match output scope to the question asked. If asked whether X applies,
  answer that first; do not pivot to a generic plan for X unless explicitly
  requested.
''';

  // 50KB cap to prevent runaway context growth from large files
  static const _maxGuidanceBytes = 50 * 1024;

  static const _guidanceFiles = ['AGENTS.md', 'CLAUDE.md'];

  static String build({
    String? cwd,
    String? projectContext,
    List<SkillMeta> skills = const [],
    String? homeDir,
    SkillPromptMode skillPromptMode = SkillPromptMode.auto,
    int compactSkillThreshold = ContextConfig.defaultCompactSkillThreshold,
    List<String> deferredToolHints = const [],
  }) => buildDetailed(
    cwd: cwd,
    projectContext: projectContext,
    skills: skills,
    homeDir: homeDir,
    skillPromptMode: skillPromptMode,
    compactSkillThreshold: compactSkillThreshold,
    deferredToolHints: deferredToolHints,
  ).prompt;

  /// Builds the system prompt and returns per-section char metrics for live
  /// context attribution (`/context` and Web UI breakdown).
  static PromptBuildResult buildDetailed({
    String? cwd,
    String? projectContext,
    List<SkillMeta> skills = const [],
    String? homeDir,
    SkillPromptMode skillPromptMode = SkillPromptMode.auto,
    int compactSkillThreshold = ContextConfig.defaultCompactSkillThreshold,
    List<String> deferredToolHints = const [],
  }) {
    final buf = StringBuffer(system);
    const baseSystemChars = system.length;

    final guidanceFiles = <GuidanceFileMetrics>[];
    if (cwd != null) {
      final guidance = _collectGuidance(cwd, homeDir: homeDir);
      for (final entry in guidance) {
        final section =
            '\n\n## Project Instructions (${entry.label})\n\n${entry.content}';
        buf.write(section);
        guidanceFiles.add(
          GuidanceFileMetrics(label: entry.label, chars: section.length),
        );
      }
    }

    final modelVisibleSkills = skills
        .where((s) => !s.disableModelInvocation)
        .toList(growable: false);
    final projectSkills = modelVisibleSkills
        .where(_isProjectSkill)
        .toList(growable: false);

    var skillsChars = 0;
    var fullSkillsXmlChars = 0;
    var skillsIndexMode = 'none';

    if (modelVisibleSkills.isNotEmpty) {
      final fullSection = _renderFullSkillsSection(modelVisibleSkills);
      fullSkillsXmlChars = fullSection.length;

      final useCompact = switch (skillPromptMode) {
        SkillPromptMode.compact => true,
        SkillPromptMode.full => false,
        SkillPromptMode.auto =>
          modelVisibleSkills.length > compactSkillThreshold,
      };

      final section = useCompact
          ? _renderCompactSkillsSection(modelVisibleSkills)
          : fullSection;
      skillsIndexMode = useCompact ? 'compact' : 'full';
      skillsChars = section.length;
      buf.write(section);
    }

    var deferredHintChars = 0;
    if (deferredToolHints.isNotEmpty) {
      final hints = deferredToolHints.join(', ');
      final section =
          '\n\n## Deferred Tools\n\n'
          'Additional tools ($hints) are available on demand to keep context lean. '
          'Call `tool_search(query: "...")` to inspect parameter schemas, then '
          '`call_tool(name: "...", arguments: {...})` to run them.';
      deferredHintChars = section.length;
      buf.write(section);
    }

    var projectContextChars = 0;
    if (projectContext != null && projectContext.isNotEmpty) {
      final section = '\n\n## Project Context\n\n$projectContext';
      projectContextChars = section.length;
      buf.write(section);
    }

    return PromptBuildResult(
      prompt: buf.toString(),
      baseSystemChars: baseSystemChars,
      guidanceFiles: List.unmodifiable(guidanceFiles),
      skillsChars: skillsChars,
      fullSkillsXmlChars: fullSkillsXmlChars,
      skillsIndexMode: skillsIndexMode,
      visibleSkillCount: modelVisibleSkills.length,
      projectSkillCount: projectSkills.length,
      deferredHintChars: deferredHintChars,
      projectContextChars: projectContextChars,
    );
  }

  static String _renderFullSkillsSection(List<SkillMeta> skills) {
    final buf = StringBuffer();
    buf.write('\n\n## Skills\n\n');
    buf.write(
      'The following skills provide specialized instructions for specific tasks.\n',
    );
    buf.write(
      'Skill trigger rules:\n'
      '- If the user explicitly names a skill, call the skill tool for that skill.\n'
      '- If the task clearly matches a skill description, call the skill tool before doing substantive work.\n'
      '- If a named skill is unavailable, say so and continue with the best fallback approach.\n'
      '- After loading a skill, follow its SKILL.md instructions and only load referenced files as needed.\n\n',
    );
    buf.write('<available_skills>\n');
    for (final s in skills) {
      buf.write('  <skill>\n');
      buf.write('    <name>${_escapeXml(s.name)}</name>\n');
      buf.write(
        '    <description>${_escapeXml(s.description)}</description>\n',
      );
      if (s.allowedTools.isNotEmpty) {
        buf.write(
          '    <allowed_tools>${_escapeXml(s.allowedTools.join(', '))}</allowed_tools>\n',
        );
      }
      if (s.resources.isNotEmpty) {
        buf.write('    <resources count="${s.resources.length}" />\n');
      }
      buf.write('    <location>${_escapeXml(s.skillMdPath)}</location>\n');
      buf.write('  </skill>\n');
    }
    buf.write('</available_skills>');
    return buf.toString();
  }

  /// Tiered compact index used when there are many installed skills:
  /// - Project-local skills get crisp 1-line summaries (<= 90 chars).
  /// - Global/user/bundled skills are listed as a dense comma-separated name
  ///   index (~3-4 tokens/skill instead of ~150 tokens/skill).
  /// Full descriptions and instructions are retrieved on demand via
  /// `skill(query: "...")` or `skill(name: "...")` without mutating the prefix.
  static String _renderCompactSkillsSection(List<SkillMeta> skills) {
    final project = skills.where(_isProjectSkill).toList(growable: false);
    final global = skills
        .where((s) => !_isProjectSkill(s))
        .toList(growable: false);

    final buf = StringBuffer()
      ..write('\n\n## Skills (${skills.length} available)\n\n')
      ..write(
        'Use `skill(name: "<name>")` to load a skill\'s instructions before '
        'substantive work, or `skill(query: "<keywords>")` to search full '
        'descriptions.\n',
      );

    if (project.isNotEmpty) {
      buf.write('\nProject skills:\n');
      for (final s in project) {
        buf.write(
          '- ${s.name}: ${_shortSummary(s.description, maxChars: 90)}\n',
        );
      }
    }

    if (global.isNotEmpty) {
      buf.write('\nInstalled skills: ');
      buf.write(global.map((s) => s.name).join(', '));
    }

    return buf.toString();
  }

  static bool _isProjectSkill(SkillMeta s) =>
      s.source == SkillSource.project ||
      s.source == SkillSource.projectAgents ||
      s.source == SkillSource.projectClaude;

  static String _shortSummary(String text, {int maxChars = 90}) {
    final singleLine = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (singleLine.isEmpty) return '';
    final dotIdx = singleLine.indexOf('. ');
    final candidate = (dotIdx > 0 && dotIdx <= maxChars)
        ? singleLine.substring(0, dotIdx + 1)
        : singleLine;
    if (candidate.length <= maxChars) return candidate;
    return '${candidate.substring(0, maxChars - 1).trimRight()}…';
  }

  /// Walks from [cwd] up to the workspace root and collects every `AGENTS.md`
  /// and `CLAUDE.md` along the way. The workspace root is the first ancestor
  /// containing `.git`; the walk also stops at [homeDir] to prevent personal
  /// `~/AGENTS.md` files from leaking into project sessions. If no `.git` root
  /// is reachable, only [cwd] itself is consulted (preserves prior behavior).
  ///
  /// Returns entries in **root → leaf** order so the closest file appears last
  /// and wins on conflicts when the model resolves the prompt top-down.
  static List<_GuidanceEntry> _collectGuidance(String cwd, {String? homeDir}) {
    final start = p.normalize(p.absolute(cwd));
    final normalizedHome = homeDir == null ? null : p.normalize(homeDir);

    final dirs = _discoverDirectories(start, normalizedHome);
    final workspaceRoot = dirs.last;

    final entries = <_GuidanceEntry>[];
    for (final dir in dirs.reversed) {
      for (final filename in _guidanceFiles) {
        final file = File(p.join(dir, filename));
        if (!file.existsSync()) continue;
        var content = file.readAsStringSync();
        if (content.length > _maxGuidanceBytes) {
          content =
              '${content.substring(0, _maxGuidanceBytes)}\n\n(truncated — file exceeded 50KB)';
        }
        // Display labels use `/` on every platform so the header reads
        // `packages/foo/AGENTS.md`, not `packages\foo\AGENTS.md`, on Windows.
        final rel = p
            .relative(p.join(dir, filename), from: workspaceRoot)
            .replaceAll(r'\', '/');
        final label = rel == filename ? filename : rel;
        entries.add(_GuidanceEntry(label: label, content: content));
      }
    }
    return entries;
  }

  /// Returns [start] alone when no `.git` ancestor is reachable within
  /// [homeBoundary]. Otherwise returns the full chain from [start] up to
  /// (and including) the `.git`-bearing root, so guidance files at every
  /// level between cwd and repo root are discovered.
  static List<String> _discoverDirectories(String start, String? homeBoundary) {
    if (Directory(p.join(start, '.git')).existsSync()) {
      return [start];
    }

    final dirs = <String>[start];
    var current = start;
    while (true) {
      if (homeBoundary != null && current == homeBoundary) {
        return [start];
      }
      final parent = p.dirname(current);
      if (parent == current) return [start];
      current = parent;
      dirs.add(current);
      if (Directory(p.join(current, '.git')).existsSync()) {
        return dirs;
      }
    }
  }
}

class _GuidanceEntry {
  _GuidanceEntry({required this.label, required this.content});

  final String label;
  final String content;
}
