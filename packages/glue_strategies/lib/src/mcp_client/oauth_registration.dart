/// Dynamic Client Registration (RFC 7591) for MCP servers.
///
/// Registers Glue as an OAuth client against a server's registration endpoint
/// and returns the issued credentials. Called only when the authorization
/// server offers a registration endpoint and no `client_id` is cached.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

// ─── Dynamic Client Registration (RFC 7591) ────────────────────────────────

class OAuthClient {
  const OAuthClient({required this.clientId, this.clientSecret});
  final String clientId;
  final String? clientSecret;
}

Future<OAuthClient> registerOAuthClient({
  required Uri registrationEndpoint,
  required Uri redirectUri,
  required String clientName,
  http.Client? httpClient,
}) async {
  final client = httpClient ?? http.Client();
  final ownsClient = httpClient == null;
  try {
    final res = await client.post(
      registrationEndpoint,
      headers: const {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
      },
      body: jsonEncode({
        'redirect_uris': [redirectUri.toString()],
        'client_name': clientName,
        'token_endpoint_auth_method': 'none', // public client
        'grant_types': ['authorization_code', 'refresh_token'],
        'response_types': ['code'],
      }),
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw OAuthRegistrationException(
        'DCR failed (${res.statusCode}): ${res.body}',
      );
    }
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final clientId = json['client_id'] as String?;
    if (clientId == null) {
      throw const OAuthRegistrationException('DCR response missing client_id');
    }
    return OAuthClient(
      clientId: clientId,
      clientSecret: json['client_secret'] as String?,
    );
  } finally {
    if (ownsClient) client.close();
  }
}

class OAuthRegistrationException implements Exception {
  const OAuthRegistrationException(this.message);
  final String message;
  @override
  String toString() => 'OAuthRegistrationException: $message';
}

// ─── Tokens ────────────────────────────────────────────────────────────────
