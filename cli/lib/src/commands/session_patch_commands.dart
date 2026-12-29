/// `glue session apply|export` — turn a captured `runtime.mbox` patch into
/// something usable: applied in place, or written out as its own tree.
library;

import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue_harness/glue_harness.dart';

import 'package:glue/src/commands/session_command.dart';

class SessionApplyResult {
  final bool ok;
  final String message;
  final String? branch;
  final List<String> rejectedFiles;

  const SessionApplyResult({
    required this.ok,
    required this.message,
    this.branch,
    this.rejectedFiles = const [],
  });
}

/// Applies a session's `runtime.mbox` to [targetDir] using `git am
/// --3way`. When [branch] is provided (Q6 default behavior — `glue
/// session apply` always creates a branch unless `--in-place`), a
/// fresh branch is created from the current HEAD and switched to
/// before applying.
Future<SessionApplyResult> applySessionPatch({
  required SessionSummary session,
  required String targetDir,
  String? branch,
  bool inPlace = false,
}) async {
  final patchPath = session.patchPath;
  if (patchPath == null) {
    return const SessionApplyResult(
      ok: false,
      message: 'no runtime.mbox found for this session',
    );
  }
  if (patchPath.endsWith('.truncated')) {
    return SessionApplyResult(
      ok: false,
      message:
          'patch is truncated (exceeded size cap during capture); '
          'cannot be applied — inspect $patchPath manually',
    );
  }

  // Confirm target is a git repo.
  final inRepo = await Process.run('git', [
    'rev-parse',
    '--is-inside-work-tree',
  ], workingDirectory: targetDir);
  if (inRepo.exitCode != 0) {
    return SessionApplyResult(
      ok: false,
      message: '$targetDir is not inside a git working tree',
    );
  }

  // Q6 default: create a branch unless caller passes inPlace.
  if (!inPlace) {
    final branchName =
        branch ??
        'glue/${session.meta.id.value.replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '-')}';
    final co = await Process.run('git', [
      'checkout',
      '-b',
      branchName,
    ], workingDirectory: targetDir);
    if (co.exitCode != 0) {
      return SessionApplyResult(
        ok: false,
        message: 'failed to create branch $branchName: ${co.stderr}',
      );
    }
    branch = branchName;
  }

  // Try `git am --3way` first (proper apply for format-patch mbox).
  final am = await Process.run('git', [
    'am',
    '--3way',
    patchPath,
  ], workingDirectory: targetDir);
  if (am.exitCode == 0) {
    return SessionApplyResult(
      ok: true,
      message: 'applied via git am --3way',
      branch: branch,
    );
  }
  // Abort the half-applied `git am` state before falling back.
  await Process.run('git', ['am', '--abort'], workingDirectory: targetDir);

  // Fall back to `git apply --3way` for patches without an mbox
  // header (working-tree-only diffs).
  final apply = await Process.run('git', [
    'apply',
    '--3way',
    patchPath,
  ], workingDirectory: targetDir);
  if (apply.exitCode == 0) {
    return SessionApplyResult(
      ok: true,
      message: 'applied via git apply --3way (no commit history)',
      branch: branch,
    );
  }

  // Scan for `.rej` files to help the user resolve conflicts.
  final rejected = <String>[];
  try {
    final find = await Process.run('find', [
      targetDir,
      '-name',
      '*.rej',
    ], workingDirectory: targetDir);
    if (find.exitCode == 0) {
      rejected.addAll(
        (find.stdout as String).trim().split('\n').where((s) => s.isNotEmpty),
      );
    }
  } catch (_) {
    /* find isn't critical */
  }

  return SessionApplyResult(
    ok: false,
    message:
        'git am and git apply both failed. Inspect rejections or apply '
        'manually:\n  ${apply.stderr.toString().trim().split('\n').join('\n  ')}',
    branch: branch,
    rejectedFiles: rejected,
  );
}

class SessionApplyCommand extends Command<int> {
  SessionApplyCommand() {
    argParser
      ..addOption(
        'target',
        help: 'Directory to apply the patch to. Defaults to cwd.',
      )
      ..addOption(
        'branch',
        help:
            'Branch name to create from current HEAD before applying. '
            'Default: glue/<session-id>.',
      )
      ..addFlag(
        'in-place',
        negatable: false,
        help:
            'Apply directly to current HEAD instead of creating a branch '
            '(overrides Q6 default).',
      );
  }

  @override
  String get name => 'apply';
  @override
  String get description =>
      'Apply a session\'s runtime patch via `git am --3way` '
      '(falls back to `git apply --3way`).';

  @override
  Future<int> run() async {
    final args = argResults!.rest;
    if (args.isEmpty) {
      stderr.writeln(
        cliError(
          'Usage: glue session apply <id> [--target <dir>] '
          '[--branch <name>] [--in-place]',
          ansiEnabled: stderrSupportsAnsi(),
        ),
      );
      return ExitCodes.usage;
    }
    final env = Environment.detect();
    final session = findSessionOrReport(env, args.first);
    if (session == null) return 1;
    final target = argResults!.option('target') ?? Directory.current.path;
    final result = await applySessionPatch(
      session: session,
      targetDir: target,
      branch: argResults!.option('branch'),
      inPlace: argResults!.flag('in-place'),
    );
    if (result.ok) {
      final msg = result.message.isEmpty
          ? 'Applied patch'
          : '${result.message[0].toUpperCase()}${result.message.substring(1)}';
      stdout.writeln(cliOk(msg));
      if (result.branch != null) {
        stdout.writeln(cliHint('on branch ${result.branch}'));
      }
      return 0;
    }
    final errAnsi = stderrSupportsAnsi();
    stderr.writeln(cliError(result.message, ansiEnabled: errAnsi));
    for (final rej in result.rejectedFiles) {
      stderr.writeln(cliHint('rejection: $rej', ansiEnabled: errAnsi));
    }
    return 1;
  }
}

class SessionExportCommand extends Command<int> {
  SessionExportCommand() {
    argParser.addOption(
      'to',
      help: 'Destination path for the patch + meta sidecar.',
      mandatory: true,
    );
  }

  @override
  String get name => 'export';
  @override
  String get description =>
      'Copy a session\'s patch + meta sidecar to a destination path.';

  @override
  Future<int> run() async {
    final args = argResults!.rest;
    if (args.isEmpty) {
      stderr.writeln(
        cliError(
          'Usage: glue session export <id> --to <path>',
          ansiEnabled: stderrSupportsAnsi(),
        ),
      );
      return ExitCodes.usage;
    }
    final env = Environment.detect();
    final session = findSessionOrReport(env, args.first);
    if (session == null) return 1;
    final patch = session.patchPath;
    if (patch == null) {
      stderr.writeln(
        cliError(
          'No patch found for session "${args.first}".',
          ansiEnabled: stderrSupportsAnsi(),
        ),
      );
      return 1;
    }
    final to = argResults!.option('to')!;
    File(patch).copySync(to);
    final metaSrc = File(
      '${patch.endsWith('.truncated') ? patch.substring(0, patch.length - '.truncated'.length) : patch}'
      '.meta.json',
    );
    if (metaSrc.existsSync()) {
      metaSrc.copySync('$to.meta.json');
    }
    stdout.writeln(
      cliOk('Copied patch to ${styledOrPlain(to, (x) => x.bold)}'),
    );
    return 0;
  }
}
