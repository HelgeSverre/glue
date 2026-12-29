import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

void main() {
  group('OverflowClassifier', () {
    test('classifies Anthropic prompt-too-long and 413 errors', () {
      final promptTooLong = OverflowClassifier.classify(
        Exception(
          'Anthropic API error 400: prompt is too long: 210000 > 200000',
        ),
      );
      expect(promptTooLong, isA<ContextOverflowException>());
      expect(promptTooLong!.provider, 'anthropic');
      expect(promptTooLong.isPayloadTooLarge, isFalse);

      final tooLarge = OverflowClassifier.classify(
        Exception('Anthropic API error 413: request_too_large'),
      );
      expect(tooLarge, isA<ContextOverflowException>());
      expect(tooLarge!.isPayloadTooLarge, isTrue);
    });

    test('classifies OpenAI and Malm context_length_exceeded errors', () {
      final malmErr = OverflowClassifier.classify(
        Exception(
          'OpenAI API error 400: {"error":{"message":"prompt exceeds 65536 '
          'token context window","type":"invalid_request_error", '
          '"code":"context_length_exceeded"}}',
        ),
      );
      expect(malmErr, isA<ContextOverflowException>());
      expect(malmErr!.isPayloadTooLarge, isFalse);

      final openaiErr = OverflowClassifier.classify(
        Exception(
          "This model's maximum context length is 128000 tokens. "
          'Please reduce the length of the messages.',
        ),
      );
      expect(openaiErr, isA<ContextOverflowException>());
    });

    test('classifies Gemini, Ollama, llama.cpp, Bedrock, and xAI overflows', () {
      for (final msg in const [
        'Gemini API error 400: input token count (1100000) exceeds the maximum',
        'Ollama API error 400: context length exceeded',
        'request exceeds the available context size',
        'input is too long for requested model',
        'maximum prompt length is 131072',
        'decoded body exceeds 33554432 bytes',
        'API error (413): body too big',
      ]) {
        expect(
          OverflowClassifier.classify(Exception(msg)),
          isNotNull,
          reason: 'Should classify: $msg',
        );
      }
    });

    test(
      'excludes rate limits, throttling, and max_tokens validation errors',
      () {
        for (final msg in const [
          'ThrottlingException: Too many tokens, please wait before trying again.',
          'API error 429: rate limit exceeded for tokens per minute',
          '429 Too Many Requests: too many tokens per day, please wait',
          'OpenAI API error 400: max_tokens must be less than 16384',
          'Anthropic API error 400: max_output_tokens exceeded allowed range',
          'Service unavailable: try again shortly',
          '401 Unauthorized',
          'SocketException: Connection refused',
        ]) {
          expect(
            OverflowClassifier.classify(Exception(msg)),
            isNull,
            reason: 'Should NOT classify as overflow: $msg',
          );
        }
      },
    );

    test('passes through existing ContextOverflowException untouched', () {
      const existing = ContextOverflowException(
        provider: 'malm',
        rawMessage: 'already classified',
      );
      expect(OverflowClassifier.classify(existing), same(existing));
    });
  });
}
