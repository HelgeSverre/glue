import 'package:glue_core/glue_core.dart';
import 'package:test/test.dart';

void main() {
  group('bestEffort', () {
    test('runs the action', () async {
      var ran = false;
      await bestEffort(() async {
        ran = true;
      });
      expect(ran, isTrue);
    });

    test('swallows a thrown error', () async {
      await expectLater(
        bestEffort(() async => throw StateError('cleanup failed')),
        completes,
      );
    });

    test('swallows a synchronous throw inside the async action', () async {
      await expectLater(bestEffort(() => throw StateError('sync')), completes);
    });

    test('accepts a non-future action', () async {
      var ran = false;
      await bestEffort(() {
        ran = true;
      });
      expect(ran, isTrue);
    });
  });

  group('bestEffortSync', () {
    test('runs the action', () {
      var ran = false;
      bestEffortSync(() => ran = true);
      expect(ran, isTrue);
    });

    test('swallows a thrown error', () {
      expect(
        () => bestEffortSync(() => throw StateError('x')),
        returnsNormally,
      );
    });

    test('does not swallow errors outside the action', () {
      expect(() {
        bestEffortSync(() {});
        throw StateError('outside');
      }, throwsStateError);
    });
  });
}
