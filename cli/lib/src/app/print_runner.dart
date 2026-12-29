/// The headless (`glue --print` / `--json`) driver.
///
/// This is the non-interactive counterpart to the TUI: one prompt in, the
/// agent loop drained, model text on stdout (or a JSON envelope), and a
/// process exit code. It deliberately owns no TUI state, so the agent loop
/// cannot accidentally depend on terminal rendering.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:glue/src/app/print_session_prep.dart';
import 'package:glue/src/input/file_expander.dart';
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:path/path.dart' as p;

/// Everything the headless path needs from the surface.
class PrintRunRequest {
  const PrintRunRequest({
    required this.agent,
    required this.session,
    required this.modelId,
    required this.prompt,
    required this.jsonMode,
    required this.prepare,
    required this.ensureSession,
    this.observability,
    this.closeRuntime,
  });

  final AgentCore agent;
  final SessionManager session;
  final String modelId;

  /// The `-p` argument, before file-ref expansion.
  final String? prompt;

  /// Shapes stdout: streamed text vs a single JSON envelope.
  final bool jsonMode;

  /// Resumes or continues the requested session. Returns a refusal (message
  /// plus exit code) when the run must stop, or `null` to proceed.
  final Future<PrintPrepRefusal?> Function() prepare;

  /// Creates the session store if it does not exist yet. Idempotent.
  final void Function() ensureSession;

  final Observability? observability;

  /// Tears down the active runtime (cloud sandboxes are billed until closed).
  final Future<void> Function()? closeRuntime;
}

/// The `--json` output contract.
///
/// One shape for both the success and failure paths: a downstream `| jq` must
/// never receive zero bytes (M18), and the two paths used to build the map
/// separately.
class PrintEnvelope {
  const PrintEnvelope({
    required this.sessionId,
    required this.model,
    required this.conversation,
    this.error,
    this.cancelled = false,
  });

  final String? sessionId;
  final String model;

  /// `[user_message, ...tool/assistant entries]` in display order.
  final List<Map<String, dynamic>> conversation;

  /// Present only on the failure paths.
  final String? error;

  final bool cancelled;

  Map<String, dynamic> toJson() => {
    'session_id': sessionId,
    'model': model,
    'conversation': conversation,
    if (error != null) 'error': error,
    if (cancelled) 'cancelled': true,
  };

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());
}

/// Runs one prompt to completion and returns the process exit code.
class PrintRunner {
  PrintRunner(this.request);

  final PrintRunRequest request;

  /// Builds the prompt from an optional `-p` argument and optional stdin.
  static String buildPrompt({String? prompt, String? stdinContent}) {
    return [
      if (stdinContent != null) '<stdin>\n$stdinContent</stdin>',
      if (prompt != null && prompt.isNotEmpty) prompt,
    ].join('\n\n');
  }

  Future<int> run() async {
    // Two-press SIGINT, installed early so it covers stdin draining and any
    // setup work below. First press cancels the in-flight agent stream so we
    // can emit a clean JSON envelope (or a cancelled marker) and exit 130; a
    // second press during teardown calls exit(130) directly — that bypasses
    // the finally block intentionally (force-quit semantics, even at the cost
    // of a half-flushed otel span). See docs/reference/sigint-handling.md.
    var cancelled = false;
    var sigintCount = 0;
    StreamIterator<AgentEvent>? agentIter;
    late final StreamSubscription<ProcessSignal> sigintSub;

    sigintSub = ProcessSignal.sigint.watch().listen((_) {
      sigintCount++;
      if (sigintCount == 1) {
        stderr.writeln('\nCancelling… press Ctrl+C again to force quit.');
        cancelled = true;
        agentIter?.cancel();
      } else {
        sigintSub.cancel();
        exit(ExitCodes.interrupted);
      }
    });

    final assistantText = StringBuffer();
    final conversationLog = <Map<String, dynamic>>[];
    ObservabilitySpan? turnSpan;
    var code = ExitCodes.ok;
    String expanded = '';

    // Emits a valid JSON envelope carrying whatever conversation exists so far
    // plus an `error` field, so json mode never writes zero bytes to stdout
    // (which would break a downstream `| jq`) (M18).
    void emitJsonErrorEnvelope(Object error) {
      stdout.writeln(
        PrintEnvelope(
          sessionId: request.session.currentSessionId?.value,
          model: request.modelId,
          conversation: [
            {'type': 'user_message', 'text': expanded},
            ...conversationLog,
            if (assistantText.isNotEmpty)
              {'type': 'assistant_message', 'text': assistantText.toString()},
          ],
          error: error.toString(),
          cancelled: cancelled,
        ).encode(),
      );
    }

    try {
      final refusal = await request.prepare();
      if (refusal != null) {
        if (request.jsonMode) {
          stdout.writeln(
            PrintEnvelope(
              sessionId: request.session.currentSessionId?.value,
              model: request.modelId,
              conversation: const [],
              error: refusal.message,
            ).encode(),
          );
        } else {
          stderr.writeln(refusal.message);
        }
        return refusal.exitCode;
      }

      String? stdinContent;
      if (!stdin.hasTerminal) {
        try {
          final buf = StringBuffer();
          String? line;
          while ((line = stdin.readLineSync()) != null) {
            buf.writeln(line);
          }
          final content = buf.toString().trimRight();
          if (content.isNotEmpty) stdinContent = content;
        } catch (_) {
          // Ignore stdin read errors.
        }
      }

      final prompt = request.prompt;
      if ((prompt == null || prompt.isEmpty) && stdinContent == null) {
        const msg = 'Error: --print requires a prompt.';
        if (request.jsonMode) {
          stdout.writeln(
            PrintEnvelope(
              sessionId: request.session.currentSessionId?.value,
              model: request.modelId,
              conversation: const [],
              error: msg,
            ).encode(),
          );
        } else {
          stderr.writeln(msg);
        }
        return ExitCodes.usage;
      }

      final fullPrompt = buildPrompt(
        prompt: prompt,
        stdinContent: stdinContent,
      );
      expanded = expandFileRefs(fullPrompt);

      // Ensure a session store exists before logging the user message.
      // Idempotent: reuses the store set up by a resume/continue above,
      // otherwise lazily creates a fresh one so the run is persisted.
      request.ensureSession();
      final cm = request.agent.contextManager;
      if (cm != null) {
        cm.onCompacted = (record) {
          request.ensureSession();
          request.session.logEvent('compaction', record.toJson());
        };
        cm.sessionDirProvider = () => request.session.currentStore?.sessionDir;
      }
      request.agent.transcriptPathProvider = () {
        final dir = request.session.currentStore?.sessionDir;
        return dir != null ? p.join(dir, 'conversation.jsonl') : null;
      };
      request.session.logEvent('user_message', {'text': expanded});

      turnSpan = request.observability?.startSpan(
        'agent.turn',
        kind: 'agent',
        attributes: buildAgentTurnAttributes(
          modelId: request.modelId,
          providerId: request.agent.providerId,
          sessionId: request.session.currentSessionId?.value,
          command: 'print',
          input: expanded,
          messageLength: expanded.length,
        ),
      );
      final obs = request.observability;
      if (turnSpan != null) obs!.activeSpan = turnSpan;

      agentIter = StreamIterator(request.agent.run(expanded));
      loop:
      while (await agentIter.moveNext()) {
        final event = agentIter.current;
        switch (event) {
          case AgentTextDelta(:final delta):
            assistantText.write(delta);
            if (!request.jsonMode) stdout.write(delta);

          case AgentUsage(:final usage):
            request.session.recordUsage(
              UsageStats()..record(usage),
              role: 'main',
            );

          case AgentToolCall(:final call):
            conversationLog.add({
              'type': 'tool_call',
              'name': call.name,
              'arguments': call.arguments,
            });
            // Persist tool activity to the session log too (mirrors the
            // interactive path) so `--continue` sees a faithful history. This
            // touches neither stdout nor stderr, so the print/json output
            // contract is unchanged (L18).
            request.session.logEvent('tool_call', {
              'id': call.id,
              'name': call.name,
              'arguments': call.arguments,
            });
            ToolResult result;
            try {
              result = await request.agent.executeTool(call);
            } catch (e) {
              result = ToolResult(
                callId: call.id,
                content: 'Tool error: $e',
                success: false,
              );
            }
            request.agent.completeToolCall(result);
            request.session.logEvent('tool_result', {
              'call_id': result.callId,
              'content': result.content,
              'success': result.success,
              'status': result.success ? 'completed' : 'failed',
              if (result.summary != null) 'summary': result.summary,
              if (result.metadata.isNotEmpty) 'metadata': result.metadata,
            });

          case AgentDone():
            break loop;

          case AgentError(:final error):
            obs?.endSpanOnce(
              turnSpan,
              extra: {
                'error': true,
                'error.type': error.runtimeType.toString(),
                'error.message': error.toString(),
              },
            );
            turnSpan = null;
            // A failed run must be observable to the caller's shell (M17).
            code = ExitCodes.failure;
            // In json mode still emit a parseable envelope carrying the error
            // rather than writing nothing to stdout (M18).
            if (request.jsonMode) {
              emitJsonErrorEnvelope(error);
            } else {
              stderr.writeln(error);
            }
            return code;

          case AgentNotice(:final message, :final kind):
            // Soft-degradation announcement in --print mode: stderr only, so
            // stdout stays clean for piping the model output.
            final glyph = kind == 'warning' ? '!' : '·';
            stderr.writeln('$glyph $message');

          default:
            break;
        }
      }

      final text = assistantText.toString();
      if (!request.jsonMode && !text.endsWith('\n')) stdout.writeln();

      request.session.logEvent('assistant_message', {'text': text});

      if (request.jsonMode) {
        conversationLog.insert(0, {'type': 'user_message', 'text': expanded});
        conversationLog.add({'type': 'assistant_message', 'text': text});

        stdout.writeln(
          PrintEnvelope(
            sessionId: request.session.currentSessionId?.value,
            model: request.modelId,
            conversation: conversationLog,
            cancelled: cancelled,
          ).encode(),
        );
      }
    } catch (e) {
      final obs = request.observability;
      obs?.endSpanOnce(
        turnSpan,
        extra: {
          'error': true,
          'error.type': e.runtimeType.toString(),
          'error.message': e.toString(),
        },
      );
      turnSpan = null;
      // Same failure contract as the AgentError path: non-zero exit (M17) and,
      // in json mode, a valid error envelope instead of empty stdout (M18).
      code = ExitCodes.failure;
      if (request.jsonMode) {
        emitJsonErrorEnvelope(e);
      } else {
        stderr.writeln('Error: $e');
      }
    } finally {
      await agentIter?.cancel();
      await sigintSub.cancel();
      request.observability?.endSpanOnce(
        turnSpan,
        ok: !cancelled && code == 0,
        extra: {
          'output.value': redactBody(assistantText.toString()),
          'output.length': assistantText.length,
          if (cancelled) 'cancelled': true,
        },
      );
      for (final tool in request.agent.tools.values) {
        await bestEffort(tool.dispose);
      }
      await request.session.closeCurrent(
        status: cancelled
            ? SessionTerminationStatus.cancelled
            : code != 0
            ? SessionTerminationStatus.failed
            : SessionTerminationStatus.completed,
      );
      final obs = request.observability;
      await obs?.flush();
      await obs?.close();
      // Tear down the active runtime (cloud sandboxes need this so the user
      // isn't billed for an orphaned sandbox after --print exits).
      final closeRuntime = request.closeRuntime;
      if (closeRuntime != null) {
        await bestEffort(closeRuntime);
      }
      if (cancelled) code = ExitCodes.interrupted;
    }
    return code;
  }
}
