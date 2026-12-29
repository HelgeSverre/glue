/// Paints one frame of the interactive TUI surface.
///
/// Owns frame-level composition order — panel stack overlays, dock insets and
/// docked panels, transcript projection and selection highlighting, transient
/// toast chip placement, autocomplete overlays, bottom status footer, and
/// multiline prompt input — plus pure layout/formatting helpers that can be
/// unit-tested without a real terminal.
library;

import 'package:glue/src/app/model_display.dart';
import 'package:glue/src/app/transcript_model.dart';
import 'package:glue/src/app/transcript_projection.dart';
import 'package:glue/src/conversation/entry.dart';
import 'package:glue/src/extensions/token_format.dart';
import 'package:glue/src/input/text_area_editor.dart';
import 'package:glue/src/rendering/block_renderer.dart';
import 'package:glue/src/terminal/layout.dart';
import 'package:glue/src/terminal/terminal.dart';
import 'package:glue/src/ui/at_file_hint.dart';
import 'package:glue/src/ui/dock_manager.dart';
import 'package:glue/src/ui/modal.dart';
import 'package:glue/src/ui/panel_modal.dart';
import 'package:glue/src/ui/shell_autocomplete.dart';
import 'package:glue/src/ui/slash_autocomplete.dart';
import 'package:glue/src/ui/status_bar.dart';
import 'package:glue/src/ui/toast.dart';
import 'package:glue_core/glue_core.dart';
import 'package:glue_harness/glue_harness.dart';

/// Resolves the context-window denominator for the status-bar occupancy gauge:
/// catalog window for the active model first, falling back to a daemon-aware
/// [LlmClient] (e.g. Ollama) when catalog metadata is absent.
int? resolveContextWindow({
  required GlueConfig? config,
  required LlmClient llm,
}) {
  final activeModel = config?.activeModel;
  return (activeModel != null
          ? config?.resolveModel(activeModel).def.contextWindow
          : null) ??
      (llm is ContextWindowAware
          ? (llm as ContextWindowAware).contextWindow
          : null);
}

/// Prompt prefix and ANSI style for the multiline input box.
({String prompt, AnsiStyle style}) resolveInputPrompt({
  required bool isIdle,
  required bool bashMode,
}) => switch ((isIdle, bashMode)) {
  (true, true) => (prompt: ' ! ', style: AnsiStyle.red),
  (true, false) => (prompt: ' ❯ ', style: AnsiStyle.yellow),
  (false, _) => (prompt: '   ', style: AnsiStyle.dim),
};

/// Active overlay height in priority order: shell → slash → `@file`.
int resolveActiveOverlayHeight({
  required ShellAutocomplete shellComplete,
  required SlashAutocomplete slashComplete,
  required AtFileHint atHint,
}) {
  if (shellComplete.active) return shellComplete.overlayHeight;
  if (slashComplete.active) return slashComplete.overlayHeight;
  return atHint.overlayHeight;
}

/// Rendered lines for the highest-priority active overlay, or empty when none
/// is open.
List<String> resolveActiveOverlayLines({
  required ShellAutocomplete shellComplete,
  required SlashAutocomplete slashComplete,
  required AtFileHint atHint,
  required int width,
}) {
  if (shellComplete.active) return shellComplete.render(width);
  if (slashComplete.active) return slashComplete.render(width);
  if (atHint.active) return atHint.render(width);
  return const [];
}

/// Top-right screen rect for the transient toast chip (anchored with a right
/// gutter inside the output viewport), or `null` when hidden or out of room.
({int row, int col, int width})? computeToastRect({
  required bool visible,
  required int cellWidth,
  required int outputLeft,
  required int outputRight,
  required int outputTop,
  int gutter = 2,
}) {
  if (!visible || cellWidth <= 0) return null;
  final col = outputRight - cellWidth - gutter + 1;
  if (col < outputLeft) return null;
  return (row: outputTop, col: col, width: cellWidth);
}

/// Stateful per-frame TUI painter. Tracks panel-modal dismissal transitions so
/// the scroll region and screen are cleanly reset when the last overlay pops.
class AppFramePainter {
  bool _renderedPanelLastFrame = false;

  /// Paints a complete interactive frame into [terminal] via [layout].
  void paint({
    required Terminal terminal,
    required Layout layout,
    required TextAreaEditor editor,
    required TranscriptModel transcript,
    required List<ConversationEntry> blocks,
    required ToolCallRenderStateResolver resolveToolCallState,
    required String streamingText,
    required String streamingThinking,
    required ConfirmModal? activeModal,
    required List<PanelOverlay> panelStack,
    required DockManager dockManager,
    required Toast toast,
    required ShellAutocomplete shellComplete,
    required SlashAutocomplete slashComplete,
    required AtFileHint atHint,
    required GlueConfig? config,
    required LlmClient llm,
    required String modelId,
    required String shortenedCwd,
    required String modeIndicator,
    required String approvalLabel,
    required int totalTokens,
    required int lastTurnInputTokens,
    required int mcpUnhealthy,
    required int mcpAwaitingAuth,
    int queuedCount = 0,
    int attachedImageCount = 0,
    List<String> attachmentLines = const [],
    required String spinnerChar,
    required bool isIdle,
    required bool isConfirming,
    required bool bashMode,
  }) {
    terminal.hideCursor();

    final panelActive = panelStack.isNotEmpty;
    if (_renderedPanelLastFrame && !panelActive) {
      terminal.resetScrollRegion();
      terminal.clearScreen();
      layout.apply(force: true);
    }

    if (blocks.length > AppConstants.maxConversationBlocks) {
      blocks.removeRange(0, blocks.length - AppConstants.maxConversationBlocks);
    }
    final dockInsets = dockManager.resolveInsets(
      terminalColumns: terminal.columns,
      terminalRows: terminal.rows,
    );
    layout.applyDockGutters(
      left: dockInsets.left,
      top: dockInsets.top,
      right: dockInsets.right,
      bottom: dockInsets.bottom,
    );

    final renderer = BlockRenderer(
      layout.outputWidth,
      styledUnderlines: transcript.styledUnderlines,
    );

    // 1. Build all output lines from blocks.
    transcript.beginFrame();

    projectTranscript(
      transcript: transcript,
      blocks: blocks,
      renderer: renderer,
      resolveToolCallState: resolveToolCallState,
      streamingText: streamingText,
      streamingThinking: streamingThinking,
      bashMaxLines: config?.bashMaxLines ?? 50,
      spinnerChar: spinnerChar,
    );

    if (activeModal != null && !activeModal.isComplete) {
      // Modal rows are not part of the selectable transcript.
      transcript.addSpacer();
      transcript.addUnselectableRows(activeModal.render(layout.outputWidth));
    }

    transcript.addSpacer();

    // Preserve sticky-scroll anchor against real painted height.
    if (!panelActive) {
      layout.setAttachmentHeight(attachmentLines.length);
      layout.setOverlayHeight(
        resolveActiveOverlayHeight(
          shellComplete: shellComplete,
          slashComplete: slashComplete,
          atHint: atHint,
        ),
      );
    }

    transcript.endFrame(
      TranscriptViewport(
        top: layout.outputTop,
        bottom: layout.outputBottom,
        left: layout.outputLeft,
      ),
    );
    final outputLines = transcript.ansiLines;

    if (panelActive) {
      _renderedPanelLastFrame = true;
      var grid = outputLines;
      for (final panel in panelStack) {
        grid = panel.render(terminal.columns, terminal.rows, grid);
      }
      terminal.hideCursor();
      for (var i = 0; i < grid.length && i < terminal.rows; i++) {
        terminal.moveTo(i + 1, 1);
        terminal.clearLine();
        terminal.write(grid[i]);
      }
      return;
    }

    _renderedPanelLastFrame = false;

    // 3. Compute visible window.
    final viewportHeight = layout.outputBottom - layout.outputTop + 1;
    final totalLines = outputLines.length;
    final firstLine = transcript.firstVisibleLine();
    final endLine = (firstLine + viewportHeight).clamp(0, totalLines);
    final visibleLines = firstLine < endLine
        ? outputLines.sublist(firstLine, endLine)
        : <String>[];

    transcript.applyHighlight(visibleLines, firstLine);

    layout.paintOutputViewport(visibleLines);

    // 3b. Render docked panels over output after content paint.
    final dockPlans = dockManager.buildRenderPlans(
      viewport: DockViewport(
        outputTop: layout.outputTop,
        outputBottom: layout.outputBottom,
        outputLeft: layout.outputLeft,
        outputRight: layout.outputRight,
        overlayTop: layout.dividerRow,
      ),
      terminalColumns: terminal.columns,
    );
    for (final plan in dockPlans) {
      layout.paintRect(
        row: plan.rect.row,
        col: plan.rect.col,
        width: plan.rect.width,
        height: plan.rect.height,
        lines: plan.lines,
      );
    }

    // 3c. Transient copy toast — narrow chip anchored top-right with a
    // 2-cell gutter from the output's right edge. Painted as its own
    // small rect so the underlying transcript stays visible around it.
    final toastRect = computeToastRect(
      visible: toast.visible,
      cellWidth: toast.cellWidth,
      outputLeft: layout.outputLeft,
      outputRight: layout.outputRight,
      outputTop: layout.outputTop,
    );
    if (toastRect != null) {
      layout.paintRect(
        row: toastRect.row,
        col: toastRect.col,
        width: toastRect.width,
        height: 1,
        lines: [toast.renderLine()],
      );
    }

    // 4. Autocomplete / @file / shell overlay.
    layout.paintOverlay(
      resolveActiveOverlayLines(
        shellComplete: shellComplete,
        slashComplete: slashComplete,
        atHint: atHint,
        width: layout.outputWidth,
      ),
    );

    // 5. Status bar.
    final contextWindow = resolveContextWindow(config: config, llm: llm);
    final status = StatusLine.compose(
      modeLabel: modeIndicator,
      approvalLabel: approvalLabel,
      modelLabel: formatStatusModelLabel(
        config?.activeModel,
        config?.catalogData,
        modelId,
      ),
      cwd: shortenedCwd,
      tokenLabel: '${formatCompactTokens(totalTokens)} tokens',
      reasoningLabel: switch (config) {
        final cfg? => formatReasoningLabel(
          cfg.reasoning.effort.name,
          showThoughts: cfg.reasoning.showThoughts,
        ),
        null => null,
      },
      contextGauge: formatContextGauge(lastTurnInputTokens, contextWindow),
      scrollOffset: transcript.scrollOffset,
      mcpUnhealthy: mcpUnhealthy,
      mcpAwaitingAuth: mcpAwaitingAuth,
      queuedCount: queuedCount,
      attachedImageCount: attachedImageCount,
    );
    layout.paintStatus(status.left, status.right);

    // 6. Input area — MUST be last so cursor lands here.
    final inputPrompt = resolveInputPrompt(isIdle: isIdle, bashMode: bashMode);
    layout.paintInput(
      inputPrompt.prompt,
      editor.lines,
      editor.cursorRow,
      editor.cursorCol,
      showCursor: !isConfirming,
      promptStyle: inputPrompt.style,
      attachmentLines: attachmentLines,
    );
  }
}
