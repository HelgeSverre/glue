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
| 10 | One table formatter for non-interactive output | done | Flat lists use `formatColumns` (4 commands migrated). The two remaining tables are not duplicates: `usage_report` is the only box-drawn table in stdout, and the markdown renderer's pipe tables take pre-rendered ANSI spans with no outer border — a different contract. Nothing to delete, so no abstraction was invented. |
| 11 | One box/frame renderer | done | `renderBorder` delegates to `Box`; only the tape fill is its own function. `Box.rounded` remains an unused glyph table (data, not an implementation). |
| 12 | Move POSIX `shQuote` to `glue_core` | done | One implementation plus the tilde-aware `shQuotePath`, available to every layer. |
| 13 | One retry/backoff primitive | done (no shared abstraction) | The three delays are different *policies*, not copies: `llm/retry.dart` uses **full jitter** (`random(0, cap)`) so concurrent requests cannot stampede — a ~0 ms retry is fine for an idempotent request; `mcpBackoff` uses **additive jitter** on a floored base, because a reconnect timer that could fire at 0 ms would busy-loop; `_readCidWithRetry` is a fixed-interval *poll*, not a backoff. They share one line (`base << attempt`, clamped). A shared helper would need a jitter-mode parameter and each caller would still own its policy. |
| 14 | One SSE→JSON stream pipeline | done | `decodeSseJson` in `llm/sse.dart`. |
| 15 | One tool-registry builder | done | `buildCoreTools` in `glue_harness/src/agent/tool_registry.dart`; the ACP/TUI difference is now explicit. |
| 16 | One provider-adapter registry | done | `buildProviderAdapters` in `glue_strategies/src/providers/provider_registry.dart`. |
| 17 | Collapse `/runtime` env re-derivation into the runtimes' `*Config.fromOptions` | done | Each case calls the adapter's parser. |
| 18 | One conversation-transcript model | done | `SessionReplayEntry`/`SessionReplayKind` deleted; `SessionReplay` carries `NormalizedSessionEvent`. `ShareEntry`/`ConversationEntry` remain because they are render-target types, not event models. |
| 19 | One headless agent driver | done (two drivers, deliberately) | `AgentRunner.runToCompletion` returns text for a *subagent*: static approval policy, no session log, no stdout, no signals. `PrintRunner` is a process contract: stdout/JSON envelope, per-tool session persistence, SIGINT, exit codes. They share the shape of the `switch` over `AgentEvent` and nothing else; merging needs ~6 hooks to save ~15 lines of switch, and each hook would be used by exactly one caller. |
| 20 | One char-offset ↔ display-column implementation | done | `plainColumnToOffset`/`plainOffsetToColumn` in `ansi_utils`, on the shared `_walkCells` tokenizer. |
| 21 | One tool-schema encoder | done | `openAiParameters` + `OpenAiResponsesToolEncoder`. |
| 22 | One JSONL span sink | done | `JsonlFileSink(logsDir, prefix, {include})`. |
| 23 | One JSON-Lines reader with malformed-line tolerance | done | `parseJsonlObjects` in `core/jsonl.dart`. |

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
| 24 | Decompose `cli/lib/src/app.dart` (3 120 → 2 365 lines) into cohesive surface modules | done (seam reached) | Extracted: headless driver, transcript layout + selection, block projection, status line, bash mode, tool-call UI registry, approval mode. **Accepted as remaining:** `_handleAgentEvent`/`_handleTerminalEvent` are the controller's orchestration — they translate an event stream into the state the extracted owners now hold. Before those extractions the handler mutated unowned state (the entropy); now it delegates. Splitting the switch further would move complexity, not remove it. Revisit only if a second surface needs the same reducer. |
| 25 | Give `glue_harness` an explicit encapsulation policy | done | Policy documented in the barrel: it *is* the package API, `src/` is internal, `cli/lib/glue.dart` is the curated surface barrel. No pre-emptive removals. |
| 26 | Canonical CLI exit codes + JSON envelope types | done | `ExitCodes` + `PrintEnvelope`. |
| 27 | Classify the 53 swallowing catches | done | 34 zero-statement catches → `bestEffort`; the rest already carried a reason. Now a hard rule, not a budget. |
| 28 | Make `glue_harness` tests runnable without the CLI codegen step | done | `BuildInfo` moved into `cli`; no package below the surface imports generated build metadata. |
| 29 | Pin the Dart SDK used by CI | done | All four workflows pin `3.14.1`; tree formatted with it; gate is green and reproducible. |

## P4 — Enforcement (anti-regression)

| # | Task | Status | Notes |
|---|------|--------|-------|
| 30 | Register the `generated` subsystem in `check_layers.dart` | done | Was reported as unknown. |
| 32 | Break the `glue_strategies` → `glue_server` dependency inversion | done | Extracted `packages/glue_jsonrpc`; `glue_server` re-ranked `adapter`. |
| 31 | Add an architecture-rules checker for the invariants the type system cannot express | done | `cli/tool/check_architecture.dart`: banned files, single-owner rules for GLUE_HOME and atomic writes, entropy budgets, and per-file line budgets for the five known god objects. |
| 33 | Make `check_layers` cover packages, not only `cli/lib/src` | done | Ranks: core 0 → strategies 10 → harness 20 → adapter 25 → surface 30. |

## Decisions taken (were blocked)

| # | Item | Disposition |
|---|------|-------------|
| B1 | ACP sessions bypassed `SessionManager` | **Accepted as design** — ACP sessions are ephemeral; the client owns the transcript. ADR-0002, documented in the delegate and pinned by a test that asserts `createSession` writes nothing to the session store. |
| B2 | Split `glue_harness` further (e.g. `glue_transport`) | **Rejected for now.** The Deletion Test: no second consumer exists, so the package would be a rename, not a boundary. Revisit when a second transport consumer appears. |
| B3 | Structured console logger | **Deferred.** Remaining library-layer writers (4) each prefix by subsystem (`[glue bootstrap]`, `[modal sidecar]`), which carries information a generic `glue:` prefix would lose; the `console-writers` ratchet stops growth. A real logger needs levels, sinks and a format contract — a product decision, not a refactor. |
