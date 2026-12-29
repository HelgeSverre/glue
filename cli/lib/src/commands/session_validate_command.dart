/// `glue session validate` — schema-check one session directory (or the whole
/// store) against the generated session schemas.
library;

import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/generated/session_schemas_generated.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:json_schema/json_schema.dart';
import 'package:path/path.dart' as p;

class SessionValidateCommand extends Command<int> {
  SessionValidateCommand() {
    argParser
      ..addFlag(
        'all',
        negatable: false,
        help: 'Validate every session under GLUE_HOME.',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit validation summary as JSON instead of styled text.',
      );
  }

  @override
  String get name => 'validate';

  @override
  String get description =>
      'Validate session metadata and transcript rows against the public contract.';

  @override
  Future<int> run() async {
    final validateAll = argResults!.flag('all');
    final asJson = argResults!.flag('json');
    final rest = argResults!.rest;
    if (validateAll == rest.isNotEmpty) {
      usageException('pass exactly one session ID/path, or --all');
    }
    final env = Environment.detect();
    final sessionsDir = Directory(env.sessionsDir);
    final roots = validateAll
        ? (sessionsDir.existsSync()
              ? sessionsDir.listSync().whereType<Directory>().toList()
              : <Directory>[])
        : [_resolveSessionDir(rest.single, env)];
    final metaSchema = JsonSchema.create(
      jsonDecode(sessionMetaV5SchemaJson) as Object,
      schemaVersion: SchemaVersion.draft2020_12,
    );
    final eventSchema = JsonSchema.create(
      jsonDecode(conversationEventV1SchemaJson) as Object,
      schemaVersion: SchemaVersion.draft2020_12,
    );

    final errorMessages = <String>[];
    final warningMessages = <String>[];
    for (final dir in roots) {
      _validateSessionDirectory(
        dir,
        metaSchema,
        eventSchema,
        errors: errorMessages,
        warnings: warningMessages,
      );
    }

    if (asJson) {
      stdout.writeln(
        const JsonEncoder.withIndent('  ').convert({
          'ok': errorMessages.isEmpty,
          'session_count': roots.length,
          'error_count': errorMessages.length,
          'warning_count': warningMessages.length,
          'errors': errorMessages,
          'warnings': warningMessages,
        }),
      );
      return errorMessages.isEmpty ? 0 : 1;
    }

    final errAnsi = stderrSupportsAnsi();
    for (final warning in warningMessages) {
      stderr.writeln('  ${cliWarn(warning, ansiEnabled: errAnsi)}');
    }
    for (final error in errorMessages) {
      stderr.writeln('  ${cliError(error, ansiEnabled: errAnsi)}');
    }

    if (errorMessages.isEmpty) {
      final detail = warningMessages.isEmpty
          ? '(0 errors)'
          : '(0 errors · ${warningMessages.length} warning${warningMessages.length == 1 ? '' : 's'})';
      stdout.writeln(
        cliOk(
          'Validated ${roots.length} session${roots.length == 1 ? '' : 's'}',
          detail: detail,
        ),
      );
      return 0;
    }
    stderr.writeln(
      cliError(
        '${errorMessages.length} validation error${errorMessages.length == 1 ? '' : 's'}',
        detail:
            '${warningMessages.length} warning${warningMessages.length == 1 ? '' : 's'}',
        ansiEnabled: errAnsi,
      ),
    );
    return 1;
  }
}

Directory _resolveSessionDir(String value, Environment env) {
  final direct = Directory(value);
  if (direct.existsSync()) return direct;
  final byId = Directory(p.join(env.sessionsDir, value));
  if (byId.existsSync()) return byId;
  throw UsageException('session not found: $value', 'glue session validate');
}

void _validateSessionDirectory(
  Directory dir,
  JsonSchema metaSchema,
  JsonSchema eventSchema, {
  required List<String> errors,
  required List<String> warnings,
}) {
  final metaFile = File(p.join(dir.path, 'meta.json'));
  try {
    final meta = jsonDecode(metaFile.readAsStringSync());
    final version = meta is Map ? meta['schema_version'] as int? ?? 1 : 0;
    if (version == SessionMeta.currentSchemaVersion) {
      final result = metaSchema.validate(meta, validateFormats: true);
      for (final error in result.errors) {
        errors.add('${metaFile.path}: ${error.toString()}');
      }
    } else {
      warnings.add('${metaFile.path}: legacy metadata v$version');
    }
  } catch (error) {
    errors.add('${metaFile.path}: $error');
  }

  final transcript = File(p.join(dir.path, 'conversation.jsonl'));
  if (!transcript.existsSync()) return;
  final lines = transcript.readAsLinesSync();
  for (var i = 0; i < lines.length; i++) {
    try {
      final event = jsonDecode(lines[i]);
      final version = event is Map ? event['schema_version'] as int? : null;
      if (version == null) {
        warnings.add('${transcript.path}:${i + 1}: missing schema_version');
        continue;
      }
      final result = eventSchema.validate(event, validateFormats: true);
      for (final error in result.errors) {
        errors.add('${transcript.path}:${i + 1}: ${error.toString()}');
      }
    } catch (error) {
      errors.add('${transcript.path}:${i + 1}: $error');
    }
  }
}
