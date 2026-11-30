/// Chooses the session a headless (`--print` / `--json`) run attaches to.
///
/// `--resume <id>` and `--continue` are resolved here rather than inside the
/// run so the surface can refuse early with a one-line message and a non-zero
/// exit, before any prompt is read or model call made. Extracted from
/// [App] because it is pure session lookup plus user-facing wording.
library;

import 'package:glue/src/services/conversation_settings_controller.dart';
import 'package:glue_harness/glue_harness.dart';

/// Resolves the session for a headless run.
///
/// [resume] performs the settings-aware resume (model, reasoning, transcript)
/// and is supplied by the surface so this stays testable without a config.
/// [warn] receives non-fatal notices (stderr in production).
///
/// Returns a user-facing refusal message when the run must stop, or `null`
/// when it may proceed.
Future<String?> preparePrintSession({
  required SessionManager session,
  required String? resumeSessionId,
  required bool continueSession,
  required ConversationSessionResumeResult Function(SessionMeta meta) resume,
  required void Function(String message) warn,
}) async {
  if (resumeSessionId != null) {
    if (resumeSessionId.isEmpty) {
      return 'Error: --print does not support bare --resume; '
          'pass a session ID.';
    }
    final match = session
        .listSessions()
        .where((s) => s.id.value == resumeSessionId)
        .toList();
    if (match.isEmpty) return 'Session $resumeSessionId not found.';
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

String? _applyResume(
  SessionMeta meta, {
  required ConversationSessionResumeResult Function(SessionMeta meta) resume,
  required void Function(String message) warn,
}) {
  final resumed = resume(meta);
  for (final warning in resumed.warnings) {
    warn('Warning: $warning');
  }
  if (resumed.sessionResult.status == SessionResumeStatus.locked) {
    return resumed.sessionResult.message;
  }
  return null;
}
