/// Installation and configuration health checks for `glue doctor`.
///
/// `runDoctor` is the orchestrator; the check families live in sibling files
/// and rendering lives in `doctor_format.dart` so each unit stays concise.
library;

import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import 'package:glue_harness/glue_harness.dart';

import 'package:glue/src/doctor/doctor_config_checks.dart';
import 'package:glue/src/doctor/doctor_runtime_checks.dart';
import 'package:glue/src/doctor/doctor_session_checks.dart';

export 'package:glue/src/doctor/doctor_format.dart';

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

  Map<String, Object?> toJson() => {
    'section': section,
    'severity': severity.name,
    'message': message,
    'path': ?path,
  };
}

class DoctorReport {
  const DoctorReport(this.findings, {this.glueHome});

  final List<DoctorFinding> findings;
  final String? glueHome;

  int get okCount =>
      findings.where((f) => f.severity == DoctorSeverity.ok).length;

  int get infoCount =>
      findings.where((f) => f.severity == DoctorSeverity.info).length;

  int get warningCount =>
      findings.where((f) => f.severity == DoctorSeverity.warning).length;

  int get errorCount =>
      findings.where((f) => f.severity == DoctorSeverity.error).length;

  bool get hasErrors => errorCount > 0;

  Map<String, Object?> toJson() => {
    'glue_home': ?glueHome,
    'ok': !hasErrors,
    'summary': {
      'ok': okCount,
      'info': infoCount,
      'warning': warningCount,
      'error': errorCount,
    },
    'findings': [for (final f in findings) f.toJson()],
  };
}

/// Reads [path], decodes it as JSON, and asserts the root is an object.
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

/// Single finding-sink keeping the `(section, severity, message, path)` tuple
/// consistent across all check families.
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

  add('Environment', DoctorSeverity.ok, 'GLUE_HOME', path: environment.glueDir);
  add('Environment', DoctorSeverity.ok, 'cwd', path: environment.cwd);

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
  checkPath(
    findings,
    'Core files',
    'skills/',
    environment.skillsDir,
    isDir: true,
  );

  checkConfigYaml(findings, environment.configYamlPath);
  checkJsonObject(findings, 'Configuration', environment.configPath);
  checkCredentialsJson(findings, environment.credentialsPath);
  checkCatalogFiles(findings, environment);
  checkConfigValidation(findings, environment);
  checkObservability(findings, environment);
  checkAgentModelTools(findings, environment);
  checkRuntime(findings, environment);
  checkSessions(findings, environment.sessionsDir);
  checkTmpFiles(findings, environment.glueDir);

  return DoctorReport(findings, glueHome: environment.glueDir);
}
