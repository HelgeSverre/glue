# Architecture Governance — Progress Log

Newest round first. Each round records: scope, evidence, what was
deleted, verification, and the anti-regression check added.

**Baseline** (measured on `main` @ `89c1c73`, Dart 3.12.0):

- `dart analyze --fatal-infos` → clean.
- `check_layers --strict` → clean (but `generated/` reported as unknown).
- `dart test` → green in all six packages (harness needs `just build-info` first).
- `dart format --set-exit-if-changed` → **14 test files drift** on Dart 3.12;
  they are formatted with 3.13's formatter. Pre-existing on `main`. Tracked as
  task #29 (pin the SDK) rather than churned.
- Human-facing logging is not centralized: 102 `stderr.writeln` + 76
  `stdout.writeln` across 17 files, no logger.

---

## Round 13 — Ratchet the god objects

**Scope.** Nothing stopped `app.dart` (or any file) from growing back. The
decomposition work was advisory: a new feature could add 300 lines to the
controller and no check would object.

**Changed.** `check_architecture` now enforces per-file line budgets:

| File | Budget | Why it is still one file |
|---|---|---|
| `cli/lib/src/app.dart` | 2 415 | TUI controller; actively decomposed (task #24) |
| `glue_harness/src/session/session_manager.dart` | 872 | session lifecycle + replay + titles + stats |
| `glue_strategies/src/mcp_client/oauth.dart` | 867 | discovery/registration/PKCE state machine |
| `cli/lib/src/commands/mcp_command.dart` | 778 | add/remove/tools/auth/list in one command file |
| `cli/lib/src/doctor/doctor.dart` | 711 | checks for every subsystem |

Growth fails the build with "decompose it instead of raising the budget", and
any *unbudgeted* file over 800 lines fails too — so a new god object cannot
land quietly. Files that shrink report the new number so the budget gets
lowered in the same PR.

**Verification.** `check_architecture --strict` clean; the budgets match the
current tree exactly, so the next line added to any of these five files fails.

---

## Round 12 — Extract bash mode

**Scope.** `! command` handling lived in the app controller: mode
transitions, `startStreaming`, two concurrent stream drains, a 256 KB output
cap, an observability span, a run handle for cancellation, and three result
entries.

**Changed.** `BashRunner` (`app/bash_runner.dart`) owns the execution:
`run(command) → BashOutcome` (`BashCompleted` / `BashCancelled` /
`BashFailed` — it never throws), concurrent draining so a child can never
block on a full pipe, the retention cap, the span (ended at most once through
`Observability.endSpanOnce`) and `cancel()`. The surface keeps the mode
transition and the three transcript entries, and reports cancellation
immediately so a stubborn child still produces feedback.

`_blockingBashOutputCapChars` and `_collectCappedOutput` are gone from `App`;
`BashRunner` is testable against a fake `CommandExecutor`, which is how the
8 new cases (output ordering, ANSI strip, cap-and-keep-draining, start
failure, cancel mid-run, cancel-before-start, double cancel) are written.

`app.dart`: 2 490 → 2 410 lines.

**Verification.** Full CLI suite green (1 840 tests); layers + architecture
checks clean.

---

## Round 11 — Extract the render pipeline out of `App`

**Scope.** The last tangled state in the surface was the *transcript shadow*:
four parallel lists (`_plainOutputLines`, `_outputLineAnchors`,
`_blockPlainText`, `_blockOrder`) plus `_outputLineGroups`, `_selection`,
`_dragState`, `_clickChain` and `_scrollOffset`, all rebuilt inside `_doRender`
and read from 14 selection methods. Because they were rebuilt at paint time,
a mouse coordinate only meant something against the previous frame, and that
invariant was implicit.

**Changed, part 1 — `TranscriptModel` (`cli/lib/src/app/transcript_model.dart`).**

Owns the laid-out transcript: ANSI rows, plain shadows, a
`(blockId, plainTextOffset)` anchor per row, an opaque per-row tag, the
viewport it was painted into, the scroll offset, the drag/click gesture state
and the selection. Intent-level API: `beginFrame`/`addBlock`/`addUnselectableRows`
/`endFrame`, `firstVisibleLine`, `positionAt`, `tagAt`, `handlePress`/
`handleMotion`/`handleRelease` (returning `TranscriptReleaseCopy` /
`Toggle(tag)` / `None`), `applyHighlight`, `selectedText`,
`rebindBlockId`, `clearSelection`.

`_outputLineGroups` is deleted — group rows carry the group as a tag, and
`tagAt` reads it back. `_scrollOffset` moved in, so clamping happens where the
transcript length is known. `App` keeps only input routing, clipboard I/O and
the toast.

**Changed, part 2 — `projectTranscript` (`app/transcript_projection.dart`).**

The `EntryKind` → renderer switch and the streaming sentinels moved out of
`_doRender`. Adding an entry kind is now a one-function change with a test
target, not an edit in the middle of a paint method.

**Changed, part 3 — `StatusLine.compose` (`ui/status_bar.dart`).**

Which status segments appear, in what order, and when MCP collapses to a
single glyph. 50 lines of composition that had no test surface.

**Changed, part 4 — shared column↔offset primitives.** `App`'s
`_colToCharOffset` / `_charOffsetToCol` re-implemented the surrogate decode and
`charWidth` walk that `ansi_utils` already owns. They are now
`plainColumnToOffset` / `plainOffsetToColumn`, built on the same `_walkCells`
tokenizer as `visibleLength` and `applySelectionHighlight` (task #20).

`app.dart`: 2 877 → 2 490 lines.

**Verification.** New `transcript_model_test.dart` (29 cases: layout, hit
testing incl. wide glyphs and viewport offsets, scroll clamping, drag vs click,
double/triple click, tag dispatch, cross-block selection, eviction, streaming
rebind), `transcript_projection_test.dart` (12), `status_bar_test.dart` (13),
and 6 new `ansi_utils` cases. Full CLI suite green.

---

## Round 9 — Extract the headless driver out of `App`

**Scope.** `App._runPrintMode` was a 296-line method inside the TUI controller
that ran the agent loop, wrote stdout/JSON, handled SIGINT, recorded spans and
tore the session down. It was the second headless agent driver in the codebase
(the other is `AgentRunner.runToCompletion`).

**Evidence.** The method touched 14 `App` fields and nothing else; it never
reads terminal state, layout, blocks, editor or any other UI concern. It was
also the largest single method in the file.

**Changed.**

- New `cli/lib/src/app/print_runner.dart`: `PrintRunRequest` (agent, session,
  model, prompt, json flag, two narrow callbacks, observability, runtime
  close) + `PrintRunner.run() → exit code`. The surface keeps only session
  *preparation* (`_preparePrintSession`) and store creation.
- `App._runPrintMode` is 15 lines; `App.buildPrintPrompt` forwards to the
  runner so the existing public API and tests are unchanged.
- `Observability.endSpanOnce(span, extra:)` in the harness owns the
  "end a span at most once, and clear it from `activeSpan`" invariant that
  `App._endSpanOnce` was re-implementing.

`app.dart`: 3 120 → 2 877 lines. Its remaining large methods are `_doRender`
(319), `_handleTerminalEvent` (234) and `_handleAgentEvent` (201) — the next
seams, all of which need the render/layout boundary settled first.

**Verification.** `cli/test/app/print_mode_session_test.dart` (43 assertions
covering resume, exit codes, JSON error envelopes, tool logging) and the full
CLI suite (1 777 tests) green.

**Anti-regression.** The console-writer ratchet classifies
`print_runner.dart` as a designated output owner, so any *other* new module
writing to stdout still trips the budget.

---

## Round 10 — One SSE→JSON stream adapter

**Scope.** `decodeSse(bytes).map((e) => jsonDecode(e.data) as Map<String,
dynamic>)` was copy-pasted in the Anthropic, OpenAI and Gemini clients.

**Changed.** `decodeSseJson` in `llm/sse.dart`; the three clients call it.
(The Gemini/OpenAI/Anthropic `parseStreamEvents` bodies genuinely differ — they
map different wire shapes — so only the transport adapter was merged.)

**Verification.** `glue_strategies` LLM tests green; analyze clean.

---

## Round 7 — One adapter list, one core-tool list

**Scope.** Two composition roots each wrote out a provider list, and three
places each wrote out the core file/shell tools.

**Evidence.**

- `GlueConfig.load` built `AdapterRegistry([Anthropic, OpenAiCompatible,
  Ollama, Copilot, Gemini])`; `ServiceLocator.create` then *replaced* it with a
  second hand-written list so it could wrap HTTP for tracing. The two had
  already diverged: the config-built `CopilotAdapter` had no auth HTTP client.
- `ServiceLocator.create` (11 tools), `CliAcpDelegate.createSession`
  (6 tools), and `cli/tool/e2e_parallel_subagents.dart` each listed the
  core tools by hand, so ACP sessions silently lacked web and skill tools.

**Changed.**

- `glue_strategies/src/providers/provider_registry.dart` —
  `buildProviderAdapters({credentialStore, httpClientFactory, promptCache})`
  is the one list; both composition roots call it, the tracing path just
  passes its client factory.
- `glue_harness/src/agent/tool_registry.dart` — `buildCoreTools({workspace,
  executor})` is the one core list; the TUI spreads it into its full registry
  and the ACP delegate uses it directly. The *intentional* difference (no web,
  skill, subagent or MCP tools over ACP) is now a documented choice rather than
  a drifted copy.

**Verification.** glue_strategies, glue_harness and CLI suites green.

---

## Round 8 — Delete the replayed-session event clone

**Scope.** `SessionReplayEntry` + `SessionReplayKind` in `session_manager.dart`
were a field-for-field clone of `NormalizedSessionEvent` +
`NormalizedSessionEventKind`, produced by an 89-line mechanical switch.

**Evidence.** Same seven kinds, same subagent fields; the clone was rebuilt
from the normaliser on every resume (`_replayEventsIntoAgent`).

**Changed.** `SessionReplay.entries` is `List<NormalizedSessionEvent>`;
`_replayEventsIntoAgent` normalises once and uses that list for both the LLM
conversation rebuild and the surface replay, so the two cannot drift. The
clone and its switch are gone (~110 lines). `ConversationView` reads
`visibleText` (the summary-preferred display string) where the clone used to
have already collapsed text and summary into one field — so the replay now
carries both the raw tool output and the display summary.

**Verification.** `session_manager` and `conversation_view` tests green; CLI
suite green.

---

## Round 6 — One POSIX quoting implementation

**Scope.** `shQuote` existed three times, byte-identical, in three layers.

**Evidence.** `glue_runtimes/src/common/shell_quote.dart` (10 call sites),
`GrepTool._shQuote` in `glue_harness/src/agent/tools.dart`, and
`ShellCompleter._shellEscape` in `glue_strategies/src/shell/shell_completer.dart`.
The harness had also grown a tilde-aware variant (`_shQuotePath`) that the
other two needed and did not have.

**Changed.** `glue_core/src/shell_quote.dart` owns `shQuote` and
`shQuotePath`; the runtimes copy is deleted and its three importers use
`glue_core`, the harness and strategy copies are deleted, and the tilde-aware
behaviour is now available everywhere. 9 new tests.

**Verification.** glue_core suite green; analyze clean across the workspace.

---

## Round 5 — One config.yaml write engine

**Scope.** `McpConfigWriter` and `ConversationConfigWriter` each implemented
"read → follow symlinks → bootstrap from template → refuse a non-mapping root
→ scoped `yaml_edit` mutation → re-parse to validate → replace atomically",
with two identical error types. Three further call sites
(`catalog_refresh_service`, `config`, `catalog` commands) hand-rolled the
tmp+rename step.

**Evidence.** `grep .tmp` in `lib/` outside `atomicWrite` found five copies,
one of which (`McpConfigWriter`) used a *fixed* `.tmp` name (collision-prone)
and lacked the symlink-cycle guard that `ConversationConfigWriter` had. The
reason the CLI duplicated the recipe: `atomicWrite` was not exported from the
`glue_harness` barrel.

**Changed.**

- New `ConfigYamlWriter` (`glue_harness/src/config/config_yaml_writer.dart`):
  symlink resolution with cycle detection, template bootstrap, root-type
  refusal, scoped mutation, validation hook, atomic write. One
  `ConfigWriteError` replaces `McpConfigWriteError` and
  `ConversationConfigWriteError`.
- `McpConfigWriter` and `ConversationConfigWriter` keep only their semantic
  operations; the MCP writer's four add-server cases are preserved, and the
  comments-only-root case now routes through the shared `replace()`.
- `catalog_refresh_service`, `config init` and `catalog refresh` call
  `atomicWrite`; `file_utils.dart` is exported from the harness barrel.

Behaviour change (a fix, not a regression): `McpConfigWriter` now refuses to
append to a file whose YAML is malformed, and follows symlinks like the
conversation writer always did.

**Verification.** 50 config-writer tests + the MCP and catalog command suites
green; analyze clean.

**Anti-regression.** `check_architecture` forbids `.tmp`/`.bak` literals
anywhere outside `file_utils.dart`, with an allowlist of two documented
exceptions (the credential store's secure-write sequence, and the doctor's
scan for stale temp files).

---

## Round 4 — One session lookup

**Scope.** Four independent implementations walked `~/.glue/sessions/*/meta.json`.

**Evidence.** `SessionStore.listSessions` (canonical), a verbatim re-walk in
`session_command.dart`, `_findSessionOrReport` (which re-listed everything to
find one id), and `trace_command.dart`'s `findLatestSession` +
`_loadSessionMeta` (which checked `meta.json` exists *and* then re-listed).

**Changed.** `SessionStore.findSession(sessionsDir, id)` is the one lookup.
`session_command.listSessions` is now a one-line enrichment over
`SessionStore.listSessions` (it only adds the surface's runtime-patch fields),
`_findSessionOrReport` and `trace_command` both call `findSession`, and
`findLatestSession` lost its redundant directory check.

**Verification.** CLI `session_command` and `trace_command` suites green (273
tests across the touched paths); analyze clean.

---

## Round 3 — One resolver for the Glue home directory

**Scope.** Five places decided where Glue keeps its data, and they disagreed
whenever `GLUE_HOME` was set.

**Evidence.**

- `Environment.glueDir` (canonical, expands `~`).
- `GlueConfig.load` re-derived `$HOME/.glue/{config.yaml,cache,models,credentials}`
  inline whenever `environment == null` — silently ignoring `GLUE_HOME`.
- `setup_command.dart` built `$GLUE_HOME ?? $HOME/.glue` by hand, without
  expanding `~`.
- `completions_command.dart` joined `$HOME/.glue/completions` by hand.
- `host_bundle.dart` (glue_runtimes, *below* the harness and therefore unable
  to import `Environment`) read `GLUE_HOME` itself.

**Changed.**

- `glue_core/src/glue_home.dart` is the single rule:
  `resolveGlueDir({vars, home})` → `$GLUE_HOME` (tilde-expanded) → `$HOME/.glue`
  → `$USERPROFILE/.glue` → `./.glue`. Plus `expandTildePath`, now the one tilde
  implementation (the strategies `expandUserPath` delegates to it).
- `Environment.glueDir` delegates; `GlueConfig.load` resolves one
  `Environment` up front so config, catalog cache, models override and
  credentials can no longer disagree; `setup`, `completions` and
  `host_bundle` all call `resolveGlueDir`.
- 15 new tests in `glue_core/test/glue_home_test.dart`.

**Verification.** `dart analyze --fatal-infos` clean; glue_core, glue_runtimes,
glue_harness and the CLI config/commands/doctor suites green.

**Anti-regression.** `check_architecture` now forbids reading
`Platform.environment['GLUE_HOME']` or hand-joining `$home/.glue` outside
`glue_core/src/glue_home.dart` — with **no** allowlist.

---

## Round 2 — Break the `glue_strategies` → `glue_server` inversion

**Scope.** `glue_strategies` (rank: strategies) depended on `glue_server`
(rank: adapter) purely to reuse `jsonrpc/` — the JSON-RPC 2.0 messages,
codec, and stdio/WebSocket transports — for the MCP client. Two protocol
clients sharing one framing implementation was correct; putting it inside
the ACP server's package was not.

**Evidence.** `rg 'glue_server' packages/glue_strategies/lib` → exactly five
hits, all `package:glue_server/glue_server.dart` imports used for
`JsonRpcTransport` / `JsonRpcMessage` / `WebSocketTransport` /
`JsonRpcErrorCode`. `packages/glue_server/lib/src/jsonrpc/*` imports only
`dart:*` — zero ACP or agent knowledge.

**Changed.**

- New package `packages/glue_jsonrpc` holds `messages.dart`, `codec.dart`,
  `transport.dart`, `websocket_transport.dart` and their three tests.
- `glue_server` depends on it and re-exports it, so
  `package:glue_server/glue_server.dart` still imports everything an ACP
  consumer needs.
- `glue_strategies` depends on `glue_jsonrpc` instead of `glue_server`.
- Layer checker rewritten to cover **all packages**, not just
  `cli/lib/src`, with ranks `core 0 → strategies 10 → harness 20 →
  adapter 25 → surface 30`. `glue_server` is now ranked `adapter`, so
  the old dependency direction is a build failure.

**Verification.** `check_layers --strict` clean. Negative test: injecting
`import 'package:glue_server/glue_server.dart'` into
`glue_strategies` fails the check with the expected pair. All package
test suites green.

**Anti-regression.** The layer checker itself — the inversion is now
structurally impossible rather than merely fixed.

---

## Round 1 — Delete the unwired event/contract vocabulary

**Scope.** The repo carried a second, complete event + command vocabulary
(`SessionEvent`, `SessionCommand`, 40+ classes, 960 LOC in `glue_core`) that
nothing in production produced or consumed. `AgentEvent` is the live event
model: emitted by `AgentCore`, consumed by the TUI, mapped to ACP by
`glue_server/src/acp/agent_event_mapping.dart`, normalized for persistence and
sharing by `session_event_normalizer.dart`.

**Evidence.** `rg 'SessionEvent\b'` outside `session_event.dart`/barrels: zero
constructor call sites in production, only doc comments and one test that
exhaustively switched over it. `ErrorEvent`, `ToolResultSnapshot`,
`TokenUsage`, `FileReference`, `Attachment`, `SessionMetricsSnapshot` were only
reachable from that cluster. `glue_server/.../event_mapping.dart` was only
referenced by its own test. `McpConfig`'s `dart_mappable` mapper (1 507
generated lines) had no `fromMap`/`toMap`/`toJson` caller — real (de)serialisation
is `parseMcpConfig` + `McpConfigWriter`.

**Changed.**

- Deleted `glue_core/src/session_event.dart` (888), `session_command.dart` (72),
  their barrel exports, and `glue_core/test/glue_core_test.dart`.
- Deleted `glue_server/src/acp/event_mapping.dart` + test.
- Deleted `cli/lib/src/terminal/screen_buffer.dart` (zero references).
- Removed `@MappableLib`/`@MappableClass` from `McpConfig`/`Mcp*ServerSpec`;
  deleted `config.mapper.dart` (1 507) and added an explicit
  `McpServerSpec.copyWith({bool? enabled})` for the one real caller
  (`McpClientPool` enable/disable).

**Net.** ≈3 900 lines of production code removed, zero behaviour change.

**Verification.** `dart analyze --fatal-infos` clean; all six package test
suites green; `check_layers --strict` clean; `cli/tool/e2e`-tagged suites
untouched.

**Anti-regression.** `cli/tool/check_architecture.dart` fails the build if a
new `session_event.dart`/`session_command.dart` reappears anywhere in
`packages/` or `cli/`, so the second vocabulary cannot silently return.

---

## State after this pass

**Verified gate** (from the repo root, Dart 3.12.0):

| Check | Result |
|---|---|
| `dart analyze --fatal-infos` | clean |
| `check_layers --strict` | clean (all packages + `cli/lib/src`) |
| `check_architecture --strict` | clean |
| `just gen-check` | no drift |
| `just test` (all 7 packages) | 2 293 tests pass |
| `just website::check` | passes (`SITE:0`, 7.4 s build) |
| `dart format --set-exit-if-changed` | **14 pre-existing test files** drift — see task #29 |

The format drift is *not* from this work: it reproduces on a clean checkout of
`main`. The local SDK is 3.12.0 while those files are formatted with a newer
formatter (CI installs `latest`). Reformatting them locally would move the repo
*away* from what CI expects, so the fix is to pin the SDK in CI (task #29), not
to churn 14 files. New files added in this pass are formatted with the local
SDK and are stable under it.

**What the codebase looks like now**

- One event model (`AgentEvent`), one session-event normaliser, one ACP mapper.
- One JSON-RPC library (`glue_jsonrpc`) below both protocol clients; the
  strategies layer no longer depends on a surface adapter.
- One Glue-home resolver, one atomic-write helper, one `config.yaml` write
  engine, one session lookup, one config-file error type.
- One provider list, one core-tool list, one POSIX quoting implementation, one
  SSE→JSON adapter, one tilde-expansion implementation.
- `App` is ~8% smaller and its headless path is a separate module with an
  explicit request type.
- Layer rules are enforced across every package, and the architecture checker
  fails the build on a reintroduced legacy file, a home-path literal, a
  hand-rolled tmp+rename, or growth in three entropy budgets.

**Net deletion** across the 9 commits: 4 782 lines removed, 2 361 added
(104 files) — a net −2 421, of which the documentation and the two new
checkers are ~900 of the additions.

## What is deliberately left

Ranked by value; each is a complete, independent round.

1. **`App` seams** (task #24). `_doRender` (319), `_handleTerminalEvent` (234),
   `_handleAgentEvent` (201), transcript selection (~350 across 14 methods),
   bash mode (~180). All need the render/layout boundary settled first, because
   the transcript is rebuilt as a per-frame shadow inside the render loop.
2. **One headless driver** (task #19). `PrintRunner` and
   `AgentRunner.runToCompletion` still run the same loop. Merging needs
   `AgentRunner` to accept tool-execution + persistence hooks; blocked on
   whether `--print`'s per-tool session logging belongs in the runner.
3. **Output formatting** (tasks #10, #11). Six hand-rolled column padders and
   three box-table renderers vs `TableFormatter`; two box/frame renderers where
   `Box.heavy`/`Box.rounded` are dead.
4. **Toolchain** (task #28, #29). Harness tests cannot run without the CLI's
   `gen_build_info.dart`; the Dart SDK is unpinned so `format-check` is
   version-dependent.
5. **Blocked on a product decision** (B1–B3): ACP sessions bypass
   `SessionManager`; no structured console logger; `glue_transport` split.
