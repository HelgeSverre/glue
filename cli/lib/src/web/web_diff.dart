/// Compact tool argument summaries, file-path extraction, and unified diff
/// formatting for the Glue Web UI transcript.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:glue_core/glue_core.dart';
import 'package:path/path.dart' as p;

/// Maximum number of diff lines sent to the Web UI per tool call so huge
/// writes don't overwhelm the DOM.
const int maxWebDiffLines = 120;

/// Argument keys commonly used across tools to identify the target file.
const List<String> _filePathKeys = ['path', 'file_path', 'filePath', 'file'];

/// Extracts the target deferred tool name from raw `call_tool` arguments, or
/// returns `null` when missing/blank.
String? extractCallToolTargetName(Map<String, dynamic> args) {
  final raw = args['name'];
  if (raw is String && raw.trim().isNotEmpty) return raw.trim();
  return null;
}

/// Extracts the inner `arguments` object from a `call_tool` invocation, or an
/// empty map when omitted or not a map.
Map<String, dynamic> extractCallToolArguments(Map<String, dynamic> args) {
  final raw = args['arguments'];
  if (raw is Map<String, dynamic>) return raw;
  if (raw is Map) {
    return raw.map((k, v) => MapEntry('$k', v));
  }
  return const <String, dynamic>{};
}

/// Builds a concise single-line argument summary for a tool disclosure header.
String formatToolSummary(String toolName, Map<String, dynamic> args) {
  if (toolName == 'tool_search') {
    final query = (args['query'] as String?)?.trim() ?? '';
    final server = (args['server'] as String?)?.trim() ?? '';
    if (query.isNotEmpty && server.isNotEmpty) {
      return _truncateLine('"$query" · mcp:$server', 96);
    }
    if (query.isNotEmpty) {
      return _truncateLine('"$query"', 96);
    }
    if (server.isNotEmpty) {
      return _truncateLine('mcp:$server', 96);
    }
    return 'list deferred tools';
  }

  if (toolName == 'call_tool') {
    final target = extractCallToolTargetName(args);
    if (target != null) {
      final innerArgs = extractCallToolArguments(args);
      final innerSummary = innerArgs.isEmpty
          ? ''
          : formatToolSummary(target, innerArgs);
      if (innerSummary.isEmpty) {
        return _truncateLine(target, 96);
      }
      return _truncateLine('$target · $innerSummary', 96);
    }
  }

  if (args.isEmpty) return '';

  for (final key in const [
    'path',
    'file_path',
    'filePath',
    'command',
    'pattern',
    'query',
    'url',
    'task',
  ]) {
    final val = args[key];
    if (val is String && val.trim().isNotEmpty) {
      return _truncateLine(val.trim(), 96);
    }
  }

  final encoded = jsonEncode(args);
  return _truncateLine(encoded, 96);
}

/// Extracts a workspace-relative (when possible) file path touched by a tool.
String? extractToolFilePath(
  String toolName,
  Map<String, dynamic> args, {
  Map<String, dynamic>? metadata,
  String? cwd,
}) {
  if (toolName == 'call_tool') {
    final target = extractCallToolTargetName(args) ?? toolName;
    final innerArgs = extractCallToolArguments(args);
    return extractToolFilePath(target, innerArgs, metadata: metadata, cwd: cwd);
  }

  String? raw;
  if (metadata != null && metadata['path'] is String) {
    raw = metadata['path'] as String;
  }
  if (raw == null || raw.isEmpty) {
    for (final key in _filePathKeys) {
      final candidate = args[key];
      if (candidate is String && candidate.isNotEmpty) {
        raw = candidate;
        break;
      }
    }
  }
  if (raw == null || raw.isEmpty) return null;
  if (cwd != null && cwd.isNotEmpty && p.isAbsolute(raw)) {
    final rel = p.relative(raw, from: cwd);
    if (!rel.startsWith('..')) return rel;
  }
  return raw;
}

/// Computes compact unified diff entries (`[{'t': ..., 's': ...}]`) from a
/// [ToolResult]'s `metadata['diff']` payload, or returns `null` when the tool
/// produced no diff metadata.
List<Map<String, String>>? buildToolDiffLines(ToolResult result) {
  final rawDiff = result.metadata['diff'];
  if (rawDiff is! Map) return null;

  final oldText = rawDiff['old_text'] as String?;
  final newText = rawDiff['new_text'] as String?;
  if (oldText == null && newText == null) return null;

  return computeUnifiedDiffLines(
    oldText: oldText ?? '',
    newText: newText ?? '',
    path: rawDiff['path'] as String?,
  );
}

/// Computes compact unified diff hunks with up to [contextLines] surrounding
/// context lines around each change.
List<Map<String, String>> computeUnifiedDiffLines({
  required String oldText,
  required String newText,
  String? path,
  int contextLines = 3,
  int maxLines = maxWebDiffLines,
}) {
  if (oldText == newText) return const [];

  final oldLines = oldText.isEmpty ? const <String>[] : oldText.split('\n');
  final newLines = newText.isEmpty ? const <String>[] : newText.split('\n');

  // Guard quadratic LCS on huge files by falling back to a compact head diff.
  if (oldLines.length * newLines.length > 400000) {
    return _fallbackHeadDiff(
      oldLines: oldLines,
      newLines: newLines,
      maxLines: maxLines,
    );
  }

  final ops = _diffLines(oldLines, newLines);
  final changedIndices = <int>[];
  for (var i = 0; i < ops.length; i++) {
    if (ops[i].kind != _DiffOpKind.equal) changedIndices.add(i);
  }
  if (changedIndices.isEmpty) return const [];

  // Group nearby changed indices into hunks with surrounding context.
  final ranges = <(int, int)>[];
  var start = math.max(0, changedIndices.first - contextLines);
  var end = math.min(ops.length - 1, changedIndices.first + contextLines);
  for (var i = 1; i < changedIndices.length; i++) {
    final nextStart = math.max(0, changedIndices[i] - contextLines);
    final nextEnd = math.min(ops.length - 1, changedIndices[i] + contextLines);
    if (nextStart <= end + 1) {
      end = math.max(end, nextEnd);
    } else {
      ranges.add((start, end));
      start = nextStart;
      end = nextEnd;
    }
  }
  ranges.add((start, end));

  final out = <Map<String, String>>[];
  for (final (rangeStart, rangeEnd) in ranges) {
    final first = ops[rangeStart];
    var oldCount = 0;
    var newCount = 0;
    for (var i = rangeStart; i <= rangeEnd; i++) {
      switch (ops[i].kind) {
        case _DiffOpKind.equal:
          oldCount++;
          newCount++;
        case _DiffOpKind.delete:
          oldCount++;
        case _DiffOpKind.insert:
          newCount++;
      }
    }
    final oldStart = oldCount == 0 ? first.oldLine : first.oldLine + 1;
    final newStart = newCount == 0 ? first.newLine : first.newLine + 1;
    final header = '@@ -$oldStart,$oldCount +$newStart,$newCount @@';
    out.add({'t': 'hunk', 's': header});

    for (var i = rangeStart; i <= rangeEnd; i++) {
      if (out.length >= maxLines) {
        out.add({'t': 'hunk', 's': '… diff truncated'});
        return out;
      }
      final op = ops[i];
      switch (op.kind) {
        case _DiffOpKind.equal:
          out.add({'t': 'ctx', 's': ' ${op.text}'});
        case _DiffOpKind.delete:
          out.add({'t': 'del', 's': '-${op.text}'});
        case _DiffOpKind.insert:
          out.add({'t': 'add', 's': '+${op.text}'});
      }
    }
  }
  return out;
}

List<Map<String, String>> _fallbackHeadDiff({
  required List<String> oldLines,
  required List<String> newLines,
  required int maxLines,
}) {
  final out = <Map<String, String>>[
    {'t': 'hunk', 's': '@@ -1,${oldLines.length} +1,${newLines.length} @@'},
  ];
  final half = math.max(10, (maxLines - 2) ~/ 2);
  for (final line in oldLines.take(half)) {
    out.add({'t': 'del', 's': '-$line'});
  }
  if (oldLines.length > half) {
    out.add({
      't': 'hunk',
      's': '… ${oldLines.length - half} more removed lines',
    });
  }
  for (final line in newLines.take(half)) {
    out.add({'t': 'add', 's': '+$line'});
  }
  if (newLines.length > half) {
    out.add({'t': 'hunk', 's': '… ${newLines.length - half} more added lines'});
  }
  return out;
}

enum _DiffOpKind { equal, delete, insert }

class _DiffOp {
  const _DiffOp(this.kind, this.text, this.oldLine, this.newLine);

  final _DiffOpKind kind;
  final String text;
  final int oldLine;
  final int newLine;
}

List<_DiffOp> _diffLines(List<String> a, List<String> b) {
  final n = a.length;
  final m = b.length;
  // Standard bottom-up LCS DP table.
  final dp = List<List<int>>.generate(n + 1, (_) => List<int>.filled(m + 1, 0));
  for (var i = n - 1; i >= 0; i--) {
    for (var j = m - 1; j >= 0; j--) {
      if (a[i] == b[j]) {
        dp[i][j] = dp[i + 1][j + 1] + 1;
      } else {
        dp[i][j] = dp[i + 1][j] >= dp[i][j + 1] ? dp[i + 1][j] : dp[i][j + 1];
      }
    }
  }

  final ops = <_DiffOp>[];
  var i = 0;
  var j = 0;
  while (i < n && j < m) {
    if (a[i] == b[j]) {
      ops.add(_DiffOp(_DiffOpKind.equal, a[i], i, j));
      i++;
      j++;
    } else if (dp[i + 1][j] >= dp[i][j + 1]) {
      ops.add(_DiffOp(_DiffOpKind.delete, a[i], i, j));
      i++;
    } else {
      ops.add(_DiffOp(_DiffOpKind.insert, b[j], i, j));
      j++;
    }
  }
  while (i < n) {
    ops.add(_DiffOp(_DiffOpKind.delete, a[i], i, j));
    i++;
  }
  while (j < m) {
    ops.add(_DiffOp(_DiffOpKind.insert, b[j], i, j));
    j++;
  }
  return ops;
}

String _truncateLine(String raw, int limit) {
  final single = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (single.length <= limit) return single;
  return '${single.substring(0, limit - 1)}…';
}
