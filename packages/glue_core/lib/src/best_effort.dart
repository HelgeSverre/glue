/// Explicitly ignoring an error, in the few places where that is correct.
///
/// Cleanup paths — closing a socket, killing a child process, deleting a temp
/// file, disposing a tool — must not mask the failure that triggered them, and
/// there is nothing useful to do with a second error from the cleanup itself.
/// Writing that as `try { … } catch (_) {}` hides the intent: it looks the same
/// as an error that was silently forgotten.
///
/// Wrapping the call in [bestEffort] makes the decision visible and greppable
/// (`rg bestEffort` lists every place Glue swallows an error), and keeps the
/// swallowing itself in one audited function.
///
/// **Never** use this for an error the user needs to know about, or for a
/// failure that changes what the caller should do next — handle those.
library;

import 'dart:async';

/// Runs [action], ignoring any error it throws.
Future<void> bestEffort(FutureOr<void> Function() action) async {
  try {
    await action();
  } catch (_) {
    // Intentionally ignored: cleanup must not mask the original failure.
  }
}

/// Synchronous [bestEffort].
void bestEffortSync(void Function() action) {
  try {
    action();
  } catch (_) {
    // Intentionally ignored: cleanup must not mask the original failure.
  }
}
