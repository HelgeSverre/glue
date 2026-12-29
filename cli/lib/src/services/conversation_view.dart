import 'package:glue_harness/glue_harness.dart';

import 'package:glue/src/conversation/entry.dart';

/// Read/write surface over the on-screen conversation transcript.
///
/// App owns the underlying storage (`_blocks` list, `_streamingText`,
/// `_streamingThinking`, the terminal). The view holds references and
/// callbacks so commands and other consumers can interact with the transcript
/// without reaching into App.
class ConversationView {
  ConversationView({
    required this._blocks,
    required this._subagentGroups,
    required this._streamingTextGetter,
    required this._render,
    required this._resetStreamingText,
    required this._clearScreen,
    required this._resetScrollOffset,
    required this._clearToolUi,
    required this._clearSubagentGroups,
    this._replayImageEntries,
  });

  final List<ConversationEntry> _blocks;
  final Map<String, SubagentGroup> _subagentGroups;
  final String Function() _streamingTextGetter;
  final void Function() _render;
  final void Function() _resetStreamingText;
  final void Function() _clearScreen;
  final void Function() _resetScrollOffset;
  final void Function() _clearToolUi;
  final void Function() _clearSubagentGroups;
  final List<ConversationEntry> Function(
    String sessionDir,
    List<SessionImageAttachment> images,
  )?
  _replayImageEntries;

  /// Read-only iterable of currently rendered transcript entries.
  Iterable<ConversationEntry> get entries => List.unmodifiable(_blocks);

  /// In-flight streaming assistant text (empty when no stream is active).
  String get streamingText => _streamingTextGetter();

  /// Returns the most recent assistant text the user can see, including the
  /// in-flight streaming response if any. Returns null if no assistant
  /// content has appeared yet.
  String? lastAssistantText({bool includeStreaming = true}) {
    if (includeStreaming) {
      final partial = _streamingTextGetter();
      if (partial.isNotEmpty) return partial;
    }
    for (var i = _blocks.length - 1; i >= 0; i--) {
      final entry = _blocks[i];
      if (entry.kind == EntryKind.assistant && entry.text.isNotEmpty) {
        return entry.text;
      }
    }
    return null;
  }

  /// Adds a system message and re-renders.
  void notify(String message) {
    _blocks.add(ConversationEntry.system(message));
    _render();
  }

  /// Trigger a re-render without mutating the transcript. Used by panels
  /// that want to refresh their display while polling external state
  /// (e.g., the `/provider add` device-code flow's countdown).
  void render() => _render();

  /// Append an entry to the rendered transcript and re-render. Used when a
  /// command needs to inject something other than a system message
  /// (e.g., tool calls / tool results from skill activation).
  void addEntry(ConversationEntry entry) {
    _blocks.add(entry);
    _render();
  }

  /// Clears the transcript: blocks, in-flight streaming text, screen state.
  /// Used by `/clear`.
  void clear() {
    _blocks.clear();
    _resetStreamingText();
    _resetScrollOffset();
    _clearScreen();
    _render();
  }

  /// Reset all transcript-shape state in preparation for a session replay
  /// (resume or fork). Unlike [clear], this does *not* touch the terminal
  /// screen — the caller will repaint via [appendReplayEntries] and other
  /// notifications. No render is issued.
  void resetForReplay() {
    _blocks.clear();
    _resetStreamingText();
    _resetScrollOffset();
    _clearToolUi();
    _clearSubagentGroups();
  }

  /// Materialise a session's replay log into the rendered transcript.
  /// Reconstructs subagent groups on the fly: spawn opens a group keyed by
  /// `subagent_id`; subsequent events append to that group; completion just
  /// marks it done. Activity without a matching open group is skipped to
  /// avoid silent shape drift.
  void appendReplayEntries(
    List<NormalizedSessionEvent> entries, {
    String? sessionDir,
  }) {
    final openGroups = <String, SubagentGroup>{};

    for (final entry in entries) {
      switch (entry.kind) {
        case NormalizedSessionEventKind.user:
          final text = entry.visibleText.isNotEmpty
              ? entry.visibleText
              : entry.images
                    .map((i) => '[attached image: ${i.name}]')
                    .join(' ');
          _blocks.add(ConversationEntry.user(text));
          if (entry.images.isNotEmpty) {
            final inline = (sessionDir != null && _replayImageEntries != null)
                ? _replayImageEntries(sessionDir, entry.images)
                : const <ConversationEntry>[];
            if (inline.isNotEmpty) {
              _blocks.addAll(inline);
            } else if (entry.visibleText.isNotEmpty) {
              for (final img in entry.images) {
                final details = <String>[
                  if (img.bytes != null) formatShareImageBytes(img.bytes!),
                  if (img.width != null && img.height != null)
                    '${img.width}×${img.height}',
                ];
                final meta = details.isEmpty ? '' : ' (${details.join(' · ')})';
                _blocks.add(
                  ConversationEntry.system(
                    '· Attached image: ${img.name}$meta',
                  ),
                );
              }
            }
          }
        case NormalizedSessionEventKind.assistant:
          _blocks.add(ConversationEntry.assistant(entry.visibleText));
        case NormalizedSessionEventKind.toolCall:
          _blocks.add(
            ConversationEntry.toolCall(
              entry.toolName ?? entry.text,
              entry.toolArguments ?? const <String, dynamic>{},
            ),
          );
        case NormalizedSessionEventKind.toolResult:
          _blocks.add(ConversationEntry.toolResult(entry.visibleText));

        case NormalizedSessionEventKind.compaction:
          final rec = entry.compactionRecord;
          final detail = rec != null
              ? 'Compacted context (~${rec.tokensBefore} → '
                    '~${rec.tokensAfter} tokens).'
              : 'Compacted earlier conversation context.';
          _blocks.add(ConversationEntry.system(detail));

        case NormalizedSessionEventKind.subagentSpawned:
          final id = entry.subagentId!;
          final group = SubagentGroup(
            task: entry.text,
            index: entry.subagentIndex,
            total: entry.subagentTotal,
          );
          openGroups[id] = group;
          _subagentGroups['${entry.text}:${entry.subagentIndex ?? 0}'] = group;
          _blocks.add(ConversationEntry.subagentGroup(group));

        case NormalizedSessionEventKind.subagentEvent:
          final id = entry.subagentId;
          final group = id == null ? null : openGroups[id];
          if (group == null) continue;
          final inner = entry.subagentInner;
          if (inner == null) continue;
          final prefix = group.index != null
              ? '↳ [${group.index! + 1}/${group.total}]'
              : '↳';
          switch (inner.kind) {
            case NormalizedSessionEventKind.toolCall:
              final argsPreview =
                  (inner.toolArguments ?? const <String, dynamic>{}).entries
                      .take(2)
                      .map((e) => '${e.key}: ${e.value}')
                      .join(', ');
              group.entries.add(
                SubagentEntry(
                  '$prefix ▶ ${inner.toolName ?? inner.text}  $argsPreview',
                ),
              );
            case NormalizedSessionEventKind.toolResult:
              final display = inner.visibleText.length > 80
                  ? '${inner.visibleText.substring(0, 80)}…'
                  : inner.visibleText;
              group.entries.add(
                SubagentEntry(
                  '$prefix ✓ ${display.replaceAll('\n', ' ')}',
                  rawContent: inner.text.length > 80 ? inner.text : null,
                ),
              );
            default:
              final display = inner.visibleText.length > 80
                  ? '${inner.visibleText.substring(0, 80)}…'
                  : inner.visibleText;
              group.entries.add(
                SubagentEntry('$prefix · ${display.replaceAll('\n', ' ')}'),
              );
          }

        case NormalizedSessionEventKind.subagentCompleted:
          final id = entry.subagentId;
          final group = id == null ? null : openGroups.remove(id);
          if (group == null) continue;
          group.done = true;
          if (entry.subagentError != null) {
            final prefix = group.index != null
                ? '↳ [${group.index! + 1}/${group.total}]'
                : '↳';
            group.entries.add(
              SubagentEntry('$prefix ✗ Error: ${entry.subagentError}'),
            );
          }
      }
    }

    _render();
  }
}
