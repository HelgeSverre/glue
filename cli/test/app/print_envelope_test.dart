import 'dart:convert';

import 'package:glue/src/app/print_runner.dart';
import 'package:glue/src/commands/exit_codes.dart';
import 'package:test/test.dart';

void main() {
  group('ExitCodes', () {
    test('use the sysexits values scripts expect', () {
      expect(ExitCodes.ok, 0);
      expect(ExitCodes.failure, 1);
      expect(ExitCodes.usage, 64);
      expect(ExitCodes.software, 70);
      expect(ExitCodes.config, 78);
      expect(ExitCodes.interrupted, 130);
    });

    test('interrupted is 128 + SIGINT', () {
      expect(ExitCodes.interrupted, 128 + 2);
    });
  });

  group('PrintEnvelope', () {
    test('success shape carries session, model and conversation', () {
      final json = const PrintEnvelope(
        sessionId: 'sess-1',
        model: 'anthropic/claude',
        conversation: [
          {'type': 'user_message', 'text': 'hi'},
          {'type': 'assistant_message', 'text': 'hello'},
        ],
      ).toJson();

      expect(json, {
        'session_id': 'sess-1',
        'model': 'anthropic/claude',
        'conversation': [
          {'type': 'user_message', 'text': 'hi'},
          {'type': 'assistant_message', 'text': 'hello'},
        ],
      });
      expect(json, isNot(contains('error')));
      expect(json, isNot(contains('cancelled')));
    });

    test('failure shape adds the error string', () {
      final json = const PrintEnvelope(
        sessionId: null,
        model: 'm',
        conversation: [],
        error: 'boom',
      ).toJson();

      expect(json['error'], 'boom');
      expect(json['session_id'], isNull);
    });

    test('cancellation is explicit and survives serialisation', () {
      final encoded = const PrintEnvelope(
        sessionId: 's',
        model: 'm',
        conversation: [],
        cancelled: true,
      ).encode();
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      expect(decoded['cancelled'], isTrue);
    });

    test('encode produces pretty JSON that round-trips', () {
      const envelope = PrintEnvelope(
        sessionId: 's',
        model: 'm',
        conversation: [
          {'type': 'user_message', 'text': 'hi'},
        ],
      );
      final encoded = envelope.encode();
      expect(encoded, contains('\n  '), reason: 'pretty-printed for humans');
      expect(jsonDecode(encoded), envelope.toJson());
    });
  });
}
