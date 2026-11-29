import 'dart:convert';
import 'dart:io';

import 'package:glue_harness/src/observability/observability.dart';
import 'package:path/path.dart' as p;

/// Appends spans as newline-delimited JSON to
/// `<logsDir>/<prefix>-YYYY-MM-DD.jsonl`.
///
/// The general span log (`spans-*`) and the debug HTTP log (`http-*`) are the
/// same writer with a different filename prefix and, for HTTP, a kind filter —
/// they used to be two near-identical classes. Keeping one sink also makes the
/// pair's behaviour on close/flush identical by construction.
class JsonlFileSink extends ObservabilitySink {
  JsonlFileSink({required String logsDir, required String prefix, this.include})
    : _sink = (File(
        p.join(
          logsDir,
          '$prefix-${DateTime.now().toIso8601String().substring(0, 10)}.jsonl',
        ),
      )..parent.createSync(recursive: true)).openWrite(mode: FileMode.append);

  /// Optional per-span filter. When `null`, every span is written.
  final bool Function(ObservabilitySpan span)? include;
  final IOSink _sink;
  bool _closed = false;

  @override
  void onSpan(ObservabilitySpan span) {
    if (_closed) return;
    if (!(include?.call(span) ?? true)) return;
    _sink.writeln(jsonEncode(span.toMap()));
  }

  @override
  Future<void> flush() async {
    if (_closed) return;
    await _sink.flush();
  }

  @override
  Future<void> close() async {
    if (_closed) return;
    await _sink.flush();
    await _sink.close();
    _closed = true;
  }
}
