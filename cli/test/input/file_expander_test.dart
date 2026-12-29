import 'dart:io';

import 'package:glue/src/input/file_expander.dart';
import 'package:glue_core/glue_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('extractFileRefs', () {
    test('single @path token', () {
      expect(extractFileRefs('@foo.dart'), ['foo.dart']);
    });

    test('multiple tokens in one message', () {
      expect(extractFileRefs('@foo.dart and @bar.json'), [
        'foo.dart',
        'bar.json',
      ]);
    });

    test('no tokens returns empty list', () {
      expect(extractFileRefs('no file refs here'), isEmpty);
    });

    test('email addresses are not matched', () {
      expect(extractFileRefs('user@host.com'), isEmpty);
    });

    test('@token at start of input', () {
      expect(extractFileRefs('@start.dart rest'), ['start.dart']);
    });

    test('paths with subdirectories', () {
      expect(extractFileRefs('@lib/src/agent/core.dart'), [
        'lib/src/agent/core.dart',
      ]);
    });

    test('double-quoted paths with spaces', () {
      expect(extractFileRefs('@"path with spaces/file.dart"'), [
        'path with spaces/file.dart',
      ]);
    });

    test('single-quoted paths', () {
      expect(extractFileRefs("@'some/path.dart'"), ['some/path.dart']);
    });
  });

  group('expandFileRefs', () {
    late Directory tmpDir;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('file_expander_test_');
    });

    tearDown(() {
      tmpDir.deleteSync(recursive: true);
    });

    test('single file expansion', () {
      final file = File(p.join(tmpDir.path, 'hello.dart'));
      file.writeAsStringSync('void main() {}');

      final result = expandFileRefs('@hello.dart', cwd: tmpDir.path);
      expect(result, contains('[hello.dart]'));
      expect(result, contains('```dart'));
      expect(result, contains('void main() {}'));
    });

    test('expands a leading ~ in the ref to the home directory', () {
      final home =
          Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
      if (home == null || home.isEmpty) return; // no home → nothing to assert
      // Create a temp dir *inside* home so ~/<name>/f.dart resolves.
      final inHome = Directory(home).createTempSync('glue_fx_');
      addTearDown(() => inHome.deleteSync(recursive: true));
      final name = p.basename(inHome.path);
      File(p.join(inHome.path, 'f.dart')).writeAsStringSync('TILDE_OK');

      final result = expandFileRefs('@~/$name/f.dart');
      expect(result, contains('TILDE_OK'));
      expect(result, isNot(contains('[not found]')));
    });

    test('multiple file expansion', () {
      File(p.join(tmpDir.path, 'a.dart')).writeAsStringSync('aaa');
      File(p.join(tmpDir.path, 'b.json')).writeAsStringSync('bbb');

      final result = expandFileRefs('@a.dart @b.json', cwd: tmpDir.path);
      expect(result, contains('[a.dart]'));
      expect(result, contains('```dart'));
      expect(result, contains('aaa'));
      expect(result, contains('[b.json]'));
      expect(result, contains('```json'));
      expect(result, contains('bbb'));
    });

    test('missing file appends [not found]', () {
      final result = expandFileRefs('@missing.dart', cwd: tmpDir.path);
      expect(result, contains('@missing.dart [not found]'));
    });

    test('no refs returns input unchanged', () {
      const input = 'just some text';
      expect(expandFileRefs(input, cwd: tmpDir.path), input);
    });

    test('extension maps to language tag', () {
      for (final entry in {
        'test.dart': 'dart',
        'test.json': 'json',
        'test.yaml': 'yaml',
        'test.md': 'markdown',
        'test.sh': 'sh',
        'test.ts': 'typescript',
        'test.js': 'javascript',
        'test.py': 'python',
        'test.html': 'html',
        'test.css': 'css',
        'test.sql': 'sql',
        'test.rs': 'rust',
        'test.go': 'go',
      }.entries) {
        File(p.join(tmpDir.path, entry.key)).writeAsStringSync('x');
        final result = expandFileRefs('@${entry.key}', cwd: tmpDir.path);
        expect(
          result,
          contains('```${entry.value}'),
          reason: '${entry.key} should map to ${entry.value}',
        );
      }
    });

    test('unknown extension produces no language tag', () {
      File(p.join(tmpDir.path, 'data.xyz')).writeAsStringSync('x');
      final result = expandFileRefs('@data.xyz', cwd: tmpDir.path);
      expect(result, contains('```\n'));
    });

    test('file > 100KB appends [too large]', () {
      final file = File(p.join(tmpDir.path, 'big.dart'));
      file.writeAsStringSync('x' * (101 * 1024));

      final result = expandFileRefs('@big.dart', cwd: tmpDir.path);
      expect(result, contains('@big.dart [too large:'));
      expect(result, contains('KB]'));
    });

    test('email not expanded', () {
      const input = 'contact user@host.com please';
      expect(expandFileRefs(input, cwd: tmpDir.path), input);
    });

    test('file in subdirectory', () {
      final sub = Directory(p.join(tmpDir.path, 'sub'));
      sub.createSync();
      File(p.join(sub.path, 'nested.dart')).writeAsStringSync('nested');

      final result = expandFileRefs('@sub/nested.dart', cwd: tmpDir.path);
      expect(result, contains('[sub/nested.dart]'));
      expect(result, contains('nested'));
    });

    test('file containing triple backticks uses dynamic fence', () {
      final file = File(p.join(tmpDir.path, 'tricky.md'));
      file.writeAsStringSync('some\n```\ncode\n```\n');

      final result = expandFileRefs('@tricky.md', cwd: tmpDir.path);
      expect(result, contains('````'));
    });

    test('quoted path with spaces', () {
      final sub = Directory(p.join(tmpDir.path, 'my dir'));
      sub.createSync();
      File(p.join(sub.path, 'file.dart')).writeAsStringSync('spaced');

      final result = expandFileRefs('@"my dir/file.dart"', cwd: tmpDir.path);
      expect(result, contains('[my dir/file.dart]'));
      expect(result, contains('spaced'));
    });
  });

  group('expandPromptInput', () {
    late Directory tmpDir;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('prompt_expander_test_');
    });

    tearDown(() {
      tmpDir.deleteSync(recursive: true);
    });

    test('text-only prompt leaves contentParts and attachedImages empty', () {
      File(p.join(tmpDir.path, 'hello.dart')).writeAsStringSync('int x = 1;');

      final expansion = expandPromptInput(
        'check @hello.dart',
        cwd: tmpDir.path,
      );
      expect(expansion.text, contains('[hello.dart]'));
      expect(expansion.text, contains('int x = 1;'));
      expect(expansion.contentParts, isEmpty);
      expect(expansion.attachedImages, isEmpty);
      expect(expansion.hasImages, isFalse);
    });

    test('attaches binary images without UTF-8 decoding across supported extensions', () {
      // Non-UTF-8 binary header bytes to verify binary read path.
      const rawBytes = <int>[0x89, 0x50, 0x4E, 0x47, 0xFF, 0xFE, 0x00, 0x80];
      final cases = <String, String>{
        'screen.png': 'image/png',
        'PHOTO.JPG': 'image/jpeg',
        'pic.jpeg': 'image/jpeg',
        'hero.webp': 'image/webp',
        'anim.GIF': 'image/gif',
      };

      for (final entry in cases.entries) {
        File(p.join(tmpDir.path, entry.key)).writeAsBytesSync(rawBytes);
        final expansion = expandPromptInput(
          'look at @${entry.key}',
          cwd: tmpDir.path,
        );
        expect(expansion.text, 'look at [attached image: ${entry.key}]');
        expect(expansion.attachedImages, [entry.key]);
        expect(expansion.hasImages, isTrue);
        expect(expansion.contentParts, hasLength(2));
        expect(expansion.contentParts[0], isA<TextPart>());
        expect(
          (expansion.contentParts[0] as TextPart).text,
          'look at [attached image: ${entry.key}]',
        );
        final img = expansion.contentParts[1] as ImagePart;
        expect(img.mimeType, entry.value);
        expect(img.bytes, rawBytes);
      }
    });

    test('expands mixed text @file and image @file in one prompt', () {
      const pngBytes = <int>[0x89, 0x50, 0x4E, 0x47];
      File(p.join(tmpDir.path, 'app.dart')).writeAsStringSync('void run() {}');
      File(p.join(tmpDir.path, 'ui.png')).writeAsBytesSync(pngBytes);

      final expansion = expandPromptInput(
        'compare @app.dart with @ui.png',
        cwd: tmpDir.path,
      );

      expect(expansion.text, contains('[app.dart]'));
      expect(expansion.text, contains('void run() {}'));
      expect(expansion.text, contains('[attached image: ui.png]'));
      expect(expansion.attachedImages, ['ui.png']);
      expect(expansion.contentParts, hasLength(2));
      expect((expansion.contentParts[1] as ImagePart).bytes, pngBytes);
    });

    test('missing image marks [not found] without attaching contentParts', () {
      final expansion = expandPromptInput(
        'check @missing.png',
        cwd: tmpDir.path,
      );
      expect(expansion.text, 'check @missing.png [not found]');
      expect(expansion.contentParts, isEmpty);
      expect(expansion.attachedImages, isEmpty);
    });

    test('image larger than 10 MB is rejected cleanly', () {
      final big = File(p.join(tmpDir.path, 'huge.png'));
      final raf = big.openSync(mode: FileMode.write);
      try {
        raf.truncateSync(maxImageAttachmentBytes + 1);
      } finally {
        raf.closeSync();
      }

      final expansion = expandPromptInput('check @huge.png', cwd: tmpDir.path);
      expect(expansion.text, contains('@huge.png [image too large:'));
      expect(expansion.contentParts, isEmpty);
      expect(expansion.attachedImages, isEmpty);
    });

    test('merges extraImages from /paste with @image refs in order', () {
      const fileBytes = <int>[1, 2, 3];
      const pasteBytes = <int>[4, 5, 6];
      File(p.join(tmpDir.path, 'a.png')).writeAsBytesSync(fileBytes);

      final expansion = expandPromptInput(
        'compare @a.png with paste',
        cwd: tmpDir.path,
        extraImages: const [
          (
            part: ImagePart(bytes: pasteBytes, mimeType: 'image/png'),
            label: 'clipboard.png',
          ),
        ],
      );

      expect(expansion.attachedImages, ['a.png', 'clipboard.png']);
      expect(expansion.contentParts, hasLength(3));
      expect((expansion.contentParts[1] as ImagePart).bytes, fileBytes);
      expect((expansion.contentParts[2] as ImagePart).bytes, pasteBytes);
    });

    test('extraImages alone produces multimodal contentParts', () {
      const pasteBytes = <int>[9, 8, 7];
      final expansion = expandPromptInput(
        'describe this screenshot',
        cwd: tmpDir.path,
        extraImages: const [
          (
            part: ImagePart(bytes: pasteBytes, mimeType: 'image/png'),
            label: 'clipboard.png',
          ),
        ],
      );

      expect(expansion.text, 'describe this screenshot');
      expect(expansion.attachedImages, ['clipboard.png']);
      expect(expansion.contentParts, hasLength(2));
      expect(
        (expansion.contentParts[0] as TextPart).text,
        'describe this screenshot',
      );
      expect((expansion.contentParts[1] as ImagePart).bytes, pasteBytes);
    });

    test(
      'empty text with extraImages synthesizes attached image marker text',
      () {
        const pasteBytes = <int>[9, 8, 7];
        final expansion = expandPromptInput(
          '',
          cwd: tmpDir.path,
          extraImages: const [
            (
              part: ImagePart(bytes: pasteBytes, mimeType: 'image/png'),
              label: 'clipboard.png',
            ),
          ],
        );

        expect(expansion.text, '[attached image: clipboard.png]');
        expect(expansion.attachedImages, ['clipboard.png']);
        expect(expansion.contentParts, hasLength(2));
        expect(
          (expansion.contentParts[0] as TextPart).text,
          '[attached image: clipboard.png]',
        );
        expect((expansion.contentParts[1] as ImagePart).bytes, pasteBytes);
      },
    );
  });
}
