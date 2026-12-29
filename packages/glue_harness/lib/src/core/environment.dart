import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:path/path.dart' as p;

/// Runtime environment abstraction for paths and environment variables.
class Environment {
  final String cwd;
  final String home;
  final Map<String, String> vars;
  final bool isWindows;

  /// Explicit override for the Glue home directory. When set (via the
  /// `GLUE_HOME` environment variable), `glueDir` returns this path
  /// directly instead of `$HOME/.glue`. `null` when not overridden.
  final String? glueHomeOverride;

  const Environment._({
    required this.cwd,
    required this.home,
    required this.vars,
    required this.isWindows,
    required this.glueHomeOverride,
  });

  factory Environment.detect({
    String? cwd,
    Map<String, String>? vars,
    bool? isWindows,
  }) {
    final env = vars ?? Platform.environment;
    final detectedHome = env['HOME'] ?? env['USERPROFILE'] ?? '.';
    final override = env['GLUE_HOME'];
    return Environment._(
      cwd: cwd ?? Directory.current.path,
      home: detectedHome,
      vars: Map<String, String>.unmodifiable(Map<String, String>.from(env)),
      isWindows: isWindows ?? Platform.isWindows,
      glueHomeOverride: (override != null && override.isNotEmpty)
          ? override
          : null,
    );
  }

  factory Environment.test({
    required String home,
    String? cwd,
    Map<String, String> vars = const {},
    bool isWindows = false,
  }) {
    final env = <String, String>{...vars, 'HOME': home};
    return Environment._(
      cwd: cwd ?? '.',
      home: home,
      vars: Map<String, String>.unmodifiable(env),
      isWindows: isWindows,
      glueHomeOverride:
          (env['GLUE_HOME'] != null && env['GLUE_HOME']!.isNotEmpty)
          ? env['GLUE_HOME']
          : null,
    );
  }

  /// Resolves an [Environment] from the most specific override available.
  ///
  /// Precedence: explicit [environment] > [home] + [cwd] > [Environment.detect].
  factory Environment.resolve({
    required String cwd,
    String? home,
    Environment? environment,
  }) {
    if (environment != null) return environment;
    if (home != null) return Environment.test(home: home, cwd: cwd);
    return Environment.detect(cwd: cwd);
  }

  /// The Glue data directory. Resolution — including the `GLUE_HOME`
  /// override and its `~` expansion — lives in [resolveGlueDir] so every
  /// layer agrees on it.
  String get glueDir => resolveGlueDir(vars: vars, home: home);
  String get configPath => p.join(glueDir, 'preferences.json');
  String get configYamlPath => p.join(glueDir, 'config.yaml');
  String get credentialsPath => p.join(glueDir, 'credentials.json');
  String get modelsYamlPath => p.join(glueDir, 'models.yaml');
  String get sessionsDir => p.join(glueDir, 'sessions');
  String get logsDir => p.join(glueDir, 'logs');
  String get skillsDir => p.join(glueDir, 'skills');
  String get cacheDir => p.join(glueDir, 'cache');

  bool get isTmux => vars['TMUX'] != null;

  bool get isRemoteOrMultiplexed =>
      vars['TMUX'] != null ||
      vars['SSH_CONNECTION'] != null ||
      vars['SSH_TTY'] != null;

  /// Optional host-terminal resume hook path (`HELGE_TERMINAL_RESUME_FILE`).
  /// When set, Glue reports its active session id so the host terminal can
  /// offer an exact resume after an unclean exit.
  String? get terminalResumeFile {
    final value = vars['HELGE_TERMINAL_RESUME_FILE'];
    return (value != null && value.isNotEmpty) ? value : null;
  }

  /// Path the refreshed remote catalog is written to and loaded from. Honours
  /// `$GLUE_CATALOG_CACHE` so tests and power users can redirect it without
  /// touching `$GLUE_HOME`. Used by `glue catalog refresh|path|edit`, the
  /// doctor's catalog cache check, and the config loader's layered merge.
  String get catalogCachePath {
    final override = vars['GLUE_CATALOG_CACHE'];
    if (override != null && override.isNotEmpty) {
      return expandUserPath(override, home: home);
    }
    return p.join(cacheDir, 'models.yaml');
  }

  String sessionDir(SessionId sessionId) =>
      p.join(sessionsDir, _safeSessionSegment(sessionId.value));

  /// Collapses a session id into a single safe path segment so a crafted
  /// `meta.json` `id` (e.g. `../../foo`) on an imported session can't escape
  /// [sessionsDir] (L6). Well-formed ids (`<epoch>-<pid>-<rand>`) pass through
  /// unchanged; anything with a path separator or other unsafe character is
  /// replaced, and empty/`.`/`..` degrade to `_`.
  static String _safeSessionSegment(String id) {
    final sanitized = id.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    if (sanitized.isEmpty || sanitized == '.' || sanitized == '..') {
      return '_';
    }
    return sanitized;
  }

  /// Replace a leading [home] with `~` for compact display. Returns [path]
  /// unchanged when [home] is empty or [path] doesn't sit beneath it.
  String shortenPath(String path) {
    if (home.isEmpty) return path;
    if (path == home) return '~';
    // Match only at a directory boundary so `/Users/helge-backup` isn't
    // mangled into `~-backup` when home is `/Users/helge`.
    final sep = isWindows ? r'\' : '/';
    if (path.startsWith('$home$sep')) {
      return '~${path.substring(home.length)}';
    }
    return path;
  }

  void ensureDirectories() {
    _ensureDir(sessionsDir);
    _ensureDir(logsDir);
    _ensureDir(cacheDir);
  }

  /// Creates [dir] and restricts it to owner-only (0700) on non-Windows.
  /// These trees hold session transcripts and logs that shouldn't be
  /// group/world readable (L3).
  void _ensureDir(String dir) {
    Directory(dir).createSync(recursive: true);
    if (!isWindows) {
      bestEffortSync(() => Process.runSync('chmod', ['700', dir]));
    }
  }
}
