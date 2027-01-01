import 'dart:async';
import 'dart:convert';

import 'package:glue_core/glue_core.dart';
import 'package:glue_runtimes/src/daytona/client.dart';
import 'package:glue_runtimes/src/common/runtime_exception.dart';

/// [RunningCommandHandle] backed by Daytona's session+logs API.
///
/// Daytona doesn't expose a streaming HTTP exec; it provides a
/// long-lived session, a `/logs` endpoint that returns the
/// accumulated output, and a separate `/command/{cmdId}` status
/// endpoint that exposes `exitCode` once the command finishes. This
/// handle polls both: logs every cycle for new bytes, status only
/// when the logs haven't grown (to avoid hammering the status API).
///
/// **Stream separation:** Daytona's logs endpoint returns stdout
/// and stderr interleaved as a single stream. We forward everything
/// to [stdout] and leave [stderr] empty — callers should not rely
/// on stderr being populated for cloud runtimes.
///
/// **Kill semantics:** each streaming command runs in its *own*
/// Daytona session (created per-command by `_DaytonaBackend.stream`),
/// so `kill(force: false)` deletes only this command's session —
/// SIGTERMing just this command, not its siblings. The session is also
/// deleted on normal completion so sessions don't accumulate.
/// `kill(force: true)` additionally stops the entire sandbox via
/// [DaytonaClient.stopSandbox] — drastic (kills sibling commands and
/// renders the sandbox unusable) but matches the host-runtime
/// contract for forced termination during shutdown.
class DaytonaRunningCommand implements RunningCommandHandle {
  final DaytonaClient _client;
  final DaytonaSandbox _sandbox;
  final DaytonaSessionCommand _command;
  final Duration pollInterval;

  final _stdoutCtrl = StreamController<List<int>>.broadcast();
  final _stderrCtrl = StreamController<List<int>>.broadcast();
  final _exitCompleter = Completer<int>();

  bool _killed = false;
  bool _stopped = false;

  DaytonaRunningCommand({
    required this._client,
    required this._sandbox,
    required this._command,
    this.pollInterval = const Duration(milliseconds: 250),
  }) {
    if (_client.config.usesV0) {
      _pump();
    } else {
      _pumpV2();
    }
  }

  @override
  Stream<List<int>> get stdout => _stdoutCtrl.stream;

  @override
  Stream<List<int>> get stderr => _stderrCtrl.stream;

  @override
  Future<int> get exitCode => _exitCompleter.future;

  @override
  Future<void> kill({bool force = false}) async {
    if (_killed) return;
    _killed = true;
    try {
      await _client.deleteSession(_sandbox, _command.sessionId);
    } catch (_) {
      // Best-effort — do not let session cleanup suppress force.
    }
    if (force) {
      // Preserve Glue's documented force contract: terminate the
      // entire sandbox, including siblings, during shutdown.
      try {
        await _client.stopSandbox(_sandbox.id);
      } catch (_) {}
    }
    if (!_exitCompleter.isCompleted) _exitCompleter.complete(-1);
    await _stop();
  }

  Future<void> _pump() async {
    var offset = 0;
    while (!_stopped) {
      try {
        final logs = await _client.getSessionCommandLogs(
          _sandbox,
          _command.sessionId,
          _command.commandId,
        );
        if (logs.length > offset) {
          final delta = logs.substring(offset);
          offset = logs.length;
          _stdoutCtrl.add(utf8.encode(delta));
        }
        // The logs endpoint has no completion signal — check the
        // status endpoint each cycle. Cheap (~100B JSON) and gives
        // us the exitCode the moment the command finishes.
        final status = await _client.getSessionCommandStatus(
          _sandbox,
          _command.sessionId,
          _command.commandId,
        );
        if (status.exitCode != null) {
          // Drain one more time in case the last logs poll raced
          // ahead of stdout being flushed.
          final finalLogs = await _client.getSessionCommandLogs(
            _sandbox,
            _command.sessionId,
            _command.commandId,
          );
          if (finalLogs.length > offset) {
            _stdoutCtrl.add(utf8.encode(finalLogs.substring(offset)));
          }
          if (!_exitCompleter.isCompleted) {
            _exitCompleter.complete(status.exitCode!);
          }
          await _stop();
          return;
        }
      } catch (e, st) {
        if (_killed) return;
        if (!_exitCompleter.isCompleted) {
          _exitCompleter.completeError(e, st);
        }
        await _stop();
        return;
      }
      if (_stopped) return;
      await Future.delayed(pollInterval);
    }
  }

  // v2 logs are cursor pages, not cumulative strings. Never derive the
  // next cursor from characters or bytes, and drain through EOF after
  // terminal status before deleting the command's own session.
  Future<void> _pumpV2() async {
    var cursor = '';
    int? exitCode;
    Stopwatch? drain;
    while (!_stopped && !_killed) {
      try {
        final page = await _client.readProcessLogs(
          _sandbox,
          _command.commandId,
          cursor,
        );
        if (_stopped || _killed) return;
        final advanced = page.nextCursor != cursor;
        cursor = page.nextCursor;
        if (page.output.isNotEmpty) _stdoutCtrl.add(utf8.encode(page.output));
        if (exitCode == null) {
          final status = await _client.getSessionCommandStatus(
            _sandbox,
            _command.sessionId,
            _command.commandId,
          );
          if (_stopped || _killed) return;
          exitCode = status.exitCode;
          if (exitCode != null) drain = Stopwatch()..start();
        }
        if (exitCode != null && page.eof) {
          if (!_exitCompleter.isCompleted) _exitCompleter.complete(exitCode);
          await _stop();
          return;
        }
        if (drain != null && drain.elapsed > const Duration(seconds: 30)) {
          throw const RuntimeApiException(
            runtimeId: 'daytona',
            endpoint: 'session_logs',
            message: 'terminal process logs did not reach EOF before timeout',
          );
        }
        // Catch up to outstanding pages immediately, but do not busy
        // poll a quiet process or a terminal process still flushing logs.
        if (!advanced) await Future<void>.delayed(pollInterval);
      } catch (e, st) {
        if (_killed || _stopped) return;
        if (!_exitCompleter.isCompleted) _exitCompleter.completeError(e, st);
        await _stop();
        return;
      }
    }
  }

  Future<void> _stop() async {
    if (_stopped) return;
    _stopped = true;
    if (!_exitCompleter.isCompleted) _exitCompleter.complete(0);
    // Each command owns its session (see class doc). Delete it on
    // completion so per-command sessions don't accumulate for the
    // sandbox's lifetime. kill() already deleted it, so skip then
    // (the delete is idempotent regardless).
    if (!_killed) {
      try {
        await _client.deleteSession(_sandbox, _command.sessionId);
      } catch (_) {
        // Best-effort cleanup — the sandbox teardown reclaims sessions.
      }
    }
    await _stdoutCtrl.close();
    await _stderrCtrl.close();
  }
}
