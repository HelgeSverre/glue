part of 'tools.dart';

/// A read-only file-finder tool that recursively walks [Workspace.list] and
/// matches relative file paths against a glob pattern.
class GlobTool extends Tool {
  static const int defaultMaxResults = 100;
  static const int _maxVisitedDirs = 50000;

  /// Noisy build/VCS directories skipped unless explicitly mentioned in the
  /// pattern or base path.
  static const Set<String> defaultIgnoredDirs = {
    '.git',
    '.dart_tool',
    'node_modules',
    'build',
    '.next',
    'target',
    '__pycache__',
  };

  final Workspace workspace;

  GlobTool(this.workspace);

  @override
  String get name => 'glob';

  @override
  ToolTrust get trust => ToolTrust.safe;

  @override
  String get description =>
      'Find files matching a glob pattern (supports **, *, ?, and {a,b} '
      'alternation). Skips .git, .dart_tool, node_modules, build, .next, '
      'target, and __pycache__ unless explicitly referenced.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'pattern',
      type: 'string',
      description:
          'Glob pattern to match relative file paths (e.g. "**/*.dart", '
          '"src/**/test_*.dart", "*.md").',
    ),
    ToolParameter(
      name: 'path',
      type: 'string',
      description: 'Optional base directory to search in (defaults to ".").',
      required: false,
    ),
    ToolParameter(
      name: 'max_results',
      type: 'integer',
      description:
          'Maximum matching files to return (default $defaultMaxResults, max 500).',
      required: false,
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final pattern = args['pattern'];
    if (pattern is! String || pattern.trim().isEmpty) {
      return ToolResult(success: false, content: 'Error: no pattern provided');
    }
    final rawPath = args['path'];
    final baseDir = _cleanBaseDir(rawPath is String ? rawPath : '.');
    final rawMax = args['max_results'];
    final maxResults = rawMax is num
        ? rawMax.toInt().clamp(1, 500)
        : defaultMaxResults;

    if (!await workspace.isDirectory(baseDir)) {
      return ToolResult(
        success: false,
        content: 'Error: directory not found: $baseDir',
        metadata: {'pattern': pattern, 'path': baseDir},
      );
    }

    final regex = _compileGlobPattern(pattern);
    final mentioned = _extractMentionedSegments(pattern, baseDir);
    final isDotBase = baseDir == '.';
    final matches = <String>[];
    final visited = <String>{baseDir};
    final queue = Queue<(String dirPath, String relPrefix)>()
      ..add((baseDir, ''));

    while (queue.isNotEmpty && visited.length <= _maxVisitedDirs) {
      final (dirPath, relPrefix) = queue.removeFirst();
      List<WorkspaceEntry> entries;
      try {
        entries = await workspace.list(dirPath);
      } catch (_) {
        // Skip unreadable or vanished subdirectories rather than aborting.
        continue;
      }
      for (final entry in entries) {
        final base = _entryBasename(entry.path);
        if (base.isEmpty || base == '.' || base == '..') continue;
        final relPath = relPrefix.isEmpty ? base : '$relPrefix/$base';
        if (entry.isDirectory) {
          if (defaultIgnoredDirs.contains(base) && !mentioned.contains(base)) {
            continue;
          }
          if (visited.add(entry.path)) {
            queue.add((entry.path, relPath));
          }
        } else if (regex.hasMatch(relPath)) {
          matches.add(isDotBase ? relPath : entry.path);
        }
      }
    }

    matches.sort();
    final totalCount = matches.length;
    if (totalCount == 0) {
      return ToolResult(
        content: 'No files matched "$pattern" in $baseDir.',
        summary: 'glob "$pattern": 0 files',
        metadata: {
          'pattern': pattern,
          'path': baseDir,
          'match_count': 0,
          'shown_count': 0,
          'truncated': false,
        },
      );
    }

    final truncated = totalCount > maxResults;
    final shown = truncated ? matches.sublist(0, maxResults) : matches;
    final buf = StringBuffer(shown.join('\n'));
    if (truncated) {
      buf.write(
        '\n… (+${totalCount - shown.length} more files; narrow with pattern or path)',
      );
    }
    final summary = truncated
        ? 'glob "$pattern": ${shown.length}/$totalCount files'
        : 'glob "$pattern": $totalCount ${totalCount == 1 ? 'file' : 'files'}';

    return ToolResult(
      content: buf.toString(),
      summary: summary,
      metadata: {
        'pattern': pattern,
        'path': baseDir,
        'match_count': totalCount,
        'shown_count': shown.length,
        'truncated': truncated,
      },
    );
  }
}

const Set<String> _globRegexMetaChars = {
  '.',
  '+',
  '^',
  r'$',
  '(',
  ')',
  '[',
  ']',
  '|',
  r'\',
  '}',
};

RegExp _compileGlobPattern(String pattern) {
  var normalized = pattern.trim().replaceAll('\\', '/');
  while (normalized.startsWith('./')) {
    normalized = normalized.substring(2);
  }
  final body = _compileGlobBody(normalized, 0, normalized.length);
  return RegExp('^$body\$');
}

Set<String> _extractMentionedSegments(String pattern, String basePath) {
  final tokens = <String>{};
  for (final input in [pattern, basePath]) {
    for (final part in input.split(RegExp(r'[/\\{},]'))) {
      final trimmed = part.trim();
      if (trimmed.isNotEmpty) tokens.add(trimmed);
    }
  }
  return tokens;
}

String _compileGlobBody(String s, int start, int end) {
  final buf = StringBuffer();
  var i = start;
  while (i < end) {
    final ch = s[i];
    if (ch == '*') {
      if (i + 1 < end && s[i + 1] == '*') {
        var j = i + 2;
        while (j < end && s[j] == '*') {
          j++;
        }
        if (j < end && s[j] == '/') {
          // `**/` matches zero or more directory segments.
          buf.write('(?:.*/)?');
          i = j + 1;
        } else {
          // `**` matches across any number of characters including `/`.
          buf.write('.*');
          i = j;
        }
      } else {
        buf.write('[^/]*');
        i++;
      }
    } else if (ch == '?') {
      buf.write('[^/]');
      i++;
    } else if (ch == '{') {
      final close = _findMatchingBrace(s, i, end);
      if (close != -1) {
        final alts = _splitBraceAlternatives(s, i + 1, close);
        if (alts.length > 1) {
          buf.write('(?:');
          for (var a = 0; a < alts.length; a++) {
            if (a > 0) buf.write('|');
            final (altStart, altEnd) = alts[a];
            buf.write(_compileGlobBody(s, altStart, altEnd));
          }
          buf.write(')');
          i = close + 1;
          continue;
        }
      }
      buf.write(r'\{');
      i++;
    } else if (_globRegexMetaChars.contains(ch)) {
      buf.write('\\$ch');
      i++;
    } else {
      buf.write(ch);
      i++;
    }
  }
  return buf.toString();
}

int _findMatchingBrace(String s, int openIndex, int end) {
  var depth = 1;
  for (var i = openIndex + 1; i < end; i++) {
    final ch = s[i];
    if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
      if (depth == 0) return i;
    }
  }
  return -1;
}

List<(int, int)> _splitBraceAlternatives(String s, int start, int end) {
  final result = <(int, int)>[];
  var depth = 0;
  var segStart = start;
  for (var i = start; i < end; i++) {
    final ch = s[i];
    if (ch == '{') {
      depth++;
    } else if (ch == '}') {
      depth--;
    } else if (ch == ',' && depth == 0) {
      result.add((segStart, i));
      segStart = i + 1;
    }
  }
  result.add((segStart, end));
  return result;
}

String _cleanBaseDir(String raw) {
  var d = raw.trim();
  if (d.isEmpty) return '.';
  while (d.length > 1 && (d.endsWith('/') || d.endsWith('\\'))) {
    d = d.substring(0, d.length - 1);
  }
  return d.isEmpty ? '.' : d;
}

String _entryBasename(String path) {
  var p = path.replaceAll('\\', '/');
  while (p.length > 1 && p.endsWith('/')) {
    p = p.substring(0, p.length - 1);
  }
  final idx = p.lastIndexOf('/');
  return idx == -1 ? p : p.substring(idx + 1);
}
