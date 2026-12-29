# Sessions & Resume

Every interactive CLI and Web UI conversation is automatically saved to disk. You can resume, fork, rewind, validate, or share any past session without losing context.

## Storage

Sessions are stored in `~/.glue/sessions/{timestamp}-{id}/` with these files:

| File / Directory            | Contents                                                                                                                   |
| --------------------------- | -------------------------------------------------------------------------------------------------------------------------- |
| `meta.json`                 | Session ID, schema version (`meta-v5`), working directory, model, provider, title, and start/end timestamps                |
| `conversation.jsonl`        | Line-delimited event log (`conversation-event-v1`: messages, tool calls, results, subagent events, compaction checkpoints) |
| `state.json`                | Mutable per-session state (e.g. Docker mounts in use)                                                                      |
| `attachments/<sha256>.<ext>`| Content-addressed raster image sidecars (`.png`, `.jpg`, `.webp`, `.gif`, ≤ 10 MB, owner-only permissions) for multimodal turns |
| `tool-outputs/<callId>.txt` | Spilled unmodified raw outputs from oversized tool results exceeding `context.tool_output_max_chars` / `tool_output_max_lines` |
| `runtime.mbox`              | Cloud-runtime only: agent's workspace changes as a `git format-patch` mbox                                                 |
| `runtime.mbox.meta.json`    | Cloud-runtime only: sidecar with runtime ID, sandbox ID, bootstrap SHA, capture metadata                                   |

Keeping image blobs in `attachments/` and oversized tool results in `tool-outputs/` keeps `conversation.jsonl` lightweight for fast session listing, full-text search, and replay while letting the agent inspect spilled tool output slices with `read_file` or `grep`.

For cloud runtimes (Daytona, Sprites, Modal), `runtime.mbox` is written at session shutdown and can be applied back to your host workspace. See [Session Patches](/docs/using-glue/session-patches) for the full workflow.

## Resuming a Session

`--resume` (or `-r`) is a flag — when given a positional value, Glue normalizes it to an internal `--resume-id=<id>`. The forms below all work:

| Method                                    | Description                                  |
| ----------------------------------------- | -------------------------------------------- |
| `glue --resume`                           | Open the session picker at startup           |
| `glue -r`                                 | Same, short form                             |
| `glue --resume <session-id>`              | Resume a specific session by its ID          |
| `glue --resume <session-id> "new prompt"` | Resume a session and immediately send prompt |
| `glue --continue`                         | Auto-resume the most recent session          |
| `/resume`                                 | Open the session picker during a session     |
| `/resume <id-or-query>`                   | Resume by ID or fuzzy query during a session |

::: tip
Use `glue --continue` to pick up exactly where you left off. This is useful when you need to restart your terminal or switch machines.
:::

## Forking, Rewinding & Sharing

- **Forking (`/history`):** Run `/history` inside a session to browse previous turns and fork a new session from any turn index or query (in `glue web`, click **Fork** on any user message). Referenced `attachments/` blobs are copied into the forked session directory so forks stay self-contained even if the original session is deleted.
- **Rewinding file edits (`/rewind`):** Glue captures pre-turn file snapshots automatically whenever `write_file` or `edit_file` modifies the workspace. Run `/rewind` (picker), `/rewind last`, or `/rewind <checkpoint-id>` (or use the Context & Stats card in `glue web`) to restore edited files and delete files created during those turns.
- **Sharing transcripts (`/share`):** Export the current session with `/share` (or `/share html`), `/share md`, `/share gist` (publishes a GitHub Gist), or `/share download [html|md]` (offers a native terminal save dialog via OSC 1337, falling back to writing in the current directory). HTML exports inline persisted `attachments/` images as self-contained base64 `data:` URIs.

## Cross-surface Sessions (Web UI & ACP)

- **`glue web`:** The [Web UI](./web-ui.md) reads and writes the same `~/.glue/sessions/` store as the terminal TUI, so you can start a session in the terminal and continue it in the browser (or vice versa).
- **`glue acp --persist`:** Editor sessions launched via [`glue acp`](../advanced/acp-server.md) are ephemeral by default (the editor owns the transcript). Pass `--persist` (`glue acp --persist`) to save ACP sessions to `~/.glue/sessions/` lazily on first prompt so they appear in `glue session list`, `glue --resume`, and `glue web`.

## `glue session` CLI

Inspect, validate, and apply cloud patches from the command line:

```sh
glue session list                         # list saved sessions (newest first)
glue session show <id>                    # show session metadata and patch summary
glue session diff <id>                    # print captured cloud-runtime patch
glue session apply <id>                   # apply cloud-runtime patch to a git branch
glue session export <id>                  # export captured patch to a file
glue session validate <id-or-path>        # validate meta.json and conversation.jsonl against schemas
glue session validate --all [--json]      # validate every session under ~/.glue/sessions/
```

## See also

- [Web UI](./web-ui.md) — shared browser workspace
- [Session Patches](./session-patches.md) — applying `runtime.mbox` from cloud runtimes
- [SessionStore](/api/storage/session-store)
- [SessionState](/api/storage/session-state)
- [SessionManager](/api/session/session-manager)
