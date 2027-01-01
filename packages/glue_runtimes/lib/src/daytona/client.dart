import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:http/http.dart' as http;

import 'package:glue_runtimes/src/common/runtime_exception.dart';
import 'package:glue_runtimes/src/daytona/config.dart';

/// Result of `createSandbox` — the bare minimum the rest of the
/// adapter needs to address the running sandbox.
///
/// [toolboxBaseUrl] is returned by Daytona per sandbox (e.g.
/// `https://proxy.app-eu.daytona.io/toolbox`) and is what makes
/// region routing transparent.
class DaytonaSandbox {
  final String id;
  final String? state;
  final String toolboxBaseUrl;

  DaytonaSandbox({required this.id, required this.toolboxBaseUrl, this.state});
}

/// Result of a synchronous `execCapture` call.
///
/// Combined output (stdout and stderr) and exit code. Both Daytona
/// protocols preserve the existing Glue combined-output contract.
class DaytonaExecResult {
  final int exitCode;
  final String result;

  DaytonaExecResult({required this.exitCode, required this.result});
}

/// Identifier returned by the session-exec API. Used to fetch logs,
/// poll for completion, and cancel the running command later.
class DaytonaSessionCommand {
  final String sessionId;
  final String commandId;

  DaytonaSessionCommand({required this.sessionId, required this.commandId});
}

/// Filesystem entry returned by `listDir`.
class DaytonaFsEntry {
  final String name;
  final bool isDirectory;
  final int size;

  DaytonaFsEntry({
    required this.name,
    required this.isDirectory,
    this.size = 0,
  });
}

/// REST client for Daytona's sandbox + toolbox APIs.
///
/// v2 contracts: https://www.daytona.com/docs/openapi.json and
/// https://www.daytona.com/docs/toolbox-openapi.json. The v0 paths
/// remain separate for explicitly configured legacy deployments.
///
/// **Naming/test-seam pattern:** Daytona speaks plain HTTP, so the
/// concrete `DaytonaClient` accepts an `http.Client` for tests to
/// inject `MockClient`. No `*Base` abstract class is needed — the
/// transport is already a swappable type. Compare with
/// [SpritesCliBase] / [ModalSidecarBase], which abstract over
/// subprocess transports that have no equivalent mockable contract.
class DaytonaClient {
  final DaytonaConfig config;
  final http.Client _http;

  DaytonaClient({required this.config, http.Client? httpClient})
    : _http = httpClient ?? http.Client();

  // ─── Sandbox lifecycle (control plane) ─────────────────────────────────

  /// Creates a fresh sandbox.
  ///
  /// v0 endpoint: `POST <apiBaseUrl>/sandbox`
  /// Body: `{"snapshot": "<name>"}` when [DaytonaConfig.snapshot] is
  /// set, otherwise `{}` — letting Daytona apply the org's default
  /// snapshot. Sending `cpu`/`memory`/`disk` alongside a snapshot
  /// triggers a 400 ("Cannot specify Sandbox resources when using a
  /// snapshot"), so we don't.
  ///
  /// The response carries `toolboxProxyUrl` — the per-sandbox toolbox
  /// host (region-specific), which we use for every subsequent
  /// toolbox call unless [DaytonaConfig.toolboxBaseUrlOverride] is set.
  Future<DaytonaSandbox> createSandbox() async {
    if (!config.usesV0) return _createSandboxV2();
    final body = config.snapshot != null && config.snapshot!.isNotEmpty
        ? {'snapshot': config.snapshot}
        : <String, dynamic>{};
    final res = await _postApi(
      endpoint: 'create_sandbox',
      path: '/sandbox',
      body: body,
    );
    final json = _decodeJson(res, 'create_sandbox');
    final id = json['id'] ?? json['sandboxId'] ?? json['sandbox_id'];
    if (id is! String || id.isEmpty) {
      throw RuntimeApiException(
        runtimeId: 'daytona',
        statusCode: res.statusCode,
        endpoint: 'create_sandbox',
        message: 'response missing sandbox id',
        body: res.body,
      );
    }
    // The sandbox always carries the server-reported toolbox URL.
    // [_toolboxUri] applies any [DaytonaConfig.toolboxBaseUrlOverride]
    // at request time, so the override doesn't lose this info.
    final serverToolboxUrl = json['toolboxProxyUrl'] as String?;
    if (serverToolboxUrl == null || serverToolboxUrl.isEmpty) {
      throw RuntimeApiException(
        runtimeId: 'daytona',
        statusCode: res.statusCode,
        endpoint: 'create_sandbox',
        message: 'response missing toolboxProxyUrl',
        body: res.body,
      );
    }
    return DaytonaSandbox(
      id: id,
      toolboxBaseUrl: serverToolboxUrl,
      state: json['state']?.toString(),
    );
  }

  /// Stops a running sandbox and releases its resources.
  ///
  /// v0: `DELETE /sandbox/{id}`; v2: `DELETE /sandboxes/{id}`.
  Future<void> stopSandbox(String sandboxId) async {
    final path = config.usesV0 ? '/sandbox' : '/sandboxes';
    final uri = _apiUri('$path/${Uri.encodeComponent(sandboxId)}');
    final res = await _delete(endpoint: 'stop_sandbox', uri: uri);
    if (!config.usesV0 && res.statusCode != 404) {
      await _waitForSandboxState(sandboxId, 'deleted', config.startTimeout);
    }
  }

  Future<DaytonaSandbox> _createSandboxV2() async {
    if (config.apiVersion != 2 ||
        config.sandboxTimeoutSeconds < 1 ||
        config.sandboxTimeoutSeconds > 2147483647) {
      throw ArgumentError('Invalid Daytona v2 version or sandbox lifetime');
    }
    final body = <String, dynamic>{
      'persistent': false,
      'wait_seconds': 0,
      'create_timeout_seconds': math.max(1, config.startTimeout.inSeconds),
      'lifecycle_policy': {
        'timeout_seconds': config.sandboxTimeoutSeconds,
        'on_timeout': 'delete',
      },
      if (config.effectiveImage?.isNotEmpty == true)
        'image': config.effectiveImage,
      if (config.regionId?.isNotEmpty == true) 'region_id': config.regionId,
    };
    final clock = Stopwatch()..start();
    final res = await _postApi(
      endpoint: 'create_sandbox',
      path: '/sandboxes',
      body: body,
      timeout: config.startTimeout,
    );
    final json = _decodeJson(res, 'create_sandbox');
    final id = json['id'];
    if (id is! String || id.isEmpty) {
      throw const RuntimeApiException(
        runtimeId: 'daytona',
        endpoint: 'create_sandbox',
        message: 'response missing sandbox id',
      );
    }
    try {
      final running = json['status'] == 'running'
          ? json
          : await _waitForSandboxState(
              id,
              'running',
              config.startTimeout - clock.elapsed,
            );
      final toolbox = running['toolbox_proxy_url'] ?? json['toolbox_proxy_url'];
      if (toolbox is! String || toolbox.isEmpty) {
        throw const RuntimeApiException(
          runtimeId: 'daytona',
          endpoint: 'create_sandbox',
          message: 'response missing toolbox_proxy_url',
        );
      }
      return DaytonaSandbox(id: id, state: 'running', toolboxBaseUrl: toolbox);
    } catch (_) {
      // The runtime cannot clean up a create that never returned its ID.
      // Clean up here instead; the configured lifetime is a fallback.
      await _bestEffort(() => stopSandbox(id));
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _waitForSandboxState(
    String id,
    String target,
    Duration timeout,
  ) async {
    final clock = Stopwatch()..start();
    while (clock.elapsed < timeout) {
      final remainingMs = (timeout - clock.elapsed).inMilliseconds;
      if (remainingMs <= 0) break;
      final waitMs = math.min(remainingMs, 60000);
      final uri = _apiUri('/sandboxes/${Uri.encodeComponent(id)}').replace(
        queryParameters: {
          if (target == 'deleted') 'wait_exact': target else 'wait': target,
          'timeout_ms': '$waitMs',
        },
      );
      final res = await _bounded(
        _http.get(uri, headers: _headers()),
        Duration(milliseconds: remainingMs),
        'wait_sandbox',
      );
      if (target == 'deleted' && res.statusCode == 404) return {};
      _ensureOk(res, 'wait_sandbox');
      final json = _decodeJson(res, 'wait_sandbox');
      final status = json['status'];
      if (status == target) return json;
      if (const {'failed', 'lost'}.contains(status) ||
          (target == 'running' &&
              const {
                'failed',
                'lost',
                'stopped',
                'deleted',
                'deleting',
                'stopping',
                'paused',
                'pausing',
              }.contains(status))) {
        throw RuntimeApiException(
          runtimeId: 'daytona',
          endpoint: 'wait_sandbox',
          message: 'sandbox did not reach $target (status: $status)',
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    throw RuntimeApiException(
      runtimeId: 'daytona',
      endpoint: 'wait_sandbox',
      message: 'sandbox did not reach $target before timeout',
    );
  }

  // ─── Execution (toolbox) ───────────────────────────────────────────────

  /// Runs [command] synchronously and waits for completion.
  ///
  /// v0 endpoint: `POST <toolboxBaseUrl>/{id}/process/execute`
  /// Body: `{"command": <cmd>, "cwd"?: <cwd>, "timeout"?: <ms>}`
  /// Response: `{"result": "...", "exitCode": N}`
  Future<DaytonaExecResult> execCapture(
    DaytonaSandbox sandbox,
    String command, {
    Duration? timeout,
    String? cwd,
  }) async {
    if (!config.usesV0) {
      return _execCaptureV2(sandbox, command, timeout: timeout, cwd: cwd);
    }
    final body = <String, dynamic>{'command': command};
    if (cwd != null) body['cwd'] = cwd;
    if (timeout != null) body['timeout'] = timeout.inMilliseconds;
    final res = await _postToolbox(
      endpoint: 'execute',
      sandbox: sandbox,
      path: '/process/execute',
      body: body,
      timeout: timeout ?? config.execTimeout,
    );
    final json = _decodeJson(res, 'execute');
    final exitCode = (json['exitCode'] ?? json['exit_code'] ?? -1) as int;
    final result = (json['result'] ?? json['output'] ?? '').toString();
    return DaytonaExecResult(exitCode: exitCode, result: result);
  }

  /// Creates a long-lived process session inside the sandbox.
  ///
  /// v0 endpoint: `POST <toolboxBaseUrl>/{id}/process/session`
  /// Body: `{"sessionId": "<sid>"}`
  Future<String> createSession(DaytonaSandbox sandbox, String sessionId) async {
    if (!config.usesV0) {
      final res = await _postToolbox(
        endpoint: 'create_session',
        sandbox: sandbox,
        path: '/processes',
        body: {'kind': 'session', 'name': sessionId},
        timeout: config.startTimeout,
      );
      return _processId(res, 'create_session');
    }
    await _postToolbox(
      endpoint: 'create_session',
      sandbox: sandbox,
      path: '/process/session',
      body: {'sessionId': sessionId},
    );
    return sessionId;
  }

  /// Starts a command inside an existing session. With [runAsync] true
  /// the call returns immediately with a [DaytonaSessionCommand]; the
  /// caller polls [getSessionCommandLogs] + [getSessionCommandStatus]
  /// for output and completion.
  ///
  /// v0 endpoint: `POST <toolboxBaseUrl>/{id}/process/session/{sid}/exec`
  /// Body: `{"command": <cmd>, "runAsync": true}`
  /// Response: 202 + `{"cmdId": "<id>", …}` (other fields are
  /// null until the command finishes).
  Future<DaytonaSessionCommand> executeSessionCommand(
    DaytonaSandbox sandbox,
    String sessionId,
    String command, {
    bool runAsync = true,
  }) async {
    if (!config.usesV0) {
      final res = await _postToolbox(
        endpoint: 'session_exec',
        sandbox: sandbox,
        path: '/processes',
        body: {
          'kind': 'exec',
          'sessionId': sessionId,
          'shellCommand': command,
          if (!runAsync) 'timeoutMs': config.execTimeout.inMilliseconds,
        },
        query: runAsync
            ? null
            : {
                'waitMs':
                    '${math.min(config.execTimeout.inMilliseconds, 600000)}',
              },
        timeout: runAsync ? config.startTimeout : config.execTimeout,
      );
      return DaytonaSessionCommand(
        sessionId: sessionId,
        commandId: _processId(res, 'session_exec'),
      );
    }
    final res = await _postToolbox(
      endpoint: 'session_exec',
      sandbox: sandbox,
      path: '/process/session/$sessionId/exec',
      body: {'command': command, 'runAsync': runAsync},
    );
    final json = _decodeJson(res, 'session_exec');
    final cmdId = (json['cmdId'] ?? json['commandId'] ?? json['id'])
        ?.toString();
    if (cmdId == null || cmdId.isEmpty) {
      throw RuntimeApiException(
        runtimeId: 'daytona',
        statusCode: res.statusCode,
        endpoint: 'session_exec',
        message: 'response missing cmdId',
        body: res.body,
      );
    }
    return DaytonaSessionCommand(sessionId: sessionId, commandId: cmdId);
  }

  /// Fetches the accumulated logs for a session command. The
  /// response is plain-text (stdout+stderr interleaved); there is no
  /// completion signal in this body — call
  /// [getSessionCommandStatus] for that.
  ///
  /// The body is decoded as UTF-8, not via `http.Response.body` — the
  /// logs endpoint returns `text/plain` with no charset, so `.body`
  /// would fall back to Latin-1 and mangle any multi-byte UTF-8 output.
  ///
  /// Endpoint: `GET <toolboxBaseUrl>/{id}/process/session/{sid}/command/{cmdId}/logs`
  Future<String> getSessionCommandLogs(
    DaytonaSandbox sandbox,
    String sessionId,
    String commandId,
  ) async {
    if (!config.usesV0) {
      throw StateError('Use cursor-based readProcessLogs for Daytona v2');
    }
    final uri = _toolboxUri(
      sandbox,
      '/process/session/$sessionId/command/$commandId/logs',
    );
    final res = await _getToolbox(endpoint: 'session_logs', uri: uri);
    return utf8.decode(res.bodyBytes, allowMalformed: true);
  }

  /// Returns the current status of a session command, including the
  /// `exitCode` once finished (null while still running).
  ///
  /// Endpoint: `GET <toolboxBaseUrl>/{id}/process/session/{sid}/command/{cmdId}`
  Future<DaytonaSessionCommandStatus> getSessionCommandStatus(
    DaytonaSandbox sandbox,
    String sessionId,
    String commandId,
  ) async {
    final uri = _toolboxUri(
      sandbox,
      config.usesV0
          ? '/process/session/$sessionId/command/$commandId'
          : '/processes/${Uri.encodeComponent(commandId)}',
    );
    final res = await _getToolbox(endpoint: 'session_command_status', uri: uri);
    final json = _decodeJson(res, 'session_command_status');
    final exitCode = json['exitCode'];
    return DaytonaSessionCommandStatus(
      command: (json['command'] ?? json['shellCommand'] ?? '') as String,
      exitCode: exitCode is int
          ? exitCode
          : !config.usesV0 && json['state'] == 'terminal'
          ? -1
          : null,
    );
  }

  /// Cancels a running session command by deleting its parent session.
  ///
  /// Endpoint: `DELETE <toolboxBaseUrl>/{id}/process/session/{sid}`
  Future<void> deleteSession(DaytonaSandbox sandbox, String sessionId) async {
    await _delete(
      endpoint: 'delete_session',
      uri: _toolboxUri(
        sandbox,
        config.usesV0
            ? '/process/session/$sessionId'
            : '/processes/${Uri.encodeComponent(sessionId)}',
      ),
    );
  }

  // ─── Filesystem (toolbox) ──────────────────────────────────────────────

  /// Reads a file's raw bytes.
  ///
  /// Endpoint: `GET <toolboxBaseUrl>/{id}/files/download?path=<p>`
  Future<List<int>> readFile(DaytonaSandbox sandbox, String path) async {
    final uri = _toolboxUri(sandbox, '/files/download', {'path': path});
    final res = await _http.get(uri, headers: _headers());
    _ensureOk(res, 'download_file');
    return res.bodyBytes;
  }

  /// Writes [bytes] to [path] via multipart upload.
  ///
  /// Endpoint: `POST <toolboxBaseUrl>/{id}/files/upload?path=<p>`
  /// Body: multipart form with `file=<bytes>`
  Future<void> writeFile(
    DaytonaSandbox sandbox,
    String path,
    List<int> bytes,
  ) async {
    final uri = _toolboxUri(sandbox, '/files/upload', {'path': path});
    final req = http.MultipartRequest('POST', uri);
    req.headers.addAll(_headers());
    req.files.add(
      http.MultipartFile.fromBytes(
        'file',
        Uint8List.fromList(bytes),
        filename: _basename(path),
      ),
    );
    final streamed = await _http.send(req);
    final res = await http.Response.fromStream(streamed);
    _ensureOk(res, 'upload_file');
  }

  /// Lists the contents of a directory.
  ///
  /// Endpoint: `GET <toolboxBaseUrl>/{id}/files/?path=<p>`
  /// (v0 requires the trailing slash; v2 documents the no-slash path).
  /// Response: JSON array of `{name, isDir, size, …}`.
  Future<List<DaytonaFsEntry>> listDir(
    DaytonaSandbox sandbox,
    String path,
  ) async {
    final uri = _toolboxUri(sandbox, config.usesV0 ? '/files/' : '/files', {
      'path': path,
    });
    final res = await _http.get(uri, headers: _headers());
    _ensureOk(res, 'list_files');
    final decoded = jsonDecode(res.body);
    final list = decoded is List
        ? decoded
        : (decoded is Map ? (decoded['files'] ?? decoded['entries'] ?? []) : [])
              as List;
    return list.whereType<Map<String, dynamic>>().map(_parseFsEntry).toList();
  }

  /// Returns metadata for a single filesystem entry, or `null` when
  /// the entry doesn't exist.
  ///
  /// Endpoint: `GET <toolboxBaseUrl>/{id}/files/info?path=<p>`
  Future<DaytonaStat?> stat(DaytonaSandbox sandbox, String path) async {
    final uri = _toolboxUri(sandbox, '/files/info', {'path': path});
    final res = await _http.get(uri, headers: _headers());
    if (res.statusCode == 404) return null;
    _ensureOk(res, 'file_info');
    final json = _decodeJson(res, 'file_info');
    return DaytonaStat(
      size: (json['size'] ?? 0) as int,
      isDirectory:
          (json['isDir'] ??
                  json['is_directory'] ??
                  json['isDirectory'] ??
                  false)
              as bool,
    );
  }

  // ─── Daytona v2 process API ────────────────────────────────────────────

  String _processId(http.Response res, String endpoint) {
    final id = _decodeJson(res, endpoint)['id'];
    if (id is String && id.isNotEmpty) return id;
    throw RuntimeApiException(
      runtimeId: 'daytona',
      endpoint: endpoint,
      message: 'response missing process id',
    );
  }

  Future<DaytonaExecResult> _execCaptureV2(
    DaytonaSandbox sandbox,
    String command, {
    Duration? timeout,
    String? cwd,
  }) async {
    final budget = timeout ?? config.execTimeout;
    final clock = Stopwatch()..start();
    final res = await _postToolbox(
      endpoint: 'execute',
      sandbox: sandbox,
      path: '/processes',
      body: {
        'kind': 'exec',
        'shellCommand': command,
        'timeoutMs': budget.inMilliseconds,
        'cwd': ?cwd,
      },
      timeout: budget,
    );
    final id = _processId(res, 'execute');
    final path = '/processes/${Uri.encodeComponent(id)}';
    try {
      int? exitCode;
      while (clock.elapsed < budget) {
        final left = (budget - clock.elapsed).inMilliseconds;
        if (left <= 0) break;
        final wait = math.min(left, 25000);
        final waitRes = await _bounded(
          _http.get(
            _toolboxUri(sandbox, '$path/wait', {'timeoutMs': '$wait'}),
            headers: _headers(),
          ),
          Duration(milliseconds: left),
          'execute',
        );
        _ensureOk(waitRes, 'execute');
        final status = _decodeJson(waitRes, 'execute');
        if (status['exitCode'] is int) {
          exitCode = status['exitCode'] as int;
          break;
        }
        // A long-poll timeout is not necessarily execution timeout.
        // Read the record before declaring a command terminal.
        final record = await _bounded(
          getSessionCommandStatus(sandbox, '', id),
          budget - clock.elapsed,
          'execute',
        );
        if (record.exitCode != null) {
          exitCode = record.exitCode;
          break;
        }
      }
      if (exitCode == null) {
        throw RuntimeApiException(
          runtimeId: 'daytona',
          endpoint: 'execute',
          message: 'command timed out after ${budget.inMilliseconds}ms',
        );
      }
      final output = StringBuffer();
      var cursor = '';
      // Paginate rather than trusting the inline first log page. The
      // server provides an EOF bit when all terminal output is drained.
      final drain = Stopwatch()..start();
      while (true) {
        final left = _pollTimeout - drain.elapsed;
        if (left <= Duration.zero) {
          throw const RuntimeApiException(
            runtimeId: 'daytona',
            endpoint: 'execute',
            message: 'terminal process logs did not reach EOF before timeout',
          );
        }
        final page = await _bounded(
          readProcessLogs(sandbox, id, cursor),
          left,
          'execute',
        );
        output.write(page.output);
        if (page.eof) break;
        if (page.nextCursor == cursor) {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
        cursor = page.nextCursor;
      }
      return DaytonaExecResult(exitCode: exitCode, result: output.toString());
    } finally {
      // DELETE stops a still-running process and removes its log record.
      await _bestEffort(
        () => _delete(
          endpoint: 'delete_process',
          uri: _toolboxUri(sandbox, path),
        ),
      );
    }
  }

  Future<DaytonaLogPage> readProcessLogs(
    DaytonaSandbox sandbox,
    String commandId,
    String cursor,
  ) async {
    final res = await _getToolbox(
      endpoint: 'session_logs',
      uri: _toolboxUri(
        sandbox,
        '/processes/${Uri.encodeComponent(commandId)}/logs',
        {'encoding': 'text', if (cursor.isNotEmpty) 'cursor': cursor},
      ),
    );
    final json = _decodeJson(res, 'session_logs');
    final frames = json['frames'];
    final next = json['nextCursor'];
    final eof = json['eof'];
    if (frames is! List ||
        next is! String ||
        eof is! bool ||
        json['truncatedHead'] == true) {
      throw const RuntimeApiException(
        runtimeId: 'daytona',
        endpoint: 'session_logs',
        message: 'invalid or truncated Daytona process logs',
      );
    }
    final output = StringBuffer();
    for (final frame in frames) {
      if (frame is! Map || frame['data'] is! String) {
        throw const RuntimeApiException(
          runtimeId: 'daytona',
          endpoint: 'session_logs',
          message: 'invalid Daytona log frame',
        );
      }
      output.write(frame['data'] as String);
    }
    if (frames.isNotEmpty && next == cursor) {
      throw const RuntimeApiException(
        runtimeId: 'daytona',
        endpoint: 'session_logs',
        message: 'Daytona log cursor did not advance',
      );
    }
    return DaytonaLogPage(
      output: output.toString(),
      nextCursor: next,
      eof: eof,
    );
  }

  Future<void> _bestEffort(Future<dynamic> Function() action) async {
    try {
      await action();
    } catch (_) {
      /* preserve original result/error */
    }
  }

  Uri _apiUri(String path) =>
      Uri.parse('${config.apiBaseUrl.replaceFirst(RegExp(r'/+$'), '')}$path');

  Future<T> _bounded<T>(
    Future<T> future,
    Duration timeout,
    String endpoint,
  ) async {
    try {
      return await future.timeout(timeout);
    } on TimeoutException {
      throw RuntimeApiException(
        runtimeId: 'daytona',
        endpoint: endpoint,
        message: 'request timed out after ${timeout.inMilliseconds}ms',
      );
    }
  }

  /// Closes the underlying HTTP client.
  void close() => _http.close();

  // ─── Internal HTTP plumbing ────────────────────────────────────────────

  Map<String, String> _headers({bool json = false}) {
    final h = <String, String>{'Authorization': 'Bearer ${config.apiKey}'};
    if (json) h['Content-Type'] = 'application/json';
    return h;
  }

  Uri _toolboxUri(
    DaytonaSandbox sandbox,
    String path, [
    Map<String, String>? query,
  ]) {
    final base = (config.toolboxBaseUrlOverride ?? sandbox.toolboxBaseUrl)
        .replaceFirst(RegExp(r'/+$'), '');
    return Uri.parse('$base/${Uri.encodeComponent(sandbox.id)}$path')
        .replace(queryParameters: query);
  }

  Future<http.Response> _postApi({
    required String endpoint,
    required String path,
    required Map<String, dynamic> body,
    Duration? timeout,
  }) async {
    final uri = _apiUri(path);
    final req = _http.post(
      uri,
      headers: _headers(json: true),
      body: jsonEncode(body),
    );
    final res = timeout == null
        ? await req
        : await _bounded(req, timeout, endpoint);
    _ensureOk(res, endpoint);
    return res;
  }

  Future<http.Response> _postToolbox({
    required String endpoint,
    required DaytonaSandbox sandbox,
    required String path,
    required Map<String, dynamic> body,
    Duration? timeout,
    Map<String, String>? query,
  }) async {
    final uri = _toolboxUri(sandbox, path, query);
    Future<http.Response> req() =>
        _http.post(uri, headers: _headers(json: true), body: jsonEncode(body));
    final http.Response res;
    if (timeout == null) {
      res = await req();
    } else {
      try {
        res = await req().timeout(timeout);
      } on TimeoutException {
        // Map to the runtime-typed exception callers actually catch —
        // a raw TimeoutException escapes the RuntimeApiException contract
        // and slips past `on RuntimeApiException` handlers.
        throw RuntimeApiException(
          runtimeId: 'daytona',
          endpoint: endpoint,
          message: 'request timed out after ${timeout.inMilliseconds}ms',
        );
      }
    }
    _ensureOk(res, endpoint);
    return res;
  }

  /// Poll deadline for a single toolbox GET.
  ///
  /// Deliberately not [DaytonaConfig.execTimeout] (30 min): these are the
  /// requests `DaytonaRunningCommand._pump` issues in a loop, and a hung
  /// connection there leaves `exitCode` unresolved forever. The command
  /// itself may still run long; one poll must not.
  static const _pollTimeout = Duration(seconds: 30);

  Future<http.Response> _getToolbox({
    required String endpoint,
    required Uri uri,
  }) async {
    final http.Response res;
    try {
      res = await _http.get(uri, headers: _headers()).timeout(_pollTimeout);
    } on TimeoutException {
      // Same mapping as _postToolbox: a raw TimeoutException slips past
      // `on RuntimeApiException` handlers.
      throw RuntimeApiException(
        runtimeId: 'daytona',
        endpoint: endpoint,
        message: 'request timed out after ${_pollTimeout.inMilliseconds}ms',
      );
    }
    _ensureOk(res, endpoint);
    return res;
  }

  Future<http.Response> _delete({
    required String endpoint,
    required Uri uri,
  }) async {
    final req = _http.delete(uri, headers: _headers());
    final res = config.usesV0
        ? await req
        : await _bounded(req, _pollTimeout, endpoint);
    if (res.statusCode == 404) return res; // idempotent
    _ensureOk(res, endpoint);
    return res;
  }

  void _ensureOk(http.Response res, String endpoint) {
    if (res.statusCode >= 200 && res.statusCode < 300) return;
    throw RuntimeApiException(
      runtimeId: 'daytona',
      statusCode: res.statusCode,
      endpoint: endpoint,
      message: 'HTTP ${res.statusCode}',
      body: res.body,
    );
  }

  Map<String, dynamic> _decodeJson(http.Response res, String endpoint) {
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) return decoded;
      throw RuntimeApiException(
        runtimeId: 'daytona',
        statusCode: res.statusCode,
        endpoint: endpoint,
        message: 'expected JSON object, got ${decoded.runtimeType}',
        body: res.body,
      );
    } on FormatException catch (e) {
      throw RuntimeApiException(
        runtimeId: 'daytona',
        statusCode: res.statusCode,
        endpoint: endpoint,
        message: 'malformed JSON: $e',
        body: res.body,
      );
    }
  }

  DaytonaFsEntry _parseFsEntry(Map<String, dynamic> e) => DaytonaFsEntry(
    name: (e['name'] ?? '') as String,
    isDirectory:
        (e['isDir'] ?? e['is_directory'] ?? e['isDirectory'] ?? false) as bool,
    size: (e['size'] ?? 0) as int,
  );

  static String _basename(String path) {
    final slash = path.lastIndexOf('/');
    return slash < 0 ? path : path.substring(slash + 1);
  }
}

class DaytonaStat {
  final int size;
  final bool isDirectory;

  DaytonaStat({required this.size, required this.isDirectory});
}

/// Status of a session command — the completion signal lives here,
/// not in the logs response.
class DaytonaSessionCommandStatus {
  final String command;

  /// `null` while the command is still running.
  final int? exitCode;

  DaytonaSessionCommandStatus({required this.command, required this.exitCode});
}

/// A single v2 cursor-based page, with the existing combined-output contract.
class DaytonaLogPage {
  final String output;
  final String nextCursor;
  final bool eof;

  DaytonaLogPage({
    required this.output,
    required this.nextCursor,
    required this.eof,
  });
}
