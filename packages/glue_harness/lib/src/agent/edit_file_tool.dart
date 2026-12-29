part of 'tools.dart';

/// A tool that edits files by replacing exact string matches, optionally across
/// all occurrences or as an atomic multi-edit batch.
class EditFileTool extends Tool {
  final Workspace workspace;

  EditFileTool(this.workspace);

  @override
  String get name => 'edit_file';

  @override
  ToolTrust get trust => ToolTrust.fileEdit;

  @override
  String get description =>
      'Edit a file by replacing an exact match of old_string with new_string, '
      'or apply multiple non-overlapping replacements atomically via edits[]. '
      'In single-edit mode, old_string must be unique unless replace_all is '
      'true; an empty old_string creates the file with new_string.';

  @override
  List<ToolParameter> get parameters => const [
    ToolParameter(
      name: 'path',
      type: 'string',
      description: 'Absolute or relative path to the file.',
    ),
    ToolParameter(
      name: 'old_string',
      type: 'string',
      description:
          'Exact text to find (multi-line supported). Must be unique unless '
          'replace_all is true. Empty string creates a new file.',
      required: false,
    ),
    ToolParameter(
      name: 'new_string',
      type: 'string',
      description:
          'Replacement text (multi-line supported). Empty string deletes the '
          'matched text.',
      required: false,
    ),
    ToolParameter(
      name: 'replace_all',
      type: 'boolean',
      description:
          'When true, replace every occurrence of old_string with new_string.',
      required: false,
    ),
    ToolParameter(
      name: 'edits',
      type: 'array',
      description:
          'Atomic batch of {old_string, new_string} replacements validated '
          'against the original file before writing anything.',
      required: false,
      items: {
        'type': 'object',
        'properties': {
          'old_string': {'type': 'string'},
          'new_string': {'type': 'string'},
        },
        'required': ['old_string', 'new_string'],
      },
    ),
  ];

  @override
  Future<ToolResult> execute(Map<String, dynamic> args) async {
    final path = args['path'];
    if (path is! String || path.isEmpty) {
      return ToolResult(success: false, content: 'Error: no path provided');
    }

    if (args.containsKey('edits') && args['edits'] != null) {
      return _executeMultiEdit(path, args);
    }

    final oldString = args['old_string'] as String? ?? '';
    final newString = args['new_string'] as String? ?? '';
    final replaceAll = args['replace_all'] == true;

    if (oldString.isEmpty) {
      await workspace.writeFileAsString(path, newString);
      final newLines = _countLines(newString);
      return ToolResult(
        content: 'Created $path (${newString.length} bytes)',
        summary: 'Created $path ($newLines lines)',
        metadata: {
          'path': path,
          'bytes': newString.length,
          'old_lines': 0,
          'new_lines': newLines,
          'is_new_file': true,
          'diff': _diffMetadata(path: path, oldText: '', newText: newString),
        },
      );
    }

    if (!await workspace.exists(path)) {
      return ToolResult(
        success: false,
        content: 'Error: file not found: $path',
        metadata: {'path': path},
      );
    }

    final content = await workspace.readFileAsString(path);
    final firstIndex = content.indexOf(oldString);
    if (firstIndex == -1) {
      return ToolResult(
        success: false,
        content:
            'Error: old_string not found in $path. '
            'Make sure it matches the file content exactly, '
            'including whitespace and indentation.',
        metadata: {'path': path},
      );
    }

    if (replaceAll) {
      var count = 0;
      var pos = 0;
      while (true) {
        final idx = content.indexOf(oldString, pos);
        if (idx == -1) break;
        count++;
        pos = idx + oldString.length;
      }
      final newContent = content.replaceAll(oldString, newString);
      await workspace.writeFileAsString(path, newContent);
      final oldLines = _countLines(oldString) * count;
      final newLines = _countLines(newString) * count;
      return ToolResult(
        content:
            'Applied edit to $path: replaced $count occurrence(s) '
            '($oldLines line(s) with $newLines line(s))',
        summary: 'Edited $path ($count replacements)',
        metadata: {
          'path': path,
          'old_lines': oldLines,
          'new_lines': newLines,
          'edit_count': count,
          'replace_all': true,
          'is_new_file': false,
          'diff': _diffMetadata(
            path: path,
            oldText: content,
            newText: newContent,
          ),
        },
      );
    }

    final lastIndex = content.lastIndexOf(oldString);
    if (firstIndex != lastIndex) {
      return ToolResult(
        success: false,
        content:
            'Error: old_string appears multiple times in $path. '
            'Include more surrounding context lines to make the match unique, '
            'or pass replace_all: true.',
        metadata: {'path': path},
      );
    }

    final newContent =
        content.substring(0, firstIndex) +
        newString +
        content.substring(firstIndex + oldString.length);
    await workspace.writeFileAsString(path, newContent);

    final oldLines = _countLines(oldString);
    final newLines = _countLines(newString);
    return ToolResult(
      content:
          'Applied edit to $path: replaced $oldLines line(s) with $newLines line(s)',
      summary: 'Edited $path ($oldLines→$newLines lines)',
      metadata: {
        'path': path,
        'old_lines': oldLines,
        'new_lines': newLines,
        'edit_count': 1,
        'is_new_file': false,
        'diff': _diffMetadata(
          path: path,
          oldText: content,
          newText: newContent,
        ),
      },
    );
  }

  Future<ToolResult> _executeMultiEdit(
    String path,
    Map<String, dynamic> args,
  ) async {
    final rawEdits = args['edits'];
    if (rawEdits is! List) {
      return ToolResult(
        success: false,
        content:
            'Error: edits must be a list of {old_string, new_string} objects',
        metadata: {'path': path},
      );
    }
    if (rawEdits.isEmpty) {
      return ToolResult(
        success: false,
        content: 'Error: edits must not be empty',
        metadata: {'path': path},
      );
    }
    final singleOld = args['old_string'];
    if (singleOld is String && singleOld.isNotEmpty) {
      return ToolResult(
        success: false,
        content:
            'Error: provide either old_string/new_string or edits, not both',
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

    final content = await workspace.readFileAsString(path);
    final errors = <String>[];
    final spans = <_EditSpan>[];

    for (var i = 0; i < rawEdits.length; i++) {
      final entry = rawEdits[i];
      if (entry is! Map) {
        errors.add(
          'edits[$i]: must be an object with old_string and new_string',
        );
        continue;
      }
      final oldStr = entry['old_string'];
      final newStr = entry['new_string'];
      if (oldStr is! String) {
        errors.add('edits[$i]: missing or non-string old_string');
        continue;
      }
      if (newStr is! String) {
        errors.add('edits[$i]: missing or non-string new_string');
        continue;
      }
      if (oldStr.isEmpty) {
        errors.add('edits[$i]: old_string must not be empty');
        continue;
      }
      final first = content.indexOf(oldStr);
      if (first == -1) {
        errors.add('edits[$i]: old_string not found in $path');
        continue;
      }
      final last = content.lastIndexOf(oldStr);
      if (first != last) {
        errors.add(
          'edits[$i]: old_string appears multiple times in $path '
          '(include more context)',
        );
        continue;
      }
      spans.add(
        _EditSpan(
          index: i,
          start: first,
          end: first + oldStr.length,
          oldString: oldStr,
          newString: newStr,
        ),
      );
    }

    // Check for overlapping spans against the original pre-edit offsets.
    if (spans.length > 1) {
      final sorted = List<_EditSpan>.from(spans)
        ..sort((a, b) {
          final cmp = a.start.compareTo(b.start);
          return cmp != 0 ? cmp : a.index.compareTo(b.index);
        });
      var active = sorted.first;
      for (var i = 1; i < sorted.length; i++) {
        final cur = sorted[i];
        if (cur.start < active.end) {
          errors.add(
            'edits[${cur.index}]: overlaps with edits[${active.index}]',
          );
          if (cur.end > active.end) active = cur;
        } else {
          active = cur;
        }
      }
    }

    if (errors.isNotEmpty) {
      return ToolResult(
        success: false,
        content:
            'Error: ${errors.length} edit(s) failed in $path '
            '(no changes written):\n${errors.map((e) => '- $e').join('\n')}',
        metadata: {'path': path, 'failed_count': errors.length},
      );
    }

    // Apply in descending offset order so earlier offsets stay intact.
    spans.sort((a, b) => b.start.compareTo(a.start));
    var newContent = content;
    var oldLines = 0;
    var newLines = 0;
    for (final span in spans) {
      newContent =
          newContent.substring(0, span.start) +
          span.newString +
          newContent.substring(span.end);
      oldLines += _countLines(span.oldString);
      newLines += _countLines(span.newString);
    }

    await workspace.writeFileAsString(path, newContent);
    final count = spans.length;
    return ToolResult(
      content:
          'Applied $count edit${count == 1 ? '' : 's'} to $path: '
          'replaced $oldLines line(s) with $newLines line(s)',
      summary: 'Edited $path ($count ${count == 1 ? 'edit' : 'edits'})',
      metadata: {
        'path': path,
        'old_lines': oldLines,
        'new_lines': newLines,
        'edit_count': count,
        'is_new_file': false,
        'diff': _diffMetadata(
          path: path,
          oldText: content,
          newText: newContent,
        ),
      },
    );
  }
}

class _EditSpan {
  final int index;
  final int start;
  final int end;
  final String oldString;
  final String newString;

  const _EditSpan({
    required this.index,
    required this.start,
    required this.end,
    required this.oldString,
    required this.newString,
  });
}
