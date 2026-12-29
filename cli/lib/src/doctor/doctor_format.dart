/// Human-readable renderer for `glue doctor` reports.
library;

import 'package:glue/src/doctor/doctor.dart';
import 'package:glue/src/rendering/columns.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';

String marker(DoctorSeverity severity, {bool? ansiEnabled}) {
  return switch (severity) {
    DoctorSeverity.ok => markerOkFor(ansiEnabled: ansiEnabled),
    DoctorSeverity.info => markerInfoFor(ansiEnabled: ansiEnabled),
    DoctorSeverity.warning => markerWarnFor(ansiEnabled: ansiEnabled),
    DoctorSeverity.error => markerErrorFor(ansiEnabled: ansiEnabled),
  };
}

String renderDoctorReport(
  DoctorReport report, {
  bool verbose = false,
  bool? ansiEnabled,
}) {
  final ansi = ansiEnabled ?? stdoutSupportsAnsi();
  final buf = StringBuffer();
  buf.writeln(
    cliHeader('Glue doctor', meta: report.glueHome, ansiEnabled: ansi),
  );
  buf.writeln();

  final visible = verbose
      ? report.findings
      : report.findings
            .where((f) => f.severity != DoctorSeverity.info)
            .toList();

  final sections = <String, List<DoctorFinding>>{};
  for (final finding in visible) {
    (sections[finding.section] ??= <DoctorFinding>[]).add(finding);
  }

  var firstSection = true;
  for (final entry in sections.entries) {
    if (!firstSection) buf.writeln();
    firstSection = false;
    buf.writeln(styledOrPlain(entry.key, (s) => s.bold, ansiEnabled: ansi));

    final hasAnyPath = entry.value.any((f) => f.path != null);
    if (hasAnyPath) {
      final rows = [
        for (final f in entry.value)
          [
            '${marker(f.severity, ansiEnabled: ansi)} ${f.message}',
            f.path ?? '',
          ],
      ];
      buf.writeln(
        formatColumns(
          rows,
          styles: [
            null,
            (s) => styledOrPlain(s, (st) => st.gray, ansiEnabled: ansi),
          ],
        ),
      );
    } else {
      for (final f in entry.value) {
        buf.writeln('  ${marker(f.severity, ansiEnabled: ansi)} ${f.message}');
      }
    }
  }

  final hiddenInfo = report.infoCount - (verbose ? report.infoCount : 0);

  buf.writeln();
  buf.writeln(styledOrPlain('Summary', (s) => s.bold, ansiEnabled: ansi));
  if (report.hasErrors || report.warningCount > 0) {
    buf.writeln(
      '  ${styledOrPlain('${report.okCount} ok', (s) => s.green, ansiEnabled: ansi)}  '
      '${styledOrPlain('${report.warningCount} warn', (s) => s.yellow, ansiEnabled: ansi)}  '
      '${styledOrPlain('${report.errorCount} error', (s) => s.red, ansiEnabled: ansi)}',
    );
  } else {
    final detail = hiddenInfo > 0
        ? '(${report.okCount} ok · $hiddenInfo info hidden, pass --verbose)'
        : '(${report.okCount} ok)';
    buf.writeln(
      '  ${markerOkFor(ansiEnabled: ansi)} '
      '${styledOrPlain('All checks passed', (s) => s.green, ansiEnabled: ansi)}  '
      '${styledOrPlain(detail, (s) => s.gray, ansiEnabled: ansi)}',
    );
  }
  if ((report.hasErrors || report.warningCount > 0) && hiddenInfo > 0) {
    buf.writeln(
      cliHint(
        '$hiddenInfo info hidden — rerun with --verbose to show',
        ansiEnabled: ansi,
      ),
    );
  }
  return buf.toString();
}
