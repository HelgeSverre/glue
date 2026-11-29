/// Reading newline-delimited JSON objects.
///
/// Glue writes two JSONL streams — session transcripts
/// (`conversation.jsonl`) and observability spans (`spans-*.jsonl`,
/// `http-*.jsonl`) — and both readers need the same tolerance: a torn tail
/// line from a crash mid-write must not make the whole file unreadable.
///
/// One parser, two policies for reporting the loss: the transcript reader
/// prints a warning (losing conversation history is user-visible), the span
/// reader stays silent (spans are diagnostic).
library;

import 'dart:convert';

/// Parses [content] into JSON objects, skipping and counting malformed lines.
class JsonlObjects {
  const JsonlObjects({required this.records, required this.skipped});

  final List<Map<String, dynamic>> records;

  /// Lines that were non-empty but could not be decoded to a JSON object.
  final int skipped;
}

/// Parses newline-delimited JSON objects, tolerating corrupt lines.
JsonlObjects parseJsonlObjects(String content) {
  final records = <Map<String, dynamic>>[];
  var skipped = 0;
  for (final line in const LineSplitter().convert(content)) {
    if (line.trim().isEmpty) continue;
    try {
      final decoded = jsonDecode(line);
      if (decoded is Map<String, dynamic>) {
        records.add(decoded);
      } else {
        skipped++;
      }
    } catch (_) {
      skipped++;
    }
  }
  return JsonlObjects(records: records, skipped: skipped);
}
