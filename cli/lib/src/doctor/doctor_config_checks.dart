/// Config-file health checks: `config.yaml`, preferences, credentials, the
/// catalog files, the resolved model/provider wiring, and observability.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'package:glue_harness/glue_harness.dart';
import 'package:glue/src/commands/config_command.dart';

import 'package:glue/src/doctor/doctor.dart';

void checkConfigYaml(List<DoctorFinding> findings, String path) {
  final file = File(path);
  if (!file.existsSync()) return;
  try {
    final yaml = loadYaml(file.readAsStringSync());
    if (yaml != null && yaml is! YamlMap) {
      addFinding(
        findings,
        'Config file',
        DoctorSeverity.error,
        'config.yaml root must be a mapping',
        path: path,
      );
      return;
    }
    addFinding(
      findings,
      'Config file',
      DoctorSeverity.ok,
      'config.yaml parsed',
      path: path,
    );
  } on Object catch (e) {
    addFinding(
      findings,
      'Config file',
      DoctorSeverity.error,
      'config.yaml parse failed: $e',
      path: path,
    );
  }
}

void checkCredentialsJson(List<DoctorFinding> findings, String path) {
  if (!File(path).existsSync()) return;
  final decoded = parseJsonObject(findings, 'Credentials', path);
  if (decoded == null) return;
  final providers = decoded['providers'];
  if (providers != null && providers is! Map) {
    addFinding(
      findings,
      'Credentials',
      DoctorSeverity.error,
      'credentials.json providers must be an object',
      path: path,
    );
    return;
  }
  addFinding(
    findings,
    'Credentials',
    DoctorSeverity.ok,
    'credentials.json parsed',
    path: path,
  );
}

void checkCatalogFiles(List<DoctorFinding> findings, Environment environment) {
  checkCatalog(
    findings,
    'Catalog',
    environment.modelsYamlPath,
    allowPartial: true,
  );
  checkCatalog(findings, 'Catalog cache', environment.catalogCachePath);
}

void checkCatalog(
  List<DoctorFinding> findings,
  String section,
  String path, {
  bool allowPartial = false,
}) {
  final file = File(path);
  if (!file.existsSync()) return;
  try {
    parseCatalogYaml(file.readAsStringSync(), allowPartial: allowPartial);
    addFinding(
      findings,
      section,
      DoctorSeverity.ok,
      '${p.basename(path)} parsed',
      path: path,
    );
  } on CatalogParseException catch (e) {
    addFinding(
      findings,
      section,
      DoctorSeverity.error,
      '${p.basename(path)} parse failed: ${e.message}',
      path: path,
    );
  } on Object catch (e) {
    addFinding(
      findings,
      section,
      DoctorSeverity.error,
      '${p.basename(path)} parse failed: $e',
      path: path,
    );
  }
}

void checkConfigValidation(
  List<DoctorFinding> findings,
  Environment environment,
) {
  final result = validateUserConfig(environment);
  addFinding(
    findings,
    'Config validation',
    result.ok ? DoctorSeverity.ok : DoctorSeverity.error,
    result.message,
    path: environment.configYamlPath,
  );
}

/// Catalog-only check: does the active model declare the `tools`
/// capability? When it doesn't, the agent loop will start in chat-only
/// mode (soft fallback in `ServiceLocator`). Surface as an info finding
/// — not an error — so `glue doctor` exits 0 and the user is just told
/// what to expect.
///
/// Uncatalogued tags fall through to the runtime catch in
/// `AgentCore` (`ToolsNotSupportedException` → same end state); doctor
/// stays silent for them since the catalog is the only source of truth
/// at diagnostic time.
void checkAgentModelTools(
  List<DoctorFinding> findings,
  Environment environment,
) {
  GlueConfig config;
  try {
    config = GlueConfig.load(environment: environment);
  } on Object {
    // Config-load failures already surface in the Config validation
    // section above; don't double-report.
    return;
  }
  final ref = config.activeModel;
  final def = config.catalogData.providers[ref.providerId]?.models[ref.modelId];
  if (def == null || def.capabilities.isEmpty) return;
  if (def.capabilities.contains('tools')) return;
  addFinding(
    findings,
    'Agent model',
    DoctorSeverity.info,
    '$ref does not declare the "tools" capability — '
        'sessions will run in chat-only mode. '
        'Use /model to switch to a tool-capable model.',
  );
}

void checkObservability(List<DoctorFinding> findings, Environment environment) {
  // Pull effective observability settings from the loaded config when possible.
  // If the config cannot be loaded (e.g. legacy-shape YAML), fall back to the
  // default observability settings so the section still renders useful paths.
  ObservabilityConfig observability;
  try {
    final config = GlueConfig.load(environment: environment);
    observability = config.observability;
  } on Object {
    observability = const ObservabilityConfig();
  }

  const section = 'Observability';
  final logsDir = environment.logsDir;
  void add(DoctorSeverity severity, String message, {String? path}) =>
      addFinding(findings, section, severity, message, path: path);

  add(DoctorSeverity.info, 'debug: ${observability.debug ? 'on' : 'off'}');
  add(DoctorSeverity.info, 'Log directory: $logsDir', path: logsDir);

  final otel = observability.otel;
  add(
    otel.isConfigured ? DoctorSeverity.ok : DoctorSeverity.info,
    otel.isConfigured
        ? 'OTEL export: on (${normalizeOtlpTracesEndpoint(otel.endpoint!)})'
        : 'OTEL export: off',
  );
  if (otel.isConfigured) {
    add(DoctorSeverity.info, 'OTEL service: ${otel.serviceName}');
    add(
      DoctorSeverity.info,
      'OTEL headers: ${redactOtelHeadersForDisplay(otel.headers)}',
    );
  }

  final latestSpanLog = latestLogFile(logsDir, 'spans-', '.jsonl');
  add(
    DoctorSeverity.info,
    latestSpanLog == null
        ? 'no recent span logs'
        : 'Recent span log: ${p.basename(latestSpanLog)}',
    path: latestSpanLog,
  );

  if (latestSpanLog != null) {
    add(
      DoctorSeverity.info,
      'Export a session as a Firefox Profiler trace: '
      '`glue trace export <sessionId>` (or `--latest`).',
    );
  }

  if (observability.debug) {
    final latestHttpLog = latestLogFile(logsDir, 'http-', '.jsonl');
    add(
      DoctorSeverity.info,
      latestHttpLog == null
          ? 'no recent http logs'
          : 'Recent http log: ${p.basename(latestHttpLog)}',
      path: latestHttpLog,
    );
  }

  add(DoctorSeverity.info, 'Body cap: ${observability.maxBodyBytes} bytes');

  add(
    observability.redact ? DoctorSeverity.info : DoctorSeverity.warning,
    observability.redact
        ? 'Redaction: enabled'
        : 'Redaction: disabled — debug logs may contain secrets',
  );
}

void checkPath(
  List<DoctorFinding> findings,
  String section,
  String label,
  String path, {
  bool isDir = false,
}) {
  final exists = isDir ? Directory(path).existsSync() : File(path).existsSync();
  addFinding(
    findings,
    section,
    exists ? DoctorSeverity.ok : DoctorSeverity.warning,
    exists ? '$label exists' : '$label missing',
    path: path,
  );
}
