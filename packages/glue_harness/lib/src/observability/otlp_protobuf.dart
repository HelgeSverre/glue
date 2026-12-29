import 'dart:convert';
import 'dart:typed_data';

import 'package:glue_harness/src/observability/observability.dart';

/// Zero-dependency Protobuf binary wire encoder for OpenTelemetry
/// `opentelemetry.proto.collector.trace.v1.ExportTraceServiceRequest`
/// (OTLP/HTTP `application/x-protobuf`, OTLP 1.x).
///
/// Field numbers and wire types follow the canonical `opentelemetry-proto`
/// definitions so Arize Phoenix, Jaeger, Grafana Tempo, LLMFlow, Honeycomb,
/// and the OpenTelemetry Collector decode spans without requiring external
/// protobuf codegen.
Uint8List encodeOtlpTraceRequestProtobuf({
  required List<MapEntry<String, Object>> resourceAttributes,
  required String scopeName,
  required String scopeVersion,
  required List<ObservabilitySpan> spans,
  required DateTime Function() now,
  required int Function(String kind) spanKindMapper,
  required int Function(String statusCode) statusCodeMapper,
  required bool Function(Object? value) attributeSupported,
}) {
  final resourceBytes = _encodeResource(resourceAttributes);
  final scopeBytes = _encodeInstrumentationScope(scopeName, scopeVersion);

  final scopeSpans = BytesBuilder(copy: false);
  _writeMessageField(scopeSpans, 1, scopeBytes);
  for (final span in spans) {
    _writeMessageField(
      scopeSpans,
      2,
      _encodeSpan(
        span,
        now: now,
        spanKindMapper: spanKindMapper,
        statusCodeMapper: statusCodeMapper,
        attributeSupported: attributeSupported,
      ),
    );
  }

  final resourceSpans = BytesBuilder(copy: false);
  _writeMessageField(resourceSpans, 1, resourceBytes);
  _writeMessageField(resourceSpans, 2, scopeSpans.takeBytes());

  final request = BytesBuilder(copy: false);
  _writeMessageField(request, 1, resourceSpans.takeBytes());
  return request.takeBytes();
}

Uint8List _encodeResource(List<MapEntry<String, Object>> attributes) {
  final out = BytesBuilder(copy: false);
  for (final entry in attributes) {
    _writeMessageField(out, 1, _encodeKeyValue(entry.key, entry.value));
  }
  return out.takeBytes();
}

Uint8List _encodeInstrumentationScope(String name, String version) {
  final out = BytesBuilder(copy: false);
  if (name.isNotEmpty) _writeStringField(out, 1, name);
  if (version.isNotEmpty) _writeStringField(out, 2, version);
  return out.takeBytes();
}

Uint8List _encodeSpan(
  ObservabilitySpan span, {
  required DateTime Function() now,
  required int Function(String kind) spanKindMapper,
  required int Function(String statusCode) statusCodeMapper,
  required bool Function(Object? value) attributeSupported,
}) {
  final out = BytesBuilder(copy: false);

  // 1: bytes trace_id (16 bytes)
  _writeBytesField(out, 1, _hexToBytes(span.traceId, 16));
  // 2: bytes span_id (8 bytes)
  _writeBytesField(out, 2, _hexToBytes(span.spanId, 8));
  // 4: bytes parent_span_id (8 bytes, optional)
  if (span.parentSpanId != null && span.parentSpanId!.isNotEmpty) {
    _writeBytesField(out, 4, _hexToBytes(span.parentSpanId!, 8));
  }
  // 5: string name
  if (span.name.isNotEmpty) {
    _writeStringField(out, 5, span.name);
  }
  // 6: SpanKind kind (enum varint)
  final kind = spanKindMapper(span.kind);
  if (kind != 0) {
    _writeVarintField(out, 6, kind);
  }
  // 7: fixed64 start_time_unix_nano
  _writeFixed64TimeField(out, 7, span.start);
  // 8: fixed64 end_time_unix_nano
  _writeFixed64TimeField(out, 8, span.endTime ?? now());

  // 9: repeated KeyValue attributes
  _writeMessageField(out, 9, _encodeKeyValue('glue.span.kind', span.kind));
  for (final entry in span.attributes.entries) {
    if (attributeSupported(entry.value)) {
      _writeMessageField(
        out,
        9,
        _encodeKeyValue(entry.key, entry.value as Object),
      );
    }
  }

  // 11: repeated Event events
  for (final event in span.events) {
    _writeMessageField(
      out,
      11,
      _encodeEvent(event, attributeSupported: attributeSupported),
    );
  }

  // 15: Status status
  final code = statusCodeMapper(span.statusCode);
  final message = span.statusMessage;
  if (code != 0 || (message != null && message.isNotEmpty)) {
    final status = BytesBuilder(copy: false);
    // Status.message = field 2 (field 1 is reserved in OTLP proto)
    if (message != null && message.isNotEmpty) {
      _writeStringField(status, 2, message);
    }
    // Status.code = field 3
    if (code != 0) {
      _writeVarintField(status, 3, code);
    }
    _writeMessageField(out, 15, status.takeBytes());
  }

  return out.takeBytes();
}

Uint8List _encodeEvent(
  ObservabilityEvent event, {
  required bool Function(Object? value) attributeSupported,
}) {
  final out = BytesBuilder(copy: false);
  // 1: fixed64 time_unix_nano
  _writeFixed64TimeField(out, 1, event.timestamp);
  // 2: string name
  if (event.name.isNotEmpty) {
    _writeStringField(out, 2, event.name);
  }
  // 3: repeated KeyValue attributes
  for (final entry in event.attributes.entries) {
    if (attributeSupported(entry.value)) {
      _writeMessageField(
        out,
        3,
        _encodeKeyValue(entry.key, entry.value as Object),
      );
    }
  }
  return out.takeBytes();
}

Uint8List _encodeKeyValue(String key, Object value) {
  final out = BytesBuilder(copy: false);
  _writeStringField(out, 1, key);
  _writeMessageField(out, 2, _encodeAnyValue(value));
  return out.takeBytes();
}

/// Encodes an OTLP `AnyValue` oneof.
///
/// Protobuf `oneof` fields MUST always be serialized even when holding their
/// default value (`""`, `false`, `0`, `0.0`) so receivers know which branch
/// of the union is set.
Uint8List _encodeAnyValue(Object value) {
  final out = BytesBuilder(copy: false);
  if (value is String) {
    _writeStringField(out, 1, value);
  } else if (value is bool) {
    _writeVarintField(out, 2, value ? 1 : 0);
  } else if (value is int) {
    _writeVarintField(out, 3, value);
  } else if (value is double) {
    _writeDoubleField(out, 4, value);
  } else if (value is List) {
    final array = BytesBuilder(copy: false);
    for (final item in value) {
      if (item != null) {
        _writeMessageField(array, 1, _encodeAnyValue(item as Object));
      }
    }
    _writeMessageField(out, 5, array.takeBytes());
  } else {
    _writeStringField(out, 1, value.toString());
  }
  return out.takeBytes();
}

void _writeTag(BytesBuilder out, int fieldNumber, int wireType) {
  _writeVarint(out, (fieldNumber << 3) | wireType);
}

void _writeVarintField(BytesBuilder out, int fieldNumber, int value) {
  _writeTag(out, fieldNumber, 0);
  _writeVarint(out, value);
}

void _writeVarint(BytesBuilder out, int value) {
  var v = value;
  while ((v & ~0x7F) != 0) {
    out.addByte((v & 0x7F) | 0x80);
    v = v >>> 7;
  }
  out.addByte(v & 0x7F);
}

void _writeDoubleField(BytesBuilder out, int fieldNumber, double value) {
  _writeTag(out, fieldNumber, 1);
  final bd = ByteData(8)..setFloat64(0, value, Endian.little);
  out.add(bd.buffer.asUint8List());
}

void _writeFixed64TimeField(BytesBuilder out, int fieldNumber, DateTime time) {
  _writeTag(out, fieldNumber, 1);
  final nanos =
      BigInt.from(time.toUtc().microsecondsSinceEpoch) * BigInt.from(1000);
  final mask = BigInt.from(0xFFFFFFFF);
  final lo = (nanos & mask).toInt();
  final hi = ((nanos >> 32) & mask).toInt();
  final bd = ByteData(8)
    ..setUint32(0, lo, Endian.little)
    ..setUint32(4, hi, Endian.little);
  out.add(bd.buffer.asUint8List());
}

void _writeStringField(BytesBuilder out, int fieldNumber, String value) {
  _writeBytesField(out, fieldNumber, utf8.encode(value));
}

void _writeBytesField(BytesBuilder out, int fieldNumber, List<int> bytes) {
  _writeTag(out, fieldNumber, 2);
  _writeVarint(out, bytes.length);
  out.add(bytes);
}

void _writeMessageField(BytesBuilder out, int fieldNumber, Uint8List message) {
  _writeTag(out, fieldNumber, 2);
  _writeVarint(out, message.length);
  out.add(message);
}

/// Converts a lowercase/uppercase hex ID string into fixed-width raw bytes
/// (16 bytes for `trace_id`, 8 bytes for `span_id`). Left-pads with zeros if
/// shorter and trims if longer so unexpected test IDs never crash export.
Uint8List _hexToBytes(String hex, int expectedLength) {
  final cleaned = hex.trim().replaceAll('-', '');
  final targetChars = expectedLength * 2;
  final normalized = cleaned.length >= targetChars
      ? cleaned.substring(cleaned.length - targetChars)
      : cleaned.padLeft(targetChars, '0');
  final bytes = Uint8List(expectedLength);
  for (var i = 0; i < expectedLength; i++) {
    final byte = int.tryParse(
      normalized.substring(i * 2, i * 2 + 2),
      radix: 16,
    );
    bytes[i] = byte ?? 0;
  }
  return bytes;
}
