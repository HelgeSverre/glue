/// Installation and configuration health checks for `glue doctor`.
///
/// `runDoctor` is the orchestrator; the check families live in sibling files
/// so a new check has an obvious home and the entry point stays readable.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:glue_harness/glue_harness.dart';
import 'package:glue/src/terminal/brand.dart';
import 'package:glue/src/terminal/tty_style.dart';

import 'package:glue/src/doctor/doctor_config_checks.dart';
import 'package:glue/src/doctor/doctor_runtime_checks.dart';
import 'package:glue/src/doctor/doctor_session_checks.dart';

enum DoctorSeverity { ok, info, warning, error }

class DoctorFinding {
  const DoctorFinding({
    required this.severity,
    required this.section,
    required this.message,
    this.path,
  });

  final DoctorSeverity severity;
  final String section;
  final String message;
  final String? path;
}

class DoctorReport {
  const DoctorReport(this.findings);

  final List<DoctorFinding> findings;

  int get okCount =>
      findings.where((f) => f.severity == DoctorSeverity.ok).length;

  int get infoCount =>
      findings.where((f) => f.severity == DoctorSeverity.info).length;

  int get warningCount =>
      findings.where((f) => f.severity == DoctorSeverity.warning).length;

  int get errorCount =>
      findings.where((f) => f.severity == DoctorSeverity.error).length;

  bool get hasErrors => errorCount > 0;
}

/// Reads [path], decodes it as JSON, and asserts the root is an object.
///
/// Returns the decoded [Map] on success. On a parse error or a
/// non-object root it adds the appropriate `error` finding under
/// [section] (using `<basename> root must be an object` /
/// `<basename> parse failed: …`) and returns `null`. Callers that have
/// already established the file exists pass it straight through; the
/// shared messages keep the three JSON-object validators in lockstep.
Map<dynamic, dynamic>? parseJsonObject(
  List<DoctorFinding> findings,
  String section,
  String path,
) {
  try {
    final decoded = jsonDecode(File(path).readAsStringSync());
    if (decoded is! Map) {
      addFinding(
        findings,
        section,
        DoctorSeverity.error,
        '${p.basename(path)} root must be an object',
        path: path,
      );
      return null;
    }
    return decoded;
  } on Object catch (e) {
    addFinding(
      findings,
      section,
      DoctorSeverity.error,
      '${p.basename(path)} parse failed: $e',
      path: path,
    );
    return null;
  }
}

void checkJsonObject(
  List<DoctorFinding> findings,
  String section,
  String path,
) {
  if (!File(path).existsSync()) return;
  if (parseJsonObject(findings, section, path) == null) return;
  addFinding(
    findings,
    section,
    DoctorSeverity.ok,
    '${p.basename(path)} parsed',
    path: path,
  );
}

/// Returns the absolute path of the most recently modified file in [dir]
/// whose name starts with [prefix] and ends with [suffix], or `null` when
/// the directory is missing or no matching file exists.
String? latestLogFile(String dir, String prefix, String suffix) {
  final directory = Directory(dir);
  if (!directory.existsSync()) return null;
  File? newest;
  DateTime? newestMtime;
  for (final entry in directory.listSync()) {
    if (entry is! File) continue;
    final name = p.basename(entry.path);
    if (!name.startsWith(prefix) || !name.endsWith(suffix)) continue;
    final mtime = entry.statSync().modified;
    if (newestMtime == null || mtime.isAfter(newestMtime)) {
      newest = entry;
      newestMtime = mtime;
    }
  }
  return newest?.path;
}

/// Single finding-sink: every section routes its findings through this
/// so the `DoctorFinding(...)` constructor isn't hand-rolled at ~50 call
/// sites. Keeps the (section, severity, message, path) tuple shape — the
/// thing tests assert on — in one place.
void addFinding(
  List<DoctorFinding> findings,
  String section,
  DoctorSeverity severity,
  String message, {
  String? path,
}) {
  findings.add(
    DoctorFinding(
      section: section,
      severity: severity,
      message: message,
      path: path,
    ),
  );
}

DoctorReport runDoctor(Environment environment) {
  final findings = <DoctorFinding>[];

  void add(
    String section,
    DoctorSeverity severity,
    String message, {
    String? path,
  }) => addFinding(findings, section, severity, message, path: path);

  add('Environment', DoctorSeverity.ok, 'GLUE_HOME: ${environment.glueDir}');
  add('Environment', DoctorSeverity.ok, 'cwd: ${environment.cwd}');

  checkPath(findings, 'Core files', 'config.yaml', environment.configYamlPath);
  checkPath(findings, 'Core files', 'preferences.json', environment.configPath);
  checkPath(
    findings,
    'Core files',
    'credentials.json',
    environment.credentialsPath,
  );
  checkPath(findings, 'Core files', 'models.yaml', environment.modelsYamlPath);
  checkPath(
    findings,
    'Core files',
    'sessions/',
    environment.sessionsDir,
    isDir: true,
  );
  checkPath(findings, 'Core files', 'logs/', environment.logsDir, isDir: true);
  checkPath(
    findings,
    'Core files',
    'cache/',
    environment.cacheDir,
    isDir: true,
  );

  checkConfigYaml(findings, environment.configYamlPath);
  checkJsonObject(findings, 'Preferences', environment.configPath);
  checkCredentialsJson(findings, environment.credentialsPath);
  checkCatalog(findings, 'Catalog', environment.modelsYamlPath);
  checkCatalog(findings, 'Catalog cache', environment.catalogCachePath);
  checkConfigValidation(findings, environment);
  checkObservability(findings, environment);
  checkAgentModelTools(findings, environment);
  checkRuntime(findings, environment);
  checkSessions(findings, environment.sessionsDir);
  checkTmpFiles(findings, environment.glueDir);

  return DoctorReport(findings);
}

String marker(DoctorSeverity severity) {
  return switch (severity) {
    DoctorSeverity.ok => markerOk,
    DoctorSeverity.info => markerInfo,
    DoctorSeverity.warning => markerWarn,
    DoctorSeverity.error => markerError,
  };
}

String renderDoctorReport(DoctorReport report, {bool verbose = false}) {
  final buf = StringBuffer();
  buf.writeln('$brandDot ${styledOrPlain('Glue Doctor', (s) => s.bold)}');
  buf.writeln();

  final visible = verbose
      ? report.findings
      : report.findings
            .where((f) => f.severity != DoctorSeverity.info)
            .toList();

  String? currentSection;
  for (final finding in visible) {
    if (finding.section != currentSection) {
      if (currentSection != null) buf.writeln();
      currentSection = finding.section;
      buf.writeln(styledOrPlain(finding.section, (s) => s.bold));
    }
    final suffix = finding.path == null
        ? ''
        : '  ${styledOrPlain(finding.path!, (s) => s.gray)}';
    buf.writeln('  ${marker(finding.severity)} ${finding.message}$suffix');
  }

  final hiddenInfo = report.infoCount - (verbose ? report.infoCount : 0);

  buf.writeln();
  buf.writeln(styledOrPlain('Summary', (s) => s.bold));
  if (report.hasErrors || report.warningCount > 0) {
    buf.writeln(
      '  ${styledOrPlain('${report.okCount} ok', (s) => s.green)}  '
      '${styledOrPlain('${report.warningCount} warn', (s) => s.yellow)}  '
      '${styledOrPlain('${report.errorCount} error', (s) => s.red)}',
    );
  } else {
    buf.writeln(
      '  ${styledOrPlain('✓ All checks passed', (s) => s.green)}  '
      '${styledOrPlain('(${report.okCount} ok)', (s) => s.gray)}',
    );
  }
  if (hiddenInfo > 0) {
    buf.writeln(
      '  ${styledOrPlain('$hiddenInfo info hidden — rerun with --verbose to show', (s) => s.gray)}',
    );
  }
  return buf.toString();
}
