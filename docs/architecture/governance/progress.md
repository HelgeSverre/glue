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
