import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

void main() {
  group('SkillMeta', () {
    test('stores all properties', () {
      final meta = SkillMeta(
        name: 'test',
        description: 'A test skill.',
        license: 'MIT',
        compatibility: 'any',
        argumentHint: '<target>',
        disableModelInvocation: true,
        allowedTools: ['Read', 'Bash'],
        metadata: {'author': 'me'},
        skillDir: '/s/test',
        skillMdPath: '/s/test/SKILL.md',
        source: SkillSource.project,
      );
      expect(meta.name, 'test');
      expect(meta.description, 'A test skill.');
      expect(meta.license, 'MIT');
      expect(meta.compatibility, 'any');
      expect(meta.argumentHint, '<target>');
      expect(meta.disableModelInvocation, isTrue);
      expect(meta.allowedTools, ['Read', 'Bash']);
      expect(meta.metadata, {'author': 'me'});
      expect(meta.skillDir, '/s/test');
      expect(meta.skillMdPath, '/s/test/SKILL.md');
      expect(meta.source, SkillSource.project);
    });
  });

  group('parseSkillFrontmatter', () {
    test('parses valid minimal frontmatter', () {
      const content =
          '---\nname: my-skill\ndescription: A test skill.\n---\n\n# Instructions\nDo the thing.';
      final meta = parseSkillFrontmatter(
        content,
        '/path/to/my-skill',
        '/path/to/my-skill/SKILL.md',
        SkillSource.global,
      );
      expect(meta.name, 'my-skill');
      expect(meta.description, 'A test skill.');
      expect(meta.license, isNull);
      expect(meta.source, SkillSource.global);
    });

    test('parses full frontmatter with all fields', () {
      const content =
          '---\nname: pdf-tool\ndescription: Process PDFs.\nlicense: MIT\ncompatibility: Requires poppler\nallowed-tools: Bash Read\nmetadata:\n  author: test-org\n  version: "1.0"\n---\nBody here.';
      final meta = parseSkillFrontmatter(
        content,
        '/skills/pdf-tool',
        '/skills/pdf-tool/SKILL.md',
        SkillSource.project,
      );
      expect(meta.name, 'pdf-tool');
      expect(meta.description, 'Process PDFs.');
      expect(meta.license, 'MIT');
      expect(meta.compatibility, 'Requires poppler');
      expect(meta.allowedTools, ['Bash', 'Read']);
      expect(meta.metadata, {'author': 'test-org', 'version': '1.0'});
      expect(meta.source, SkillSource.project);
    });

    test('throws on missing frontmatter delimiter', () {
      expect(
        () => parseSkillFrontmatter(
          'no frontmatter',
          '/s/x',
          '/s/x/SKILL.md',
          SkillSource.global,
        ),
        throwsA(isA<SkillParseError>()),
      );
    });

    test('throws on unclosed frontmatter', () {
      expect(
        () => parseSkillFrontmatter(
          '---\nname: x\n',
          '/s/x',
          '/s/x/SKILL.md',
          SkillSource.global,
        ),
        throwsA(isA<SkillParseError>()),
      );
    });

    test('defaults missing name to directory with warning', () {
      final result = parseSkillFrontmatterWithWarnings(
        '---\ndescription: foo\n---\nbody',
        '/s/x',
        '/s/x/SKILL.md',
        SkillSource.global,
      );
      expect(result.meta.name, 'x');
      expect(result.meta.description, 'foo');
      expect(
        result.warnings.map((w) => w.code),
        contains('missing-skill-name'),
      );
    });

    test('throws on missing description', () {
      expect(
        () => parseSkillFrontmatter(
          '---\nname: x\n---\nbody',
          '/s/x',
          '/s/x/SKILL.md',
          SkillSource.global,
        ),
        throwsA(isA<SkillParseError>()),
      );
    });

    test('throws on invalid YAML frontmatter', () {
      expect(
        () => parseSkillFrontmatter(
          '---\nname: [unclosed\n---\n',
          '/s/x',
          '/s/x/SKILL.md',
          SkillSource.global,
        ),
        throwsA(isA<SkillParseError>()),
      );
    });

    test('throws on invalid allowed-tools type', () {
      expect(
        () => parseSkillFrontmatter(
          '---\nname: x\ndescription: foo\nallowed-tools:\n  nested: map\n---\n',
          '/s/x',
          '/s/x/SKILL.md',
          SkillSource.global,
        ),
        throwsA(isA<SkillParseError>()),
      );
    });

    test('warns on uppercase name while still loading skill', () {
      final result = parseSkillFrontmatterWithWarnings(
        '---\nname: MySkill\ndescription: foo\n---\n',
        '/s/MySkill',
        '/s/MySkill/SKILL.md',
        SkillSource.global,
      );
      expect(result.meta.name, 'MySkill');
      expect(
        result.warnings.map((w) => w.code),
        contains('invalid-skill-name'),
      );
    });

    test('warns on name with consecutive hyphens while loading', () {
      final result = parseSkillFrontmatterWithWarnings(
        '---\nname: my--skill\ndescription: foo\n---\n',
        '/s/my--skill',
        '/s/my--skill/SKILL.md',
        SkillSource.global,
      );
      expect(result.meta.name, 'my--skill');
      expect(
        result.warnings.map((w) => w.code),
        contains('invalid-skill-name'),
      );
    });

    test('warns on name starting with hyphen while loading', () {
      final result = parseSkillFrontmatterWithWarnings(
        '---\nname: -skill\ndescription: foo\n---\n',
        '/s/-skill',
        '/s/-skill/SKILL.md',
        SkillSource.global,
      );
      expect(result.meta.name, '-skill');
      expect(
        result.warnings.map((w) => w.code),
        contains('invalid-skill-name'),
      );
    });

    test('warns on name not matching directory while loading', () {
      final result = parseSkillFrontmatterWithWarnings(
        '---\nname: skill-a\ndescription: foo\n---\n',
        '/s/skill-b',
        '/s/skill-b/SKILL.md',
        SkillSource.global,
      );
      expect(result.meta.name, 'skill-a');
      expect(
        result.warnings.map((w) => w.code),
        contains('skill-name-mismatch'),
      );
    });

    test('warns on name exceeding 64 chars while loading', () {
      final longName = 'a' * 65;
      final result = parseSkillFrontmatterWithWarnings(
        '---\nname: $longName\ndescription: foo\n---\n',
        '/s/$longName',
        '/s/$longName/SKILL.md',
        SkillSource.global,
      );
      expect(result.meta.name, longName);
      expect(
        result.warnings.map((w) => w.code),
        contains('invalid-skill-name'),
      );
    });

    test('warns on description exceeding 1024 chars while loading', () {
      final longDesc = 'a' * 1025;
      final result = parseSkillFrontmatterWithWarnings(
        '---\nname: x\ndescription: $longDesc\n---\n',
        '/s/x',
        '/s/x/SKILL.md',
        SkillSource.global,
      );
      expect(result.meta.description.length, 1025);
      expect(
        result.warnings.map((w) => w.code),
        contains('description-too-long'),
      );
    });

    test('warns on compatibility exceeding 500 chars while loading', () {
      final longCompat = 'c' * 501;
      final result = parseSkillFrontmatterWithWarnings(
        '---\nname: x\ndescription: foo\ncompatibility: $longCompat\n---\n',
        '/s/x',
        '/s/x/SKILL.md',
        SkillSource.global,
      );
      expect(result.meta.compatibility?.length, 501);
      expect(
        result.warnings.map((w) => w.code),
        contains('compatibility-too-long'),
      );
    });

    test('parses allowed-tools list', () {
      final meta = parseSkillFrontmatter(
        '---\nname: x\ndescription: foo\nallowed-tools:\n  - Read\n  - Bash\n---\nbody',
        '/s/x',
        '/s/x/SKILL.md',
        SkillSource.global,
      );
      expect(meta.allowedTools, ['Read', 'Bash']);
    });

    test('loads body after the closing delimiter only', () {
      const content =
          '---\nname: x\ndescription: foo\n---\nbody\n---\nnot frontmatter';
      final meta = parseSkillFrontmatter(
        content,
        '/s/x',
        '/s/x/SKILL.md',
        SkillSource.global,
      );
      expect(meta.name, 'x');
    });

    test('tolerates extension frontmatter fields without errors', () {
      final result = parseSkillFrontmatterWithWarnings(
        '---\n'
            'name: x\n'
            'description: foo\n'
            'version: 1.2.3\n'
            'argument-hint: "[--fast] <target>"\n'
            'disable-model-invocation: true\n'
            'unknown: bar\n'
            '---\n',
        '/s/x',
        '/s/x/SKILL.md',
        SkillSource.global,
      );
      expect(result.warnings, isEmpty);
      expect(result.meta.argumentHint, '[--fast] <target>');
      expect(result.meta.disableModelInvocation, isTrue);
      expect(result.meta.metadata['version'], '1.2.3');
      expect(result.meta.metadata['unknown'], 'bar');
    });

    test('strips UTF-8 BOM before frontmatter delimiter', () {
      final result = parseSkillFrontmatterWithWarnings(
        '\uFEFF---\nname: bom-skill\ndescription: Works with BOM.\n---\nbody',
        '/s/bom-skill',
        '/s/bom-skill/SKILL.md',
        SkillSource.global,
      );
      expect(result.meta.name, 'bom-skill');
      expect(result.warnings, isEmpty);
    });

    test('single char name is valid', () {
      final meta = parseSkillFrontmatter(
        '---\nname: x\ndescription: foo\n---\n',
        '/s/x',
        '/s/x/SKILL.md',
        SkillSource.global,
      );
      expect(meta.name, 'x');
    });

    test('accepts skillDir with trailing slash', () {
      final meta = parseSkillFrontmatter(
        '---\nname: my-skill\ndescription: A test skill.\n---\nbody',
        '/s/my-skill/',
        '/s/my-skill/SKILL.md',
        SkillSource.global,
      );
      expect(meta.name, 'my-skill');
    });
  });
}
