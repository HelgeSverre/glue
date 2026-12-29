# TUI Behavior Contract

The rules Glue's terminal UI follows. Refer to `cli/lib/src/app.dart` (which
merges terminal input and agent events into the render loop),
`cli/lib/src/app/` (`frame_painter.dart`, `transcript_model.dart`,
`transcript_projection.dart`, `terminal_enhancements.dart`),
`cli/lib/src/terminal/` (`terminal.dart`, `layout.dart`, `capabilities.dart`,
`protocol_parser.dart`), and `cli/lib/src/rendering/` (`block_renderer.dart`,
`tool_call_renderer.dart`, `ansi_utils.dart`, `markdown_renderer.dart`,
`terminal_graphics.dart`) for the live implementations.

## Terminal setup

On startup Glue enters raw mode, the alternate screen buffer, bracketed paste
(`CSI ? 2004 h`), and SGR mouse tracking (`CSI ? 1000/1002/1006 h`), then runs
a single-round-trip `DA1`-fenced capability probe (`TerminalEnhancements.probeAndApply`)
and conditionally enables supported progressive protocols (Kitty keyboard
`CSI > 1 u`, focus reporting `CSI ? 1004 h`, in-band pixel resize `CSI ? 2048 h`,
dark/light color-scheme reporting `CSI ? 2031 h`, and Kitty Mode 5522 paste
`CSI ? 5522 h`). Every frame is wrapped in DEC-2026 synchronized output
(`CSI ? 2026 h` … `l`). On normal shutdown — and in `App.run()`'s `finally`
block — progressive modes, Kitty graphics, mouse tracking, alt screen, and raw
mode are restored in LIFO order.

The alternate screen means `Ctrl+L`, reverse-i-search, and native scrollback do
**not** affect Glue's transcript — Glue renders its own scrollback in the
output zone.

## Layout & visual surfaces

From top to bottom, `Layout` divides the terminal into:

1. **Output zone** — scrollable conversation transcript.
2. **Floating overlays** — slash autocomplete, `@file` hints, and shell
   completions paint **over** the bottom rows of the output zone with zero
   transcript layout shift; `/skills` opens as a bottom floating obsidian sheet
   (`SkillsDockedPanel`).
3. **Hairline divider** — dim 1-row `─` separator above the composer.
4. **Pinned prompt attachment strip** — `0` rows when empty; appears directly
   above the prompt whenever images are pasted (`⌘V` / `/paste`) or referenced
   via `@image.{png,jpg,jpeg,webp,gif}` (2-row `6×2` Kitty thumbnails when
   supported, or a 1-row obsidian/stone chip strip).
5. **Multiline input zone** — `TextAreaEditor` (`❯ ` in normal mode, `! ` in
   bash mode).
6. **Minimal B2 status footer** — quiet un-filled metadata line on the bottom
   row (`● Ready · model · R:effort` on left; `confirm · cwd · img/queued/↑N/MCP · ctx gauge · tokens` on right).

`SurfacePalette.active` defaults to obsidian dark (`234/237/236/238`) and
switches live to stone light (`255/253/254/250`) when the terminal reports a
light color scheme via `CSI ? 996 n` / `CSI ? 2031 h`.

## Scrollback & selection

Scrolling is internal to Glue (`TranscriptModel`).

| Input                            | Effect                                       |
| -------------------------------- | -------------------------------------------- |
| `PageUp` / `PageDown`            | Scroll half a viewport up/down               |
| Mouse wheel over the output zone | Scroll ±3 lines                              |
| `Ctrl+End`                       | Jump to the bottom; resume sticky follow-tail|
| Status footer `↑N`               | Indicator that you are N lines scrolled up   |
| Mouse drag / double / triple-click | Select transcript text (copied on release) |
| `Shift` + mouse drag             | Bypass mouse tracking for native selection   |
| `Ctrl+Shift+C`                   | Copy active selection (with top-right toast) |
| `Esc` (with active selection)    | Clear transcript selection                   |

`TranscriptModel.endFrame` preserves your scroll anchor whenever scrolled up
and auto-scrolls only when sticky at the bottom (`scrollOffset == 0`).

## Resize

Terminal resize (both POSIX `SIGWINCH` and in-band `CSI ? 2048` pixel resize):

- Recomputes layout, updates live cell pixel metrics for Kitty graphics, and clears the screen.
- **Preserves scroll position.** Out-of-range offsets clamp without snapping to tail.
- Panels, docked sheets, and modals re-lay out at the new dimensions.
- The input cursor stays visible.

## Tool call phases

Live tool calls render in-place (`tool_call_renderer.dart`), tightly grouping
consecutive calls with per-tool summaries, inline unified diffs (up to 10 lines)
for file edits, and bounded stderr excerpts (up to 4 lines) on failure:

| Phase              | Icon | Right-hand status / metadata                              |
| ------------------ | ---- | --------------------------------------------------------- |
| `preparing`        | `◌`  | Streaming arguments (quiet)                               |
| `awaitingApproval` | `?`  | `awaiting approval` (yellow)                              |
| `running`          | spin | `running…` / `running · <elapsed>` (yellow)               |
| `done`             | `✓`  | Per-tool metadata (e.g. `+adds -dels` + diff, exit, count)|
| `denied`           | `⊘`  | `denied` (fg256 203) — refused before running             |
| `cancelled`        | `–`  | `cancelled` (fg256 240) — stopped while active            |
| `error`            | `✗`  | Short reason / `auth expired (/mcp auth)` + stderr excerpt|

`denied` and `cancelled` are deliberately distinct: `denied` means the tool
never executed; `cancelled` means it was active and stopped.

## Spinner

The spinner in the status footer and running tool rows runs **only** while
actual work is in flight (`AppMode.streaming`, `AppMode.toolRunning`,
`AppMode.bashRunning`) and stops on every transition back to `AppMode.idle`,
cancel, or error.

## Input and focus

Key events are routed in this priority order:

1. Active panel modal (topmost panel in `_panelStack`)
2. Active confirm modal (`_activeModal`)
3. Focused docked panel (`DockManager`, e.g. `/skills`)
4. Active transcript selection (`Esc` clears selection, `Ctrl+Shift+C` copies)
5. Global shortcuts (`Shift+Tab`, `PageUp`/`PageDown`, `Ctrl+End`)
6. Streaming-mode input (`handleStreamingInput`: `Esc`/`Ctrl+C` cancel, slash commands, or `Enter` to queue a follow-up prompt in `FollowUpQueue`)
7. Active autocomplete overlay (slash, shell, `@file`)
8. `TextAreaEditor` (including idle `Esc` removing the last pinned pasted image)

### Keys with global behavior

| Key                              | Effect                                     |
| -------------------------------- | ------------------------------------------ |
| `Shift+Tab`                      | Toggle approval mode (`confirm` ↔ `auto`)  |
| `PageUp` / `PageDown`            | Scroll transcript                          |
| `Ctrl+End`                       | Jump to bottom                             |
| `Ctrl+Shift+C`                   | Copy active transcript selection           |
| `Ctrl+C` (single, active work)   | Cancel current agent / bash                |
| `Ctrl+C` (single, idle)          | Prompt to confirm exit                     |
| `Ctrl+C` (double, within 2s)     | Exit immediately (`AppConstants.ctrlCDoubleTapWindow`) |

### Editor

- `Enter` submits the current input (including image-only sends when attachments
  are pinned) unless an autocomplete overlay consumes it. While streaming,
  `Enter` enqueues a follow-up prompt (`FollowUpQueue`) or runs a slash command.
- `Shift+Enter` (via Kitty keyboard / xterm `modifyOtherKeys`) or `\`+`Enter`
  inserts a newline.
- `Esc` while idle pops the last pasted image from the pinned prompt strip.
- Bracketed paste inserts text atomically; terminals supporting Kitty Mode 5522
  deliver pasted images directly to the pinned prompt strip.
- `!` at column 0 toggles into bash mode; `Backspace` at column 0 in bash mode
  toggles out.
- `Ctrl+D` exits cleanly on an empty prompt.

## Wrapping & progressive terminal features

Wrapping is by display width (`visibleLength`, `charWidth`, `ansiTruncate`,
`wrapIndented` in `cli/lib/src/rendering/ansi_utils.dart`), stripping ANSI
escapes and handling wide CJK/emoji glyphs and zero-width Kitty diacritics.

When probed at startup, Glue enables progressive enhancements automatically:
Kitty Unicode placeholder (`U+10EEEE`) inline images & prompt thumbnails,
OSC 5522 native image paste, OSC 99 unfocused notifications with auto-dismiss,
adaptive dark/light `SurfacePalette`, SGR `4:x`/`58:2` styled underlines,
DECSCUSR cursor shapes, OSC 22 mouse pointer shapes, OSC 8 clickable file/URL
hyperlinks, OSC 52 clipboard writes, OSC 66 Nerd Font width-locking (via
OSC 7771 glyph coverage probe), and OSC 1337 `/share download` save dialogs.

## Glyph policy

The TUI uses these Unicode markers:

```
●        status / brand dot
❯        user prompt & user message marker
◆        assistant marker
▸        thinking / reasoning marker
◌ ? ✓ ✗ ⊘ –  live tool-call lifecycle icons
·  !     quiet system notice / warning markers
─        hairline dividers
 ·       status-footer segment separator
```

## Known remaining gaps

- Keyboard expand/collapse for subagent/tool groups (today toggle is mouse-only).
- Session persistence of collapsed-group state.
- `--no-alt-screen` flag and external-editor suspend/restore.

## See also

- `cli/lib/src/app.dart` — `App` event loop and mode orchestration
- `cli/lib/src/app/frame_painter.dart` — per-frame TUI composition (`AppFramePainter`)
- `cli/lib/src/app/transcript_model.dart` — laid-out transcript, sticky scroll, and text selection
- `cli/lib/src/app/terminal_enhancements.dart` — capability probing and progressive terminal protocols
- `cli/lib/src/terminal/layout.dart` — output, floating overlay, divider, attachment strip, input, and B2 footer zones
- `cli/lib/src/rendering/tool_call_renderer.dart` — live in-place tool call and inline diff rendering
