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
surface (cli)  →  adapter (glue_server: ACP + Web UI)  →  harness  →  strategies  →  core
                                                            ↘          ↗
                                                      glue_runtimes (cloud adapters)
```

`glue_jsonrpc` sits beside `glue_core` and is importable from anywhere.

Rule: a layer imports only from layers below it. Enforced by
`cli/tool/check_layers.dart` (`--strict` in `just check`).

## Packages (actual dependency graph)

| Package | Depends on | Owns |
|---|---|---|
| `glue_core` | `dart_mappable` | Identity types, `Message`/`ToolCall`/`ContentPart`, `AgentEvent`, `RuntimeEvent`, `LlmClient`, `ModelCatalog`/`ModelRef`, `UsageStats`, `ContextConfig`/`CompactionRecord`, `AppConstants`. Pure data, no I/O. |
| `glue_jsonrpc` | — | JSON-RPC 2.0 messages, codec, stdio/WebSocket transports. Shared by ACP, Web UI, and MCP; no agent/protocol semantics. |
| `glue_strategies` | `glue_core`, `glue_jsonrpc` | LLM clients + wire mappers (Anthropic, OpenAI Chat/Responses, Gemini, Ollama, Copilot), provider adapters + auth flows, `CommandExecutor`/`Workspace`, MCP client (protocol, pool, OAuth, transports), web search/browser/fetch, credential store, runtime registry, `resolveGlueDir`. |
| `glue_runtimes` | `glue_core`, `glue_strategies` | Daytona / Sprites / Modal adapters over the shared bootstrap + FS transport in `src/common/`. |
| `glue_harness` | `glue_core`, `glue_strategies` | Agent loop (`AgentCore`/`AgentRunner`/`AgentManager`), sessions + attachment sidecars (`SessionStore`/`SessionAttachmentStore`), context compaction & checkpoints (`context/`), deferred tool catalog (`tool_search`/`call_tool`), config resolution, catalog loading, tool registry, skills, permissions, observability, share/export. |
| `glue_server` | `glue_core`, `glue_jsonrpc` | ACP server (`acp/`: JSON-RPC framing, stdio/WS transport, `AgentEvent`→ACP mapping) and local Web UI server (`web/`: `WebHost`, `WebServer`, `web_protocol.dart`, embedded HTML/CSS/JS assets). |
| `cli` | all of the above | The user-facing binary: TUI, input, rendering, commands, doctor, ACP delegate, and `glue web` session bridge. |

## `cli/lib/src` subsystems

| Dir | Responsibility |
|---|---|
| `app.dart` | The `App` controller: merges terminal input + `AgentEvent`s into one stream, drives the 60 fps render loop, owns tool-approval UI state and print/JSON mode. |
| `app/` | Modules extracted from `App`: `frame_painter`, `print_runner`, `print_session_prep`, `transcript_model`, `transcript_projection`, `transcript_selection`, `terminal_enhancements`, `tool_call_ui`, `session_lifecycle`, `message_queue`, `mcp_event_handler`, `subagent_ui`, `bash_runner`, `startup_banner`, `model_display`. |
| `services/` | Thin controllers factored out of `App` (`conversation_view`, `conversation_settings_controller`, `approval_state`, `lifecycle`). |
| `commands/` | Top-level CLI subcommands (`web`, `acp`, `catalog`, `completions`, `config`, `doctor`, `mcp`, `session`, `setup`, `trace`), each `<noun>_command.dart` + `*_format.dart` for its stdout. |
| `commands/slash/` | Interactive slash commands, one file per command (27 built-in commands). |
| `conversation/` | UI transcript entry model (`ConversationEntry`). |
| `doctor/` | `glue doctor` checks and output. |
| `input/` | `TextAreaEditor`, `@file`/image expansion (`file_expander.dart`), clipboard image reader, streaming input handler. |
| `rendering/` | ANSI utilities, block renderer, live tool-call renderer, markdown renderer, Kitty/iTerm2/Sixel inline graphics (`terminal_graphics.dart`). |
| `terminal/` | Raw terminal I/O, capability probing (`capabilities.dart`, `protocol_parser.dart`, `osc_helpers.dart`), layout zones, styling, TTY output helpers. |
| `ui/` | Higher-level components: obsidian/light `SurfacePalette`, modals, panels, `DockManager` + `SkillsDockedPanel`, `PromptAttachmentStrip`, autocomplete overlays, transient `Toast`, B2 `StatusLine`. |
| `web/` | `WebSessionBridge`, `WebTurnRunner`, `WebSlashCommandHandler`, `WebProviderAuthController`, `web_session_view.dart`, `web_diff.dart` — wires `glue web` to the harness. |
| `acp/` | `CliAcpDelegate` — wires the ACP server to agent sessions (ephemeral by default, opt-in `--persist`). |
| `extensions/`, `generated/` | Small extensions; generated session JSON schemas and build info. |

## State ownership

| State | Owner | Persisted where |
|---|---|---|
| Session transcript | `SessionManager` → `SessionStore` | `~/.glue/sessions/<id>/conversation.jsonl` |
| Session metadata | `SessionStore` | `meta.json` (schema v5) |
| Session image attachments | `SessionAttachmentStore` | `attachments/<sha256>.<ext>` |
| Spilled oversized tool outputs | `ToolOutputSpiller` | `tool-outputs/<callId>.txt` |
| Per-session runtime state (docker mounts, browser containers) | `SessionState` | `state.json` |
| Per-turn file-edit checkpoints | `TurnCheckpointTracker` (in memory, `/rewind`) | — |
| LLM conversation | `AgentCore._conversation` (in memory; re-seeded from the store on resume/fork) | — |
| UI transcript blocks | `App._blocks` / `ConversationView` (TUI), `WebSessionBridge._liveMessages` (Web UI) | — |
| User config | `GlueConfig` (resolved) → `ConfigFile` (schema) | `~/.glue/config.yaml` |
| Trusted tools | `ConfigStore` | `preferences.json` |
| Credentials | `CredentialStore` | `credentials.json` |
| Model catalog | `loadCatalog` + `CatalogRefreshService` | bundled `models_generated.dart` + optional cache/override |
| Runtime adapters | `RuntimeFactory` (process-global registry) | registered from `cli/bin/glue.dart` |

Surfaces sharing the harness: interactive TUI (`App`), non-interactive print/JSON (`PrintRunner`), local browser workspace (`WebSessionBridge` via `glue web`), and ACP (`CliAcpDelegate` via `glue acp`, ephemeral by default per ADR-0002 with opt-in `--persist`).

## Configuration

`Environment.detect()` snapshots the process env (single `GLUE_HOME` owner:
`resolveGlueDir`); `GlueConfig.load()` resolves **CLI flag → env var →
`~/.glue/config.yaml` → default**, with per-area resolvers in
`config/config_resolvers.dart` (`shell`, `docker`, `web`, `observability`,
`context`, `skills`).

## Events

Two live vocabularies, both canonical within their layer:

- `AgentEvent` (`glue_core`) — the agent↔surface stream. Emitted by
  `AgentCore`, consumed by `App`, `WebTurnRunner`, and ACP (`agent_event_mapping.dart`),
  normalised for persistence/sharing by `session_event_normalizer.dart`.
- `RuntimeEvent` (`glue_core`) — narrow executor-level events, consumed only
  inside the harness/strategies boundary.

`McpPoolEvent` (strategies) carries MCP lifecycle signals up to the harness.

See ADR-0001 for why there is no third event hierarchy.
