import 'dart:io';

import 'package:glue_strategies/glue_strategies.dart';

import 'package:glue_runtimes/src/daytona/config.dart';
import 'package:glue_runtimes/src/daytona/runtime.dart';

/// Builds a [DaytonaConfig] from a `runtime_options` map and the
/// process environment. Used by the registration helper below; exposed
/// so tests can verify the parsing independently of the live API.
///
/// v2 uses one control plane; select a region by region_id. Explicit
/// legacy v0 control-plane URLs remain supported during migration.
DaytonaConfig daytonaConfigFromOptions(
  Map<String, Object?> options, {
  Map<String, String>? env,
}) {
  final e = env ?? Platform.environment;
  final apiKey = (options['api_key'] as String?) ?? e['DAYTONA_API_KEY'] ?? '';
  final versionValue = options['api_version'] ?? e['DAYTONA_API_VERSION'];
  final version = versionValue == null ? null : int.tryParse('$versionValue');
  if (versionValue != null && version != 0 && version != 2) {
    throw ArgumentError('daytona.api_version must be 0 or 2');
  }
  final timeoutValue =
      options['sandbox_timeout_seconds'] ??
      e['DAYTONA_SANDBOX_TIMEOUT_SECONDS'] ??
      14400;
  final timeout = int.tryParse('$timeoutValue');
  if (timeout == null || timeout < 1 || timeout > 2147483647) {
    throw ArgumentError(
      'daytona.sandbox_timeout_seconds must be a positive integer',
    );
  }
  final apiBaseUrl =
      (options['api_base_url'] as String?) ??
      e['DAYTONA_API_BASE_URL'] ??
      (version == 0 ? DaytonaConfig.v0BaseUrl : DaytonaConfig.v2BaseUrl);
  final toolboxOverride =
      (options['toolbox_base_url'] as String?) ?? e['DAYTONA_TOOLBOX_BASE_URL'];
  final snapshot = (options['snapshot'] as String?) ?? e['DAYTONA_SNAPSHOT'];
  return DaytonaConfig(
    apiKey: apiKey,
    apiBaseUrl: apiBaseUrl,
    toolboxBaseUrlOverride: toolboxOverride,
    snapshot: snapshot,
    image: (options['image'] as String?) ?? e['DAYTONA_IMAGE'],
    regionId: (options['region_id'] as String?) ?? e['DAYTONA_REGION_ID'],
    apiVersionOverride: version,
    sandboxTimeoutSeconds: timeout,
  );
}

/// Registers the Daytona adapter with [RuntimeFactory]. Call once at
/// startup before [ServiceLocator.create]:
///
/// ```dart
/// void main() async {
///   registerDaytonaRuntime();
///   await runGlue();
/// }
/// ```
void registerDaytonaRuntime() {
  RuntimeFactory.register('daytona', ({
    required cwd,
    required options,
    eventSink,
  }) async {
    final daytonaConfig = daytonaConfigFromOptions(options);
    // DaytonaRuntime implements RuntimeSession directly, so the
    // adapter just constructs and returns it.
    return DaytonaRuntime.start(
      config: daytonaConfig,
      hostCwd: cwd,
      eventSink: eventSink,
    );
  });
  RuntimeFactory.registerDiagnostics('daytona', daytonaDiagnostics);
}

/// Daytona readiness probe: API key presence and the resolved sandbox
/// shape. Owned by the adapter so the surface (`glue doctor`) stays
/// free of Daytona-specific knowledge.
Iterable<RuntimeDiagnostic> daytonaDiagnostics(RuntimeDiagnosticContext ctx) {
  final hasKey =
      (ctx.options['api_key'] as String?)?.isNotEmpty == true ||
      (ctx.env('DAYTONA_API_KEY')?.isNotEmpty ?? false);
  final resolved = daytonaConfigFromOptions(
    ctx.options,
    env: {
      for (final key in [
        'DAYTONA_API_BASE_URL',
        'DAYTONA_API_VERSION',
        'DAYTONA_SNAPSHOT',
        'DAYTONA_IMAGE',
        'DAYTONA_REGION_ID',
        'DAYTONA_SANDBOX_TIMEOUT_SECONDS',
      ])
        if (ctx.env(key) != null) key: ctx.env(key)!,
    },
  );
  final image = resolved.effectiveImage;
  return [
    hasKey
        ? const RuntimeDiagnostic.ok('DAYTONA_API_KEY: present')
        : const RuntimeDiagnostic.error(
            'DAYTONA_API_KEY missing — set the env var or daytona.api_key in config',
          ),
    RuntimeDiagnostic.info(
      image == null
          ? 'Daytona: default sandbox shape (provider default)'
          : 'Daytona ${resolved.usesV0 ? 'snapshot' : 'image'}: $image',
    ),
    if (resolved.usesV0)
      const RuntimeDiagnostic.warn(
        'Daytona v0: Tier 1 containers stop January 7, 2027; '
        'migrate to v2 and remove the legacy API URL.',
      )
    else
      RuntimeDiagnostic.info(
        'Daytona v2 sandbox lifetime: ${resolved.sandboxTimeoutSeconds}s',
      ),
  ];
}
