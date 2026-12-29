# ADR 0002 — ACP sessions are ephemeral; the client owns the transcript

- **Status:** accepted
- **Date:** 2026-11-29
- **Supersedes:** the open question in `task-pool.md` (B1)

## Context

`CliAcpDelegate` builds a per-session `AgentCore` and keeps it in its own
`Map<String, _AcpSession>`, never touching `SessionManager`, `SessionStore` or
`conversation.jsonl`. Every other surface (the TUI, `--print`) persists through
the harness.

That looked like an oversight, and it was recorded as blocked on a product
decision: should editor sessions show up in `glue session list` and
`glue --resume`?

Two facts settle it:

1. **ACP already has a session lifecycle.** The protocol defines `session/new`,
   `session/prompt`, `session/cancel` and `session/close`, and the *client*
   (the editor) owns the conversation UI and its history. An ACP session is a
   live conversation between two processes, not a saved document.
2. **Two writers would fight.** Persisting would give every editor restart a new
   `~/.glue/sessions/<id>/` directory, hold the advisory lock the TUI uses for
   `--resume`, and make `glue session list` a mix of human and machine
   sessions with no way to tell them apart.

## Decision

ACP sessions are **ephemeral by default**. Unless explicitly opted in, they are
not written to the session store, do not acquire the session lock, and do not
appear in `glue session list`, `glue --resume`, or `glue web`.

Operators who want editor sessions persisted alongside CLI/Web transcripts may
opt in via `glue acp --persist` (`CliAcpDelegate(persistSessions: true)`),
which lazily creates a `SessionManager` store on the first prompt (including
image attachments) and releases its advisory lock on `session/close` / `dispose`.

What the delegate shares with the TUI and Web UI so surfaces cannot drift:

- `buildCoreTools` plus per-session MCP servers (`params.mcpServers`),
- `PermissionGate` with the same approval semantics,
- `AppServices` (config, credentials, catalog, workspace, executor,
  observability, skills) from the single composition root,
- `AgentCore` and the `AgentEvent` stream.

## Consequences

- Ephemeral remains the default so editor restarts never silently litter
  `~/.glue/sessions/` or contend for advisory locks.
- Passing `glue acp --persist` cleanly opts into full session persistence and
  cross-surface visibility (`glue session list`, `glue --resume`, `glue web`).
- Both modes are documented in `cli_acp_delegate.dart` and pinned in
  `cli/test/acp/cli_acp_delegate_test.dart`.

## Alternatives rejected

- **Persist every ACP session.** Litters the store, holds locks, no way for a
  user to distinguish sessions they started.
- **Persist only "long" ACP sessions.** Needs a heuristic (turns? wall clock?)
  and still pollutes the list.
