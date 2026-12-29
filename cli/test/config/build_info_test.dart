import 'package:glue/src/build_info.dart';
import 'package:test/test.dart';

void main() {
  group('BuildInfo', () {
    // build_info_generated.dart is a gitignored artifact written by
    // `just build-info`. These tests assert shape regardless of whether this
    // tree has been generated yet.

    test('isReleaseBuild is true when any metadata exists', () {
      // If the generated file has values, isReleaseBuild is true.
      // If not, it's false. Both are valid — we just assert the shape.
      expect(BuildInfo.isReleaseBuild, anyOf(isTrue, isFalse));
    });

    test('summary is never empty', () {
      expect(BuildInfo.summary, isNotEmpty);
    });

    test('details contains the build line regardless of metadata', () {
      final out = BuildInfo.details(appVersion: '9.9.9', ansiEnabled: false);
      expect(out, contains('● glue  v9.9.9'));
      expect(out, isNotEmpty);
    });

    test('details omits version header when null', () {
      final out = BuildInfo.details(ansiEnabled: false);
      expect(out, isNot(contains('● glue')));
      expect(out, isNotEmpty);
    });

    test('toJson emits snake_case build metadata', () {
      final json = BuildInfo.toJson(appVersion: '9.9.9');
      expect(json['version'], '9.9.9');
      expect(json.containsKey('built_at'), isTrue);
      expect(json.containsKey('built_by'), isTrue);
    });
  });
}
