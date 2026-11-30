/// `glue session list|show|diff` — read-only views of the session store and
/// the runtime patches captured with cloud sessions.
library;

import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue_harness/glue_harness.dart';

import 'package:glue/src/commands/session_command.dart';

class SessionListCommand extends Command<int> {
  @override
  String get name => 'list';

  @override
  String get description => 'List sessions with runtime + patch availability.';

  @override
  Future<int> run() async {
    final env = Environment.detect();
    final sessions = listSessions(env);
    if (sessions.isEmpty) {
      stdout.writeln('No sessions found in ${env.sessionsDir}.');
      return 0;
    }
    stdout.writeln('$brandDot ${styledOrPlain('Sessions', (s) => s.bold)}');
    stdout.writeln(
      formatColumns(
        [
          for (final s in sessions)
            [
              s.meta.id.value,
              s.meta.runtimeId ?? 'host',
              'patch=${s.patchPath == null ? '-' : '${s.patchSizeBytes ?? 0} bytes'}',
              s.meta.title ?? '(untitled)',
            ],
        ],
        styles: [
          (value) => styledOrPlain(value, (x) => x.bold),
          (value) => styledOrPlain(value, (x) => x.gray),
          (value) => styledOrPlain(value, (x) => x.gray),
        ],
      ),
    );
    return 0;
  }
}

class SessionShowCommand extends Command<int> {
  @override
  String get name => 'show';
  @override
  String get description =>
      'Print metadata + the first screen of the patch for a session.';

  @override
  Future<int> run() async {
    final args = argResults!.rest;
    if (args.isEmpty) {
      stderr.writeln('Usage: glue session show <id>');
      return ExitCodes.usage;
    }
    final env = Environment.detect();
    final session = findSessionOrReport(env, args.first);
    if (session == null) return 1;
    final m = session.meta;
    stdout.writeln(
      '$brandDot ${styledOrPlain('Session ${m.id.value}', (x) => x.bold)}',
    );
    void row(String key, String value) {
      stdout.writeln(
        '  ${styledOrPlain(key.padRight(11), (x) => x.gray)} $value',
      );
    }

    row('started:', m.startTime.toIso8601String());
    row('model:', m.modelRef);
    if (m.title != null) row('title:', m.title!);
    if (m.runtimeId != null) row('runtime:', m.runtimeId!);
    if (m.sandboxId != null) row('sandbox:', m.sandboxId!);
    if (m.runtimeBootstrapSha != null) {
      row('bootstrap:', m.runtimeBootstrapSha!);
    }
    if (m.runtimePatchPath != null) {
      row('patch:', m.runtimePatchPath!);
    } else if (session.patchPath != null) {
      row('patch:', '${session.patchPath} (found by scan)');
    }
    if (m.runtimeClosedAt != null) {
      row('closed:', m.runtimeClosedAt!.toIso8601String());
    }
    final patch = session.patchPath;
    if (patch != null) {
      final body = File(patch).readAsStringSync();
      final lines = body.split('\n').take(40).join('\n');
      stdout.writeln();
      stdout.writeln(
        styledOrPlain('--- patch (first 40 lines) ---', (x) => x.gray),
      );
      stdout.writeln(lines);
    }
    return 0;
  }
}

class SessionDiffCommand extends Command<int> {
  @override
  String get name => 'diff';
  @override
  String get description => 'Print a session\'s full runtime patch to stdout.';

  @override
  Future<int> run() async {
    final args = argResults!.rest;
    if (args.isEmpty) {
      stderr.writeln('Usage: glue session diff <id>');
      return ExitCodes.usage;
    }
    final env = Environment.detect();
    final session = findSessionOrReport(env, args.first);
    if (session == null) return 1;
    final patch = session.patchPath;
    if (patch == null) {
      stderr.writeln('No patch found for session ${args.first}');
      return 1;
    }
    stdout.write(File(patch).readAsStringSync());
    return 0;
  }
}
