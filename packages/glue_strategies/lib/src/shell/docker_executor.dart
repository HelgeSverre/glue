import 'dart:async';
import 'dart:io';

import 'package:glue_core/glue_core.dart';
import 'package:path/path.dart' as p;

import 'package:glue_strategies/src/fs/path_utils.dart';
import 'package:glue_strategies/src/shell/command_events.dart';
import 'package:glue_strategies/src/shell/command_executor.dart';
import 'package:glue_strategies/src/shell/docker_config.dart';

/// Runs shell commands inside a Docker container.
///
/// The project's working directory is bind-mounted at `/workspace`, and any
/// additional [MountEntry]s from config or the session are added as volumes.
/// Container cleanup (CID file removal, `docker stop`) is handled
/// automatically on timeout or kill.
///
/// `/workspace` is the universal convention shared with future cloud runtimes
/// (E2B, Daytona, Sprites, VibeKit-style providers). See
/// `docs/plans/2026-04-19-runtime-boundary-plan.md`.
class DockerExecutor implements CommandExecutor {
  final DockerConfig config;

  /// The host directory to use as the container's working directory.
  ///
  /// Bind-mounted as `/workspace` inside the container — this is where all
  /// commands execute by default.
  final String cwd;

  final List<MountEntry> mounts;
  final RuntimeEventSink? eventSink;

  DockerExecutor({
    required this.config,
    required this.cwd,
    required this.mounts,
    this.eventSink,
  });

  /// Builds the full `docker run` argument list for [command].
  ///
  /// [cidfilePath] is passed to `--cidfile` so Docker writes the container ID
  /// to disk — this lets us `docker stop` the container on timeout or kill
  /// without needing to parse `docker ps`.
  List<String> buildDockerArgs(String command, String cidfilePath) {
    final args = <String>[
      'run',
      '--rm',
      '-i',
      '--cidfile',
      cidfilePath,
      '-w',
      '/workspace',
      '-v',
      // Docker (unlike a shell) does not expand `~`; expand it on the host
      // side so `-v ~/proj:/workspace` mounts the real directory.
      '${expandUserPath(cwd)}:/workspace:rw',
    ];

    for (final mount in MountEntry.dedup(mounts)) {
      args.addAll(['-v', mount.toDockerArg()]);
    }

    args.addAll([config.image, config.shell, '-c', command]);

    return args;
  }

  @override
  Future<CaptureResult> runCapture(String command, {Duration? timeout}) async {
    final commandId = generateRuntimeCommandId();
    eventSink.emitStarted(
      commandId: commandId,
      runtimeId: 'docker',
      command: command,
      runtimeCwd: '/workspace',
    );
    final started = DateTime.now();
    final cidfile = _tempCidfile();
    try {
      final args = buildDockerArgs(command, cidfile.path);
      final process = await Process.start('docker', args);

      final stdoutFuture = process.stdout
          .transform(const SystemEncoding().decoder)
          .join();
      final stderrFuture = process.stderr
          .transform(const SystemEncoding().decoder)
          .join();

      final exitCode = await waitForExit(
        process,
        timeout,
        onCancel: () {
          _killContainer(cidfile);
        },
      );
      final stdout = await stdoutFuture;
      final stderr = await stderrFuture;

      if (exitCode == -1) {
        eventSink.emitCancelled(
          commandId: commandId,
          runtimeId: 'docker',
          reason: 'timeout',
        );
      } else {
        eventSink.emitCompleted(
          commandId: commandId,
          runtimeId: 'docker',
          exitCode: exitCode,
          duration: DateTime.now().difference(started),
          stdoutBytes: stdout.length,
          stderrBytes: stderr.length,
        );
      }

      return CaptureResult(
        exitCode: exitCode,
        stdout: stdout,
        stderr: stderr,
        runtimeId: 'docker',
      );
    } catch (e) {
      eventSink.emitFailed(
        commandId: commandId,
        runtimeId: 'docker',
        errorType: e.runtimeType.toString(),
        message: e.toString(),
      );
      rethrow;
    } finally {
      _cleanupCidfile(cidfile);
    }
  }

  @override
  Future<RunningCommandHandle> startStreaming(String command) async {
    final commandId = generateRuntimeCommandId();
    eventSink.emitStarted(
      commandId: commandId,
      runtimeId: 'docker',
      command: command,
      runtimeCwd: '/workspace',
    );
    final started = DateTime.now();
    final cidfile = _tempCidfile();
    final args = buildDockerArgs(command, cidfile.path);
    final process = await Process.start('docker', args);
    eventSink.monitorStreamExit(
      process: process,
      commandId: commandId,
      runtimeId: 'docker',
      started: started,
    );
    return DockerRunningCommand(process, cidfile);
  }

  File _tempCidfile() {
    final dir = Directory.systemTemp;
    final name = 'glue-cid-${DateTime.now().microsecondsSinceEpoch}';
    return File(p.join(dir.path, name));
  }

  Future<void> _killContainer(File cidfile) async {
    try {
      final cid = await _readCidWithRetry(cidfile);
      if (cid != null && cid.isNotEmpty) {
        await Process.run('docker', ['stop', '-t', '5', cid]);
      }
    } catch (_) {
      // Best effort: the container may already be gone.
    }
  }

  void _cleanupCidfile(File cidfile) {
    bestEffortSync(() {
      if (cidfile.existsSync()) cidfile.deleteSync();
    });
  }
}

Future<String?> _readCidWithRetry(File cidfile) async {
  const attempts = 10;
  const delay = Duration(milliseconds: 50);

  for (var i = 0; i < attempts; i++) {
    try {
      if (cidfile.existsSync()) {
        final cid = (await cidfile.readAsString()).trim();
        if (cid.isNotEmpty) return cid;
      }
    } catch (_) {
      // Not there yet — retried below.
    }
    await Future.delayed(delay);
  }
  return null;
}

/// A [RunningCommand] backed by a Docker container.
///
/// Extends the base kill behavior to `docker stop` the container before
/// sending SIGTERM, and cleans up the CID temp file on process exit.
class DockerRunningCommand extends RunningCommand {
  final File _cidfile;

  DockerRunningCommand(super.process, this._cidfile) {
    process.exitCode.whenComplete(() {
      bestEffortSync(() {
        if (_cidfile.existsSync()) _cidfile.deleteSync();
      });
    });
  }

  @override
  Future<void> kill({bool force = false}) async {
    try {
      final cid = await _readCidWithRetry(_cidfile);
      if (cid != null && cid.isNotEmpty) {
        final args = force
            ? ['stop', '-t', '0', cid]
            : ['stop', '-t', '5', cid];
        await Process.run('docker', args);
      }
    } catch (_) {
      // Best effort: the container may already be stopped.
    }
    await super.kill(force: force);
    bestEffortSync(() {
      if (_cidfile.existsSync()) _cidfile.deleteSync();
    });
  }
}
