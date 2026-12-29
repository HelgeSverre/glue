import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:glue_server/glue_server.dart';
import 'package:test/test.dart';

class _EchoWebDelegate extends WebServerDelegate {
  WebNotifyFn? _notify;
  bool disposed = false;

  @override
  void attachNotifier(WebNotifyFn notify) => _notify = notify;

  @override
  Future<Map<String, Object?>> handleRequest(
    String method,
    Map<String, Object?> params,
  ) async {
    if (method == WebMethod.bootstrap) {
      _notify?.call(WebNotification.turnNotice, {'message': 'hello-stream'});
      return {'ok': true, 'echo': params['ping']};
    }
    throw WebRpcException(JsonRpcErrorCode.methodNotFound, 'unknown $method');
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

void main() {
  group('WebHost HTTP + same-origin WebSocket security', () {
    late WebHost host;
    late int port;
    late _EchoWebDelegate delegate;
    const token = 'test-web-token-12345';

    setUp(() async {
      delegate = _EchoWebDelegate();
      host = WebHost(
        delegateFactory: () => delegate,
        sessionToken: token,
        assets: const WebAssets(
          indexHtml: '<!doctype html><html>glue-web</html>',
          appCss: 'body{color:#fff}',
          appJs: 'console.log("glue");',
        ),
      );
      port = await host.start(port: 0);
    });

    tearDown(() async => host.stop());

    test('unauthenticated GET / returns 401 sign-in prompt', () async {
      final client = HttpClient();
      addTearDown(client.close);
      final req = await client.getUrl(Uri.parse('http://127.0.0.1:$port/'));
      final res = await req.close();
      final body = await utf8.decodeStream(res);
      expect(res.statusCode, HttpStatus.unauthorized);
      expect(body, contains('glue web'));
    });

    test(
      'GET /?token= sets HttpOnly SameSite=Strict cookie and redirects',
      () async {
        final client = HttpClient();
        addTearDown(client.close);
        final req =
            await client.getUrl(
                Uri.parse('http://127.0.0.1:$port/?token=$token'),
              )
              ..followRedirects = false;
        final res = await req.close();
        await res.drain<void>();
        expect(res.statusCode, HttpStatus.found);
        expect(res.headers.value(HttpHeaders.locationHeader), '/');
        final setCookie = res.headers.value(HttpHeaders.setCookieHeader) ?? '';
        expect(setCookie, contains('glue_web_session=$token'));
        expect(setCookie, contains('HttpOnly'));
        expect(setCookie, contains('SameSite=Strict'));

        // Cookie grants access to `/` and `/app.css`.
        final authed = await client.getUrl(Uri.parse('http://127.0.0.1:$port/'))
          ..headers.set(HttpHeaders.cookieHeader, 'glue_web_session=$token');
        final okRes = await authed.close();
        expect(okRes.statusCode, HttpStatus.ok);
        expect(await utf8.decodeStream(okRes), contains('glue-web'));
      },
    );

    test('rejects cross-origin WebSocket upgrades with 403', () async {
      final client = HttpClient();
      addTearDown(client.close);
      final req =
          await client.getUrl(
              Uri.parse('http://127.0.0.1:$port/ws?token=$token'),
            )
            ..headers.set('Origin', 'https://evil.example')
            ..headers.set('Connection', 'Upgrade')
            ..headers.set('Upgrade', 'websocket')
            ..headers.set('Sec-WebSocket-Key', 'dGhlIHNhbXBsZSBub25jZQ==')
            ..headers.set('Sec-WebSocket-Version', '13');
      final res = await req.close();
      await res.drain<void>();
      expect(res.statusCode, HttpStatus.forbidden);
    });

    test(
      'same-origin authenticated WebSocket speaks JSON-RPC + notifications',
      () async {
        final ws = await WebSocket.connect(
          'ws://127.0.0.1:$port/ws',
          headers: {
            'Origin': 'http://127.0.0.1:$port',
            'Cookie': 'glue_web_session=$token',
          },
        );
        final incoming = <Map<String, dynamic>>[];
        final gotResponse = Completer<void>();
        final sub = ws.listen((raw) {
          final msg = jsonDecode(raw as String) as Map<String, dynamic>;
          incoming.add(msg);
          if (msg['id'] == 1 && !gotResponse.isCompleted) {
            gotResponse.complete();
          }
        });

        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'method': WebMethod.bootstrap,
            'params': {'ping': 'pong'},
          }),
        );
        await gotResponse.future.timeout(const Duration(seconds: 5));
        await sub.cancel();
        await ws.close();

        expect(
          incoming.any(
            (m) =>
                m['method'] == WebNotification.turnNotice &&
                (m['params'] as Map)['message'] == 'hello-stream',
          ),
          isTrue,
        );
        final resp = incoming.singleWhere((m) => m['id'] == 1);
        expect((resp['result'] as Map)['echo'], 'pong');

        // Closing the socket disposes the delegate cleanly.
        await host.onConnectionClosed.first.timeout(const Duration(seconds: 5));
        expect(delegate.disposed, isTrue);
      },
    );
  });
}
