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
