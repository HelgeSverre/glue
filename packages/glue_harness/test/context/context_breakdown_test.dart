import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:test/test.dart';

class _SchemaTool extends Tool {
  _SchemaTool(this._name, this._description);

  final String _name;
  final String _description;

  @override
  String get name => _name;

  @override
  String get description => _description;

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'query',
      type: 'string',
      description: 'Query text to look up.',
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async =>
      ToolResult(content: 'ok');
}

void main() {
  group('buildContextBreakdown', () {
    test('attributes prompt sections, eager/deferred tools, and savings', () {
      final promptResult = PromptBuildResult(
        prompt: 'x' * 4000,
        baseSystemChars: 1200,
        guidanceFiles: const [
          GuidanceFileMetrics(label: 'AGENTS.md', chars: 800),
          GuidanceFileMetrics(label: 'cli/AGENTS.md', chars: 400),
        ],
        skillsChars: 400,
        fullSkillsXmlChars: 6400,
        skillsIndexMode: 'compact',
        visibleSkillCount: 40,
        projectSkillCount: 3,
        deferredHintChars: 200,
        projectContextChars: 0,
      );

      final eagerTools = [_SchemaTool('read_file', 'Read a file.')];
      final deferred = DeferredToolCatalog()
        ..registerAll([
          _SchemaTool('web_search', 'Search the web for docs and issues.'),
          _SchemaTool('web_fetch', 'Fetch a URL and extract markdown.'),
        ]);

      const budget = ContextBudget(
        contextWindowTokens: 65536,
        maxOutputTokens: 8192,
        reserveTokens: 16000,
        keepRecentTokens: 16384,
      );

      final breakdown = buildContextBreakdown(
        conversation: [
          Message.user('Explain how lazy context works.'),
          Message.assistant(text: 'It defers schemas and compacts skills.'),
        ],
        eagerTools: eagerTools,
        promptBreakdown: promptResult,
        deferredTools: deferred,
        fallbackBudget: budget,
      );

      expect(breakdown.baseSystemTokens, 300);
      expect(breakdown.guidanceTokens, 300);
      expect(breakdown.guidanceFiles.map((f) => f.label).toList(), [
        'AGENTS.md',
        'cli/AGENTS.md',
      ]);
      expect(breakdown.skillsTokens, 100);
      expect(breakdown.skillsSavedTokens, 1500);
      expect(breakdown.skillsIndexMode, 'compact');
      expect(breakdown.visibleSkillCount, 40);
      expect(breakdown.deferredHintTokens, 50);
      expect(breakdown.eagerToolCount, 1);
      expect(breakdown.deferredToolCount, 2);
      expect(breakdown.deferredToolsSavedTokens, greaterThan(0));
      expect(
        breakdown.totalSavedTokens,
        breakdown.skillsSavedTokens + breakdown.deferredToolsSavedTokens,
      );
      expect(breakdown.activeMessageCount, 2);
      expect(breakdown.totalMessageCount, 2);
      expect(breakdown.hasCompaction, isFalse);
      expect(
        breakdown.overheadTokens,
        breakdown.baseSystemTokens +
            breakdown.guidanceTokens +
            breakdown.skillsTokens +
            breakdown.deferredHintTokens +
            breakdown.toolSchemasTokens,
      );
      expect(
        breakdown.localEstimatedTokens,
        breakdown.overheadTokens + breakdown.conversationTokens,
      );
      expect(breakdown.effectiveUsedTokens, breakdown.localEstimatedTokens);
      expect(breakdown.anchoredProviderTokens, isNull);
      expect(
        breakdown.remainingBeforeCompact,
        budget.compactAt - breakdown.effectiveUsedTokens,
      );
    });

    test('falls back to fallbackSystemPrompt when promptBreakdown is null', () {
      final breakdown = buildContextBreakdown(
        conversation: const [],
        eagerTools: const [],
        fallbackSystemPrompt: 'a' * 400,
        fallbackBudget: const ContextBudget(
          contextWindowTokens: 32768,
          maxOutputTokens: 4096,
          reserveTokens: 8000,
          keepRecentTokens: 8000,
        ),
      );

      expect(breakdown.baseSystemTokens, 100);
      expect(breakdown.guidanceTokens, 0);
      expect(breakdown.skillsTokens, 0);
      expect(breakdown.skillsIndexMode, 'none');
      expect(breakdown.deferredHintTokens, 0);
    });

    test('reflects compaction active view and anchored provider occupancy', () {
      const budget = ContextBudget(
        contextWindowTokens: 65536,
        maxOutputTokens: 8192,
        reserveTokens: 16000,
        keepRecentTokens: 16384,
      );
      final cm = ContextManager.standard(budget: budget);
      cm.restoreCompaction(
        const CompactionRecord(
          summary: '## Objective\nCompact test summary.',
          firstKeptMessageIndex: 4,
          tokensBefore: 12000,
          tokensAfter: 1200,
          reason: 'manual',
        ),
      );
      cm.estimator.recordProviderUsage(
        UsageInfo(inputTokens: 4500, outputTokens: 500),
        sentMessageCount: 3,
      );

      final conversation = [
        Message.user('turn 1'),
        Message.assistant(text: 'reply 1'),
        Message.user('turn 2'),
        Message.assistant(text: 'reply 2'),
        Message.user('turn 3'),
        Message.assistant(text: 'reply 3'),
      ];

      final breakdown = buildContextBreakdown(
        conversation: conversation,
        eagerTools: const [],
        contextManager: cm,
      );

      expect(breakdown.hasCompaction, isTrue);
      expect(breakdown.totalMessageCount, 6);
      // Checkpoint user/assistant pair + 2 kept messages = 4 active msgs.
      expect(breakdown.activeMessageCount, lessThan(6));
      expect(breakdown.anchoredProviderTokens, 5000);
      expect(breakdown.effectiveUsedTokens, 5000);
    });
  });

  group('formatContextBreakdown & toJson', () {
    test(
      'formats compact skills savings, deferred tool savings, and compaction',
      () {
        const breakdown = ContextBreakdown(
          baseSystemTokens: 420,
          guidanceTokens: 310,
          guidanceFiles: [(label: 'AGENTS.md', tokens: 310)],
          skillsTokens: 180,
          skillsSavedTokens: 4200,
          skillsIndexMode: 'compact',
          visibleSkillCount: 38,
          deferredHintTokens: 60,
          toolSchemasTokens: 1250,
          eagerToolCount: 9,
          deferredToolCount: 14,
          deferredToolsSavedTokens: 3500,
          conversationTokens: 2100,
          activeMessageCount: 4,
          totalMessageCount: 16,
          hasCompaction: true,
          contextWindowTokens: 65536,
          compactAtTokens: 49536,
          reserveTokens: 16000,
          anchoredProviderTokens: 4400,
        );

        final text = formatContextBreakdown(
          breakdown,
          modelLabel: 'malm/qwen4-35b-a3b',
        );

        expect(text, startsWith('· Context breakdown · malm/qwen4-35b-a3b'));
        expect(text, contains('compact at'));
        expect(text, contains('headroom'));
        expect(text, contains('AGENTS.md'));
        expect(text, contains('38 skills · compact index, saved ~4.20k'));
        expect(text, contains('9 eager · 14 deferred, saved ~3.50k'));
        expect(text, contains('4 active of 16 msgs · compacted'));
        expect(
          text,
          contains(
            '✓ Lazy context saved ~7.70k tokens on Turn 1 '
            '(prefix cache preserved)',
          ),
        );

        final json = breakdown.toJson();
        expect(json['baseSystem'], 420);
        expect(json['guidance'], 310);
        expect(json['guidanceFiles'], [
          {'label': 'AGENTS.md', 'tokens': 310},
        ]);
        expect(json['skills'], 180);
        expect(json['skillsSaved'], 4200);
        expect(json['skillsMode'], 'compact');
        expect(json['visibleSkillCount'], 38);
        expect(json['deferredHint'], 60);
        expect(json['tools'], 1250);
        expect(json['eagerToolCount'], 9);
        expect(json['deferredToolCount'], 14);
        expect(json['deferredToolsSaved'], 3500);
        expect(json['conversation'], 2100);
        expect(json['activeMessages'], 4);
        expect(json['totalMessages'], 16);
        expect(json['hasCompaction'], isTrue);
        expect(json['overhead'], 420 + 310 + 180 + 60 + 1250);
        expect(json['estimated'], 420 + 310 + 180 + 60 + 1250 + 2100);
        expect(json['effective'], 4400);
        expect(json['anchored'], 4400);
        expect(json['totalSaved'], 7700);
        expect(json['contextWindow'], 65536);
        expect(json['compactAt'], 49536);
        expect(json['reserve'], 16000);
        expect(json['remainingBeforeCompact'], 49536 - 4400);
      },
    );

    test('uses warning glyph ! when occupancy is >= 85%', () {
      const high = ContextBreakdown(
        baseSystemTokens: 500,
        guidanceTokens: 0,
        guidanceFiles: [],
        skillsTokens: 200,
        skillsSavedTokens: 0,
        skillsIndexMode: 'full',
        visibleSkillCount: 3,
        deferredHintTokens: 0,
        toolSchemasTokens: 1000,
        eagerToolCount: 8,
        deferredToolCount: 0,
        deferredToolsSavedTokens: 0,
        conversationTokens: 8600,
        activeMessageCount: 10,
        totalMessageCount: 10,
        hasCompaction: false,
        contextWindowTokens: 10000,
        compactAtTokens: 8500,
        reserveTokens: 1500,
      );

      final text = formatContextBreakdown(high);
      expect(text, startsWith('! Context breakdown · '));
      expect(text, contains('3 skills · full XML'));
      expect(text, contains('8 eager'));
      expect(text, isNot(contains('Lazy context saved')));
      expect(high.toJson().containsKey('anchored'), isFalse);
    });
  });
}
