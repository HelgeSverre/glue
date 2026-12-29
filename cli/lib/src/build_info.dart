import 'package:glue/src/generated/build_info_generated.dart';
import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';

/// Build metadata for `glue --version` and the debug banner.
///
/// `just build` / `just release` regenerate
/// `lib/src/generated/build_info_generated.dart` before compiling, so the
/// values are baked into the binary. Running from source (or before codegen
/// has run) yields empty values, and the formatted output falls back to `dev`.
///
/// This lives in the CLI rather than the harness because the binary's
/// provenance is a surface concern — it is printed by `bin/glue.dart` and
/// nothing in the harness reads it.
class BuildInfo {
  /// ISO-8601 UTC timestamp of when the binary was compiled.
  static const String buildTime = packageBuildTime;

  /// Short git SHA (e.g. `a1b2c3d`) at compile time.
  static const String gitSha = packageGitSha;

  /// Non-empty marker (e.g. `+dirty`) when the working tree had uncommitted
  /// changes at compile time.
  static const String gitDirty = packageGitDirty;

  /// Host that produced the build — typically `$USER@$HOSTNAME` or `ci`.
  static const String builtBy = packageBuiltBy;

  /// True when any build metadata was injected at compile time.
  static bool get isReleaseBuild => buildTime.isNotEmpty || gitSha.isNotEmpty;

  /// Compact single-line summary, e.g. `a1b2c3d+dirty, 2026-04-20T14:23:11Z`
  /// or `dev` when no metadata is present.
  static String get summary {
    if (!isReleaseBuild) return 'dev';
    final parts = <String>[
      if (gitSha.isNotEmpty) '$gitSha$gitDirty',
      if (buildTime.isNotEmpty) buildTime,
    ];
    return parts.join(', ');
  }

  /// Machine-readable version payload for `glue --version --json`.
  static Map<String, Object?> toJson({required String appVersion}) => {
    'version': appVersion,
    'commit': gitSha.isEmpty ? null : '$gitSha$gitDirty',
    'dirty': gitDirty.isNotEmpty,
    'built_at': buildTime.isEmpty ? null : buildTime,
    'built_by': builtBy.isEmpty ? null : builtBy,
  };

  /// Multi-line detailed report for `glue --version --debug`.
  static String details({String? appVersion, bool? ansiEnabled}) {
    final ansi = ansiEnabled ?? stdoutSupportsAnsi();
    final rows = <List<String>>[];
    if (!isReleaseBuild) {
      rows.add(['build', 'dev (no metadata injected)']);
    } else {
      if (gitSha.isNotEmpty) rows.add(['commit', '$gitSha$gitDirty']);
      if (buildTime.isNotEmpty) rows.add(['built', buildTime]);
      if (builtBy.isNotEmpty) rows.add(['by', builtBy]);
    }

    final table = formatColumns(
      rows,
      styles: [
        (s) => styledOrPlain(s, (st) => st.bold, ansiEnabled: ansi),
        (s) => styledOrPlain(s, (st) => st.gray, ansiEnabled: ansi),
      ],
    );
    if (appVersion == null) return table;
    return [
      cliHeader('glue', meta: 'v$appVersion', ansiEnabled: ansi),
      '',
      table,
    ].join('\n');
  }

  BuildInfo._();
}
