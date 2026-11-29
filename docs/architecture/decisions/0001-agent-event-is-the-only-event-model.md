# ADR 0001 — `AgentEvent` is the only event model; delete `SessionEvent`

- **Status:** accepted
- **Date:** 2026-11-27
- **Supersedes:** the "sealed event hierarchy" section of
  `docs/plans/2026-04-29-harness-layers.md` (step 3 and the
  `_proposed_core/session_event.dart` proposal)

## Context

`docs/plans/2026-04-29-harness-layers.md` proposed a sealed
`SessionEvent` + `SessionCommand` vocabulary as the surface↔harness
contract, with `AgentEvent` as a temporary interim model. The proposal
landed as types (`glue_core/src/session_event.dart`, 888 lines, 30+
classes; `session_command.dart`, 72 lines) plus
`glue_server/src/acp/event_mapping.dart`.

Seven months later the migration had not happened, and the two models had
settled into a stable, opposite arrangement:

- `AgentEvent` is **produced** by `AgentCore`, **consumed** by the CLI
  (`App._handleAgentEvent`, 200 lines of pattern matching), **mapped to
  ACP** by `agent_event_mapping.dart`, and **normalised for persistence
  and sharing** by `session_event_normalizer.dart`.
- `SessionEvent` was produced by nothing. Its only non-test constructor
  calls were three bridge helpers (`PermissionGate.requestEventFor`,
  `DeviceCodeFlow.toRequestEvent`, `AuthFlowProgress.toResolvedEvent`)
  whose own callers were tests only. Its only consumer was
  `event_mapping.dart`, which the ACP server never called.

So the proposal produced a second, unused vocabulary rather than
replacing the first — the exact failure mode the governance task is
meant to prevent.

## Decision

`AgentEvent` is the canonical event vocabulary. `SessionEvent`,
`SessionCommand`, their exclusive satellites (`ErrorEvent`,
`ToolResultSnapshot`, `TokenUsage`, `SessionMetricsSnapshot`,
`FileReference`, `Attachment`, `PermissionRequestedEvent`,
`PermissionScope`, `ToolKind`, `DeviceCode*Event`), the three bridge
helpers, and `event_mapping.dart` are deleted.

`McpDisconnectReason` and `McpServerErrorKind` were the only genuinely
live members of the hierarchy (used by `McpClientPool`); they moved to
`glue_strategies/src/mcp_client/connection_state.dart`, next to the state
machine that consumes them.

## Consequences

- One event model to teach a new surface. The ACP server already
  demonstrates the pattern: map `AgentEvent` at the boundary.
- Adding a new lifecycle concept means adding one `AgentEvent` variant
  (and its normaliser arm), not two parallel variants.
- The "surface↔harness = two streams" ambition is unaffected: a surface
  adapter can expose `Stream<AgentEvent>` + a command callback without a
  second vocabulary. If a genuinely richer contract is needed later, it
  should be *migrated into* `AgentEvent`, with callers, in one change.
- ≈3 900 lines deleted; no behaviour change.

## Enforcement

`cli/tool/check_architecture.dart` fails if `session_event.dart` or
`session_command.dart` reappears anywhere in `packages/` or `cli/`.
