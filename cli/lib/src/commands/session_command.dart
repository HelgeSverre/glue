/// `glue session …` — list, inspect, apply, and export the `runtime.mbox`
/// patches produced by cloud sessions.
///
/// Phase 3 of `docs/plans/2026-05-19-cloud-runtimes-correctness-plan.md`. The
/// mbox is captured at session shutdown (see `cli/lib/src/app.dart`
/// `_captureRuntimePatch`); these are the host-side commands that turn it into
/// something useful.
///
/// The subcommands live in sibling files; this one owns the parent, the
/// `SessionSummary` enrichment, and the shared lookup.
library;

import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;

import 'package:glue/src/commands/session_patch_commands.dart';
import 'package:glue/src/commands/session_validate_command.dart';
import 'package:glue/src/commands/session_view_commands.dart';

// The public surface used to be one file; keep it importable as one.
export 'package:glue/src/commands/session_patch_commands.dart'
    show SessionApplyResult, applySessionPatch;
export 'package:glue/src/commands/session_validate_command.dart';
export 'package:glue/src/commands/session_view_commands.dart';

/// All sessions, newest first, with the runtime-patch information this
/// surface needs. Sessions without a patch on disk are still listed —
/// call sites distinguish via [SessionSummary.patchPath].
///
/// Discovery and sorting live in [SessionStore.listSessions]; this only
/// adds the surface-specific enrichment.
List<SessionSummary> listSessions(Environment env) =>
    SessionStore.listSessions(env.sessionsDir)
        .map((meta) => SessionSummary.from(meta, env))
        .toList();

class SessionSummary {
  final SessionMeta meta;
  final String sessionDir;
  final String? patchPath;
  final int? patchSizeBytes;

  const SessionSummary({
    required this.meta,
    required this.sessionDir,
    required this.patchPath,
    required this.patchSizeBytes,
  });

  factory SessionSummary.from(SessionMeta meta, Environment env) {
    final dir = env.sessionDir(meta.id);
    String? patch = meta.runtimePatchPath;
    int? size;
    if (patch == null) {
      // Best-effort scan for the patch file if meta didn't record it
      // (older sessions, pre-Phase-3).
      for (final name in [
        'runtime.mbox',
        'runtime.mbox.truncated',
        'runtime.patch',
        'runtime.patch.truncated',
      ]) {
        final candidate = File(p.join(dir, name));
        if (candidate.existsSync()) {
          patch = candidate.path;
          size = candidate.lengthSync();
          break;
        }
      }
    } else if (File(patch).existsSync()) {
      size = File(patch).lengthSync();
    }
    return SessionSummary(
      meta: meta,
      sessionDir: dir,
      patchPath: patch,
      patchSizeBytes: size,
    );
  }
}

class SessionCommand extends Command<int> {
  SessionCommand() {
    addSubcommand(SessionListCommand());
    addSubcommand(SessionShowCommand());
    addSubcommand(SessionDiffCommand());
    addSubcommand(SessionApplyCommand());
    addSubcommand(SessionExportCommand());
    addSubcommand(SessionValidateCommand());
  }

  @override
  String get name => 'session';

  @override
  String get description =>
      'List, inspect, and apply the workspace patches captured by cloud sessions.';
}

/// Finds a session by id, or prints a friendly not-found message to stderr
/// and returns null.
///
/// Using a nullable lookup instead of `firstWhere(orElse: throw StateError)`
/// keeps an unknown id from crashing with an uncaught StateError —
/// `bin/glue.dart` does not catch StateError, so the raw one would surface a
/// Dart stack trace to the user (M16). Callers return a non-zero exit code
/// when this returns null.
SessionSummary? findSessionOrReport(Environment env, String id) {
  final meta = SessionStore.findSession(env.sessionsDir, id);
  if (meta == null) {
    stderr.writeln('Session not found: $id');
    return null;
  }
  return SessionSummary.from(meta, env);
}
