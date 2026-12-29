import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

import '../_helpers/test_config.dart';

void main() {
  group('LlmClientFactory.createFor', () {
    test('returns AnthropicClient for anthropic/<model>', () {
      final config = testConfig(env: {'ANTHROPIC_API_KEY': 'sk-anthropic'});
      final factory = LlmClientFactory(config);
      final client = factory.createFor(
        ModelRef.parse('anthropic/claude-sonnet-4.6'),
        systemPrompt: 'test',
      );
      expect(client, isA<AnthropicClient>());
    });

    test('returns OpenAiResponsesClient for reasoning OpenAI models', () {
      final config = testConfig(env: {'OPENAI_API_KEY': 'sk-openai'});
      final factory = LlmClientFactory(config);
      final client = factory.createFor(
        ModelRef.parse('openai/gpt-6.2-sol'),
        systemPrompt: 'test',
      );
      expect(client, isA<OpenAiResponsesClient>());
    });

    test('returns OpenAiClient for groq/gpt-oss-120b', () {
      final config = testConfig(env: {'GROQ_API_KEY': 'sk-groq'});
      final factory = LlmClientFactory(config);
      final client = factory.createFor(
        ModelRef.parse('groq/gpt-oss-120b'),
        systemPrompt: 'test',
      );
      expect(client, isA<OpenAiClient>());
    });

    test('returns OllamaClient for ollama (native adapter, api_key: none)', () {
      final config = testConfig();
      final factory = LlmClientFactory(config);
      final client = factory.createFor(
        ModelRef.parse('ollama/qwen2.5-coder:32b'),
        systemPrompt: 'test',
      );
      expect(client, isA<OllamaClient>());
    });

    test('unknown provider throws ConfigError', () {
      final config = testConfig();
      final factory = LlmClientFactory(config);
      expect(
        () => factory.createFor(
          ModelRef.parse('nope/whatever'),
          systemPrompt: '',
        ),
        throwsA(isA<ConfigError>()),
      );
    });

    test(
      'threads stable default and explicit promptCacheKey to OpenAI clients',
      () {
        final config = testConfig(
          activeModel: ModelRef.parse('openai/gpt-6.2-sol'),
          env: {'OPENAI_API_KEY': 'sk-openai'},
        );
        final factoryA = LlmClientFactory(config);
        final factoryB = LlmClientFactory(config);

        final first = factoryA.createFromConfig(
          systemPrompt: 'sys',
        ) as OpenAiResponsesClient;
        final second = factoryA.createFor(
          ModelRef.parse('openai/gpt-6.2-sol'),
          systemPrompt: 'sys',
        ) as OpenAiResponsesClient;
        final otherFactory = factoryB.createFromConfig(
          systemPrompt: 'sys',
        ) as OpenAiResponsesClient;
        final explicit = factoryA.createFromConfig(
          systemPrompt: 'sys',
          promptCacheKey: 'session-custom-key',
        ) as OpenAiResponsesClient;

        expect(first.promptCacheKey, isNotNull);
        expect(first.promptCacheKey, isNotEmpty);
        expect(second.promptCacheKey, first.promptCacheKey);
        expect(otherFactory.promptCacheKey, isNot(first.promptCacheKey));
        expect(explicit.promptCacheKey, 'session-custom-key');
      },
    );
  });
}
