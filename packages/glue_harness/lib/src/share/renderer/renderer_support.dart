import 'dart:convert';

import 'package:glue_harness/src/share/share_models.dart';
import 'package:markdown/markdown.dart' as md;

String shareToolDisplayName(ShareEntry entry) => entry.toolName ?? entry.text;

String shareOutlineLabel(ShareEntryKind kind) => switch (kind) {
  ShareEntryKind.user => 'You',
  ShareEntryKind.assistant => 'Glue',
  ShareEntryKind.toolCall => 'Tool call',
  ShareEntryKind.toolResult => 'Tool result',
  ShareEntryKind.subagentGroup => 'Subagent',
  ShareEntryKind.subagentMessage => 'Subagent message',
};

String prettyShareJson(Map<String, dynamic> value) =>
    const JsonEncoder.withIndent('  ').convert(value);

String escapeShareHtml(String value) =>
    const HtmlEscape(HtmlEscapeMode.element).convert(value);

String renderAssistantMarkdownHtml(String value) =>
    md.markdownToHtml(escapeShareHtml(value));

String formatShareImageBytes(int bytes) {
  if (bytes >= 1024 * 1024) {
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }
  if (bytes >= 1024) {
    final kb = bytes / 1024;
    return '${kb >= 10 ? kb.round() : kb.toStringAsFixed(1)} KB';
  }
  return '$bytes B';
}
