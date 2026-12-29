import 'dart:io';

import 'package:glue/src/ui/theme_tokens.dart';
import 'package:test/test.dart';

void main() {
  group('glueThemeTokens', () {
    test('minimal mode uses obsidian, slate, hairline, and restrained yellow without cyan or inverse', () {
      final t = glueThemeTokens(GlueThemeMode.minimal);
      expect(t.brandDot, '●');
      expect(t.surfaceMuted('x'), contains('\x1b[48;5;234m'));
      expect(t.selection('x'), contains('\x1b[48;5;237m'));
      expect(t.surfaceBorder('x'), contains('\x1b[38;5;238m'));
      expect(t.accent('x'), contains('\x1b[33m'));
      expect(t.textPrimary('x'), contains('\x1b[38;5;252m'));
      expect(t.textSecondary('x'), contains('\x1b[38;5;245m'));
      expect(t.textMuted('x'), contains('\x1b[38;5;240m'));

      for (final tone in GlueTone.values) {
        final styled = t.tone(tone)('sample');
        expect(styled, isNot(contains('\x1b[36m')));
        expect(styled, isNot(contains('\x1b[96m')));
        expect(styled, isNot(contains('\x1b[7m')));
        expect(styled, isNot(contains('\x1b[0m')));
      }
    });

    test('highContrast mode keeps obsidian/slate surfaces without bright cyan or inverse', () {
      final t = glueThemeTokens(GlueThemeMode.highContrast);
      expect(t.surfaceMuted('x'), contains('\x1b[48;5;234m'));
      expect(t.selection('x'), contains('\x1b[48;5;237m'));
      expect(t.focus('x'), isNot(contains('\x1b[7m')));
      expect(t.info('x'), isNot(contains('\x1b[36m')));
      expect(t.info('x'), isNot(contains('\x1b[96m')));
    });

    test('theme_tokens.dart remains parseable by generate_site_reference regex', () {
      final src = File('lib/src/ui/theme_tokens.dart').readAsStringSync();
      const expectedKeys = {
        'textPrimary',
        'textSecondary',
        'textMuted',
        'accent',
        'accentSubtle',
        'surfaceBorder',
        'surfaceMuted',
        'focus',
        'selection',
        'info',
        'success',
        'warning',
        'danger',
      };
      final tokenRe = RegExp(
        r'(\w+):\s*\(text\)\s*=>\s*text\.styled\.([A-Za-z0-9_.()]+?)\.toString\(\)',
      );
      for (final mode in ['minimal', 'highContrast']) {
        final blockRe = RegExp(
          'case\\s+GlueThemeMode\\.$mode\\s*:(.*?)(?=case\\s+GlueThemeMode|\\}\\s*\$)',
          dotAll: true,
        );
        final blockMatch = blockRe.firstMatch(src);
        expect(blockMatch, isNotNull, reason: 'missing $mode block');
        final found = <String>{
          for (final m in tokenRe.allMatches(blockMatch!.group(1)!))
            m.group(1)!,
        };
        expect(found, equals(expectedKeys), reason: 'missing keys in $mode');
      }
    });
  });
}
