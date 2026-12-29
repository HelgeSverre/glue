import 'dart:convert';
import 'dart:io';

import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';
import 'package:glue_harness/glue_harness.dart';

/// Encodes a consistent `snake_case` JSON error document to stdout when
/// `--json` is active so downstream pipelines (`| jq`) never receive 0 bytes.
void writeJsonError(String message, {int exitCode = 1}) {
  stdout.writeln(
    const JsonEncoder.withIndent('  ')
        .convert({'error': message, 'exit_code': exitCode}),
  );
}

GlueConfig? safeLoadConfig({bool asJson = false}) {
  try {
    return GlueConfig.load(environment: Environment.detect());
  } on ConfigError catch (e) {
    if (asJson) {
      writeJsonError('Failed to load config: ${e.message}');
    } else {
      stderr.writeln(
        cliError(
          'Failed to load config: ${e.message}',
          ansiEnabled: stderrSupportsAnsi(),
        ),
      );
    }
    return null;
  }
}
