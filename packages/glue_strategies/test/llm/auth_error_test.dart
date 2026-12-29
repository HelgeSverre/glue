import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:glue_strategies/src/llm/retry.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  group('LLM authentication error handling', () {
    test(
      'sendAndStream throws ProviderAuthException on HTTP 401 and 403',
      () async {
        for (final status in const [401, 403]) {
          final client = OpenAiClient(
            apiKey: 'sk-expired',
            model: 'gpt-5.6-sol',
            baseUrl: 'https://api.openai.com/v1',
            systemPrompt: 'sys',
            requestClientFactory: () => MockClient.streaming((req, body) async {
              return http.StreamedResponse(
                Stream.value(
                  '{"error":{"message":"Incorrect API key provided"}}'
                      .codeUnits,
                ),
                status,
              );
            }),
          );

          await expectLater(
            client.stream([Message.user('hi')]).toList(),
            throwsA(
              isA<ProviderAuthException>()
                  .having((e) => e.statusCode, 'statusCode', status)
                  .having(
                    (e) => e.toString(),
                    'message',
                    allOf(
                      contains('API error $status'),
                      contains('/provider add openai'),
                      contains('Incorrect API key provided'),
                    ),
                  ),
            ),
          );
        }
      },
    );

    test('isTransientLlmError never retries ProviderAuthException', () {
      const authErr = ProviderAuthException(
        providerId: 'openai',
        statusCode: 401,
        message: 'OpenAI API error 401: authentication failed',
      );
      expect(isTransientLlmError(authErr), isFalse);
    });
  });
}
