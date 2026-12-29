import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

class _InMemoryWorkspace implements Workspace {
  final Map<String, List<WorkspaceEntry>> dirs;
  final Set<String> throwingDirs;

  _InMemoryWorkspace(this.dirs, {this.throwingDirs = const {}});

  @override
  WorkspaceMapping get mapping => WorkspaceMapping.host('/workspace');

  @override
  Future<bool> isDirectory(String path) async => dirs.containsKey(path);

  @override
  Future<List<WorkspaceEntry>> list(String path) async {
    if (throwingDirs.contains(path)) {
      throw WorkspaceAccessError('permission denied', path);
    }
    return dirs[path] ?? const [];
  }

  @override
  Future<bool> exists(String path) => throw UnimplementedError();

  @override
  Future<List<int>> readFileAsBytes(String path) => throw UnimplementedError();

  @override
  Future<String> readFileAsString(String path) => throw UnimplementedError();

  @override
  Future<int> sizeOf(String path) => throw UnimplementedError();

  @override
  Future<void> writeFileAsBytes(String path, List<int> bytes) =>
      throw UnimplementedError();

  @override
  Future<void> writeFileAsString(String path, String content) =>
      throw UnimplementedError();
}

void main() {
  late Directory tmpDir;
  late GlobTool tool;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('glob_tool_test_');
    tool = GlobTool(LocalWorkspace(WorkspaceMapping.host('/')));
  });

  tearDown(() {
    tmpDir.deleteSync(recursive: true);
  });

  void touch(String relPath) {
    final f = File('${tmpDir.path}/$relPath');
    f.parent.createSync(recursive: true);
    f.writeAsStringSync('// $relPath\n');
  }

  group('GlobTool', () {
    test('has safe trust and expected schema', () {
      expect(tool.name, 'glob');
      expect(tool.trust, ToolTrust.safe);
      expect(tool.isMutating, isFalse);
      final schema = tool.toSchema();
      final input = schema['input_schema'] as Map<String, dynamic>;
      expect(input['required'], ['pattern']);
      expect(
        (input['properties'] as Map<String, dynamic>).keys,
        containsAll(['pattern', 'path', 'max_results']),
      );
    });

    test(
      'matches **/*.dart across root and nested directories, sorted',
      () async {
        touch('main.dart');
        touch('README.md');
        touch('lib/z.dart');
        touch('lib/a.dart');
        touch('lib/src/deep/b.dart');
        touch('lib/src/deep/b.txt');

        final res = await tool.execute({
          'pattern': '**/*.dart',
          'path': tmpDir.path,
        });

        expect(res.success, isTrue);
        expect(res.metadata['match_count'], 4);
        expect(res.metadata['shown_count'], 4);
        expect(res.metadata['truncated'], isFalse);
        expect(res.content.split('\n'), [
          '${tmpDir.path}/lib/a.dart',
          '${tmpDir.path}/lib/src/deep/b.dart',
          '${tmpDir.path}/lib/z.dart',
          '${tmpDir.path}/main.dart',
        ]);
      },
    );

    test(
      'matches single * within one segment and ? for single non-slash char',
      () async {
        touch('a.dart');
        touch('ab.dart');
        touch('abc.dart');
        touch('sub/x.dart');

        final starRes = await tool.execute({
          'pattern': '*.dart',
          'path': tmpDir.path,
        });
        expect(starRes.metadata['match_count'], 3);
        expect(starRes.content, isNot(contains('sub/x.dart')));

        final qRes = await tool.execute({
          'pattern': 'a?c.dart',
          'path': tmpDir.path,
        });
        expect(qRes.metadata['match_count'], 1);
        expect(qRes.content, '${tmpDir.path}/abc.dart');
      },
    );

    test('supports {a,b} brace alternation including nested braces', () async {
      touch('pubspec.yaml');
      touch('lib/app.dart');
      touch('test/app_test.dart');
      touch('docs/guide.md');
      touch('native/a.c');
      touch('native/a.hpp');
      touch('native/a.hxx');
      touch('native/a.txt');

      final extRes = await tool.execute({
        'pattern': '**/*.{dart,yaml}',
        'path': tmpDir.path,
      });
      expect(extRes.metadata['match_count'], 3);
      expect(extRes.content, contains('pubspec.yaml'));
      expect(extRes.content, contains('lib/app.dart'));
      expect(extRes.content, contains('test/app_test.dart'));
      expect(extRes.content, isNot(contains('guide.md')));

      final dirRes = await tool.execute({
        'pattern': '{lib,docs}/*',
        'path': tmpDir.path,
      });
      expect(dirRes.metadata['match_count'], 2);
      expect(dirRes.content, contains('lib/app.dart'));
      expect(dirRes.content, contains('docs/guide.md'));

      final nestedRes = await tool.execute({
        'pattern': 'native/*.{c,h{pp,xx}}',
        'path': tmpDir.path,
      });
      expect(nestedRes.metadata['match_count'], 3);
      expect(nestedRes.content, isNot(contains('a.txt')));
    });

    test('skips noisy dirs by default unless explicitly mentioned', () async {
      touch('src/app.dart');
      touch('.git/config');
      touch('.git/hooks/pre-commit.dart');
      touch('.dart_tool/package_config.json');
      touch('node_modules/pkg/index.js');
      touch('build/out.dart');
      touch('.next/server.js');
      touch('target/debug/app.rs');
      touch('__pycache__/mod.pyc');

      final defaultRes = await tool.execute({
        'pattern': '**/*',
        'path': tmpDir.path,
      });
      expect(defaultRes.success, isTrue);
      expect(defaultRes.metadata['match_count'], 1);
      expect(defaultRes.content, '${tmpDir.path}/src/app.dart');

      final explicitPattern = await tool.execute({
        'pattern': '.git/**',
        'path': tmpDir.path,
      });
      expect(explicitPattern.metadata['match_count'], 2);
      expect(explicitPattern.content, contains('.git/config'));

      final explicitPath = await tool.execute({
        'pattern': '**/*.js',
        'path': '${tmpDir.path}/node_modules',
      });
      expect(explicitPath.metadata['match_count'], 1);
      expect(explicitPath.content, contains('node_modules/pkg/index.js'));
    });

    test(
      'caps results at max_results with truncation footer and metadata',
      () async {
        for (var i = 0; i < 8; i++) {
          touch('file_$i.dart');
        }

        final res = await tool.execute({
          'pattern': '*.dart',
          'path': tmpDir.path,
          'max_results': 3,
        });

        expect(res.success, isTrue);
        expect(res.metadata['match_count'], 8);
        expect(res.metadata['shown_count'], 3);
        expect(res.metadata['truncated'], isTrue);
        expect(res.content, contains('file_0.dart'));
        expect(res.content, contains('file_2.dart'));
        expect(res.content, isNot(contains('file_3.dart')));
        expect(res.content, contains('(+5 more files'));
      },
    );

    test(
      'handles non-existent base dir, missing pattern, and zero matches',
      () async {
        final missingDir = await tool.execute({
          'pattern': '**/*.dart',
          'path': '${tmpDir.path}/does_not_exist',
        });
        expect(missingDir.success, isFalse);
        expect(missingDir.content, contains('directory not found'));

        final noPattern = await tool.execute({'path': tmpDir.path});
        expect(noPattern.success, isFalse);
        expect(noPattern.content, contains('no pattern'));

        touch('a.txt');
        final noHits = await tool.execute({
          'pattern': '**/*.rs',
          'path': tmpDir.path,
        });
        expect(noHits.success, isTrue);
        expect(noHits.metadata['match_count'], 0);
        expect(noHits.metadata['truncated'], isFalse);
        expect(noHits.content, contains('No files matched'));
      },
    );

    test(
      'walks custom Workspace cleanly and skips unreadable subdirectories',
      () async {
        final ws = _InMemoryWorkspace(
          {
            '.': [
              WorkspaceEntry(path: './lib', isDirectory: true),
              WorkspaceEntry(path: './restricted', isDirectory: true),
              WorkspaceEntry(path: './README.md', isDirectory: false),
            ],
            './lib': [
              WorkspaceEntry(path: './lib/core.dart', isDirectory: false),
            ],
            './restricted': const [],
          },
          throwingDirs: const {'./restricted'},
        );
        final mockTool = GlobTool(ws);
        final res = await mockTool.execute({'pattern': '**/*.dart'});

        expect(res.success, isTrue);
        // Dot base dir returns clean relative path without leading `./`.
        expect(res.content, 'lib/core.dart');
        expect(res.metadata['match_count'], 1);
      },
    );
  });
}
