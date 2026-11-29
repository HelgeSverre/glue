import 'package:glue_core/glue_core.dart';
import 'package:test/test.dart';

void main() {
  group('identity types', () {
    test('extension type IDs are zero-cost wrappers', () {
      const a = SessionId('abc');
      const b = SessionId('abc');
      expect(a, equals(b));
      expect(a.value, equals('abc'));
    });

    test('wrappers preserve their value but stay statically distinct', () {
      const session = SessionId('x');
      const project = ProjectId('x');
      // The wrapped values compare equal, but the static types are
      // distinct — `void f(SessionId) {}; f(project);` would be a
      // compile error. That guarantee is what these wrappers buy us.
      expect(session.value, equals(project.value));
      expect(const TurnId('t').value, equals('t'));
      expect(const ToolCallId('c').value, equals('c'));
    });
  });
}
