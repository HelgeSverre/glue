/// OAuth discovery for MCP servers: protected-resource metadata (RFC 9728),
/// authorization-server metadata (RFC 8414) and `WWW-Authenticate` challenge
/// parsing.
///
/// Pure protocol: given a server URL it says where to authenticate. The flow
/// that uses it lives in `oauth_flow.dart`.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

// ─── Discovery ─────────────────────────────────────────────────────────────

/// Result of [discoverMcpAuth] — everything needed to run the auth flow
/// and cache the outcome in config.
class McpAuthDiscovery {
  const McpAuthDiscovery({
    required this.endpoints,
    required this.scopes,
    this.resourceMetadataUrl,
    this.authorizationServer,
  });

  final OAuthEndpoints endpoints;
  final List<String> scopes;

  /// `null` when discovery fell back to the legacy direct path.
  final Uri? resourceMetadataUrl;

  /// `null` when discovery fell back to the legacy direct path.
  final Uri? authorizationServer;
}

class OAuthEndpoints {
  const OAuthEndpoints({
    required this.authorizationEndpoint,
    required this.tokenEndpoint,
    this.registrationEndpoint,
    this.scopesSupported = const [],
  });

  final Uri authorizationEndpoint;
  final Uri tokenEndpoint;
  final Uri? registrationEndpoint;
  final List<String> scopesSupported;

  factory OAuthEndpoints.fromMetadata(Map<String, dynamic> json) {
    final auth = json['authorization_endpoint'] as String?;
    final token = json['token_endpoint'] as String?;
    if (auth == null || token == null) {
      throw const FormatException(
        'authorization_endpoint and token_endpoint are required',
      );
    }
    final reg = json['registration_endpoint'] as String?;
    final scopes =
        (json['scopes_supported'] as List?)?.cast<String>().toList() ??
        const <String>[];
    return OAuthEndpoints(
      authorizationEndpoint: Uri.parse(auth),
      tokenEndpoint: Uri.parse(token),
      registrationEndpoint: reg != null ? Uri.parse(reg) : null,
      scopesSupported: scopes,
    );
  }
}

/// Discovers the OAuth metadata for an MCP server. Tries the canonical
/// RFC 8414 path (`/.well-known/oauth-authorization-server`); falls back
/// to the OIDC discovery path (`/.well-known/openid-configuration`).
Future<OAuthEndpoints> discoverOAuthEndpoints(
  Uri serverBaseUrl, {
  http.Client? httpClient,
}) async {
  final client = httpClient ?? http.Client();
  final ownsClient = httpClient == null;
  try {
    final paths = [
      '/.well-known/oauth-authorization-server',
      '/.well-known/openid-configuration',
    ];
    for (final path in paths) {
      final url = serverBaseUrl.replace(path: path);
      final res = await client.get(
        url,
        headers: const {'Accept': 'application/json'},
      );
      if (res.statusCode != 200) continue;
      try {
        final json = jsonDecode(res.body) as Map<String, dynamic>;
        return OAuthEndpoints.fromMetadata(json);
      } catch (_) {
        continue;
      }
    }
    throw OAuthDiscoveryException(
      'no oauth metadata at ${serverBaseUrl.replace(path: "/.well-known/oauth-authorization-server")} '
      'or the OIDC fallback',
    );
  } finally {
    if (ownsClient) client.close();
  }
}

/// MCP-spec discovery: RFC 9728 protected resource metadata → RFC 8414
/// authorization server metadata. Falls back to the legacy direct probe
/// against the server URL when no RFC 9728 metadata is found.
///
/// Scopes from `WWW-Authenticate` win over `scopes_supported` in
/// protected-resource metadata (RFC 6750 + MCP spec).
Future<McpAuthDiscovery> discoverMcpAuth({
  required Uri serverUrl,
  String? wwwAuthenticate,
  Uri? cachedResourceMetadataUrl,
  http.Client? httpClient,
}) async {
  final challenge = parseWwwAuthenticate(wwwAuthenticate);
  final resourceMetadataUrl =
      challenge?.resourceMetadata ?? cachedResourceMetadataUrl;

  try {
    final meta = await discoverProtectedResourceMetadata(
      serverUrl: serverUrl,
      resourceMetadataUrl: resourceMetadataUrl,
      httpClient: httpClient,
    );
    final authServer = meta.authorizationServers.first;
    final endpoints = await discoverAuthorizationServerMetadata(
      authServer: authServer,
      httpClient: httpClient,
    );
    final scopes = (challenge?.scope.isNotEmpty ?? false)
        ? challenge!.scope
        : meta.scopesSupported;
    return McpAuthDiscovery(
      endpoints: endpoints,
      scopes: scopes,
      resourceMetadataUrl: meta.metadataUrl,
      authorizationServer: authServer,
    );
  } on OAuthDiscoveryException {
    // Last-resort: legacy direct probe against the server URL.
    final endpoints = await discoverOAuthEndpoints(
      serverUrl,
      httpClient: httpClient,
    );
    return McpAuthDiscovery(
      endpoints: endpoints,
      scopes: challenge?.scope ?? const [],
    );
  }
}

/// Discovers RFC 8414 authorization server metadata for [authServer].
/// Falls back to OIDC discovery (`/.well-known/openid-configuration`).
///
/// Validates the `issuer` field equals the URL the metadata was fetched
/// from — required by RFC 8414 §3.3 and MCP §"After retrieving a
/// metadata document".
///
/// Throws [OAuthDiscoveryException] when no compliant metadata is found.
Future<OAuthEndpoints> discoverAuthorizationServerMetadata({
  required Uri authServer,
  http.Client? httpClient,
}) async {
  final client = httpClient ?? http.Client();
  final ownsClient = httpClient == null;
  try {
    final candidates = [
      authServer.replace(
        path: '/.well-known/oauth-authorization-server${authServer.path}',
      ),
      authServer.replace(
        path: '/.well-known/openid-configuration${authServer.path}',
      ),
      // Common server convention — path BEFORE well-known.
      authServer.replace(
        path: '${authServer.path}/.well-known/openid-configuration',
      ),
    ];
    for (final url in candidates) {
      try {
        final res = await client.get(
          url,
          headers: const {'Accept': 'application/json'},
        );
        if (res.statusCode != 200) continue;
        final json = jsonDecode(res.body);
        if (json is! Map<String, dynamic>) continue;
        final issuer = json['issuer'] as String?;
        final issuerUri = issuer == null ? null : Uri.tryParse(issuer);
        if (issuerUri == null || !_sameIssuer(issuerUri, authServer)) {
          // Issuer mismatch — reject per spec. Compared on normalized
          // forms so a mere trailing-slash difference doesn't abort
          // discovery (L10).
          throw OAuthDiscoveryException(
            'metadata issuer "$issuer" does not match $authServer',
          );
        }
        return OAuthEndpoints.fromMetadata(json);
      } on OAuthDiscoveryException {
        rethrow;
      } catch (_) {
        continue;
      }
    }
    throw OAuthDiscoveryException(
      'no authorization-server metadata locatable for $authServer',
    );
  } finally {
    if (ownsClient) client.close();
  }
}

class OAuthDiscoveryException implements Exception {
  const OAuthDiscoveryException(this.message);
  final String message;
  @override
  String toString() => 'OAuthDiscoveryException: $message';
}

/// RFC 8414 issuer identifiers compare on scheme/host/port/path but a
/// trailing slash is not semantically significant. [Uri] already
/// lowercases scheme + host, so we only need to normalize the path's
/// trailing slashes before comparing (L10).
bool _sameIssuer(Uri a, Uri b) {
  String normPath(String p) {
    var out = p;
    while (out.endsWith('/')) {
      out = out.substring(0, out.length - 1);
    }
    return out;
  }

  return a.scheme == b.scheme &&
      a.host == b.host &&
      a.port == b.port &&
      normPath(a.path) == normPath(b.path);
}

// ─── Protected Resource Metadata Discovery (RFC 9728) ──────────────────────

/// Parsed RFC 9728 protected resource metadata document.
class ProtectedResourceMetadata {
  const ProtectedResourceMetadata({
    required this.resource,
    required this.authorizationServers,
    this.scopesSupported = const [],
    required this.metadataUrl,
  });

  /// `resource` field — should equal the MCP server's origin.
  final Uri resource;

  /// `authorization_servers` — MCP requires at least one.
  final List<Uri> authorizationServers;

  /// `scopes_supported` — passed through to authorize URL when no
  /// `WWW-Authenticate` scope is available.
  final List<String> scopesSupported;

  /// URL the metadata was fetched from — cached in config to skip
  /// rediscovery next session.
  final Uri metadataUrl;
}

/// Discovers RFC 9728 protected resource metadata for an MCP server.
///
/// Tries, in order:
///   1. [resourceMetadataUrl] when supplied (from `WWW-Authenticate` or
///      cached config).
///   2. `<server>/.well-known/oauth-protected-resource{path}` — RFC 9728
///      path-suffix form.
///   3. `<server>/.well-known/oauth-protected-resource` — root form.
///
/// Throws [OAuthDiscoveryException] when nothing returns valid metadata.
Future<ProtectedResourceMetadata> discoverProtectedResourceMetadata({
  required Uri serverUrl,
  Uri? resourceMetadataUrl,
  http.Client? httpClient,
}) async {
  final client = httpClient ?? http.Client();
  final ownsClient = httpClient == null;
  try {
    final candidates = <Uri>[
      ...?resourceMetadataUrl == null ? null : [resourceMetadataUrl],
      _wellKnownPathSuffix(serverUrl),
      _wellKnownRoot(serverUrl),
    ];
    for (final url in candidates) {
      try {
        final parsed = await _fetchMetadata(client, url);
        if (parsed != null) return parsed;
      } catch (_) {
        continue;
      }
    }
    throw OAuthDiscoveryException(
      'no protected-resource metadata locatable for $serverUrl',
    );
  } finally {
    if (ownsClient) client.close();
  }
}

Uri _wellKnownPathSuffix(Uri server) {
  // RFC 9728: insert /.well-known/oauth-protected-resource AFTER the
  // host, prefixed to the original path. Example:
  //   https://api.example.com/foo/mcp
  //   → https://api.example.com/.well-known/oauth-protected-resource/foo/mcp
  final path = server.path.isEmpty || server.path == '/' ? '' : server.path;
  return server.replace(
    path: '/.well-known/oauth-protected-resource$path',
    query: null,
    fragment: null,
  );
}

Uri _wellKnownRoot(Uri server) {
  return server.replace(
    path: '/.well-known/oauth-protected-resource',
    query: null,
    fragment: null,
  );
}

Future<ProtectedResourceMetadata?> _fetchMetadata(
  http.Client client,
  Uri url,
) async {
  final res = await client.get(
    url,
    headers: const {'Accept': 'application/json'},
  );
  if (res.statusCode != 200) return null;
  final json = jsonDecode(res.body);
  if (json is! Map<String, dynamic>) return null;
  final resourceRaw = json['resource'];
  final authServersRaw = json['authorization_servers'];
  if (resourceRaw is! String || authServersRaw is! List) return null;
  final authServers = authServersRaw
      .whereType<String>()
      .map(Uri.tryParse)
      .whereType<Uri>()
      .toList();
  if (authServers.isEmpty) return null;
  return ProtectedResourceMetadata(
    resource: Uri.parse(resourceRaw),
    authorizationServers: authServers,
    scopesSupported:
        (json['scopes_supported'] as List?)?.whereType<String>().toList() ??
        const [],
    metadataUrl: url,
  );
}

// ─── WWW-Authenticate parsing (RFC 6750, RFC 7235) ────────────────────────

/// Parsed `WWW-Authenticate: Bearer …` challenge. Only Bearer is
/// relevant for MCP — other schemes return `null` from
/// [parseWwwAuthenticate].
class WwwAuthenticateChallenge {
  const WwwAuthenticateChallenge({
    required this.scheme,
    required this.parameters,
  });

  final String scheme;
  final Map<String, String> parameters;

  /// `resource_metadata` parameter from RFC 9728 §5.1. The MCP spec
  /// requires servers to advertise this URL on 401.
  Uri? get resourceMetadata {
    final raw = parameters['resource_metadata'];
    if (raw == null || raw.isEmpty) return null;
    return Uri.tryParse(raw);
  }

  /// Space-delimited scopes from RFC 6750 §3. Empty list when absent.
  List<String> get scope {
    final raw = parameters['scope'];
    if (raw == null || raw.isEmpty) return const [];
    return raw.split(RegExp(r'\s+')).where((s) => s.isNotEmpty).toList();
  }
}

/// Parses a `WWW-Authenticate` header. Returns `null` when the header
/// is missing, empty, or carries a non-Bearer scheme.
///
/// Handles RFC 7235 quoted-string values (which may contain commas).
WwwAuthenticateChallenge? parseWwwAuthenticate(String? header) {
  if (header == null) return null;
  final trimmed = header.trim();
  if (trimmed.isEmpty) return null;

  final spaceIdx = trimmed.indexOf(' ');
  final scheme = spaceIdx < 0 ? trimmed : trimmed.substring(0, spaceIdx);
  if (scheme.toLowerCase() != 'bearer') return null;

  final rest = spaceIdx < 0 ? '' : trimmed.substring(spaceIdx + 1);
  final params = _parseAuthParams(rest);
  return WwwAuthenticateChallenge(scheme: 'Bearer', parameters: params);
}

/// Tokenizes `name=value` (or `name="value"`) pairs separated by commas.
/// Quoted-string values may contain commas; the parser respects the
/// quoting and ignores those.
Map<String, String> _parseAuthParams(String input) {
  final out = <String, String>{};
  var i = 0;
  while (i < input.length) {
    while (i < input.length && (input[i] == ' ' || input[i] == ',')) {
      i++;
    }
    if (i >= input.length) break;

    final nameStart = i;
    while (i < input.length && input[i] != '=' && input[i] != ',') {
      i++;
    }
    final name = input.substring(nameStart, i).trim();
    if (name.isEmpty || i >= input.length || input[i] != '=') {
      while (i < input.length && input[i] != ',') {
        i++;
      }
      continue;
    }
    i++; // consume '='

    String value;
    if (i < input.length && input[i] == '"') {
      i++;
      final valueStart = i;
      while (i < input.length && input[i] != '"') {
        if (input[i] == r'\' && i + 1 < input.length) i++;
        i++;
      }
      value = input.substring(valueStart, i);
      if (i < input.length) i++; // consume closing quote
    } else {
      final valueStart = i;
      while (i < input.length && input[i] != ',') {
        i++;
      }
      value = input.substring(valueStart, i).trim();
    }
    out[name.toLowerCase()] = value;
  }
  return out;
}
