/// OAuth 2.1 Authorization Code Flow with PKCE, plus refresh.
///
/// The user-facing login path: open the browser, bind a one-shot loopback
/// server for the redirect, verify `state`, exchange the code, and return the
/// tokens. Discovery is in `oauth_discovery.dart`, client registration in
/// `oauth_registration.dart`, and credential persistence in `oauth_tokens.dart`.
///
/// No secrets are logged. The browser URL contains the state and the PKCE
/// challenge, never a token.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'package:glue_strategies/src/mcp_client/oauth_discovery.dart';
import 'package:glue_strategies/src/mcp_client/oauth_registration.dart';

class OAuthTokens {
  const OAuthTokens({
    required this.accessToken,
    this.refreshToken,
    this.expiresAt,
    this.scope,
  });

  final String accessToken;
  final String? refreshToken;
  final DateTime? expiresAt;
  final String? scope;
}

/// Runs the full Authorization Code + PKCE flow. Returns the tokens.
///
/// [onAuthUrl] is invoked once with the URL the user should open in
/// their browser. The CLI runs `xdg-open` / `open` etc.; the slash
/// command surfaces it as a system message.
///
/// [redirectPort] = 0 binds a random port.
Future<OAuthTokens> runOAuthAuthorizationCodeFlow({
  required OAuthEndpoints endpoints,
  required OAuthClient client,
  List<String> scopes = const [],
  Duration timeout = const Duration(minutes: 5),
  int redirectPort = 0,
  HttpServer? preboundServer,
  Uri? preboundRedirectUri,
  required void Function(String authUrl) onAuthUrl,
  http.Client? httpClient,
}) async {
  final pkce = _generatePkce();
  final state = _generateState();

  final HttpServer server;
  final Uri redirectUri;
  final bool ownsServer;
  if (preboundServer != null) {
    server = preboundServer;
    redirectUri =
        preboundRedirectUri ??
        Uri.parse('http://127.0.0.1:${preboundServer.port}/callback');
    ownsServer = false;
  } else {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, redirectPort);
    redirectUri = Uri.parse('http://127.0.0.1:${server.port}/callback');
    ownsServer = true;
  }

  // Build authorization URL.
  final authUri = endpoints.authorizationEndpoint.replace(
    queryParameters: {
      'response_type': 'code',
      'client_id': client.clientId,
      'redirect_uri': redirectUri.toString(),
      'state': state,
      'code_challenge': pkce.challenge,
      'code_challenge_method': 'S256',
      if (scopes.isNotEmpty) 'scope': scopes.join(' '),
    },
  );

  onAuthUrl(authUri.toString());

  String? code;
  String? error;
  final codeCompleter = Completer<void>();

  late StreamSubscription<HttpRequest> sub;
  sub = server.listen((req) async {
    final params = req.uri.queryParameters;
    if (req.uri.path != '/callback') {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    final receivedState = params['state'];
    final receivedCode = params['code'];
    final receivedError = params['error'];

    if (receivedError != null) {
      error = receivedError;
    } else if (receivedState != state) {
      error = 'state_mismatch';
    } else if (receivedCode == null) {
      error = 'missing_code';
    } else {
      code = receivedCode;
    }

    req.response.headers.contentType = ContentType.html;
    final ok = code != null;
    final heading = ok ? 'Authorization complete' : 'Authorization failed';
    // `error` is attacker-controllable (it comes straight from the
    // redirect's query string), so HTML-escape it before reflecting it
    // into the page to avoid reflected XSS (L1).
    final body = ok
        ? 'You can close this window and return to Glue.'
        : 'Reason: ${htmlEscape.convert(error ?? "unknown")}';
    req.response.write(
      '<!doctype html><html><body><h2>$heading</h2><p>$body</p></body></html>',
    );
    await req.response.close();
    if (!codeCompleter.isCompleted) codeCompleter.complete();
  });

  try {
    await codeCompleter.future.timeout(timeout);
  } on TimeoutException {
    error = 'timeout';
  } finally {
    await sub.cancel();
    if (ownsServer) await server.close(force: true);
  }

  if (error != null || code == null) {
    throw OAuthFlowException('authorization failed: ${error ?? 'unknown'}');
  }

  // Exchange code for tokens.
  return _postTokenGrant(
    tokenEndpoint: endpoints.tokenEndpoint,
    failureLabel: 'token exchange',
    body: {
      'grant_type': 'authorization_code',
      'code': code!,
      'redirect_uri': redirectUri.toString(),
      'client_id': client.clientId,
      'code_verifier': pkce.verifier,
      if (client.clientSecret != null) 'client_secret': client.clientSecret!,
    },
    httpClient: httpClient,
  );
}

/// Refresh-token grant. Returns new tokens; the refresh token may rotate.
Future<OAuthTokens> refreshOAuthTokens({
  required OAuthEndpoints endpoints,
  required OAuthClient client,
  required String refreshToken,
  http.Client? httpClient,
}) async {
  return _postTokenGrant(
    tokenEndpoint: endpoints.tokenEndpoint,
    failureLabel: 'token refresh',
    body: {
      'grant_type': 'refresh_token',
      'refresh_token': refreshToken,
      'client_id': client.clientId,
      if (client.clientSecret != null) 'client_secret': client.clientSecret!,
    },
    httpClient: httpClient,
  );
}

/// Shared owns-client + token-endpoint POST boilerplate for the
/// authorization-code and refresh-token grants. Posts [body] as
/// `application/x-www-form-urlencoded`, validates the status, and parses
/// the token response. [failureLabel] names the grant in the thrown
/// [OAuthFlowException] (e.g. `token exchange`, `token refresh`).
Future<OAuthTokens> _postTokenGrant({
  required Uri tokenEndpoint,
  required String failureLabel,
  required Map<String, String> body,
  http.Client? httpClient,
}) async {
  final client = httpClient ?? http.Client();
  final ownsClient = httpClient == null;
  try {
    final res = await client.post(
      tokenEndpoint,
      headers: const {
        'Content-Type': 'application/x-www-form-urlencoded',
        'Accept': 'application/json',
      },
      body: body,
    );
    if (res.statusCode < 200 || res.statusCode >= 300) {
      throw OAuthFlowException(
        '$failureLabel failed (${res.statusCode}): ${res.body}',
      );
    }
    return _parseTokenResponse(res.body);
  } finally {
    if (ownsClient) client.close();
  }
}

OAuthTokens _parseTokenResponse(String body) {
  final json = jsonDecode(body) as Map<String, dynamic>;
  final accessToken = json['access_token'] as String?;
  if (accessToken == null) {
    throw const OAuthFlowException('token response missing access_token');
  }
  final expiresIn = json['expires_in'];
  DateTime? expiresAt;
  if (expiresIn is int) {
    expiresAt = DateTime.now().add(Duration(seconds: expiresIn));
  }
  return OAuthTokens(
    accessToken: accessToken,
    refreshToken: json['refresh_token'] as String?,
    expiresAt: expiresAt,
    scope: json['scope'] as String?,
  );
}

class OAuthFlowException implements Exception {
  const OAuthFlowException(this.message);
  final String message;
  @override
  String toString() => 'OAuthFlowException: $message';
}

// ─── PKCE + state helpers ──────────────────────────────────────────────────

class _Pkce {
  const _Pkce(this.verifier, this.challenge);
  final String verifier;
  final String challenge;
}

_Pkce _generatePkce() {
  final rng = Random.secure();
  // 32 random bytes → 43 chars after base64url no-pad.
  final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
  final verifier = base64UrlEncode(bytes).replaceAll('=', '');
  final challenge = base64UrlEncode(
    sha256.convert(utf8.encode(verifier)).bytes,
  ).replaceAll('=', '');
  return _Pkce(verifier, challenge);
}

String _generateState() {
  final rng = Random.secure();
  final bytes = List<int>.generate(16, (_) => rng.nextInt(256));
  return base64UrlEncode(bytes).replaceAll('=', '');
}

// ─── CredentialStore conventions ───────────────────────────────────────────

/// Field names used under `CredentialStore`'s `mcp:<server-id>` namespace
/// for OAuth-style auth. Bearer-token-only servers use the parallel
/// `bearer` field; the two flows are orthogonal.
