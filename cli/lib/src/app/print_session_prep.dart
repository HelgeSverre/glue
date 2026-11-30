/// Chooses the session a headless (`--print` / `--json`) run attaches to.
///
/// `--resume <id>` and `--continue` are resolved here rather than inside the
/// run so the surface can refuse early with a one-line message and a non-zero
/// exit, before any prompt is read or model call made. It lives outside the
/// app controller because it is pure session lookup plus user-facing wording.
library;

import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue/src/services/conversation_settings_controller.dart';
import 'package:glue_harness/glue_harness.dart';

/// Why a headless run refused to start, and the exit code that expresses it.
///
/// The distinction matters to scripts: a bad invocation (`EX_USAGE`) is not the
/// same failure as a session that does not exist or is locked by another
/// process.
class PrintPrepRefusal {
  const PrintPrepRefusal(this.message, this.exitCode);

  final String message;
  final int exitCode;
}

/// Resolves the session for a headless run.
///
/// [resume] performs the settings-aware resume (model, reasoning, transcript)
/// and is supplied by the surface so this stays testable without a config.
/// [warn] receives non-fatal notices (stderr in production).
///
/// Returns a [PrintPrepRefusal] when the run must stop, or `null` when it may
/// proceed.
Future<PrintPrepRefusal?> preparePrintSession({
  required SessionManager session,
  required String? resumeSessionId,
  required bool continueSession,
  required ConversationSessionResumeResult Function(SessionMeta meta) resume,
  required void Function(String message) warn,
}) async {
  if (resumeSessionId != null) {
    if (resumeSessionId.isEmpty) {
      return const PrintPrepRefusal(
        'Error: --print does not support bare --resume; pass a session ID.',
        ExitCodes.usage,
      );
    }
    final match = session
        .listSessions()
        .where((s) => s.id.value == resumeSessionId)
        .toList();
    if (match.isEmpty) {
      return PrintPrepRefusal(
        'Session $resumeSessionId not found.',
        ExitCodes.failure,
      );
    }
    return _applyResume(match.first, resume: resume, warn: warn);
  }

  if (!continueSession) return null;

  final sessions = session.listSessions();
  if (sessions.isEmpty) {
    warn('No sessions to continue; starting fresh.');
    return null;
  }
  final refusal = _applyResume(sessions.first, resume: resume, warn: warn);
  if (refusal != null) return refusal;
  warn(
    'Continuing session ${sessions.first.id} '
    '(${sessions.first.modelRef}).',
  );
  return null;
}

PrintPrepRefusal? _applyResume(
  SessionMeta meta, {
  required ConversationSessionResumeResult Function(SessionMeta meta) resume,
  required void Function(String message) warn,
}) {
  final resumed = resume(meta);
  for (final warning in resumed.warnings) {
    warn('Warning: $warning');
  }
  if (resumed.sessionResult.status == SessionResumeStatus.locked) {
    return PrintPrepRefusal(resumed.sessionResult.message, ExitCodes.failure);
  }
  return null;
}
