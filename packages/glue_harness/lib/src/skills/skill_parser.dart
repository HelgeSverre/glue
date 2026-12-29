import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Where a skill was discovered.
enum SkillSource {
  project,
  projectAgents,
  projectClaude,
  global,
  userAgents,
  userClaude,
  custom,
  bundled,
}

extension SkillSourceLabel on SkillSource {
  String get label => switch (this) {
    SkillSource.project => 'project',
    SkillSource.projectAgents => 'project-agents',
    SkillSource.projectClaude => 'project-claude',
    SkillSource.global => 'global',
    SkillSource.userAgents => 'user-agents',
    SkillSource.userClaude => 'user-claude',
    SkillSource.custom => 'custom',
    SkillSource.bundled => 'bundled',
  };
}

enum SkillDiagnosticSeverity { warning, error }

class SkillDiagnostic {
  final SkillDiagnosticSeverity severity;
  final String code;
  final String message;
  final String? path;
  final String? skillName;

  const SkillDiagnostic({
    required this.severity,
    required this.code,
    required this.message,
    this.path,
    this.skillName,
  });
}

enum SkillResourceKind { script, reference, asset, other }

class SkillResource {
  final String relativePath;
  final String absolutePath;
  final SkillResourceKind kind;
  final int? sizeBytes;

  const SkillResource({
    required this.relativePath,
    required this.absolutePath,
    required this.kind,
    this.sizeBytes,
  });
}

/// An error thrown when a SKILL.md file cannot be parsed.
class SkillParseError implements Exception {
  final String message;
  SkillParseError(this.message);

  @override
  String toString() => 'SkillParseError: $message';
}

/// Parsed metadata from a skill's YAML frontmatter (Agent Skills specification).
class SkillMeta {
  final String name;
  final String description;
  final String? license;
  final String? compatibility;
  final String? argumentHint;
  final bool disableModelInvocation;
  final List<String> allowedTools;
  final Map<String, String> metadata;
  final List<SkillResource> resources;
  final String skillDir;
  final String skillMdPath;
  final SkillSource source;

  SkillMeta({
    required this.name,
    required this.description,
    this.license,
    this.compatibility,
    this.argumentHint,
    this.disableModelInvocation = false,
    this.allowedTools = const [],
    this.metadata = const {},
    this.resources = const [],
    required this.skillDir,
    required this.skillMdPath,
    required this.source,
  });

  SkillMeta copyWith({List<SkillResource>? resources}) {
    return SkillMeta(
      name: name,
      description: description,
      license: license,
      compatibility: compatibility,
      argumentHint: argumentHint,
      disableModelInvocation: disableModelInvocation,
      allowedTools: allowedTools,
      metadata: metadata,
      resources: resources ?? this.resources,
      skillDir: skillDir,
      skillMdPath: skillMdPath,
      source: source,
    );
  }
}

/// Result of lenient Agent Skills frontmatter parsing: the loaded [meta] plus
/// any non-fatal specification warnings.
class SkillParseResult {
  final SkillMeta meta;
  final List<SkillDiagnostic> warnings;

  const SkillParseResult({required this.meta, this.warnings = const []});
}

const _coreFields = {
  'name',
  'description',
  'license',
  'allowed-tools',
  'metadata',
  'compatibility',
  'argument-hint',
  'disable-model-invocation',
};

final _namePattern = RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?$');

/// Parses YAML frontmatter from a `SKILL.md` file into a [SkillMeta].
///
/// Follows the Agent Skills client implementation guidelines (lenient parsing):
/// hard-fails only when frontmatter/YAML is unreadable or `description` is
/// missing; tolerates ecosystem extension fields (such as `version` or
/// `argument-hint`) and surfaces soft constraint issues as warnings via
/// [parseSkillFrontmatterWithWarnings].
SkillMeta parseSkillFrontmatter(
  String content,
  String skillDir,
  String skillMdPath,
  SkillSource source,
) => parseSkillFrontmatterWithWarnings(
  content,
  skillDir,
  skillMdPath,
  source,
).meta;

/// Leniently parses `SKILL.md` frontmatter per the `agentskills.io` client
/// specification, returning both [SkillMeta] and any non-fatal warnings.
SkillParseResult parseSkillFrontmatterWithWarnings(
  String content,
  String skillDir,
  String skillMdPath,
  SkillSource source,
) {
  final split = _splitSkillContent(content);
  final Object? parsed;
  try {
    parsed = loadYaml(split.frontmatter);
  } catch (e) {
    throw SkillParseError('Invalid YAML frontmatter: $e');
  }
  if (parsed is! YamlMap) {
    throw SkillParseError('Frontmatter is not a valid YAML map');
  }

  final warnings = <SkillDiagnostic>[];
  final dirName = p.basename(p.normalize(skillDir));

  final rawName = parsed['name'];
  final String name;
  if (rawName is String && rawName.trim().isNotEmpty) {
    name = rawName.trim();
  } else if (dirName.isNotEmpty && dirName != '.' && dirName != '/') {
    name = dirName;
    warnings.add(
      SkillDiagnostic(
        severity: SkillDiagnosticSeverity.warning,
        code: 'missing-skill-name',
        message: 'Missing "name" field; defaulted to directory "$dirName".',
        path: skillMdPath,
        skillName: name,
      ),
    );
  } else {
    throw SkillParseError('Missing or empty "name" field');
  }

  if (name.length > 64) {
    warnings.add(
      SkillDiagnostic(
        severity: SkillDiagnosticSeverity.warning,
        code: 'invalid-skill-name',
        message: 'Name "$name" exceeds 64 characters.',
        path: skillMdPath,
        skillName: name,
      ),
    );
  } else if (!_namePattern.hasMatch(name) || name.contains('--')) {
    warnings.add(
      SkillDiagnostic(
        severity: SkillDiagnosticSeverity.warning,
        code: 'invalid-skill-name',
        message:
            'Name "$name" should be lowercase alphanumeric with single hyphens.',
        path: skillMdPath,
        skillName: name,
      ),
    );
  }

  if (dirName.isNotEmpty && name != dirName) {
    warnings.add(
      SkillDiagnostic(
        severity: SkillDiagnosticSeverity.warning,
        code: 'skill-name-mismatch',
        message: 'Name "$name" does not match directory "$dirName".',
        path: skillMdPath,
        skillName: name,
      ),
    );
  }

  final description = _requiredStringField(parsed, 'description');
  if (description.length > 1024) {
    warnings.add(
      SkillDiagnostic(
        severity: SkillDiagnosticSeverity.warning,
        code: 'description-too-long',
        message: 'Description exceeds 1024 characters (${description.length}).',
        path: skillMdPath,
        skillName: name,
      ),
    );
  }

  final compatibility = parsed['compatibility']?.toString();
  if (compatibility != null && compatibility.length > 500) {
    warnings.add(
      SkillDiagnostic(
        severity: SkillDiagnosticSeverity.warning,
        code: 'compatibility-too-long',
        message:
            'Compatibility exceeds 500 characters (${compatibility.length}).',
        path: skillMdPath,
        skillName: name,
      ),
    );
  }

  final license = parsed['license']?.toString();
  final argumentHint = parsed['argument-hint']?.toString();
  final disableModelInvocation = parsed['disable-model-invocation'] == true;
  final allowedTools = _parseAllowedTools(parsed['allowed-tools']);

  final rawMetadata = parsed['metadata'];
  final metadata = <String, String>{
    if (rawMetadata is YamlMap)
      for (final entry in rawMetadata.entries)
        entry.key.toString(): entry.value.toString(),
  };

  // Leniently preserve scalar ecosystem extension fields (e.g. `version`,
  // `author`, `model`) in metadata without rejecting cross-client skills.
  for (final entry in parsed.entries) {
    final key = entry.key.toString();
    if (_coreFields.contains(key) || metadata.containsKey(key)) continue;
    final val = entry.value;
    if (val is String || val is num || val is bool) {
      final str = val.toString().trim();
      if (str.isNotEmpty) metadata[key] = str;
    }
  }

  return SkillParseResult(
    meta: SkillMeta(
      name: name,
      description: description,
      license: license,
      compatibility: compatibility,
      argumentHint: argumentHint,
      disableModelInvocation: disableModelInvocation,
      allowedTools: allowedTools,
      metadata: metadata,
      skillDir: skillDir,
      skillMdPath: skillMdPath,
      source: source,
    ),
    warnings: warnings,
  );
}

/// Loads the body content of a SKILL.md file (everything after the frontmatter).
String loadSkillBody(String skillMdPath) {
  final content = File(skillMdPath).readAsStringSync();
  return _splitSkillContent(content).body.trimLeft();
}

String _requiredStringField(YamlMap parsed, String field) {
  final value = parsed[field];
  if (value is! String || value.trim().isEmpty) {
    throw SkillParseError('Missing or empty "$field" field');
  }
  return value.trim();
}

List<String> _parseAllowedTools(Object? value) {
  if (value == null) return const [];
  if (value is String) {
    return value
        .split(RegExp(r'[\s,]+'))
        .map((tool) => tool.trim())
        .where((tool) => tool.isNotEmpty)
        .toList(growable: false);
  }
  if (value is YamlList) {
    return value
        .map((tool) => tool.toString().trim())
        .where((tool) => tool.isNotEmpty)
        .toList(growable: false);
  }
  throw SkillParseError('allowed-tools must be a string or list');
}

_SkillContent _splitSkillContent(String content) {
  final normalized = content.startsWith('\uFEFF')
      ? content.substring(1)
      : content;
  final lines = normalized.replaceAll('\r\n', '\n').split('\n');
  if (lines.isEmpty || lines.first.trimRight() != '---') {
    throw SkillParseError('Missing frontmatter delimiter');
  }

  final closingIndex = _findClosingFrontmatterIndex(lines);
  if (closingIndex == -1) {
    throw SkillParseError('Unclosed frontmatter');
  }

  return _SkillContent(
    frontmatter: lines.sublist(1, closingIndex).join('\n'),
    body: lines.sublist(closingIndex + 1).join('\n'),
  );
}

int _findClosingFrontmatterIndex(List<String> lines) {
  for (var i = 1; i < lines.length; i++) {
    if (lines[i].trimRight() == '---') {
      return i;
    }
  }
  return -1;
}

class _SkillContent {
  final String frontmatter;
  final String body;

  const _SkillContent({required this.frontmatter, required this.body});
}
