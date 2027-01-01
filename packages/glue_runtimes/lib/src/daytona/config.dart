/// Configuration for the Daytona runtime adapter.
///
/// Daytona v2 uses a shared control plane and a per-sandbox toolbox
/// URL. The latter is discovered from the sandbox response. Existing
/// explicit v0 URLs ending in /api remain usable where v0 is still
/// supported; other custom endpoints can specify [apiVersionOverride].
class DaytonaConfig {
  static const v2BaseUrl = 'https://api.daytona.com';
  static const v0BaseUrl = 'https://app.daytona.io/api';

  final String apiKey;
  final String apiBaseUrl;
  final String? toolboxBaseUrlOverride;

  /// Legacy v0 snapshot, also accepted as a v2 image name after migration.
  final String? snapshot;

  /// v2 image name or id. Takes precedence over [snapshot].
  final String? image;

  /// v2 region id; omitted to use the provider/project default.
  final String? regionId;

  /// Explicit protocol version for custom deployments, otherwise infer
  /// v0 from an explicitly configured legacy /api control-plane path.
  final int? apiVersionOverride;

  int get apiVersion =>
      apiVersionOverride ??
      (Uri.parse(apiBaseUrl).path.replaceFirst(RegExp(r'/+$'), '') == '/api'
          ? 0
          : 2);
  bool get usesV0 => apiVersion == 0;
  String? get effectiveImage => image ?? snapshot;

  /// Explicit finite v2 lifetime avoids the default five-minute timeout,
  /// and bounds cost if the client crashes before deleting its sandbox.
  final int sandboxTimeoutSeconds;

  final Duration startTimeout;
  final Duration execTimeout;

  const DaytonaConfig({
    required this.apiKey,
    String? apiBaseUrl,
    this.toolboxBaseUrlOverride,
    this.snapshot,
    this.image,
    this.regionId,
    this.apiVersionOverride,
    this.sandboxTimeoutSeconds = 14400,
    this.startTimeout = const Duration(minutes: 2),
    this.execTimeout = const Duration(minutes: 30),
  }) : apiBaseUrl =
           apiBaseUrl ?? (apiVersionOverride == 0 ? v0BaseUrl : v2BaseUrl);

  DaytonaConfig copyWith({
    String? apiKey,
    String? apiBaseUrl,
    String? toolboxBaseUrlOverride,
    String? snapshot,
    String? image,
    String? regionId,
    int? apiVersionOverride,
    int? sandboxTimeoutSeconds,
    Duration? startTimeout,
    Duration? execTimeout,
  }) => DaytonaConfig(
    apiKey: apiKey ?? this.apiKey,
    apiBaseUrl:
        apiBaseUrl ?? (apiVersionOverride == null ? this.apiBaseUrl : null),
    toolboxBaseUrlOverride:
        toolboxBaseUrlOverride ?? this.toolboxBaseUrlOverride,
    snapshot: snapshot ?? this.snapshot,
    image: image ?? this.image,
    regionId: regionId ?? this.regionId,
    apiVersionOverride: apiVersionOverride ?? this.apiVersionOverride,
    sandboxTimeoutSeconds: sandboxTimeoutSeconds ?? this.sandboxTimeoutSeconds,
    startTimeout: startTimeout ?? this.startTimeout,
    execTimeout: execTimeout ?? this.execTimeout,
  );
}
