import 'package:glue/src/app/frame_painter.dart';
import 'package:glue/src/app/transcript_model.dart';
import 'package:glue/src/commands/slash_commands.dart';
import 'package:glue/src/conversation/entry.dart';
import 'package:glue/src/input/text_area_editor.dart';
import 'package:glue/src/terminal/layout.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/at_file_hint.dart';
import 'package:glue/src/ui/dock_manager.dart';
import 'package:glue/src/ui/panel_modal.dart';
import 'package:glue/src/ui/shell_autocomplete.dart';
import 'package:glue/src/ui/slash_autocomplete.dart';
import 'package:glue/src/ui/toast.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';
import 'package:glue_strategies/glue_strategies.dart';
import 'package:test/test.dart';

import '../_helpers/test_config.dart';

class _PlainLlm implements LlmClient {
  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {}
}

class _WindowAwareLlm implements LlmClient, ContextWindowAware {
  _WindowAwareLlm(this.contextWindow);

  @override
  final int? contextWindow;

  @override
  Stream<LlmChunk> stream(List<Message> messages, {List<Tool>? tools}) async* {}
}

class _StubTerminal extends Terminal {
  int clearScreenCalls = 0;
  int resetScrollRegionCalls = 0;
  final List<String> writes = [];

  @override
  Stream<TerminalEvent> get events => const Stream.empty();
  @override
  int get columns => 80;
  @override
  int get rows => 24;
  @override
  void clearScreen() => clearScreenCalls++;
  @override
  void clearLine() {}
  @override
  void disableAltScreen() {}
  @override
  void disableMouse() {}
  @override
  void disableRawMode() {}
  @override
  void enableAltScreen() {}
  @override
  void enableMouse() {}
  @override
  void enableRawMode() {}
  @override
  void hideCursor() {}
  @override
  bool get isRaw => false;
  @override
  void moveTo(int row, int col) {}
  @override
  void resetScrollRegion() => resetScrollRegionCalls++;
  @override
  void restoreCursor() {}
  @override
  void saveCursor() {}
  @override
  void setScrollRegion(int top, int bottom) {}
  @override
  void showCursor() {}
  @override
  void write(String text) => writes.add(text);
  @override
  void writeStyled(String text, {AnsiStyle? style}) => writes.add(text);
}

class _StubPanel implements PanelOverlay {
  @override
  bool get isComplete => false;

  @override
  void cancel() {}

  @override
  bool handleEvent(TerminalEvent event) => false;

  @override
  List<String> render(
    int termWidth,
    int termHeight,
    List<String> backgroundLines,
  ) => List.filled(termHeight, 'panel-line');
}

void main() {
  group('resolveContextWindow', () {
    test('returns null when config is null and llm is not window-aware', () {
      expect(resolveContextWindow(config: null, llm: _PlainLlm()), isNull);
    });

    test('falls back to ContextWindowAware client when config is null', () {
      expect(
        resolveContextWindow(config: null, llm: _WindowAwareLlm(32768)),
        32768,
      );
    });

    test('prefers catalog context window over client fallback', () {
      final config = testConfig();
      final expected = config
          .resolveModel(config.activeModel)
          .def
          .contextWindow;
      expect(expected, isNotNull);
      expect(
        resolveContextWindow(config: config, llm: _WindowAwareLlm(4096)),
        expected,
      );
    });
  });

  group('resolveInputPrompt', () {
    test('returns yellow chevron when idle in normal mode', () {
      final spec = resolveInputPrompt(isIdle: true, bashMode: false);
      expect(spec.prompt, ' ❯ ');
      expect(spec.style, AnsiStyle.yellow);
    });

    test('returns red bang when idle in bash mode', () {
      final spec = resolveInputPrompt(isIdle: true, bashMode: true);
      expect(spec.prompt, ' ! ');
      expect(spec.style, AnsiStyle.red);
    });

    test('returns dim blank prompt while busy regardless of bash mode', () {
      final normalBusy = resolveInputPrompt(isIdle: false, bashMode: false);
      final bashBusy = resolveInputPrompt(isIdle: false, bashMode: true);
      expect(normalBusy.prompt, '   ');
      expect(normalBusy.style, AnsiStyle.dim);
      expect(bashBusy.prompt, '   ');
      expect(bashBusy.style, AnsiStyle.dim);
    });
  });

  group('computeToastRect', () {
    test('returns null when hidden or zero width', () {
      expect(
        computeToastRect(
          visible: false,
          cellWidth: 10,
          outputLeft: 1,
          outputRight: 80,
          outputTop: 1,
        ),
        isNull,
      );
      expect(
        computeToastRect(
          visible: true,
          cellWidth: 0,
          outputLeft: 1,
          outputRight: 80,
          outputTop: 1,
        ),
        isNull,
      );
    });

    test('anchors top-right with 2-cell right gutter', () {
      final rect = computeToastRect(
        visible: true,
        cellWidth: 12,
        outputLeft: 1,
        outputRight: 80,
        outputTop: 2,
      );
      expect(rect, (row: 2, col: 67, width: 12));
    });

    test('returns null when viewport is too narrow to fit toast', () {
      expect(
        computeToastRect(
          visible: true,
          cellWidth: 20,
          outputLeft: 5,
          outputRight: 20,
          outputTop: 1,
        ),
        isNull,
      );
    });
  });

  group('overlay resolution', () {
    test('returns 0 height and empty lines when no overlay is active', () {
      final registry = SlashCommandRegistry();
      final slash = SlashAutocomplete(registry);
      final shell = ShellAutocomplete(ShellCompleter(), useNerdFont: false);
      final atHint = AtFileHint(useNerdFont: false);

      expect(
        resolveActiveOverlayHeight(
          shellComplete: shell,
          slashComplete: slash,
          atHint: atHint,
        ),
        0,
      );
      expect(
        resolveActiveOverlayLines(
          shellComplete: shell,
          slashComplete: slash,
          atHint: atHint,
          width: 60,
        ),
        isEmpty,
      );
    });

    test('returns slash overlay lines when slash autocomplete is active', () {
      final registry = SlashCommandRegistry()
        ..register(
          SlashCommand.inline(
            name: 'help',
            description: 'Show help',
            execute: (_) => '',
          ),
        );
      final slash = SlashAutocomplete(registry)..update('/he', 3);
      final shell = ShellAutocomplete(ShellCompleter(), useNerdFont: false);
      final atHint = AtFileHint(useNerdFont: false);

      expect(slash.active, isTrue);
      expect(
        resolveActiveOverlayHeight(
          shellComplete: shell,
          slashComplete: slash,
          atHint: atHint,
        ),
        greaterThan(0),
      );
      expect(
        resolveActiveOverlayLines(
          shellComplete: shell,
          slashComplete: slash,
          atHint: atHint,
          width: 60,
        ),
        isNotEmpty,
      );
    });
  });

  group('AppFramePainter', () {
    test('resets scroll region and clears screen after panel stack pops', () {
      final term = _StubTerminal();
      final layout = Layout(term);
      final painter = AppFramePainter();
      final transcript = TranscriptModel();
      final editor = TextAreaEditor();
      final dockManager = DockManager();
      final toast = Toast(onRender: () {});
      final slash = SlashAutocomplete(SlashCommandRegistry());
      final shell = ShellAutocomplete(ShellCompleter(), useNerdFont: false);
      final atHint = AtFileHint(useNerdFont: false);
      final llm = _PlainLlm();
      final blocks = [ConversationEntry.user('hello')];

      void renderFrame(List<PanelOverlay> stack) {
        painter.paint(
          terminal: term,
          layout: layout,
          editor: editor,
          transcript: transcript,
          blocks: blocks,
          resolveToolCallState: (_) => null,
          streamingText: '',
          streamingThinking: '',
          activeModal: null,
          panelStack: stack,
          dockManager: dockManager,
          toast: toast,
          shellComplete: shell,
          slashComplete: slash,
          atHint: atHint,
          config: null,
          llm: llm,
          modelId: 'test/model',
          shortenedCwd: '~/repo',
          modeIndicator: 'Ready',
          approvalLabel: 'confirm',
          totalTokens: 100,
          lastTurnInputTokens: 0,
          mcpUnhealthy: 0,
          mcpAwaitingAuth: 0,
          spinnerChar: '⠋',
          isIdle: true,
          isConfirming: false,
          bashMode: false,
        );
      }

      renderFrame([_StubPanel()]);
      expect(term.clearScreenCalls, 0);
      expect(term.resetScrollRegionCalls, 0);
      expect(term.writes, contains('panel-line'));

      renderFrame(const []);
      expect(term.clearScreenCalls, 1);
      expect(term.resetScrollRegionCalls, 1);
    });

    test('forwards TranscriptModel.styledUnderlines to BlockRenderer', () {
      final term = _StubTerminal();
      final layout = Layout(term);
      final painter = AppFramePainter();
      final transcript = TranscriptModel(styledUnderlines: true);
      final editor = TextAreaEditor();
      final dockManager = DockManager();
      final toast = Toast(onRender: () {});
      final slash = SlashAutocomplete(SlashCommandRegistry());
      final shell = ShellAutocomplete(ShellCompleter(), useNerdFont: false);
      final atHint = AtFileHint(useNerdFont: false);
      final llm = _PlainLlm();

      painter.paint(
        terminal: term,
        layout: layout,
        editor: editor,
        transcript: transcript,
        blocks: [ConversationEntry.error('broken build')],
        resolveToolCallState: (_) => null,
        streamingText: '',
        streamingThinking: '',
        activeModal: null,
        panelStack: const [],
        dockManager: dockManager,
        toast: toast,
        shellComplete: shell,
        slashComplete: slash,
        atHint: atHint,
        config: null,
        llm: llm,
        modelId: 'test/model',
        shortenedCwd: '~/repo',
        modeIndicator: 'Ready',
        approvalLabel: 'confirm',
        totalTokens: 0,
        lastTurnInputTokens: 0,
        mcpUnhealthy: 0,
        mcpAwaitingAuth: 0,
        spinnerChar: '⠋',
        isIdle: true,
        isConfirming: false,
        bashMode: false,
      );

      expect(transcript.ansiLines.join('\n'), contains('\x1b[4:3m'));
    });
  });
}
