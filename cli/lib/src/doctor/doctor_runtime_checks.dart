/// Runtime health checks: the active execution runtime and the host git state
/// cloud runtimes depend on.
library;

import 'dart:io';

import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue/src/doctor/doctor.dart';

void checkRuntime(List<DoctorFinding> findings, Environment environment) {
  const section = 'Runtime';
  void add(DoctorSeverity severity, String message) =>
      addFinding(findings, section, severity, message);

  GlueConfig config;
  try {
    config = GlueConfig.load(environment: environment);
  } on Object catch (e) {
    add(
      DoctorSeverity.warning,
      'Could not load config to determine runtime: $e',
    );
    return;
  }

  final selected = config.effectiveRuntime;
  add(DoctorSeverity.ok, 'Active runtime: $selected');

  final registered = RuntimeFactory.registeredAdapters().toList();
  if (registered.isNotEmpty) {
    add(
      DoctorSeverity.info,
      'Registered cloud adapters: ${registered.join(', ')}',
    );
  }

  // host/docker stay in the surface — they read GlueConfig/Environment
  // directly and have no cloud probe to delegate. Every other runtime
  // delegates readiness probing to its adapter via the factory.
  switch (selected) {
    case 'host':
      add(
        DoctorSeverity.info,
        'Commands run on the host shell (no isolation).',
      );
      return;
    case 'docker':
      add(
        DoctorSeverity.info,
        'Docker image: ${config.dockerConfig.image} '
        '(shell: ${config.dockerConfig.shell})',
      );
      return;
  }

  _checkHostGitForCloud(add);

  if (!registered.contains(selected)) {
    add(
      DoctorSeverity.error,
      'Runtime "$selected" is not host/docker and no '
      'registered cloud adapter matches.',
    );
    return;
  }

  final ctx = RuntimeDiagnosticContext(
    options: config.runtimeOptions,
    env: (key) => environment.vars[key],
  );
  for (final d in RuntimeFactory.diagnose(selected, ctx)) {
    add(runtimeDiagnosticSeverity(d.level), d.message);
  }
}

/// Phase 4: host-side git is required by bundle bootstrap (used for
/// every cloud runtime). Warn early if it's missing so the user doesn't
/// discover this at first cloud session start. CLI-appropriate (probes
/// the host, not the sandbox), so it stays in the surface.
void _checkHostGitForCloud(void Function(DoctorSeverity, String) add) {
  try {
    final gitProbe = Process.runSync('git', ['--version']);
    if (gitProbe.exitCode == 0) {
      add(
        DoctorSeverity.ok,
        'Host git: ${(gitProbe.stdout as String).trim()} '
        '(bundle bootstrap available)',
      );
    } else {
      add(
        DoctorSeverity.warning,
        'Host git not runnable — bundle bootstrap is unavailable, '
        'cloud sessions will fall back to clone-from-remote '
        '(requires reachable origin + pushed HEAD)',
      );
    }
  } on ProcessException {
    add(
      DoctorSeverity.warning,
      'git not on host PATH — bundle bootstrap is unavailable, '
      'cloud sessions will fall back to clone-from-remote',
    );
  }
}

/// Maps a runtime adapter's [RuntimeDiagnosticLevel] onto the doctor's
/// own severity scale. The adapter owns the probing logic; doctor only
/// renders.
DoctorSeverity runtimeDiagnosticSeverity(RuntimeDiagnosticLevel level) {
  return switch (level) {
    RuntimeDiagnosticLevel.ok => DoctorSeverity.ok,
    RuntimeDiagnosticLevel.info => DoctorSeverity.info,
    RuntimeDiagnosticLevel.warn => DoctorSeverity.warning,
    RuntimeDiagnosticLevel.error => DoctorSeverity.error,
  };
}
