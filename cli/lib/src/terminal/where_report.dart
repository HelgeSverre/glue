/// Renders the paths table for both `glue --where` (CLI flag) and the
/// `/paths` slash command. Keeping it in one place ensures the two surfaces
/// never drift — adding a new row updates both at once.
library;

import 'dart:io';

import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue_harness/glue_harness.dart';

/// Signature for checking whether a filesystem path exists.
typedef PathExistenceCheck = bool Function(String path, {required bool isDir});

List<({String label, String key, String path, bool isDir})> _whereRows(
  Environment env,
) => [
  (
    label: 'config.yaml',
    key: 'config_yaml',
    path: env.configYamlPath,
    isDir: false,
  ),
  (
    label: 'preferences.json',
    key: 'preferences_json',
    path: env.configPath,
    isDir: false,
  ),
  (
    label: 'credentials.json',
    key: 'credentials_json',
    path: env.credentialsPath,
    isDir: false,
  ),
  (
    label: 'models.yaml',
    key: 'models_yaml',
    path: env.modelsYamlPath,
    isDir: false,
  ),
  (
    label: 'catalog cache',
    key: 'catalog_cache',
    path: env.catalogCachePath,
    isDir: false,
  ),
  (label: 'sessions/', key: 'sessions_dir', path: env.sessionsDir, isDir: true),
  (label: 'logs/', key: 'logs_dir', path: env.logsDir, isDir: true),
  (label: 'cache/', key: 'cache_dir', path: env.cacheDir, isDir: true),
  (label: 'skills/', key: 'skills_dir', path: env.skillsDir, isDir: true),
];

/// Machine-readable representation for `glue --where --json`.
Map<String, Object?> buildWhereReportJson(
  Environment env, {
  PathExistenceCheck? existsCheck,
}) {
  final check = existsCheck ?? _defaultExistenceCheck;
  return {
    'glue_home': env.glueDir,
    'glue_home_override': env.glueHomeOverride != null,
    'paths': [
      for (final row in _whereRows(env))
        {
          'key': row.key,
          'label': row.label,
          'path': row.path,
          'is_dir': row.isDir,
          'present': check(row.path, isDir: row.isDir),
        },
    ],
  };
}

/// Builds the styled paths report. Ends with a trailing newline so callers
/// can `stdout.write` it directly.
String buildWhereReport(
  Environment env, {
  PathExistenceCheck? existsCheck,
  bool? ansiEnabled,
}) {
  final ansi = ansiEnabled ?? stdoutSupportsAnsi();
  final check = existsCheck ?? _defaultExistenceCheck;
  final rows = _whereRows(env);

  final meta = env.glueHomeOverride != null
      ? '${env.glueDir}  (via \$GLUE_HOME)'
      : env.glueDir;

  final table = formatColumns(
    [
      for (final row in rows)
        [
          row.label,
          row.path,
          check(row.path, isDir: row.isDir)
              ? '${markerOkFor(ansiEnabled: ansi)} ${styledOrPlain('present', (s) => s.green, ansiEnabled: ansi)}'
              : '${markerWarnFor(ansiEnabled: ansi)} ${styledOrPlain('missing', (s) => s.yellow, ansiEnabled: ansi)}',
        ],
    ],
    styles: [
      (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
      (s) => styledOrPlain(s, (st) => st.gray, ansiEnabled: ansi),
    ],
  );

  return '${cliHeader('Glue paths', meta: meta, ansiEnabled: ansi)}\n\n$table\n';
}

bool _defaultExistenceCheck(String path, {required bool isDir}) {
  return isDir ? Directory(path).existsSync() : File(path).existsSync();
}
