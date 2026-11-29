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

ACP sessions are **ephemeral**. They are not written to the session store, do
not acquire the session lock, and do not appear in `glue session list` or
`--resume`.

The delegate therefore keeps its own registry. That is not a bypass of
`SessionManager`; it is the correct owner for sessions whose lifetime is the
protocol connection.

What the delegate *does* share with the TUI, so the two surfaces cannot drift:

- `buildCoreTools` for the tool set (ADR-0003 note in the architecture map),
- `PermissionGate` with the same approval semantics,
- `AppServices` (config, credentials, catalog, workspace, executor,
  observability, skills) from the single composition root,
- `AgentCore` and the `AgentEvent` stream.

## Consequences

- If durable editor sessions are wanted later, the right shape is an explicit
  client-driven `session/save` extension that the delegate maps onto
  `SessionManager` — not implicit persistence on `session/new`.
- `glue doctor`/`glue session …` remain purely about human TUI sessions.
- The invariant is documented in `cli_acp_delegate.dart` and pinned by a test
  that asserts the delegate constructs no `SessionManager`.

## Alternatives rejected

- **Persist every ACP session.** Litters the store, holds locks, no way for a
  user to distinguish sessions they started.
- **Persist only "long" ACP sessions.** Needs a heuristic (turns? wall clock?)
  and still pollutes the list.
