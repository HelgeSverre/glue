import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:glue_harness/src/observability/observability.dart';
import 'package:glue_harness/src/observability/redaction.dart';

/// A wrapping [http.Client] that starts/ends an [ObservabilitySpan] for every
/// outbound request, records redacted request and response details, and tees
/// the response body so streaming consumers still see the original bytes.
///
/// The span name is `http.{spanKind}` (e.g. `http.llm.anthropic`,
/// `http.search.brave`). All spans share parent inheritance via
/// [Observability.activeSpan] so they stitch into the current agent turn.
class LoggingHttpClient extends http.BaseClient {
  LoggingHttpClient({
    required this._inner,
    required Observability observability,
    required this._spanKind,
    this._maxBodyBytes = 65536,
    this._staticAttributes = const {},
  }) : _obs = observability;

  final http.Client _inner;
  final Observability _obs;
  final String _spanKind;
  final int _maxBodyBytes;
  final Map<String, String> _staticAttributes;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final redactedUrl = redactUrl(request.url);
    final attributes = <String, dynamic>{
      ..._staticAttributes,
      // Canonical OTel HTTP client semconv
      'http.request.method': request.method,
      'url.full': redactedUrl,
      if (request.url.host.isNotEmpty) 'server.address': request.url.host,
      if (request.url.hasPort) 'server.port': request.url.port,
      // Legacy keys retained for local JSONL debug tooling
      'http.method': request.method,
      'http.url': redactedUrl,
      'http.request_headers': redactHeaders(request.headers),
    };

    // Capture request body for non-streaming Request. For StreamedRequest we
    // skip body capture to avoid draining the caller's stream.
    if (request is http.Request) {
      attributes['http.request_body_size'] = request.bodyBytes.length;
      attributes['http.request_body'] = redactBody(
        request.body,
        maxBytes: _maxBodyBytes,
      );
    }

    final span = _obs.startSpan(
      'http.$_spanKind',
      kind: 'http.$_spanKind',
      attributes: attributes,
    );

    http.StreamedResponse response;
    try {
      response = await _inner.send(request);
    } catch (error, stack) {
      _obs.endSpan(
        span,
        extra: {
          'error': true,
          'error.type': error.runtimeType.toString(),
          'error.message': error.toString(),
          'error.stack': stack.toString(),
        },
      );
      rethrow;
    }

    // Tee the response body: accumulate bytes into a buffer so we can emit a
    // redacted transcript in the span, while forwarding chunks to the caller
    // unchanged. End the span once on done, error, OR early cancellation (such
    // as `decodeSse` returning on OpenAI's `data: [DONE]` sentinel before TCP
    // EOF, or user Ctrl+C cancellation).
    final collected = <int>[];
    var totalBytes = 0;
    final started = DateTime.now();
    var spanEnded = false;

    void finishSpan({
      Object? error,
      StackTrace? stack,
      bool cancelled = false,
    }) {
      if (spanEnded) return;
      spanEnded = true;
      final bodyText = utf8.decode(collected, allowMalformed: true);
      final isHttpError = response.statusCode >= 400;
      if (error == null && !isHttpError) {
        span.setStatus('ok');
      }
      _obs.endSpan(
        span,
        extra: {
          'http.response.status_code': response.statusCode,
          'http.status_code': response.statusCode,
          'http.response_headers': redactHeaders(response.headers),
          'http.response_body_size': totalBytes,
          'http.response_body': redactBody(bodyText, maxBytes: _maxBodyBytes),
          'http.duration_ms': DateTime.now().difference(started).inMilliseconds,
          if (cancelled) 'http.stream_cancelled': true,
          if (error != null) ...{
            'error': true,
            'error.type': error.runtimeType.toString(),
            'error.message': error.toString(),
            if (stack != null) 'error.stack': stack.toString(),
          } else if (isHttpError) ...{
            'error': true,
            'error.type': response.statusCode.toString(),
            'error.message': 'HTTP ${response.statusCode}',
          },
        },
      );
    }

    late final StreamController<List<int>> controller;
    controller = StreamController<List<int>>(
      onListen: () {
        final sub = response.stream.listen(
          (chunk) {
            totalBytes += chunk.length;
            // Cap collection at 2x the cap so the redactor has room to work
            // before we discard the tail.
            if (collected.length < _maxBodyBytes * 2) {
              collected.addAll(chunk);
            }
            controller.add(chunk);
          },
          onError: (Object error, StackTrace stack) {
            finishSpan(error: error, stack: stack);
            controller
              ..addError(error, stack)
              ..close();
          },
          onDone: () {
            finishSpan();
            controller.close();
          },
        );
        controller
          ..onPause = sub.pause
          ..onResume = sub.resume
          ..onCancel = () {
            finishSpan(cancelled: true);
            return sub.cancel();
          };
      },
    );

    return http.StreamedResponse(
      controller.stream,
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}
