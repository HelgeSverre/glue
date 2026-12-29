import 'package:glue/src/app/transcript_model.dart';
import 'package:glue/src/app/transcript_selection.dart';
import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:test/test.dart';

/// Builds a model with two one-line blocks plus a tagged block, painted into
/// a viewport that is tall enough to show everything.
///
/// Layout (1-indexed rows):
///   1  alpha
///   2  (separator)
///   3  beta
///   4  (separator)
///   5  group
///   6  (separator)
///   7  (trailing spacer)
TranscriptModel buildModel({int top = 1, int bottom = 20}) {
  final model = TranscriptModel()
    ..beginFrame()
    ..addBlock(blockId: 'a', renderedAnsi: 'alpha')
    ..addBlock(blockId: 'b', renderedAnsi: 'beta')
    ..addBlock(blockId: 'g', renderedAnsi: 'group', tag: 'the-group')
    ..addSpacer()
    ..endFrame(TranscriptViewport(top: top, bottom: bottom, left: 1));
  return model;
}

void main() {
  group('frame construction', () {
    test('lays out block lines plus a separator per block', () {
      final model = buildModel();
      expect(model.ansiLines, ['alpha', '', 'beta', '', 'group', '', '']);
      expect(model.lineCount, 7);
      expect(model.blockOrder, ['a', 'b', 'g']);
    });

    test('multi-line blocks anchor each line to a running offset', () {
      final model = TranscriptModel()
        ..beginFrame()
        ..addBlock(blockId: 'm', renderedAnsi: 'one\ntwo')
        ..endFrame(const TranscriptViewport(top: 1, bottom: 10, left: 1));

      expect(model.positionAt(1, 1)?.plainTextOffset, 0);
      // "one\n" is four code units, so row 2 starts at offset 4.
      expect(model.positionAt(1, 2)?.plainTextOffset, 4);
    });

    test('separator rows are not selectable', () {
      final model = buildModel();
      expect(model.positionAt(1, 2), isNull);
    });

    test('unselectable rows are painted but not hit-testable', () {
      final model = TranscriptModel()
        ..beginFrame()
        ..addUnselectableRows(['modal line'])
        ..endFrame(const TranscriptViewport(top: 1, bottom: 10, left: 1));
      expect(model.ansiLines, ['modal line']);
      expect(model.positionAt(1, 1), isNull);
    });
  });

  group('hit testing', () {
    test('maps a cell to a block-relative offset', () {
      final model = buildModel();
      final pos = model.positionAt(3, 1)!;
      expect(pos.blockId, 'a');
      expect(pos.plainTextOffset, 2);
    });

    test('clamps columns past the end of the line', () {
      final model = buildModel();
      final pos = model.positionAt(999, 1)!;
      expect(pos.blockId, 'a');
      expect(pos.plainTextOffset, 5);
    });

    test('respects the viewport left edge', () {
      final model = TranscriptModel()
        ..beginFrame()
        ..addBlock(blockId: 'a', renderedAnsi: 'abc')
        ..endFrame(const TranscriptViewport(top: 1, bottom: 10, left: 5));
      // Column 5 is the first paintable column → offset 0.
      expect(model.positionAt(5, 1)!.plainTextOffset, 0);
      expect(model.positionAt(7, 1)!.plainTextOffset, 2);
    });

    test('counts wide glyphs as two cells', () {
      final model = TranscriptModel()
        ..beginFrame()
        ..addBlock(blockId: 'a', renderedAnsi: '日本x')
        ..endFrame(const TranscriptViewport(top: 1, bottom: 10, left: 1));
      expect(model.positionAt(1, 1)!.plainTextOffset, 0);
      expect(model.positionAt(3, 1)!.plainTextOffset, 1);
      expect(model.positionAt(5, 1)!.plainTextOffset, 2);
    });

    test('rows outside the viewport are not hit-testable', () {
      final model = buildModel(top: 5, bottom: 10);
      expect(model.positionAt(1, 4), isNull);
      expect(model.positionAt(1, 1), isNull);
    });

    test('tagAt returns the tag for tagged rows only', () {
      final model = buildModel();
      expect(model.tagAt(5), 'the-group');
      expect(model.tagAt(1), isNull);
      expect(model.tagAt(6), isNull); // the separator after the tagged block
    });
  });

  group('scrolling', () {
    test('scrolls back from the tail and clamps to the transcript length', () {
      final model = buildModel(top: 1, bottom: 3);
      expect(model.firstVisibleLine(), 4); // 7 lines - 3 rows
      model.scrollBy(2);
      expect(model.firstVisibleLine(), 2);
      model.scrollBy(1000);
      expect(model.firstVisibleLine(), 0);
      expect(model.scrollOffset, 4); // clamped, not 1002
    });

    test('a transcript shorter than the viewport starts at line 0', () {
      final model = buildModel(top: 1, bottom: 40);
      expect(model.firstVisibleLine(), 0);
      expect(model.positionAt(1, 1)!.blockId, 'a');
    });

    test('scrolling shifts hit-testing with the content', () {
      final model = buildModel(top: 1, bottom: 3);
      // Follow-tail: 7 lines in a 3-row viewport starts at line 4 ("group").
      expect(model.positionAt(1, 1)!.blockId, 'g');
      model.scrollBy(2); // first visible line is now 2 ("beta")
      expect(model.positionAt(1, 1)!.blockId, 'b');
    });

    test('auto-scrolls when stickied to bottom, freezes view when scrolled up', () {
      const vp = TranscriptViewport(top: 1, bottom: 3, left: 1);
      final model = buildModel(top: 1, bottom: 3);
      expect(model.isAtBottom, isTrue);
      expect(model.firstVisibleLine(), 4);

      // Scroll up 2 lines → reading line 2 ("beta").
      model.scrollBy(2);
      expect(model.isAtBottom, isFalse);
      expect(model.firstVisibleLine(), 2);

      // New lines stream in at the bottom: total grows from 7 → 13 lines.
      model
        ..beginFrame()
        ..addBlock(blockId: 'a', renderedAnsi: 'alpha')
        ..addBlock(blockId: 'b', renderedAnsi: 'beta')
        ..addBlock(blockId: 'g', renderedAnsi: 'group')
        ..addBlock(blockId: 's1', renderedAnsi: 'stream1\nstream2\nstream3')
        ..addSpacer()
        ..endFrame(vp);

      // Must remain anchored at line 2 ("beta") — NOT pulled down by streaming!
      expect(model.firstVisibleLine(), 2);
      expect(model.positionAt(1, 1)!.blockId, 'b');

      // Scroll back down to the bottom → re-stickies to follow-tail.
      model.scrollToBottom();
      expect(model.isAtBottom, isTrue);
      expect(model.firstVisibleLine(), model.lineCount - 3);

      // Subsequent streamed lines auto-scroll with the tail again.
      model
        ..beginFrame()
        ..addBlock(blockId: 'a', renderedAnsi: 'alpha')
        ..addBlock(blockId: 'b', renderedAnsi: 'beta')
        ..addBlock(blockId: 'g', renderedAnsi: 'group')
        ..addBlock(blockId: 's1', renderedAnsi: 'stream1\nstream2\nstream3')
        ..addBlock(blockId: 's2', renderedAnsi: 'latest1\nlatest2')
        ..addSpacer()
        ..endFrame(vp);

      expect(model.isAtBottom, isTrue);
      expect(model.firstVisibleLine(), model.lineCount - 3);
    });
  });

  group('gestures', () {
    test('press outside the viewport does not repaint', () {
      final model = buildModel(top: 5, bottom: 10);
      expect(model.handlePress(1, 1), isFalse);
    });

    test('press on a selectable row starts a drag and repaints', () {
      final model = buildModel();
      expect(model.handlePress(1, 1), isTrue);
      expect(model.hasSelection, isFalse);
    });

    test('press clears an existing selection', () {
      final model = buildModel();
      model.handlePress(1, 1);
      model.handleMotion(3, 1);
      expect(model.hasSelection, isTrue);
      model.handlePress(1, 3);
      expect(model.hasSelection, isFalse);
    });

    test('motion past the threshold creates a selection', () {
      final model = buildModel();
      model.handlePress(1, 1);
      expect(model.handleMotion(3, 1), isTrue);
      expect(model.hasSelection, isTrue);
      final release = model.handleRelease(3, 1);
      expect(release, isA<TranscriptReleaseCopy>());
      // Press at column 1, release at column 3 → offsets [0, 2).
      expect(model.selectedText(), 'al');
    });

    test('motion below the threshold keeps it a click', () {
      final model = buildModel();
      model.handlePress(1, 1);
      expect(model.handleMotion(1, 1), isFalse);
      expect(model.hasSelection, isFalse);
    });

    test('release without a press is a no-op', () {
      final model = buildModel();
      expect(model.handleRelease(1, 1), isA<TranscriptReleaseNone>());
    });

    test('single click on a tagged row reports the tag', () {
      final model = buildModel();
      model.handlePress(1, 5);
      final release = model.handleRelease(1, 5);
      expect(release, isA<TranscriptReleaseToggle>());
      expect((release as TranscriptReleaseToggle).tag, 'the-group');
    });

    test('single click on an untagged row reports nothing', () {
      final model = buildModel();
      model.handlePress(1, 1);
      expect(model.handleRelease(1, 1), isA<TranscriptReleaseNone>());
    });

    test('double click selects the word under the cursor', () {
      final model = buildModel();
      // The chain only advances for clicks in the *same* cell.
      for (var i = 0; i < 1; i++) {
        model.handlePress(3, 1);
        model.handleRelease(3, 1);
      }
      model.handlePress(3, 1);
      final release = model.handleRelease(3, 1);
      expect(release, isA<TranscriptReleaseCopy>());
      expect(model.selectedText(), 'alpha');
    });

    test('triple click selects the whole line', () {
      final model = buildModel();
      for (var i = 0; i < 3; i++) {
        model.handlePress(3, 1);
        if (i < 2) {
          model.handleRelease(3, 1);
        }
      }
      expect(model.handleRelease(3, 1), isA<TranscriptReleaseCopy>());
      expect(model.selectedText(), 'alpha');
    });

    test('a drag resets the click chain', () {
      final model = buildModel();
      model.handlePress(1, 1);
      model.handleRelease(1, 1); // click 1
      model.handlePress(1, 1);
      model.handleMotion(6, 1); // real drag
      model.handleRelease(6, 1);
      // The next click must start a new chain, so it is not a double click.
      model.handlePress(1, 1);
      expect(model.handleRelease(1, 1), isA<TranscriptReleaseNone>());
    });

    test('cancelDrag aborts an in-progress drag', () {
      final model = buildModel();
      model.handlePress(1, 1);
      model.handleMotion(6, 1);
      model.cancelDrag();
      expect(model.hasDrag, isFalse);
    });
  });

  group('selectedText', () {
    test('spans blocks and joins with newlines', () {
      final model = buildModel();
      model.handlePress(3, 1); // "alpha" column 3
      model.handleMotion(3, 3); // "beta" column 3
      model.handleRelease(3, 3);
      // "alpha" from offset 2 to the end, then "beta" up to offset 2.
      expect(model.selectedText(), 'pha\nbe');
    });

    test('is empty when nothing is selected', () {
      expect(buildModel().selectedText(), '');
    });

    test('trims trailing whitespace from the last line', () {
      final model = TranscriptModel()
        ..beginFrame()
        ..addBlock(blockId: 'a', renderedAnsi: 'x   ')
        ..endFrame(const TranscriptViewport(top: 1, bottom: 10, left: 1));
      model.handlePress(1, 1);
      model.handleMotion(4, 1);
      model.handleRelease(4, 1);
      expect(model.selectedText(), 'x');
    });
  });

  group('highlighting', () {
    test('wraps the selected cells of the visible slice', () {
      final model = buildModel();
      model.handlePress(1, 1);
      model.handleMotion(3, 1);
      model.handleRelease(3, 1);

      final visible = List<String>.from(model.ansiLines);
      model.applyHighlight(visible, 0);
      expect(visible[0], applySelectionHighlight('alpha', 0, 2));
      expect(visible[2], 'beta');
    });

    test('selection is dropped when its block is evicted', () {
      final model = buildModel();
      model.handlePress(1, 1);
      model.handleMotion(3, 3);
      model.handleRelease(3, 3);

      // A new frame no longer contains block "a" (transcript eviction).
      model
        ..beginFrame()
        ..addBlock(blockId: 'b', renderedAnsi: 'beta')
        ..endFrame(const TranscriptViewport(top: 1, bottom: 10, left: 1));
      model.applyHighlight(model.ansiLines, 0);
      expect(model.hasSelection, isFalse);
    });
  });

  group('streaming rebind', () {
    test('moves a sentinel-anchored selection onto the real block', () {
      final model = TranscriptModel()
        ..beginFrame()
        ..addBlock(blockId: kStreamingAssistantId, renderedAnsi: 'hello')
        ..endFrame(const TranscriptViewport(top: 1, bottom: 10, left: 1));
      model.handlePress(1, 1);
      model.handleMotion(3, 1);
      model.handleRelease(3, 1);

      model.rebindBlockId(kStreamingAssistantId, 'real');
      model
        ..beginFrame()
        ..addBlock(blockId: 'real', renderedAnsi: 'hello')
        ..endFrame(const TranscriptViewport(top: 1, bottom: 10, left: 1));

      expect(model.selectedText(), 'he');
    });

    test('is a no-op without a selection', () {
      final model = buildModel();
      expect(() => model.rebindBlockId('x', 'y'), returnsNormally);
      expect(model.hasSelection, isFalse);
    });
  });

  group('clearSelection', () {
    test('reports whether anything was cleared', () {
      final model = buildModel();
      expect(model.clearSelection(), isFalse);
      model.handlePress(1, 1);
      model.handleMotion(3, 1);
      expect(model.clearSelection(), isTrue);
      expect(model.hasSelection, isFalse);
    });
  });
}
