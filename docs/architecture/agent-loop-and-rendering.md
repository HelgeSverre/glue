# Agent Loop & UI Rendering Architecture

This document describes how Glue's core agent loop and terminal UI rendering work together.

---

## 1. High-Level System Overview

The application is built around three independent subsystems that communicate through event streams:

```
┌─────────────────────────┐    TerminalEvent     ┌───────────────────┐     AgentEvent      ┌────────────────┐
│        Terminal         │ ───────────────────▶ │        App        │ ◀────────────────── │   AgentCore    │
│ (Raw I/O + Enhancements)│                      │   (Controller)    │ ──────────────────▶ │  (ReAct Loop)  │
└─────────────────────────┘                      └─────────┬─────────┘                     └────────────────┘
                                                           │
                                                    _render() / frame()
                                                           │
                                                 ┌─────────▼─────────┐
                                                 │  AppFramePainter  │
                                                 │ TranscriptModel + │
                                                 │ Layout + Renderers│
                                                 └───────────────────┘
```

- **Terminal & `TerminalEnhancements`** — owns raw stdin/stdout, parses bytes into `TerminalEvent`s (`KeyEvent` with `shift`/`ctrl`/`alt`, `CharEvent`, `MouseEvent`, `ResizeEvent`, `PasteEvent`, plus progressive events such as `FocusEvent`, `PixelResizeEvent`, `ColorSchemeEvent`, and `Osc5522*` paste events), and manages DEC-2026 synchronized frames.
- **App** — the central TUI controller (`cli/lib/src/app.dart`). Subscribes to terminal, agent, subagent, background shell job, and MCP pool streams, manages `AppMode` state transitions, and schedules throttled frames via `AppFramePainter`.
- **AgentCore** — the LLM ↔ tool execution ReAct loop (`packages/glue_harness/lib/src/agent/agent_core.dart`). Yields `AgentEvent`s as an `async*` stream and stays completely independent of any UI surface (shared across TUI, `glue web`, `glue acp`, and `--print`).

---

## 2. Core Agent Loop (`AgentCore.run`)

The agent loop is an iteration-bounded generator (`maxIterations = 100` by default) implementing the ReAct (Reasoning + Acting) pattern with durable context management and per-turn file checkpointing:

```
AgentCore.run(userMessage, userContentParts)
│
├─ 1. Drain any one-shot startup notices (e.g. tool-less model fallback)
├─ 2. Append user message to _conversation
├─ 3. checkpointTracker?.beginTurn(userMessageIndex, label)
│
└─ while (true) ────────────────────────────────────────────────────────────┐
   │                                                                        │
   ├─ 4. Guard: if iterations >= maxIterations (default 100)                │
   │      ──▶ yield AgentNotice(warning), break                             │
   │                                                                        │
   ├─ 5. Proactive auto-compaction via ContextManager                       │
   │      if shouldAutoCompact() ──▶ compact() + yield AgentUsage / Notice  │
   │      prepared = contextManager?.buildActiveView(_conversation)         │
   │                                                                        │
   ├─ 6. Stream LLM response ──▶ llm.stream(prepared, tools: allowedTools)  │
   │   │  (wrapped in `agent.iteration` + `llm.stream` observability spans) │
   │   │                                                                    │
   │   ├─ TextDelta              ──▶ append assistantText, yield AgentTextDelta
   │   ├─ ThinkingDelta          ──▶ yield AgentThinkingDelta (not stored in history)
   │   ├─ ReasoningArtifactChunk ──▶ retain opaque provider replay state    │
   │   ├─ ToolCallStart          ──▶ yield AgentToolCallPending(id, name)   │
   │   ├─ ToolCallComplete       ──▶ register Completer, yield AgentToolCall│
   │   ├─ LlmNoticeChunk         ──▶ yield AgentNotice                      │
   │   └─ UsageInfo              ──▶ record stats, yield AgentUsage         │
   │                                                                        │
   │   On ToolsNotSupportedException ──▶ disable tools, emit notice, retry  │
   │   On prompt overflow (before output) ──▶ reactive compact() & retry    │
   │                                                                        │
   ├─ 7. Append assistant message (if text or tool calls non-empty)         │
   │     Anchor ContextEstimator on authoritative provider UsageInfo        │
   │                                                                        │
   ├─ 8. If no tool calls ──▶ break (turn complete)                         │
   │                                                                        │
   ├─ 9. await Future.wait(all pending tool Completers)                     │
   │     (if aborted during wait, bail without appending duplicates)        │
   │                                                                        │
   ├─ 10. For each tool result:                                             │
   │      ├─ checkpointTracker?.recordToolResult(result)  (for /rewind)     │
   │      ├─ contextManager?.spillToolOutput(...) via ToolOutputSpiller     │
   │      ├─ append toolResult message to _conversation                     │
   │      └─ yield AgentToolResult(effectiveResult)                         │
   │                                                                        │
   └─ 11. Loop back to step 4 (send tool results to LLM) ───────────────────┘

checkpointTracker?.commitTurn()   (also runs on error/cancel in finally)
yield AgentDone()
```

### Key design decisions

- **Bounded ReAct loop (`maxIterations`)** — Caps LLM ↔ tool round-trips per turn (default `100`) so headless runs and subagents cannot loop forever. Exhaustion emits an `AgentNotice` warning and terminates cleanly with `AgentDone`.
- **Cache-safe context management (`ContextManager` + `ToolOutputSpiller`)** — Oversized tool outputs are bounded once at execution time by `ToolOutputSpiller` (saving raw output under `<sessionDir>/tool-outputs/<callId>.txt` and inserting a head+tail preview) rather than mutating past turns. Proactive auto-compaction and reactive one-shot overflow recovery project a compacted active view without erasing raw `_conversation` history, guarded by a thrashing circuit breaker.
- **Per-turn file checkpoints (`TurnCheckpointTracker`)** — Captures the first pre-edit snapshot of every file modified by `edit_file`/`write_file` (or deferred `call_tool` calls forwarding `metadata['diff']`) so `/rewind` can cleanly restore modified files and delete newly created files across one or more turns.
- **Parallel tool execution & decoupled approval** — Multiple tool calls from one turn create independent `Completer<ToolResult>`s awaited via `Future.wait`. `AgentCore` suspends until the surface approves/executes and calls `completeToolCall(result)`.
- **Cancellation & repair** — Calling `abort()` fails pending completers cleanly, and `ensureToolResultsComplete()` injects synthetic `[cancelled by user]` results for any unmatched `tool_use` blocks so subsequent API calls remain valid.
- **Conversation reset (`clearConversation()`)** — Clears `_conversation`, resets `ContextManager` and `TurnCheckpointTracker`, and zeroes `lastTurnInputTokens` for `/clear` and `/history` session forking.

### `AgentEvent` sealed variants (`packages/glue_core/lib/src/agent_event.dart`)

| Variant                | Purpose                                                                      |
| ---------------------- | ---------------------------------------------------------------------------- |
| `AgentTextDelta`       | Incremental assistant text delta                                             |
| `AgentThinkingDelta`   | Incremental reasoning/thinking delta (rendered distinctly; excluded from prompt history) |
| `AgentToolCallPending` | Early tool notification while arguments are still streaming                  |
| `AgentToolCall`        | Complete tool call ready for permission check and execution                  |
| `AgentToolResult`      | Tool execution result (after any execution-time spill-to-disk)               |
| `AgentUsage`           | Per-call `UsageInfo` forwarded for session usage/cache aggregation           |
| `AgentNotice`          | Non-fatal `info`/`warning` transcript notice (e.g. compaction, tool fallback)|
| `AgentDone`            | Turn finished cleanly                                                        |
| `AgentError`           | Unhandled error terminated the turn                                          |

---

## 3. App State Machine

The App transitions between five modes that govern input handling and the status footer:

```
                    UserSubmit
         ┌──────────────────────────────┐
         ▼                              │
    ┌─────────┐   agent.run()    ┌──────┴────┐
    │  idle   │ ───────────────▶ │ streaming  │◀──────────────┐
    └────┬────┘                  └──┬──────┬──┘               │
         │                         │      │                   │
         │               AgentDone/│      │AgentToolCall      │
         │               AgentError│      │(or Pending)       │
         │                         │      ▼                   │
         │                         │  ┌────────────┐   allow  │
         │                         │  │ confirming │──────────┤
         │                         │  └─────┬──────┘          │
         │                         │        │                 │
         │                         │  Yes/  │  No             │
         │                         │ Always ▼  (denied)       │
         │                         │  ┌───────────┐           │
         │                         │  │toolRunning│───────────┘
         │                         │  └───────────┘ AgentToolResult
         │                         │
         │                         ▼
         │                    Back to idle (drains FollowUpQueue)
         │
         │   ! prefix (bash mode)
         ├──────────────────▶ ┌────────────┐
         │                   │ bashRunning │
         │                   └──────┬──────┘
         │                          │ process exits
         └──────────────────────────┘
```

### Mode behaviors

| Mode          | Input handling                                                               | Status footer indicator        |
| ------------- | ---------------------------------------------------------------------------- | ------------------------------ |
| `idle`        | Full multiline editor, slash commands, `@file` hints, `!` bash mode          | `● Ready`                      |
| `streaming`   | `Ctrl+C`/`Esc` cancel, pre-typing, slash commands, `Enter` queues follow-up  | `$spin Generating` (`⠋ Generating`) |
| `toolRunning` | `Ctrl+C`/`Esc` cancel, pre-typing, slash commands, `Enter` queues follow-up  | `$spin Tool` (`⠋ Tool`)        |
| `confirming`  | Inline `ConfirmModal` captures `Y`/`N`/`A` (or `Esc` to cancel)              | `? Approve`                    |
| `bashRunning` | `Ctrl+C`/`Esc` kills process, pre-typing & slash commands                    | `$spin Running` (`⠋ Running`)  |

`App._paintFrame` passes `'Ready'`, `'$spin Generating'`, `'$spin Tool'`, `'? Approve'`, or `'$spin Running'` into `StatusLine.compose`, which prefixes `Ready` with a themed green `●` and styles the active spinner / `?` glyph using `SurfacePalette.active`.

---

## 4. Event Flow: User Message to Rendered Output

Complete lifecycle of a user message through the system:

```
User types "explain this code" + Enter
│
├─ Terminal._parseInput(bytes)
│   └─ emit KeyEvent(Key.enter)
│
├─ App._handleTerminalEvent(KeyEvent.enter)
│   └─ editor.handle() → InputAction.submit
│       └─ _events.add(UserSubmit("explain this code"))
│
├─ App._handleAppEvent(UserSubmit)
│   └─ _submitPrompt("explain this code")
│       ├─ expandPromptInput() (resolves @file / @image refs + pending pasted images)
│       ├─ _ensureSessionStore() + logUserPromptEvent() (triggers async TitleGenerator on turn 1)
│       └─ _startAgent(...)
│           ├─ _blocks.add(ConversationEntry.user(...)) (+ inline Kitty image entries if any)
│           ├─ _mode = AppMode.streaming, _startSpinner()
│           └─ agent.run(...).listen(_handleAgentEvent)
│
├─ AgentCore.run(...)  ← async* generator
│   ├─ Optional ThinkingDelta ──▶ yield AgentThinkingDelta
│   ├─ TextDelta chunks       ──▶ yield AgentTextDelta
│   └─ Tool call              ──▶ yield AgentToolCallPending, then AgentToolCall
│
├─ App._handleAgentEvent(...)
│   ├─ AgentThinkingDelta   ──▶ _streamingThinking += delta → _render()
│   ├─ AgentTextDelta       ──▶ _flushThinking(), _streamingText += delta → _render()
│   ├─ AgentToolCallPending ──▶ flush buffers, add toolCallRef row, optional early ConfirmModal
│   ├─ AgentToolCall        ──▶ consult PermissionGate:
│   │                           allow → _executeAndCompleteTool() → agent.completeToolCall()
│   │                           ask   → show ConfirmModal → execute or deny → completeToolCall()
│   ├─ AgentToolResult      ──▶ update live toolCallRef row in place (diff / summary / stderr)
│   ├─ AgentUsage           ──▶ record usage to SessionManager
│   └─ AgentDone            ──▶ flush buffers, OSC 99 notify if unfocused, re-evaluate title,
│                               _stopSpinner(), _mode = AppMode.idle, drain FollowUpQueue
│
└─ Final DEC-2026 synchronized frame lands with cursor in the input zone
```

---

## 5. Terminal Layout System

The `Layout` class (`cli/lib/src/terminal/layout.dart`) divides the terminal into vertical zones using ANSI hardware scroll regions (`DECSTBM`, skipped when unchanged to avoid cursor-home flicker) and optional dock gutters (`applyDockGutters`):

```
Row 1    ┌──────────────────────────────────────────┐
         │                                          │
         │         Output Zone (scrollable)         │ ← outputTop .. outputBottom
         │    Conversation blocks & live tool rows  │   (native scroll region; unaffected
         │  ┌────────────────────────────────────┐  │    by overlay height)
         │  │   Floating Overlay (0–N lines)     │  │ ← floats ON TOP of bottom output rows
         │  └────────────────────────────────────┘  │   (zero layout shift of transcript)
         ├──────────────────────────────────────────┤ ← dividerRow (1-row hairline rule)
         │  [📎 clipboard.png 800×500 · Esc remove] │ ← Prompt Attachment Strip (0–4 rows)
         │  ❯ multiline prompt input                │ ← Input Zone (1–N visual lines, max 10)
         │  · continuation line                     │
Row N    │  ● Ready · claude-sonnet-5-6   confirm … │ ← B2 minimal Status Footer (bottom row)
         └──────────────────────────────────────────┘
```

### Zone boundaries (1-indexed rows)

| Zone                     | Top                                            | Bottom / Height                                            |
| ------------------------ | ---------------------------------------------- | ---------------------------------------------------------- |
| Output                   | `1 + dockTop`                                  | `rows - status - input - attachment - divider - dockBottom` |
| Floating Overlay         | `overlayBottom - overlayHeight + 1`            | `dividerRow - 1` (floats over bottom output rows)          |
| Hairline Divider         | `attachmentTop - 1`                            | `1` row (`─` across terminal width)                        |
| Prompt Attachment Strip  | `inputTop - attachmentHeight`                  | `0–4` rows (`PromptAttachmentStrip`, pinned above prompt)  |
| Multiline Input          | `inputBottom - inputHeight + 1`                | `rows - 1` (up to `maxInputVisibleLines = 10` visible rows)|
| B2 Status Footer         | `terminal.rows`                                | `1` row (quiet, un-filled metadata row at bottom)          |

`paintInput()` accepts `List<String> lines`, `cursorRow`, and `cursorCol`, performs Unicode-width-aware visual wrapping, prefixes continuation logical lines with a dimmed `· ` indicator, scrolls its viewport when visual lines exceed 10, and paints the hairline divider + pinned attachment strip immediately above the prompt.

---

## 6. Render Pipeline (`_doRender` → `AppFramePainter`)

Every state change marks `_dirty = true` and schedules `_render()` throttled to ~60fps (`16ms` minimum interval, with trailing-edge flush so the final frame is never dropped). `_doRender()` wraps `_paintFrame()` inside `terminal.frame(...)` so the entire frame is buffered into a single **DEC-2026 synchronized update** (`CSI ? 2026 h` … `CSI ? 2026 l`):

```
_render() → _doRender() → terminal.frame(_paintFrame)
│
├─ 1. TerminalEnhancements.prepareFrame()
│      ├─ Build pinned PromptAttachmentStrip rows (pending images + @image refs)
│      ├─ Flush queued Kitty inline-graphics upload/delete control sequences
│      └─ Sync DECSCUSR cursor shape (bar when editing prompt, block in modals/panels)
│
└─ 2. AppFramePainter.paint()
   │
   ├─ Apply dock gutters from DockManager
   │
   ├─ Project blocks into TranscriptModel (`projectTranscript`):
   │    ├─ user          → BlockRenderer.renderUser()      (wrapIndented + URL linkify)
   │    ├─ thinking      → BlockRenderer.renderThinking()  (▸ Thinking, dim + italic markdown)
   │    ├─ assistant     → BlockRenderer.renderAssistant() (◆ Glue + wrapped MarkdownRenderer)
   │    ├─ toolCallRef   → BlockRenderer.renderToolCallGroup() via `tool_call_renderer.dart`
   │    │                  (live in-place aligned rows: preparing → awaitingApproval →
   │    │                   running → done/error/denied/cancelled, inline unified diffs for
   │    │                   edit_file/write_file, bounded stderr excerpts on error)
   │    ├─ bash          → BlockRenderer.renderBash()
   │    ├─ subagentGroup → collapsible subagent summary / expanded entries
   │    ├─ inlineImage   → caption + Kitty U+10EEEE placeholder rows (unselectable)
   │    ├─ error/system  → BlockRenderer.renderError() / renderSystem()
   │    └─ In-flight streaming sentinels: _streamingThinking above _streamingText
   │
   ├─ Append ConfirmModal rows (unselectable) if active
   │
   ├─ Full-screen PanelModal stack check:
   │    if panelStack non-empty → composite panels over frame & return early
   │
   ├─ Compute visible window from TranscriptModel + apply drag-selection highlight
   │
   ├─ Paint layers in order:
   │    ├─ layout.paintOutputViewport(visibleLines)
   │    ├─ DockManager render plans (e.g. SkillsDockedPanel bottom sheet via layout.paintRect)
   │    ├─ Transient Toast chip (top-right inside output viewport via layout.paintRect)
   │    ├─ Floating autocomplete overlay (priority: Shell → Slash → @file)
   │    ├─ B2 StatusLine footer (mode, model, reasoning | approval, cwd, img/queued/scroll/MCP, context gauge, tokens)
   │    └─ layout.paintInput(...) (divider + PromptAttachmentStrip + multiline prompt — LAST so cursor lands here)
   │
   └─ Emit `CSI ? 2026 l` — terminal presents the frame atomically
```

### Styling & Surface Palette

ANSI styling across `BlockRenderer`, `MarkdownRenderer`, tool rows, modals, panels, and status lines uses the composable fluent `Styled` builder (`cli/lib/src/terminal/styled.dart`, e.g. `'text'.styled.bold.yellow`) and the adaptive `SurfacePalette` (`cli/lib/src/ui/surface_palette.dart`), which flips automatically between dark obsidian (`234/237/236/238`) and light stone (`255/253/254/250`) when the host terminal reports its color scheme.

---

## 7. Input Processing Pipeline

Terminal events flow through a priority chain of interceptors in `App._handleTerminalEvent` before reaching `TextAreaEditor`:

```
Terminal.events (raw bytes → TerminalEvent)
│
└─ App._handleTerminalEvent
   │
   ├─ 1. TerminalEnhancements.handleEvent()
   │      FocusEvent, PixelResizeEvent, ColorSchemeEvent, OSC 5522 paste text/image
   │
   ├─ 2. PanelModal stack (full-screen overlays: /help, /resume, /history, /model, …)
   │      if active → panel.handleEvent() → consume
   │
   ├─ 3. ConfirmModal (inline Y/N/A tool approval or Ollama pull prompt)
   │      if active → modal.handleEvent() → consume
   │
   ├─ 4. DockManager (focused docked panels, e.g. SkillsDockedPanel)
   │      if active → dock.handleEvent() → consume
   │
   ├─ 5. Transcript selection
   │      Esc (when hasSelection) → clear selection
   │      Ctrl+Shift+C → copy selection to clipboard (+ Toast confirmation)
   │
   ├─ 6. Global toggles & scrolling (active in all modes)
   │      Shift+Tab → toggle ApprovalMode (confirm ↔ auto)
   │      PageUp / PageDown → scroll output by half-viewport
   │      Ctrl+End → jump to bottom & resume follow-tail
   │
   ├─ 7. Idle bash mode toggle
   │      '!' at cursor 0 → enter bash mode; Backspace at cursor 0 → exit bash mode
   │
   ├─ 8. Streaming / toolRunning / bashRunning guard (`handleStreamingInput`)
   │      ├─ Esc → dismiss slash autocomplete if open, else cancel agent/bash
   │      ├─ Ctrl+C → cancel agent/bash
   │      ├─ SlashAutocomplete navigation & Enter execution while running
   │      ├─ Enter on non-empty prompt (when not bashRunning) → enqueue into FollowUpQueue
   │      └─ Other keys (including Shift+Enter) → pre-type into TextAreaEditor
   │
   ├─ 9. Active autocomplete overlay (SlashAutocomplete, ShellAutocomplete, AtFileHint)
   │      Up/Down → navigate, Tab/Enter → accept (exact slash match submits), Esc → dismiss
   │
   └─ 10. TextAreaEditor (multiline List<String> editor + PasteEvent)
        handle(event) → InputAction
        │
        ├─ submit (Enter; Shift+Enter or `\`+Enter inserts newline) → UserSubmit
        ├─ escape (idle) → pop & release last pending image attachment
        ├─ interrupt (Ctrl+C) → double-tap within 2s to exit
        ├─ requestCompletion (Tab in bash mode) → ShellAutocomplete.requestCompletions()
        ├─ changed → refresh SlashAutocomplete / AtFileHint (or dismiss ShellAutocomplete)
        └─ eof (Ctrl+D on empty buffer) / none
```

Mouse events are handled separately in `_handleMouseEvent`: wheel events scroll the transcript, left-button drag selects text across blocks (releasing copies via clipboard + `Toast`), clicks on subagent groups toggle expansion, and `Shift`-modified mouse events are ignored so native terminal selection remains available.

---

## 8. LLM Client & Streaming Architecture

Glue uses a catalog-driven provider architecture (`docs/reference/models.yaml` merged with cached remote and `~/.glue/models.yaml` overrides): every model is addressed by a `ModelRef` (`<provider>/<model>`), resolved by `GlueConfig`, and instantiated by `LlmClientFactory` through `AdapterRegistry`:

```
              ModelRef (<provider>/<model>) → LlmClientFactory → AdapterRegistry
                                               │
        ┌──────────────────┬───────────────────┼───────────────────┬──────────────────┐
        ▼                  ▼                   ▼                   ▼                  ▼
  AnthropicAdapter   OpenAiCompatible    GeminiProvider      OllamaAdapter     CopilotAdapter
  (AnthropicClient)      Adapter        (GeminiClient)      (OllamaClient)   (OAuth + token mgr)
        │                  │                   │                   │                  │
        │         ┌────────┴────────┐          │                   │                  │
        │         ▼                 ▼          │                   │                  │
        │   OpenAiClient    OpenAiResponses    │                   │                  │
        │  (Chat Completions)    Client        │                   │                  │
        ▼         ▼                 ▼          ▼                   ▼                  ▼
      SSE        SSE               SSE        SSE               NDJSON               SSE
```

Five adapters cover all **10 catalog providers**:
- `anthropic` → `AnthropicAdapter` (prompt caching, adaptive thinking, SSE)
- `openai` → `OpenAiCompatibleAdapter` routing between `OpenAiResponsesClient` (OpenAI Responses API models) and `OpenAiClient` (Chat Completions with per-vendor `CompatibilityProfile`) for **`openai`**, **`opencode-go`**, **`mistral`**, **`groq`**, plus opt-in **`openrouter`** and **`local-vllm`**
- `gemini` → `GeminiProvider` (`GeminiClient`, SSE, thought signatures)
- `ollama` → `OllamaAdapter` (`OllamaClient`, NDJSON, `ContextWindowAware` daemon discovery)
- `copilot` → `CopilotAdapter` (GitHub OAuth device flow + `CopilotTokenManager`, SSE)

### Streaming decoders (`packages/glue_strategies/lib/src/llm/`)

- **SSE** (`sse.dart`) — Transforms `Stream<List<int>>` into Server-Sent Events, handling multi-byte UTF-8 boundaries and `[DONE]` sentinels.
- **NDJSON** (`ndjson.dart`) — Transforms `Stream<List<int>>` into newline-delimited JSON objects (used by Ollama).

### Chunk types (`LlmChunk` in `packages/glue_core/lib/src/message.dart`)

| Variant                  | Purpose                                                                           |
| ------------------------ | --------------------------------------------------------------------------------- |
| `TextDelta`              | Incremental visible text from the model                                           |
| `ThinkingDelta`          | Incremental reasoning/thinking delta (not appended back to prompt history)        |
| `ReasoningArtifactChunk` | Opaque provider-native reasoning state replayed unchanged on later turns          |
| `ToolCallStart`          | Early signal that a tool call has started while arguments are still streaming     |
| `ToolCallComplete`       | Complete tool call (`id`, `name`, parsed `arguments`, optional `thoughtSignature`)|
| `LlmNoticeChunk`         | Non-fatal stream diagnostic (e.g. `finish_reason: "length"`), mapped to `AgentNotice` |
| `UsageInfo`              | Token counts (`inputTokens`, `outputTokens`, nullable `cacheReadTokens`, `cacheCreationTokens`, `reasoningTokens`) |

---

## 9. Subagent System

`AgentManager` (`packages/glue_harness/lib/src/agent/agent_manager.dart`) orchestrates single and parallel subagents. Each subagent runs in its own `AgentCore` with a slimmer system prompt (omitting the parent's `<available_skills>` index) and only the tool schemas it is permitted to call:

```
App (main agent)
│
├─ AgentCore (main)
│   └─ ToolCall: spawn_subagent(task) / spawn_parallel_subagents(tasks)
│
├─ AgentManager.spawnSubagent(task)
│   │
│   ├─ Resolve model (optional override) & build LlmClient
│   ├─ Filter tools to allowedSubagentTools (+ safe deferred tool_search / call_tool)
│   ├─ Create child AgentCore (depth-checked against maxSubagentDepth = 2)
│   ├─ Wrap in AgentRunner (headless, ToolApprovalPolicy.allowlist)
│   │
│   └─ runner.runToCompletion(task)
│       │
│       ├─ onEvent callback:
│       │   ├─ Emit SubagentUpdate → App._handleSubagentUpdate() → collapsible SubagentGroup
│       │   └─ Persist to parent conversation.jsonl via onPersistEvent:
│       │       subagent_spawned, coalesced subagent_event, subagent_usage, subagent_completed
│       │
│       └─ Return concatenated assistant text + merge subagent UsageStats
│
└─ Parallel subagents: Future.wait([...spawnSubagent(...)])
```

### Subagent & interactive tool presets (`packages/glue_harness/lib/src/orchestrator/tool_permissions.dart`)

- **`ToolPermissions.subagentSafeTools` (8 tools):** `read_file`, `list_directory`, `grep`, `glob`, `web_fetch`, `web_search`, `web_browser`, `tool_search`. When deferred read-only tools are registered in `DeferredToolCatalog`, `AgentManager` also exposes a filtered `call_tool` (and `tool_search`) restricted to non-mutating allowlisted tools, plus depth-incremented `spawn_*` tools while below `maxSubagentDepth`.
- **`ToolPermissions.defaultTrustedTools` (11 tools):** the 8 `subagentSafeTools` plus `spawn_subagent`, `spawn_parallel_subagents`, and `skill`.
- **JSONL persistence:** Subagent activity is persisted onto the parent session's `conversation.jsonl` via `AgentManager.onPersistEvent` (with streaming text/thinking deltas coalesced per logical message), so subagent trees and token usage survive `/resume` and `/share`.

---

## 10. Tool Approval Flow

When the agent requests a tool call, `App` evaluates it through `PermissionGate` (`packages/glue_harness/lib/src/orchestrator/permission_gate.dart`):

```
AgentToolCallPending (optional early check; skipped for call_tool)
└─ if needsEarlyConfirmation(name) → show early ConfirmModal ("arguments still streaming…")

AgentToolCall received
│
├─ PermissionGate.resolve(call)
│   ├─ allow → _executeAndCompleteTool(call) → agent.completeToolCall(result)
│   ├─ deny  → ToolResult.denied(call.id)    → agent.completeToolCall(denied)
│   └─ ask   → Show ConfirmModal (using effectiveToolName(call))
│               ├─ "Yes" (y)    → execute tool, resume
│               ├─ "No" (n)     → ToolResult.denied, resume
│               └─ "Always" (a) → add effectiveToolName to trusted tools
│                                 + persist to config, execute tool, resume
```

Default trusted tools in interactive sessions are `ToolPermissions.defaultTrustedTools` (the 11 tools listed in Section 9). See Section 16 for `ApprovalMode`, `ToolTrust`, and `call_tool` target inspection.

---

## 11. Session Persistence

`SessionStore` (`packages/glue_harness/lib/src/storage/session_store.dart`) persists session metadata, append-only transcripts, locks, image attachments, and spilled tool outputs:

```
~/.glue/sessions/<session-id>/
├── .lock               ← Advisory PID lock (SessionLock, prevents concurrent writers)
├── meta.json           ← SessionMeta (schema_version: 5, model_ref, reasoning_effort,
│                         termination_status, forked_from, title_*, cache_*, message_count,
│                         git metadata, cloud runtime_* fields)
├── conversation.jsonl  ← Append-only event log (schema v1 rows: user_message,
│                         assistant_message, assistant_thinking, tool_call, tool_result,
│                         usage, agent_notice, subagent_*, compaction)
├── attachments/        ← SHA-256 deduplicated image attachments (SessionAttachmentStore)
└── tool-outputs/       ← Spilled raw outputs for oversized tool calls (ToolOutputSpiller)
```

> **Note:** `CommandExecutor` + `Workspace` power host, Docker, Daytona, Sprites, and Modal runtimes through `RuntimeFactory` (`packages/glue_strategies/lib/src/runtime/runtime_factory.dart`). Cloud sessions also record `runtime_id`, `sandbox_id`, `runtime_bootstrap_sha`, `runtime_remote_url`, `runtime_patch_path`, and `runtime_closed_at` in `meta.json`.

### Titles, recaps, `/resume`, and `/history` forking

- **Auto-generated titles & recaps:** `TitleGenerator` and `RecapGenerator` live in `packages/glue_harness/lib/src/agent/summary_generator.dart`. On the first user message (and re-evaluated as context evolves), `TitleGenerator` runs asynchronously via `LlmClientFactory.createSmall()` using the configured `small_model` (catalog default `openai/gpt-6-luna`, falling back to `activeModel`) with reasoning forced to `auto`, and persists title metadata (`title`, `title_source`, `title_state`, timestamps) into `meta.json`.
- **Resume:** `/resume` (or `glue --resume` / `glue --continue`) replays `conversation.jsonl` via `SessionReplay` into `AgentCore`, restores the latest `compaction` checkpoint into `ContextManager`, and rehydrates persisted image attachments from `attachments/`.
- **History & session forking:** `/history` opens an interactive browser over user messages in the current session, allowing you to copy a prompt or fork the conversation at that message. Forking creates a new session tagged with `forked_from`, copies the truncated event history and referenced image attachments (`copyForkedHistoryFrom`), resets `AgentCore` via `clearConversation()`, and replays the forked branch.

---

## 12. Synchronized Frames & Progressive Terminal Enhancements

Glue achieves flicker-free rendering through **DEC-2026 synchronized output** paired with `TerminalEnhancements` (`cli/lib/src/app/terminal_enhancements.dart`), rather than a virtual cell double-buffer:

- **DEC-2026 synchronized frames:** `Terminal.frame()` brackets every paint pass in `CSI ? 2026 h` (begin synchronized update) and `CSI ? 2026 l` (end synchronized update), buffering all ANSI writes into a single `StringBuffer` flushed atomically so supporting terminals present the entire frame without tearing or cursor flash.
- **Startup capability probing (`TerminalCapabilities`):** On interactive TTY startup, `TerminalEnhancements.probeAndApply()` probes the host terminal (with an 80ms budget) and degrades cleanly on basic terminals or multiplexers.
- **Progressive protocols supported when advertised:**
  - **Kitty Unicode placeholders (`U+10EEEE` + `InlineImageStore`)** — renders inline PNG screenshots/attachments in the transcript and cached `6×2` thumbnails inside `PromptAttachmentStrip` without re-uploading on keystrokes.
  - **OSC 5522** — Kitty clipboard paste events for both plain text and pasted images (`Osc5522PasteEvent` / `Osc5522DataEvent`).
  - **OSC 99** — Desktop notifications when a tool approval modal opens or a ≥3s turn completes while the terminal is unfocused, with automatic `p=close` dismissal once answered.
  - **OSC 22** — Deduplicated mouse pointer shapes (`pointer` over overlays/interactive rows, `text` over the input zone).
  - **OSC 66** — Kitty text sizing width-locking for overlays (`Osc66TextSizing`).
  - **OSC 7771** — Glyph coverage probing (used to check Nerd Font icon availability at runtime).
  - **OSC 1337 (`File=`)** — Inline-0 terminal file downloads (`Osc1337Download`).
  - **Terminal mode & theme integration** — Kitty keyboard protocol, focus reporting, in-band pixel resize (`CSI ? 2048`), color-scheme reporting (`CSI ? 2031` driving automatic dark/light `SurfacePalette` switching), styled underlines (`SGR 4:x`), and deduplicated DECSCUSR cursor shapes.

---

## 13. Web Tools Architecture

The three web-facing tool wrappers live in `packages/glue_harness/lib/src/tools/` (`web_fetch_tool.dart`, `web_search_tool.dart`, `web_browser_tool.dart`), backed by shared clients and provider implementations in `packages/glue_strategies/lib/src/web/`:

```
┌────────────────────────────────────────────────────────────────────────────┐
│            Tool Layer (`packages/glue_harness/lib/src/tools/`)             │
│   WebFetchTool            WebSearchTool             WebBrowserTool         │
│   (web_fetch)             (web_search)              (web_browser)          │
└────────┬────────────────────────┬─────────────────────────┬────────────────┘
         │                        │                         │
         ▼                        ▼                         ▼
┌─────────────────┐    ┌─────────────────────┐   ┌──────────────────────────┐
│  WebFetchClient │    │    SearchRouter     │   │      BrowserManager      │
│ (`web/fetch/`)  │    │   (`web/search/`)   │   │     (`web/browser/`)     │
│                 │    │                     │   │                          │
│ HtmlExtractor   │    │ ├─ Brave            │   │ BrowserEndpointProvider  │
│ HtmlToMarkdown  │    │ ├─ Tavily           │   │ ├─ Local                 │
│ PdfTextExtract  │    │ ├─ Firecrawl        │   │ ├─ Docker                │
│ OcrClient       │    │ └─ DuckDuckGo       │   │ ├─ Browserbase           │
│ JinaReader      │    │    (keyless default │   │ ├─ Browserless           │
│ Truncation      │    │     fallback)       │   │ ├─ Steel                 │
│ SsrfGuard       │    └─────────────────────┘   │ ├─ Anchor                │
└─────────────────┘                              │ └─ Hyperbrowser          │
                                                 └──────────────────────────┘
```

### Fetch pipeline

`WebFetchClient.fetch(url)` guards against SSRF (`ssrf_guard.dart`) and performs content-type detection:

- **HTML** → `HtmlExtractor.extract()` strips boilerplate → `HtmlToMarkdown.convert()` → `TokenTruncation.truncate()`
- **PDF** → `PdfTextExtractor` shells out to `pdftotext`; if empty (scanned PDF), falls back to `OcrClient` (Mistral or OpenAI vision)
- **Jina fallback** → optional `JinaReaderClient` via `reader.jina.ai`

### Search & Browser

- **`SearchRouter`** tries configured keyed providers (`Brave`, `Tavily`, `Firecrawl`) and falls back automatically to keyless **`DuckDuckGoSearchProvider`** when no API key is configured.
- **`BrowserManager`** is session-scoped and provisions a Chrome CDP endpoint on first use via local Chrome, Docker, or a cloud provider (`Browserbase`, `Browserless`, `Steel`, `Anchor`, `Hyperbrowser`). Actions (`navigate`, `screenshot`, `click`, `type`, `extract_text`, `evaluate`) persist across calls; `screenshot` returns multimodal `[TextPart, ImagePart]` results.

---

## 14. Skills System

Skills extend the agent's behavior with user-authored instructions following the [agentskills.io](https://agentskills.io/specification) standard (`packages/glue_harness/lib/src/skills/`).

### Discovery roots (8 roots, first match wins)

`SkillRegistry.discover()` scans roots in strict precedence order:

1. `<cwd>/.glue/skills/` (project native)
2. `<cwd>/.agents/skills/` (project `.agents`)
3. `<cwd>/.claude/skills/` (project `.claude`)
4. Extra configured paths (`skills.paths` in `config.yaml` / `GLUE_SKILLS_PATHS`)
5. `~/.glue/skills/` (user native)
6. `~/.agents/skills/` (user `.agents`)
7. `~/.claude/skills/` (user `.claude`)
8. Bundled skills (`GLUE_BUNDLED_SKILLS_DIR` or CLI package `skills/`)

Only YAML frontmatter (`name`, `description`, optional `license`, `compatibility`, `allowed-tools`, `argument-hint`, `metadata`) and resource inventories (`scripts/`, `references/`, `assets/`) are indexed at discovery time; `SKILL.md` bodies load lazily on activation.

### Prompt injection & `skill` tool

- `Prompts.buildDetailed()` injects either the full `<available_skills>` XML block or a tiered **compact prompt index** controlled by `context.skill_prompt_mode` (`auto` | `full` | `compact`, env `GLUE_SKILL_PROMPT_MODE`). In compact mode (used automatically once installed skills exceed `compact_skill_threshold`), project-local skills get 1-line summaries while global/bundled skills appear as a dense name index to save prompt tokens without mutating the prefix.
- `SkillTool` (`skill`) supports three call forms: `skill(name: "...")` to activate a skill, `skill(query: "...")` to keyword-search across names/descriptions/metadata (`KeywordSearch`), or no arguments to list all discovered skills.
- In the TUI, `/skills` opens **`SkillsDockedPanel`** (`cli/lib/src/ui/skills_docked_panel.dart`) — a floating bottom sheet with live search filtering, a detail pane on the right, and a `Tab` view for cause-grouped discovery diagnostics.

---

## 15. Observability & Tracing

The observability subsystem (`packages/glue_harness/lib/src/observability/`) traces turns, LLM streams, tool executions, subagents, and debug HTTP calls through `Observability` (with Zone-scoped `activeSpan` isolation so parallel subagents never cross-contaminate parent spans):

```
App / AgentCore / AgentManager / LoggingHttpClient
│
├─ App._startAgent()      → `agent.turn` span
├─ AgentCore.run()        → `agent.iteration`, `llm.stream` (token/cache attrs), `tool.<name>`, `agent.error`
├─ AgentManager           → `subagent` span (run inside `obs.runWithSpan`)
└─ LoggingHttpClient      → `http.<spanKind>` spans (only wired when debug is enabled)
        │
        ▼
Observability coordinator
  ├─ JsonlFileSink (`spans-YYYY-MM-DD.jsonl`)       — always enabled
  ├─ JsonlFileSink (`http-YYYY-MM-DD.jsonl`)        — enabled when `observability.debug` / `--debug` / `GLUE_DEBUG=1`
  └─ OtlpHttpTraceSink (OTLP/HTTP JSON, 5s flush)   — enabled when `observability.otel` / `OTEL_EXPORTER_OTLP_*` / `PHOENIX_*` is configured
```

Configuration lives under `observability:` in `~/.glue/config.yaml` (`ObservabilityConfig` + `OtelConfig`):

```yaml
observability:
  debug: false
  max_body_bytes: 65536
  redact: true
  otel:
    enabled: false
    endpoint: http://localhost:4318
    service_name: glue
```

---

## 16. Tool Approval

`ApprovalMode` (`packages/glue_harness/lib/src/config/approval_mode.dart`) controls whether untrusted mutating tools require confirmation. `Shift+Tab` toggles it in any mode, and the active mode appears in the status footer.

```
ApprovalMode (enum)
│
├─ confirm    — default; ask for untrusted mutating tools
└─ auto       — auto-approve all tools
```

Each `Tool` declares a `ToolTrust` level (`packages/glue_core/lib/src/tool.dart`):

| `ToolTrust` | Auto-approved when                    | Examples                                                                                     |
| ----------- | ------------------------------------- | -------------------------------------------------------------------------------------------- |
| `safe`      | Always                                | `read_file`, `list_directory`, `grep`, `glob`, `skill`, `web_search`, `web_fetch`, `web_browser`, `tool_search`, `spawn_subagent`, `spawn_parallel_subagents` |
| `fileEdit`  | In `auto`, or in `confirm` if trusted | `write_file`, `edit_file`                                                                    |
| `command`   | In `auto`, or in `confirm` if trusted | `bash`, fallback trust for `call_tool`                                                       |

### Deferred tool (`call_tool`) target resolution

`PermissionGate` inspects `call_tool` arguments to resolve the underlying deferred tool (`CallTool.resolveTarget` and `effectiveToolName`):

- Safe deferred targets auto-approve without prompting.
- Mutating deferred targets (for example, mutating MCP tools) prompt under the **real target tool name** (and skip early confirmation at `AgentToolCallPending` until full arguments arrive).
- Choosing **Always** persists the resolved target tool name — never `call_tool` itself — so trusting one deferred tool cannot grant a blanket bypass to other deferred tools.
