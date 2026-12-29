import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/commands/setup_command_format.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';

class SetupCheckResult {
  const SetupCheckResult({required this.exitCode, required this.stdout});

  final int exitCode;
  final String stdout;
}

Future<SetupCheckResult> runGlueSetupCheckForTest({
  Map<String, String>? environment,
  bool ansiEnabled = false,
}) async {
  final home = resolveGlueDir(vars: environment ?? Environment.detect().vars);
  return SetupCheckResult(
    exitCode: 0,
    stdout: formatSetupCheck(home: home, ansiEnabled: ansiEnabled),
  );
}

class SetupCommand extends Command<int> {
  SetupCommand() {
    argParser.addFlag(
      'check',
      defaultsTo: true,
      negatable: false,
      help: 'Print setup guidance for terminal-based ACP registry auth.',
    );
  }

  @override
  String get name => 'setup';

  @override
  String get description => 'Show terminal setup steps for Glue.';

  @override
  Future<int> run() async {
    final home = resolveGlueDir(vars: Environment.detect().vars);
    stdout.writeln(formatSetupCheck(home: home));
    return 0;
  }
}
