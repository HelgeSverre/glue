/// Projects the surface's block list into a laid-out transcript.
///
/// The render loop used to inline a switch over [EntryKind] that decided both
/// how each block renders *and* which rows are clickable. That made "what does
/// a new entry kind look like" a question you answered in the middle of a
/// 300-line paint method, and it could not be tested without a terminal.
///
/// This module owns exactly that decision, plus the streaming sentinels that
/// sit above the tail of the conversation. It writes into a
/// [TranscriptModel] and knows nothing about layout, panels or input.
library;

import 'package:glue/src/app/transcript_model.dart';
import 'package:glue/src/app/transcript_selection.dart';
import 'package:glue/src/conversation/entry.dart';
import 'package:glue/src/rendering/block_renderer.dart';
import 'package:glue/src/terminal/styled.dart';
import 'package:glue_core/glue_core.dart';

/// Resolves the render state for a `toolCallRef` block, whose [block.text]
/// is the tool-call id. Returns `null` when the call is unknown (e.g. after a
/// evicted tool state), which renders as a bare reference.
typedef ToolCallRenderStateResolver = ToolCallRenderState? Function(
  ToolCallId callId,
);

/// Appends [blocks] to [transcript], then any in-flight streaming text.
///
/// Call inside a [TranscriptModel.beginFrame]/[TranscriptModel.endFrame]
/// pair. Subagent-group blocks carry their group as the row tag so a click
/// can fold them; every other block carries no tag.
void projectTranscript({
  required TranscriptModel transcript,
  required List<ConversationEntry> blocks,
  required BlockRenderer renderer,
  required ToolCallRenderStateResolver resolveToolCallState,
  required String streamingText,
  required String streamingThinking,
  int bashMaxLines = 50,
  String spinnerChar = '⠙',
}) {
  var i = 0;
  while (i < blocks.length) {
    final block = blocks[i];
    if (block.kind == EntryKind.toolCallRef) {
      final states = <ToolCallRenderState?>[];
      final groupStart = i;
      while (i < blocks.length && blocks[i].kind == EntryKind.toolCallRef) {
        states.add(resolveToolCallState(ToolCallId(blocks[i].text)));
        i++;
      }
      transcript.addBlock(
        blockId: blocks[groupStart].id,
        renderedAnsi: renderer.renderToolCallGroup(
          states,
          spinnerChar: spinnerChar,
        ),
      );
      continue;
    }

    if (block.kind == EntryKind.inlineImage) {
      final caption = '   ${'· ${block.text}'.styled.dim}';
      transcript.addUnselectableRows([caption, ...?block.preRenderedLines]);
      transcript.addSpacer();
      i++;
      continue;
    }

    transcript.addBlock(
      blockId: block.id,
      renderedAnsi: _renderBlock(
        block,
        renderer: renderer,
        resolveToolCallState: resolveToolCallState,
        bashMaxLines: bashMaxLines,
        spinnerChar: spinnerChar,
      ),
      tag: block.kind == EntryKind.subagentGroup ? block.group : null,
    );
    i++;
  }

  // Streamed reasoning renders above the (still-empty) assistant text — when
  // both buffers are non-empty (Anthropic interleaves them in edge cases) the
  // user sees thinking "above" the conclusion.
  if (streamingThinking.isNotEmpty) {
    transcript.addBlock(
      blockId: kStreamingThinkingId,
      renderedAnsi: renderer.renderThinking(streamingThinking),
    );
  }

  if (streamingText.isNotEmpty) {
    transcript.addBlock(
      blockId: kStreamingAssistantId,
      renderedAnsi: renderer.renderAssistant(streamingText),
    );
  }
}

String _renderBlock(
  ConversationEntry block, {
  required BlockRenderer renderer,
  required ToolCallRenderStateResolver resolveToolCallState,
  required int bashMaxLines,
  required String spinnerChar,
}) {
  return switch (block.kind) {
    EntryKind.user => renderer.renderUser(block.text),
    EntryKind.assistant => renderer.renderAssistant(block.text),
    EntryKind.thinking => renderer.renderThinking(block.text),
    EntryKind.toolCall => renderer.renderToolCall(block.text, block.args),
    EntryKind.toolCallRef => renderer.renderToolCallRef(
      resolveToolCallState(ToolCallId(block.text)),
      spinnerChar: spinnerChar,
    ),
    EntryKind.toolResult => renderer.renderToolResult(block.text),
    EntryKind.error => renderer.renderError(block.text),
    EntryKind.subagent => renderer.renderSubagent(block.text),
    EntryKind.subagentGroup => renderer.renderSubagent(
      block.group!.expanded
          ? '${block.group!.summary}\n'
                '${block.group!.entries.map((e) => e.render(expanded: true)).join('\n')}'
          : block.group!.summary,
    ),
    EntryKind.system => renderer.renderSystem(block.text),
    EntryKind.bash => renderer.renderBash(
      block.expandedText ?? 'shell',
      block.text,
      maxLines: bashMaxLines,
    ),
    EntryKind.inlineImage => [
      '   ${'· ${block.text}'.styled.dim}',
      ...?block.preRenderedLines,
    ].join('\n'),
  };
}
