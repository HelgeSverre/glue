import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

void main() {
  late Directory tmpDir;
  late ReadFileTool tool;

  setUp(() {
    tmpDir = Directory.systemTemp.createTempSync('read_file_test_');
    tool = ReadFileTool(LocalWorkspace(WorkspaceMapping.host('/')));
  });

  tearDown(() {
    tmpDir.deleteSync(recursive: true);
  });

  File writeFile(String name, String content) {
    final f = File('${tmpDir.path}/$name');
    f.writeAsStringSync(content);
    return f;
  }

  group('ReadFileTool', () {
    test('reads small file verbatim without bounds', () async {
      final f = writeFile('small.dart', 'line 1\nline 2\nline 3\n');
      final res = await tool.execute({'path': f.path});

      expect(res.success, isTrue);
      expect(res.content, 'line 1\nline 2\nline 3\n');
      expect(res.metadata['path'], f.path);
      expect(res.metadata['line_count'], 3);
      expect(res.metadata['start_line'], 1);
      expect(res.metadata['end_line'], 3);
      expect(res.metadata['truncated'], isFalse);
      expect(res.metadata['bytes'], greaterThan(0));
    });

    test('supports numbered: true on small files without bounds', () async {
      final f = writeFile('num.txt', 'alpha\nbeta\ngamma\n');
      final res = await tool.execute({'path': f.path, 'numbered': true});

      expect(res.success, isTrue);
      expect(res.content, '1| alpha\n2| beta\n3| gamma');
      expect(res.metadata['truncated'], isFalse);
    });

    test('handles empty file gracefully', () async {
      final f = writeFile('empty.txt', '');
      final res = await tool.execute({'path': f.path});

      expect(res.success, isTrue);
      expect(res.content, '');
      expect(res.metadata['line_count'], 0);
      expect(res.metadata['start_line'], 0);
      expect(res.metadata['end_line'], 0);
      expect(res.metadata['truncated'], isFalse);

      final bounded = await tool.execute({'path': f.path, 'start_line': 1});
      expect(bounded.success, isFalse);
      expect(bounded.content, contains('exceeds file length'));
    });

    test(
      'reads explicit start_line and end_line with header and numbers',
      () async {
        final lines = [for (var i = 1; i <= 50; i++) 'row $i'];
        final f = writeFile('fifty.txt', '${lines.join('\n')}\n');

        final res = await tool.execute({
          'path': f.path,
          'start_line': 10,
          'end_line': 12,
        });

        expect(res.success, isTrue);
        expect(
          res.content,
          'Showing lines 10–12 of 50\n'
          '10| row 10\n'
          '11| row 11\n'
          '12| row 12',
        );
        expect(res.metadata['line_count'], 50);
        expect(res.metadata['start_line'], 10);
        expect(res.metadata['end_line'], 12);
        expect(res.metadata['truncated'], isFalse);
      },
    );

    test('supports numbered: false with explicit line bounds', () async {
      final f = writeFile('plain_slice.txt', 'a\nb\nc\nd\n');
      final res = await tool.execute({
        'path': f.path,
        'start_line': 2,
        'end_line': 3,
        'numbered': false,
      });

      expect(res.success, isTrue);
      expect(res.content, 'Showing lines 2–3 of 4\nb\nc');
    });

    test('clamps end_line past EOF to total lines', () async {
      final f = writeFile('short.txt', 'one\ntwo\nthree\n');
      final res = await tool.execute({
        'path': f.path,
        'start_line': 2,
        'end_line': 999,
      });

      expect(res.success, isTrue);
      expect(res.content, 'Showing lines 2–3 of 3\n2| two\n3| three');
      expect(res.metadata['start_line'], 2);
      expect(res.metadata['end_line'], 3);
      expect(res.metadata['line_count'], 3);
      expect(res.metadata['truncated'], isFalse);
    });

    test('reads from line 1 when only end_line is given', () async {
      final f = writeFile('end_only.txt', 'a\nb\nc\nd\n');
      final res = await tool.execute({'path': f.path, 'end_line': 2});

      expect(res.success, isTrue);
      expect(res.content, 'Showing lines 1–2 of 4\n1| a\n2| b');
      expect(res.metadata['start_line'], 1);
      expect(res.metadata['end_line'], 2);
      expect(res.metadata['truncated'], isFalse);
    });

    test(
      'caps large files at defaultReadMaxLines (400) when unbounded',
      () async {
        const total = 650;
        final content =
            '${[for (var i = 1; i <= total; i++) 'line $i'].join('\n')}\n';
        final f = writeFile('large.txt', content);

        final res = await tool.execute({'path': f.path});

        expect(res.success, isTrue);
        expect(defaultReadMaxLines, 400);
        expect(
          res.content,
          startsWith(
            'Showing lines 1–400 of 650 (pass start_line/end_line to read more)\n1| line 1\n',
          ),
        );
        expect(res.content, contains('400| line 400'));
        expect(res.content, isNot(contains('401| line 401')));
        expect(res.metadata['line_count'], 650);
        expect(res.metadata['start_line'], 1);
        expect(res.metadata['end_line'], 400);
        expect(res.metadata['truncated'], isTrue);
      },
    );

    test('windows start_line-only reads on large files and honors explicit end_line', () async {
      final content = '${[for (var i = 1; i <= 1000; i++) 'L$i'].join('\n')}\n';
      final f = writeFile('thousand.txt', content);

      final secondWindow = await tool.execute({
        'path': f.path,
        'start_line': 401,
      });
      expect(secondWindow.success, isTrue);
      expect(secondWindow.metadata['start_line'], 401);
      expect(secondWindow.metadata['end_line'], 800);
      expect(secondWindow.metadata['truncated'], isTrue);
      expect(
        secondWindow.content,
        startsWith(
          'Showing lines 401–800 of 1000 (pass start_line/end_line to read more)',
        ),
      );

      final tailWindow = await tool.execute({
        'path': f.path,
        'start_line': 801,
      });
      expect(tailWindow.success, isTrue);
      expect(tailWindow.metadata['start_line'], 801);
      expect(tailWindow.metadata['end_line'], 1000);
      expect(tailWindow.metadata['truncated'], isFalse);

      final wideExplicit = await tool.execute({
        'path': f.path,
        'start_line': 1,
        'end_line': 550,
      });
      expect(wideExplicit.success, isTrue);
      expect(wideExplicit.metadata['end_line'], 550);
      expect(wideExplicit.metadata['truncated'], isFalse);
      expect(wideExplicit.content, contains('550| L550'));
    });

    test('validates invalid line bounds cleanly', () async {
      final f = writeFile('bounds.txt', 'a\nb\nc\n');

      final zeroStart = await tool.execute({'path': f.path, 'start_line': 0});
      expect(zeroStart.success, isFalse);
      expect(zeroStart.content, contains('start_line must be >= 1'));

      final negEnd = await tool.execute({'path': f.path, 'end_line': -5});
      expect(negEnd.success, isFalse);
      expect(negEnd.content, contains('end_line must be >= 1'));

      final inverted = await tool.execute({
        'path': f.path,
        'start_line': 3,
        'end_line': 2,
      });
      expect(inverted.success, isFalse);
      expect(
        inverted.content,
        contains('end_line (2) must be >= start_line (3)'),
      );

      final pastEof = await tool.execute({'path': f.path, 'start_line': 4});
      expect(pastEof.success, isFalse);
      expect(pastEof.content, contains('exceeds file length (3 lines)'));

      final badType = await tool.execute({'path': f.path, 'start_line': 'ten'});
      expect(badType.success, isFalse);
      expect(badType.content, contains('must be an integer'));
    });

    test('errors cleanly on missing path or missing file', () async {
      final noPath = await tool.execute(const {});
      expect(noPath.success, isFalse);
      expect(noPath.content, contains('no path'));

      final missing = await tool.execute({'path': '${tmpDir.path}/ghost.txt'});
      expect(missing.success, isFalse);
      expect(missing.content, contains('file not found'));
    });
  });
}
