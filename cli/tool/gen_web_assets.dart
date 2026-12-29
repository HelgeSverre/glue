// ignore_for_file: avoid_print
/// Generates `../packages/glue_server/lib/src/web/web_assets_generated.dart`
/// from the Glue Web UI source assets (`index.html`, `app.css`, `app.js`).
///
/// Usage (run from `cli/`):
///   dart run tool/gen_web_assets.dart          # regenerate in place
///   dart run tool/gen_web_assets.dart --check  # exit 1 if file would change
///
/// CI runs `--check` via `just gen-check` so a drifted commit fails fast.
///
/// Why: the AOT-compiled `glue` binary cannot read source-tree files at
/// runtime, so `glue web` embeds its HTML/CSS/JS as Dart string constants.
library;

import 'dart:convert';
import 'dart:io';

const _assetsDir = '../packages/glue_server/lib/src/web/assets';
const _indexPath = '$_assetsDir/index.html';
const _cssPath = '$_assetsDir/app.css';
const _jsPath = '$_assetsDir/app.js';
const _outPath =
    '../packages/glue_server/lib/src/web/web_assets_generated.dart';

void main(List<String> args) {
  final checkMode = args.contains('--check');

  final indexHtml = File(_indexPath).readAsStringSync();
  final appCss = File(_cssPath).readAsStringSync();
  final appJs = File(_jsPath).readAsStringSync();

  final rendered = _dartFormat(
    _render(indexHtml: indexHtml, appCss: appCss, appJs: appJs),
  );

  final outFile = File(_outPath);
  final existing = outFile.existsSync() ? outFile.readAsStringSync() : '';

  if (checkMode) {
    if (existing != rendered) {
      stderr.writeln(
        '$_outPath is stale. Run `dart run tool/gen_web_assets.dart` to regenerate.',
      );
      exit(1);
    }
    print('ok: $_outPath is up to date.');
    return;
  }

  if (existing == rendered) {
    print('no change: $_outPath');
    return;
  }
  outFile.writeAsStringSync(rendered);
  print('wrote $_outPath');
}

String _dartFormat(String source) {
  final tmp = File(
    '${Directory.systemTemp.path}/glue_gen_web_assets_${pid}_${DateTime.now().microsecondsSinceEpoch}.dart',
  )..writeAsStringSync(source);
  try {
    final result = Process.runSync('dart', ['format', tmp.path]);
    if (result.exitCode != 0) {
      throw StateError('dart format failed: ${result.stderr}');
    }
    return tmp.readAsStringSync();
  } finally {
    if (tmp.existsSync()) tmp.deleteSync();
  }
}

/// Encodes [text] as a Dart double-quoted string literal escaping `$` so
/// JavaScript template strings and CSS never trigger Dart string interpolation.
String _dartStringLiteral(String text) =>
    jsonEncode(text).replaceAll(r'$', r'\$');

String _render({
  required String indexHtml,
  required String appCss,
  required String appJs,
}) {
  final b = StringBuffer()
    ..writeln('// GENERATED — DO NOT EDIT.')
    ..writeln('// Source: packages/glue_server/lib/src/web/assets/')
    ..writeln('// Regenerate with: dart run tool/gen_web_assets.dart')
    ..writeln(
      '// ignore_for_file: lines_longer_than_80_chars, prefer_single_quotes',
    )
    ..writeln()
    ..writeln('const String webUiIndexHtml = ${_dartStringLiteral(indexHtml)};')
    ..writeln()
    ..writeln('const String webUiAppCss = ${_dartStringLiteral(appCss)};')
    ..writeln()
    ..writeln('const String webUiAppJs = ${_dartStringLiteral(appJs)};');
  return b.toString();
}
