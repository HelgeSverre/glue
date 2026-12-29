/// Executes interactive `! command` shell runs for the TUI.
///
/// The surface owns the mode transitions and the transcript entries; this
/// module owns the part that can hang or blow up: starting the command,
/// draining stdout and stderr **concurrently** (so the child never blocks on a
/// full pipe), capping how much text is retained, tracking the span, and
/// honouring cancellation.
///
/// Separated because it is testable against a fake [CommandExecutor], whereas
/// inside the app controller it needed a terminal and an agent to exercise.
library;

import 'dart:io' show SystemEncoding;

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

/// How much text a blocking `! command` may retain in memory.
///
/// An unbounded join here let a runaway command (e.g. `yes`) OOM the app, and
/// once the OS pipe filled it would also wedge the process (M19).
const int defaultBashOutputCapChars = 256 * 1024;

/// The outcome of one blocking `! command`.
sealed class BashOutcome {
  const BashOutcome();
}

/// The command finished and its output was captured.
class BashCompleted extends BashOutcome {
  const BashCompleted({
    required this.command,
    required this.output,
    required this.exitCode,
  });

  final String command;

  /// Combined stdout then stderr, ANSI-stripped, trailing whitespace removed.
  final String output;

  final int exitCode;
}

/// The user cancelled the run.
class BashCancelled extends BashOutcome {
  const BashCancelled();
}

/// The command could not be started.
class BashFailed extends BashOutcome {
  const BashFailed({required this.error});
  final Object error;
}

/// Runs `! command` invocations one at a time.
class BashRunner {
  BashRunner({
    required this.executor,
    this.observability,
    this.outputCapChars = defaultBashOutputCapChars,
  });

  final CommandExecutor executor;
  final Observability? observability;
  final int outputCapChars;

  RunningCommandHandle? _handle;
  ObservabilitySpan? _span;
  bool _cancelled = false;

  /// Whether a command is currently running.
  bool get isRunning => _handle != null;

  /// Starts [command], waits for it, and returns what happened.
  ///
  /// Never throws: a start failure comes back as [BashFailed], and a
  /// [cancel] during the run comes back as [BashCancelled].
  Future<BashOutcome> run(String command) async {
    _cancelled = false;
    final span = observability?.startSpan(
      'shell.command',
      kind: 'shell.command',
      attributes: {
        'process.command': redactBody(command, maxBytes: 8192),
        'process.background': false,
      },
    );
    _span = span;
    try {
      final running = await executor.startStreaming(command);
      _handle = running;

      final stdoutFuture = _collectCappedOutput(running.stdout);
      final stderrFuture = _collectCappedOutput(running.stderr);

      final exitCode = await running.exitCode;
      _handle = null;

      final stdout = await stdoutFuture;
      final stderr = await stderrFuture;
      if (_cancelled) return const BashCancelled();

      final buffer = StringBuffer();
      if (stdout.isNotEmpty) buffer.write(stdout);
      if (stderr.isNotEmpty) {
        if (buffer.isNotEmpty) buffer.write('\n');
        buffer.write(stderr);
      }
      final output = stripAnsi(buffer.toString().trimRight());
      observability?.endSpanOnce(
        span,
        extra: {
          'process.exit_code': exitCode,
          'process.output_length': output.length,
        },
      );
      return BashCompleted(
        command: command,
        output: output,
        exitCode: exitCode,
      );
    } catch (error) {
      _handle = null;
      if (_cancelled) return const BashCancelled();
      observability?.endSpanOnce(
        span,
        extra: {
          'error': true,
          'error.type': error.runtimeType.toString(),
          'error.message': error.toString(),
        },
      );
      return BashFailed(error: error);
    } finally {
      _handle = null;
      _span = null;
    }
  }

  /// Terminates the running command. The in-flight [run] returns
  /// [BashCancelled].
  void cancel() {
    if (_cancelled) return;
    _cancelled = true;
    observability?.endSpanOnce(_span, extra: {'cancelled': true});
    final handle = _handle;
    _handle = null;
    if (handle != null) handle.kill();
  }

  /// Drains [stream] to completion while accumulating at most
  /// [outputCapChars] characters, appending a one-line notice when the cap is
  /// hit (M19).
  Future<String> _collectCappedOutput(Stream<List<int>> stream) async {
    final buffer = StringBuffer();
    var truncated = false;
    await for (final chunk in stream.transform<String>(
      const SystemEncoding().decoder,
    )) {
      if (truncated) continue; // keep draining, stop accumulating
      final remaining = outputCapChars - buffer.length;
      if (chunk.length <= remaining) {
        buffer.write(chunk);
      } else {
        if (remaining > 0) buffer.write(chunk.substring(0, remaining));
        truncated = true;
      }
    }
    if (truncated) {
      buffer.write('\n<<< output truncated at $outputCapChars characters >>>');
    }
    return buffer.toString();
  }
}

/// Formats a background shell [JobEvent] into a single-line transcript notice.
String formatJobEventNotice(JobEvent event, ShellJobManager jobManager) =>
    switch (event) {
      JobStarted(:final id, :final command) => '↳ Started job #$id: $command',
      JobExited(:final id, :final exitCode) =>
        '↳ Job #$id ${exitCode == 0 ? 'exited' : 'failed'} '
            '($exitCode): ${jobManager.getJob(id)?.command ?? '?'}',
      JobError(:final id, :final error) => '↳ Job #$id error: $error',
    };
