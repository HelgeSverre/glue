/// Per-connection JSON-RPC 2.0 server driving one Web UI WebSocket session.
library;

import 'dart:async';

import 'package:glue_jsonrpc/glue_jsonrpc.dart';
import 'package:glue_server/src/web/web_protocol.dart';

/// Bridges a [JsonRpcTransport] to a [WebServerDelegate].
class WebServer {
  WebServer({required this.transport, required this.delegate});

  final JsonRpcTransport transport;
  final WebServerDelegate delegate;

  /// Runs the JSON-RPC dispatch loop until the WebSocket transport closes.
  Future<void> serve() async {
    delegate.attachNotifier(_sendNotification);
    final done = Completer<void>();
    final sub = transport.incoming.listen(
      _dispatch,
      onError: (Object e, StackTrace st) {
        if (!done.isCompleted) done.completeError(e, st);
      },
      onDone: () {
        if (!done.isCompleted) done.complete();
      },
    );
    try {
      await done.future;
    } finally {
      await sub.cancel();
      await delegate.dispose();
    }
  }

  void _sendNotification(String method, Map<String, Object?> params) {
    transport.send(JsonRpcNotification(method: method, params: params));
  }

  void _dispatch(JsonRpcMessage message) {
    if (message is! JsonRpcRequest) return;
    unawaited(_handleRequest(message));
  }

  Future<void> _handleRequest(JsonRpcRequest request) async {
    try {
      final result = await delegate.handleRequest(
        request.method,
        request.params ?? const <String, Object?>{},
      );
      transport.send(JsonRpcResponse(id: request.id, result: result));
    } on WebRpcException catch (e) {
      transport.send(
        JsonRpcError(id: request.id, code: e.code, message: e.message),
      );
    } on Object catch (e) {
      transport.send(
        JsonRpcError(
          id: request.id,
          code: JsonRpcErrorCode.internalError,
          message: '$e',
        ),
      );
    }
  }
}

/// Typed JSON-RPC error thrown by [WebServerDelegate] implementations.
class WebRpcException implements Exception {
  const WebRpcException(this.code, this.message);

  final int code;
  final String message;

  @override
  String toString() => 'WebRpcException($code): $message';
}
