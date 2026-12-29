import 'dart:io';

import 'package:glue/glue.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmpDir;
  late EditFileTool tool;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('edit_file_test_');
    tool = EditFileTool(LocalWorkspace(WorkspaceMapping.host('/')));
  });

  tearDown(() {
    tmpDir.deleteSync(recursive: true);
  });

  File writeFile(String name, String content) {
    final f = File('${tmpDir.path}/$name');
    f.writeAsStringSync(content);
    return f;
  }

  test('replaces single-line match', () async {
    final f = writeFile('a.dart', 'int x = 1;\nint y = 2;\n');
    final result = (await tool.execute({
      'path': f.path,
      'old_string': 'int x = 1;',
      'new_string': 'int x = 42;',
    })).content;
    expect(result, contains('Applied edit'));
    expect(f.readAsStringSync(), 'int x = 42;\nint y = 2;\n');
  });

  test('replaces multi-line match', () async {
    final f = writeFile('b.dart', 'void foo() {\n  print("hello");\n}\n');
    final result = (await tool.execute({
      'path': f.path,
      'old_string': 'void foo() {\n  print("hello");\n}',
      'new_string': 'void foo() {\n  print("world");\n  return;\n}',
    })).content;
    expect(result, contains('Applied edit'));
    expect(
      f.readAsStringSync(),
      'void foo() {\n  print("world");\n  return;\n}\n',
    );
  });

  test('errors when old_string not found', () async {
    final f = writeFile('c.dart', 'int x = 1;\n');
    final result = (await tool.execute({
      'path': f.path,
      'old_string': 'int y = 2;',
      'new_string': 'int y = 3;',
    })).content;
    expect(result, contains('not found'));
  });

  test('errors when old_string is ambiguous', () async {
    final f = writeFile('d.dart', 'foo();\nbar();\nfoo();\n');
    final result = (await tool.execute({
      'path': f.path,
      'old_string': 'foo();',
      'new_string': 'baz();',
    })).content;
    expect(result, contains('multiple'));
  });

  test('creates file when old_string is empty', () async {
    final path = '${tmpDir.path}/new_file.dart';
    final result = (await tool.execute({
      'path': path,
      'old_string': '',
      'new_string': 'void main() {}\n',
    })).content;
    expect(result, contains('Created'));
    expect(File(path).readAsStringSync(), 'void main() {}\n');
  });

  test('deletes content when new_string is empty', () async {
    final f = writeFile('e.dart', 'line1\nline2\nline3\n');
    final result = (await tool.execute({
      'path': f.path,
      'old_string': 'line2\n',
      'new_string': '',
    })).content;
    expect(result, contains('Applied edit'));
    expect(f.readAsStringSync(), 'line1\nline3\n');
  });

  test('errors when file not found and old_string non-empty', () async {
    final result = (await tool.execute({
      'path': '${tmpDir.path}/nope.dart',
      'old_string': 'hello',
      'new_string': 'world',
    })).content;
    expect(result, contains('not found'));
  });

  test('errors on missing path', () async {
    final result = (await tool.execute({'old_string': 'a', 'new_string': 'b'}))
        .content;
    expect(result, contains('Error'));
  });

  test('handles whitespace-only old_string for insert at beginning', () async {
    final f = writeFile('f.dart', 'content\n');
    final result = (await tool.execute({
      'path': f.path,
      'old_string': '',
      'new_string': '// header\n',
    })).content;
    expect(result, contains('Created'));
  });

  group('replace_all', () {
    test('replaces every occurrence and reports replacement count', () async {
      final f = writeFile('all.dart', 'foo();\nbar();\nfoo();\nfoo();\n');
      final res = await tool.execute({
        'path': f.path,
        'old_string': 'foo();',
        'new_string': 'baz();',
        'replace_all': true,
      });

      expect(res.success, isTrue);
      expect(res.content, contains('3 occurrence(s)'));
      expect(res.metadata['edit_count'], 3);
      expect(res.metadata['replace_all'], isTrue);
      expect(f.readAsStringSync(), 'baz();\nbar();\nbaz();\nbaz();\n');
      final diff = res.metadata['diff'] as Map<String, dynamic>;
      expect(diff['old_text'], 'foo();\nbar();\nfoo();\nfoo();\n');
      expect(diff['new_text'], 'baz();\nbar();\nbaz();\nbaz();\n');
    });
  });

  group('atomic multi-edit (edits[])', () {
    test(
      'applies multiple non-overlapping edits atomically with full diff',
      () async {
        const original =
            'const a = 1;\nconst b = 2;\nconst c = 3;\nconst d = 4;\n';
        final f = writeFile('multi.dart', original);

        // Deliberately provide edits out of file order to verify descending apply.
        final res = await tool.execute({
          'path': f.path,
          'edits': [
            {'old_string': 'const d = 4;', 'new_string': 'const d = 40;'},
            {
              'old_string': 'const a = 1;',
              'new_string': 'const a = 10;\n// note',
            },
            {'old_string': 'const b = 2;\n', 'new_string': ''},
          ],
        });

        const expected =
            'const a = 10;\n// note\nconst c = 3;\nconst d = 40;\n';
        expect(res.success, isTrue);
        expect(res.content, contains('Applied 3 edits'));
        expect(res.metadata['edit_count'], 3);
        expect(res.metadata['is_new_file'], isFalse);
        expect(f.readAsStringSync(), expected);

        final diff = res.metadata['diff'] as Map<String, dynamic>;
        expect(diff['path'], f.path);
        expect(diff['old_text'], original);
        expect(diff['new_text'], expected);
      },
    );

    test('rejects overlapping edit spans and writes nothing', () async {
      const original = 'alpha beta gamma\n';
      final f = writeFile('overlap.dart', original);

      final res = await tool.execute({
        'path': f.path,
        'edits': [
          {'old_string': 'alpha beta', 'new_string': 'X'},
          {'old_string': 'beta gamma', 'new_string': 'Y'},
        ],
      });

      expect(res.success, isFalse);
      expect(res.content, contains('overlaps'));
      expect(res.content, contains('edits[1]'));
      expect(res.content, contains('edits[0]'));
      expect(f.readAsStringSync(), original);
    });

    test(
      'partial failure writes nothing and lists every failing edit index',
      () async {
        const original = 'one\ntwo\nrepeat\nrepeat\nthree\n';
        final f = writeFile('partial.dart', original);

        final res = await tool.execute({
          'path': f.path,
          'edits': [
            {'old_string': 'one', 'new_string': 'ONE'}, // valid
            {'old_string': 'missing', 'new_string': 'X'}, // fails: not found
            {'old_string': 'repeat', 'new_string': 'R'}, // fails: multiple
            {'old_string': '', 'new_string': 'Z'}, // fails: empty
          ],
        });

        expect(res.success, isFalse);
        expect(res.content, contains('3 edit(s) failed'));
        expect(res.content, contains('edits[1]'));
        expect(res.content, contains('edits[2]'));
        expect(res.content, contains('edits[3]'));
        expect(res.content, isNot(contains('edits[0]')));
        expect(f.readAsStringSync(), original);
      },
    );

    test(
      'exposes strict JSON schema for edits[] and optional single-edit fields',
      () {
        final schema = tool.toSchema();
        final input = schema['input_schema'] as Map<String, dynamic>;
        expect(input['required'], ['path']);
        final props = input['properties'] as Map<String, dynamic>;
        expect(
          props.keys,
          containsAll([
            'path',
            'old_string',
            'new_string',
            'replace_all',
            'edits',
          ]),
        );
        final editsProp = props['edits'] as Map<String, dynamic>;
        expect(editsProp['type'], 'array');
        final items = editsProp['items'] as Map<String, dynamic>;
        expect(items['type'], 'object');
        expect(items['required'], ['old_string', 'new_string']);
      },
    );
  });
}
