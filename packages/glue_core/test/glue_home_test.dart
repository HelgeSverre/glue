import 'package:glue_core/glue_core.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('resolveGlueDir', () {
    test('defaults to \$HOME/.glue', () {
      expect(
        resolveGlueDir(vars: {'HOME': '/home/me'}),
        p.join('/home/me', '.glue'),
      );
    });

    test('falls back to USERPROFILE on Windows-style envs', () {
      expect(
        resolveGlueDir(vars: {'USERPROFILE': r'C:\Users\me'}),
        p.join(r'C:\Users\me', '.glue'),
      );
    });

    test('prefers HOME over USERPROFILE', () {
      expect(
        resolveGlueDir(vars: {'HOME': '/home/me', 'USERPROFILE': '/wrong'}),
        p.join('/home/me', '.glue'),
      );
    });

    test('honours GLUE_HOME', () {
      expect(
        resolveGlueDir(vars: {'HOME': '/home/me', 'GLUE_HOME': '/data/glue'}),
        '/data/glue',
      );
    });

    test('expands a tilde in GLUE_HOME', () {
      expect(
        resolveGlueDir(vars: {'HOME': '/home/me', 'GLUE_HOME': '~/alt'}),
        '/home/me/alt',
      );
    });

    test('ignores an empty GLUE_HOME', () {
      expect(
        resolveGlueDir(vars: {'HOME': '/home/me', 'GLUE_HOME': ''}),
        p.join('/home/me', '.glue'),
      );
    });

    test('an explicit home wins over the vars', () {
      expect(
        resolveGlueDir(vars: {'HOME': '/ignored'}, home: '/explicit'),
        p.join('/explicit', '.glue'),
      );
    });

    test('degrades to a relative .glue when no home is known', () {
      expect(resolveGlueDir(vars: const {}), p.join('.', '.glue'));
    });
  });

  group('expandTildePath', () {
    test('expands a bare tilde', () {
      expect(expandTildePath('~', home: '/home/me'), '/home/me');
    });

    test('expands a tilde prefix', () {
      expect(
        expandTildePath('~/code/3d', home: '/home/me'),
        '/home/me/code/3d',
      );
    });

    test('expands a Windows-style tilde prefix', () {
      expect(
        expandTildePath(r'~\proj', home: r'C:\Users\me'),
        r'C:\Users\me\proj',
      );
    });

    test('leaves absolute paths alone', () {
      expect(expandTildePath('/etc/hosts', home: '/home/me'), '/etc/hosts');
    });

    test('leaves relative paths alone', () {
      expect(expandTildePath('code/3d', home: '/home/me'), 'code/3d');
    });

    test('leaves ~user forms alone', () {
      expect(expandTildePath('~bob/x', home: '/home/me'), '~bob/x');
    });

    test('leaves a mid-path tilde alone', () {
      expect(expandTildePath('/a/~/b', home: '/home/me'), '/a/~/b');
    });
  });
}
