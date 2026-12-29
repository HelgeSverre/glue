/// The selectable transcript as laid out for the last painted frame.
///
/// The render loop regenerates output lines from the block list on every
/// frame (streaming text, resize, new agent events), so a mouse coordinate
/// only means something against the *last painted* layout. This class owns
/// that layout and everything that depends on it:
///
/// - the ANSI lines to paint, and their plain-text shadows,
/// - the `(blockId, offset)` anchor for every line, so a click maps to a
///   document position instead of a line number,
/// - an opaque per-line tag the surface can use for click-to-expand,
/// - the scroll offset and viewport it was painted against,
/// - the drag/click gesture state and the resulting selection.
///
/// The surface keeps only input routing (`TerminalEvent` → these methods),
/// clipboard I/O and the toast. Keeping the geometry here is what lets the
/// selection survive streaming, resize and block eviction, which is the
/// reason coordinates are block-anchored in the first place.
library;

import 'package:glue/src/app/transcript_selection.dart';
import 'package:glue/src/rendering/ansi_utils.dart';

/// The rectangle of the screen the transcript was painted into.
class TranscriptViewport {
  const TranscriptViewport({
    required this.top,
    required this.bottom,
    required this.left,
  });

  /// First paintable row (1-indexed, inclusive).
  final int top;

  /// Last paintable row (1-indexed, inclusive).
  final int bottom;

  /// First paintable column (1-indexed).
  final int left;

  int get height => bottom - top + 1;

  bool containsRow(int y) => y >= top && y <= bottom;
}

/// What the surface should do after a mouse release in the output zone.
sealed class TranscriptRelease {
  const TranscriptRelease();
}

/// Nothing to do.
class TranscriptReleaseNone extends TranscriptRelease {
  const TranscriptReleaseNone();
}

/// The release completed a selection (drag, double- or triple-click); the
/// surface should copy it.
class TranscriptReleaseCopy extends TranscriptRelease {
  const TranscriptReleaseCopy();
}

/// The release was a single click on a tagged row; the surface should
/// toggle whatever [tag] identifies.
class TranscriptReleaseToggle extends TranscriptRelease {
  const TranscriptReleaseToggle(this.tag);
  final Object tag;
}

/// The laid-out transcript plus its selection and gesture state.
class TranscriptModel {
  TranscriptModel({this.styledUnderlines = false});

  /// Whether progressive styled/colored underlines (`SGR 4:x` + `SGR 58:2`)
  /// should be forwarded to [BlockRenderer] on each frame.
  bool styledUnderlines;

  final List<String> _ansiLines = [];
  final List<String> _plainLines = [];
  final List<(String blockId, int lineStartOffset)?> _anchors = [];
  final List<Object?> _tags = [];

  final Map<String, String> _blockPlainText = {};
  final List<String> _blockOrder = [];

  TranscriptSelection? _selection;
  DragState? _dragState;
  final ClickChain _clickChain = ClickChain();

  TranscriptViewport _viewport = const TranscriptViewport(
    top: 1,
    bottom: 1,
    left: 1,
  );
  int _scrollOffset = 0;
  int _prevLineCount = 0;

  /// ANSI lines to paint, in document order.
  List<String> get ansiLines => _ansiLines;

  /// Total laid-out lines, including separators and non-selectable rows.
  int get lineCount => _ansiLines.length;

  /// Block ids in document order (used for selection ordering).
  List<String> get blockOrder => List.unmodifiable(_blockOrder);

  /// Whether a non-empty selection is currently held.
  bool get hasSelection => _selection != null && !_selection!.isEmpty;

  /// The active selection, if any.
  TranscriptSelection? get selection => _selection;

  /// Whether a mouse button is down and has crossed the drag threshold.
  bool get hasDrag => _dragState?.exceededThreshold ?? false;

  /// How far the transcript is scrolled back from the tail (`0` = sticky to
  /// the bottom, auto-scrolling as new lines stream in).
  int get scrollOffset => _scrollOffset;

  /// Whether the viewport is currently stickied to the bottom tail.
  bool get isAtBottom => _scrollOffset == 0;

  // ── Frame construction ────────────────────────────────────────────────

  /// Drops the previous frame's layout. Selection and scroll survive.
  void beginFrame() {
    _ansiLines.clear();
    _plainLines.clear();
    _anchors.clear();
    _tags.clear();
    _blockPlainText.clear();
    _blockOrder.clear();
  }

  /// Appends [renderedAnsi] as a selectable block, followed by the blank
  /// separator that visually divides blocks.
  ///
  /// [tag] is opaque to this class: the surface gets it back from
  /// [tagAt] so a click can act on the row (e.g. toggle a subagent group).
  void addBlock({
    required String blockId,
    required String renderedAnsi,
    Object? tag,
  }) {
    final plain = stripAnsi(renderedAnsi);
    _blockPlainText[blockId] = plain;
    _blockOrder.add(blockId);

    final ansiLines = renderedAnsi.split('\n');
    final plainLines = plain.split('\n');
    // Defensive: ANSI and plain splits should agree on line count; if a
    // renderer ever leaks an escape across a newline this guards against
    // an index mismatch.
    final lineCount = ansiLines.length < plainLines.length
        ? ansiLines.length
        : plainLines.length;
    var offset = 0;
    for (var i = 0; i < lineCount; i++) {
      _append(
        ansi: ansiLines[i],
        plain: plainLines[i],
        blockId: blockId,
        lineStartOffset: offset,
        tag: tag,
      );
      offset += plainLines[i].length + 1; // +1 for the joining newline
    }
    _append(ansi: '', plain: '', blockId: null, lineStartOffset: null);
  }

  /// Appends rows that are painted but not selectable and carry no tag
  /// (modal bodies, spacer rows).
  void addUnselectableRows(List<String> ansiLines) {
    for (final line in ansiLines) {
      _append(
        ansi: line,
        plain: stripAnsi(line),
        blockId: null,
        lineStartOffset: null,
      );
    }
  }

  /// Appends a single blank, non-selectable spacer row.
  void addSpacer() {
    _append(ansi: '', plain: '', blockId: null, lineStartOffset: null);
  }

  /// Records the viewport this frame was painted into and preserves the user's
  /// reading position when scrolled up.
  ///
  /// Sticky-to-bottom semantics:
  /// - When [scrollOffset] is `0`, the viewport stays locked to the bottom tail
  ///   and auto-scrolls as new lines stream in.
  /// - When [scrollOffset] is `> 0`, the user has scrolled up to read history,
  ///   so the top visible line stays anchored as new lines arrive at the bottom
  ///   until the user scrolls back to the bottom (or calls [scrollToBottom]).
  void endFrame(TranscriptViewport viewport) {
    final total = _ansiLines.length;
    final prevTotal = _prevLineCount;
    final prevHeight = _viewport.height;
    _viewport = viewport;

    if (_scrollOffset > 0 && prevTotal > prevHeight) {
      final prevMax = prevTotal - prevHeight;
      final clampedPrev = _scrollOffset.clamp(0, prevMax);
      final anchoredTop = prevTotal - prevHeight - clampedPrev;
      final newMax = (total - viewport.height).clamp(0, total);
      _scrollOffset = (total - viewport.height - anchoredTop).clamp(0, newMax);
    }
    _prevLineCount = total;
  }

  /// Jumps back to the bottom tail and re-enables sticky auto-scroll.
  void scrollToBottom() {
    _scrollOffset = 0;
  }

  void _append({
    required String ansi,
    required String plain,
    required String? blockId,
    required int? lineStartOffset,
    Object? tag,
  }) {
    _ansiLines.add(ansi);
    _plainLines.add(plain);
    _anchors.add(blockId == null ? null : (blockId, lineStartOffset ?? 0));
    _tags.add(tag);
  }

  // ── Scrolling ─────────────────────────────────────────────────────────

  /// Scrolls by [delta] lines (positive = back in history). The upper bound
  /// is re-clamped at paint time against the real transcript length.
  void scrollBy(int delta) {
    _scrollOffset = (_scrollOffset + delta).clamp(0, 999999);
  }

  /// Clamps [scrollOffset] to this frame's length and returns the first
  /// visible line index. Called once per paint, before [applyHighlight].
  int firstVisibleLine() {
    final total = _ansiLines.length;
    final height = _viewport.height;
    final maxScroll = (total - height).clamp(0, total);
    _scrollOffset = _scrollOffset.clamp(0, maxScroll);
    return (total - height - _scrollOffset).clamp(0, total);
  }

  /// Line index at screen row [y], or `null` when the row is outside the
  /// transcript viewport.
  int? lineAt(int y) {
    if (!_viewport.containsRow(y)) return null;
    final first = firstVisibleLine();
    final index = first + (y - _viewport.top);
    if (index < 0 || index >= _ansiLines.length) return null;
    return index;
  }

  /// The tag attached to screen row [y], if any.
  Object? tagAt(int y) {
    final index = lineAt(y);
    return index == null ? null : _tags[index];
  }

  /// Whether screen row [y] contains a clickable tag or an OSC 8 hyperlink.
  bool isInteractiveRow(int y) {
    final index = lineAt(y);
    if (index == null) return false;
    return _tags[index] != null || _ansiLines[index].contains('\x1b]8;;');
  }

  // ── Hit testing & selection ───────────────────────────────────────────

  /// Translate a screen cell into a document position, or `null` when the
  /// row is outside the viewport or not part of the selectable transcript.
  TranscriptPosition? positionAt(int x, int y) {
    final index = lineAt(y);
    if (index == null) return null;
    final anchor = _anchors[index];
    if (anchor == null) return null;
    final (blockId, lineStartOffset) = anchor;
    final plain = _plainLines[index];
    final column = (x - _viewport.left).clamp(0, 1 << 30);
    return TranscriptPosition(
      blockId: blockId,
      plainTextOffset: lineStartOffset + plainColumnToOffset(plain, column),
    );
  }

  /// Begins a drag gesture at [x],[y]. Returns `true` when the surface
  /// should repaint.
  ///
  /// A press outside the output zone cancels any in-progress drag; a press
  /// inside it starts a fresh selection (clearing the previous one so the
  /// highlight does not linger).
  bool handlePress(int x, int y) {
    if (!_viewport.containsRow(y)) {
      _dragState = null;
      return false;
    }
    _selection = null;
    final origin = positionAt(x, y);
    if (origin == null) {
      _dragState = null;
      return true;
    }
    _dragState = DragState(originX: x, originY: y, origin: origin);
    return true;
  }

  /// Extends the in-progress drag to [x],[y]. Returns `true` when the
  /// selection changed and the surface should repaint.
  bool handleMotion(int x, int y) {
    final drag = _dragState;
    if (drag == null) return false;
    final justCrossed = drag.observeMotion(x, y);
    if (!drag.exceededThreshold) return false;
    final focus = positionAt(x, y);
    if (focus == null) return false;
    if (justCrossed || _selection == null) {
      _selection = TranscriptSelection(anchor: drag.origin, focus: focus);
    } else {
      _selection = _selection!.withFocus(focus);
    }
    return true;
  }

  /// Ends the gesture at [x],[y] and reports what the surface should do.
  TranscriptRelease handleRelease(int x, int y) {
    final drag = _dragState;
    _dragState = null;
    if (drag == null) return const TranscriptReleaseNone();

    if (drag.exceededThreshold) {
      // A real drag invalidates any accumulated single-click chain;
      // otherwise a slow drag followed by a quick click would
      // accidentally promote to a double-click.
      _clickChain.reset();
      final endPos = positionAt(x, y);
      if (endPos != null && _selection != null) {
        _selection = _selection!.withFocus(endPos);
      }
      return const TranscriptReleaseCopy();
    }

    final count = _clickChain.register(x, y, DateTime.now());
    switch (count) {
      case 1:
        final tag = tagAt(y);
        return tag == null
            ? const TranscriptReleaseNone()
            : TranscriptReleaseToggle(tag);
      case 2:
        return _selectWordAt(x, y)
            ? const TranscriptReleaseCopy()
            : const TranscriptReleaseNone();
      default:
        return _selectLineAt(y)
            ? const TranscriptReleaseCopy()
            : const TranscriptReleaseNone();
    }
  }

  /// Cancels an in-progress drag, e.g. when the terminal takes over for a
  /// native shift-selection.
  void cancelDrag() => _dragState = null;

  /// Double-click: select the contiguous same-class run (word / punctuation
  /// run) containing the click position.
  bool _selectWordAt(int x, int y) {
    final pos = positionAt(x, y);
    if (pos == null) return false;
    final blockPlain = _blockPlainText[pos.blockId];
    if (blockPlain == null || blockPlain.isEmpty) return false;
    final (start, end) = findClassRange(blockPlain, pos.plainTextOffset);
    if (end <= start) return false;
    _selection = TranscriptSelection(
      anchor: TranscriptPosition(blockId: pos.blockId, plainTextOffset: start),
      focus: TranscriptPosition(blockId: pos.blockId, plainTextOffset: end),
    );
    return true;
  }

  /// Triple-click: select the whole rendered line under the cursor.
  bool _selectLineAt(int y) {
    final index = lineAt(y);
    if (index == null) return false;
    final anchor = _anchors[index];
    if (anchor == null) return false;
    final (blockId, lineStartOffset) = anchor;
    final plain = _plainLines[index];
    if (plain.isEmpty) return false;
    _selection = TranscriptSelection(
      anchor: TranscriptPosition(
        blockId: blockId,
        plainTextOffset: lineStartOffset,
      ),
      focus: TranscriptPosition(
        blockId: blockId,
        plainTextOffset: lineStartOffset + plain.length,
      ),
    );
    return true;
  }

  /// Clears the selection. Returns `true` when something was cleared.
  bool clearSelection() {
    if (_selection == null) return false;
    _selection = null;
    return true;
  }

  /// Migrates a selection that points at a streaming sentinel onto a
  /// freshly-flushed block. The plain-text rendering of the new block is the
  /// streaming buffer's content unchanged, so the offsets still point at the
  /// same characters.
  void rebindBlockId(String from, String to) {
    final sel = _selection;
    if (sel == null) return;
    _selection = sel.rebindBlockId(from, to);
  }

  /// Wraps the selected cells of [visibleLines] (the slice starting at
  /// [firstLine]) in the reverse-video escape. The layout API stays
  /// string-only, so highlighting happens here, immediately before paint.
  void applyHighlight(List<String> visibleLines, int firstLine) {
    final sel = _selection;
    if (sel == null || sel.isEmpty) return;
    final ordered = sel.ordered(_blockOrder);
    if (ordered == null) {
      // Selection points at a block that no longer exists in this render —
      // drop it rather than guessing where it should go.
      _selection = null;
      return;
    }
    final (start, end) = ordered;
    final indexOf = <String, int>{};
    for (var i = 0; i < _blockOrder.length; i++) {
      indexOf[_blockOrder[i]] = i;
    }
    final startBlockIdx = indexOf[start.blockId]!;
    final endBlockIdx = indexOf[end.blockId]!;

    for (var i = 0; i < visibleLines.length; i++) {
      final absolute = firstLine + i;
      if (absolute < 0 || absolute >= _anchors.length) continue;
      final anchor = _anchors[absolute];
      if (anchor == null) continue;
      final (blockId, lineStartOffset) = anchor;
      final blockIdx = indexOf[blockId];
      if (blockIdx == null) continue;
      if (blockIdx < startBlockIdx || blockIdx > endBlockIdx) continue;

      final plain = _plainLines[absolute];
      final lineLength = plain.length;
      var lineStart = 0;
      var lineEnd = lineLength;

      if (blockIdx == startBlockIdx) {
        final relativeStart = start.plainTextOffset - lineStartOffset;
        if (relativeStart >= lineLength + 1) continue; // start is past here
        if (relativeStart > 0) lineStart = relativeStart;
      }
      if (blockIdx == endBlockIdx) {
        final relativeEnd = end.plainTextOffset - lineStartOffset;
        if (relativeEnd <= 0) continue; // end is before this line
        if (relativeEnd < lineLength) lineEnd = relativeEnd;
      }

      final startColumn = plainOffsetToColumn(plain, lineStart);
      final endColumn = plainOffsetToColumn(plain, lineEnd);
      if (endColumn <= startColumn) continue;
      visibleLines[i] = applySelectionHighlight(
        visibleLines[i],
        startColumn,
        endColumn,
      );
    }
  }

  /// The plain text of the current selection, honouring line breaks. Empty
  /// when the selection is empty, its blocks have disappeared, or no text
  /// falls inside the range.
  String selectedText() {
    final sel = _selection;
    if (sel == null || sel.isEmpty) return '';
    final ordered = sel.ordered(_blockOrder);
    if (ordered == null) return '';
    final (start, end) = ordered;
    final indexOf = <String, int>{};
    for (var i = 0; i < _blockOrder.length; i++) {
      indexOf[_blockOrder[i]] = i;
    }
    final startBlockIdx = indexOf[start.blockId]!;
    final endBlockIdx = indexOf[end.blockId]!;

    final buffer = StringBuffer();
    for (var bi = startBlockIdx; bi <= endBlockIdx; bi++) {
      final id = _blockOrder[bi];
      final plain = _blockPlainText[id];
      if (plain == null) continue;
      var lo = 0;
      var hi = plain.length;
      if (bi == startBlockIdx) {
        lo = start.plainTextOffset.clamp(0, plain.length);
      }
      if (bi == endBlockIdx) hi = end.plainTextOffset.clamp(0, plain.length);
      if (hi <= lo) continue;
      if (buffer.isNotEmpty) buffer.write('\n');
      buffer.write(plain.substring(lo, hi));
    }
    return buffer.toString().trimRight();
  }
}
