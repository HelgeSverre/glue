import 'package:glue_harness/src/core/jsonl.dart';
import 'package:test/test.dart';

void main() {
  test('parses one object per line', () {
    final parsed = parseJsonlObjects('{"a":1}\n{"b":2}\n');
    expect(parsed.records, [
      {'a': 1},
      {'b': 2},
    ]);
    expect(parsed.skipped, 0);
  });

  test('skips blank and whitespace-only lines without counting them', () {
    final parsed = parseJsonlObjects('\n{"a":1}\n   \n\n{"b":2}\n\n');
    expect(parsed.records, hasLength(2));
    expect(parsed.skipped, 0);
  });

  test('counts a torn tail line instead of throwing', () {
    final parsed = parseJsonlObjects('{"a":1}\n{"b":');
    expect(parsed.records, [
      {'a': 1},
    ]);
    expect(parsed.skipped, 1);
  });

  test('counts valid JSON that is not an object', () {
    final parsed = parseJsonlObjects('[1,2]\n"text"\n42\n{"ok":true}');
    expect(parsed.records, [
      {'ok': true},
    ]);
    expect(parsed.skipped, 3);
  });

  test('an empty document yields nothing', () {
    final parsed = parseJsonlObjects('');
    expect(parsed.records, isEmpty);
    expect(parsed.skipped, 0);
  });

  test('handles CRLF line endings', () {
    final parsed = parseJsonlObjects('{"a":1}\r\n{"b":2}\r\n');
    expect(parsed.records, hasLength(2));
    expect(parsed.skipped, 0);
  });

  test('preserves nested values', () {
    final parsed = parseJsonlObjects('{"a":{"b":[1,{"c":"d"}]}}');
    expect(parsed.records.single['a'], {
      'b': [
        1,
        {'c': 'd'},
      ],
    });
  });
}
