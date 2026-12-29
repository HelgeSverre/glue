/// Compact, in-place TUI renderer for all Glue tool calls and grouped bursts.
///
/// Renders each tool call as a single aligned row that updates live through
/// its lifecycle (`preparing` → `awaitingApproval` → `running` → `done`/`error`
/// /`denied`/`cancelled`), surfacing real per-tool metadata (`read_file`,
/// `list_directory`, `grep`, `edit_file` with inline unified diff, `write_file`,
/// `bash` with bounded stderr on error, `web_search`, `web_fetch`,
/// `web_browser`, `skill`, `spawn_*subagent*`, and `McpTool`).
library;

import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/rendering/block_renderer.dart';
import 'package:glue/src/rendering/tool_call_display.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue/src/web/web_diff.dart';

const int _kindWidth = 12;
const int _maxDiffPreviewLines = 10;
const int _maxErrorPreviewLines = 4;

/// Renders a single tool call row (plus optional inline diff or error excerpt).
String renderToolCallRow(
  ToolCallRenderState? state, {
  required int innerWidth,
  String indent = ' ',
  String spinnerChar = '⠙',
  DateTime? now,
}) {
  if (state == null) {
    return '$indent${'◌'.styled.fg256(240)} ${'tool'.padRight(_kindWidth).styled.fg256(252)} ${'???'.styled.fg256(240)}';
  }

  final (kind, rawArg, linkKind, linkTarget) = extractToolDisplay(state);
  final cleanArg = stripControlChars(rawArg)
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final (
    icon,
    meta,
    metaIsError,
    metaIsWarn,
    metaIsActive,
  ) = _formatPhaseAndMeta(
    state,
    spinnerChar: spinnerChar,
    now: now ?? DateTime.now(),
  );

  final kindLabel = kind.length > _kindWidth
      ? '${kind.substring(0, _kindWidth - 1)}…'
      : kind.padRight(_kindWidth);

  final prefixPlainLen = visibleLength(indent) + 2 + _kindWidth + 1;
  final metaVisLen = visibleLength(meta);
  final availArg = (innerWidth - prefixPlainLen - metaVisLen - 3).clamp(
    8,
    innerWidth,
  );
  final truncArg = ansiTruncate(cleanArg, availArg);
  final linkedArg = _applyLink(truncArg, linkKind, linkTarget);

  final styledKind = kindLabel.styled.fg256(252);
  final styledArg = state.phase == ToolCallPhase.preparing
      ? linkedArg.styled.fg256(240)
      : linkedArg.styled.fg256(245);
  final left = '$indent$icon $styledKind $styledArg';

  final right = meta.isEmpty
      ? ''
      : metaIsError
      ? meta.styled.fg256(203).toString()
      : metaIsWarn
      ? meta.styled.fg256(214).toString()
      : metaIsActive
      ? meta.styled.yellow.toString()
      : meta;

  final line = _justifyRow(left, right, innerWidth);
  final details = _renderDetailLines(
    state,
    innerWidth: innerWidth,
    detailIndent: '$indent    ',
  );
  if (details.isEmpty) return line;
  return '$line\n${details.join('\n')}';
}

/// Renders a consecutive run of tool calls tightly grouped (auto-collapse OFF).
String renderToolCallGroupBlock(
  List<ToolCallRenderState?> states, {
  required int innerWidth,
  String spinnerChar = '⠙',
  DateTime? now,
}) {
  if (states.isEmpty) return '';
  if (states.length == 1) {
    return renderToolCallRow(
      states.first,
      innerWidth: innerWidth,
      indent: ' ',
      spinnerChar: spinnerChar,
      now: now,
    );
  }

  final currentNow = now ?? DateTime.now();
  final inFlight = states.any(
    (s) =>
        s != null &&
        (s.phase == ToolCallPhase.preparing ||
            s.phase == ToolCallPhase.awaitingApproval ||
            s.phase == ToolCallPhase.running),
  );
  final failed = states
      .where(
        (s) =>
            s != null &&
            (s.phase == ToolCallPhase.error || s.resultSuccess == false),
      )
      .length;

  final String header;
  if (inFlight) {
    header =
        ' ${spinnerChar.styled.yellow} ${'${states.length} tool calls'.styled.fg256(245)} ${'(in flight…)'.styled.fg256(240)}';
  } else if (failed > 0) {
    header =
        ' ${'▾ ${states.length} tool calls'.styled.fg256(240)} ${'($failed failed)'.styled.fg256(203)}';
  } else {
    header = ' ${'▾ ${states.length} tool calls'.styled.fg256(240)}';
  }

  final rows = [
    header,
    for (final state in states)
      renderToolCallRow(
        state,
        innerWidth: innerWidth,
        indent: '  ',
        spinnerChar: spinnerChar,
        now: currentNow,
      ),
  ];
  return rows.join('\n');
}

// ---------------------------------------------------------------------------
// Phase icon & right-hand metadata formatting
// ---------------------------------------------------------------------------

(String icon, String meta, bool isError, bool isWarn, bool isActive)
_formatPhaseAndMeta(
  ToolCallRenderState state, {
  required String spinnerChar,
  required DateTime now,
}) {
  switch (state.phase) {
    case ToolCallPhase.preparing:
      return ('◌'.styled.fg256(240).toString(), '', false, false, false);
    case ToolCallPhase.awaitingApproval:
      return (
        '?'.styled.yellow.toString(),
        'awaiting approval',
        false,
        false,
        true,
      );
    case ToolCallPhase.running:
      final elapsed = state.startedAt != null
          ? now.difference(state.startedAt!)
          : null;
      final label = elapsed != null && elapsed.inMilliseconds >= 100
          ? 'running · ${_fmtDuration(elapsed)}'
          : 'running…';
      return (spinnerChar.styled.yellow.toString(), label, false, false, true);
    case ToolCallPhase.denied:
      return ('⊘'.styled.fg256(203).toString(), 'denied', true, false, false);
    case ToolCallPhase.cancelled:
      return (
        '–'.styled.fg256(240).toString(),
        'cancelled'.styled.fg256(240).toString(),
        false,
        false,
        false,
      );
    case ToolCallPhase.error:
      return _formatSettledMeta(state, ok: false);
    case ToolCallPhase.done:
      return _formatSettledMeta(state, ok: state.resultSuccess ?? true);
  }
}

(String icon, String meta, bool isError, bool isWarn, bool isActive)
_formatSettledMeta(ToolCallRenderState rawState, {required bool ok}) {
  final state = unwrapCallToolState(rawState);
  final icon = ok
      ? '✓'.styled.fg256(78).toString()
      : '✗'.styled.fg256(203).toString();
  final meta = state.resultMetadata;
  final dur = state.duration != null ? _fmtDuration(state.duration!) : null;

  // MCP auth failure gets a distinct amber nudge to run `/mcp auth`.
  if (!ok && meta['mcp.failure_reason'] == 'auth_expired') {
    return (icon, 'auth expired (/mcp auth)', false, true, false);
  }

  final parts = <String>[];
  switch (state.name) {
    case 'read_file':
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final totalLines = meta['line_count'] as int?;
        final startLine = meta['start_line'] as int?;
        final endLine = meta['end_line'] as int?;
        final bytes = meta['bytes'] as int?;
        if (totalLines != null &&
            startLine != null &&
            endLine != null &&
            startLine >= 1 &&
            endLine >= startLine &&
            (startLine > 1 || endLine < totalLines)) {
          final shown = endLine - startLine + 1;
          parts.add('$shown/$totalLines lines');
        } else if (totalLines != null) {
          parts.add('$totalLines ${totalLines == 1 ? 'line' : 'lines'}');
        }
        if (bytes != null) parts.add(_fmtBytes(bytes));
      }

    case 'list_directory':
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final count = meta['entry_count'] as int?;
        final capped = meta['capped'] == true;
        if (count != null) {
          parts.add(
            '$count${capped ? '+' : ''} ${count == 1 ? 'entry' : 'entries'}',
          );
        }
      }

    case 'glob':
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final count = meta['match_count'] as int?;
        final shown = meta['shown_count'] as int?;
        final truncated = meta['truncated'] == true;
        if (count != null) {
          if (truncated && shown != null && shown < count) {
            parts.add('$shown/$count files');
          } else {
            parts.add(
              '$count${truncated ? '+' : ''} ${count == 1 ? 'file' : 'files'}',
            );
          }
        }
      }

    case 'grep':
      if (meta['timed_out'] == true) {
        parts.add('timed out');
      } else if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final count = meta['match_count'] as int?;
        final shown = meta['shown_count'] as int?;
        final truncated = meta['truncated'] == true;
        final filesOnly =
            meta['files_only'] == true || state.args?['files_only'] == true;
        if (count != null) {
          final singular = filesOnly ? 'file' : 'match';
          final plural = filesOnly ? 'files' : 'matches';
          if (truncated && shown != null && shown < count) {
            parts.add('$shown/$count $plural');
          } else {
            parts.add(
              '$count${truncated ? '+' : ''} '
              '${count == 1 ? singular : plural}',
            );
          }
        }
      }

    case 'edit_file':
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else if (meta['is_new_file'] == true) {
        final newLines = meta['new_lines'] as int?;
        parts.add(newLines != null ? 'created · $newLines lines' : 'created');
      } else {
        final argsEdits = state.args?['edits'];
        final editCount =
            (meta['edit_count'] as int?) ??
            (argsEdits is List ? argsEdits.length : null);
        final replaceAll =
            meta['replace_all'] == true || state.args?['replace_all'] == true;
        final isMultiEdit =
            argsEdits is List ||
            (!replaceAll && editCount != null && editCount > 1);
        if (replaceAll) {
          parts.add(editCount != null ? 'all ($editCount)' : 'all');
        } else if (isMultiEdit && editCount != null) {
          parts.add('$editCount ${editCount == 1 ? 'edit' : 'edits'}');
        }
        final diffCounts = _diffCounts(meta);
        if (diffCounts != null) {
          final (adds, dels) = diffCounts;
          parts.add(
            '${'+$adds'.styled.fg256(78)} ${'-$dels'.styled.fg256(203)}',
          );
        } else if (meta['old_lines'] is int && meta['new_lines'] is int) {
          parts.add('${meta['old_lines']}→${meta['new_lines']} lines');
        }
      }

    case 'write_file':
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final isNew = meta['is_new_file'] == true;
        final lines = meta['line_count'] as int?;
        final bytes = meta['bytes'] as int?;
        if (isNew) {
          parts.add('created');
        } else {
          final diffCounts = _diffCounts(meta);
          if (diffCounts != null && (diffCounts.$1 > 0 || diffCounts.$2 > 0)) {
            parts.add(
              '${'+${diffCounts.$1}'.styled.fg256(78)} '
              '${'-${diffCounts.$2}'.styled.fg256(203)}',
            );
          }
        }
        if (lines != null) parts.add('$lines ${lines == 1 ? 'line' : 'lines'}');
        if (bytes != null) parts.add(_fmtBytes(bytes));
      }

    case 'bash':
      if (meta['timed_out'] == true) {
        final secs = meta['timeout_seconds'];
        parts.add(secs != null ? 'timed out (${secs}s)' : 'timed out');
      } else {
        final code = meta['exit_code'] as int?;
        if (code != null) {
          parts.add('exit $code');
        } else if (!ok) {
          parts.add('failed');
        }
        if (dur != null) parts.add(dur);
        final outBytes = meta['stdout_bytes'] as int?;
        if (ok && outBytes != null && outBytes > 0) {
          parts.add(_fmtBytes(outBytes));
        }
      }

    case 'web_search':
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final provider = meta['provider'] as String?;
        if (provider != null && provider.isNotEmpty) parts.add(provider);
        if (dur != null) parts.add(dur);
      }

    case 'web_fetch':
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final title = meta['title'] as String?;
        if (title != null && title.trim().isNotEmpty) {
          final clean = stripControlChars(title).trim();
          final cut = clean.length > 26 ? '${clean.substring(0, 25)}…' : clean;
          parts.add('"$cut"');
        }
        final bytes = meta['bytes'] as int?;
        if (bytes != null) parts.add(_fmtBytes(bytes));
        if (dur != null) parts.add(dur);
      }

    case 'web_browser':
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final imgBytes = meta['image_bytes'] as int?;
        if (imgBytes != null) {
          parts.add('PNG · ${_fmtBytes(imgBytes)}');
        }
        if (dur != null) {
          parts.add(dur);
        } else if (parts.isEmpty) {
          parts.add('done');
        }
      }

    case 'tool_search':
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final count = meta['match_count'] as int?;
        if (count != null) {
          parts.add('$count ${count == 1 ? 'match' : 'matches'}');
        }
      }

    case 'skill':
      if (!ok) {
        parts.add('not found');
      } else if (meta['skill_name'] != null) {
        parts.add('activated');
      } else if (meta['match_count'] is int) {
        final c = meta['match_count'] as int;
        parts.add('$c ${c == 1 ? 'match' : 'matches'}');
      } else if (meta['skill_count'] is int) {
        final c = meta['skill_count'] as int;
        parts.add('$c ${c == 1 ? 'skill' : 'skills'}');
      }

    case 'spawn_subagent':
      if (dur != null) parts.add(dur);

    case 'spawn_parallel_subagents':
      final count = meta['task_count'] as int?;
      if (count != null) parts.add('$count parallel');
      if (dur != null) parts.add(dur);

    default:
      if (!ok) {
        parts.add(_shortErrorReason(state.resultContent) ?? 'failed');
      } else {
        final content = state.resultContent;
        if ((meta.containsKey('mcp.server_id') ||
                meta.containsKey('mcp.server')) &&
            content != null &&
            content.isNotEmpty) {
          parts.add(_fmtBytes(content.length));
        } else if (state.resultSummary != null &&
            state.resultSummary!.isNotEmpty) {
          final s = stripControlChars(state.resultSummary!).trim();
          parts.add(s.length > 36 ? '${s.substring(0, 35)}…' : s);
        }
        if (dur != null) parts.add(dur);
      }
  }

  // Append duration for tools that don't include it above when slow (>250ms).
  if (dur != null &&
      !parts.contains(dur) &&
      state.duration != null &&
      state.duration!.inMilliseconds >= 250 &&
      state.name != 'bash') {
    parts.add(dur);
  }

  final styledParts = parts
      .map((p) => p.contains('\x1b[') ? p : p.styled.fg256(245).toString())
      .toList();
  final sep = ' · '.styled.fg256(240).toString();
  final joined = styledParts.join(sep);

  if (!ok) {
    final plain = parts.join(' · ');
    return (icon, plain, true, false, false);
  }
  return (icon, joined, false, false, false);
}

// ---------------------------------------------------------------------------
// Inline detail previews (unified diff for edit/write; bounded stderr on error)
// ---------------------------------------------------------------------------

List<String> _renderDetailLines(
  ToolCallRenderState rawState, {
  required int innerWidth,
  required String detailIndent,
}) {
  final state = unwrapCallToolState(rawState);
  final maxW = (innerWidth - visibleLength(detailIndent)).clamp(12, innerWidth);
  final ok = state.phase == ToolCallPhase.done && (state.resultSuccess ?? true);

  // 1. Inline unified diff preview for edit_file (and non-new write_file).
  if (ok && (state.name == 'edit_file' || state.name == 'write_file')) {
    final rawDiff = state.resultMetadata['diff'];
    final isNew = state.resultMetadata['is_new_file'] == true;
    if (rawDiff is Map && !isNew) {
      final oldText = rawDiff['old_text'] as String?;
      final newText = rawDiff['new_text'] as String?;
      if (oldText != null || newText != null) {
        final diffLines = computeUnifiedDiffLines(
          oldText: oldText ?? '',
          newText: newText ?? '',
          path: rawDiff['path'] as String?,
          contextLines: 1,
          maxLines: _maxDiffPreviewLines + 4,
        );
        if (diffLines.isNotEmpty) {
          final out = <String>[];
          final shown = diffLines.take(_maxDiffPreviewLines);
          for (final entry in shown) {
            final type = entry['t'] ?? 'ctx';
            final raw = stripControlChars(entry['s'] ?? '');
            final clipped = ansiTruncate(raw, maxW);
            final styled = switch (type) {
              'add' => clipped.styled.fg256(78).toString(),
              'del' => clipped.styled.fg256(203).toString(),
              'hunk' => clipped.styled.fg256(240).toString(),
              _ => clipped.styled.fg256(245).toString(),
            };
            out.add('$detailIndent$styled');
          }
          if (diffLines.length > _maxDiffPreviewLines) {
            final extra = diffLines.length - _maxDiffPreviewLines;
            out.add(
              '$detailIndent${'… (+$extra more diff ${extra == 1 ? 'line' : 'lines'})'.styled.fg256(240)}',
            );
          }
          return out;
        }
      }
    }
  }

  // 2. Bounded error / stderr excerpt whenever a tool fails.
  if (state.phase == ToolCallPhase.error || state.resultSuccess == false) {
    final content = state.resultContent;
    if (content == null || content.trim().isEmpty) return const [];
    final cleaned = stripControlChars(content)
        .split('\n')
        .map((l) => l.trimRight())
        .where((l) => l.trim().isNotEmpty && !l.startsWith('Exit code:'))
        .map((l) => l.startsWith('STDERR: ') ? l.substring(8) : l)
        .toList();
    if (cleaned.isEmpty) return const [];
    final shown = cleaned.take(_maxErrorPreviewLines);
    final out = <String>[
      for (final line in shown)
        '$detailIndent${ansiTruncate(line, maxW).styled.fg256(203)}',
    ];
    if (cleaned.length > _maxErrorPreviewLines) {
      final more = cleaned.length - _maxErrorPreviewLines;
      out.add(
        '$detailIndent${'… (+$more more ${more == 1 ? 'line' : 'lines'})'.styled.fg256(240)}',
      );
    }
    return out;
  }

  return const [];
}

(int adds, int dels)? _diffCounts(Map<String, dynamic> meta) {
  final rawDiff = meta['diff'];
  if (rawDiff is! Map) return null;
  final oldText = rawDiff['old_text'] as String?;
  final newText = rawDiff['new_text'] as String?;
  if (oldText == null && newText == null) return null;
  final lines = computeUnifiedDiffLines(
    oldText: oldText ?? '',
    newText: newText ?? '',
    contextLines: 0,
    maxLines: 400,
  );
  var adds = 0;
  var dels = 0;
  for (final l in lines) {
    if (l['t'] == 'add') adds++;
    if (l['t'] == 'del') dels++;
  }
  return (adds, dels);
}

String? _shortErrorReason(String? content) {
  if (content == null || content.trim().isEmpty) return null;
  final first = stripControlChars(content)
      .split('\n')
      .firstWhere((l) => l.trim().isNotEmpty, orElse: () => '')
      .trim();
  if (first.isEmpty) return null;
  final stripped = first.startsWith('Error: ') ? first.substring(7) : first;
  if (stripped.contains('file not found')) return 'file not found';
  if (stripped.contains('directory not found')) return 'dir not found';
  if (stripped.contains('old_string not found')) return 'match not found';
  if (stripped.contains('appears multiple times')) return 'ambiguous match';
  return stripped.length <= 28 ? stripped : '${stripped.substring(0, 27)}…';
}

String _applyLink(String display, ToolLinkKind kind, String? target) {
  if (target == null || target.isEmpty) return display;
  return switch (kind) {
    ToolLinkKind.file => osc8FileLink(target, display),
    ToolLinkKind.url => osc8Link(target, display),
    ToolLinkKind.none => display,
  };
}

String _justifyRow(String left, String right, int width) {
  if (right.isEmpty) return left;
  final lv = visibleLength(left);
  final rv = visibleLength(right);
  final gap = width - lv - rv;
  if (gap >= 2) return '$left${' ' * gap}$right';
  return '$left  $right';
}

String _fmtBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
  return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
}

String _fmtDuration(Duration d) {
  final ms = d.inMilliseconds;
  if (ms < 1000) return '${ms}ms';
  if (ms < 60000) return '${(ms / 1000).toStringAsFixed(1)}s';
  final mins = ms ~/ 60000;
  final secs = ((ms % 60000) / 1000).round();
  return '${mins}m${secs}s';
}
