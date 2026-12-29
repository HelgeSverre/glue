# Interactive Mode

Glue runs as an interactive terminal UI. Type messages, run slash commands, attach files or images, or switch into bash mode (`!`). Responses stream in real time, independent tool calls execute in parallel, and you can queue follow-up prompts while the agent is busy.

![Glue interactive TUI showing live thinking, in-place tool calls, syntax-colored inline diff, and minimal B2 status footer](/media/glue-tui-chat.png)

## Slash Commands

| Command     | Aliases    | Description                                                                        |
| ----------- | ---------- | ---------------------------------------------------------------------------------- |
| `/approve`  |            | Toggle approval mode (`confirm` ↔ `auto`)                                          |
| `/clear`    |            | Clear conversation history                                                         |
| `/compact`  |            | Compact older conversation turns into a checkpoint (optional focus instructions)   |
| `/config`   |            | Open `config.yaml` in `$EDITOR`, or initialize it with `/config init`              |
| `/context`  |            | Show token breakdown across system, guidance, skills, tools, and conversation      |
| `/copy`     |            | Copy the last assistant response to the clipboard                                  |
| `/debug`    |            | Toggle debug mode (verbose HTTP + span logging)                                    |
| `/exit`     | `/quit`    | Exit Glue (also accepts hidden alias `/q`)                                         |
| `/help`     |            | Show available commands and keybindings                                            |
| `/history`  |            | Browse turn history or fork by index/query                                         |
| `/mcp`      |            | Open the MCP status panel or run subcommands (`list`, `tools`, `reconnect`, `auth`)|
| `/model`    |            | Switch model (no args = picker, with arg = fuzzy switch or `@profile`)             |
| `/open`     |            | Open a Glue directory in your file manager                                         |
| `/paste`    |            | Attach a clipboard image to your next prompt, or `/paste clear` to drop pending    |
| `/paths`    |            | Show Glue data paths (config, sessions, logs, skills, cache)                       |
| `/provider` |            | Manage providers (`list`, `add`, `remove`, `test`)                                 |
| `/reasoning`|            | Set model reasoning effort (`auto`…`max`) or `/reasoning thoughts <on\|off>`       |
| `/recap`    | `/summary` | Summarize the current session in one line                                          |
| `/rename`   |            | Rename the current session                                                         |
| `/resume`   |            | Resume a session (picker or by ID/query)                                           |
| `/rewind`   |            | Undo workspace file edits from recent turns (`last` or `<checkpoint-id>`)          |
| `/runtime`  |            | Show the active execution runtime                                                  |
| `/session`  |            | Show current session info, or `/session copy` to copy the session ID               |
| `/share`    |            | Export session as `html`, `md`, `gist`, or `download [html\|md]`                   |
| `/skills`   |            | Open the skills sheet, activate `<name>`, or inspect `/skills diagnostics`         |
| `/tools`    |            | List available tools                                                               |
| `/usage`    |            | Show token usage for this session (per role: main, subagent, title, compaction)    |

## Keybindings

| Key                         | Action                                                                                          |
| --------------------------- | ----------------------------------------------------------------------------------------------- |
| `Enter`                     | Submit prompt (or accept exact completion)                                                      |
| `Shift+Enter` / `\`+`Enter` | Insert a newline in multiline input                                                             |
| `Home` / `Ctrl+A`           | Move cursor to start of line                                                                    |
| `End` / `Ctrl+E`            | Move cursor to end of line                                                                      |
| `Ctrl+U`                    | Clear from cursor to start of line                                                              |
| `Ctrl+K`                    | Kill from cursor to end of line                                                                 |
| `Ctrl+W` / `Alt+Backspace`  | Delete previous word                                                                            |
| `Alt+Left` / `Alt+Right`    | Move cursor one word left / right                                                               |
| `Up` / `Down`               | Move across multiline input lines, or navigate input history at top/bottom                      |
| `Tab`                       | Accept autocomplete suggestion                                                                  |
| `PageUp` / `PageDown`       | Scroll transcript output (detaches sticky scroll)                                               |
| `Ctrl+End`                  | Jump to bottom of transcript and resume sticky auto-scroll                                      |
| `Ctrl+Shift+C`              | Copy active transcript selection to clipboard                                                   |
| `Shift+Tab`                 | Toggle approval mode (`confirm` ↔ `auto`)                                                       |
| `Escape`                    | Layered cascade: clear selection → dismiss overlay/modal → pop last pending image → cancel run  |
| `Ctrl+C`                    | Cancel active generation or bash command (double-tap while idle to exit)                        |
| `Ctrl+D`                    | Exit Glue when the input buffer is empty                                                        |

## Interface & Streaming Experience

- **Minimal B2 status footer:** A hairline divider above the composer and a quiet un-filled metadata row underneath — showing status dot/spinner, active model, and reasoning effort on the left, and approval mode, truncated `cwd`, pending image count (`N img`), queued follow-ups (`N queued`), scrollback offset (`↑N`), MCP health alerts (`MCP:N🔑` / `MCP:N⚠`), context gauge, and token count on the right.
- **Adaptive dark/light palette:** `SurfacePalette` defaults to obsidian/slate dark chrome and automatically flips to a light stone palette when the terminal reports a light color scheme (`CSI ? 996 n` / `CSI ? 2031 h`).
- **Floating overlays & sheets:** `/`, `@`, and `!` shell autocomplete render as zero-layout-shift floating overlays, `/skills` opens a bottom floating obsidian sheet with a detail pane and inline diagnostics (`Tab` / `Ctrl+D`), and modals (`/model`, `/resume`, `/provider`, `/mcp`, `/history`, `/rewind`, `/reasoning`, `/help`) share the same chrome.
- **Sticky auto-scroll:** The transcript stays pinned to the tail during streaming. Scrolling up with `PageUp` or mouse wheel detaches smoothly and shows `↑N` in the footer; `Ctrl+End` jumps back to the bottom and re-enables follow-tail.
- **Pinned prompt image strip:** Images attached via `/paste`, terminal image paste, or `@image` file references stay pinned directly above the prompt (with inline thumbnail previews where supported) until you submit.
- **Follow-up queueing while streaming:** While the agent is streaming or running a tool, you can continue typing and press `Enter` to enqueue follow-up prompts (or run quick slash commands). Queued messages show as `N queued` in the footer and drain FIFO once the active turn finishes.

## Progressive Terminal Features

On startup, Glue sends a single batched capability probe (fenced by `DA1`) and enables modern protocols only when the active terminal reports support, falling back cleanly on basic terminals and multiplexers:

- **Inline images (Kitty Graphics Unicode placeholders):** Supported on Helge Terminal, Kitty, Ghostty, and WezTerm for thumbnail previews in the pinned prompt attachment strip and transcript.
- **Synchronized frames (DEC-2026):** Wraps screen updates in synchronized output blocks to eliminate tearing and flicker while streaming.
- **Rich clipboard paste (OSC 5522):** Receives native clipboard text and raster image pastes directly from supporting terminals (complementing `/paste`).
- **Unfocused notifications (OSC 99):** Sends desktop notifications when long-running turns finish or wait for tool approval while the terminal is unfocused, and auto-dismisses them on refocus.
- **Pointer & cursor shapes (OSC 22 / DECSCUSR):** Updates mouse pointer and cursor styles contextually across interactive regions.
- **Text sizing width locks (OSC 66):** Locks overlay glyph cell widths on Helge Terminal and Kitty ≥ 0.40.
- **Glyph coverage probing (OSC 7771):** Checks font support for Nerd Font icons (such as folder glyphs in `@` autocomplete) and falls back cleanly to standard symbols/emoji when uncovered.
- **File downloads (OSC 1337):** Powers `/share download [html|md]` to hand exported transcripts straight to supporting terminals (such as Helge Terminal or iTerm2) via a native save dialog, falling back to writing into the current directory otherwise.

## See also

- [Web UI](./web-ui.md) — browser-based session workspace (`glue web`)
- [File References](./file-references.md) — `@file` and `@image` attachments
- [SlashCommands](/api/commands/slash-commands)
- [TextAreaEditor](/api/input/text-area-editor)
