import 'package:glue/src/rendering/ansi_utils.dart';
import 'package:glue/src/rendering/markdown_renderer.dart';
import 'package:glue/src/rendering/tool_call_renderer.dart';
import 'package:glue/src/terminal/styled.dart';

/// The lifecycle phase of a tool call, used to drive the status suffix
/// displayed next to the tool name in the terminal (e.g. "running…", "denied").
///
/// Semantics:
/// - [preparing]: model named the tool; arguments still streaming.
/// - [awaitingApproval]: user decision required before execution.
/// - [running]: Glue is actively executing the tool.
/// - [done]: tool completed successfully.
/// - [denied]: user or policy refused execution before it ran.
/// - [cancelled]: user cancelled while the tool was active (Ctrl+C or
///   `/cancel`). Distinct from [denied] (never ran) and [error] (ran but
///   failed on its own).
/// - [error]: tool ran but returned an error.
enum ToolCallPhase {
  preparing,
  awaitingApproval,
  running,
  done,
  denied,
  cancelled,
  error,
}

/// Snapshot of a tool call's display state, passed to [BlockRenderer.renderToolCallRef].
///
/// Keeps rendering concerns separate from the agent event model — the renderer
/// never needs to know about [AgentEvent] directly.
class ToolCallRenderState {
  final String name;
  final Map<String, dynamic>? args;
  final ToolCallPhase phase;
  final DateTime? startedAt;
  final Duration? duration;
  final bool? resultSuccess;
  final String? resultSummary;
  final String? resultContent;
  final Map<String, dynamic> resultMetadata;

  ToolCallRenderState({
    required this.name,
    this.args,
    required this.phase,
    this.startedAt,
    this.duration,
    this.resultSuccess,
    this.resultSummary,
    this.resultContent,
    this.resultMetadata = const {},
  });
}

/// Renders conversation blocks as styled terminal text.
///
/// A 1-character margin is reserved on each side so output never
/// renders flush against the terminal edges.
///
/// {@category Terminal & Rendering}
class BlockRenderer {
  /// Total terminal width.
  final int width;

  /// When `true`, emit progressive styled/colored underlines (`SGR 4:x` +
  /// `SGR 58:2`) for markdown links, error headers, and system error lines.
  final bool styledUnderlines;

  /// Usable content width (excluding 1-char left + right margin).
  int get _inner => (width - 2).clamp(1, width);

  /// Matches grep-style output: file:line:content
  static final _grepLinePattern = RegExp(r'^(\S+?):(\d+):');

  BlockRenderer(this.width, {this.styledUnderlines = false});

  /// Wrap a file path in an OSC 8 file:// hyperlink.
  String _linkPath(String path, [String? text]) {
    return osc8FileLink(path, text ?? path);
  }

  String _linkValue(String key, String raw, String display) {
    if (key == 'path') return _linkPath(raw, display);
    if (key == 'url') return osc8Link(raw, display);
    return display;
  }

  /// Render a user message block.
  String renderUser(String text) {
    final header = ' ${'❯ You'.styled.bold.brightWhite}';
    final body = wrapIndented(
      linkifyUrls(text),
      _inner,
      firstPrefix: '   ',
      nextPrefix: '   ',
    );
    return '$header\n$body';
  }

  /// Render an assistant message block.
  String renderAssistant(String text) {
    final header = ' ${'◆ Glue'.styled.bold.yellow}';
    final md = MarkdownRenderer(_inner - 2, styledUnderlines: styledUnderlines);
    final body = md.render(text);
    final indented = body.split('\n').map((l) => '   $l').join('\n');
    return '$header\n$indented';
  }

  /// Render a streaming reasoning / "thinking" block. Styled dim + italic
  /// so the user reads it as deliberative-aside, not as the final answer.
  /// `▸` differentiates from the assistant's `◆` and the user's `❯`.
  String renderThinking(String text) {
    final header = ' ${'▸ Thinking'.styled.dim.gray}';
    final md = MarkdownRenderer(_inner - 2, styledUnderlines: styledUnderlines);
    final body = md.render(text);
    final indented = body
        .split('\n')
        .map((l) => '   ${l.styled.dim.italic}')
        .join('\n');
    return '$header\n$indented';
  }

  /// Render a tool call block.
  String renderToolCall(String name, Map<String, dynamic>? args) {
    final header = ' ${'▶ Tool: $name'.styled.bold.yellow}';
    if (args == null || args.isEmpty) return header;
    final argsStr = args.entries
        .map((e) {
          final val = '${e.value}';
          final display = ansiTruncate(val, _inner - 6);
          final rendered = _linkValue(e.key, val, display);
          return '${e.key}: $rendered';
        })
        .join(', ');
    return '$header\n    ${argsStr.styled.gray}';
  }

  /// Renders a live, in-place tool call row with per-tool metadata, inline
  /// diffs for file edits, and bounded stderr excerpts on failure.
  String renderToolCallRef(
    ToolCallRenderState? state, {
    String spinnerChar = '⠙',
    DateTime? now,
  }) => renderToolCallRow(
    state,
    innerWidth: _inner,
    spinnerChar: spinnerChar,
    now: now,
  );

  /// Renders a consecutive run of tool calls tightly grouped without inter-row
  /// blank spacers (auto-collapse off: every row remains visible).
  String renderToolCallGroup(
    List<ToolCallRenderState?> states, {
    String spinnerChar = '⠙',
    DateTime? now,
  }) => renderToolCallGroupBlock(
    states,
    innerWidth: _inner,
    spinnerChar: spinnerChar,
    now: now,
  );

  /// Render a tool result block.
  ///
  /// [content] is untrusted — a tool can echo attacker-controlled bytes (a
  /// poisoned file via read_file, a fetched web page, an MCP tool result). Its
  /// terminal control bytes are stripped ([stripControlChars]) before any
  /// styling or linkification so injected escape sequences can't reach the
  /// terminal. `renderAssistant`/`renderThinking` get the same protection via
  /// [MarkdownRenderer.render].
  String renderToolResult(String content, {bool success = true}) {
    final icon = success ? '✓' : '✗';
    final headerText = '$icon Tool result';
    final header =
        ' ${success ? headerText.styled.bold.green : headerText.styled.bold.red}';
    final truncated = _truncateLines(
      stripControlChars(content),
      20,
      _inner - 2,
    );
    final lines = truncated.split('\n');
    final linked = lines.map((l) {
      final m = _grepLinePattern.firstMatch(l);
      if (m != null) {
        final path = m.group(1)!;
        final rest = l.substring(m.start + path.length);
        return linkifyUrls('${_linkPath(path)}$rest');
      }
      return linkifyUrls(l);
    });
    final indented = linked.map((l) => '    ${l.styled.gray}').join('\n');
    return '$header\n$indented';
  }

  /// Render an error block.
  String renderError(String message) {
    final header = styledUnderlines
        ? ' ${'✗ \x1b[4:3m\x1b[58:2::248:113:113mError\x1b[59m\x1b[4:0m'.styled.bold.red}'
        : ' ${'✗ Error'.styled.bold.red}';
    final body = wrapIndented(
      linkifyUrls(message),
      _inner,
      firstPrefix: '    ',
      nextPrefix: '    ',
    );
    // Apply red styling to each line
    final colored = body
        .split('\n')
        .map((l) => l.styled.red.toString())
        .join('\n');
    return '$header\n$colored';
  }

  /// Render a subagent activity entry (indented + muted slate to show hierarchy).
  String renderSubagent(String text) {
    final lines = linkifyUrls(text).split('\n');
    return lines.map((l) => '      ${l.styled.dim.fg256(245)}').join('\n');
  }

  /// Render a system / meta notice block.
  ///
  /// Lines prefixed with a semantic marker (`✓ `, `✗ `, `! `, `· `) receive
  /// structured glyph tinting and crisp visual hierarchy; plain messages stay
  /// calm gray. Styles each line separately so partial scrolling never drops
  /// styling.
  String renderSystem(String text) {
    if (text.isEmpty) return ' ${''.styled.gray}';
    final out = <String>[];
    for (final rawLine in text.split('\n')) {
      final trimmedLeft = rawLine.trimLeft();
      final indent = rawLine.substring(0, rawLine.length - trimmedLeft.length);
      if (_hasMetaPrefix(trimmedLeft)) {
        final glyph = trimmedLeft[0];
        final rest = trimmedLeft.substring(2);
        final styledGlyph = switch (glyph) {
          '✓' => glyph.styled.fg256(78).toString(),
          '✗' => glyph.styled.fg256(203).toString(),
          '!' => glyph.styled.fg256(214).toString(),
          _ => glyph.styled.fg256(240).toString(),
        };
        final String Function(String) bodyStyle;
        if (styledUnderlines && glyph == '✗') {
          bodyStyle = (String s) =>
              '\x1b[4:3m\x1b[58:2::248:113:113m${s.styled.fg256(245)}\x1b[59m\x1b[4:0m';
        } else if (indent.isEmpty && (glyph == '!' || glyph == '✓')) {
          bodyStyle = (String s) => s.styled.fg256(252).toString();
        } else {
          bodyStyle = (String s) => s.styled.fg256(245).toString();
        }
        final wrapped = wrapIndented(
          linkifyUrls(rest),
          (_inner - 1 - indent.length - 2).clamp(8, _inner),
        ).split('\n');
        for (var i = 0; i < wrapped.length; i++) {
          if (i == 0) {
            out.add(' $indent$styledGlyph ${bodyStyle(wrapped[i])}');
          } else {
            out.add(' $indent  ${wrapped[i].styled.fg256(240)}');
          }
        }
      } else {
        final wrapped = wrapIndented(linkifyUrls(rawLine), _inner - 1);
        for (final line in wrapped.split('\n')) {
          out.add(' ${line.styled.gray}');
        }
      }
    }
    return out.join('\n');
  }

  static bool _hasMetaPrefix(String s) =>
      s.length >= 2 &&
      s[1] == ' ' &&
      (s[0] == '✓' || s[0] == '✗' || s[0] == '!' || s[0] == '·');

  String renderBash(String command, String output, {int maxLines = 50}) {
    final boxWidth = _inner;
    final contentWidth = boxWidth - 4;

    final legend = ' $command ';
    final topFill = boxWidth - 2 - legend.length;
    final topBar = topFill > 0 ? '─' * topFill : '';
    final top =
        ' ${'┌─'.styled.gray}${legend.styled.bold}${'$topBar┐'.styled.gray}';

    final bottom = ' ${'└${'─' * (boxWidth - 2)}┘'.styled.gray}';

    final lines = output.isEmpty ? <String>[] : output.split('\n');
    final truncated = lines.length > maxLines;
    final visible = truncated ? lines.sublist(lines.length - maxLines) : lines;

    final contentLines = <String>[];
    if (truncated) {
      final notice = '… (${lines.length - maxLines} lines above)';
      final noticeDisplay = ansiTruncate(notice, contentWidth);
      contentLines.add(
        ' ${'│ $noticeDisplay${_bashPad(notice, contentWidth)} │'.styled.gray}',
      );
    }
    for (final line in visible) {
      final stripped = stripAnsi(line);
      final display = ansiTruncate(stripped, contentWidth);
      contentLines.add(
        ' ${'│'.styled.gray} $display${_bashPad(display, contentWidth)} ${'│'.styled.gray}',
      );
    }

    if (contentLines.isEmpty) {
      contentLines.add(
        ' ${'│'.styled.gray}${' ' * (boxWidth - 2)}${'│'.styled.gray}',
      );
    }

    return [top, ...contentLines, bottom].join('\n');
  }

  String _bashPad(String text, int width) {
    final vis = visibleLength(text);
    final pad = width - vis;
    return pad > 0 ? ' ' * pad : '';
  }

  String _truncateLines(String s, int maxLines, int maxWidth) {
    final lines = s.split('\n');
    final capped = lines.length > maxLines
        ? [
            ...lines.take(maxLines),
            '  … (${lines.length - maxLines} more lines)',
          ]
        : lines;
    return capped.map((l) => ansiTruncate(l, maxWidth)).join('\n');
  }
}
