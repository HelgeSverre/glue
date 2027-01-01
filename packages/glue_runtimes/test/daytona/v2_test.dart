import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:glue_runtimes/daytona.dart';
import 'package:glue_runtimes/src/daytona/client.dart';
import 'package:glue_runtimes/src/daytona/executor.dart';
import 'package:glue_runtimes/src/daytona/runtime.dart';
import 'package:glue_runtimes/src/daytona/workspace.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

http.Response jsonResponse(Object data, [int status = 200]) => http.Response(
  jsonEncode(data),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

Map<String, dynamic> body(http.Request req) =>
    jsonDecode(req.body) as Map<String, dynamic>;

Map<String, dynamic> logs(
  String next,
  List<String> output, {
  bool eof = false,
  bool truncated = false,
}) => {
  'nextCursor': next,
  'eof': eof,
  'truncatedHead': truncated,
  'frames': [
    for (final text in output) {'channel': 'stdout', 'data': text},
  ],
};

void main() {
  const cfg = DaytonaConfig(apiKey: 'sk-test');
  final sandbox = DaytonaSandbox(
    id: 'sb-1',
    toolboxBaseUrl: 'https://toolbox.example/toolbox/',
  );

  test('v2 create waits until running and delete waits for deletion', () async {
    final requests = <http.Request>[];
    final client = DaytonaClient(
      config: cfg.copyWith(
        image: 'glue-image',
        regionId: 'eu',
        sandboxTimeoutSeconds: 7200,
      ),
      httpClient: MockClient((req) async {
        requests.add(req);
        expect(req.headers['authorization'], 'Bearer sk-test');
        expect(req.url.host, 'api.daytona.com');
        if (req.method == 'POST') {
          expect(req.url.path, '/sandboxes');
          expect(body(req), {
            'persistent': false,
            'wait_seconds': 0,
            'create_timeout_seconds': 120,
            'lifecycle_policy': {
              'timeout_seconds': 7200,
              'on_timeout': 'delete',
            },
            'image': 'glue-image',
            'region_id': 'eu',
          });
          return jsonResponse({
            'id': 'sb-1',
            'status': 'pending',
            'toolbox_proxy_url': 'https://old.example',
          }, 202);
        }
        expect(req.url.path, '/sandboxes/sb-1');
        if (req.method == 'DELETE') {
          return jsonResponse({'id': 'sb-1', 'status': 'deleting'}, 202);
        }
        if (req.url.queryParameters['wait'] == 'running') {
          return jsonResponse({
            'id': 'sb-1',
            'status': 'running',
            'toolbox_proxy_url': 'https://toolbox.example/toolbox/',
          });
        }
        expect(req.url.queryParameters['wait_exact'], 'deleted');
        return jsonResponse({'id': 'sb-1', 'status': 'deleted'});
      }),
    );
    final result = await client.createSandbox();
    expect(result.state, 'running');
    expect(result.toolboxBaseUrl, sandbox.toolboxBaseUrl);
    await client.stopSandbox(result.id);
    expect(requests.map((r) => r.method), ['POST', 'GET', 'DELETE', 'GET']);
  });

  test(
    'runtime start bootstraps synthetic workspace and closes v2 sandbox',
    () async {
      final tmp = await Directory.systemTemp.createTemp('glue-daytona-v2-');
      addTearDown(() => tmp.delete(recursive: true));
      final host = await Directory('${tmp.path}/host').create();
      await File('${host.path}/hello.txt').writeAsString('synthetic');
      final commands = <String>[];
      final processCommands = <String, String>{};
      var uploadedBundle = false;
      var deletedSandbox = false;
      final mock = MockClient((req) async {
        final path = req.url.path;
        if (req.url.host == 'api.daytona.com') {
          if (req.method == 'POST') {
            return jsonResponse({
              'id': 'sb-1',
              'status': 'running',
              'toolbox_proxy_url': sandbox.toolboxBaseUrl,
            }, 202);
          }
          if (req.method == 'DELETE') {
            deletedSandbox = true;
            return http.Response('', 404);
          }
          fail('Unexpected control-plane request: ${req.method} $path');
        }
        expect(req.url.host, 'toolbox.example');
        if (path.endsWith('/files/upload')) {
          expect(req.url.queryParameters['path'], '/tmp/glue-bootstrap.bundle');
          expect(latin1.decode(req.bodyBytes), contains('git bundle'));
          uploadedBundle = true;
          return http.Response('', 200);
        }
        if (path.endsWith('/files/info')) {
          return jsonResponse({'name': 'workspace', 'isDir': true, 'size': 0});
        }
        if (path.endsWith('/files')) {
          return jsonResponse([
            {'name': 'hello.txt', 'size': 9, 'isDir': false},
          ]);
        }
        if (req.method == 'POST' && path.endsWith('/processes')) {
          final command = body(req)['shellCommand'] as String;
          commands.add(command);
          final id = 'p-${commands.length}';
          processCommands[id] = command;
          return jsonResponse({'id': id}, 201);
        }
        if (req.method == 'DELETE') return http.Response('', 204);
        if (path.endsWith('/wait')) {
          final command = processCommands[path.split('/')[4]]!;
          return jsonResponse({
            'exitCode': command.startsWith('test -d') ? 1 : 0,
          });
        }
        if (path.endsWith('/logs')) {
          return jsonResponse(logs('', [], eof: true));
        }
        fail('Unexpected toolbox request: ${req.method} $path');
      });
      final runtime = await DaytonaRuntime.start(
        config: cfg,
        hostCwd: host.path,
        httpClient: mock,
        bundleBaseDir: '${tmp.path}/bundle',
      );
      try {
        expect(runtime.resumed, isFalse);
        expect(runtime.bootstrapSha, isNotNull);
        expect(uploadedBundle, isTrue);
        expect(commands.any((c) => c.contains('git clone')), isTrue);
        expect(
          (await runtime.workspace.list('/workspace')).single.path,
          '/workspace/hello.txt',
        );
      } finally {
        await runtime.close();
      }
      expect(deletedSandbox, isTrue);
    },
  );

  test('failed startup deletes accepted sandbox', () async {
    final requests = <String>[];
    final client = DaytonaClient(
      config: cfg,
      httpClient: MockClient((req) async {
        requests.add(req.method);
        if (req.method == 'POST') {
          return jsonResponse({'id': 'sb-1', 'status': 'pending'}, 202);
        }
        if (req.method == 'DELETE') return http.Response('', 404);
        return jsonResponse({'id': 'sb-1', 'status': 'failed'});
      }),
    );
    await expectLater(
      client.createSandbox(),
      throwsA(isA<RuntimeApiException>()),
    );
    expect(requests, ['POST', 'GET', 'DELETE']);
  });

  test(
    'executor captures paginated v2 logs and exit status; cleans process',
    () async {
      final requests = <String>[];
      var finalPoll = 0;
      final client = DaytonaClient(
        config: cfg,
        httpClient: MockClient((req) async {
          final path = req.url.path;
          expect(req.url.host, 'toolbox.example');
          expect(path.startsWith('/toolbox/sb-1/'), isTrue);
          requests.add('${req.method} $path');
          if (req.method == 'POST') {
            expect(path, '/toolbox/sb-1/processes');
            expect(body(req), {
              'kind': 'exec',
              'shellCommand': 'false',
              'timeoutMs': 5000,
            });
            return jsonResponse({'id': 'proc', 'state': 'running'}, 201);
          }
          if (path.endsWith('/wait')) {
            return jsonResponse({'exitCode': 7, 'reason': 'exited'});
          }
          if (path.endsWith('/logs')) {
            expect(req.url.queryParameters['encoding'], 'text');
            return req.url.queryParameters['cursor'] == null
                ? jsonResponse(logs('opaque-a', ['café ', '錯']))
                : finalPoll++ == 0
                ? jsonResponse(logs('opaque-a', []))
                : jsonResponse(logs('opaque-b', ['誤\n'], eof: true));
          }
          expect(req.method, 'DELETE');
          expect(path, '/toolbox/sb-1/processes/proc');
          return http.Response('', 204);
        }),
      );
      final executor = DaytonaExecutor(client: client, sandbox: sandbox);
      final result = await executor.runCapture(
        'false',
        timeout: const Duration(seconds: 5),
      );
      expect(result.stdout, 'café 錯誤\n');
      expect(result.stderr, '');
      expect(result.exitCode, 7);
      expect(requests.last, 'DELETE /toolbox/sb-1/processes/proc');
    },
  );

  test(
    'wait timeout is not an exit, terminal without code is nonzero',
    () async {
      var waits = 0;
      final client = DaytonaClient(
        config: cfg,
        httpClient: MockClient((req) async {
          if (req.method == 'POST') return jsonResponse({'id': 'p'}, 201);
          if (req.method == 'DELETE') return http.Response('', 204);
          if (req.url.path.endsWith('/wait')) {
            waits++;
            return jsonResponse({'reason': 'timed_out'});
          }
          if (req.url.path.endsWith('/logs')) {
            return jsonResponse(logs('', [], eof: true));
          }
          return jsonResponse({'state': waits == 1 ? 'running' : 'terminal'});
        }),
      );
      expect((await client.execCapture(sandbox, 'sleep')).exitCode, -1);
      expect(waits, 2);
    },
  );

  test(
    'workspace transports binary files and v2 directory/stat paths',
    () async {
      final client = DaytonaClient(
        config: cfg,
        httpClient: MockClient((req) async {
          expect(req.url.queryParameters['path'], '/workspace/a b');
          switch (req.url.path) {
            case '/toolbox/sb-1/files/upload':
              expect(req.method, 'POST');
              expect(
                req.headers['content-type'],
                contains('multipart/form-data'),
              );
              expect(latin1.decode(req.bodyBytes), contains('name="file"'));
              return http.Response('', 200);
            case '/toolbox/sb-1/files/download':
              return http.Response.bytes([0, 255, 128], 200);
            case '/toolbox/sb-1/files/':
              fail('v2 directory path must not have trailing slash');
            case '/toolbox/sb-1/files':
              return jsonResponse([
                {'name': 'f', 'isDir': false, 'size': 3},
              ]);
            case '/toolbox/sb-1/files/info':
              return http.Response('', 404);
            default:
              fail('Unexpected request: ${req.url}');
          }
        }),
      );
      final fs = DaytonaFsTransport(client: client, sandbox: sandbox);
      await fs.writeBytes('/workspace/a b', [0, 255, 128]);
      expect(await fs.readBytes('/workspace/a b'), [0, 255, 128]);
      expect((await fs.list('/workspace/a b')).single.name, 'f');
      expect(await fs.stat('/workspace/a b'), isNull);
    },
  );

  test(
    'streaming uses stable session ID, cursor, EOF and isolated cancellation',
    () async {
      final sessions = <String>[];
      final deleted = <String>[];
      int seq = 0;
      final client = DaytonaClient(
        config: cfg,
        httpClient: MockClient((req) async {
          final path = req.url.path;
          if (req.method == 'POST') {
            expect(path, '/toolbox/sb-1/processes');
            final data = body(req);
            if (data['kind'] == 'session') {
              final stable = 'session-${++seq}';
              sessions.add(stable);
              return jsonResponse({'id': stable}, 201);
            }
            expect(sessions, contains(data['sessionId']));
            return jsonResponse({'id': 'cmd-$seq'}, 201);
          }
          if (req.method == 'DELETE') {
            deleted.add(path.split('/').last);
            return http.Response('', 204);
          }
          if (path.endsWith('/logs')) {
            if (path.contains('cmd-1')) {
              return req.url.queryParameters['cursor'] == null
                  ? jsonResponse(logs('c1', ['hello ']))
                  : jsonResponse(logs('c2', ['world'], eof: true));
            }
            return jsonResponse(logs('', []));
          }
          return jsonResponse(
            path.endsWith('cmd-1')
                ? {'state': 'terminal', 'exitCode': 0}
                : {'state': 'running'},
          );
        }),
      );
      final executor = DaytonaExecutor(client: client, sandbox: sandbox);
      final first = await executor.startStreaming('echo hello world');
      final firstOutput = first.stdout.transform(utf8.decoder).join();
      final second = await executor.startStreaming('sleep 1234');
      unawaited(second.stdout.drain<void>());
      expect(await first.exitCode, 0);
      expect(await firstOutput, 'hello world');
      expect(deleted, ['session-1']);
      await second.kill();
      expect(await second.exitCode, -1);
      expect(deleted, ['session-1', 'session-2']);
    },
  );

  test(
    'truncated v2 logs fail instead of silently claiming complete output',
    () async {
      final client = DaytonaClient(
        config: cfg,
        httpClient: MockClient((req) async {
          if (req.method == 'POST') return jsonResponse({'id': 'p'}, 201);
          if (req.method == 'DELETE') return http.Response('', 204);
          if (req.url.path.endsWith('/wait')) {
            return jsonResponse({'exitCode': 0});
          }
          return jsonResponse(logs('c', ['tail'], eof: true, truncated: true));
        }),
      );
      await expectLater(
        client.execCapture(sandbox, 'true'),
        throwsA(
          isA<RuntimeApiException>().having(
            (e) => e.message,
            'message',
            contains('truncated'),
          ),
        ),
      );
    },
  );
}
