// ignore_for_file: avoid_print
/// Architecture-rules checker for the Glue monorepo.
///
/// `check_layers.dart` enforces the *import direction* between layers. This
/// tool enforces the invariants that the type system and the linter cannot
/// express: that deleted legacy implementations stay deleted, that
/// single-source-of-truth modules keep their monopoly, and that a handful
/// of entropy metrics never grow.
///
/// Usage (from `cli/`):
///   dart run tool/check_architecture.dart            # report
///   dart run tool/check_architecture.dart --strict   # exit 1 on any failure
///
/// Every metric in [_ratchets] is a *budget*: growth fails the build,
/// shrinkage prints a reminder to lower the budget. That makes each
/// governance round's win permanent instead of advisory.
library;

import 'dart:io';

void main(List<String> args) {
  final strict = args.contains('--strict');
  final root = Directory.current;
  if (!Directory('${root.path}/packages').existsSync() ||
      !Directory('${root.path}/cli/lib').existsSync()) {
    stderr.writeln(
      'check_architecture: run from the repo root '
      '(${root.path} does not look like the Glue monorepo)',
    );
    exit(2);
  }

  final failures = <String>[];
  final notes = <String>[];

  _checkBannedFiles(root, failures);
  _checkSingleSourceRules(root, failures);
  _checkRatchets(root, failures, notes);

  for (final note in notes) {
    print('  · $note');
  }
  if (failures.isEmpty) {
    print('check_architecture: OK');
  } else {
    print('check_architecture: ${failures.length} violation(s)\n');
    for (final f in failures) {
      print('  ✗ $f');
    }
  }

  if (strict && failures.isNotEmpty) exit(1);
}

/// Files that were deleted in a governance round and must not come back.
///
/// Removing an entry is only correct if the *replacement* is recorded in an
/// ADR — otherwise the next agent will happily recreate the duplicate.
const _bannedFiles = <String, String>{
  'packages/glue_core/lib/src/session_event.dart':
      'ADR-0001: AgentEvent is the only event model.',
  'packages/glue_core/lib/src/session_command.dart':
      'ADR-0001: AgentEvent is the only event model.',
  'packages/glue_server/lib/src/acp/event_mapping.dart':
      'ADR-0001: agent_event_mapping.dart is the only AgentEvent→ACP mapper.',
  'cli/lib/src/terminal/screen_buffer.dart':
      'Dead pre-layout renderer; rendering lives in rendering/ + terminal/layout.dart.',
  'packages/glue_strategies/lib/src/custom_mappers.dart':
      'Unused dart_mappable mappers; MCP config has no generated mapping.',
  'packages/glue_strategies/lib/src/mcp_client/config.mapper.dart':
      'MCP config is parsed by parseMcpConfig and written by McpConfigWriter.',
};

void _checkBannedFiles(Directory root, List<String> failures) {
  for (final entry in _bannedFiles.entries) {
    if (File('${root.path}/${entry.key}').existsSync()) {
      failures.add('${entry.key} must not exist. ${entry.value}');
    }
  }
  // Also catch a re-introduced vocabulary anywhere, not just at the old
  // path or filename — the declaration is what matters.
  final secondVocabulary = RegExp(
    r'^\s*(?:sealed|abstract|base)\s+class\s+(?:SessionEvent|SessionCommand)\b',
    multiLine: true,
  );
  for (final dir in _libDirs(root)) {
    for (final file in _dartFiles(dir)) {
      if (secondVocabulary.hasMatch(file.readAsStringSync())) {
        failures.add(
          '${_rel(root, file)}: a second session-event vocabulary is '
          'forbidden. ${_bannedFiles['packages/glue_core/lib/src/session_event.dart']}',
        );
      }
    }
  }
}

/// Modules that own a single source of truth. Each rule names the owner and
/// the files that are still allowed to re-implement it; shrinking that
/// allowlist is the point (see the task pool).
void _checkSingleSourceRules(Directory root, List<String> failures) {
  // `GLUE_HOME` may only be resolved by Environment.
  _forbidPattern(
    root,
    pattern: RegExp(r"""Platform\.environment\[['"]GLUE_HOME"""),
    owner: 'packages/glue_harness/lib/src/core/environment.dart',
    why: 'GLUE_HOME is resolved by Environment',
    // The runtimes package sits below the harness and cannot import
    // Environment; it is fixed by passing the session dir in instead
    // (task #7).
    allowed: const {'packages/glue_runtimes/lib/src/common/host_bundle.dart'},
    failures: failures,
  );

  // A home-anchored `~/.glue` path literal is the same duplication in
  // disguise. Project-local `cwd/.glue` is a different concept.
  _forbidPattern(
    root,
    pattern: RegExp(r"""\$(?:home|HOME)/\.glue|p\.join\(home, ['"]\.glue"""),
    owner: 'packages/glue_harness/lib/src/core/environment.dart',
    why: 'build glue paths from Environment, not from a hand-rolled home join',
    allowed: const {
      // task #7: these fall back to a hand-rolled home join when no
      // Environment is supplied.
      'packages/glue_harness/lib/src/config/glue_config.dart',
      'cli/lib/src/commands/completions_command.dart',
    },
    failures: failures,
  );

  // Atomic file writes go through storage/file_utils.dart.
  _forbidPattern(
    root,
    pattern: RegExp(r"""\.tmp['"]|\.bak['"]"""),
    owner: 'packages/glue_harness/lib/src/storage/file_utils.dart',
    why: 'use atomicWrite() from storage/file_utils.dart, not a hand-rolled '
        'tmp+rename',
    allowed: const {
      // task #8: each of these re-implements atomicWrite().
      'packages/glue_harness/lib/src/config/conversation_config_writer.dart',
      'packages/glue_harness/lib/src/config/mcp_config_writer.dart',
      'packages/glue_harness/lib/src/catalog/catalog_refresh_service.dart',
      'packages/glue_strategies/lib/src/credentials/credential_store.dart',
      'cli/lib/src/commands/config_command.dart',
      'cli/lib/src/commands/catalog_command.dart',
      // The doctor scans for leftover `.tmp` files by name.
      'cli/lib/src/doctor/doctor.dart',
    },
    failures: failures,
  );
}

void _forbidPattern(
  Directory root, {
  required RegExp pattern,
  required String owner,
  required String why,
  required Set<String> allowed,
  required List<String> failures,
}) {
  for (final dir in _libDirs(root)) {
    for (final file in _dartFiles(dir)) {
      final rel = _rel(root, file);
      if (rel == owner || allowed.contains(rel)) continue;
      final hits = <int>[];
      final lines = file.readAsLinesSync();
      for (var i = 0; i < lines.length; i++) {
        if (pattern.hasMatch(lines[i])) hits.add(i + 1);
      }
      if (hits.isEmpty) continue;
      failures.add(
        '$rel:${hits.join(',')}: $why ($owner is the only owner).',
      );
    }
  }
}

/// Entropy budgets. Growth fails; shrinkage is reported so it can be banked.
const _ratchets = <String, _Ratchet>{
  'empty-catch': _Ratchet(
    budget: 34,
    description: '`catch (_) {}` blocks with no statement and no explanation',
  ),
  'env-readers': _Ratchet(
    budget: 19,
    description: 'library files that read `Platform.environment` directly',
  ),
  'console-writers': _Ratchet(
    budget: 6,
    description:
        'non-command library files writing to stdout/stderr effectfully',
  ),
};

void _checkRatchets(
  Directory root,
  List<String> failures,
  List<String> notes,
) {
  final files = <File>[
    for (final dir in _libDirs(root)) ..._dartFiles(dir),
  ];

  final emptyCatch = RegExp(r'catch \(_\) \{\s*\}', multiLine: true, dotAll: true);
  final envReader = RegExp(r'Platform\.environment');
  final consoleWriter = RegExp(r'std(?:out|err)\.write');

  var emptyCatchCount = 0;
  final envReaders = <String>{};
  final consoleWriters = <String>{};

  for (final file in files) {
    final rel = _rel(root, file);
    final source = file.readAsStringSync();
    emptyCatchCount += emptyCatch.allMatches(source).length;
    if (envReader.hasMatch(source)) envReaders.add(rel);
    if (!rel.startsWith('cli/lib/src/commands/') &&
        !_consoleOwners.contains(rel) &&
        consoleWriter.hasMatch(source)) {
      consoleWriters.add(rel);
    }
  }

  void compare(String key, int actual, List<String> offenders) {
    final ratchet = _ratchets[key]!;
    if (actual > ratchet.budget) {
      failures.add(
        '$key: $actual > budget ${ratchet.budget} '
        '(${ratchet.description}). '
        '${offenders.isEmpty ? '' : 'Offenders: ${offenders.join(', ')}'}',
      );
    } else if (actual < ratchet.budget) {
      notes.add(
        '$key is at $actual, below the ${ratchet.budget} budget — '
        'lower it in tool/check_architecture.dart.',
      );
    }
  }

  compare('empty-catch', emptyCatchCount, const []);
  compare('env-readers', envReaders.length, envReaders.toList()..sort());
  compare('console-writers', consoleWriters.length, consoleWriters.toList()..sort());
}

/// Modules whose job *is* to write to the console (the CLI's own output
/// path, and the ACP host's stderr diagnostics). Everything else going
/// straight to stdout/stderr is the missing-logger problem.
const _consoleOwners = <String>{
  'cli/lib/src/terminal/terminal.dart',
  'cli/lib/src/terminal/where_report.dart',
  'packages/glue_server/lib/src/acp/http_host.dart',
  'packages/glue_server/lib/src/jsonrpc/websocket_transport.dart',
};

class _Ratchet {
  const _Ratchet({required this.budget, required this.description});
  final int budget;
  final String description;
}

Iterable<Directory> _libDirs(Directory root) {
  final dirs = <Directory>[
    Directory('${root.path}/cli/lib'),
  ];
  final packages = Directory('${root.path}/packages');
  for (final entity in packages.listSync()) {
    if (entity is! Directory) continue;
    final lib = Directory('${entity.path}/lib');
    if (lib.existsSync()) dirs.add(lib);
  }
  return dirs;
}

Iterable<File> _dartFiles(Directory dir) {
  return dir
      .listSync(recursive: true)
      .whereType<File>()
      .where((f) => f.path.endsWith('.dart'))
      .where((f) => !f.path.endsWith('.g.dart'))
      .where((f) => !f.path.endsWith('.mapper.dart'))
      .where((f) => !f.path.endsWith('_generated.dart'));
}

String _rel(Directory root, File file) =>
    file.path.replaceFirst('${root.path}/', '');
