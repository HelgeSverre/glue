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
| 6 | Single session-listing/lookup implementation | open | 4 impls: `SessionStore.listSessions` (canonical), `session_command.dart:29`, `session_command.dart:403`, `trace_command.dart:97`. ~60 LOC + 11 call sites. |
| 7 | Single `GLUE_HOME` resolver | open | `Environment.glueDir` (canonical) + `setup_command.dart:17`, `host_bundle.dart:259`, `glue_config.dart:274/304/316` (silently ignores `GLUE_HOME`). |
| 8 | One atomic-write + one dir-permission helper | open | `storage/file_utils.dart:atomicWrite` is canonical; `conversation_config_writer`, `mcp_config_writer` (×2), `credential_store` hand-roll it. `chmod` guarding duplicated 4×. |
| 9 | One YAML-surgical config writer | open | `McpConfigWriter` and `ConversationConfigWriter` share read→edit→validate→rename; two identical error types. |
| 10 | One table formatter for non-interactive output | open | `TableFormatter` exists; 6 hand-rolled column padders + 3 box-table renderers. ~150 LOC. |
| 11 | One box/frame renderer | open | `ui/box.dart` vs `ui/panel_modal.dart` (heavy/tape borders); `Box.heavy`/`Box.rounded` are dead. |
| 12 | Move POSIX `shQuote` to `glue_core` | open | 3 identical copies across three packages, because it lives in the topmost package. |
| 13 | One retry/backoff primitive | open | `llm/retry.dart` (full jitter stream) vs `mcp_client/connection_state.dart` (curve) vs 2 fixed-delay loops. |
| 14 | One SSE→JSON stream pipeline | open | Same 4-line closure in anthropic/openai/gemini clients. |
| 15 | One tool-registry builder | open | `ServiceLocator.create` (canonical) vs `cli/lib/src/acp/cli_acp_delegate.dart:69` (drifted: no web/skill/subagent tools) vs `cli/tool/e2e_parallel_subagents.dart:59`. |
| 16 | One provider-adapter registry | open | `GlueConfig.load` builds one, `ServiceLocator.create` discards and rebuilds it. |
| 17 | Collapse `/runtime` env re-derivation into the runtimes' `*Config.fromOptions`/diagnostics | open | `slash/runtime.dart:41` re-parses keys already owned by each runtime adapter; already drifted. |
| 18 | One conversation-transcript model | open | `NormalizedSessionEvent` (canonical), `SessionReplayEntry` (clone), `ShareEntry`, `ConversationEntry`; plus 7 magic strings repeated across 4–7 files. |
| 19 | One headless agent driver | open | `AgentRunner.runToCompletion` vs `App._runPrintMode`'s hand-rolled loop. |
| 20 | One char-offset ↔ display-column implementation | open | `App._colToCharOffset`/`_charOffsetToCol` re-derive `ansi_utils` cell walking. |
| 21 | One tool-schema encoder | open | `openai_responses_client.dart:77` inlines a fourth copy. |
| 22 | One JSONL span sink | open | `FileSink` vs `HttpTraceSink` differ only by prefix + filter. |
| 23 | One JSON-Lines reader with malformed-line tolerance | open | `SessionStore.loadConversation` vs `parseSpansJsonl`. |

## P3 — Structural (god objects, boundaries)

| # | Task | Status | Notes |
|---|------|--------|-------|
| 24 | Decompose `cli/lib/src/app.dart` (3 120 lines, 30+ responsibilities) into cohesive surface modules | in-progress | Terminal input, transcript selection, rendering, agent-event handling, tool approval, print mode, session resume, bash mode, MCP/subagent wiring. Existing seam: `cli/lib/src/app/` + `cli/lib/src/services/`. |
| 25 | Give `glue_harness` an explicit encapsulation policy | open | Barrel exports everything, incl. `service_locator`, `logging_http_client`, `models_generated`. |
| 26 | Canonical CLI exit codes + JSON envelope types | open | Magic numbers (64/70/78/130/1) and an inline map built twice. |
| 27 | Classify the 53 swallowing catches | open | Each needs a comment stating why the failure is ignorable, or must be handled. |
| 28 | Make `glue_harness` tests runnable without the CLI codegen step | open | `build_info.dart` is generated by `cli/tool/gen_build_info.dart`. |
| 29 | Pin the Dart SDK used by CI | open | `dart format` output differs between 3.12 and 3.13 on trailing-comma cases, so `just check` is red on the current local SDK while green in CI. |

## P4 — Enforcement (anti-regression)

| # | Task | Status | Notes |
|---|------|--------|-------|
| 30 | Register the `generated` subsystem in `check_layers.dart` | done | Was reported as unknown. |
| 32 | Break the `glue_strategies` → `glue_server` dependency inversion | done | Extracted `packages/glue_jsonrpc`; `glue_server` re-ranked `adapter`. |
| 31 | Add an architecture-rules checker for the invariants the type system cannot express | done | `cli/tool/check_architecture.dart`: banned files, single-owner rules for GLUE_HOME and atomic writes, plus empty-catch / env-read / console-write budgets. |
| 33 | Make `check_layers` cover packages, not only `cli/lib/src` | done | Ranks: core 0 → strategies 10 → harness 20 → adapter 25 → surface 30. |

## Blocked / needs a decision

| # | Item | Why blocked |
|---|------|-------------|
| B1 | ACP `CliAcpDelegate` owns a second session registry instead of using `SessionManager` | Wiring it changes ACP session persistence semantics (JSONL writes, resume). Needs a decision on whether ACP sessions are first-class persisted sessions. |
| B2 | Split `glue_harness` further (e.g. `glue_transport`) | Deferred in the existing plan; no second consumer yet. |
| B3 | Logging: introduce a structured console logger | Touches every user-facing string; needs a product call on output format stability. |
