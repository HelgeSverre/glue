import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// The architecture checker is load-bearing: `just check` trusts it to fail the
/// build. A bug in its patterns would silently pass everything, so these tests
/// drive it as a subprocess against throwaway trees and assert it still
/// *rejects* what it is supposed to reject.
///
/// The tool is a standalone Dart script (`dart:io` only), so it runs without a
/// pubspec in the target directory.
void main() {
  late Directory root;
  late String toolPath;

  setUp(() {
    root = Directory.systemTemp.createTempSync('arch_check_');
    toolPath = p.absolute(p.join('tool', 'check_architecture.dart'));
    // The layout the tool requires to accept a directory as the repo root.
    Directory(
      p.join(root.path, 'cli', 'lib', 'src'),
    ).createSync(recursive: true);
    Directory(
      p.join(root.path, 'packages', 'glue_core', 'lib'),
    ).createSync(recursive: true);
  });

  tearDown(() => root.deleteSync(recursive: true));

  void writeLib(String relative, String source) {
    final file = File(p.join(root.path, 'cli', 'lib', 'src', relative));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(source);
  }

  Future<ProcessResult> runChecker() => Process.run(
    Platform.resolvedExecutable,
    [toolPath, '--strict'],
    workingDirectory: root.path,
  );

  test('passes a clean tree', () async {
    writeLib('ok.dart', 'void f() {}\n');
    final result = await runChecker();
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    expect(result.stdout, contains('check_architecture: OK'));
  });

  test('rejects an empty catch body', () async {
    writeLib('bad.dart', '''
void f() {
  try {
    g();
  } catch (_) {}
}
''');
    final result = await runChecker();
    expect(result.exitCode, 1);
    expect(result.stdout, contains('empty `catch (_) {}`'));
  });

  test('accepts a catch that explains itself', () async {
    writeLib('ok.dart', '''
void f() {
  try {
    g();
  } catch (_) {
    // Cleanup must not mask the original failure.
  }
}
''');
    final result = await runChecker();
    expect(result.exitCode, 0, reason: '${result.stdout}');
  });

  test('rejects a reintroduced SessionEvent vocabulary', () async {
    writeLib('session_event.dart', 'sealed class SessionEvent {}\n');
    final result = await runChecker();
    expect(result.exitCode, 1);
    expect(result.stdout, contains('session-event vocabulary is forbidden'));
  });

  test('rejects a hand-rolled glue home path', () async {
    writeLib('paths.dart', '''
String glueHome(Map<String, String> env) {
  return '\${env['HOME']}/.glue';
}
''');
    final result = await runChecker();
    expect(result.exitCode, 1);
    expect(result.stdout, contains('resolveGlueDir'));
  });

  test('rejects a hand-rolled tmp+rename outside the allowlist', () async {
    writeLib('write.dart', '''
void save(String path, String body) {
  final tmp = File('\$path.tmp');
  tmp.writeAsStringSync(body);
}
''');
    final result = await runChecker();
    expect(result.exitCode, 1);
    expect(result.stdout, contains('atomicWrite'));
  });

  test('rejects an unbudgeted file over the line limit', () async {
    writeLib('huge.dart', List.filled(801, '// padding').join('\n'));
    final result = await runChecker();
    expect(result.exitCode, 1);
    expect(result.stdout, contains('has no budget entry'));
  });
}
