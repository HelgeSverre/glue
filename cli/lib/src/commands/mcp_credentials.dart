/// MCP credential conventions shared by the CLI and slash surfaces.
///
/// The store is keyed by provider id `mcp:<serverId>`, with a `bearer` field
/// plus the OAuth token set. Both `glue mcp …` and `/mcp …` go through here so
/// the namespacing cannot drift.
library;

import 'package:glue_strategies/glue_strategies.dart';

/// Credential-store conventions for MCP. Both helpers and slash commands
/// go through here so the namespacing stays consistent.
abstract final class McpCredentialKeys {
  /// CredentialStore provider id namespace for a given server.
  static String providerId(String serverId) => 'mcp:$serverId';

  /// Field name for the bearer token.
  static const String bearer = 'bearer';
}

/// Forgets bearer + OAuth credentials for [serverId]. Shared between
/// `mcp auth logout` and `mcp remove`.
void clearMcpCredentials(String serverId, CredentialStore credentials) {
  clearMcpOAuthTokens(serverId: serverId, credentials: credentials);
  final providerId = McpCredentialKeys.providerId(serverId);
  final existing = credentials.getFields(providerId);
  final cleaned = <String, String>{
    for (final e in existing.entries)
      if (e.key != McpCredentialKeys.bearer) e.key: e.value,
  };
  credentials.setFields(providerId, cleaned);
}
