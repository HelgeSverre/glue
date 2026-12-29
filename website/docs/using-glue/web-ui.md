# Web UI

`glue web` launches a local browser-based workspace backed by the same Glue harness, tools, runtimes, and session store as the terminal TUI. All static HTML, CSS, and JavaScript assets are compiled directly into the `glue` binary.

![Glue Web UI workspace showing project-grouped sessions, inline image attachment, unified diff, and live Context & Stats panel](/media/glue-web.png)

## Quick start

```bash
glue web
```

By default, Glue binds loopback `http://127.0.0.1:4583/` (`4-5-8-3` spells G-L-U-E on a phone keypad), generates a 256-bit random session token, prints the authenticated URL, and opens it in your default browser.

## Command reference

```text
glue web [--port N] [--host H] [--token T] [--no-open]
         [--model M] [--reasoning R] [--debug]
```

| Flag                | Default     | Purpose                                                                                             |
| ------------------- | ----------- | --------------------------------------------------------------------------------------------------- |
| `--port N`, `-p N`  | `4583`      | Port to bind. Pass `0` to pick an ephemeral port.                                                   |
| `--host H`          | `127.0.0.1` | Bind address. Non-loopback addresses (e.g. `0.0.0.0`) require `--token`.                            |
| `--token T`         | random      | Explicit session auth token. Randomly generated per launch when omitted; required on non-loopback.  |
| `--no-open`         | `false`     | Start the server without launching your default browser (`--open` is on by default).                |
| `--model M`, `-m M` | config      | Override the active `<provider>/<model>` for this launch.                                           |
| `--reasoning R`     | config      | Override reasoning effort (`auto`, `off`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`).      |
| `--debug`, `-d`     | `false`     | Enable debug observability sinks (including daily `http-YYYY-MM-DD.jsonl` traces) for the harness.  |

## Security & authentication

Every `glue web` launch is protected by a session token:

- **Token-to-cookie exchange:** Opening `http://<host>:<port>/?token=<token>` validates the token in constant time, sets an `HttpOnly; SameSite=Strict` cookie (`glue_web_session`), and redirects immediately to `/` so the secret never lingers in browser history or screenshots.
- **Authenticated assets & attachments:** `/app.css`, `/app.js`, `/ws`, and session image endpoints (`/sessions/<id>/attachments/<sha256>.<ext>`) all require the session cookie (or `Authorization: Bearer <token>` / `?token=`).
- **Same-origin WebSockets:** Upgrades to `/ws` verify that any browser `Origin` header matches the server's `Host`, blocking cross-origin tabs and DNS-rebinding attacks against loopback.
- **Non-loopback guard:** Binding `--host` to a non-loopback interface without `--token` refuses to start.

## Shared sessions & sidebar

Sessions created or resumed in `glue web` persist to the same `~/.glue/sessions/` directory as the interactive TUI and `glue session` CLI. Refreshing the page or opening another tab reattaches cleanly to the live session without racing on advisory locks.

The collapsible, drag-to-resize sidebar supports:

- **Grouping & density:** Group sessions by **Project** (workspace) or **Day**, and switch between **Compact** (single-line) and **Detailed** rows.
- **Transcript search:** Filter sessions by title or search across persisted `conversation.jsonl` transcript content with inline match snippets.
- **Session actions:** Start a new session (`⌘N`), rename inline (click the title, press `F2`, or run `/rename`), fork from any user message (`Fork` button), and delete with two-step confirmation.

## Composer, images & follow-up queueing

- **Multimodal images:** Paste screenshots directly from the clipboard, drag-and-drop image files onto the composer, or pick files with the attachment button (`.png`, `.jpg`, `.jpeg`, `.webp`, `.gif` up to 10 MB). Attached images show thumbnail previews before sending, render inline in user messages, and open in a full-size lightbox on click.
- **Follow-up queueing:** While a turn is streaming, you can keep typing and submit follow-up messages. Queued prompts appear in the queue strip, run FIFO when the current turn finishes, and clear cleanly if you cancel.
- **Slash commands:** The composer includes slash-command autocomplete for commands like `/model`, `/reasoning`, `/compact`, `/context`, `/rewind`, `/rename`, `/skills`, and `/approve`.

## Live Context & Stats card

Toggle the collapsible **Context & Stats** card from the top bar (`⌘.`) to inspect live session health while you work:

- **Context breakdown:** Live `/context` attribution across system prompt, project guidance, skills index, eager vs. deferred tools, conversation tokens, and compaction headroom.
- **Touched files:** Tracks files read or modified during the active session.
- **Checkpoints & `/rewind`:** Lists pre-turn file-edit snapshots captured from `write_file` and `edit_file` calls so you can restore workspace edits back to any checkpoint directly from the card (or via `/rewind`).

## Skills & provider authentication

- **`/skills` modal:** Open the Skills dialog (or run `/skills [name|diagnostics]`) to browse, filter, and activate discovered Agent Skills, and inspect cause-grouped discovery diagnostics.
- **In-browser provider auth:** `glue web` starts even if no provider credentials are configured yet. Open the **Providers** dialog to enter API keys, run OAuth device-code sign-in (such as GitHub Copilot), test connections, or disconnect stored credentials in `~/.glue/credentials.json`.

![Glue Web UI Skills modal showing discovered project skills, filter input, and activation control](/media/glue-web-skills.png)

## See also

- [Interactive Mode](./interactive-mode.md) — terminal TUI commands and keybindings
- [Sessions & Resume](./sessions.md) — shared `~/.glue/sessions/` storage, forking, and `/rewind`
- [Models & Providers](./models-and-providers.md) — adapters, reasoning effort, and credentials
- [Skills](../advanced/skills.md) — skill discovery and activation
