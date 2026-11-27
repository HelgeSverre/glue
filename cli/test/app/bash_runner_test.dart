import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:glue/src/app/bash_runner.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:glue_core/glue_core.dart';
import 'package:test/test.dart';

/// A handle whose streams and exit code the test drives.
class _FakeHandle implements RunningCommandHandle {
  _FakeHandle({
    Stream<List<int>>? stdout,
    Stream<List<int>>? stderr,
    Future<int>? exitCode,
  }) : _stdout = stdout ?? const Stream.empty(),
       _stderr = stderr ?? const Stream.empty(),
       _exitCode = exitCode ?? Future.value(0);

  final Stream<List<int>> _stdout;
  final Stream<List<int>> _stderr;
  final Future<int> _exitCode;
  bool killed = false;

  @override
  Stream<List<int>> get stdout => _stdout;

  @override
  Stream<List<int>> get stderr => _stderr;

  @override
  Future<int> get exitCode => _exitCode;

  @override
  Future<void> kill({bool force = false}) async {
    killed = true;
  }
}

class _FakeExecutor implements CommandExecutor {
  _FakeExecutor(this._start);

  final Future<RunningCommandHandle> Function(String command) _start;
  String? lastCommand;

  @override
  Future<RunningCommandHandle> startStreaming(String command) {
    lastCommand = command;
    return _start(command);
  }

  @override
  Future<CaptureResult> runCapture(String command, {Duration? timeout}) async =>
      CaptureResult(stdout: '', stderr: '', exitCode: 0);
}

Stream<List<int>> bytes(String text) =>
    Stream.value(Uint8List.fromList(utf8.encode(text)));

void main() {
  test('captures stdout then stderr and the exit code', () async {
    final runner = BashRunner(
      executor: _FakeExecutor(
        (_) async => _FakeHandle(
          stdout: bytes('out\n'),
          stderr: bytes('err\n'),
          exitCode: Future.value(3),
        ),
      ),
    );

    final outcome = await runner.run('false');
    expect(outcome, isA<BashCompleted>());
    final completed = outcome as BashCompleted;
    expect(completed.command, 'false');
    // stdout keeps its own trailing newline, then stderr is appended.
    expect(completed.output, 'out\n\nerr');
    expect(completed.exitCode, 3);
  });

  test('strips ANSI and trailing whitespace from the output', () async {
    final runner = BashRunner(
      executor: _FakeExecutor(
        (_) async => _FakeHandle(stdout: bytes('\x1b[31mred\x1b[0m   \n\n')),
      ),
    );
    final completed = await runner.run('echo') as BashCompleted;
    expect(completed.output, 'red');
  });

  test('caps retained output but keeps draining the stream', () async {
    final controller = StreamController<List<int>>();
    final runner = BashRunner(
      executor: _FakeExecutor(
        (_) async => _FakeHandle(stdout: controller.stream),
      ),
      outputCapChars: 4,
    );

    final future = runner.run('yes');
    // More than the cap, then close: the drain must complete, not block.
    controller
      ..add(Uint8List.fromList(utf8.encode('abcdefgh')))
      ..add(Uint8List.fromList(utf8.encode('ijkl')));
    await controller.close();

    final completed = await future as BashCompleted;
    expect(completed.output, startsWith('abcd'));
    expect(completed.output, contains('output truncated at 4 characters'));
    expect(completed.output, isNot(contains('efgh')));
  });

  test('reports a start failure instead of throwing', () async {
    final runner = BashRunner(
      executor: _FakeExecutor((_) async => throw StateError('no shell')),
    );
    final outcome = await runner.run('ls');
    expect(outcome, isA<BashFailed>());
    expect((outcome as BashFailed).error, isA<StateError>());
  });

  test('cancel kills the handle and reports cancellation', () async {
    final exit = Completer<int>();
    final handle = _FakeHandle(
      stdout: const Stream.empty(),
      exitCode: exit.future,
    );
    final runner = BashRunner(executor: _FakeExecutor((_) async => handle));

    final future = runner.run('sleep 100');
    // Let run() reach the await on exitCode.
    await Future<void>.delayed(Duration.zero);
    expect(runner.isRunning, isTrue);

    runner.cancel();
    expect(handle.killed, isTrue);
    expect(runner.isRunning, isFalse);

    exit.complete(-1);
    expect(await future, isA<BashCancelled>());
  });

  test('cancel before the process starts still reports cancellation', () async {
    final started = Completer<RunningCommandHandle>();
    final runner = BashRunner(executor: _FakeExecutor((_) => started.future));

    final future = runner.run('sleep 1');
    runner.cancel();
    final handle = _FakeHandle();
    started.complete(handle);
    // The handle is killed only if it arrived before the cancel; what matters
    // is that the caller sees a cancellation rather than a completion.
    expect(await future, isA<BashCancelled>());
  });

  test('a second cancel is a no-op', () {
    final runner = BashRunner(
      executor: _FakeExecutor((_) async => _FakeHandle()),
    );
    runner
      ..cancel()
      ..cancel();
    expect(runner.isRunning, isFalse);
  });

  test('isRunning is false between runs', () async {
    final runner = BashRunner(
      executor: _FakeExecutor((_) async => _FakeHandle(stdout: bytes('x'))),
    );
    expect(runner.isRunning, isFalse);
    await runner.run('echo x');
    expect(runner.isRunning, isFalse);
  });
}
