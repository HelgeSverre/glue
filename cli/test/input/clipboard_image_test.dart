import 'dart:io';

import 'package:glue/src/input/clipboard_image.dart';
import 'package:test/test.dart';

void main() {
  const samplePng = <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2];

  group('readClipboardImage', () {
    test('reads PNG bytes from pngpaste when available on macOS', () async {
      final invocations = <(String, List<String>)>[];
      final result = await readClipboardImage(
        operatingSystem: 'macos',
        runner: (exe, args) async {
          invocations.add((exe, args));
          if (exe == 'pngpaste') {
            return ProcessResult(1, 0, samplePng, '');
          }
          fail('osascript should not run when pngpaste succeeds');
        },
      );

      expect(invocations, [
        ('pngpaste', const ['-']),
      ]);
      expect(result, isNotNull);
      expect(result!.label, 'clipboard.png');
      expect(result.bytes, samplePng.length);
      expect(result.part.mimeType, 'image/png');
      expect(result.part.bytes, samplePng);
    });

    test(
      'falls back to osascript when pngpaste is missing and deletes temp dir',
      () async {
        String? observedTempDir;
        final result = await readClipboardImage(
          operatingSystem: 'macos',
          runner: (exe, args) async {
            if (exe == 'pngpaste') {
              throw const ProcessException('pngpaste', ['-'], 'No such file');
            }
            expect(exe, 'osascript');
            expect(args.length, 4);
            expect(args[0], '-e');
            expect(args[1], contains('«class PNGf»'));
            expect(args[1], contains('TIFF picture'));
            final outFile = File(args[2]);
            observedTempDir = outFile.parent.path;
            outFile.writeAsBytesSync(samplePng);
            return ProcessResult(2, 0, 'png\n', '');
          },
        );

        expect(result, isNotNull);
        expect(result!.part.bytes, samplePng);
        expect(result.part.mimeType, 'image/png');
        expect(result.bytes, samplePng.length);
        expect(observedTempDir, isNotNull);
        expect(
          Directory(observedTempDir!).existsSync(),
          isFalse,
          reason: 'temp clipboard directory must be cleaned up in finally',
        );
      },
    );

    test(
      'returns null when clipboard has no image and cleans up temp dir',
      () async {
        String? observedTempDir;
        final result = await readClipboardImage(
          operatingSystem: 'macos',
          runner: (exe, args) async {
            if (exe == 'pngpaste') {
              return ProcessResult(1, 1, <int>[], 'no image data');
            }
            observedTempDir = File(args[2]).parent.path;
            return ProcessResult(2, 1, '', 'Can\'t get clipboard as TIFF');
          },
        );

        expect(result, isNull);
        expect(observedTempDir, isNotNull);
        expect(Directory(observedTempDir!).existsSync(), isFalse);
      },
    );

    test(
      'returns null on empty pngpaste output and osascript failure',
      () async {
        final result = await readClipboardImage(
          operatingSystem: 'macos',
          runner: (exe, args) async {
            if (exe == 'pngpaste') {
              return ProcessResult(1, 0, <int>[], '');
            }
            return ProcessResult(2, 1, '', 'no image');
          },
        );

        expect(result, isNull);
      },
    );

    test(
      'returns null without spawning processes on non-macOS platforms',
      () async {
        var called = false;
        for (final os in const ['linux', 'windows']) {
          final result = await readClipboardImage(
            operatingSystem: os,
            runner: (exe, args) async {
              called = true;
              return ProcessResult(1, 0, samplePng, '');
            },
          );
          expect(result, isNull);
        }
        expect(called, isFalse);
      },
    );
  });
}
