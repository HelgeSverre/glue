import 'dart:io';

import 'package:glue/src/commands/slash_commands.dart';
import 'package:glue/src/rendering/block_renderer.dart';
import 'package:glue/src/rendering/markdown_renderer.dart';
import 'package:glue/src/ui/at_file_hint.dart';
import 'package:glue/src/ui/autocomplete_overlay.dart';
import 'package:glue/src/ui/modal.dart';
import 'package:glue/src/ui/panel_modal.dart';
import 'package:glue/src/ui/select_panel.dart';
import 'package:glue/src/ui/skills_docked_panel.dart';
import 'package:glue/src/ui/slash_autocomplete.dart';
import 'package:glue/src/ui/status_bar.dart';
import 'package:glue/src/ui/surface_palette.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

SkillMeta _skill(String name, SkillSource source) => SkillMeta(
  name: name,
  description: '$name description',
  skillDir: '/tmp/$name',
  skillMdPath: '/tmp/$name/SKILL.md',
  source: source,
);

void main() {
  tearDown(() {
    SurfacePalette.active = SurfacePalette.dark;
    AutocompleteOverlay.useTextSizingWidthLock = false;
  });

  group('SurfacePalette tokens', () {
    test('defaults to dark obsidian palette and maps forIsDark cleanly', () {
      expect(SurfacePalette.active, same(SurfacePalette.dark));
      expect(SurfacePalette.forIsDark(true), same(SurfacePalette.dark));
      expect(SurfacePalette.forIsDark(false), same(SurfacePalette.light));

      const dark = SurfacePalette.dark;
      expect(dark.isLight, isFalse);
      expect(dark.surfaceBg, 234);
      expect(dark.selectionBg, 237);
      expect(dark.chipBg, 236);
      expect(dark.borderFg, 238);
      expect(dark.textPrimary, 252);
      expect(dark.textSecondary, 245);
      expect(dark.textMuted, 240);
      expect(dark.textBody, 248);
      expect(dark.successFg, 78);
      expect(dark.warningFg, 214);
      expect(dark.dangerFg, 203);
      expect(dark.bgSurfaceCode, '\x1b[48;5;234m');
      expect(dark.bgSelectionCode, '\x1b[48;5;237m');
      expect(dark.bgChipCode, '\x1b[48;5;236m');
      expect(dark.accentGlyph('●'), '\x1b[33m●\x1b[39m');
      expect(dark.titleText('Title'), '\x1b[1m\x1b[97mTitle\x1b[39m\x1b[22m');

      const light = SurfacePalette.light;
      expect(light.isLight, isTrue);
      expect(light.surfaceBg, 255);
      expect(light.selectionBg, 253);
      expect(light.chipBg, 254);
      expect(light.borderFg, 250);
      expect(light.textPrimary, 235);
      expect(light.textSecondary, 241);
      expect(light.textMuted, 245);
      expect(light.textBody, 238);
      expect(light.accentFg, 136);
      expect(light.successFg, 28);
      expect(light.warningFg, 136);
      expect(light.dangerFg, 160);
      expect(light.bgSurfaceCode, '\x1b[48;5;255m');
      expect(light.bgSelectionCode, '\x1b[48;5;253m');
      expect(light.bgChipCode, '\x1b[48;5;254m');
      expect(light.accentGlyph('●'), '\x1b[38;5;136m●\x1b[39m');
      expect(
        light.titleText('Title'),
        '\x1b[1m\x1b[38;5;233mTitle\x1b[39m\x1b[22m',
      );
    });

    test('neither dark nor light emits cyan chrome or raw resets', () {
      for (final p in [SurfacePalette.dark, SurfacePalette.light]) {
        final samples = [
          p.bgSurfaceCode,
          p.bgSelectionCode,
          p.bgChipCode,
          p.fgBorder('─'),
          p.fgPrimary('a'),
          p.fgSecondary('b'),
          p.fgMuted('c'),
          p.fgBody('d'),
          p.fgSuccess('e'),
          p.fgWarning('f'),
          p.fgDanger('g'),
          p.accentGlyph('●'),
          p.titleText('Title'),
          p.selectedPill(' (y) Yes '),
        ];
        for (final s in samples) {
          expect(s, isNot(contains('\x1b[36m')));
          expect(s, isNot(contains('\x1b[96m')));
          expect(s, isNot(contains('\x1b[0m')));
          expect(s, isNot(contains('\x1b[7m')));
        }
      }
    });
  });

  group('TUI surfaces adapt between dark obsidian and light stone', () {
    test(
      'SkillsDockedPanel preserves dark obsidian and flips to light stone',
      () {
        final panel = SkillsDockedPanel(
          skills: [
            _skill('alpha', SkillSource.project),
            _skill('beta', SkillSource.global),
          ],
          diagnostics: const [
            SkillDiagnostic(
              severity: SkillDiagnosticSeverity.warning,
              code: 'skill-name-mismatch',
              message: 'Name mismatch',
              skillName: 'beta',
            ),
          ],
        );

        final darkOut = panel.render(90, 12).join('\n');
        expect(darkOut, contains('\x1b[48;5;234m'));
        expect(darkOut, contains('\x1b[48;5;237m'));
        expect(darkOut, contains('\x1b[48;5;236m'));
        expect(darkOut, contains('\x1b[38;5;238m'));
        expect(darkOut, contains('\x1b[33m●\x1b[39m'));
        expect(darkOut, contains('\x1b[1m\x1b[97mSkills'));

        SurfacePalette.active = SurfacePalette.light;
        final lightLines = panel.render(90, 12);
        final lightOut = lightLines.join('\n');
        expect(lightOut, contains('\x1b[48;5;255m'));
        expect(lightOut, contains('\x1b[48;5;253m'));
        expect(lightOut, contains('\x1b[48;5;254m'));
        expect(lightOut, contains('\x1b[38;5;250m'));
        expect(lightOut, contains('\x1b[38;5;136m●\x1b[39m'));
        expect(lightOut, contains('\x1b[1m\x1b[38;5;233mSkills'));
        expect(lightOut, contains('\x1b[38;5;28m'));
        // Hairline borders flip from 238 -> 250 (while body prose uses 238).
        expect(lightLines[0], contains('\x1b[38;5;250m'));
        expect(lightLines[0], isNot(contains('\x1b[38;5;238m')));
        expect(lightLines[2], contains('\x1b[38;5;250m'));
        expect(lightLines[2], isNot(contains('\x1b[38;5;238m')));
        expect(lightOut, contains('\x1b[38;5;238malpha description'));
        expect(lightOut, isNot(contains('\x1b[48;5;234m')));
        expect(lightOut, isNot(contains('\x1b[48;5;237m')));
        expect(lightOut, isNot(contains('\x1b[48;5;236m')));
        expect(lightOut, isNot(contains('\x1b[36m')));
      },
    );

    test('SelectPanel preserves dark obsidian and flips to light stone', () {
      final panel = SelectPanel<String>(
        title: 'Pick',
        options: [
          SelectOption(value: 'alpha', label: 'alpha'),
          SelectOption(value: 'beta', label: 'beta'),
        ],
      );

      final darkOut = panel.render(80, 16, const []).join('\n');
      expect(darkOut, contains('\x1b[48;5;234m'));
      expect(darkOut, contains('\x1b[48;5;237m'));
      expect(darkOut, contains('\x1b[38;5;238m'));
      expect(darkOut, contains('\x1b[33m▸\x1b[39m'));

      SurfacePalette.active = SurfacePalette.light;
      final lightOut = panel.render(80, 16, const []).join('\n');
      expect(lightOut, contains('\x1b[48;5;255m'));
      expect(lightOut, contains('\x1b[48;5;253m'));
      expect(lightOut, contains('\x1b[38;5;250m'));
      expect(lightOut, contains('\x1b[38;5;136m▸\x1b[39m'));
      expect(lightOut, contains('\x1b[1m\x1b[38;5;233m Pick '));
      expect(lightOut, isNot(contains('\x1b[48;5;234m')));
      expect(lightOut, isNot(contains('\x1b[48;5;237m')));
      expect(lightOut, isNot(contains('\x1b[38;5;238m')));
      expect(lightOut, isNot(contains('\x1b[36m')));
    });

    test(
      'PanelModal and borders preserve dark obsidian and flip to light stone',
      () {
        final panel = PanelModal(
          title: 'Inspect',
          lines: List.generate(15, (i) => 'Item $i'),
          width: PanelFixed(40),
          height: PanelFixed(8),
          selectable: true,
        );

        final darkOut = panel.render(80, 16, const []).join('\n');
        expect(darkOut, contains('\x1b[48;5;234m'));
        expect(darkOut, contains('\x1b[48;5;237m'));
        expect(darkOut, contains('\x1b[38;5;238m'));
        expect(darkOut, contains('\x1b[33m▸\x1b[39m'));

        SurfacePalette.active = SurfacePalette.light;
        final lightOut = panel.render(80, 16, const []).join('\n');
        expect(lightOut, contains('\x1b[48;5;255m'));
        expect(lightOut, contains('\x1b[48;5;253m'));
        expect(lightOut, contains('\x1b[38;5;250m'));
        expect(lightOut, contains('\x1b[38;5;136m▸\x1b[39m'));
        expect(lightOut, contains('\x1b[1m\x1b[38;5;233m Inspect '));
        expect(lightOut, isNot(contains('\x1b[48;5;234m')));
        expect(lightOut, isNot(contains('\x1b[48;5;237m')));
        expect(lightOut, isNot(contains('\x1b[38;5;238m')));

        final lightTape = renderBorder(
          PanelStyle.tape,
          24,
          4,
          'Tape',
        ).join('\n');
        expect(lightTape, contains('\x1b[48;5;255m'));
        expect(lightTape, contains('\x1b[48;5;253m'));
        expect(lightTape, contains('\x1b[38;5;250m'));
        expect(lightTape, isNot(contains('\x1b[48;5;234m')));

        final lightModal = composeModal(
          title: 'Auth',
          panelW: 30,
          panelH: 5,
          content: const ['hello'],
          background: List.filled(10, ''),
          termWidth: 60,
          termHeight: 10,
        ).join('\n');
        expect(lightModal, contains('\x1b[48;5;255m'));
        expect(lightModal, contains('\x1b[38;5;250m'));
        expect(lightModal, isNot(contains('\x1b[48;5;234m')));
      },
    );

    test('ConfirmModal preserves dark obsidian and flips to light stone', () {
      final modal = ConfirmModal(
        title: 'Run bash?',
        bodyLines: const ['git status'],
        choices: const [ModalChoice('Yes', 'y'), ModalChoice('No', 'n')],
      );

      final darkOut = modal.render(60).join('\n');
      expect(darkOut, contains('\x1b[48;5;234m'));
      expect(darkOut, contains('\x1b[48;5;236m'));
      expect(darkOut, contains('\x1b[38;5;238m'));
      expect(darkOut, contains('\x1b[33m●\x1b[39m'));

      SurfacePalette.active = SurfacePalette.light;
      final lightOut = modal.render(60).join('\n');
      expect(lightOut, contains('\x1b[48;5;255m'));
      expect(lightOut, contains('\x1b[48;5;254m'));
      expect(lightOut, contains('\x1b[38;5;250m'));
      expect(lightOut, contains('\x1b[38;5;136m●\x1b[39m'));
      expect(lightOut, contains('\x1b[1m\x1b[38;5;233mRun bash?'));
      expect(lightOut, isNot(contains('\x1b[48;5;234m')));
      expect(lightOut, isNot(contains('\x1b[48;5;236m')));
      expect(lightOut, isNot(contains('\x1b[38;5;238m')));
      expect(lightOut, isNot(contains('\x1b[36m')));
    });

    test('StatusLine and statusHairline preserve dark and flip to light', () {
      final darkLine = StatusLine.compose(
        modeLabel: 'Ready',
        approvalLabel: 'confirm',
        modelLabel: 'claude',
        cwd: '/tmp/project',
        tokenLabel: '1k tokens',
        contextGauge: '60k/65k ctx (92%)',
        queuedCount: 1,
      );
      expect(darkLine.left, contains('\x1b[38;5;78m●'));
      expect(darkLine.left, contains('\x1b[38;5;252mReady'));
      expect(darkLine.left, contains('\x1b[38;5;240m · '));
      expect(darkLine.right, contains('\x1b[38;5;214m60k/65k ctx (92%)'));
      expect(darkLine.right, contains('\x1b[33m1 queued\x1b[39m'));
      expect(statusHairline(10), contains('\x1b[38;5;238m'));

      SurfacePalette.active = SurfacePalette.light;
      final lightLine = StatusLine.compose(
        modeLabel: 'Ready',
        approvalLabel: 'confirm',
        modelLabel: 'claude',
        cwd: '/tmp/project',
        tokenLabel: '1k tokens',
        contextGauge: '60k/65k ctx (92%)',
        queuedCount: 1,
      );
      expect(lightLine.left, contains('\x1b[38;5;28m●'));
      expect(lightLine.left, contains('\x1b[38;5;235mReady'));
      expect(lightLine.left, contains('\x1b[38;5;241mclaude'));
      expect(lightLine.left, contains('\x1b[38;5;245m · '));
      expect(lightLine.right, contains('\x1b[38;5;136m60k/65k ctx (92%)'));
      expect(lightLine.right, contains('\x1b[38;5;136m1 queued\x1b[39m'));
      expect(statusHairline(10), contains('\x1b[38;5;250m'));

      final lightErr = StatusLine.compose(
        modeLabel: '✗ Failed',
        approvalLabel: 'confirm',
        modelLabel: 'claude',
        cwd: '/tmp/project',
        tokenLabel: '0 tokens',
      );
      expect(lightErr.left, contains('\x1b[38;5;160m●'));
      expect(lightErr.left, isNot(contains('\x1b[38;5;78m')));
    });

    test(
      'AutocompleteOverlay preserves dark obsidian and flips to light stone',
      () {
        final registry = SlashCommandRegistry()
          ..register(
            SlashCommand.inline(
              name: 'help',
              description: 'show help',
              execute: (_) => '',
            ),
          )
          ..register(
            SlashCommand.inline(
              name: 'history',
              description: 'show history',
              execute: (_) => '',
            ),
          );
        final overlay = SlashAutocomplete(registry)..update('/h', 2);

        final darkOut = overlay.render(60).join('\n');
        expect(darkOut, contains('\x1b[48;5;237m'));
        expect(darkOut, contains('\x1b[48;5;234m'));
        expect(darkOut, contains('\x1b[33m▸\x1b[39m'));
        expect(darkOut, contains('\x1b[38;5;252m'));

        SurfacePalette.active = SurfacePalette.light;
        final lightOut = overlay.render(60).join('\n');
        expect(lightOut, contains('\x1b[48;5;253m'));
        expect(lightOut, contains('\x1b[48;5;255m'));
        expect(lightOut, contains('\x1b[38;5;136m▸\x1b[39m'));
        expect(lightOut, contains('\x1b[38;5;235m'));
        expect(lightOut, isNot(contains('\x1b[48;5;234m')));
        expect(lightOut, isNot(contains('\x1b[48;5;237m')));
        expect(lightOut, isNot(contains('\x1b[36m')));
      },
    );
  });

  group('OSC 66 width-lock on folder icons & AutocompleteOverlay', () {
    test('formatFileIcon / directoryPrefix wraps Nerd Font folder glyph only when enabled', () {
      expect(
        formatFileIcon(isDirectory: true, useNerdFont: true),
        '$kNerdFontFolderIcon ',
      );
      expect(formatFileIcon(isDirectory: false, useNerdFont: true), '  ');
      expect(
        formatFileIcon(
          isDirectory: true,
          useNerdFont: true,
          useTextSizingWidthLock: true,
        ),
        '\x1b]66;w=2;$kNerdFontFolderIcon\x07 ',
      );
      expect(
        formatFileIcon(
          isDirectory: false,
          useNerdFont: true,
          useTextSizingWidthLock: true,
        ),
        '   ',
      );
      // Emoji fallback ignores OSC 66 width-lock.
      expect(
        formatFileIcon(
          isDirectory: true,
          useNerdFont: false,
          useTextSizingWidthLock: true,
        ),
        '$kEmojiFolderIcon ',
      );
    });

    test(
      'AutocompleteOverlay.useTextSizingWidthLock applies to AtFileHint',
      () {
        final tmp = Directory.systemTemp.createTempSync('osc66_overlay_test_');
        addTearDown(() => tmp.deleteSync(recursive: true));
        Directory(p.join(tmp.path, 'docs')).createSync();
        File(p.join(tmp.path, 'README.md')).createSync();

        final hint = AtFileHint(cwd: tmp.path, useNerdFont: true)
          ..update('@', 1);

        final plainLines = hint.render(60);
        expect(plainLines.first, contains(kNerdFontFolderIcon));
        expect(plainLines.first, isNot(contains('\x1b]66;')));

        AutocompleteOverlay.useTextSizingWidthLock = true;
        final lockedLines = hint.render(60);
        expect(
          lockedLines.first,
          contains('\x1b]66;w=2;$kNerdFontFolderIcon\x07'),
        );
      },
    );
  });

  group('Progressive styled & colored underlines (SGR 4:x + SGR 58:2)', () {
    test('MarkdownRenderer emits dotted slate underline when enabled and legacy underline when disabled', () {
      final legacy = MarkdownRenderer(80).render('[docs](https://example.com)');
      expect(legacy, contains('\x1b[4m'));
      expect(legacy, contains('\x1b[24m'));
      expect(legacy, isNot(contains('\x1b[4:4m')));
      expect(legacy, isNot(contains('\x1b[58:2::')));

      final styled = MarkdownRenderer(
        80,
        styledUnderlines: true,
      ).render('[docs](https://example.com)');
      expect(styled, contains('\x1b[4:4m'));
      expect(styled, contains('\x1b[58:2::113:113:122m'));
      expect(styled, contains('\x1b[59m\x1b[4:0m'));
      expect(
        styled,
        contains('\x1b]8;;https://example.com\x07docs\x1b]8;;\x07'),
      );
      expect(styled, isNot(contains('\x1b[4m')));
    });

    test('BlockRenderer emits curly red underline on renderError and forwards styledUnderlines', () {
      final legacyRenderer = BlockRenderer(80);
      final legacyErr = legacyRenderer.renderError('Connection failed');
      expect(legacyErr, contains('\x1b[31m'));
      expect(legacyErr, isNot(contains('\x1b[4:3m')));
      expect(legacyErr, isNot(contains('\x1b[58:2::')));

      final legacyAssist = legacyRenderer.renderAssistant(
        'See [guide](https://example.com)',
      );
      expect(legacyAssist, contains('\x1b[4m'));
      expect(legacyAssist, isNot(contains('\x1b[4:4m')));

      final legacySys = legacyRenderer.renderSystem('✗ failed to connect');
      expect(legacySys, contains('\x1b[38;5;203m✗\x1b[39m'));
      expect(legacySys, isNot(contains('\x1b[4:3m')));

      final styledRenderer = BlockRenderer(80, styledUnderlines: true);
      final styledErr = styledRenderer.renderError('Connection failed');
      expect(styledErr, contains('\x1b[4:3m'));
      expect(styledErr, contains('\x1b[58:2::248:113:113m'));
      expect(styledErr, contains('\x1b[59m\x1b[4:0m'));
      expect(styledErr, contains('Error'));
      expect(styledErr, contains('Connection failed'));

      final styledAssist = styledRenderer.renderAssistant(
        'See [guide](https://example.com)',
      );
      expect(styledAssist, contains('\x1b[4:4m'));
      expect(styledAssist, contains('\x1b[58:2::113:113:122m'));
      expect(styledAssist, contains('\x1b[59m\x1b[4:0m'));

      final styledSys = styledRenderer.renderSystem('✗ failed to connect');
      expect(styledSys, contains('\x1b[38;5;203m✗\x1b[39m'));
      expect(styledSys, contains('\x1b[38;5;245m'));
      expect(styledSys, contains('\x1b[4:3m'));
      expect(styledSys, contains('\x1b[58:2::248:113:113m'));
      expect(styledSys, contains('\x1b[59m\x1b[4:0m'));
    });
  });
}
