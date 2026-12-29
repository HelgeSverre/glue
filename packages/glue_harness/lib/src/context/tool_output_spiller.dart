import 'dart:io';
import 'dart:math' as math;

import 'package:glue_core/glue_core.dart';
import 'package:path/path.dart' as p;

/// Result of inspecting (and optionally spilling) a tool output at execution
/// time before it enters conversation history.
class ToolOutputSpillResult {
  const ToolOutputSpillResult({
    required this.content,
    required this.spilled,
    this.filePath,
    this.originalChars = 0,
    this.originalLines = 0,
  });

  /// The content to append to `AgentCore.conversation` (either original or
  /// head+tail preview with pointer to [filePath]).
  final String content;

  /// True when the raw output exceeded configured char/line limits and was
  /// condensed before entering history.
  final bool spilled;

  /// Full raw output path on disk when a session directory was available.
  final String? filePath;

  final int originalChars;
  final int originalLines;
}

/// Execution-time spill-to-disk guard for oversized tool outputs.
///
/// Modern coding agents (`pi`, `opencode` V2, Claude Code, Manus) deliberately
/// avoid retroactive per-turn tool-result pruning because mutating earlier
/// turns invalidates cloud prompt caches and local KV prefix caches. Instead,
/// oversized tool outputs are bounded **once at execution time** before first
/// entering the conversation, with raw output spilled to disk so the agent can
/// still inspect specific slices with `read_file` or `grep`.
class ToolOutputSpiller {
  const ToolOutputSpiller({
    this.maxChars = ContextConfig.defaultToolOutputMaxChars,
    this.maxLines = ContextConfig.defaultToolOutputMaxLines,
  });

  /// Tools whose full body must never be truncated at execution time (e.g.
  /// activated skills whose instructions govern the rest of the session).
  static const Set<String> exemptTools = {'skill', 'activate_skill'};

  final int maxChars;
  final int maxLines;

  /// Bounds [content] if it exceeds [maxChars] or [maxLines].
  ///
  /// When [sessionDir] is non-null, writes the unmodified raw output to
  /// `<sessionDir>/tool-outputs/<safeCallId>.txt` before returning a head+tail
  /// excerpt pointing to that file.
  ToolOutputSpillResult spillIfNeeded({
    required String callId,
    required String content,
    String? toolName,
    String? sessionDir,
  }) {
    if (toolName != null && exemptTools.contains(toolName.toLowerCase())) {
      return ToolOutputSpillResult(
        content: content,
        spilled: false,
        originalChars: content.length,
      );
    }

    final overChars = maxChars > 0 && content.length > maxChars;
    final lines = maxLines > 0 ? content.split('\n') : const <String>[];
    final overLines = maxLines > 0 && lines.length > maxLines;

    if (!overChars && !overLines) {
      return ToolOutputSpillResult(
        content: content,
        spilled: false,
        originalChars: content.length,
        originalLines: lines.length,
      );
    }

    final lineCount = maxLines > 0 ? lines.length : _countLines(content);
    final savedPath = _writeRaw(sessionDir, callId, content);

    final preview = _buildHeadTailPreview(
      content: content,
      lines: overLines ? lines : null,
      savedPath: savedPath,
      originalLines: lineCount,
    );

    return ToolOutputSpillResult(
      content: preview,
      spilled: true,
      filePath: savedPath,
      originalChars: content.length,
      originalLines: lineCount,
    );
  }

  String _buildHeadTailPreview({
    required String content,
    required List<String>? lines,
    required String? savedPath,
    required int originalLines,
  }) {
    final sizeKb = (content.length / 1024).toStringAsFixed(1);
    final location = savedPath != null
        ? '; full output saved to $savedPath — use read_file or grep to inspect'
        : '';

    if (lines != null && maxLines > 0 && lines.length > maxLines) {
      final headCount = math.max(1, maxLines ~/ 2);
      final tailCount = math.max(1, maxLines - headCount);
      final head = lines.sublist(0, headCount).join('\n');
      final tail = lines.sublist(lines.length - tailCount).join('\n');
      final omittedLines = lines.length - headCount - tailCount;
      final joined =
          '$head\n\n'
          '[... tool output truncated: $omittedLines of $originalLines lines '
          'omitted ($sizeKb KiB total)$location ...]\n\n'
          '$tail';
      if (maxChars <= 0 || joined.length <= maxChars) return joined;
    }

    final effectiveMax = maxChars > 0 ? maxChars : content.length;
    final half = math.max(256, effectiveMax ~/ 2);
    final head = content.substring(0, math.min(half, content.length));
    final tailStart = math.max(head.length, content.length - half);
    final tail = content.substring(tailStart);
    final omittedChars = math.max(0, tailStart - head.length);

    return '$head\n\n'
        '[... tool output truncated: $omittedChars chars omitted '
        '($originalLines lines, $sizeKb KiB total)$location ...]\n\n'
        '$tail';
  }

  String? _writeRaw(String? sessionDir, String callId, String content) {
    if (sessionDir == null || sessionDir.isEmpty) return null;
    final safeId = callId.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final fileName = safeId.isEmpty ? 'tool_output.txt' : '$safeId.txt';
    final dirPath = p.join(sessionDir, 'tool-outputs');
    final filePath = p.join(dirPath, fileName);
    try {
      Directory(dirPath).createSync(recursive: true);
      File(filePath).writeAsStringSync(content);
      return filePath;
    } on FileSystemException {
      // Spill persistence is best-effort: keep truncated preview even if the
      // filesystem is read-only or out of space.
      return null;
    }
  }

  static int _countLines(String content) {
    if (content.isEmpty) return 0;
    var count = 1;
    for (var i = 0; i < content.length; i++) {
      if (content.codeUnitAt(i) == 0x0a) count++;
    }
    return count;
  }
}
