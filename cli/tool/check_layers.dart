// ignore_for_file: avoid_print, unused_field
/// Layer-import linter for the Glue monorepo.
///
/// Enforces the layered architecture defined in
/// `docs/plans/2026-04-29-harness-layers.md` and mapped in
/// `docs/architecture/README.md`:
///
///   surface  →  adapter  →  harness  →  strategies  →  core
///
/// Two kinds of unit are checked:
///
/// - every package under `packages/` (a package is one unit), and
/// - every subsystem directory under `cli/lib/src/`.
///
/// Same-or-lower-rank imports are allowed. Cross-layer-up imports are
/// violations (e.g. `glue_strategies` reaching into `glue_server`, or
/// `agent/` reaching into `app/`).
///
/// Usage:
///   dart run tool/check_layers.dart            # report; exit 0
///   dart run tool/check_layers.dart --strict   # exit 1 on violations
///   dart run tool/check_layers.dart --json     # machine-readable output
///
/// CI runs `--strict`.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

/// Ranks are spaced by ten so an intermediate layer can be inserted
/// without renumbering. Higher rank = further up the stack.
const _cliSubsystemLayers = <String, _Layer>{
  // Surface — all that's left in cli/lib/src/ after the harness +
  // strategies + core extractions.
  'acp': _Layer.surface,
  'app': _Layer.surface,
  'commands': _Layer.surface,
  'conversation': _Layer.surface,
  'doctor': _Layer.surface,
  'extensions': _Layer.surface,
  'generated': _Layer.surface,
  'input': _Layer.surface,
  'rendering': _Layer.surface,
  'services': _Layer.surface,
  'terminal': _Layer.surface,
  'ui': _Layer.surface,
  'web': _Layer.surface,
};

/// One entry per package. A package that is not listed is reported as
/// unknown so a new package cannot silently escape the rules.
const _packageLayers = <String, _Layer>{
  'glue_core': _Layer.core,
  // Pure JSON-RPC wire protocol, below both of its consumers.
  'glue_jsonrpc': _Layer.core,
  'glue_strategies': _Layer.strategies,
  'glue_runtimes': _Layer.strategies,
  'glue_harness': _Layer.harness,
  // A protocol adapter: above the harness (it is fed agent events) but
  // below the surfaces that host it. Nothing at or below the harness may
  // import it.
  'glue_server': _Layer.adapter,
};

enum _Layer {
  core(0, 'core'),
  strategies(10, 'strategies'),
  harness(20, 'harness'),
  adapter(25, 'adapter'),
  surface(30, 'surface');

  const _Layer(this.rank, this.name);
  final int rank;
  final String name;
}

void main(List<String> args) {
  final strict = args.contains('--strict');
  final asJson = args.contains('--json');
  final root = _repoRoot();
  if (root == null) {
    stderr.writeln('check_layers: not inside the Glue monorepo');
    exit(2);
  }

  final violations = <_Violation>[];
  final unknownUnits = <String>{};

  for (final file in _sourceFiles(root)) {
    final rel = _rel(root, file);
    final from = _unitOf(rel);
    if (from == null) continue;
    final fromLayer = _layerOf(from);
    if (fromLayer == null) {
      unknownUnits.add(from);
      continue;
    }

    final lines = file.readAsLinesSync();
    for (var i = 0; i < lines.length; i++) {
      final match = _importPattern.firstMatch(lines[i]);
      if (match == null) continue;

      final to = _unitOfImport(match.group(1)!);
      if (to == null || to == from) continue;
      final toLayer = _layerOf(to);
      if (toLayer == null) {
        unknownUnits.add(to);
        continue;
      }

      if (toLayer.rank > fromLayer.rank) {
        violations.add(
          _Violation(
            file: rel,
            line: i + 1,
            fromUnit: from,
            fromLayer: fromLayer,
            toUnit: to,
            toLayer: toLayer,
            importPath: match.group(1)!,
          ),
        );
      }
    }
  }

  if (asJson) {
    final payload = {
      'violations': violations.map((v) => v.toJson()).toList(),
      'unknownUnits': unknownUnits.toList()..sort(),
      'count': violations.length,
      'strict': strict,
    };
    print(const JsonEncoder.withIndent('  ').convert(payload));
  } else {
    _printHumanReport(violations, unknownUnits, strict: strict);
  }

  if (strict && violations.isNotEmpty) {
    exit(1);
  }
}

/// Matches the import URI of any cross-package or in-package barrel.
final _importPattern = RegExp(r'''^\s*import\s+['"](package:[^'"]+)['"]''');

Iterable<File> _sourceFiles(Directory root) sync* {
  final roots = <Directory>[
    Directory('${root.path}/cli/lib'),
    for (final e in Directory('${root.path}/packages').listSync())
      if (e is Directory) Directory('${e.path}/lib'),
  ];
  for (final dir in roots) {
    if (!dir.existsSync()) continue;
    for (final e in dir.listSync(recursive: true)) {
      if (e is File && e.path.endsWith('.dart')) yield e;
    }
  }
}

/// Unit name for a file, or `null` when the file is not part of a ranked
/// unit (e.g. `cli/lib/glue.dart`, the surface barrel).
String? _unitOf(String relPath) {
  final parts = relPath.split('/');
  if (parts.length < 3) return null;

  if (parts[0] == 'cli' && parts[1] == 'lib' && parts[2] == 'src') {
    if (parts.length < 4) return null; // files directly under lib/src
    if (parts[3].endsWith('.dart')) return null; // lib/src/app.dart
    return parts[3];
  }
  if (parts[0] == 'packages' && parts[2] == 'lib') {
    return '<${parts[1]}>';
  }
  return null;
}

String? _unitOfImport(String uri) {
  if (!uri.startsWith('package:')) return null;
  final rest = uri.substring('package:'.length);
  final slash = rest.indexOf('/');
  if (slash < 0) return null;
  final packageName = rest.substring(0, slash);
  final afterPackage = rest.substring(slash + 1);

  if (packageName == 'glue') {
    // `package:glue/src/<subsystem>/...` → that subsystem.
    if (afterPackage.startsWith('src/')) {
      final parts = afterPackage.substring(4).split('/');
      if (parts.length < 2) return null; // lib/src/<file>.dart
      return parts.first;
    }
    // `package:glue/glue.dart` — the curated surface barrel.
    return '<glue>';
  }

  // Only first-party packages participate in the layer rules.
  if (!packageName.startsWith('glue')) return null;
  return '<$packageName>';
}

_Layer? _layerOf(String unit) {
  if (unit == '<glue>') return _Layer.surface;
  if (unit.startsWith('<')) {
    return _packageLayers[unit.substring(1, unit.length - 1)];
  }
  return _cliSubsystemLayers[unit];
}

/// Walks up from the current directory to the monorepo root, so the tool
/// works from `cli/` (the justfile) and from the repo root (CI) alike.
Directory? _repoRoot() {
  var dir = Directory.current.absolute;
  for (var i = 0; i < 6; i++) {
    if (Directory('${dir.path}/packages/glue_core').existsSync() &&
        Directory('${dir.path}/cli/lib/src').existsSync()) {
      return dir;
    }
    final parent = dir.parent;
    if (parent.path == dir.path) break;
    dir = parent;
  }
  return null;
}

/// Path of [file] relative to [root], always with POSIX separators, so the
/// unit lookup below (which splits on `/`) behaves the same on Windows.
String _rel(Directory root, File file) =>
    p.posix.joinAll(p.split(p.relative(file.path, from: root.path)));

void _printHumanReport(
  List<_Violation> violations,
  Set<String> unknownUnits, {
  required bool strict,
}) {
  if (violations.isEmpty) {
    print('check_layers: no layer violations found');
  } else {
    print('check_layers: ${violations.length} layer violation(s)\n');
    final byPair = <String, List<_Violation>>{};
    for (final v in violations) {
      final key =
          '${v.fromUnit} (${v.fromLayer.name}) → '
          '${v.toUnit} (${v.toLayer.name})';
      (byPair[key] ??= <_Violation>[]).add(v);
    }
    for (final entry in byPair.entries) {
      print('  ${entry.key}  [${entry.value.length}]');
      for (final v in entry.value) {
        print('    ${v.file}:${v.line}  ${v.importPath}');
      }
      print('');
    }
  }

  if (unknownUnits.isNotEmpty) {
    print(
      'check_layers: unknown units (add to _packageLayers/_cliSubsystemLayers): '
      '${unknownUnits.toList()..sort()}',
    );
  }

  if (!strict && violations.isNotEmpty) {
    print('check_layers: WARN-ONLY mode — pass --strict to fail the build');
  }
}

class _Violation {
  _Violation({
    required this.file,
    required this.line,
    required this.fromUnit,
    required this.fromLayer,
    required this.toUnit,
    required this.toLayer,
    required this.importPath,
  });

  final String file;
  final int line;
  final String fromUnit;
  final _Layer fromLayer;
  final String toUnit;
  final _Layer toLayer;
  final String importPath;

  Map<String, dynamic> toJson() => {
    'file': file,
    'line': line,
    'from': {'unit': fromUnit, 'layer': fromLayer.name},
    'to': {'unit': toUnit, 'layer': toLayer.name},
    'import': importPath,
  };
}
