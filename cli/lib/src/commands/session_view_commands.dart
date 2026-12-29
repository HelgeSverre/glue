/// `glue session list|show|diff` — read-only views of the session store and
/// the runtime patches captured with cloud sessions.
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/commands/command_helpers.dart';
import 'package:glue/src/commands/exit_codes.dart';
import 'package:glue/src/commands/session_command.dart';
import 'package:glue/src/extensions/time_ago.dart';
import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue_harness/glue_harness.dart';

const _jsonEncoder = JsonEncoder.withIndent('  ');

class SessionListCommand extends Command<int> {
  SessionListCommand() {
    argParser
      ..addOption(
        'limit',
        abbr: 'n',
        defaultsTo: '20',
        help: 'Maximum number of recent sessions to display.',
      )
      ..addFlag(
        'all',
        negatable: false,
        help: 'Show all saved sessions without truncation.',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit session summaries as JSON instead of styled text.',
      );
  }

  @override
  String get name => 'list';

  @override
  String get description => 'List sessions with runtime + patch availability.';

  @override
  Future<int> run() async {
    final asJson = argResults!.flag('json');
    final showAll = argResults!.flag('all');
    final limitRaw = argResults!.option('limit')!;
    final limit = int.tryParse(limitRaw);
    if (!showAll && (limit == null || limit <= 0)) {
      if (asJson) {
        writeJsonError(
          '--limit must be a positive integer.',
          exitCode: ExitCodes.usage,
        );
      } else {
        stderr.writeln(
          cliError(
            '--limit must be a positive integer (got "$limitRaw").',
            ansiEnabled: stderrSupportsAnsi(),
          ),
        );
      }
      return ExitCodes.usage;
    }

    final env = Environment.detect();
    final sessions = listSessions(env);
    final displayed = showAll ? sessions : sessions.take(limit ?? 20).toList();

    if (asJson) {
      stdout.writeln(
        _jsonEncoder.convert({
          'total': sessions.length,
          'sessions': [
            for (final s in displayed)
              {
                'id': s.meta.id.value,
                'title': s.meta.title,
                'cwd': s.meta.cwd,
                'model_ref': s.meta.modelRef,
                'runtime': s.meta.runtimeId ?? 'host',
                'start_time': s.meta.startTime.toUtc().toIso8601String(),
                'status': s.meta.terminationStatus.name,
                'patch_path': s.patchPath,
                'patch_size_bytes': s.patchSizeBytes,
              },
          ],
        }),
      );
      return 0;
    }

    if (sessions.isEmpty) {
      stdout.writeln(cliHeader('Sessions'));
      stdout.writeln();
      stdout.writeln(cliHint('No sessions found in ${env.sessionsDir}.'));
      return 0;
    }

    final meta = displayed.length < sessions.length
        ? 'showing ${displayed.length} of ${sessions.length}'
        : '${sessions.length} total';
    stdout.writeln(cliHeader('Sessions', meta: meta));
    stdout.writeln();
    stdout.writeln(
      formatHeaderedTable(
        headers: const ['SESSION', 'RUNTIME', 'PATCH', 'UPDATED', 'TITLE'],
        rows: [
          for (final s in displayed)
            [
              s.meta.id.value,
              s.meta.runtimeId ?? 'host',
              _patchLabel(s),
              s.meta.startTime.timeAgo,
              s.meta.title ?? '(untitled)',
            ],
        ],
        styles: [
          null,
          (v) => styledOrPlain(v, (x) => x.gray),
          (v) => v == '—'
              ? styledOrPlain(v, (x) => x.gray)
              : styledOrPlain(v, (x) => x.green),
          (v) => styledOrPlain(v, (x) => x.gray),
          (v) => v == '(untitled)' ? styledOrPlain(v, (x) => x.gray) : v,
        ],
      ),
    );
    final omitted = sessions.length - displayed.length;
    if (omitted > 0) {
      stdout.writeln();
      stdout.writeln(
        cliHint(
          '$omitted older session${omitted == 1 ? '' : 's'} omitted — '
          'pass --all or --limit ${sessions.length} to show more',
        ),
      );
    }
    return 0;
  }

  String _patchLabel(SessionSummary s) {
    final path = s.patchPath;
    if (path == null) return '—';
    if (path.endsWith('.mbox')) return 'mbox';
    return '${s.patchSizeBytes ?? 0}B';
  }
}

class SessionShowCommand extends Command<int> {
  SessionShowCommand() {
    argParser.addFlag(
      'json',
      negatable: false,
      help: 'Emit session metadata as JSON instead of styled text.',
    );
  }

  @override
  String get name => 'show';

  @override
  String get description =>
      'Print metadata + the first screen of the patch for a session.';

  @override
  Future<int> run() async {
    final asJson = argResults!.flag('json');
    final args = argResults!.rest;
    if (args.isEmpty) {
      if (asJson) {
        writeJsonError(
          'Usage: glue session show <id>',
          exitCode: ExitCodes.usage,
        );
      } else {
        stderr.writeln(
          cliError(
            'Usage: glue session show <id>',
            ansiEnabled: stderrSupportsAnsi(),
          ),
        );
      }
      return ExitCodes.usage;
    }
    final env = Environment.detect();
    final session = asJson
        ? _findSessionQuiet(env, args.first)
        : findSessionOrReport(env, args.first);
    if (session == null) {
      if (asJson) {
        writeJsonError('Session "${args.first}" not found.');
      }
      return 1;
    }
    final m = session.meta;
    if (asJson) {
      stdout.writeln(
        _jsonEncoder.convert({
          ...m.toJson(),
          'patch_path': session.patchPath,
          'patch_size_bytes': session.patchSizeBytes,
        }),
      );
      return 0;
    }

    stdout.writeln(cliHeader('Session', meta: m.id.value));
    stdout.writeln();
    final rows = <List<String>>[
      [
        'started',
        '${m.startTime.toUtc().toIso8601String()} (${m.startTime.timeAgo})',
      ],
      ['model', m.modelRef],
      ['cwd', m.cwd],
      if (m.title != null) ['title', m.title!],
      ['runtime', m.runtimeId ?? 'host'],
      if (m.sandboxId != null) ['sandbox', m.sandboxId!],
      if (m.runtimeBootstrapSha != null) ['bootstrap', m.runtimeBootstrapSha!],
      if (m.runtimePatchPath != null)
        ['patch', m.runtimePatchPath!]
      else if (session.patchPath != null)
        ['patch', '${session.patchPath} (found by scan)'],
      if (m.runtimeClosedAt != null)
        ['closed', m.runtimeClosedAt!.toUtc().toIso8601String()],
      [
        'status',
        '$markerOk ${styledOrPlain(m.terminationStatus.name, (s) => s.green)}',
      ],
    ];
    stdout.writeln(
      formatColumns(
        rows,
        styles: [(s) => styledOrPlain(s, (x) => x.bold), null],
      ),
    );
    final patch = session.patchPath;
    if (patch != null) {
      final body = File(patch).readAsStringSync();
      final lines = body.split('\n').take(40).join('\n');
      stdout.writeln();
      stdout.writeln(cliHint('--- patch (first 40 lines) ---'));
      stdout.writeln(lines);
    }
    return 0;
  }
}

SessionSummary? _findSessionQuiet(Environment env, String id) {
  for (final s in listSessions(env)) {
    if (s.meta.id.value == id) return s;
  }
  return null;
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
      stderr.writeln(
        cliError(
          'Usage: glue session diff <id>',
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
    stdout.write(File(patch).readAsStringSync());
    return 0;
  }
}
