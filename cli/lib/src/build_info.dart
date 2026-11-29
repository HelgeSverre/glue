import 'package:glue/src/generated/build_info_generated.dart';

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

  /// Multi-line detailed report for `--version` / debug banners.
  static String details({String? appVersion}) {
    final buffer = StringBuffer();
    if (appVersion != null) {
      buffer.writeln('glue v$appVersion');
    }
    if (!isReleaseBuild) {
      buffer.writeln('build: dev (no metadata injected)');
      return buffer.toString().trimRight();
    }
    if (gitSha.isNotEmpty) {
      buffer.writeln('commit: $gitSha$gitDirty');
    }
    if (buildTime.isNotEmpty) {
      buffer.writeln('built:  $buildTime');
    }
    if (builtBy.isNotEmpty) {
      buffer.writeln('by:     $builtBy');
    }
    return buffer.toString().trimRight();
  }

  BuildInfo._();
}
