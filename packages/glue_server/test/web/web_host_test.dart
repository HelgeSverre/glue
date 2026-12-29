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
    if (method == WebMethod.skillsList) {
      return {
        'skills': [
          {
            'name': 'demo-skill',
            'description': 'Demo skill description',
            'source': 'project',
            'skillDir': '~/repo/.glue/skills/demo-skill',
          },
        ],
        'diagnostics': const <Map<String, Object?>>[],
        'errorCount': 0,
        'warningCount': 0,
      };
    }
    if (method == WebMethod.skillsActivate) {
      final name = params['name'] as String? ?? '';
      final msg = '✓ skill  $name  (activated)';
      _notify?.call(WebNotification.turnNotice, {
        'message': msg,
        'kind': 'info',
      });
      return {'ok': true, 'skillName': name, 'message': msg, 'notified': true};
    }
    if (method == WebMethod.sessionFork) {
      final idx = params['userMessageIndex'] as int? ?? 0;
      const newId = 'forked-session-1';
      _notify?.call(WebNotification.sessionUpdated, {
        'sessionId': newId,
        'checkpoints': const <Map<String, Object?>>[],
      });
      return {
        'sessionId': newId,
        'session': {'id': newId, 'title': null},
        'userMessageIndex': idx,
        'messages': const <Map<String, Object?>>[],
        'checkpoints': const <Map<String, Object?>>[],
      };
    }
    if (method == WebMethod.turnRewind) {
      final cpId = params['checkpointId'] as int? ?? 1;
      final msg = '✓ Rewound to checkpoint #$cpId (1 turn · 1 file restored)';
      _notify?.call(WebNotification.turnNotice, {
        'message': msg,
        'kind': 'info',
      });
      _notify?.call(WebNotification.sessionUpdated, {
        'checkpoints': const <Map<String, Object?>>[],
      });
      return {
        'ok': true,
        'checkpointId': cpId,
        'message': msg,
        'notified': true,
        'checkpoints': const <Map<String, Object?>>[],
      };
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

    test(
      'dispatches skills.list and skills.activate over WebSocket JSON-RPC',
      () async {
        final ws = await WebSocket.connect(
          'ws://127.0.0.1:$port/ws',
          headers: {
            'Origin': 'http://127.0.0.1:$port',
            'Cookie': 'glue_web_session=$token',
          },
        );
        final incoming = <Map<String, dynamic>>[];
        final listDone = Completer<Map<String, dynamic>>();
        final activateDone = Completer<Map<String, dynamic>>();
        final sub = ws.listen((raw) {
          final msg = jsonDecode(raw as String) as Map<String, dynamic>;
          incoming.add(msg);
          if (msg['id'] == 10 && !listDone.isCompleted) listDone.complete(msg);
          if (msg['id'] == 11 && !activateDone.isCompleted) {
            activateDone.complete(msg);
          }
        });

        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 10,
            'method': WebMethod.skillsList,
            'params': const <String, Object?>{},
          }),
        );
        final listResp = await listDone.future.timeout(
          const Duration(seconds: 5),
        );
        final listResult = listResp['result'] as Map<String, dynamic>;
        expect((listResult['skills'] as List).length, 1);
        expect(listResult['errorCount'], 0);
        expect(listResult['warningCount'], 0);

        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 11,
            'method': WebMethod.skillsActivate,
            'params': {'name': 'demo-skill'},
          }),
        );
        final actResp = await activateDone.future.timeout(
          const Duration(seconds: 5),
        );
        await sub.cancel();
        await ws.close();

        final actResult = actResp['result'] as Map<String, dynamic>;
        expect(actResult['ok'], isTrue);
        expect(actResult['message'], '✓ skill  demo-skill  (activated)');
        expect(
          incoming.any(
            (m) =>
                m['method'] == WebNotification.turnNotice &&
                (m['params'] as Map)['message'] ==
                    '✓ skill  demo-skill  (activated)',
          ),
          isTrue,
        );
      },
    );

    test(
      'dispatches session.fork and turn.rewind over WebSocket JSON-RPC',
      () async {
        final ws = await WebSocket.connect(
          'ws://127.0.0.1:$port/ws',
          headers: {
            'Origin': 'http://127.0.0.1:$port',
            'Cookie': 'glue_web_session=$token',
          },
        );
        final incoming = <Map<String, dynamic>>[];
        final forkDone = Completer<Map<String, dynamic>>();
        final rewindDone = Completer<Map<String, dynamic>>();
        final sub = ws.listen((raw) {
          final msg = jsonDecode(raw as String) as Map<String, dynamic>;
          incoming.add(msg);
          if (msg['id'] == 20 && !forkDone.isCompleted) forkDone.complete(msg);
          if (msg['id'] == 21 && !rewindDone.isCompleted) {
            rewindDone.complete(msg);
          }
        });

        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 20,
            'method': WebMethod.sessionFork,
            'params': {'userMessageIndex': 1},
          }),
        );
        final forkResp = await forkDone.future.timeout(
          const Duration(seconds: 5),
        );
        final forkResult = forkResp['result'] as Map<String, dynamic>;
        expect(forkResult['sessionId'], 'forked-session-1');
        expect(forkResult['userMessageIndex'], 1);

        ws.add(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 21,
            'method': WebMethod.turnRewind,
            'params': {'checkpointId': 2},
          }),
        );
        final rewindResp = await rewindDone.future.timeout(
          const Duration(seconds: 5),
        );
        await sub.cancel();
        await ws.close();

        final rewindResult = rewindResp['result'] as Map<String, dynamic>;
        expect(rewindResult['ok'], isTrue);
        expect(rewindResult['checkpointId'], 2);
        expect(
          rewindResult['message'],
          '✓ Rewound to checkpoint #2 (1 turn · 1 file restored)',
        );
        expect(
          incoming.any(
            (m) =>
                m['method'] == WebNotification.turnNotice &&
                (m['params'] as Map)['message'] ==
                    '✓ Rewound to checkpoint #2 (1 turn · 1 file restored)',
          ),
          isTrue,
        );
      },
    );
  });

  group('WebAssets.embedded skills UI & branding invariants', () {
    test('includes native #skills-dialog, sidebar trigger, and JS hooks', () {
      const assets = WebAssets.embedded;
      expect(assets.indexHtml, contains('<dialog id="skills-dialog"'));
      expect(assets.indexHtml, contains('id="openSkillsBtn"'));
      expect(assets.indexHtml, contains('id="skillsFilterInput"'));
      expect(assets.indexHtml, contains('id="skillsDiagPill"'));
      expect(assets.indexHtml, contains('id="skillsTabSkills"'));
      expect(assets.indexHtml, contains('id="skillsTabDiag"'));
      // Native modal <dialog> must not duplicate role="dialog" or aria-modal.
      expect(assets.indexHtml, isNot(contains('role="dialog"')));
      expect(assets.indexHtml, isNot(contains('aria-modal')));

      expect(assets.appJs, contains("'/skills'"));
      expect(assets.appJs, contains("'skills.list'"));
      expect(assets.appJs, contains("'skills.activate'"));
      expect(assets.appJs, contains('buildMetaNoticeNode'));
    });

    test(
      'has structured meta-row styles and zero yellow left-accent stripes',
      () {
        final css = WebAssets.embedded.appCss;
        expect(css, contains('.skills-dialog'));
        expect(css, contains('.skills-panes'));
        expect(css, contains('.meta-block'));
        expect(css, contains('.meta-glyph.ok'));
        expect(css, contains('.meta-glyph.err'));
        expect(css, contains('.meta-glyph.warn'));
        expect(css, contains('.meta-glyph.dim'));

        // Strictly forbid colored yellow left-accent stripes.
        final yellowLeftBorder = RegExp(
          r'border-(?:left|inline-start)\s*:[^;]*(?:--accent|#facc15)',
          caseSensitive: false,
        );
        expect(yellowLeftBorder.hasMatch(css), isFalse);
      },
    );

    test('includes Context Breakdown section, /context slash command, and tool_search/call_tool formatting', () {
      const assets = WebAssets.embedded;

      // Embedded HTML: Context Breakdown mini-section with tabular numerals.
      expect(assets.indexHtml, contains('id="ctxBreakdownSection"'));
      expect(assets.indexHtml, contains('id="quickContextBtn"'));
      expect(assets.indexHtml, contains('id="statBdSystem"'));
      expect(assets.indexHtml, contains('id="statBdGuidance"'));
      expect(assets.indexHtml, contains('id="statBdSkills"'));
      expect(assets.indexHtml, contains('id="statBdTools"'));
      expect(assets.indexHtml, contains('id="statBdChat"'));
      expect(assets.indexHtml, contains('id="statBdSaved"'));

      // Embedded JS: /context slash command, breakdown renderer, tool formatting.
      expect(assets.appJs, contains("'/context'"));
      expect(assets.appJs, contains('Show live context token breakdown'));
      expect(assets.appJs, contains('renderContextBreakdown'));
      expect(assets.appJs, contains('formatToolDisplay'));
      expect(assets.appJs, contains("'tool_search'"));
      expect(assets.appJs, contains("'call_tool'"));

      // Embedded CSS: breakdown and tool badge styling, still zero yellow left-accent stripes.
      expect(assets.appCss, contains('.ctx-breakdown-section'));
      expect(assets.appCss, contains('.ctx-breakdown-grid'));
      expect(assets.appCss, contains('.ctx-breakdown-note'));
      expect(assets.appCss, contains('.tool-badge'));

      final yellowLeftBorder = RegExp(
        r'border-(?:left|inline-start)\s*:[^;]*(?:--accent|#facc15)',
        caseSensitive: false,
      );
      expect(yellowLeftBorder.hasMatch(assets.appCss), isFalse);
    });

    test('includes image attachments, queue strip, fork action, transcript search, and /rewind with zero yellow left-accent stripes', () {
      const assets = WebAssets.embedded;

      // Embedded HTML: attachment strip, hidden file input, attach button, queue strip, rewind section.
      expect(assets.indexHtml, contains('id="attachmentStrip"'));
      expect(assets.indexHtml, contains('id="imageFileInput"'));
      expect(
        assets.indexHtml,
        contains('accept="image/png,image/jpeg,image/webp,image/gif"'),
      );
      expect(assets.indexHtml, contains('id="attachImageBtn"'));
      expect(assets.indexHtml, contains('id="queueStrip"'));
      expect(assets.indexHtml, contains('id="rewindSection"'));
      expect(assets.indexHtml, contains('id="quickRewindBtn"'));

      // Embedded JS: multimodal images, FIFO queue, session.fork, transcript search, /rewind & turn.rewind.
      expect(assets.appJs, contains("'/rewind'"));
      expect(assets.appJs, contains("'turn.rewind'"));
      expect(assets.appJs, contains("'session.fork'"));
      expect(assets.appJs, contains("'session.list'"));
      expect(assets.appJs, contains('queuedPrompts'));
      expect(assets.appJs, contains('drainNextQueuedPrompt'));
      expect(assets.appJs, contains('addImageFiles'));
      expect(assets.appJs, contains('forkFromMessage'));
      expect(assets.appJs, contains('msg-fork-btn'));
      expect(assets.appJs, contains('matchSnippet'));

      // Embedded CSS: strips, fork button, drag-over, snippet, and zero yellow left-accent stripes.
      expect(assets.appCss, contains('.attachment-strip'));
      expect(assets.appCss, contains('.queue-strip'));
      expect(assets.appCss, contains('.msg-fork-btn'));
      expect(assets.appCss, contains('.composer.drag-over'));
      expect(assets.appCss, contains('.tree-row-snippet'));
      expect(assets.appCss, contains('.rewind-actions'));

      final yellowLeftBorder = RegExp(
        r'border-(?:left|inline-start)\s*:[^;]*(?:--accent|#facc15)',
        caseSensitive: false,
      );
      expect(yellowLeftBorder.hasMatch(assets.appCss), isFalse);
    });
  });
}
