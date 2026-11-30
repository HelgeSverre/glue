import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// `check_layers` is the only thing keeping the package graph acyclic and
/// pointing downwards, and it was rewritten to cover `packages/` as well as
/// `cli/lib/src`. These tests drive it as a subprocess against throwaway trees
/// so a broken pattern cannot silently pass everything.
void main() {
  late Directory root;
  late String toolPath;

  setUp(() {
    root = Directory.systemTemp.createTempSync('layers_check_');
    toolPath = p.absolute(p.join('tool', 'check_layers.dart'));
    Directory(
      p.join(root.path, 'cli', 'lib', 'src'),
    ).createSync(recursive: true);
    Directory(
      p.join(root.path, 'packages', 'glue_core', 'lib'),
    ).createSync(recursive: true);
  });

  tearDown(() => root.deleteSync(recursive: true));

  void write(String relative, String source) {
    final file = File(p.join(root.path, relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(source);
  }

  Future<ProcessResult> runChecker() => Process.run(
    Platform.resolvedExecutable,
    [toolPath, '--strict'],
    workingDirectory: root.path,
  );

  test('passes a downward import', () async {
    write(
      'cli/lib/src/app/thing.dart',
      "import 'package:glue_harness/glue_harness.dart';\n",
    );
    final result = await runChecker();
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, contains('no layer violations'));
  });

  test('rejects a strategies package importing a surface adapter', () async {
    // This is the inversion that existed before glue_jsonrpc was extracted.
    write(
      'packages/glue_strategies/lib/src/thing.dart',
      "import 'package:glue_server/glue_server.dart';\n",
    );
    final result = await runChecker();
    expect(result.exitCode, 1);
    expect(result.stdout, contains('glue_strategies'));
    expect(result.stdout, contains('glue_server'));
  });

  test('rejects the harness importing a CLI surface subsystem', () async {
    write(
      'packages/glue_harness/lib/src/thing.dart',
      "import 'package:glue/src/ui/box.dart';\n",
    );
    final result = await runChecker();
    expect(result.exitCode, 1);
    expect(result.stdout, contains('ui'));
  });

  test('allows the surface to import the adapter and harness', () async {
    write(
      'cli/lib/src/commands/thing.dart',
      "import 'package:glue_server/glue_server.dart';\n"
          "import 'package:glue_harness/glue_harness.dart';\n"
          "import 'package:glue_core/glue_core.dart';\n",
    );
    final result = await runChecker();
    expect(result.exitCode, 0, reason: '${result.stdout}');
  });

  test('reports an unregistered package instead of ignoring it', () async {
    write('packages/glue_new/lib/src/thing.dart', 'void f() {}\n');
    final result = await runChecker();
    expect(result.stdout, contains('unknown units'));
    expect(result.stdout, contains('<glue_new>'));
  });

  test('ignores third-party packages', () async {
    write(
      'cli/lib/src/app/thing.dart',
      "import 'package:http/http.dart';\nimport 'package:path/path.dart';\n",
    );
    final result = await runChecker();
    expect(result.exitCode, 0);
    expect(result.stdout, isNot(contains('unknown units')));
  });
}
