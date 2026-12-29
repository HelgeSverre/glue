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

import 'package:path/path.dart' as p;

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
  _checkNoSilentCatches(root, failures);
  _checkFileSizes(root, failures, notes);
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
  'cli/lib/src/terminal/screen_buffer.dart': 'Dead pre-layout renderer; rendering lives in rendering/ + terminal/layout.dart.',
  'cli/lib/src/ui/split_panel_modal.dart':
      'Superseded by SkillsDockedPanel / bottom floating obsidian sheet.',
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
    owner: 'packages/glue_core/lib/src/glue_home.dart',
    why: 'GLUE_HOME is resolved by resolveGlueDir',
    allowed: const {},
    failures: failures,
  );

  // A home-anchored `~/.glue` path literal is the same duplication in
  // disguise. Project-local `cwd/.glue` is a different concept, so the
  // discriminator is the *receiver*: anything joining HOME/home to `.glue`.
  _forbidPattern(
    root,
    pattern: RegExp(
      r"""\$(?:home|HOME)/\.glue|p\.join\(home, ['"]\.glue|(?:\bHOME\b|\bhome\b)[^\n]{0,60}\.glue""",
    ),
    owner: 'packages/glue_core/lib/src/glue_home.dart',
    why: 'build glue paths with resolveGlueDir, not a hand-rolled home join',
    allowed: const {},
    failures: failures,
  );

  // Atomic file writes go through storage/file_utils.dart.
  _forbidPattern(
    root,
    pattern: RegExp(r"""\.tmp['"]|\.bak['"]"""),
    owner: 'packages/glue_harness/lib/src/storage/file_utils.dart',
    why:
        'use atomicWrite() from storage/file_utils.dart, not a hand-rolled '
        'tmp+rename',
    allowed: const {
      // The credential store must write 0600 *before* the rename, which
      // atomicWrite does for the temp file but not for an existing target
      // with looser mode; it keeps its own secure sequence.
      'packages/glue_strategies/lib/src/credentials/credential_store.dart',
      // The doctor scans *for* leftover `.tmp` files by name.
      'cli/lib/src/doctor/doctor_session_checks.dart',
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
        // Documentation may mention a path without resolving it.
        if (_isCommentLine(lines[i])) continue;
        if (pattern.hasMatch(lines[i])) hits.add(i + 1);
      }
      if (hits.isEmpty) continue;
      failures.add('$rel:${hits.join(',')}: $why ($owner is the only owner).');
    }
  }
}

/// A `catch (_)` with an empty body is never an accident — but it is also
/// never self-explanatory. Cleanup paths use `bestEffort`/`bestEffortSync`
/// from `glue_core` (which names the decision and keeps the swallowing in one
/// function); a deliberate per-item tolerance keeps the catch but says why
/// inside the braces.
void _checkNoSilentCatches(Directory root, List<String> failures) {
  // A catch whose body is whitespace plus a comment is fine - the comment is
  // the explanation. Only a truly empty body fails, and the negative
  // lookaheads are what distinguish the two.
  // A body of whitespace only is the failure. A body with a comment is the
  // fix, so comments must NOT be stripped before matching.
  final silent = RegExp(r'catch \(_\) \{\s*\}', multiLine: true);
  for (final dir in _libDirs(root)) {
    for (final file in _dartFiles(dir)) {
      final rel = _rel(root, file);
      // Documentation may quote the pattern; prose lines are not code.
      final code = [
        for (final line in file.readAsLinesSync())
          line.trimLeft().startsWith('///') ? '' : line,
      ].join('\n');
      final match = silent.firstMatch(code);
      if (match == null) continue;
      final line = '\n'.allMatches(code.substring(0, match.start)).length + 1;
      failures.add(
        '$rel:$line: empty `catch (_) {}`. Use bestEffort()/bestEffortSync() '
        'for cleanup, or put the reason inside the braces.',
      );
    }
  }
}

/// Per-file line budgets for the files that are still doing too much.
///
/// This is a ratchet on *decomposition*, not a style limit: a file here is
/// known to mix several responsibilities, and the only way its budget may
/// change is down. Adding to this map is a conscious act — if a file grows,
/// the fix is a module, not a bigger number.
const _fileLineBudgets = <String, int>{
  // The TUI controller. Actively being decomposed — see
  // docs/architecture/governance/task-pool.md #24.
  'cli/lib/src/app.dart': 1874,
  // Session lifecycle + titles + stats (replay was extracted to
  // session_replay.dart).
  'packages/glue_harness/lib/src/session/session_manager.dart': 726,
  // OAuth discovery: RFC 9728/8414 metadata + WWW-Authenticate parsing.
  'packages/glue_strategies/lib/src/mcp_client/oauth_discovery.dart': 452,
  // The doctor orchestrator; check families live in doctor_*_checks.dart.
  'cli/lib/src/doctor/doctor.dart': 220,
};

/// Any file outside [_fileLineBudgets] that grows past this is a new god
/// object; split it before it lands.
const int _unbudgetedFileLimit = 800;

void _checkFileSizes(
  Directory root,
  List<String> failures,
  List<String> notes,
) {
  for (final dir in _libDirs(root)) {
    for (final file in _dartFiles(dir)) {
      final rel = _rel(root, file);
      final lines = file.readAsLinesSync().length;
      final budget = _fileLineBudgets[rel];
      if (budget == null) {
        if (lines > _unbudgetedFileLimit) {
          failures.add(
            '$rel is $lines lines (> $_unbudgetedFileLimit) and has no '
            'budget entry. Split it, or add it to _fileLineBudgets in '
            'tool/check_architecture.dart with the reason it is still one '
            'file.',
          );
        }
        continue;
      }
      if (lines > budget) {
        failures.add(
          '$rel grew to $lines lines (budget $budget). Decompose it instead '
          'of raising the budget — see docs/architecture/governance/.',
        );
      } else if (lines < budget) {
        notes.add('$rel is at $lines, below its $budget budget — lower it.');
      }
    }
  }
}

/// Entropy budgets. Growth fails; shrinkage is reported so it can be banked.
const _ratchets = <String, _Ratchet>{
  'env-readers': _Ratchet(
    budget: 12,
    description: 'library files that read `Platform.environment` directly',
  ),
  'console-writers': _Ratchet(
    budget: 6,
    description:
        'non-command library files writing to stdout/stderr effectfully',
  ),
};

void _checkRatchets(Directory root, List<String> failures, List<String> notes) {
  final files = <File>[for (final dir in _libDirs(root)) ..._dartFiles(dir)];

  final envReader = RegExp(r'Platform\.environment');
  final consoleWriter = RegExp(r'std(?:out|err)\.write');

  final envReaders = <String>{};
  final consoleWriters = <String>{};

  for (final file in files) {
    final rel = _rel(root, file);
    final source = file.readAsStringSync();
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

  compare('env-readers', envReaders.length, envReaders.toList()..sort());
  compare(
    'console-writers',
    consoleWriters.length,
    consoleWriters.toList()..sort(),
  );
}

/// Modules whose job *is* to write to the console (the CLI's own output
/// path, the headless `--print` contract, and the ACP host's stderr
/// diagnostics). Everything else going straight to stdout/stderr is the
/// missing-logger problem.
const _consoleOwners = <String>{
  'cli/lib/src/app/print_runner.dart',
  'cli/lib/src/terminal/terminal.dart',
  'cli/lib/src/terminal/where_report.dart',
  'packages/glue_server/lib/src/acp/http_host.dart',
  'packages/glue_jsonrpc/lib/src/websocket_transport.dart',
};

class _Ratchet {
  const _Ratchet({required this.budget, required this.description});
  final int budget;
  final String description;
}

bool _isCommentLine(String line) {
  final t = line.trimLeft();
  return t.startsWith('//') || t.startsWith('*') || t.startsWith('/*');
}

Iterable<Directory> _libDirs(Directory root) {
  final dirs = <Directory>[Directory('${root.path}/cli/lib')];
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

/// Path of [file] relative to [root], always with POSIX separators.
///
/// Every rule below is written with `/` (allowlists, budget keys, banned
/// paths). On Windows `File.path` uses `\`, so a raw `replaceFirst` would
/// leave the absolute path in place and make every rule silently miss — the
/// checker would pass everything. Normalising here keeps the rules
/// platform-neutral.
String _rel(Directory root, File file) =>
    p.posix.joinAll(p.split(p.relative(file.path, from: root.path)));
