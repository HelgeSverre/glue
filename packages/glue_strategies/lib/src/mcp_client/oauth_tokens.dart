/// Persisting and clearing MCP OAuth credentials.
///
/// One schema (`McpOAuthFields`) and one set of store operations, so the login
/// flow, the logout path and the mid-session refresh failure handler all agree
/// on the field names and on which fields survive a partial clear.
library;

import 'package:glue_strategies/src/credentials/credential_store.dart';

import 'package:glue_strategies/src/mcp_client/oauth_flow.dart';
import 'package:glue_strategies/src/mcp_client/oauth_registration.dart';

abstract final class McpOAuthFields {
  static const String accessToken = 'oauth_access';
  static const String refreshToken = 'oauth_refresh';
  static const String expiresAtIso = 'oauth_expires_at';
  static const String clientId = 'oauth_client_id';
  static const String clientSecret = 'oauth_client_secret';
  static const String scope = 'oauth_scope';
}

/// Persists [tokens] + [client] into the credential store under
/// `mcp:<serverId>`. Idempotent — re-running the login flow overwrites.
void storeMcpOAuthTokens({
  required String serverId,
  required OAuthClient client,
  required OAuthTokens tokens,
  required CredentialStore credentials,
}) {
  final providerId = 'mcp:$serverId';
  final existing = credentials.getFields(providerId);
  final fields = <String, String>{
    ...existing,
    McpOAuthFields.accessToken: tokens.accessToken,
    if (tokens.refreshToken != null)
      McpOAuthFields.refreshToken: tokens.refreshToken!,
    if (tokens.expiresAt != null)
      McpOAuthFields.expiresAtIso: tokens.expiresAt!.toIso8601String(),
    if (tokens.scope != null) McpOAuthFields.scope: tokens.scope!,
    McpOAuthFields.clientId: client.clientId,
    if (client.clientSecret != null)
      McpOAuthFields.clientSecret: client.clientSecret!,
  };
  credentials.setFields(providerId, fields);
}

/// Clears all OAuth fields for [serverId] from the credential store.
/// Leaves the bearer field (if any) intact.
void clearMcpOAuthTokens({
  required String serverId,
  required CredentialStore credentials,
}) {
  final providerId = 'mcp:$serverId';
  final existing = credentials.getFields(providerId);
  final keys = {
    McpOAuthFields.accessToken,
    McpOAuthFields.refreshToken,
    McpOAuthFields.expiresAtIso,
    McpOAuthFields.scope,
    McpOAuthFields.clientId,
    McpOAuthFields.clientSecret,
  };
  final next = <String, String>{
    for (final e in existing.entries)
      if (!keys.contains(e.key)) e.key: e.value,
  };
  credentials.setFields(providerId, next);
}

/// Drops the access/refresh token portion of MCP OAuth credentials for
/// [serverId] — clears `access_token`, `refresh_token`, `expires_at`,
/// and `scope` while leaving the DCR `client_id`/`client_secret` intact
/// so we don't need to re-register. Used after a refresh-token failure.
void invalidateMcpTokens({
  required String serverId,
  required CredentialStore credentials,
}) {
  final providerId = 'mcp:$serverId';
  final existing = credentials.getFields(providerId);
  const drop = {
    McpOAuthFields.accessToken,
    McpOAuthFields.refreshToken,
    McpOAuthFields.expiresAtIso,
    McpOAuthFields.scope,
  };
  credentials.setFields(providerId, <String, String>{
    for (final e in existing.entries)
      if (!drop.contains(e.key)) e.key: e.value,
  });
}

/// Reads the current OAuth access token for [serverId]. Returns `null`
/// when nothing is stored. Does not refresh — callers handle expiry
/// elsewhere.
String? readMcpOAuthAccessToken({
  required String serverId,
  required CredentialStore credentials,
}) {
  return credentials.getField('mcp:$serverId', McpOAuthFields.accessToken);
}
