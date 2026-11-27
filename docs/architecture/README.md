# Architecture Map

The canonical, current-state map of Glue's code. If this file disagrees
with the code, the code wins and this file is stale — fix it.

Companion documents:

- `docs/plans/2026-04-29-harness-layers.md` — the layering rationale.
- `docs/architecture/glossary.md` — domain vocabulary.
- `docs/architecture/governance/task-pool.md` — open entropy, ranked.
- `docs/architecture/decisions/` — ADRs.

## Layers

```
surface (cli)  →  adapter (glue_server/ACP)  →  harness  →  strategies  →  core
                                                ↘          ↗
                                          glue_runtimes (cloud adapters)
```

`glue_jsonrpc` sits beside `glue_core` and is importable from anywhere.

Rule: a layer imports only from layers below it. Enforced by
`cli/tool/check_layers.dart` (`--strict` in `just check`).

## Packages (actual dependency graph)

| Package | Depends on | Owns |
|---|---|---|
| `glue_core` | `dart_mappable` | Identity types, `Message`/`ToolCall`/`ContentPart`, `AgentEvent`, `RuntimeEvent`, `LlmClient`, `ModelCatalog`/`ModelRef`, `UsageStats`, `AppConstants`. Pure data, no I/O. |
| `glue_jsonrpc` | — | JSON-RPC 2.0 messages, codec, stdio/WebSocket transports. Shared by ACP and MCP; no agent/protocol semantics. |
| `glue_strategies` | `glue_core`, `glue_jsonrpc` | LLM clients + wire mappers, provider adapters + auth flows, `CommandExecutor`/`Workspace`, MCP client (protocol, pool, OAuth, transports), web search/browser/fetch, credential store, runtime registry. |
| `glue_runtimes` | `glue_core`, `glue_strategies` | Daytona / Sprites / Modal adapters over the shared bootstrap + FS transport in `src/common/`. |
| `glue_harness` | `glue_core`, `glue_strategies` | Agent loop (`AgentCore`/`AgentRunner`/`AgentManager`), sessions + persistence, config resolution, catalog loading, tool registry, skills, permissions, observability, share/export. |
| `glue_server` | `glue_core` | ACP server (JSON-RPC framing, stdio/WS transport, `AgentEvent`→ACP mapping). |
| `cli` | all of the above | The user-facing binary: TUI, input, rendering, commands, doctor, ACP client delegate. |

## `cli/lib/src` subsystems

| Dir | Responsibility |
|---|---|
| `app.dart` | The `App` controller: merges terminal input + `AgentEvent`s into one stream, drives the 60 fps render loop, owns tool-approval UI state and print/JSON mode. **God object — task #24.** |
| `app/` | Modules extracted from `App`: `print_runner` (headless driver), `transcript_model` (laid-out transcript + selection + scroll), `transcript_projection` (block → rows), `transcript_selection` (coordinate/gesture types), `bash_runner` (`! command` execution), `model_display`. |
| `services/` | Thin controllers factored out of `App` (`conversation_view`, `conversation_settings_controller`, `approval_state`, `lifecycle`). |
| `commands/` | Top-level CLI subcommands (`config`, `doctor`, `mcp`, `session`, `catalog`, `trace`, `usage`, `setup`, `completions`, `acp`), each `<noun>_command.dart` + `*_format.dart` for its stdout. |
| `commands/slash/` | Interactive slash commands, one file per command. |
| `conversation/` | UI transcript entry model (`ConversationEntry`). |
| `doctor/` | `glue doctor` checks and output. |
| `input/` | `LineEditor`, `TextAreaEditor`, `@file` expansion, streaming input. |
| `rendering/` | ANSI utilities, block renderer, markdown renderer. |
| `terminal/` | Raw terminal I/O, layout zones, TTY style. |
| `ui/` | Higher-level components: modals, panels, tables, autocomplete, theme tokens, the status line (`status_bar.dart`). |
| `acp/` | `CliAcpDelegate` — wires the ACP server to agent sessions. |
| `extensions/`, `generated/` | Small extensions; generated session JSON schemas. |

## State ownership

| State | Owner | Persisted where |
|---|---|---|
| Session transcript | `SessionManager` → `SessionStore` | `~/.glue/sessions/<id>/conversation.jsonl` |
| Session metadata | `SessionStore` | `meta.json` |
| Per-session runtime state (docker mounts, browser containers) | `SessionState` | `state.json` |
| LLM conversation | `AgentCore._conversation` (in memory; re-seeded from the store on resume) | — |
| UI transcript blocks | `App._blocks` / `ConversationView` | — |
| User config | `GlueConfig` (resolved) → `ConfigFile` (schema) | `~/.glue/config.yaml` |
| Trusted tools | `ConfigStore` | `preferences.json` |
| Credentials | `CredentialStore` | `credentials.json` |
| Model catalog | `CatalogService` | bundled `models_generated.dart` + optional cache |
| Runtime adapters | `RuntimeFactory` (process-global registry) | registered from `cli/bin/glue.dart` |

A session is materialised four times: persisted JSONL (`SessionStore`), LLM
history (`AgentCore`), UI blocks (`App`), and the ACP delegate's own session
map (`CliAcpDelegate`, which does not use `SessionManager` — task B1).

## Configuration

`Environment.detect()` snapshots the process env; `GlueConfig.load()`
resolves **CLI flag → env var → `~/.glue/config.yaml` → default**, with
per-area resolvers in `config/config_resolvers.dart`
(shell, docker, web, observability, skills).

Deviations: three extra `GLUE_HOME` resolvers and five config-load bypasses
(task #7, #26 in the pool).

## Events

Two live vocabularies, both canonical within their layer:

- `AgentEvent` (`glue_core`) — the agent↔surface stream. Emitted by
  `AgentCore`, consumed by `App`, mapped to ACP by `agent_event_mapping.dart`,
  normalised for persistence/sharing by `session_event_normalizer.dart`.
- `RuntimeEvent` (`glue_core`) — narrow executor-level events, consumed only
  inside the harness/strategies boundary.

`McpPoolEvent` (strategies) carries MCP lifecycle signals up to the harness.

See ADR-0001 for why there is no third event hierarchy.
