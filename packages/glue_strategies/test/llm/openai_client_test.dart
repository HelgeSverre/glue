import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'dart:convert';

Future<List<LlmChunk>> drain(Stream<LlmChunk> s) => s.toList();

void main() {
  group('OpenAiClient reasoning request mapping', () {
    test('maps Off to OpenRouter none and excludes hidden thoughts', () async {
      Map<String, dynamic>? requestBody;
      final client = OpenAiClient(
        apiKey: 'test',
        model: 'model',
        systemPrompt: '',
        baseUrl: 'https://example.test/v1',
        profile: CompatibilityProfile.openrouter,
        reasoning: const ReasoningConfig(effort: ReasoningEffort.off),
        requestClientFactory: () => MockClient((request) async {
          requestBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('data: [DONE]\n\n', 200);
        }),
      );

      await client.stream(const []).toList();

      expect(requestBody?['reasoning'], {'effort': 'none', 'exclude': true});
    });

    test('uses Groq parsed reasoning with tools-safe effort', () async {
      Map<String, dynamic>? requestBody;
      final client = OpenAiClient(
        apiKey: 'test',
        model: 'model',
        systemPrompt: '',
        baseUrl: 'https://example.test/openai/v1',
        profile: CompatibilityProfile.groq,
        reasoning: const ReasoningConfig(effort: ReasoningEffort.high),
        requestClientFactory: () => MockClient((request) async {
          requestBody = jsonDecode(request.body) as Map<String, dynamic>;
          return http.Response('data: [DONE]\n\n', 200);
        }),
      );

      await client.stream(const []).toList();

      expect(requestBody?['reasoning_effort'], 'high');
      expect(requestBody?['reasoning_format'], 'parsed');
    });

    test(
      'uses Groq include_reasoning instead of reasoning_format for gpt-oss',
      () async {
        Map<String, dynamic>? requestBody;
        final client = OpenAiClient(
          apiKey: 'test',
          model: 'openai/gpt-oss-120b',
          systemPrompt: '',
          baseUrl: 'https://example.test/openai/v1',
          profile: CompatibilityProfile.groq,
          reasoning: const ReasoningConfig(
            effort: ReasoningEffort.high,
            showThoughts: true,
          ),
          requestClientFactory: () => MockClient((request) async {
            requestBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response('data: [DONE]\n\n', 200);
          }),
        );

        await client.stream(const []).toList();

        expect(requestBody?['reasoning_effort'], 'high');
        expect(requestBody?['include_reasoning'], isTrue);
        expect(requestBody?.containsKey('reasoning_format'), isFalse);
      },
    );
  });

  group('OpenAiClient maxOutputTokens and no-auth headers', () {
    test('forwards maxOutputTokens as max_completion_tokens on openai/groq '
        'and max_tokens on vllm/openrouter/mistral', () async {
      for (final (profile, expectedKey) in [
        (CompatibilityProfile.openai, 'max_completion_tokens'),
        (CompatibilityProfile.groq, 'max_completion_tokens'),
        (CompatibilityProfile.vllm, 'max_tokens'),
        (CompatibilityProfile.openrouter, 'max_tokens'),
        (CompatibilityProfile.mistral, 'max_tokens'),
      ]) {
        Map<String, dynamic>? requestBody;
        final client = OpenAiClient(
          apiKey: 'test',
          model: 'model',
          systemPrompt: '',
          baseUrl: 'https://example.test/v1',
          profile: profile,
          maxOutputTokens: 8192,
          requestClientFactory: () => MockClient((request) async {
            requestBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response('data: [DONE]\n\n', 200);
          }),
        );

        await client.stream(const []).toList();

        expect(requestBody?[expectedKey], 8192, reason: 'profile=$profile');
      }
    });

    test('omits Authorization header when apiKey is empty', () async {
      Map<String, String>? headers;
      final client = OpenAiClient(
        apiKey: '',
        model: 'qwen4-35b-a3b',
        systemPrompt: '',
        baseUrl: 'http://127.0.0.1:7420/v1',
        requestClientFactory: () => MockClient((request) async {
          headers = request.headers;
          return http.Response('data: [DONE]\n\n', 200);
        }),
      );

      await client.stream(const []).toList();

      expect(headers?.containsKey('Authorization'), isFalse);
    });
  });

  group('OpenAiClient prompt_cache_key routing', () {
    test(
      'sends prompt_cache_key on native CompatibilityProfile.openai',
      () async {
        Map<String, dynamic>? requestBody;
        final client = OpenAiClient(
          apiKey: 'test',
          model: 'gpt-5.4',
          systemPrompt: 'sys',
          baseUrl: 'https://api.openai.com/v1',
          profile: CompatibilityProfile.openai,
          promptCacheKey: 'glue-session-123',
          requestClientFactory: () => MockClient((request) async {
            requestBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response('data: [DONE]\n\n', 200);
          }),
        );

        await client.stream([Message.user('hi')]).toList();

        expect(requestBody?['prompt_cache_key'], 'glue-session-123');
      },
    );

    test('omits prompt_cache_key when null or empty', () async {
      for (final key in [null, '']) {
        Map<String, dynamic>? requestBody;
        final client = OpenAiClient(
          apiKey: 'test',
          model: 'gpt-5.4',
          systemPrompt: 'sys',
          baseUrl: 'https://api.openai.com/v1',
          profile: CompatibilityProfile.openai,
          promptCacheKey: key,
          requestClientFactory: () => MockClient((request) async {
            requestBody = jsonDecode(request.body) as Map<String, dynamic>;
            return http.Response('data: [DONE]\n\n', 200);
          }),
        );

        await client.stream([Message.user('hi')]).toList();

        expect(
          requestBody?.containsKey('prompt_cache_key'),
          isFalse,
          reason: 'key=$key',
        );
      }
    });

    test(
      'omits prompt_cache_key for non-OpenAI compatibility profiles',
      () async {
        for (final profile in [
          CompatibilityProfile.groq,
          CompatibilityProfile.openrouter,
          CompatibilityProfile.vllm,
          CompatibilityProfile.mistral,
        ]) {
          Map<String, dynamic>? requestBody;
          final client = OpenAiClient(
            apiKey: 'test',
            model: 'model',
            systemPrompt: 'sys',
            baseUrl: 'https://example.test/v1',
            profile: profile,
            promptCacheKey: 'glue-session-123',
            requestClientFactory: () => MockClient((request) async {
              requestBody = jsonDecode(request.body) as Map<String, dynamic>;
              return http.Response('data: [DONE]\n\n', 200);
            }),
          );

          await client.stream([Message.user('hi')]).toList();

          expect(
            requestBody?.containsKey('prompt_cache_key'),
            isFalse,
            reason: 'profile=$profile must not receive prompt_cache_key',
          );
        }
      },
    );
  });

  group('OpenAiClient.parseStreamEvents finish_reason=length', () {
    test('emits LlmNoticeChunk when text response is truncated', () async {
      final events = Stream<Map<String, dynamic>>.fromIterable([
        {
          'choices': [
            {
              'delta': {'content': 'partial answer'},
              'finish_reason': null,
            },
          ],
        },
        {
          'choices': [
            {'delta': <String, dynamic>{}, 'finish_reason': 'length'},
          ],
        },
      ]);

      final chunks = await drain(OpenAiClient.parseStreamEvents(events));
      expect(chunks.whereType<TextDelta>().single.text, 'partial answer');
      final notice = chunks.whereType<LlmNoticeChunk>().single;
      expect(notice.kind, 'warning');
      expect(notice.message, contains('finish_reason=length'));
    });

    test('throws when stream is truncated mid-tool-call', () async {
      final events = Stream<Map<String, dynamic>>.fromIterable([
        {
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'call_1',
                    'function': {
                      'name': 'write_file',
                      'arguments': '{"path":"a.txt","content":"cut off',
                    },
                  },
                ],
              },
              'finish_reason': null,
            },
          ],
        },
        {
          'choices': [
            {'delta': <String, dynamic>{}, 'finish_reason': 'length'},
          ],
        },
      ]);

      await expectLater(
        drain(OpenAiClient.parseStreamEvents(events)),
        throwsA(
          isA<Exception>().having(
            (e) => e.toString(),
            'message',
            contains('truncated mid-tool-call'),
          ),
        ),
      );
    });
  });

  group('OpenAiClient.parseStreamEvents usage (H3)', () {
    test(
      'subtracts OpenAI cached_tokens from prompt_tokens for inputTokens',
      () async {
        final events = Stream<Map<String, dynamic>>.fromIterable([
          {
            'choices': <dynamic>[],
            'usage': {
              'prompt_tokens': 10000,
              'completion_tokens': 42,
              'prompt_tokens_details': {'cached_tokens': 8000},
            },
          },
        ]);

        final chunks = await drain(OpenAiClient.parseStreamEvents(events));
        final usage = chunks.whereType<UsageInfo>().single;

        // prompt_tokens is a SUPERSET of cached_tokens on OpenAI, so the
        // uncached input must exclude the cache reads.
        expect(usage.inputTokens, 2000);
        expect(usage.cacheReadTokens, 8000);
        expect(usage.outputTokens, 42);
      },
    );

    test('clamps to zero when cached_tokens exceeds prompt_tokens', () async {
      final events = Stream<Map<String, dynamic>>.fromIterable([
        {
          'choices': <dynamic>[],
          'usage': {
            'prompt_tokens': 100,
            'completion_tokens': 1,
            'prompt_tokens_details': {'cached_tokens': 500},
          },
        },
      ]);
      final chunks = await drain(OpenAiClient.parseStreamEvents(events));
      final usage = chunks.whereType<UsageInfo>().single;
      expect(usage.inputTokens, 0);
      expect(usage.cacheReadTokens, 500);
    });

    test('no cache details leaves inputTokens == prompt_tokens', () async {
      final events = Stream<Map<String, dynamic>>.fromIterable([
        {
          'choices': <dynamic>[],
          'usage': {'prompt_tokens': 123, 'completion_tokens': 7},
        },
      ]);
      final chunks = await drain(OpenAiClient.parseStreamEvents(events));
      final usage = chunks.whereType<UsageInfo>().single;
      expect(usage.inputTokens, 123);
      expect(usage.cacheReadTokens, isNull);
    });
  });

  group('OpenAiClient.parseStreamEvents tool calls (L17)', () {
    test('flushes accumulated tool calls when stream ends without a '
        'finish_reason chunk', () async {
      final events = Stream<Map<String, dynamic>>.fromIterable([
        {
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'id': 'call_1',
                    'function': {'name': 'read_file', 'arguments': '{"path":'},
                  },
                ],
              },
              'finish_reason': null,
            },
          ],
        },
        {
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    'index': 0,
                    'function': {'arguments': '"a.txt"}'},
                  },
                ],
              },
              'finish_reason': null,
            },
          ],
        },
        // Stream ends here — no finish_reason == 'tool_calls' chunk arrives.
      ]);

      final chunks = await drain(OpenAiClient.parseStreamEvents(events));
      final completed = chunks.whereType<ToolCallComplete>().toList();
      expect(completed, hasLength(1));
      expect(completed.single.toolCall.name, 'read_file');
      expect(completed.single.toolCall.arguments, {'path': 'a.txt'});
    });

    test('defaults a missing tool-call delta index to 0 (no throw)', () async {
      final events = Stream<Map<String, dynamic>>.fromIterable([
        {
          'choices': [
            {
              'delta': {
                'tool_calls': [
                  {
                    // No 'index' key — some OpenAI-compatible servers omit it.
                    'id': 'call_x',
                    'function': {'name': 'ls', 'arguments': '{}'},
                  },
                ],
              },
              'finish_reason': null,
            },
          ],
        },
      ]);

      final chunks = await drain(OpenAiClient.parseStreamEvents(events));
      final completed = chunks.whereType<ToolCallComplete>().toList();
      expect(completed, hasLength(1));
      expect(completed.single.toolCall.name, 'ls');
    });
  });
}
