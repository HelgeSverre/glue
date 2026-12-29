import 'package:glue_harness/src/agent/tools.dart';
import 'package:glue_harness/src/skills/skill_parser.dart';
import 'package:glue_harness/src/skills/skill_registry.dart';
import 'package:glue_harness/src/skills/skill_runtime.dart';
import 'package:glue_harness/src/tools/keyword_search.dart';

class SkillTool extends Tool {
  final SkillRuntime _runtime;

  SkillTool(this._runtime);

  @override
  String get name => 'skill';

  @override
  String get description =>
      'Load, search, or list available skills. Pass `name` to activate a '
      'skill, `query` to search skills by keyword, or omit both to list all.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'name',
      type: 'string',
      description:
          'Exact name of the skill to activate. Omit to search or list skills.',
      required: false,
    ),
    ToolParameter(
      name: 'query',
      type: 'string',
      description:
          'Keywords to search across skill names, descriptions, and metadata '
          'when you are unsure which skill applies.',
      required: false,
    ),
    ToolParameter(
      name: 'limit',
      type: 'integer',
      description:
          'Maximum search matches to return when using query (default 8).',
      required: false,
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final registry = _runtime.refresh();
    final skillName = (args['name'] as String?)?.trim();
    final query = (args['query'] as String?)?.trim();
    final rawLimit = args['limit'];
    final limit = rawLimit is num ? rawLimit.toInt().clamp(1, 25) : 8;

    if (skillName != null && skillName.isNotEmpty) {
      final meta = registry.findByName(skillName);
      final text = _activateSkill(registry, skillName);
      return ToolResult(
        success: meta != null,
        content: text,
        summary: meta != null
            ? 'Activated skill: $skillName'
            : 'Skill not found: $skillName',
        metadata: {'skill_name': skillName, 'found': meta != null},
      );
    }

    if (query != null && query.isNotEmpty) {
      return _searchSkills(registry, query, limit: limit);
    }

    final skills = registry.list();
    return ToolResult(
      content: _listSkills(registry),
      summary: 'Listed ${skills.length} skill${skills.length == 1 ? '' : 's'}',
      metadata: {'skill_count': skills.length},
    );
  }

  ToolResult _searchSkills(
    SkillRegistry registry,
    String query, {
    required int limit,
  }) {
    final allSkills = registry.list();
    if (allSkills.isEmpty) {
      return ToolResult(
        content: 'No skills available.\n\n${skillDiscoveryHelpText()}',
        summary: 'No skills available',
        metadata: {'query': query, 'match_count': 0, 'skill_count': 0},
      );
    }

    final matches = KeywordSearch.rank<SkillMeta>(
      items: allSkills,
      query: query,
      primaryName: (s) => s.name,
      fields: (s) => [
        WeightedField(s.name, weight: 3.0),
        WeightedField(s.description, weight: 2.0),
        if (s.argumentHint != null) WeightedField(s.argumentHint!, weight: 1.0),
        if (s.allowedTools.isNotEmpty)
          WeightedField(s.allowedTools.join(' '), weight: 1.0),
        if (s.metadata.isNotEmpty)
          WeightedField(
            s.metadata.entries.map((e) => '${e.key} ${e.value}').join(' '),
            weight: 1.0,
          ),
      ],
      limit: limit,
    );

    if (matches.isEmpty) {
      final preview = allSkills.take(20).map((s) => s.name).join(', ');
      return ToolResult(
        content:
            'No skills matched "$query".\n'
            'Available skills (${allSkills.length}): $preview'
            '${allSkills.length > 20 ? ', …' : ''}',
        summary: 'No skills matched "$query"',
        metadata: {
          'query': query,
          'match_count': 0,
          'skill_count': allSkills.length,
        },
      );
    }

    final buf = StringBuffer()
      ..writeln(
        'Matched ${matches.length} skill${matches.length == 1 ? '' : 's'} '
        'for "$query" (of ${allSkills.length} total):',
      )
      ..writeln();
    for (final s in matches) {
      buf
        ..writeln('  ${s.name} [${s.source.label}]')
        ..writeln('    ${s.description}');
      if (s.argumentHint != null && s.argumentHint!.isNotEmpty) {
        buf.writeln('    args: ${s.argumentHint}');
      }
      if (s.allowedTools.isNotEmpty) {
        buf.writeln('    allowed-tools: ${s.allowedTools.join(', ')}');
      }
      if (s.resources.isNotEmpty) {
        buf.writeln('    resources: ${_resourceSummary(s.resources.length)}');
      }
      buf.writeln();
    }
    buf.write('Use skill(name: "<skill-name>") to activate a skill.');

    return ToolResult(
      content: buf.toString(),
      summary:
          'Found ${matches.length} skill${matches.length == 1 ? '' : 's'} '
          'for "$query"',
      metadata: {
        'query': query,
        'match_count': matches.length,
        'skill_count': allSkills.length,
        'matches': matches.map((s) => s.name).toList(growable: false),
      },
    );
  }

  String _listSkills(SkillRegistry registry) {
    final skills = registry.list();
    if (skills.isEmpty) {
      return 'No skills available.\n\n${skillDiscoveryHelpText()}';
    }

    final buf = StringBuffer('Available skills (${skills.length}):\n\n');
    for (final s in skills) {
      final tag = s.source.label;
      buf.writeln('  ${s.name} [$tag]');
      buf.writeln('    ${s.description}');
      if (s.allowedTools.isNotEmpty) {
        buf.writeln('    allowed-tools: ${s.allowedTools.join(', ')}');
      }
      if (s.resources.isNotEmpty) {
        buf.writeln('    resources: ${_resourceSummary(s.resources.length)}');
      }
      buf.writeln('');
    }
    final diagnostics = registry.diagnostics();
    if (diagnostics.isNotEmpty) {
      buf.writeln('Diagnostics:');
      for (final diagnostic in diagnostics.take(10)) {
        buf.writeln('  ${_formatDiagnostic(diagnostic)}');
      }
      if (diagnostics.length > 10) {
        buf.writeln('  ... ${diagnostics.length - 10} more');
      }
      buf.writeln('');
    }
    buf.write('Use skill(name: "skill-name") to activate a skill.');
    return buf.toString();
  }

  String _activateSkill(SkillRegistry registry, String skillName) {
    final meta = registry.findByName(skillName);
    if (meta == null) {
      final available = registry.list().map((s) => s.name).join(', ');
      return 'Error: skill "$skillName" not found.\n'
          'Available skills: ${available.isEmpty ? "(none)" : available}';
    }

    try {
      final body = registry.loadBody(skillName);
      final buf = StringBuffer();
      buf.writeln('# Skill: ${meta.name}');
      if (meta.license != null) buf.writeln('License: ${meta.license}');
      if (meta.compatibility != null) {
        buf.writeln('Compatibility: ${meta.compatibility}');
      }
      buf.writeln('Source: ${meta.skillDir}');
      if (meta.allowedTools.isNotEmpty) {
        buf.writeln('Allowed tools: ${meta.allowedTools.join(', ')}');
      }
      if (meta.resources.isNotEmpty) {
        buf.writeln('Resources:');
        for (final resource in meta.resources.take(50)) {
          final size = resource.sizeBytes == null
              ? ''
              : ', ${resource.sizeBytes} bytes';
          buf.writeln(
            '- ${resource.relativePath} (${resource.kind.name}$size)',
          );
        }
        if (meta.resources.length > 50) {
          buf.writeln('- ... ${meta.resources.length - 50} more resources');
        }
      }
      buf.writeln('Relative paths resolve from: ${meta.skillDir}');
      buf.writeln('');
      buf.writeln(body);
      return buf.toString();
    } on SkillParseError catch (e) {
      return 'Error loading skill "$skillName": $e';
    }
  }

  String _resourceSummary(int count) {
    return '$count resource file${count == 1 ? '' : 's'}';
  }

  String _formatDiagnostic(SkillDiagnostic diagnostic) {
    return '[${diagnostic.severity.name}] ${diagnostic.code}: '
        '${diagnostic.message}'
        '${diagnostic.path == null ? '' : ' (${diagnostic.path})'}';
  }
}
