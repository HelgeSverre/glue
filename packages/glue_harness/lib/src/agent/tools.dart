import 'dart:collection';

import 'package:glue_core/glue_core.dart';
import 'package:glue_strategies/glue_strategies.dart';

// Re-export the abstract tool surface. The data types (Tool, ToolParameter,
// ToolResult, ToolTrust, ForwardingTool) now live in `_proposed_core/tool.dart`
// so strategies can depend on them without crossing the harness layer.
// Tool *implementations* (ReadFileTool, BashTool, …) stay in this library
// because they pull in I/O and runtime dependencies.
export 'package:glue_core/src/tool.dart';

part 'edit_file_tool.dart';
part 'glob_tool.dart';

// ---------------------------------------------------------------------------
// Built-in tools
// ---------------------------------------------------------------------------

/// Default line cap when [ReadFileTool] reads a file without explicit bounds.
const int defaultReadMaxLines = 400;

/// A tool that reads file contents from disk, supporting line ranges and
/// automatic windowing on large files.
class ReadFileTool extends Tool {
  final Workspace workspace;

  ReadFileTool(this.workspace);

  @override
  String get name => 'read_file';

  @override
  String get description =>
      'Read the contents of a file at the given path. Large files over '
      '$defaultReadMaxLines lines are capped at lines 1–$defaultReadMaxLines '
      'by default; pass start_line and end_line (1-indexed inclusive) to read '
      'specific ranges.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'path',
      type: 'string',
      description: 'Absolute or relative path to the file.',
    ),
    ToolParameter(
      name: 'start_line',
      type: 'integer',
      description: '1-indexed inclusive first line to read.',
      required: false,
    ),
    ToolParameter(
      name: 'end_line',
      type: 'integer',
      description: '1-indexed inclusive last line to read.',
      required: false,
    ),
    ToolParameter(
      name: 'numbered',
      type: 'boolean',
      description:
          'Prefix each line with its 1-indexed line number (N| line). '
          'Defaults to true for ranged or truncated reads, false for full '
          'small-file reads.',
      required: false,
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final path = args['path'];
    if (path is! String || path.isEmpty) {
      return ToolResult(success: false, content: 'Error: no path provided');
    }

    final Object? rawStart = args['start_line'];
    if (rawStart != null && rawStart is! num) {
      return ToolResult(
        success: false,
        content: 'Error: start_line must be an integer',
        metadata: {'path': path},
      );
    }
    final Object? rawEnd = args['end_line'];
    if (rawEnd != null && rawEnd is! num) {
      return ToolResult(
        success: false,
        content: 'Error: end_line must be an integer',
        metadata: {'path': path},
      );
    }
    final int? reqStart = rawStart is num ? rawStart.toInt() : null;
    final int? reqEnd = rawEnd is num ? rawEnd.toInt() : null;
    if (reqStart != null && reqStart < 1) {
      return ToolResult(
        success: false,
        content: 'Error: start_line must be >= 1 (got $reqStart)',
        metadata: {'path': path},
      );
    }
    if (reqEnd != null && reqEnd < 1) {
      return ToolResult(
        success: false,
        content: 'Error: end_line must be >= 1 (got $reqEnd)',
        metadata: {'path': path},
      );
    }
    if (reqStart != null && reqEnd != null && reqEnd < reqStart) {
      return ToolResult(
        success: false,
        content: 'Error: end_line ($reqEnd) must be >= start_line ($reqStart)',
        metadata: {'path': path},
      );
    }

    if (!await workspace.exists(path)) {
      return ToolResult(
        success: false,
        content: 'Error: file not found: $path',
        metadata: {'path': path},
      );
    }
    final size = await workspace.sizeOf(path);
    if (size > 1024 * 1024) {
      return ToolResult(
        success: false,
        content: 'Error: file too large ($size bytes, max 1MB): $path',
        metadata: {'path': path, 'bytes': size},
      );
    }

    final text = await workspace.readFileAsString(path);
    final lines = _splitLines(text);
    final totalLines = lines.length;
    final hasBounds = reqStart != null || reqEnd != null;

    if (totalLines == 0) {
      if (reqStart != null) {
        return ToolResult(
          success: false,
          content:
              'Error: start_line ($reqStart) exceeds file length (0 lines) in $path',
          metadata: {'path': path, 'bytes': size, 'line_count': 0},
        );
      }
      return ToolResult(
        content: '',
        summary: 'Read $path (0 lines, $size bytes)',
        metadata: {
          'path': path,
          'bytes': size,
          'line_count': 0,
          'start_line': 0,
          'end_line': 0,
          'truncated': false,
        },
      );
    }

    final startLine = reqStart ?? 1;
    if (startLine > totalLines) {
      return ToolResult(
        success: false,
        content:
            'Error: start_line ($startLine) exceeds file length ($totalLines lines) in $path',
        metadata: {'path': path, 'bytes': size, 'line_count': totalLines},
      );
    }

    final int endLine;
    final bool truncated;
    if (reqEnd != null) {
      endLine = reqEnd > totalLines ? totalLines : reqEnd;
      truncated = false;
    } else {
      final windowEnd = startLine + defaultReadMaxLines - 1;
      if (windowEnd < totalLines) {
        endLine = windowEnd;
        truncated = true;
      } else {
        endLine = totalLines;
        truncated = false;
      }
    }

    final rawNumbered = args['numbered'];
    final useNumbered = rawNumbered is bool
        ? rawNumbered
        : (hasBounds || truncated);

    final String content;
    if (!hasBounds && !truncated) {
      content = useNumbered ? _formatNumberedLines(lines, 1, totalLines) : text;
    } else {
      final suffix = truncated
          ? ' (pass start_line/end_line to read more)'
          : '';
      final header = 'Showing lines $startLine–$endLine of $totalLines$suffix';
      final body = useNumbered
          ? _formatNumberedLines(lines, startLine, endLine)
          : lines.sublist(startLine - 1, endLine).join('\n');
      content = '$header\n$body';
    }

    final summary = (hasBounds || truncated)
        ? 'Read $path (lines $startLine–$endLine of $totalLines, $size bytes)'
        : 'Read $path ($totalLines lines, $size bytes)';

    return ToolResult(
      content: content,
      summary: summary,
      metadata: {
        'path': path,
        'bytes': size,
        'line_count': totalLines,
        'start_line': startLine,
        'end_line': endLine,
        'truncated': truncated,
      },
    );
  }
}

/// Splits [s] into lines without a phantom trailing empty entry when [s] ends
/// with `\n`. Matches [_countLines] 1-to-1 and strips trailing `\r`.
List<String> _splitLines(String s) {
  if (s.isEmpty) return const [];
  final raw = s.split('\n');
  if (s.endsWith('\n')) raw.removeLast();
  for (var i = 0; i < raw.length; i++) {
    if (raw[i].endsWith('\r')) {
      raw[i] = raw[i].substring(0, raw[i].length - 1);
    }
  }
  return raw;
}

String _formatNumberedLines(List<String> lines, int startLine, int endLine) {
  final buf = StringBuffer();
  for (var i = startLine; i <= endLine; i++) {
    if (i > startLine) buf.write('\n');
    buf.write('$i| ${lines[i - 1]}');
  }
  return buf.toString();
}

/// Counts newlines + 1 for a trailing non-newline-terminated line.
/// Returns 0 for an empty string.
int _countLines(String s) {
  if (s.isEmpty) return 0;
  final newlines = '\n'.allMatches(s).length;
  return s.endsWith('\n') ? newlines : newlines + 1;
}

/// Builds the `diff` metadata block shared by write_file and edit_file.
///
/// `glue_server` reads `metadata['diff']` (path/old_text/new_text) to render
/// an ACP diff view, so both tools must emit the exact same shape. Centralising
/// it here removes the duplicated literal and keeps that contract in one place.
Map<String, String> _diffMetadata({
  required String path,
  required String oldText,
  required String newText,
}) {
  // ACP-side: glue_server emits this as a `diff` content block on
  // tool_call_update so editors can render a real diff view.
  return {'path': path, 'old_text': oldText, 'new_text': newText};
}

/// A tool that writes content to a file on disk.
class WriteFileTool extends Tool {
  final Workspace workspace;

  WriteFileTool(this.workspace);

  @override
  String get name => 'write_file';

  @override
  ToolTrust get trust => ToolTrust.fileEdit;

  @override
  String get description =>
      'Write content to a file, creating it if it does not exist.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'path',
      type: 'string',
      description: 'Absolute or relative path to the file.',
    ),
    ToolParameter(
      name: 'content',
      type: 'string',
      description: 'The content to write.',
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final path = args['path'];
    final content = args['content'];
    if (path is! String || path.isEmpty) {
      return ToolResult(success: false, content: 'Error: no path provided');
    }
    if (content is! String) {
      return ToolResult(success: false, content: 'Error: no content provided');
    }
    final isNew = !await workspace.exists(path);
    final oldText = isNew ? '' : await workspace.readFileAsString(path);
    await workspace.writeFileAsString(path, content);
    final lineCount = _countLines(content);
    return ToolResult(
      content: 'Wrote ${content.length} bytes to $path',
      summary: isNew
          ? 'Created $path ($lineCount lines)'
          : 'Wrote $path ($lineCount lines)',
      metadata: {
        'path': path,
        'bytes': content.length,
        'line_count': lineCount,
        'is_new_file': isNew,
        'diff': _diffMetadata(path: path, oldText: oldText, newText: content),
      },
    );
  }
}

/// A tool that runs shell commands and returns their output.
class BashTool extends Tool {
  final CommandExecutor executor;

  BashTool(this.executor);

  @override
  String get name => 'bash';

  @override
  ToolTrust get trust => ToolTrust.command;

  @override
  String get description => 'Run a shell command and return stdout/stderr.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'command',
      type: 'string',
      description: 'The shell command to execute.',
    ),
    ToolParameter(
      name: 'timeout_seconds',
      type: 'integer',
      description:
          'Timeout in seconds. 0 for no timeout. Default: ${AppConstants.bashTimeoutSeconds}.',
      required: false,
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final command = args['command'];
    if (command is! String || command.isEmpty) {
      return ToolResult(success: false, content: 'Error: no command provided');
    }
    final t = args['timeout_seconds'];
    final timeoutSeconds = (t is num)
        ? t.toInt()
        : AppConstants.bashTimeoutSeconds;
    final timeout = timeoutSeconds == 0
        ? null
        : Duration(seconds: timeoutSeconds);

    final result = await executor.runCapture(command, timeout: timeout);

    if (result.exitCode == -1 && timeout != null) {
      return ToolResult(
        success: false,
        content: 'Error: command timed out after $timeoutSeconds seconds',
        summary: 'bash: timed out',
        metadata: {
          'command': command,
          'timeout_seconds': timeoutSeconds,
          'timed_out': true,
        },
      );
    }

    final buf = StringBuffer();
    if (result.stdout.isNotEmpty) buf.writeln(result.stdout);
    if (result.stderr.isNotEmpty) buf.writeln('STDERR: ${result.stderr}');
    buf.writeln('Exit code: ${result.exitCode}');
    return ToolResult(
      success: result.exitCode == 0,
      content: buf.toString(),
      summary: 'bash: ${_snippet(command)} (exit ${result.exitCode})',
      metadata: {
        'command': command,
        'exit_code': result.exitCode,
        'stdout_bytes': result.stdout.length,
        'stderr_bytes': result.stderr.length,
      },
    );
  }
}

String _snippet(String s, {int max = 40}) {
  final oneLine = s.replaceAll('\n', ' ');
  return oneLine.length <= max ? oneLine : '${oneLine.substring(0, max)}…';
}

/// A tool that searches for patterns in files using ripgrep-style semantics.
class GrepTool extends Tool {
  static const int defaultMaxResults = 100;

  final CommandExecutor executor;

  GrepTool(this.executor);

  @override
  String get name => 'grep';

  @override
  String get description =>
      'Search for a regex pattern in files under a directory. Supports file '
      'glob filtering, case-insensitive matching, context lines, files-only '
      'mode, and bounded output.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'pattern',
      type: 'string',
      description: 'Regex pattern to search for.',
    ),
    ToolParameter(
      name: 'path',
      type: 'string',
      description: 'Directory or file to search in (defaults to ".").',
      required: false,
    ),
    ToolParameter(
      name: 'glob',
      type: 'string',
      description: 'Optional file glob filter (e.g. "*.dart", "**/*.ts").',
      required: false,
    ),
    ToolParameter(
      name: 'case_insensitive',
      type: 'boolean',
      description: 'Perform a case-insensitive search (-i).',
      required: false,
    ),
    ToolParameter(
      name: 'context_lines',
      type: 'integer',
      description: 'Lines of surrounding context per match (0–10, -C).',
      required: false,
    ),
    ToolParameter(
      name: 'files_only',
      type: 'boolean',
      description: 'Return only matching file paths (-l).',
      required: false,
    ),
    ToolParameter(
      name: 'max_results',
      type: 'integer',
      description:
          'Maximum output lines to return (default $defaultMaxResults, max 500).',
      required: false,
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final pattern = args['pattern'];
    if (pattern is! String || pattern.isEmpty) {
      return ToolResult(success: false, content: 'Error: no pattern provided');
    }
    final path = args['path'];
    final dir = (path is String && path.isNotEmpty) ? path : '.';
    final rawGlob = args['glob'];
    final glob = (rawGlob is String && rawGlob.trim().isNotEmpty)
        ? rawGlob.trim()
        : null;
    final caseInsensitive = args['case_insensitive'] == true;
    final rawCtx = args['context_lines'];
    final contextLines = rawCtx is num ? rawCtx.toInt().clamp(0, 10) : 0;
    final filesOnly = args['files_only'] == true;
    final rawMax = args['max_results'];
    final maxResults = rawMax is num
        ? rawMax.toInt().clamp(1, 500)
        : defaultMaxResults;

    final rgFlags = <String>[
      if (filesOnly) '-l' else ...['--line-number', '--no-heading'],
      if (caseInsensitive) '-i',
      if (contextLines > 0 && !filesOnly) ...['-C', '$contextLines'],
      if (glob != null) ...['--glob', shQuote(glob)],
    ];
    final grepFlags = <String>[
      if (filesOnly) '-rl' else '-rn',
      if (caseInsensitive) '-i',
      if (contextLines > 0 && !filesOnly) ...['-C', '$contextLines'],
      if (glob != null) ...['--include', shQuote(glob)],
    ];

    // Discover rg or fall back to grep inside the runtime, then run the
    // search. Quoting via single quotes protects against shell injection
    // in [pattern], [glob], and [dir] — all are user-controlled.
    final p = shQuote(pattern);
    final d = shQuotePath(dir);
    final shellCmd =
        'if command -v rg >/dev/null 2>&1; then '
        'rg ${rgFlags.join(' ')} -- $p $d; '
        'else grep ${grepFlags.join(' ')} -- $p $d; fi';

    final result = await executor.runCapture(
      shellCmd,
      timeout: const Duration(seconds: AppConstants.grepTimeoutSeconds),
    );

    // The executor returns -1 on timeout (see CommandExecutor contract).
    if (result.exitCode == -1) {
      return ToolResult(
        success: false,
        content:
            'Error: grep timed out after ${AppConstants.grepTimeoutSeconds} seconds',
        summary: 'grep: timed out',
        metadata: {'pattern': pattern, 'path': dir, 'timed_out': true},
      );
    }

    final output = result.stdout;
    if (output.isEmpty) {
      return ToolResult(
        content: 'No matches found.',
        summary: 'grep "$pattern": 0 matches',
        metadata: {
          'pattern': pattern,
          'path': dir,
          'match_count': 0,
          'shown_count': 0,
          'truncated': false,
          'files_only': filesOnly,
          'glob': ?glob,
        },
      );
    }

    final lines = _splitLines(output);
    final totalCount = lines.length;
    final truncated = totalCount > maxResults;
    final shownCount = truncated ? maxResults : totalCount;
    final content = truncated
        ? '${lines.sublist(0, maxResults).join('\n')}\n'
              '… (+${totalCount - shownCount} more matches; narrow with glob or path)'
        : output;
    final unit = filesOnly
        ? (totalCount == 1 ? 'file' : 'files')
        : (totalCount == 1 ? 'match' : 'matches');
    final summary = truncated
        ? 'grep "$pattern": $shownCount/$totalCount $unit'
        : 'grep "$pattern": $totalCount $unit';

    return ToolResult(
      content: content,
      summary: summary,
      metadata: {
        'pattern': pattern,
        'path': dir,
        'match_count': totalCount,
        'shown_count': shownCount,
        'truncated': truncated,
        'files_only': filesOnly,
        'glob': ?glob,
      },
    );
  }
}

/// A tool that lists directory contents.
class ListDirectoryTool extends Tool {
  final Workspace workspace;

  ListDirectoryTool(this.workspace);

  @override
  String get name => 'list_directory';

  @override
  String get description => 'List the contents of a directory.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'path',
      type: 'string',
      description: 'Path to the directory.',
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final path = args['path'];
    if (path is! String || path.isEmpty) {
      return ToolResult(success: false, content: 'Error: no path provided');
    }
    if (!await workspace.isDirectory(path)) {
      return ToolResult(
        success: false,
        content: 'Error: directory not found: $path',
        metadata: {'path': path},
      );
    }
    final all = await workspace.list(path);
    final entries = all.take(AppConstants.globMaxEntries).toList();
    final buf = StringBuffer();
    for (final entry in entries) {
      final suffix = entry.isDirectory ? '/' : '';
      buf.writeln('${entry.path}$suffix');
    }
    final capped = entries.length == AppConstants.globMaxEntries;
    if (capped) {
      buf.writeln('(output capped at ${AppConstants.globMaxEntries} entries)');
    }
    return ToolResult(
      content: buf.toString(),
      summary:
          '$path: ${entries.length}'
          '${capped ? "+" : ""} '
          'entr${entries.length == 1 ? "y" : "ies"}',
      metadata: {'path': path, 'entry_count': entries.length, 'capped': capped},
    );
  }
}
