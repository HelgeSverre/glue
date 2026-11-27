import 'package:glue_core/glue_core.dart';
import 'package:test/test.dart';

void main() {
  group('shQuote', () {
    test('wraps a plain value in single quotes', () {
      expect(shQuote('hello'), "'hello'");
    });

    test('escapes embedded single quotes', () {
      expect(shQuote("/work'space"), r"""'/work'\''space'""");
    });

    test('quotes the empty string', () {
      expect(shQuote(''), "''");
    });

    test('neutralises shell metacharacters', () {
      expect(shQuote(r'$(rm -rf /)'), r"'$(rm -rf /)'");
      expect(shQuote('a; b'), "'a; b'");
      expect(shQuote('a\nb'), '\'a\nb\'');
    });
  });

  group('shQuotePath', () {
    test('leaves a bare tilde unquoted so the shell expands it', () {
      expect(shQuotePath('~'), '~');
    });

    test('expands the tilde prefix and quotes the remainder', () {
      expect(shQuotePath('~/my dir'), r"~/'my dir'");
    });

    test('leaves a trailing slash after the tilde unquoted', () {
      expect(shQuotePath('~/'), '~/');
    });

    test('quotes a non-tilde path as a whole', () {
      expect(shQuotePath('/tmp/a b'), "'/tmp/a b'");
    });

    test('does not treat a mid-path tilde as a prefix', () {
      expect(shQuotePath('/a/~/b'), "'/a/~/b'");
    });
  });
}
