# Architecture Overview

Glue is a Dart monorepo. The user-facing binary lives in `cli/`; the rest
of the codebase is split into reusable packages under `packages/`.

## Packages

| Package           | Path                        | Description                                                                                                                       |
| ----------------- | --------------------------- | --------------------------------------------------------------------------------------------------------------------------------- |
| `glue_core`       | `packages/glue_core/`       | Pure data types and contracts: `AgentEvent`, `ContentPart`, `ContextConfig`, `WorkspaceMapping`, `RunningCommandHandle`, `Tool`   |
| `glue_jsonrpc`    | `packages/glue_jsonrpc/`    | Shared JSON-RPC 2.0 message codec and stdio/WebSocket transports used by ACP and `glue web`                                       |
| `glue_strategies` | `packages/glue_strategies/` | Strategy interfaces + built-in impls: LLM clients, provider adapters, MCP client pool, `CommandExecutor` (host/docker), `Workspace`, `RuntimeFactory`, web backends, credentials |
| `glue_runtimes`   | `packages/glue_runtimes/`   | Cloud runtime adapters (`daytona/`, `sprites/`, `modal/`); shared bootstrap + FS transport                                        |
| `glue_harness`    | `packages/glue_harness/`    | Agent loop, `LlmClientFactory`, context & compaction, tools, skills, share exporter, config, sessions, observability              |
| `glue_server`     | `packages/glue_server/`     | ACP server (`AcpServer`, `AcpHttpHost`, `AgentEvent` → ACP mapping) and `glue web` HTTP/WebSocket host (`WebHost`, `WebServer`) + embedded Web UI assets |
| `cli`             | `cli/`                      | Binary entry (`bin/glue.dart`), App controller, TUI/terminal/rendering, slash commands, doctor, ACP delegate, and `glue web` bridge |

## Modules

| Module        | Location                                             | Description                                                                                                                   |
| ------------- | ---------------------------------------------------- | ----------------------------------------------------------------------------------------------------------------------------- |
| ACP           | `cli/lib/src/acp/` + `glue_server/lib/src/acp/`      | `AcpServer`, `AcpHttpHost`, `AgentEvent` → ACP mapping, and `CliAcpDelegate` (per-session core tools + ACP `mcpServers`)      |
| Agent         | `glue_harness/lib/src/agent/`                        | Core agent loop, `LlmClientFactory`, tool dispatch, prompt assembly, subagent manager                                         |
| App           | `cli/lib/src/app.dart` + `cli/lib/src/app/`          | Top-level event loop, state, message queue, progressive terminal enhancements, frame painting                                 |
| Catalog       | `glue_harness/lib/src/catalog/`                      | Bundled + remote + local model/provider catalog, `ModelRef` parsing                                                           |
| Commands      | `cli/lib/src/commands/`                              | CLI subcommands (`web`, `acp`, `mcp`, `session`, `catalog`, `trace`, …) and slash commands (`/model`, `/context`, `/rewind`, …) |
| Config        | `glue_harness/lib/src/config/`                       | `~/.glue/config.yaml` loading, env-var resolution, permission modes                                                           |
| Context       | `glue_harness/lib/src/context/`                      | Context budget/estimation, `/context` breakdown, cache-safe compaction, tool-output spiller, `TurnCheckpointTracker` (`/rewind`) |
| Core          | `glue_harness/lib/src/core/`                         | Service locator, environment helpers                                                                                          |
| Credentials   | `glue_strategies/lib/src/credentials/`               | Credential store (env vars + `~/.glue/credentials.json` with `0600` permissions)                                              |
| Doctor        | `cli/lib/src/doctor/`                                | `glue doctor` health checks; per-runtime sections for host/docker/cloud                                                       |
| Input         | `cli/lib/src/input/`                                 | Multiline editor, `@file`/`@image` expansion, clipboard image capture, streaming input handler                                |
| LLM           | `glue_strategies/lib/src/llm/`                       | Wire-protocol clients: `AnthropicClient`, `OpenAiClient`, `OpenAiResponsesClient`, `GeminiClient`, `OllamaClient` (`LlmClientFactory` lives in `glue_harness/lib/src/agent/llm_factory.dart`) |
| MCP           | `glue_strategies/lib/src/mcp_client/`                | MCP client pool, stdio/HTTP/WebSocket transports, OAuth 2.1 + PKCE/DCR                                                        |
| Observability | `glue_harness/lib/src/observability/`                | Local JSONL spans (`spans-*.jsonl`), `LoggingHttpClient` (`http-*.jsonl`), `OtlpHttpTraceSink` (OTLP/HTTP export), Chrome Trace / Firefox Profiler export (`chrome_trace.dart`), `DebugController` |
| Orchestrator  | `glue_harness/lib/src/orchestrator/`                 | Target-aware `PermissionGate`, tool-permission presets                                                                        |
| Providers     | `glue_strategies/lib/src/providers/`                 | Five provider adapters (`anthropic`, `openai`, `gemini`, `ollama`, `copilot`) mapping catalog providers to LLM clients        |
| Rendering     | `cli/lib/src/rendering/`                             | Markdown rendering, inline graphics, ANSI utilities                                                                           |
| Runtimes      | `glue_strategies/` + `glue_runtimes/`                | `CommandExecutor` + `Workspace` + `RuntimeSession`; built-in host/docker; cloud adapters daytona/sprites/modal                |
| Session       | `glue_harness/lib/src/session/`                      | Session manager (lifecycle on top of storage)                                                                                 |
| Share         | `glue_harness/lib/src/share/`                        | Session transcript exporter (`html` with inlined base64 images, `markdown`) and GitHub Gist publisher                         |
| Skills        | `glue_harness/lib/src/skills/`                       | 8-root skill discovery, lenient `SKILL.md` parser, resource discovery, `SkillTool` (`name`/`query`)                           |
| Storage       | `glue_harness/lib/src/storage/`                      | Session persistence (`meta.json`, `conversation.jsonl`, `state.json`, `attachments/<sha256>.<ext>`)                           |
| Terminal      | `cli/lib/src/terminal/`                              | Raw terminal I/O, startup capability probing, key/OSC/DEC protocol parsers                                                    |
| Tools         | `glue_harness/lib/src/agent/tools.dart` + `tools/`   | Built-in tool implementations (`read_file`, `write_file`, `edit_file`, `bash`, `list_directory`, `glob`, `grep`, web, subagents, skills, `DeferredToolCatalog`/`tool_search`/`call_tool`) |
| UI            | `cli/lib/src/ui/`                                    | Adaptive `SurfacePalette`, B2 status bar, prompt attachment strip, floating overlays, modals, docked `/skills` sheet          |
| Web           | `glue_strategies/lib/src/web/`                       | Web fetch, search, PDF extraction, browser automation backends                                                                |
| Web UI        | `cli/lib/src/web/` + `glue_server/lib/src/web/`      | `glue web` HTTP/same-origin WS server, embedded HTML/CSS/JS assets, `WebSessionBridge`, turn runner, and provider auth        |

## Entry Point

The entry point is `cli/bin/glue.dart`. It registers cloud runtime adapters
(`registerDaytonaRuntime()`, `registerSpritesRuntime()`, `registerModalRuntime()`)
with `RuntimeFactory`, then delegates to `cli/lib/src/app.dart` for the
interactive TUI or to a CLI subcommand handler (`web`, `acp`, `mcp`, `session`,
`catalog`, `trace`, `doctor`, `setup`, `config`, `completions`).

::: info
For detailed API documentation of each module, see the [API Reference](/api/).
:::
