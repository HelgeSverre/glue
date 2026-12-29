/// Integration test: the bundled reference catalog at
/// `docs/reference/models.yaml` must parse and reflect the designed shape.
///
/// This test is the safety net between the source-of-truth YAML and the
/// codegen output. If it breaks, either the YAML changed intentionally (update
/// this test) or the parser regressed (fix the parser).
library;

import 'dart:io';

import 'package:glue_harness/glue_harness.dart';
import 'package:glue_core/glue_core.dart';
import 'package:test/test.dart';

void main() {
  group('reference catalog (docs/reference/models.yaml)', () {
    final yaml = File('../docs/reference/models.yaml').readAsStringSync();
    final catalog = parseCatalogYaml(yaml);

    test('has expected version and defaults', () {
      expect(catalog.version, 1);
      expect(catalog.defaults.model, 'anthropic/claude-sonnet-5-6');
      expect(catalog.defaults.smallModel, 'openai/gpt-6-luna');
      expect(catalog.defaults.localModel, 'ollama/qwen3.8:27b');
    });

    test('declares core capability descriptions', () {
      expect(
        catalog.capabilities.keys,
        containsAll(['chat', 'tools', 'vision', 'coding']),
      );
    });

    test('has the expected provider set', () {
      expect(
        catalog.providers.keys.toSet(),
        containsAll([
          'anthropic',
          'openai',
          'gemini',
          'opencode-go',
          'mistral',
          'groq',
          'ollama',
          'copilot',
          'openrouter',
        ]),
      );
    });

    test('anthropic provider includes only latest flagship Claude lineup', () {
      final anthropic = catalog.providers['anthropic']!;
      expect(
        anthropic.models.keys,
        unorderedEquals([
          'claude-fable-5-2',
          'claude-opus-5-6',
          'claude-sonnet-5-6',
          'claude-haiku-5-5',
        ]),
      );
      for (final model in anthropic.models.values) {
        expect(model.contextWindow, 1000000);
        expect(model.maxOutputTokens, 128000);
        expect(model.capabilities, containsAll(['chat', 'tools', 'vision']));
      }
      // Recommended is used sparingly for standout daily-driver picks.
      expect(anthropic.models['claude-sonnet-5-6']!.recommended, isTrue);
      expect(anthropic.models['claude-opus-5-6']!.recommended, isTrue);
      expect(anthropic.models['claude-fable-5-2']!.recommended, isFalse);
      expect(anthropic.models['claude-haiku-5-5']!.recommended, isFalse);
      // Legacy predecessors are pruned from the trimmed flagship catalog.
      expect(anthropic.models.containsKey('claude-sonnet-5'), isFalse);
      expect(anthropic.models.containsKey('claude-sonnet-4-6'), isFalse);
      expect(anthropic.models.containsKey('claude-haiku-4-5'), isFalse);
      expect(anthropic.models.containsKey('claude-opus-4-7'), isFalse);
    });

    test('anthropic defaults point at Claude Sonnet 5.6', () {
      final anthropic = catalog.providers['anthropic']!;
      final sonnet = anthropic.models['claude-sonnet-5-6']!;
      expect(catalog.defaults.model, 'anthropic/claude-sonnet-5-6');
      expect(sonnet.isDefault, isTrue);
      expect(sonnet.apiId, 'claude-sonnet-5-6');
      expect(sonnet.capabilities, contains('tools'));
    });

    test('reasoning efforts match provider API constraints', () {
      final anthropic = catalog.providers['anthropic']!;
      final openai = catalog.providers['openai']!;
      final gemini = catalog.providers['gemini']!;
      // Always-on adaptive thinking models reject `off`.
      for (final id in [
        'claude-fable-5-2',
        'claude-opus-5-6',
        'claude-sonnet-5-6',
      ]) {
        expect(
          anthropic.models[id]!.reasoning!.efforts,
          isNot(contains(ReasoningEffort.off)),
        );
      }
      expect(
        anthropic.models['claude-haiku-5-5']!.reasoning!.efforts,
        contains(ReasoningEffort.off),
      );
      // GPT-6.2 Sol & 6.3 Astra require Responses API and reject `off`.
      expect(openai.models['gpt-6.2-sol']!.reasoning!.transport, 'responses');
      expect(
        openai.models['gpt-6.2-sol']!.reasoning!.efforts,
        isNot(contains(ReasoningEffort.off)),
      );
      expect(
        openai.models['gpt-6-luna']!.reasoning!.efforts,
        contains(ReasoningEffort.off),
      );
      // Gemini 4 Carbon & Neon omit `minimal`; Helium supports `minimal`..`xhigh`.
      expect(
        gemini.models['gemini-4-carbon']!.reasoning!.efforts,
        isNot(contains(ReasoningEffort.minimal)),
      );
      expect(
        gemini.models['gemini-helium']!.reasoning!.efforts,
        containsAll([ReasoningEffort.minimal, ReasoningEffort.xhigh]),
      );
    });

    test('openai catalog trims retired o3 and legacy GPT-5 models', () {
      final openai = catalog.providers['openai']!;
      expect(
        openai.models.keys,
        unorderedEquals([
          'gpt-6.3-astra',
          'gpt-6.2-sol',
          'gpt-6.1-terra',
          'gpt-6-luna',
        ]),
      );
      expect(openai.models['gpt-6.2-sol']!.isDefault, isTrue);
      expect(openai.models.containsKey('o3'), isFalse);
      expect(openai.models.containsKey('gpt-5.4-nano'), isFalse);
    });

    test('gemini catalog trims deprecated 3.5-flash and old previews', () {
      final gemini = catalog.providers['gemini']!;
      expect(
        gemini.models.keys,
        unorderedEquals([
          'gemini-4-carbon',
          'gemini-4-neon',
          'gemini-helium',
          'gemini-3.5-flash-lite',
        ]),
      );
      expect(gemini.models['gemini-helium']!.isDefault, isTrue);
      expect(gemini.auth.helpUrl, 'https://aistudio.google.com/apikey');
      expect(gemini.models.containsKey('gemini-3.5-flash'), isFalse);
    });

    test(
      'opencode-go provider ships DeepSeek V4.1 Flash as recommended default',
      () {
        final opencodeGo = catalog.providers['opencode-go']!;
        expect(opencodeGo.adapter, 'openai');
        expect(opencodeGo.enabled, isTrue);
        expect(
          opencodeGo.baseUrl,
          'https://opencode.ai/inference/go/openai/v1',
        );
        expect(opencodeGo.auth.envVar, 'OPENCODE_API_KEY');
        final flash = opencodeGo.models['deepseek-v4.1-flash']!;
        expect(flash.isDefault, isTrue);
        expect(flash.recommended, isTrue);
        expect(flash.contextWindow, 1000000);
        expect(
          flash.capabilities,
          containsAll(['chat', 'tools', 'vision', 'reasoning']),
        );
      },
    );

    test('recommended tag is used sparingly across the catalog', () {
      final allModels = catalog.providers.values
          .expand((p) => p.models.values)
          .toList();
      final recommended = allModels.where((m) => m.recommended).length;
      expect(recommended, greaterThanOrEqualTo(8));
      expect(recommended, lessThan(allModels.length ~/ 2));
    });

    test('mistral catalog drops deprecated medium-3-5 and enforces Large 4 reasoning', () {
      final mistral = catalog.providers['mistral']!;
      final large = mistral.models['mistral-large-4']!;
      final flash = mistral.models['mistral-5-flash']!;
      final nano = mistral.models['mistral-5-nano']!;
      final small = mistral.models['mistral-small-2603']!;

      expect(
        mistral.models.keys,
        unorderedEquals([
          'mistral-large-4',
          'mistral-5-flash',
          'mistral-5-nano',
          'mistral-small-2603',
        ]),
      );
      expect(large.isDefault, isTrue);
      expect(large.contextWindow, 1048576);
      expect(large.capabilities, containsAll(['tools', 'vision', 'reasoning']));
      expect(
        large.reasoning!.efforts,
        unorderedEquals([
          ReasoningEffort.auto,
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
        ]),
      );
      expect(large.reasoning!.efforts, isNot(contains(ReasoningEffort.off)));
      expect(large.reasoning!.transport, 'mistral_effort');
      expect(flash.contextWindow, 1048576);
      expect(nano.contextWindow, 1048576);
      expect(small.contextWindow, 262144);
      expect(mistral.models.containsKey('mistral-medium-3-5'), isFalse);
    });

    test(
      'groq catalog drops shutdown llama-4-scout and defaults to gpt-oss-120b',
      () {
        final groq = catalog.providers['groq']!;
        expect(groq.adapter, 'openai');
        expect(groq.compatibility, 'groq');
        expect(
          groq.models.keys,
          unorderedEquals(['gpt-oss-120b', 'qwen3.8-27b', 'gpt-oss-20b']),
        );
        final flagship = groq.models['gpt-oss-120b']!;
        expect(flagship.isDefault, isTrue);
        expect(flagship.apiId, 'openai/gpt-oss-120b');
        expect(groq.models['qwen3.8-27b']!.apiId, 'qwen/qwen3.8-27b');
        expect(
          groq.models.containsKey('llama-4-scout-17b-16e-instruct'),
          isFalse,
        );
      },
    );

    test('copilot catalog uses dotted Claude IDs and drops retired models', () {
      final copilot = catalog.providers['copilot']!;
      expect(copilot.models['claude-sonnet-5.6']!.isDefault, isTrue);
      expect(copilot.models.containsKey('claude-opus-5.6'), isTrue);
      expect(copilot.models.containsKey('gpt-6.3-astra'), isTrue);
      expect(copilot.models.containsKey('gpt-6.1-terra'), isTrue);
      expect(copilot.models.containsKey('gemini-helium'), isTrue);
      expect(copilot.models.containsKey('gpt-5.3-codex'), isTrue);
      expect(copilot.models.containsKey('claude-sonnet-4-6'), isFalse);
      expect(copilot.models.containsKey('claude-opus-4-7'), isFalse);
      expect(copilot.models.containsKey('gpt-5.5'), isFalse);
      expect(copilot.models.containsKey('gemini-2.5-pro'), isFalse);
    });

    test('ollama provider uses api_key: none and current local lineup', () {
      final ollama = catalog.providers['ollama']!;
      expect(ollama.auth.kind, AuthKind.none);
      expect(ollama.baseUrl, startsWith('http://localhost:'));
      expect(ollama.models['qwen3.8:27b']!.isDefault, isTrue);
      expect(ollama.models.containsKey('qwen4:35b-a3b'), isTrue);
      expect(ollama.models.containsKey('gemma4:26b'), isTrue);
    });

    test(
      'openrouter declares required request headers and current flagships',
      () {
        final openrouter = catalog.providers['openrouter']!;
        expect(
          openrouter.requestHeaders,
          containsPair('HTTP-Referer', anything),
        );
        expect(openrouter.requestHeaders, containsPair('X-Title', anything));
        expect(
          openrouter.models['claude-sonnet-5.6']!.apiId,
          'anthropic/claude-sonnet-5.6',
        );
        expect(openrouter.models['gpt-6-luna']!.apiId, 'openai/gpt-6-luna');
        expect(
          openrouter.models['gemini-helium']!.apiId,
          'google/gemini-helium',
        );
      },
    );
  });
}
