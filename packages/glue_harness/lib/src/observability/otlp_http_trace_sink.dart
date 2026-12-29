import 'dart:async';
import 'dart:convert';

import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/src/observability/observability.dart';
import 'package:glue_harness/src/observability/observability_config.dart';
import 'package:glue_harness/src/observability/otlp_protobuf.dart';
import 'package:http/http.dart' as http;

/// Exports completed Glue spans over OTLP/HTTP (OTLP 1.x spec).
///
/// Defaults to `http/protobuf` (`application/x-protobuf`), the OpenTelemetry
/// standard required by Arize Phoenix and accepted by Jaeger, Grafana Tempo,
/// LLMFlow, Honeycomb, and the OpenTelemetry Collector. Set
/// `OtelConfig.protocol` to `'http/json'` (or `OTEL_EXPORTER_OTLP_PROTOCOL=http/json`)
/// to emit OTLP/JSON with spec-compliant integer enum codes.
class OtlpHttpTraceSink extends ObservabilitySink {
  OtlpHttpTraceSink({
    required this._config,
    http.Client? client,
    DateTime Function()? now,
    this._maxBatchSize = 64,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _now = now ?? DateTime.now;

  final OtelConfig _config;
  final http.Client _client;
  final bool _ownsClient;
  final DateTime Function() _now;
  final int _maxBatchSize;
  final List<ObservabilitySpan> _buffer = [];
  Future<void>? _pendingFlush;
  bool _closed = false;

  /// Stable ID for this process invocation, exported as OTel
  /// `service.instance.id` on the Resource so collectors can still group spans
  /// when a span does not carry an explicit Glue `session.id`.
  late final String _instanceId = _generateInstanceId();

  @override
  void onSpan(ObservabilitySpan span) {
    if (_closed || !_config.isConfigured) return;
    _buffer.add(span);
    if (_buffer.length >= _maxBatchSize) {
      _pendingFlush ??= _flushNow().whenComplete(() => _pendingFlush = null);
    }
  }

  @override
  Future<void> flush() async {
    final pending = _pendingFlush;
    if (pending != null) await pending;
    await _flushNow();
  }

  Future<void> _flushNow() async {
    if (_closed || _buffer.isEmpty || !_config.isConfigured) return;

    final spans = List<ObservabilitySpan>.from(_buffer);
    _buffer.clear();
    final endpoint = normalizeOtlpTracesEndpoint(_config.endpoint!);
    final useJson = _config.protocol.trim().toLowerCase() == 'http/json';
    final headers = <String, String>{
      'Content-Type': useJson ? 'application/json' : 'application/x-protobuf',
      ..._config.headers,
    };
    final Object body = useJson
        ? jsonEncode(_toOtlpPayload(spans))
        : encodeOtlpTraceRequestProtobuf(
            resourceAttributes: _resourceAttributes(),
            scopeName: 'glue',
            scopeVersion: AppConstants.version,
            spans: spans,
            now: _now,
            spanKindMapper: _spanKind,
            statusCodeMapper: _statusCode,
            attributeSupported: _attributeSupported,
          );

    try {
      await _client
          .post(endpoint, headers: headers, body: body)
          .timeout(Duration(milliseconds: _config.timeoutMilliseconds));
    } on Object {
      // Tracing must never affect the agent loop. Keep local JSONL as the
      // durable fallback if the remote collector is down or misconfigured.
    }
  }

  @override
  Future<void> close() async {
    await flush();
    _closed = true;
    if (_ownsClient) _client.close();
  }

  static String _generateInstanceId() {
    final ts = DateTime.now().millisecondsSinceEpoch.toRadixString(36);
    final rand = (DateTime.now().microsecondsSinceEpoch & 0xFFFFFF)
        .toRadixString(36);
    return 'glue-$ts-$rand';
  }

  List<MapEntry<String, Object>> _resourceAttributes() => [
    MapEntry('service.name', _config.serviceName),
    const MapEntry('service.version', AppConstants.version),
    MapEntry('service.instance.id', _instanceId),
    const MapEntry('telemetry.sdk.language', 'dart'),
    const MapEntry('telemetry.sdk.name', 'glue'),
    for (final entry in _config.resourceAttributes.entries)
      MapEntry(entry.key, entry.value),
  ];

  Map<String, dynamic> _toOtlpPayload(List<ObservabilitySpan> spans) {
    return {
      'resourceSpans': [
        {
          'resource': {
            'attributes': [
              for (final entry in _resourceAttributes())
                _kv(entry.key, entry.value),
            ],
          },
          'scopeSpans': [
            {
              'scope': {'name': 'glue', 'version': AppConstants.version},
              'spans': spans.map(_spanToOtlp).toList(),
            },
          ],
        },
      ],
    };
  }

  Map<String, dynamic> _spanToOtlp(ObservabilitySpan span) {
    return {
      'traceId': span.traceId,
      'spanId': span.spanId,
      if (span.parentSpanId != null) 'parentSpanId': span.parentSpanId,
      'name': span.name,
      'kind': _spanKind(span.kind),
      'startTimeUnixNano': _unixNanos(span.start),
      'endTimeUnixNano': _unixNanos(span.endTime ?? _now()),
      'attributes': [
        _kv('glue.span.kind', span.kind),
        for (final entry in span.attributes.entries)
          if (_attributeSupported(entry.value))
            _kv(entry.key, entry.value as Object),
      ],
      if (span.events.isNotEmpty)
        'events': [
          for (final event in span.events)
            {
              'name': event.name,
              'timeUnixNano': _unixNanos(event.timestamp),
              if (event.attributes.isNotEmpty)
                'attributes': [
                  for (final entry in event.attributes.entries)
                    if (_attributeSupported(entry.value))
                      _kv(entry.key, entry.value as Object),
                ],
            },
        ],
      'status': {
        'code': _statusCode(span.statusCode),
        if (span.statusMessage != null) 'message': span.statusMessage,
      },
    };
  }
}

Uri normalizeOtlpTracesEndpoint(String raw) {
  final uri = Uri.parse(raw.trim());
  final path = uri.path.endsWith('/')
      ? uri.path.substring(0, uri.path.length - 1)
      : uri.path;
  if (path.endsWith('/v1/traces')) return uri;
  return uri.replace(path: '$path/v1/traces');
}

String redactOtelHeadersForDisplay(Map<String, String> headers) {
  if (headers.isEmpty) return '(none)';
  return headers.keys.join(', ');
}

Map<String, dynamic> _kv(String key, Object value) => {
  'key': key,
  'value': _anyValue(value),
};

Map<String, dynamic> _anyValue(Object value) {
  if (value is String) return {'stringValue': value};
  if (value is bool) return {'boolValue': value};
  if (value is int) return {'intValue': value.toString()};
  if (value is double) return {'doubleValue': value};
  if (value is List<String>) {
    return {
      'arrayValue': {
        'values': [for (final item in value) _anyValue(item)],
      },
    };
  }
  if (value is List<int>) {
    return {
      'arrayValue': {
        'values': [for (final item in value) _anyValue(item)],
      },
    };
  }
  if (value is List<double>) {
    return {
      'arrayValue': {
        'values': [for (final item in value) _anyValue(item)],
      },
    };
  }
  if (value is List<bool>) {
    return {
      'arrayValue': {
        'values': [for (final item in value) _anyValue(item)],
      },
    };
  }
  return {'stringValue': value.toString()};
}

bool _attributeSupported(Object? value) {
  if (value == null) return false;
  if (value is String || value is bool || value is int || value is double) {
    return true;
  }
  if (value is List) {
    return value.every(
      (item) => item is String || item is bool || item is int || item is double,
    );
  }
  return true;
}

/// OTLP/JSON SpanKind integer enum:
/// 1 = SPAN_KIND_INTERNAL, 3 = SPAN_KIND_CLIENT.
int _spanKind(String kind) {
  if (kind == 'llm' || kind.startsWith('http')) return 3;
  return 1;
}

/// OTLP/JSON StatusCode integer enum:
/// 0 = STATUS_CODE_UNSET, 1 = STATUS_CODE_OK, 2 = STATUS_CODE_ERROR.
int _statusCode(String statusCode) => switch (statusCode) {
  'ok' => 1,
  'error' => 2,
  _ => 0,
};

String _unixNanos(DateTime time) {
  final micros = time.toUtc().microsecondsSinceEpoch;
  return (BigInt.from(micros) * BigInt.from(1000)).toString();
}
