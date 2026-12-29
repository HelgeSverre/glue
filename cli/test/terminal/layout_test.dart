import 'package:glue/src/terminal/layout.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:test/test.dart';

class _FakeTerminal extends Terminal {
  _FakeTerminal({required this.columns, required this.rows});

  @override
  final int columns;

  @override
  final int rows;

  final List<String> ops = [];

  @override
  void moveTo(int row, int col) => ops.add('move:$row,$col');

  @override
  void clearLine() => ops.add('clearLine');

  @override
  void write(String text) => ops.add('write:$text');

  @override
  void setScrollRegion(int top, int bottom) => ops.add('scroll:$top,$bottom');
}

void main() {
  group('Layout (B2 footer & floating overlay)', () {
    test('places hairline, input prompt, and status footer at bottom', () {
      final term = _FakeTerminal(columns: 80, rows: 30);
      final layout = Layout(term);

      expect(layout.statusRow, 30);
      expect(layout.inputBottom, 29);
      expect(layout.inputTop, 29);
      expect(layout.dividerRow, 28);
      expect(layout.outputTop, 1);
      expect(layout.outputBottom, 27);
      expect(layout.outputHeight, 27);
    });

    test(
      'overlay floats on top of output zone without shifting outputBottom',
      () {
        final term = _FakeTerminal(columns: 80, rows: 30);
        final layout = Layout(term);

        final initialBottom = layout.outputBottom;
        final initialHeight = layout.outputHeight;

        layout.setOverlayHeight(6);

        // Output zone must NOT shrink or shift upward when an overlay opens.
        expect(layout.outputBottom, initialBottom);
        expect(layout.outputHeight, initialHeight);

        // Overlay floats directly above the hairline divider (rows 22..27).
        expect(layout.overlayBottom, layout.dividerRow - 1);
        expect(layout.overlayTop, layout.overlayBottom - 5);
        expect(layout.overlayTop, 22);
        expect(layout.overlayBottom, 27);

        // Dismissing restores overlay cleanly without moving outputBottom.
        layout.setOverlayHeight(0);
        expect(layout.outputBottom, initialBottom);
        expect(layout.overlayTop, layout.dividerRow);
      },
    );

    test('paintOverlay paints a top hairline and rows over outputLeft..outputRight', () {
      final term = _FakeTerminal(columns: 40, rows: 20);
      final layout = Layout(term)..setOverlayHeight(2);
      term.ops.clear();

      layout.paintOverlay(['/model', '/compact']);

      // Hairline sits one row above overlayTop (row 15 for rows=20 -> divider=18, overlay=16..17).
      expect(term.ops, contains('move:15,1'));
      expect(term.ops, contains('move:16,1'));
      expect(term.ops, contains('move:17,1'));
      // Must not call clearLine() so side-docked panels stay intact.
      expect(term.ops, isNot(contains('clearLine')));
    });

    test(
      'multiline input shifts dividerRow and outputBottom upward cleanly',
      () {
        final term = _FakeTerminal(columns: 80, rows: 30);
        final layout = Layout(term)..setInputHeight(3);

        expect(layout.statusRow, 30);
        expect(layout.inputBottom, 29);
        expect(layout.inputTop, 27);
        expect(layout.dividerRow, 26);
        expect(layout.outputBottom, 25);
      },
    );

    test('skips redundant DECSTBM scroll-region writes when unchanged', () {
      final term = _FakeTerminal(columns: 80, rows: 30);
      final layout = Layout(term);

      layout.apply();
      expect(term.ops.where((o) => o.startsWith('scroll:')), hasLength(1));

      // Repeated no-op apply / applyDockGutters / setInputHeight must NOT
      // re-emit DECSTBM (which homes the cursor to 1,1 and causes flicker).
      layout.apply();
      layout.applyDockGutters();
      layout.setInputHeight(1);
      expect(term.ops.where((o) => o.startsWith('scroll:')), hasLength(1));

      // Changing input height emits exactly one new scroll region update.
      layout.setInputHeight(2);
      expect(term.ops.where((o) => o.startsWith('scroll:')), hasLength(2));

      // force: true always re-emits (e.g. after resize / alt-panel exit).
      layout.apply(force: true);
      expect(term.ops.where((o) => o.startsWith('scroll:')), hasLength(3));
    });

    test(
      'pinned attachment strip sits between dividerRow and inputTop cleanly',
      () {
        final term = _FakeTerminal(columns: 80, rows: 30);
        final layout = Layout(term);

        expect(layout.attachmentHeight, 0);
        expect(layout.attachmentTop, layout.inputTop);

        layout.setAttachmentHeight(2);
        expect(layout.attachmentHeight, 2);
        expect(layout.statusRow, 30);
        expect(layout.inputTop, 29);
        expect(layout.attachmentTop, 27);
        expect(layout.dividerRow, 26);
        expect(layout.outputBottom, 25);

        term.ops.clear();
        layout.paintInput(
          ' ❯ ',
          const ['hello'],
          0,
          5,
          attachmentLines: const ['row-0', 'row-1'],
        );
        // Divider at row 26, attachments at rows 27..28, prompt at row 29.
        expect(term.ops, contains('move:26,1'));
        expect(term.ops, contains('move:27,1'));
        expect(term.ops, contains('move:28,1'));
        expect(term.ops, contains('move:29,1'));
        // Attachment height did not change from 2, so no redundant DECSTBM.
        expect(term.ops.where((o) => o.startsWith('scroll:')), isEmpty);

        // Clearing attachments restores original dividerRow and outputBottom.
        layout.setAttachmentHeight(0);
        expect(layout.dividerRow, 28);
        expect(layout.outputBottom, 27);
      },
    );
  });

  group('Terminal.frame synchronized output', () {
    test('batches writes into a single DEC-2026 atomic flush', () {
      final writes = <String>[];
      final term = _BufferingTestTerminal(writes);

      term.frame(() {
        term.hideCursor();
        term.moveTo(1, 1);
        term.write('hello');
        term.showCursor();
      });

      expect(writes, hasLength(1));
      expect(writes.single, startsWith('\x1b[?2026h'));
      expect(writes.single, endsWith('\x1b[?2026l'));
      expect(writes.single, contains('\x1b[?25l'));
      expect(writes.single, contains('hello'));
      expect(writes.single, contains('\x1b[?25h'));
    });

    test('flushes closing DEC-2026 marker even when paint throws', () {
      final writes = <String>[];
      final term = _BufferingTestTerminal(writes);

      expect(
        () => term.frame(() {
          term.write('partial');
          throw StateError('boom');
        }),
        throwsStateError,
      );

      expect(writes, hasLength(1));
      expect(writes.single, '\x1b[?2026hpartial\x1b[?2026l');
    });
  });
}

class _BufferingTestTerminal extends Terminal {
  _BufferingTestTerminal(this.writes);
  final List<String> writes;

  @override
  void writeRaw(String s) => writes.add(s);
}
