# Architecture Governance — Task Pool

Status legend: `open` · `in-progress` · `done` · `blocked` (needs a
product/architecture decision — recorded, not executed).

Ordering is by (removable complexity × number of call sites) / risk.
Every task must close the loop: migrate all callers, delete the old
implementation, add an anti-regression check where the invariant is
mechanically expressible, and record the round in `progress.md`.

## P1 — Dead parallel contracts (pure deletion)

| # | Task | Status | Notes |
|---|------|--------|-------|
| 1 | Delete the unwired `SessionEvent` / `SessionCommand` vocabulary in `glue_core` | done | No production producer or consumer. `AgentEvent` + `session_event_normalizer` are the live event model. ADR-0001. |
| 2 | Delete `glue_server/src/acp/event_mapping.dart` (SessionEvent→ACP), superseded by `agent_event_mapping.dart` | done | Only referenced by its own test. |
| 3 | Delete `ScreenBuffer` (`cli/lib/src/terminal/screen_buffer.dart`) | done | Zero references repo-wide. |
| 4 | Drop the unused `dart_mappable` mapping from `McpConfig`/`McpServerSpec` (≈1 500 generated lines) | done | Only consumer is `copyWith(enabled:)` in `pool.dart`; replaced with an explicit hand-written `copyWith`. Real (de)serialisation is `parseMcpConfig` + `McpConfigWriter` — the mapper was a second, untested serialisation shape. |
| 5 | Delete `ErrorEvent`, `TokenUsage`, `FileReference`, `Attachment`, `SessionMetricsSnapshot`, `ToolResultSnapshot` | done | All were only reachable through the deleted session vocabulary. |

## P2 — Canonical implementation (one way to do it)

| # | Task | Status | Notes |
|---|------|--------|-------|
| 6 | Single session-listing/lookup implementation | done | `SessionStore.listSessions` + new `SessionStore.findSession`; `session_command` and `trace_command` delegate. |
| 7 | Single `GLUE_HOME` resolver | done | `glue_core`'s `resolveGlueDir`; `Environment`, `GlueConfig`, `setup`, `completions` and the runtime bootstrap all use it. |
| 8 | One atomic-write + one dir-permission helper | done | `atomicWrite` is now exported and used by every writer; `chmod` guarding remains in `file_utils` + credential store by design. |
| 9 | One YAML-surgical config writer | done | `ConfigYamlWriter`; both writers keep only their semantic operations, one `ConfigWriteError`. |
| 10 | One table formatter for non-interactive output | in-progress | Flat lists use `rendering/columns.dart` (`formatColumns`), migrated for mcp list/auth-status, catalog list and session list. Remaining: the bordered box tables (`usage_report._renderTable`, `markdown_renderer` pipe tables). |
| 11 | One box/frame renderer | open | `ui/box.dart` vs `ui/panel_modal.dart` (heavy/tape borders); `Box.heavy`/`Box.rounded` are dead. |
| 12 | Move POSIX `shQuote` to `glue_core` | done | One implementation plus the tilde-aware `shQuotePath`, available to every layer. |
| 13 | One retry/backoff primitive | open | `llm/retry.dart` (full jitter stream) vs `mcp_client/connection_state.dart` (curve) vs 2 fixed-delay loops. |
| 14 | One SSE→JSON stream pipeline | done | `decodeSseJson` in `llm/sse.dart`. |
| 15 | One tool-registry builder | done | `buildCoreTools` in `glue_harness/src/agent/tool_registry.dart`; the ACP/TUI difference is now explicit. |
| 16 | One provider-adapter registry | done | `buildProviderAdapters` in `glue_strategies/src/providers/provider_registry.dart`. |
| 17 | Collapse `/runtime` env re-derivation into the runtimes' `*Config.fromOptions`/diagnostics | open | `slash/runtime.dart:41` re-parses keys already owned by each runtime adapter; already drifted. |
| 18 | One conversation-transcript model | done | `SessionReplayEntry`/`SessionReplayKind` deleted; `SessionReplay` carries `NormalizedSessionEvent`. `ShareEntry`/`ConversationEntry` remain because they are render-target types, not event models. |
| 19 | One headless agent driver | in-progress | The loop is out of `App` and behind `PrintRunRequest`, but still separate from `AgentRunner.runToCompletion`. Merging them needs `AgentRunner` to expose tool-execution + logging hooks; blocked on deciding whether `--print`'s per-tool session logging belongs in the runner. |
| 20 | One char-offset ↔ display-column implementation | done | `plainColumnToOffset`/`plainOffsetToColumn` in `ansi_utils`, on the shared `_walkCells` tokenizer. |
| 21 | One tool-schema encoder | open | `openai_responses_client.dart:77` inlines a fourth copy. |
| 22 | One JSONL span sink | open | `FileSink` vs `HttpTraceSink` differ only by prefix + filter. |
| 23 | One JSON-Lines reader with malformed-line tolerance | open | `SessionStore.loadConversation` vs `parseSpansJsonl`. |

## P3 — Structural (god objects, boundaries)

The five files in `_fileLineBudgets` (`cli/tool/check_architecture.dart`) may
only shrink; adding a line to one fails `just check` until it is decomposed or
the budget note is justified in review.

Ordering note: the remaining `app.dart` seams (task #24) all depend on the
transcript being rebuilt as a per-frame shadow inside `_doRender`, so the
render/layout boundary has to be settled before selection and input handling
move out.

| # | Task | Status | Notes |
|---|------|--------|-------|
| 24 | Decompose `cli/lib/src/app.dart` (3 120 → 2 410 lines) into cohesive surface modules | in-progress | Done: headless driver (`app/print_runner.dart`), transcript layout + selection (`app/transcript_model.dart`), block projection (`app/transcript_projection.dart`), status line (`ui/status_bar.dart`), bash mode (`app/bash_runner.dart`). Remaining: `_handleTerminalEvent` (234), `_handleAgentEvent` (201), tool-approval UI (~140), session/title management. |
| 25 | Give `glue_harness` an explicit encapsulation policy | open | Barrel exports everything, incl. `service_locator`, `logging_http_client`, `models_generated`. |
| 26 | Canonical CLI exit codes + JSON envelope types | open | Magic numbers (64/70/78/130/1) and an inline map built twice. |
| 27 | Classify the 53 swallowing catches | open | Each needs a comment stating why the failure is ignorable, or must be handled. |
| 28 | Make `glue_harness` tests runnable without the CLI codegen step | done | `BuildInfo` moved into `cli`; no package below the surface imports generated build metadata. |
| 29 | Pin the Dart SDK used by CI | open | `dart format` output differs between 3.12 and 3.13 on trailing-comma cases, so `just check` is red on the current local SDK while green in CI. |

## P4 — Enforcement (anti-regression)

| # | Task | Status | Notes |
|---|------|--------|-------|
| 30 | Register the `generated` subsystem in `check_layers.dart` | done | Was reported as unknown. |
| 32 | Break the `glue_strategies` → `glue_server` dependency inversion | done | Extracted `packages/glue_jsonrpc`; `glue_server` re-ranked `adapter`. |
| 31 | Add an architecture-rules checker for the invariants the type system cannot express | done | `cli/tool/check_architecture.dart`: banned files, single-owner rules for GLUE_HOME and atomic writes, entropy budgets, and per-file line budgets for the five known god objects. |
| 33 | Make `check_layers` cover packages, not only `cli/lib/src` | done | Ranks: core 0 → strategies 10 → harness 20 → adapter 25 → surface 30. |

## Blocked / needs a decision

| # | Item | Why blocked |
|---|------|-------------|
| B1 | ACP `CliAcpDelegate` owns a second session registry instead of using `SessionManager` | Wiring it changes ACP session persistence semantics (JSONL writes, resume). Needs a decision on whether ACP sessions are first-class persisted sessions. |
| B2 | Split `glue_harness` further (e.g. `glue_transport`) | Deferred in the existing plan; no second consumer yet. |
| B3 | Logging: introduce a structured console logger | Touches every user-facing string; needs a product call on output format stability. |
