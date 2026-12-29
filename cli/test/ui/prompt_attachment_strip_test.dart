import 'dart:io';

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/rendering/terminal_graphics.dart';
import 'package:glue/src/ui/prompt_attachment_strip.dart';
import 'package:glue/src/ui/surface_palette.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  tearDown(() {
    SurfacePalette.active = SurfacePalette.dark;
  });

  group('PromptAttachmentStrip', () {
    test('returns empty list when there are no items or width <= 0', () {
      expect(PromptAttachmentStrip.render(const [], width: 80), isEmpty);
      expect(
        PromptAttachmentStrip.render(const [
          PromptAttachmentItem(label: 'a.png', bytes: 2048),
        ], width: 0),
        isEmpty,
      );
    });

    test('renders single-row chip strip on dark and light palettes without raw reset', () {
      const items = [
        PromptAttachmentItem(
          label: 'clipboard.png',
          bytes: 49152,
          dimensionsLabel: '800×500',
        ),
      ];

      final darkLines = PromptAttachmentStrip.render(
        items,
        width: 88,
        palette: SurfacePalette.dark,
      );
      expect(darkLines, hasLength(1));
      expect(visibleLength(darkLines.single), 88);
      expect(darkLines.single, contains(SurfacePalette.dark.bgChipCode));
      expect(darkLines.single, isNot(contains('\x1b[0m')));
      final darkPlain = stripAnsi(darkLines.single);
      expect(darkPlain, contains('[1] clipboard.png 48 KB 800×500'));
      expect(darkPlain, contains('Esc remove · /paste clear'));

      final lightLines = PromptAttachmentStrip.render(
        items,
        width: 88,
        palette: SurfacePalette.light,
      );
      expect(lightLines, hasLength(1));
      expect(visibleLength(lightLines.single), 88);
      expect(lightLines.single, contains(SurfacePalette.light.bgChipCode));
      expect(lightLines.single, isNot(contains('\x1b[0m')));
    });

    test('uses @ref hint when only inline prompt refs are pinned', () {
      final lines = PromptAttachmentStrip.render(const [
        PromptAttachmentItem(
          label: 'diagram.png',
          bytes: 12288,
          isFromPromptRef: true,
        ),
      ], width: 80);
      expect(lines, hasLength(1));
      final plain = stripAnsi(lines.single);
      expect(plain, contains('diagram.png 12 KB @ref'));
      expect(plain, contains('@ref · sends on Enter'));
    });

    test('overflows cleanly with +N more when chips exceed width', () {
      final items = List.generate(
        5,
        (i) => PromptAttachmentItem(
          label: 'screenshot_${i + 1}.png',
          bytes: 20480,
        ),
      );
      final lines = PromptAttachmentStrip.render(items, width: 72);
      expect(lines, hasLength(1));
      expect(visibleLength(lines.single), 72);
      expect(stripAnsi(lines.single), contains('more'));
    });

    test(
      'renders 2-row thumbnail tray when Kitty placeholders are present',
      () {
        final thumbRows = KittyPlaceholderGraphics.buildPlaceholderLines(
          imageId: 7,
          placementId: 1,
          cols: 6,
          rows: 2,
          indent: '',
        );
        final items = [
          PromptAttachmentItem(
            label: 'clipboard.png',
            bytes: 65536,
            dimensionsLabel: '1280×720',
            thumbnailRows: thumbRows,
          ),
          const PromptAttachmentItem(
            label: 'ref.jpg',
            bytes: 10240,
            isFromPromptRef: true,
          ),
        ];

        final lines = PromptAttachmentStrip.render(items, width: 100);
        expect(lines, hasLength(2));
        expect(visibleLength(lines[0]), 100);
        expect(visibleLength(lines[1]), 100);
        expect(lines[0], contains(KittyPlaceholderGraphics.placeholderChar));
        expect(lines[1], contains(KittyPlaceholderGraphics.placeholderChar));
        expect(stripAnsi(lines[0]), contains('[1] clipboard.png'));
        expect(stripAnsi(lines[1]), contains('64 KB · 1280×720'));
        expect(stripAnsi(lines[0]), contains('[2] ref.jpg'));
        expect(stripAnsi(lines[1]), contains('10 KB · @ref'));
        expect(stripAnsi(lines[0]), contains('Esc remove · /paste clear'));

        // Narrow width falls back to compact 1-row chip strip.
        final narrow = PromptAttachmentStrip.render(items, width: 40);
        expect(narrow, hasLength(1));
        expect(visibleLength(narrow.single), 40);
      },
    );
  });

  group('discoverInlineImageRefs', () {
    late Directory tmpDir;

    setUp(() {
      tmpDir = Directory.systemTemp.createTempSync('prompt_attach_refs_');
    });

    tearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    test('detects valid @image refs, quoted paths, deduplicates, and ignores non-images', () {
      File(p.join(tmpDir.path, 'shot.png'))
          .writeAsBytesSync(List.filled(2048, 1));
      File(p.join(tmpDir.path, 'my photo.jpg'))
          .writeAsBytesSync(List.filled(4096, 2));
      File(p.join(tmpDir.path, 'code.dart'))
          .writeAsStringSync('void main() {}');
      File(p.join(tmpDir.path, 'empty.png')).writeAsBytesSync(const []);

      final refs = discoverInlineImageRefs(
        'check @shot.png, @"my photo.jpg" @shot.png @missing.png @code.dart @empty.png',
        cwd: tmpDir.path,
      );

      expect(refs, hasLength(2));
      expect(refs[0].label, 'shot.png');
      expect(refs[0].bytes, 2048);
      expect(refs[1].label, 'my photo.jpg');
      expect(refs[1].bytes, 4096);
    });
  });
}
