import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:test/test.dart';

void main() {
  test('pads every column but the last to its widest plain cell', () {
    final out = formatColumns([
      ['a', 'one', 'x'],
      ['bbb', 'two', 'y'],
    ]);
    expect(out.split('\n'), ['  a    one  x', '  bbb  two  y']);
  });

  test('honours a custom gap and indent', () {
    final out = formatColumns(
      [
        ['a', 'b'],
        ['aa', 'c'],
      ],
      gap: ' | ',
      indent: '',
    );
    expect(out.split('\n'), ['a  | b', 'aa | c']);
  });

  test('does not pad the last column and trims trailing spaces', () {
    final out = formatColumns([
      ['a', 'name', ''],
      ['a', 'name', 'flag'],
    ]);
    expect(out.split('\n'), ['  a  name', '  a  name  flag']);
  });

  test('applies styles after padding so ANSI cannot shift a column', () {
    final out = formatColumns(
      [
        ['a', 'tail'],
        ['bb', 'tail2'],
      ],
      styles: [
        (value) => '\x1b[1m$value\x1b[0m',
        (value) => '\x1b[90m$value\x1b[0m',
      ],
    );
    final lines = out.split('\n');
    // Both lines start at the same visible column for the second cell.
    final firstTail = visibleLength(lines[0].split('\x1b[90m')[0]);
    final secondTail = visibleLength(lines[1].split('\x1b[90m')[0]);
    expect(firstTail, secondTail);
  });

  test('null style entries leave a column unstyled', () {
    final out = formatColumns(
      [
        ['a', 'b'],
      ],
      styles: [null, null],
    );
    expect(out.contains('\x1b'), isFalse);
  });

  test('wide glyphs are measured in display cells', () {
    final out = formatColumns([
      ['日本', 'x'],
      ['ab', 'y'],
    ]);
    final lines = out.split('\n');
    // "日本" is 4 cells and "ab" 2, so the second column starts at cell 4.
    expect(
      visibleLength(lines[0].split('x').first),
      equals(visibleLength(lines[1].split('y').first)),
    );
  });

  test('returns an empty string for no rows', () {
    expect(formatColumns([]), '');
  });
}
