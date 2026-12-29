import 'dart:io';

import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('SkillTool', () {
    late Directory tempDir;
    late SkillRuntime runtime;
    late SkillTool tool;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('skill_tool_test_');
      final skillsDir = p.join(tempDir.path, '.glue', 'skills');

      for (final name in ['code-review', 'tdd']) {
        final dir = Directory(p.join(skillsDir, name));
        dir.createSync(recursive: true);
        File(p.join(dir.path, 'SKILL.md')).writeAsStringSync(
          '---\nname: $name\ndescription: The $name skill.\n---\n\n'
          '# $name\n\nInstructions for $name.\n',
        );
      }

      runtime = SkillRuntime(
        cwd: tempDir.path,
        home: tempDir.path,
        extraPathsProvider: () => const [],
      );
      tool = SkillTool(runtime);
    });

    tearDown(() {
      tempDir.deleteSync(recursive: true);
    });

    test('name is skill', () {
      expect(tool.name, 'skill');
    });

    test('has optional name, query, and limit parameters', () {
      expect(tool.parameters.length, 3);
      expect(tool.parameters.map((p) => p.name).toList(), [
        'name',
        'query',
        'limit',
      ]);
      expect(tool.parameters.every((p) => !p.required), isTrue);
    });

    test('list skills when no name provided', () async {
      final result = (await tool.execute({})).content;
      expect(result, contains('Available skills'));
      expect(result, contains('code-review'));
      expect(result, contains('tdd'));
    });

    test('list skills when name is empty', () async {
      final result = (await tool.execute({'name': ''})).content;
      expect(result, contains('Available skills'));
    });

    test('activate skill returns body', () async {
      final result = (await tool.execute({'name': 'code-review'})).content;
      expect(result, contains('# Skill: code-review'));
      expect(result, contains('Instructions for code-review'));
    });

    test('activate unknown skill returns error', () async {
      final result = (await tool.execute({'name': 'nonexistent'})).content;
      expect(result, contains('Error'));
      expect(result, contains('not found'));
    });

    test('empty registry returns helpful message', () async {
      final emptyDir = Directory.systemTemp.createTempSync('skill_tool_empty_');
      addTearDown(() => emptyDir.deleteSync(recursive: true));

      final emptyRuntime = SkillRuntime(
        cwd: emptyDir.path,
        home: emptyDir.path,
        extraPathsProvider: () => const [],
      );
      final emptyTool = SkillTool(emptyRuntime);
      final result = (await emptyTool.execute({})).content;
      expect(result, contains('No skills available'));
      expect(result, contains('bundled Glue skills'));
    });

    test('list reflects skills added after startup', () async {
      final result1 = (await tool.execute({})).content;
      expect(result1, isNot(contains('new-skill')));

      final skillsDir = p.join(tempDir.path, '.glue', 'skills');
      final newDir = Directory(p.join(skillsDir, 'new-skill'));
      newDir.createSync(recursive: true);
      File(p.join(newDir.path, 'SKILL.md')).writeAsStringSync(
        '---\nname: new-skill\ndescription: A new one.\n---\nBody.\n',
      );

      final result2 = (await tool.execute({})).content;
      expect(result2, contains('new-skill'));
    });

    test('shows bundled source tag for bundled skills', () async {
      final bundledDir = Directory(p.join(tempDir.path, 'bundled'));
      final skillDir = Directory(p.join(bundledDir.path, 'builtin-skill'));
      skillDir.createSync(recursive: true);
      File(p.join(skillDir.path, 'SKILL.md')).writeAsStringSync(
        '---\nname: builtin-skill\ndescription: Built in.\n---\nBody.\n',
      );

      final builtinsRuntime = SkillRuntime(
        cwd: tempDir.path,
        home: tempDir.path,
        extraPathsProvider: () => const [],
        bundledPathsProvider: () => [bundledDir.path],
      );
      final builtinsTool = SkillTool(builtinsRuntime);

      final result = (await builtinsTool.execute({})).content;
      expect(result, contains('builtin-skill [bundled]'));
    });

    test('activation lists allowed tools and resources', () async {
      final skillDir = Directory(
        p.join(tempDir.path, '.glue', 'skills', 'resource-skill'),
      )..createSync(recursive: true);
      File(p.join(skillDir.path, 'SKILL.md')).writeAsStringSync(
        '---\nname: resource-skill\ndescription: Has resources.\nallowed-tools:\n  - Read\n  - Bash\n---\nBody.\n',
      );
      final scriptsDir = Directory(p.join(skillDir.path, 'scripts'))
        ..createSync();
      File(p.join(scriptsDir.path, 'run.sh')).writeAsStringSync('echo hi');

      final result = (await tool.execute({'name': 'resource-skill'})).content;
      expect(result, contains('Allowed tools: Read, Bash'));
      expect(result, contains('Resources:'));
      expect(result, contains(p.join('scripts', 'run.sh')));
      expect(result, contains('Relative paths resolve from:'));
    });

    test('list includes discovery diagnostics', () async {
      final badDir = Directory(
        p.join(tempDir.path, '.glue', 'skills', 'bad-skill'),
      )..createSync(recursive: true);
      File(p.join(badDir.path, 'SKILL.md')).writeAsStringSync('bad');

      final result = (await tool.execute({})).content;
      expect(result, contains('Diagnostics:'));
      expect(result, contains('invalid-skill'));
    });

    test(
      'query searches skills by keyword and ranks best match first',
      () async {
        final skillsDir = p.join(tempDir.path, '.glue', 'skills');
        final rustDir = Directory(p.join(skillsDir, 'idiomatic-rust'))
          ..createSync(recursive: true);
        File(p.join(rustDir.path, 'SKILL.md')).writeAsStringSync(
          '---\nname: idiomatic-rust\ndescription: Ownership-clean Rust patterns and clippy baseline.\n---\nBody.\n',
        );
        final sqlDir = Directory(p.join(skillsDir, 'sql-tuning'))
          ..createSync(recursive: true);
        File(p.join(sqlDir.path, 'SKILL.md')).writeAsStringSync(
          '---\nname: sql-tuning\ndescription: Optimize Postgres indexes and queries.\n---\nBody.\n',
        );

        final result = await tool.execute({'query': 'rust ownership'});
        expect(result.success, isTrue);
        expect(
          result.content,
          contains('Matched 1 skill for "rust ownership"'),
        );
        expect(result.content, contains('idiomatic-rust'));
        expect(result.content, isNot(contains('sql-tuning')));
        expect(result.metadata['query'], 'rust ownership');
        expect(result.metadata['match_count'], 1);
        expect(result.metadata['matches'], ['idiomatic-rust']);
      },
    );

    test('query respects limit parameter', () async {
      final result = await tool.execute({'query': 'skill', 'limit': 1});
      expect(result.success, isTrue);
      expect(result.metadata['match_count'], 1);
      expect((result.metadata['matches'] as List).length, 1);
    });

    test(
      'query returns available skills fallback when nothing matches',
      () async {
        final result = await tool.execute({'query': 'nonexistent-topic'});
        expect(result.success, isTrue);
        expect(
          result.content,
          contains('No skills matched "nonexistent-topic"'),
        );
        expect(result.content, contains('Available skills'));
        expect(result.content, contains('code-review'));
        expect(result.content, contains('tdd'));
        expect(result.metadata['match_count'], 0);
      },
    );

    test('query on empty registry returns helpful no-skills message', () async {
      final emptyDir = Directory.systemTemp.createTempSync('skill_q_empty_');
      addTearDown(() => emptyDir.deleteSync(recursive: true));
      final emptyTool = SkillTool(
        SkillRuntime(
          cwd: emptyDir.path,
          home: emptyDir.path,
          extraPathsProvider: () => const [],
        ),
      );
      final result = await emptyTool.execute({'query': 'rust'});
      expect(result.success, isTrue);
      expect(result.content, contains('No skills available'));
      expect(result.metadata['match_count'], 0);
    });
  });
}
