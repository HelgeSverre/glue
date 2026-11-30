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

## Round 26 — Close the last open pool items

Two entries were still marked open; both turned out to be *no-ops by the
Deletion Test*, which is itself the answer.

**#10 (output formatting) — done.** After `formatColumns` (round 15), two
tables remain: `usage_report`'s box-drawn table (the only one written to
stdout — nothing to unify it with) and the markdown renderer's pipe tables
(which take pre-rendered ANSI spans and have no outer border, so they are a
different output contract, not a second implementation). Extracting a shared
"box table" would have served one caller. No abstraction was invented.

**#25 (harness barrel policy) — done by documentation.** The barrel is the
package API and `src/` is internal; `cli/lib/glue.dart` is the curated surface
barrel with a different job. Pre-emptive removal of exports nobody currently
uses would break embedders and buy nothing; the policy now says so at the top
of the file.

**#24 (app.dart) — the seam is reached.** Every piece of *state* the agent
event handler mutated now has an owner: transcript (`TranscriptModel`), tool
lifecycle (`ToolCallUiRegistry`), approval mode (`ApprovalState`), bash
(`BashRunner`), headless run (`PrintRunner`). What remains in
`_handleAgentEvent`/`_handleTerminalEvent` is orchestration — translating an
event stream into calls on those owners. Before those extractions the entropy
was unowned mutable state; now the handler is the place that names the owners.
Further splitting would move complexity, not remove it, so the entry is closed
with that rationale rather than left half-open.

---

## Round 25 — Close the blocked items with decisions, not deferrals

Three items sat in the task pool as "needs a product decision". Two of them
were not actually undecidable; leaving them open was the real cost.

**B1 — ACP session ownership → ADR-0002 (accepted).** ACP sessions are
ephemeral: the protocol defines `session/new`/`close`, and the editor client
owns the transcript. Persisting would create a session directory per editor
restart, contend for the advisory lock `--resume` uses, and mix machine
sessions into `glue session list` with no way to tell them apart. The delegate
keeps its own registry *by design*; the invariant is now documented in
`cli_acp_delegate.dart` and pinned by a test asserting `createSession` writes
nothing to the session store (it runs a real `ServiceLocator` against a temp
`GLUE_HOME`).

**B2 — extra harness split → rejected.** The Deletion Test: no second
transport consumer exists, so a `glue_transport` package would be a rename
with a new boundary to maintain. Revisit when a second consumer appears.

**B3 — structured logger → deferred with a reason.** The four remaining
library-layer writers each prefix by subsystem (`[glue bootstrap]`,
`[modal sidecar]`), which a generic `glue:` prefix would lose. A logger needs
levels, sinks and an output-format contract — a product decision. The
`console-writers` ratchet holds the line meanwhile.

---

## Round 24 — Tool-call UI state becomes a registry

**Scope.** The last pure bookkeeping left in `App`: `_toolUi`, `_ToolPhase`
and `_ToolCallUiState`.

**Evidence.** A map from `ToolCallId` to a mutable phase/args record, written
from nine places across `_handleAgentEvent`, the approval modal, cancel and
the render loop. Every read was `_toolUi[id]?.phase = …` — the controller was
editing another object's fields, and the phase machine was untestable because
it needed an `App`.

**Changed.** `app/tool_call_ui.dart` owns `ToolPhase`, `ToolCallUiState` and
`ToolCallUiRegistry`, with intent-level operations: `announce` (idempotent, so
a repeated pending event cannot reset progress), `setPhase`, `setArgs`,
`renderStateFor`, `cancelInFlight` (returns the ids it settled) and `clear`.
`App` no longer reaches into the record; the cancel loop became one call.

`app.dart`: 2 408 → 2 365 lines; budget lowered.

**Verification.** 8 new tests: phase→render projection for all seven phases,
`isInFlight` boundaries, announce idempotence, no-ops for unknown ids, and
`cancelInFlight` settling only unfinished calls. Full CLI suite green.

---

## Round 23 — `/runtime` resolves through the adapters, not beside them

**Scope.** Task #17: the `/runtime` slash command re-derived every cloud
adapter's configuration from `runtimeOptions` and env keys by hand.

**Evidence.** `slash/runtime.dart` read `DAYTONA_API_BASE_URL`,
`DAYTONA_SNAPSHOT`, `MODAL_APP`, `MODAL_IMAGE`, `SPRITES_CLI`,
`SPRITES_NAME` itself, while `daytonaConfigFromOptions`,
`modalConfigFromOptions` and `spritesConfigFromOptions` already own those
keys — and the copies had drifted: `/runtime` silently ignored
`python_path`, `sandbox_timeout_seconds` and `delete_on_close`.

**Changed.** Each case calls the adapter's own parser with the session's
runtime options and environment, so the command reports exactly what the
adapter will use. It now shows Modal's sandbox timeout and delete-on-close,
and Sprites' delete-on-close, which were previously invisible.

**Verification.** 3 new tests (Modal full option set, Daytona base URL +
snapshot, Sprites auto-naming fallback) with a wired `GlueConfig`;
`testConfig()` gained `runtime`/`runtimeOptions` parameters.

**Not done, deliberately:** the adapters also expose `*Diagnostics(ctx)`, but
those perform *health checks* ("is the API key present", "is the CLI
installed") and belong to `glue doctor`, not to a config summary. Reusing them
here would have changed what `/runtime` is for.

---

## Round 22 — `bestEffort`: the 34 silent catches become a named policy

**Scope.** Task #27: `catch (_) {}` with no body and no explanation.

**Evidence.** 34 zero-statement catches across 18 files. Every one of them
was teardown — closing a socket, killing a child, deleting a temp dir,
`chmod`, disposing a tool — where the cleanup must not mask the error that
triggered it. Reading the code, they were indistinguishable from an error
someone forgot.

**Changed.** `glue_core/src/best_effort.dart` adds `bestEffort` and
`bestEffortSync`, documented for cleanup only, with the swallow in one audited
function. Every teardown site now calls it (so `rg bestEffort` lists every
intentional swallow), and the three sites that genuinely need a surrounding
`try` — the Jina fallback, the corrupt-`meta.json` skip, the docker retry
read — keep the catch with the reason inside the braces.

`check_architecture`'s `empty-catch` **count budget** became a **hard rule**:
a `catch (_)` whose body is whitespace only fails the build. Comment-bearing
bodies pass, because the comment is the explanation. Verified by injecting a
bare `catch (_) {}` into a library file and watching it fail.

**Verification.** 7 new `bestEffort` tests (runs the action, swallows sync and
async throws, does not swallow errors outside the action). Full workspace
suite green.

---

## Round 21 — Named exit codes, one `--json` envelope

**Scope.** Task #26: process exit codes and the `--print --json` output
contract.

**Evidence.** The CLI used `64` in `session`, `acp` and `trace`, `2` in
`completions` for the same "bad request" meaning, `70`/`78` inline in
`bin/glue.dart`, `130` in the SIGINT path, and bare `1` everywhere else. The
JSON envelope was a map literal built twice (success and failure) in
`PrintRunner`, with the failure copy duplicated inside a local closure.

**Changed.** `commands/exit_codes.dart` names the sysexits values (`ok`,
`failure`, `usage`, `software`, `config`, `interrupted`) and every non-obvious
site uses them; `completions`' bespoke `2` became `usage` (nothing asserted
it). `PrintEnvelope` is the single `--json` shape, with `toJson()`/`encode()`,
used by both the success and failure paths.

**Verification.** 6 new tests (the constants, and the envelope's success /
failure / cancelled shapes plus pretty-JSON round-trip). `bin/glue.dart`'s
existing `78` assertions still pass, confirming the values did not move.

---

## Round 20 — One tool-schema encoder set

**Scope.** Task #21: the Responses API client assembled tool schemas by hand.

**Evidence.** `OpenAiToolEncoder` and the inline map in
`openai_responses_client.dart` built the same
`{type: object, properties, required}` object; the Responses variant differs
only in being flat (`{type, name, …}` instead of `{type, function: {…}}`).

**Changed.** `openAiParameters(tool)` is the shared schema builder;
`OpenAiResponsesToolEncoder` produces the flat shape and the client uses it
instead of its own map. A new rule for tool parameters now lands in one place.

**Verification.** 3 new encoder tests, including one asserting the chat and
Responses encoders emit an identical `parameters` object; the Responses client
suite passes unchanged.

---

## Round 19 — One JSONL writer, one JSONL reader

**Scope.** Tasks #22 and #23.

**Evidence.** `FileSink` and `HttpTraceSink` were the same class modulo filename
prefix and a `kind.startsWith('http')` filter — and their names collided
confusingly with `OtlpHttpTraceSink`, which is a different thing entirely. Two
readers parsed the same JSONL format: `SessionStore.loadConversation` (counts
corrupt lines, warns) and `parseSpansJsonl` (skips silently).

**Changed.** `observability/jsonl_file_sink.dart` — one `JsonlFileSink(logsDir,
prefix, {include})`, used for `spans-*` and `http-*`; both old files deleted.
`core/jsonl.dart` — `parseJsonlObjects` returns `(records, skipped)`, so the
transcript reader can warn and the span reader can stay quiet on the same
parser. `SessionStore.loadConversation` now reads the file once and reuses the
shared policy instead of hand-rolling the loop.

**Verification.** 7 new parser tests (torn tail, non-object JSON, CRLF, blank
lines, nesting) plus the migrated sink tests in both packages.

---

## Round 18 — `ApprovalState` owns the approval mode

**Scope.** The last pass-through "service" in the surface.

**Evidence.** `ApprovalState` was a two-closure façade
(`get: () => _approvalMode`, `set: (m) => _approvalMode = m`) over a field on
`App`. Every consumer went through the façade to reach the controller anyway,
so the class added an indirection without owning anything — the textbook
shallow module. Nothing tested the toggle either: `builtin_commands_test`
constructed the façade with a local variable it never asserted on.

**Changed.** `ApprovalState(initial)` now holds the mode, with `mode`,
`setMode` and `toggle`. `App` lost its `_approvalMode` field and reads
`_approvalState.mode` (permission gate, status line, `/approve`). The three
tests that constructed the old closure pair now pass a mode.

**Verification.** 3 new `ApprovalState` tests (start mode, toggle cycle,
setMode) — the toggle had no coverage before. Full CLI suite green (1 856
tests); `app.dart` 2 415 → 2 412, budget lowered to match.

---

## Round 17 — One rectangular-frame renderer

**Scope.** Task #11: two independent box-frame implementations.

**Evidence.** `ui/box.dart` owned a parameterised `Box` (eight glyphs,
`renderFrame`, `styledSides`) used by `PanelModal` and `SelectPanel`;
`ui/panel_modal.dart` separately hand-rolled `_renderSimple` and `_renderHeavy`
with the same width/title math and hardcoded colours, and `Box.heavy` was
unused. The two disagreed on the title colour (yellow vs cyan) for no reason
other than where they were written.

**Changed.** `Box.renderFrame` gained a `titleColor` parameter, and
`renderBorder(PanelStyle)` now delegates `simple → Box.light` (dim border,
cyan title) and `heavy → Box.heavy` (cyan, cyan), keeping only the tape style
as its own function because a `▚▞` fill cannot be expressed as eight corner
glyphs. `_renderSimple`/`_renderHeavy` are deleted; `Box.heavy` is live again.

**Verification.** Existing panel/select/split/docked tests pass unmodified
(they assert structure — visible width, corner glyphs, title presence — not
escape-sequence grouping). 7 new `renderBorder` tests pin each style's corners,
title styling and per-style width/height invariants.

---

## Round 16 — Pin the Dart SDK so the quality gate is deterministic

**Scope.** Task #29, and the reason `just check` could not be green in this
worktree.

**Evidence.** Every workflow used `dart-lang/setup-dart@v1` with no version, so
CI installed `latest` (3.14.1). The local SDK was 3.12.0, whose formatter
splits trailing-comma argument lists differently: `dart format
--set-exit-if-changed .` reported 14 changed files on a clean checkout of
`main` that CI considered formatted. Worse, the files added in this branch were
formatted with 3.12.0 and *would have failed CI*; 9 of them needed 3.14.1's
formatter.

**Changed.** All four workflows pin `sdk: 3.14.1`; CONTRIBUTING.md and
CLAUDE.md state the pin and why; the tree is formatted with exactly 3.14.1
(9 files from this branch changed, the 14 pre-existing ones did not).
`check_architecture`'s `session_manager.dart` budget drops 872 → 871 because
the pinned formatter collapses one line.

**Verification.** With 3.14.1 on `PATH`: `dart format
--set-exit-if-changed .` → 0 changed; `dart analyze --fatal-infos` clean;
layer + architecture checks clean; all seven package suites pass (2 363 tests).
This is the first fully green `just check` in this worktree.

**Consequence to note.** A developer on a newer SDK will see format drift that
CI does not. Bumping the pin and running `dart format .` must be the same
commit — that is now documented in both CONTRIBUTING.md and CLAUDE.md.

---

## Round 15 — One column-alignment implementation for command output

**Scope.** Four non-interactive list commands each recomputed column widths
with `fold(max)` and padded with `padRight`: `glue mcp list`, `glue mcp auth
status`, `glue catalog list` (with a per-provider width table and an ad-hoc
"don't pad the last column unless there are flags" branch), and `glue session
list`. `ui/TableFormatter` only models the bordered/headed style the
interactive pickers use, so it could not be reused.

**Changed.** `rendering/columns.dart` adds `formatColumns(rows, styles:)`:

- widths measured on the **plain** cells, styling applied after padding, so
  ANSI never shifts a column;
- display-cell widths (`visibleLength`), so CJK/emoji ids align;
- the final column is never padded and trailing whitespace is trimmed — the
  rule that two of the four sites had implemented by hand for one case each.

The four sites are now a `formatColumns(...)` call with per-column styles; the
width `fold`s and the `padRight` choreography are gone, and
`catalog_command`'s special case disappeared with them.

**Verification.** 7 new unit tests for the helper; the four commands' existing
formatter tests pass **unmodified** (output byte-identical), plus the full CLI
suite.

---

## Round 14 — Move build metadata to the package that owns it

**Scope.** Task #28: `packages/glue_harness` could not be analysed or tested
without first running a CLI codegen step.

**Evidence.** `glue_harness/lib/src/config/build_info.dart` imported a
gitignored `build_info_generated.dart`, and the harness *barrel* exported it.
Because every harness test imports `package:glue_harness/glue_harness.dart`,
every test compile pulled in the generated file — so
`cd packages/glue_harness && dart test` failed with
`Undefined name 'packageGitSha'` on a fresh tree. `glue_harness` never used
`BuildInfo`; the only consumers are `cli/bin/glue.dart` (`--version`, debug
banner) and one test that already lived in `cli/test/config/`.

**Changed.**

- `BuildInfo` moved to `cli/lib/src/build_info.dart`; the artifact is now
  `cli/lib/src/generated/build_info_generated.dart`, generated by
  `cli/tool/gen_build_info.dart` (which is where the generator already was,
  now writing to its own package instead of `../packages/...`).
- Removed from the harness barrel; exported from the CLI barrel.
- The doc comment claimed the values were "injected via `dart compile
  --define` flags" — they are not (`dart build cli` has no `--define`); it now
  describes what actually happens.
- `.gitignore` and both justfile comments updated to the new path.

**Verification.** With the generated file deleted,
`cd packages/glue_harness && dart analyze --fatal-infos && dart test` → 104
tests pass. Workspace analyse, layer check and architecture check clean with
the file regenerated for the CLI.

**Anti-regression.** Structural: `build_info.dart` now lives in the surface
package, so any lower layer importing it is already a `check_layers`
violation.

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

## Post-merge follow-ups (2026-11-30)

Small, evidence-driven fixes after PR #62 landed:

- **`CLAUDE.md` corrected.** Three module paths pointed at directories that no
  longer exist (`llm/`, `providers/`, `web/` and `credentials/` moved to
  `glue_strategies` in the package extraction), the ACP line still described
  the deleted `SessionEvent` mapping, and the guardrail section still called
  the empty-catch rule a budget. It is the first file an agent reads.
- **Both checkers now have tests.** `cli/test/tool/check_architecture_test.dart`
  (7 cases) and `cli/test/tool/check_layers_test.dart` (6 cases) drive them as
  subprocesses against throwaway trees. A gate that silently passes everything
  is worse than no gate, and these are load-bearing now.
- **Those tests found a hole in the checker.** The single-owner rule for the
  Glue home directory only matched `$home/.glue` and `p.join(home, '.glue')`;
  `${env['HOME']}/.glue` slipped through. The rule now keys on the *receiver*
  (a line joining `HOME`/`home` to `.glue`), so project-local `cwd/.glue`
  stays legal while every home join is caught. Verified no false positives on
  the real tree.
- **The re-enabled e2e is not re-enabled.** The nightly workflow is switched
  off (`if: false`, schedule commented out), so `just cli::e2e` is the only
  path. Its one always-failing assertion (a stale path) is fixed; re-enabling
  is a CI-budget decision, not a code one.
- **Integration test honesty.** The DuckDuckGo case failed permanently with
  HTTP 202 (anti-bot challenge) for anyone outside a residential IP, which is
  how a real regression would go unnoticed. It now skips with that reason on a
  202 and still fails on every other status. `SearchApiException` is exported
  from the strategies barrel, because a public provider throwing a type
  callers cannot name is an API gap.
- **A real exit-code bug, found by the smoke test.** `glue -p` exited **0**
  on every failure. `App.run()` returned `void` and set `dart:io`'s global
  `exitCode`; `bin/glue.dart`'s `runCommand` then did `await _runApp(...);
  return 0`, so `exit(0)` discarded it. The M17/M18 unit tests only asserted
  the global, which nothing consumed — green tests, broken contract, since
  `ad70420` (2026-02). `App.run()` now returns the code, `_runApp` threads it,
  and `runCommand` returns it. Verified against the real binary: a failed run
  exits 1 (plain and `--json`), a missing prompt exits 64, and two
  process-level tests in `test/bin/glue_startup_test.dart` pin it.
- **The gates were inert on Windows.** CI caught it: `check_layers` reported
  "no layer violations" on a tree that has violations the linter is meant to
  see. Both tools derived relative paths with
  `file.path.replaceFirst('${root.path}/', '')`, which never matches when
  `File.path` uses `\\`. On Windows the layer checker therefore scanned no
  units at all, and `check_architecture`'s per-file budgets never matched a
  budget key (its content-based rules still fired, which is why only the
  layer tests went red). Both now normalise through `package:path` to POSIX
  separators, so the rules — which are written with `/` — behave identically
  on every platform.
- **The headless resume path verified end to end.** `print_session_prep.dart`
  (extracted so the god-object ratchet could be paid honestly) is exercised
  through the real binary with an isolated `GLUE_HOME`: a failing run creates a
  session (exit 1), `--resume <id>` finds it and runs (exit 1, no "not found"),
  `--continue` announces `Continuing session <id> (model).`, and bare
  `--resume` refuses. Refusals now carry their own code, so a bad invocation
  exits **64** while a missing or locked session exits **1** — the distinction
  scripts actually need.
- **CLI surface smoke-tested end to end** with an isolated `GLUE_HOME`:
  `--version`, `--help`, `--where`, `config path`, `catalog show`,
  `session list`, `mcp list`, `setup`, `doctor` all render, and the exit codes
  are right — 0 on success, 1 for "session not found"/"server not in config",
  64 for an unknown subcommand. That exercises the formatter merges
  (`formatColumns`), the exit-code constants and the `/runtime` change through
  the real binary rather than unit tests. It also caught a stale example in
  `CLAUDE.md` (`config show` does not exist; the subcommand is `path`).

## Round 30 — Split `doctor` and the `session` command family

Two more single-noun files that had grown by accumulation rather than design.

**`doctor.dart` (711 → four files).** `runDoctor` is now an orchestrator over
three check families, each with its own file:

| File | Lines | Checks |
|---|---|---|
| `doctor.dart` | 260 | findings/report types, shared primitives, renderer, orchestrator |
| `doctor_config_checks.dart` | 241 | config.yaml, preferences, credentials, catalog, model wiring, observability |
| `doctor_runtime_checks.dart` | 118 | runtime diagnostics + host git for cloud |
| `doctor_session_checks.dart` | 124 | store layout, `meta.json`, conversation log, temp files |

The split forced four shared helpers to the surface
(`addFinding`, `checkPath`, `parseJsonObject`, `checkJsonObject`,
`latestLogFile`) — they were private only because everything lived in one file.

**`session_command.dart` (589 → four files).**

| File | Lines | Holds |
|---|---|---|
| `session_command.dart` | 117 | parent, `SessionSummary`, `listSessions`, shared lookup |
| `session_view_commands.dart` | 135 | `list`, `show`, `diff` |
| `session_patch_commands.dart` | 257 | `SessionApplyResult`, `applySessionPatch`, `apply`, `export` |
| `session_validate_command.dart` | 126 | `validate` + directory schema walk |

`session_command.dart` re-exports the three modules, so `bin/glue.dart` and the
tests keep importing one path.

## Round 29 — One process-environment snapshot

The `env-readers` ratchet counted 18 library files that read
`Platform.environment` directly. Some own their variables legitimately (the
config resolvers, `Environment` itself, provider credentials, runtime adapters,
the MCP child-env scrub). Six did not — they re-read the process environment to
answer a question `Environment` already answers:

| Deleted read | Now |
|---|---|
| `copyToClipboard` / `encodeOsc52` (tmux/SSH detection) | take `environment` — the App, slash commands and device-code panel pass `Environment.vars` |
| `skill_paths` (HOME/USERPROFILE) | `environment` is required (the only caller already passed it) + `homeFromVars` |
| `mcp remove` (credential store env) | the `Environment` already in scope |
| `completions` ×6 (shell, HOME, glue dir) | `Environment.detect()` |
| `catalog` (EDITOR) | `Environment.detect().vars['EDITOR']` |
| `setup` (glue dir) | `Environment.detect().vars` |

Ratchet: **18 → 12**, budget lowered. The remaining twelve each own a variable
namespace; the ratchet now stops a *new* ambient read rather than tolerating
the old ones.

The clipboard change is the one worth noting: its behaviour (OSC52 under
tmux/SSH vs host commands) is now a function of an explicit snapshot rather
than ambient state, which also makes it testable in both modes without
mutating the process environment.

## Round 28 — Split the `glue mcp` command family

`mcp_command.dart` (777 lines) held eleven command classes for one noun. The
formatting was already extracted; what remained was one file per *concern*
smeared together. It is now one file per responsibility:

| File | Holds | Lines |
|---|---|---|
| `mcp_command.dart` | the `mcp` parent + registration | 42 |
| `mcp_add_command.dart` | building an `McpServerSpec` from flags | 274 |
| `mcp_server_commands.dart` | `remove` / `enable` / `disable` | 112 |
| `mcp_inspect_commands.dart` | `list` / `tools` | 142 |
| `mcp_auth_commands.dart` | `auth status/set/login/logout` | 236 |
| `mcp_credentials.dart` | `McpCredentialKeys` + `clearMcpCredentials` | 31 |

`McpCredentialKeys` and `clearMcpCredentials` moved to `mcp_credentials.dart`
because both the mutation and auth files need them — the alternative was an
import cycle between two command files. `McpCommand` re-exports the keys so the
existing slash-command imports keep working.

`mcp_command.dart` dropped out of the god-object budget entirely. 42 command
tests pass unchanged.

## Round 27 — Session replay out of `SessionManager`

`session_manager.dart` was the largest remaining god object (871 lines) and
mixed four responsibilities: session lifecycle/locking, title generation,
usage recording and transcript replay. Replay was the only one that is a pure
function, so it moved:

- `session/session_replay.dart` — `SessionReplay` (the surface log) and
  `replayEventsIntoAgent(events, agent)`, which rebuilds the LLM conversation
  from persisted JSONL and returns the replay.
- `SessionManager` keeps lifecycle, locking, titles and usage; its two resume
  paths call the extracted function.

`session_manager.dart` 871 → **726**; budget lowered to match. 9 new tests pin
the rules that were previously only reachable through `resumeSession`: turn
ordering, tool-only turns (H1), dangling `tool_use` repair (H2), raw vs summary
tool text, subagents staying out of the conversation, usage aggregation, and
the empty transcript.

## State after this pass

**Verified gate** (from the repo root, Dart 3.12.0):

| Check | Result |
|---|---|
| `dart analyze --fatal-infos` | clean |
| `check_layers --strict` | clean (all packages + `cli/lib/src`) |
| `check_architecture --strict` | clean |
| `just gen-check` | no drift |
| `just test` (all 7 packages) | 2 408 tests pass |
| `just website::check` | passes |
| `just cli::e2e` (real `qwen3:1.7b`) | 4/4 — real-model tool loop, incl. `grep` |
| `just cli::integration` | 1 failure, **environmental**: DuckDuckGo answers HTTP 202 (bot challenge); identical failure on an unmodified `main` |
| cloud suites (`daytona`/`sprites`/`modal`) | not run — no API credentials in this environment |
| `dart format --set-exit-if-changed` | clean (SDK pinned to 3.14.1) |

The format drift described in the baseline is resolved: round 16 pinned CI to
Dart 3.14.1 and formatted the tree with that exact SDK, so the gate is now
deterministic (`dart format --set-exit-if-changed .` → 0 changed).

**Verification beyond unit tests.** The e2e suite was run against a real model
after installing `qwen3:1.7b`: `read_file`, `list_directory`, `grep` and the
print path all work through the refactored surface. That run exposed one
*pre-existing* stale test (the grep case searched `cli/lib` for `class
AgentCore`, which moved to `packages/glue_harness` in 2026-05) — it was failing
identically on `main`, and now searches for a symbol that exists.

**What the codebase looks like now**

- One event model (`AgentEvent`), one session-event normaliser, one ACP mapper.
- One JSON-RPC library (`glue_jsonrpc`) below both protocol clients; the
  strategies layer no longer depends on a surface adapter.
- One Glue-home resolver, one atomic-write helper, one `config.yaml` write
  engine, one session lookup, one config-file error type.
- One provider list, one core-tool list, one POSIX quoting implementation, one
  SSE→JSON adapter, one tilde-expansion implementation.
- `App` is 3 120 → 2 415 lines. Its headless driver, transcript layout +
  selection, block projection, status line and bash mode are separate modules
  with explicit request/outcome types.
- Layer rules are enforced across every package, and the architecture checker
  fails the build on a reintroduced legacy file, a home-path literal, a
  hand-rolled tmp+rename, growth in three entropy budgets, or growth in any of
  the five known god-object files.
- `packages/glue_harness` analyses and tests without any codegen step; only the
  CLI needs `just build-info`.

**Net change** across the 29 commits: 6 077 lines removed, 5 886 added
(176 files) — a net −191. Of the additions, ~1 700 are new tests and ~1 200
are the architecture map, progress log, task pool and two ADRs; the
production-code change is a net deletion of roughly 3 100 lines.

Every entry in `task-pool.md` is now closed: `done`, `done (no shared
abstraction)`, `done (two drivers, deliberately)`, or an accepted decision
with its rationale recorded.

## What is deliberately left

The pool is empty. What follows is *not* pending work — it is the set of
things a future maintainer might reasonably attempt, with the reason each was
not worth doing now. Read it as guardrails against re-litigating them.

1. **`App` seams** (task #24). `_handleTerminalEvent` (234) is now the largest
   method, then `_handleAgentEvent` (201); tool approval (~140) and session
   title management are the other clusters. These are stateful routers — the
   next step is an explicit event-sink interface, not more moving.
2. **One headless driver** (task #19). `PrintRunner` and
   `AgentRunner.runToCompletion` still run the same loop. Merging needs
   `AgentRunner` to accept tool-execution + persistence hooks; blocked on
   whether `--print`'s per-tool session logging belongs in the runner.
3. **Output formatting** (task #10). Flat lists use `formatColumns` and
   rectangular frames go through `Box`; what remains is the bordered box table
   in `usage_report._renderTable` and the pipe tables in `markdown_renderer`.
4. **Toolchain** — both addressed: harness tests run without codegen (round 14)
   and the SDK is pinned (round 16).
5. **Blocked on a product decision** (B1–B3): ACP sessions bypass
   `SessionManager`; no structured console logger; `glue_transport` split.
