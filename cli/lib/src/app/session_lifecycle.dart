/// Session lifecycle helpers for the interactive TUI surface:
/// - Cloud runtime metadata persistence and workspace-diff capture on shutdown.
/// - Interactive exit summary formatting (using targeted ANSI resets).
/// - Session resume transcript replay presentation and carry-over summaries.
/// - Automatic session title generation and provisional-title re-evaluation.
///
/// Kept free of direct `stdout`/`stderr` calls so every formatting and
/// persistence path is directly unit-testable and respects the console-writer
/// architecture ratchet.
library;

import 'dart:convert';
import 'dart:io';

import 'package:glue/src/app/startup_banner.dart';
import 'package:glue/src/extensions/time_ago.dart';
import 'package:glue/src/extensions/token_format.dart';
import 'package:glue/src/input/file_expander.dart';
import 'package:glue/src/services/conversation_settings_controller.dart';
import 'package:glue/src/services/conversation_view.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:path/path.dart' as p;

/// Maximum size of a captured cloud runtime workspace patch before truncation
/// (50 MB). Truncated files keep a `.truncated` suffix so apply tools do not
/// attempt to apply an incomplete patch as-is.
const int runtimePatchSizeCapBytes = 50 * 1024 * 1024;

/// Formats the single-line warning emitted when a cloud runtime's workspace
/// diff cannot be captured at shutdown.
String formatRuntimeDiffUnavailableNotice(
  RuntimeDiffOutcomeUnavailable outcome,
) {
  final hint = outcome.hint == null ? '' : ': ${outcome.hint}';
  return '\n${'◆'.styled.yellow} Runtime workspace diff unavailable '
      '(${outcome.reason.name})$hint';
}

/// Formats the two-line farewell and `--resume` command printed after leaving
/// the alternate screen on interactive exit.
List<String> formatExitSummary(SessionId sessionId) => [
  '\n${'◆'.styled.yellow} Holding it together till next time.',
  '  ${'\$ glue --resume $sessionId'.styled.gray}',
];

/// Captures the cloud runtime's workspace diff before shutdown.
///
/// Writes the patch and a `runtime.<ext>.meta.json` sidecar to the session
/// directory, then reports a user-facing notice via [onNotice]. Failures are
/// swallowed so shutdown never blocks on diff capture.
Future<void> captureRuntimePatch({
  required Future<RuntimeDiffOutcome> Function()? diff,
  required SessionManager sessionManager,
  required Environment environment,
  required void Function(String notice) onNotice,
  int sizeCapBytes = runtimePatchSizeCapBytes,
}) async {
  final sessionId = sessionManager.currentSessionId;
  if (diff == null || sessionId == null) return;
  try {
    final outcome = await diff();
    switch (outcome) {
      case RuntimeDiffOutcomeSuccess():
        final notice = writeRuntimePatch(
          sessionId: sessionId,
          patch: outcome.patch,
          meta: outcome.meta,
          environment: environment,
          store: sessionManager.currentStore,
          sizeCapBytes: sizeCapBytes,
        );
        onNotice(notice);
      case RuntimeDiffOutcomeEmpty():
        // No agent changes inside the sandbox — silent is fine here,
        // there's nothing for the user to act on.
        break;
      case RuntimeDiffOutcomeUnavailable():
        // Don't fall back to silent null — surface why the diff
        // couldn't be captured so the user can act on it. Skip
        // notSupported (host/docker, by design).
        if (outcome.reason != RuntimeDiffUnavailableReason.notSupported) {
          onNotice(formatRuntimeDiffUnavailableNotice(outcome));
        }
    }
  } catch (_) {
    /* shutdown must not block on diff failure */
  }
}

/// Writes [patch] and its sidecar metadata JSON into the session directory,
/// updates [store] metadata when present, and returns the user-facing notice.
String writeRuntimePatch({
  required SessionId sessionId,
  required String patch,
  required RuntimeDiffMeta meta,
  required Environment environment,
  SessionStore? store,
  int sizeCapBytes = runtimePatchSizeCapBytes,
}) {
  final sessionDir = environment.sessionDir(sessionId);
  // Capture is format-patch mbox (not plain `git diff`), so save with the
  // .mbox extension and recommend `git am --3way` for apply. The .meta.json
  // sidecar tells host tools which format to expect.
  final ext = meta.format == 'format-patch' ? 'mbox' : 'patch';
  final patchPath = p.join(sessionDir, 'runtime.$ext');
  final metaPath = p.join(sessionDir, 'runtime.$ext.meta.json');
  final truncated = patch.length > sizeCapBytes;
  final cappedPatch = truncated
      ? '${patch.substring(0, sizeCapBytes)}\n'
            '<<< truncated: original was ${patch.length} bytes, '
            'cap is $sizeCapBytes >>>\n'
      : patch;
  final savedPath = truncated ? '$patchPath.truncated' : patchPath;
  File(savedPath).writeAsStringSync(cappedPatch);
  File(metaPath).writeAsStringSync(
    '${jsonEncode({...meta.toJson(), 'truncated': truncated, 'truncation_cap_bytes': sizeCapBytes})}\n',
  );
  // Record the patch path + close time on the session meta so
  // `glue session …` can find it without scanning the filesystem.
  if (store != null) {
    store.meta
      ..runtimePatchPath = savedPath
      ..runtimeClosedAt = DateTime.now().toUtc();
    store.updateMeta();
  }
  return formatRuntimePatchNotice(
    patchPath: patchPath,
    format: meta.format,
    truncated: truncated,
    originalBytes: patch.length,
    capBytes: sizeCapBytes,
  );
}

/// Records the active cloud runtime's identity into [store] metadata so
/// `/resume`, `glue session …`, and cleanup sweeps can reason about prior
/// cloud sessions. No-op for host/docker where `sandboxId` is empty.
void persistRuntimeInfo({
  required RuntimeInfoSnapshot? info,
  required SessionStore? store,
}) {
  if (info == null || store == null) return;
  if (info.sandboxId.isEmpty) return;
  store.meta
    ..runtimeId = info.runtimeId
    ..sandboxId = info.sandboxId
    ..runtimeBootstrapSha = info.bootstrapSha
    ..runtimeRemoteUrl = info.remoteUrl;
  store.updateMeta();
}

/// Formats the carry-over token/cache summary line shown when resuming a
/// session with prior usage, or `null` when no calls have been recorded.
String? formatCarryOverUsageSummary(UsageReport usage) {
  if (usage.totalCalls <= 0) return null;
  final summary = StringBuffer(
    'Carry-over: ${formatCompactTokens(usage.totalTokens)} tokens '
    'over ${usage.totalCalls} call${usage.totalCalls == 1 ? '' : 's'}',
  );
  final hit = usage.cacheHitRate;
  if (hit != null && (usage.totalCacheRead > 0 || usage.totalCacheWrite > 0)) {
    summary.write(' · ${(hit * 100).toStringAsFixed(0)}% cached');
  }
  summary.write('. Run /usage for the per-role breakdown.');
  return summary.toString();
}

/// Persists any [ImagePart] attachments in [contentParts] into [store]'s
/// `attachments/` directory and returns canonical `conversation.jsonl` `images`
/// entries ready to log alongside `user_message`.
List<Map<String, Object?>> persistUserImagesForTurn({
  required SessionStore? store,
  required List<ContentPart> contentParts,
  List<String> labels = const [],
}) {
  if (store == null || contentParts.isEmpty) return const [];
  final saved = <Map<String, Object?>>[];
  var imageIdx = 0;
  for (final part in contentParts) {
    if (part is! ImagePart) continue;
    final label = imageIdx < labels.length ? labels[imageIdx] : null;
    imageIdx++;
    final att = store.saveImageAttachment(
      bytes: part.bytes,
      mimeType: part.mimeType,
      name: label,
    );
    if (att != null) saved.add(att.toJson());
  }
  return saved;
}

/// Persists any attached images from [expansion] into [sessionManager]'s active
/// session store, appends the `user_message` event to `conversation.jsonl`, and
/// triggers initial title generation from [displayText] (the unexpanded prompt)
/// on the first user turn.
void logUserPromptEvent(
  SessionManager sessionManager,
  PromptExpansion expansion, {
  required String displayText,
  required void Function(String titleInput) onGenerateTitle,
}) {
  final savedImages = persistUserImagesForTurn(
    store: sessionManager.currentStore,
    contentParts: expansion.contentParts,
    labels: expansion.attachedImages,
  );
  sessionManager.logEvent('user_message', {
    'text': expansion.text,
    if (savedImages.isNotEmpty) 'images': savedImages,
  });
  if (!sessionManager.titleInitialRequested &&
      !sessionManager.titleManuallyOverridden) {
    sessionManager.titleInitialRequested = true;
    onGenerateTitle(displayText);
  }
}

/// Projects a [ConversationSessionResumeResult] into [conversation] and syncs
/// title-generation state on [sessionManager].
String applySessionResume({
  required SessionMeta session,
  required ConversationSessionResumeResult resumed,
  required SessionManager sessionManager,
  required ConversationView conversation,
  required void Function(String userMessage) onGenerateTitle,
}) {
  final result = resumed.sessionResult;
  if (result.status == SessionResumeStatus.locked) return result.message;
  conversation.resetForReplay();
  for (final warning in resumed.warnings) {
    conversation.notify('Warning: $warning');
  }
  sessionManager
    ..titleInitialRequested = session.title != null
    ..titleReevaluationRequested =
        session.titleState == SessionTitleState.stable ||
        session.titleGenerationCount >= 2
    ..titleManuallyOverridden = session.titleSource == SessionTitleSource.user;

  conversation.notify(
    'Resuming session ${session.id} '
    '(${session.modelRef}, ${session.startTime.timeAgo})',
  );

  if (result.status == SessionResumeStatus.empty) {
    return result.message;
  }

  final carryOver = formatCarryOverUsageSummary(result.replay.totalUsage);
  if (carryOver != null) {
    conversation.notify(carryOver);
  }

  conversation.appendReplayEntries(
    result.replay.entries,
    sessionDir: sessionManager.currentStore?.sessionDir,
  );

  final firstUserMessage = result.replay.firstUserMessage;
  if (!sessionManager.titleInitialRequested &&
      !sessionManager.titleManuallyOverridden &&
      firstUserMessage != null &&
      firstUserMessage.isNotEmpty) {
    sessionManager.titleInitialRequested = true;
    onGenerateTitle(firstUserMessage);
  }

  return result.message;
}

/// Streams an Ollama model pull for [tag], posting progress messages and
/// invoking [onSuccess] once the pull succeeds.
Future<void> streamOllamaModelPull({
  required String tag,
  required OllamaDiscovery discovery,
  required bool Function() isDisposed,
  required void Function(String message) addSystemMessage,
  required void Function() render,
  required void Function() onSuccess,
}) async {
  addSystemMessage("Pulling '$tag' from Ollama…");
  render();
  discovery.invalidateCache();

  String? lastStatus;
  OllamaPullProgress? finalFrame;
  try {
    await for (final frame in discovery.pullModel(tag)) {
      if (isDisposed()) return;
      finalFrame = frame;
      if (frame.hasError) break;
      if (frame.status != lastStatus) {
        lastStatus = frame.status;
        addSystemMessage('  ${frame.status}');
        render();
      }
    }
  } catch (e) {
    addSystemMessage('Pull failed: $e');
    render();
    return;
  }

  if (finalFrame == null || finalFrame.hasError) {
    addSystemMessage('Pull failed: ${finalFrame?.error ?? 'unknown error'}');
    render();
    return;
  }
  if (!finalFrame.isSuccess) {
    addSystemMessage(
      'Pull ended without success (last status: ${finalFrame.status}).',
    );
    render();
    return;
  }

  discovery.invalidateCache();
  onSuccess();
}

/// Applies `--resume` or `--continue` session selection during interactive
/// startup.
void runStartupResume({
  required String? resumeSessionId,
  required bool startupContinue,
  required SessionManager sessionManager,
  required void Function() executeResumePicker,
  required String Function(SessionMeta session) resumeSession,
  required void Function(String message) addSystemMessage,
  required void Function() render,
}) {
  if (resumeSessionId != null) {
    final sessions = sessionManager.listSessions();
    if (resumeSessionId.isEmpty) {
      executeResumePicker();
    } else {
      final match = sessions
          .where((s) => s.id.value == resumeSessionId)
          .toList();
      if (match.isNotEmpty) {
        final result = resumeSession(match.first);
        if (result.isNotEmpty) addSystemMessage(result);
      } else {
        addSystemMessage('Session $resumeSessionId not found.');
      }
    }
    render();
  } else if (startupContinue) {
    final sessions = sessionManager.listSessions();
    if (sessions.isNotEmpty) {
      final result = resumeSession(sessions.first);
      if (result.isNotEmpty) addSystemMessage(result);
    } else {
      addSystemMessage('No sessions to continue.');
    }
    render();
  }
}

/// Whether [context] carries enough conversation signal to warrant upgrading a
/// provisional auto-generated session title.
bool hasEnoughTitleReevaluationContext(TitleContext context) =>
    (context.firstAssistantMessage?.length ?? 0) >= 40 ||
    context.toolNames.isNotEmpty ||
    (context.firstUserMessage != null &&
        context.firstUserMessage != context.latestUserMessage);

/// Builds the small-model [LlmClient] used for automatic session titling, or
/// returns `null` when titling is disabled or unconfigured.
LlmClient? createTitleLlmClient({
  required GlueConfig? config,
  required LlmClientFactory? llmFactory,
  required void Function(String message) onDebug,
}) {
  if (config == null || llmFactory == null) return null;

  if (!config.titleGenerationEnabled) {
    if (config.observability.debug) {
      onDebug('[debug] title generation disabled; skipping');
    }
    return null;
  }

  try {
    return llmFactory.createSmall(systemPrompt: TitleGenerator.systemPrompt);
  } on ConfigError {
    // No adapter or missing credentials for the small model — skip titling.
    return null;
  }
}

/// Triggers initial background session title generation for [userMessage].
void generateSessionTitle({
  required String userMessage,
  required GlueConfig? config,
  required LlmClientFactory? llmFactory,
  required SessionManager sessionManager,
  required void Function(String message) onDebug,
}) {
  final llmClient = createTitleLlmClient(
    config: config,
    llmFactory: llmFactory,
    onDebug: onDebug,
  );
  if (llmClient == null) return;

  final generator = TitleGenerator(
    llmClient: llmClient,
    onUsage: (usage) =>
        sessionManager.recordUsage(UsageStats()..record(usage), role: 'title'),
  );
  sessionManager.generateTitle(
    userMessage: userMessage,
    generate: generator.generate,
  );
}

/// Re-evaluates a provisional auto-generated session title once sufficient
/// conversation context has accumulated.
void reevaluateSessionTitle({
  required List<Message> conversation,
  required String cwd,
  required GlueConfig? config,
  required LlmClientFactory? llmFactory,
  required SessionManager sessionManager,
  required void Function(String message) onDebug,
}) {
  if (sessionManager.titleReevaluationRequested ||
      sessionManager.titleManuallyOverridden) {
    return;
  }
  final store = sessionManager.currentStore;
  final meta = store?.meta;
  if (meta == null ||
      meta.titleSource != SessionTitleSource.auto ||
      meta.titleState != SessionTitleState.provisional ||
      meta.titleGenerationCount >= 2) {
    return;
  }

  final context = TitleContext.fromConversation(
    conversation,
    cwdBasename: cwd.split(Platform.pathSeparator).last,
  );
  if (!hasEnoughTitleReevaluationContext(context)) return;

  final llmClient = createTitleLlmClient(
    config: config,
    llmFactory: llmFactory,
    onDebug: onDebug,
  );
  if (llmClient == null) return;
  sessionManager.titleReevaluationRequested = true;
  final generator = TitleGenerator(
    llmClient: llmClient,
    onUsage: (usage) =>
        sessionManager.recordUsage(UsageStats()..record(usage), role: 'title'),
  );
  sessionManager.reevaluateTitle(
    context: context,
    generate: generator.generateFromContext,
  );
}
