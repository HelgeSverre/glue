import 'dart:convert';
import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:glue/src/doctor/doctor.dart';
import 'package:glue_harness/glue_harness.dart';

class DoctorCommand extends Command<int> {
  DoctorCommand() {
    argParser
      ..addFlag(
        'verbose',
        abbr: 'v',
        negatable: false,
        help:
            'Include informational findings (e.g., empty session directories).',
      )
      ..addFlag(
        'json',
        negatable: false,
        help: 'Emit diagnostics as JSON instead of styled text.',
      );
  }

  @override
  String get name => 'doctor';

  @override
  String get description => 'Inspect Glue installation and config health.';

  @override
  Future<int> run() async {
    final report = runDoctor(Environment.detect());
    if (argResults!.flag('json')) {
      stdout.writeln(
        const JsonEncoder.withIndent('  ').convert(report.toJson()),
      );
      return report.hasErrors ? 1 : 0;
    }
    stdout.write(
      renderDoctorReport(report, verbose: argResults!.flag('verbose')),
    );
    return report.hasErrors ? 1 : 0;
  }
}
