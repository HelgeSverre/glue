import 'package:glue_harness/glue_harness.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/docked_panel.dart';
import 'package:glue/src/ui/skills_docked_panel.dart';
import 'package:test/test.dart';

SkillMeta _skill(String name, SkillSource source) {
  return SkillMeta(
    name: name,
    description: '$name description',
    skillDir: '/tmp/$name',
    skillMdPath: '/tmp/$name/SKILL.md',
    source: source,
  );
}

void main() {
  group('SkillsDockedPanel', () {
    test('defaults to bottom floating dock', () {
      final panel = SkillsDockedPanel(
        skills: [_skill('alpha', SkillSource.project)],
      );

      expect(panel.edge, DockEdge.bottom);
      expect(panel.mode, DockMode.floating);
    });

    test('enter selects current skill and closes panel', () async {
      final panel = SkillsDockedPanel(
        skills: [
          _skill('alpha', SkillSource.project),
          _skill('beta', SkillSource.global),
        ],
      );

      panel.show();
      panel.handleEvent(KeyEvent(Key.down));
      panel.handleEvent(KeyEvent(Key.enter));

      final selected = await panel.selection;
      expect(selected, 'beta');
      expect(panel.visible, isFalse);
    });

    test('typing filters skills and enter selects filtered item', () async {
      final panel = SkillsDockedPanel(
        skills: [
          _skill('alpha', SkillSource.project),
          _skill('beta', SkillSource.global),
        ],
      );

      panel.show();
      panel.render(80, 14);
      panel.handleEvent(CharEvent('b'));
      panel.handleEvent(KeyEvent(Key.enter));

      final selected = await panel.selection;
      expect(selected, 'beta');
      expect(panel.visible, isFalse);
    });

    test('enter with empty filtered results dismisses with null', () async {
      final panel = SkillsDockedPanel(
        skills: [_skill('alpha', SkillSource.project)],
      );

      panel.show();
      panel.render(80, 14);
      panel.handleEvent(CharEvent('z'));
      panel.handleEvent(KeyEvent(Key.enter));

      final selected = await panel.selection;
      expect(selected, isNull);
      expect(panel.visible, isFalse);
    });

    test('escape dismisses and completes selection with null', () async {
      final panel = SkillsDockedPanel(
        skills: [_skill('alpha', SkillSource.project)],
      );

      panel.show();
      panel.handleEvent(KeyEvent(Key.escape));

      final selected = await panel.selection;
      expect(selected, isNull);
      expect(panel.visible, isFalse);
    });

    test(
      'render returns requested dimensions, obsidian surface, and Skills title',
      () {
        final panel = SkillsDockedPanel(
          skills: [_skill('alpha', SkillSource.project)],
        );

        final lines = panel.render(80, 12);
        expect(lines.length, 12);
        // Row 0 is the dim top hairline; row 1 is the obsidian header bar.
        expect(lines[0], contains('─'));
        expect(lines[1], contains('Skills'));
        // Obsidian surface + slate selection with yellow ▸; no reverse-video.
        final rendered = lines.join('\n');
        expect(rendered, contains('\x1b[48;5;234m'));
        expect(rendered, contains('\x1b[48;5;237m'));
        expect(rendered, contains('▸'));
        expect(rendered, isNot(contains('\x1b[7m')));
      },
    );

    test('detail renders allowed tools, resources, args, and home-shortened source', () {
      final panel = SkillsDockedPanel(
        homeDir: '/Users/helge',
        skills: [
          SkillMeta(
            name: 'alpha',
            description: 'alpha description',
            argumentHint: '<target>',
            allowedTools: ['Read'],
            resources: [
              const SkillResource(
                relativePath: 'references/a.md',
                absolutePath: '/Users/helge/alpha/references/a.md',
                kind: SkillResourceKind.reference,
              ),
            ],
            skillDir: '/Users/helge/alpha',
            skillMdPath: '/Users/helge/alpha/SKILL.md',
            source: SkillSource.projectAgents,
          ),
        ],
      );

      final rendered = panel.render(90, 14).join('\n');

      expect(rendered, contains('project-agents'));
      expect(rendered, contains('~/alpha'));
      expect(rendered, contains('<target>'));
      expect(rendered, contains('Read'));
      expect(rendered, contains('1 resource file'));
    });

    test(
      'typing d filters skills instead of hijacking into diagnostics view',
      () async {
        final panel = SkillsDockedPanel(
          skills: [
            _skill('alpha', SkillSource.project),
            _skill('diagnosing-bugs', SkillSource.userAgents),
          ],
          diagnostics: const [
            SkillDiagnostic(
              severity: SkillDiagnosticSeverity.warning,
              code: 'skill-name-mismatch',
              message: 'Name mismatch',
              skillName: 'alpha',
            ),
          ],
        );

        panel.show();
        panel.render(80, 14);
        panel.handleEvent(CharEvent('d'));
        panel.handleEvent(CharEvent('i'));
        expect(panel.showingDiagnostics, isFalse);

        panel.handleEvent(KeyEvent(Key.enter));
        expect(await panel.selection, 'diagnosing-bugs');
      },
    );

    test('Tab toggles grouped diagnostics view and Esc returns to skills', () {
      final panel = SkillsDockedPanel(
        homeDir: '/Users/helge',
        skills: [_skill('alpha', SkillSource.project)],
        diagnostics: const [
          SkillDiagnostic(
            severity: SkillDiagnosticSeverity.error,
            code: 'invalid-skill',
            message: 'Missing or empty "description" field',
            path: '/Users/helge/.agents/skills/broken-a/SKILL.md',
            skillName: 'broken-a',
          ),
          SkillDiagnostic(
            severity: SkillDiagnosticSeverity.error,
            code: 'invalid-skill',
            message: 'Missing or empty "description" field',
            path: '/Users/helge/.agents/skills/broken-b/SKILL.md',
            skillName: 'broken-b',
          ),
          SkillDiagnostic(
            severity: SkillDiagnosticSeverity.warning,
            code: 'skill-name-mismatch',
            message: 'Name "foo" does not match directory "bar".',
            path: '/Users/helge/.agents/skills/bar/SKILL.md',
            skillName: 'foo',
          ),
        ],
      );

      panel.show();
      final skillsView = panel.render(90, 14).join('\n');
      expect(skillsView, contains('3 issues · Tab'));
      expect(panel.showingDiagnostics, isFalse);

      panel.handleEvent(KeyEvent(Key.tab));
      expect(panel.showingDiagnostics, isTrue);

      final diagView = panel.render(90, 14).join('\n');
      expect(diagView, contains('Skill diagnostics'));
      expect(diagView, contains('×2'));
      expect(diagView, contains('~/.agents/skills/broken-a/SKILL.md'));

      panel.handleEvent(KeyEvent(Key.down));
      final secondGroupView = panel.render(90, 14).join('\n');
      expect(secondGroupView, contains('skill-name-mismatch'));

      panel.handleEvent(KeyEvent(Key.escape));
      expect(panel.showingDiagnostics, isFalse);
      expect(panel.visible, isTrue);
    });

    test('empty skills enter dismisses with null selection', () async {
      final panel = SkillsDockedPanel(skills: []);
      panel.show();
      panel.handleEvent(KeyEvent(Key.enter));

      final selected = await panel.selection;
      expect(selected, isNull);
      expect(panel.visible, isFalse);
    });
  });

  group('skill diagnostic grouping', () {
    test(
      'groups identical causes with errors before warnings and largest first',
      () {
        const diagnostics = [
          SkillDiagnostic(
            severity: SkillDiagnosticSeverity.warning,
            code: 'skill-name-mismatch',
            message: 'Mismatch A',
            skillName: 'w1',
          ),
          SkillDiagnostic(
            severity: SkillDiagnosticSeverity.error,
            code: 'invalid-skill',
            message: 'Missing description',
            skillName: 'e1',
          ),
          SkillDiagnostic(
            severity: SkillDiagnosticSeverity.error,
            code: 'invalid-skill',
            message: 'Missing description',
            skillName: 'e2',
          ),
          SkillDiagnostic(
            severity: SkillDiagnosticSeverity.warning,
            code: 'skill-name-mismatch',
            message: 'Mismatch A',
            skillName: 'w2',
          ),
          SkillDiagnostic(
            severity: SkillDiagnosticSeverity.warning,
            code: 'skill-name-mismatch',
            message: 'Mismatch A',
            skillName: 'w3',
          ),
        ];

        final groups = groupSkillDiagnostics(diagnostics);
        expect(groups, hasLength(2));
        expect(groups.first.severity, SkillDiagnosticSeverity.error);
        expect(groups.first.count, 2);
        expect(groups.last.severity, SkillDiagnosticSeverity.warning);
        expect(groups.last.count, 3);

        final formatted = formatGroupedSkillDiagnostics(diagnostics);
        expect(
          formatted,
          contains('! Skill diagnostics · 2 errors, 3 warnings'),
        );
        expect(
          formatted,
          contains('✗ invalid-skill  Missing description (×2)'),
        );
        expect(formatted, contains('e1, e2'));
        expect(formatted, contains('! skill-name-mismatch  Mismatch A (×3)'));
        expect(formatted, contains('press Tab to inspect'));
      },
    );
  });
}
