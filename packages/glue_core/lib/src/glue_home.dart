/// Resolution of Glue's on-disk locations.
///
/// The *rule* for "where does Glue keep its data" lives here and nowhere
/// else: `$GLUE_HOME` when set (with a leading `~` expanded), otherwise
/// `$HOME/.glue` (`$USERPROFILE` on Windows), otherwise `./.glue`.
///
/// Every layer can import `glue_core`, so this is the one place a home
/// directory can be resolved without an upward dependency:
///
/// - `glue_harness`'s `Environment` exposes the derived paths
///   (`configYamlPath`, `sessionsDir`, …) on top of [resolveGlueDir].
/// - `glue_runtimes` resolves the bootstrap bundle directory directly.
/// - CLI subcommands that run before a config is loaded resolve it here
///   too, so `GLUE_HOME` can never be honoured in one code path and
///   ignored in another.
library;

import 'package:path/path.dart' as p;

/// The Glue data directory.
///
/// [vars] is an environment map; [home] overrides the home directory
/// derived from it (used when the caller already resolved one, e.g.
/// [Environment], which must not diverge from the `vars` it was built
/// from).
String resolveGlueDir({required Map<String, String> vars, String? home}) {
  final resolvedHome = home ?? homeFromVars(vars);
  final override = vars['GLUE_HOME'];
  if (override != null && override.isNotEmpty) {
    return expandTildePath(override, home: resolvedHome);
  }
  return p.join(resolvedHome, '.glue');
}

/// The user's home directory as reported by [vars].
String homeFromVars(Map<String, String> vars) {
  final home = vars['HOME'] ?? vars['USERPROFILE'];
  return (home == null || home.isEmpty) ? '.' : home;
}

/// Expands a leading `~` in [path] to [home].
///
/// `dart:io`, `Process.start`, and `docker -v` do **not** perform
/// shell-style tilde expansion — only a real shell does. Any path that
/// originates from a user or agent and is then handed to one of those APIs
/// (rather than to a shell command string) must be expanded first, or
/// `~/foo` is treated as a literal path segment relative to the current
/// directory and silently fails.
///
/// Only a leading tilde prefix is expanded (`~`, `~/…`, `~\…`); a mid-path
/// `~`, a `~user` form, and `$VAR` references are left untouched.
String expandTildePath(String path, {required String home}) {
  if (path != '~' && !path.startsWith('~/') && !path.startsWith('~\\')) {
    return path;
  }
  if (home.isEmpty) return path;
  return path == '~' ? home : '$home${path.substring(1)}';
}
