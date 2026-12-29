<h1 align="center">Glue</h1>

<p align="center"><strong>A small coding agent for the terminal.</strong></p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-22c55e?style=flat-square&labelColor=0a0a0b" alt="license MIT"></a>
  <img src="https://img.shields.io/badge/dart-3.14+-3b82f6?style=flat-square&labelColor=0a0a0b" alt="dart 3.14+">
  <img src="https://img.shields.io/badge/platform-macos%20%7C%20linux%20%7C%20windows-7a7a7a?style=flat-square&labelColor=0a0a0b" alt="platform macos linux windows">
  <img src="https://img.shields.io/badge/status-alpha-facc15?style=flat-square&labelColor=0a0a0b" alt="status alpha">
  <a href="https://getglue.dev"><img src="https://img.shields.io/badge/website-getglue.dev-facc15?style=flat-square&labelColor=0a0a0b" alt="getglue.dev"></a>
</p>

---

## Install

Requires [Dart SDK](https://dart.dev/get-dart) >= 3.14 and [just](https://github.com/casey/just).

```bash
just install    # compile AOT binary → ~/.local/bin/glue
```

Or run directly without installing:

```bash
dart run bin/glue.dart
```

## Usage

```bash
glue                                    # start a new session
glue -m claude-sonnet-5-6               # choose model
glue --reasoning high                   # set reasoning effort
glue --resume                           # open session picker
glue --resume 1740654600000-abc         # resume a specific session
glue --resume 1740654600000-abc "pick up from here"  # resume + send prompt
glue --continue                         # resume most recent session
glue web                                # launch local browser workspace
glue acp --stdio                        # serve ACP over stdio for editors
glue completions install                # install shell completions for current shell
glue --help                             # show all options
```

### CLI flags

| Flag                   | Short | Description                                                                                      |
|------------------------|-------|--------------------------------------------------------------------------------------------------|
| `--help`               | `-h`  | Show usage information                                                                           |
| `--version`            | `-v`  | Print version (combine with `--json` or `--debug` for build metadata)                            |
| `--where`              |       | Print `GLUE_HOME` and resolved paths for config, credentials, sessions, logs, and cache          |
| `--print`              | `-p`  | Print response to stdout without interactive mode                                                |
| `--json`               |       | Output session conversation as JSON (implies `--print`)                                          |
| `--model`              | `-m`  | LLM model to use (`<provider>/<model>` or unambiguous catalog ID)                                |
| `--reasoning <effort>` |       | Reasoning effort for supported models (`auto\|off\|minimal\|low\|medium\|high\|xhigh\|max`)      |
| `--debug`              | `-d`  | Enable debug mode (adds redacted HTTP traces to `~/.glue/logs/http-YYYY-MM-DD.jsonl`)            |
| `--resume`             | `-r`  | Open session picker, or resume a session when given an ID / query                                |
| `--continue`           |       | Resume most recent session                                                                       |

### CLI subcommands

| Subcommand    | Description                                                               |
|---------------|---------------------------------------------------------------------------|
| `web`         | Launch the local Glue Web UI in your browser (`http://127.0.0.1:4583/`)   |
| `acp`         | Serve Glue's harness as an ACP agent over stdio (`--stdio`) or WebSocket  |
| `catalog`     | Inspect, refresh, locate, open, or edit the model catalog                 |
| `completions` | Install or uninstall shell completion scripts                             |
| `config`      | Initialize (`init`), locate (`path`), or validate (`validate`) config     |
| `doctor`      | Inspect Glue installation, runtime, config, and session health            |
| `mcp`         | Add, inspect, authenticate, and manage Model Context Protocol servers     |
| `session`     | List, inspect, diff, apply cloud patches, export, and validate sessions   |
| `setup`       | Show terminal setup steps and capability checks for Glue                  |
| `trace`       | Export recorded spans as a Chrome Trace Event / Firefox Profiler JSON     |

#### `--print` and stdin

In `--print` mode, glue reads piped stdin until EOF (so `cat file | glue -p "summarize"` works). When stdin is non-terminal but never closes — e.g. glue spawned by another process via `Process.start` without `process.stdin.close()`, or invoked from a background shell that inherits stdin — glue will block forever waiting for EOF that doesn't come. If you don't need to feed stdin, redirect it explicitly:

```bash
glue -p "..." < /dev/null
```

### Shell completions

```bash
glue completions install
glue completions install --shell zsh
glue completions install --shell bash
glue completions install --shell fish
glue completions install --shell powershell
glue completions install --shell pwsh
glue completions uninstall
glue completions uninstall --shell zsh
```

`install` and `uninstall` auto-detect your shell by default. You can override it
with `--shell`.

Supported shells: `zsh`, `bash`, `fish`, and `powershell` (`pwsh` alias).
`sh` does not provide a standard programmable completion API and is not supported.

For PowerShell, Glue updates the profile returned by
`$PROFILE.CurrentUserAllHosts` when `pwsh`/`powershell` is available.

### Configuration

Config is resolved in order: **CLI flags → env vars → `~/.glue/config.yaml` → catalog / built-in defaults**.
API keys and OAuth tokens live separately in environment variables or `~/.glue/credentials.json`.

Key environment variables:
- **Core & harness:** `GLUE_HOME`, `GLUE_MODEL` (`<provider>/<model>`), `GLUE_REASONING`, `GLUE_APPROVAL_MODE`, `GLUE_RUNTIME`, `GLUE_AUTO_COMPACT`, `GLUE_LAZY_TOOLS`, `GLUE_SKILL_PROMPT_MODE`, `GLUE_SKILLS_PATHS`, `GLUE_DEBUG`
- **Shell & Docker:** `GLUE_SHELL`, `GLUE_SHELL_MODE`, `GLUE_DOCKER_ENABLED`, `GLUE_DOCKER_IMAGE`, `GLUE_DOCKER_SHELL`, `GLUE_DOCKER_MOUNTS`
- **LLM providers:** `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, `MISTRAL_API_KEY`, `GROQ_API_KEY`, `OPENCODE_API_KEY`, `OPENROUTER_API_KEY`
- **Web & observability:** `BRAVE_API_KEY`, `TAVILY_API_KEY`, `FIRECRAWL_API_KEY`, `JINA_API_KEY`, `GLUE_SEARCH_PROVIDER`, `GLUE_BROWSER_BACKEND`, `OTEL_EXPORTER_OTLP_ENDPOINT` / `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`

Default models per enabled provider:

| Provider      | Default model         | Notes                        |
|---------------|-----------------------|------------------------------|
| `anthropic`   | `claude-sonnet-5-6`   | Catalog default model        |
| `openai`      | `gpt-6.2-sol`         | Responses API                |
| `gemini`      | `gemini-helium`       | Free & Paid tiers            |
| `opencode-go` | `deepseek-v4.1-flash` | OpenCode Go subscription     |
| `mistral`     | `mistral-large-4`     | OpenAI-compatible            |
| `groq`        | `gpt-oss-120b`        | OpenAI-compatible            |
| `ollama`      | `qwen3.8:27b`         | Local (`http://localhost:11434`) |
| `copilot`     | `claude-sonnet-5.6`   | GitHub OAuth device flow     |

Opt-in catalog providers (`enabled: false` by default; enable in `~/.glue/models.yaml`): `openrouter` (default `claude-sonnet-5.6`) and `local-vllm` (`local-model` at `http://localhost:8000/v1`).

Ollama hardware-tier suggestions:

| Hardware                  | Suggested pull                         |
|---------------------------|----------------------------------------|
| 16 GB laptop / CPU-only   | `ollama pull gemma4:e4b`               |
| 24–32 GB GPU / Apple Mac  | `ollama pull qwen3.8:27b` (default)    |
| 24–32 GB non-thinking SWE | `ollama pull devstral-small-2:24b`     |
| 48–64 GB+ workstation     | `ollama pull qwen4:35b-a3b`            |

Ollama tags default to Q4_K_M. For higher fidelity on large tool schemas, pull `:size-q5_K_M` (~1.2× memory),
`:size-q6_K` (~1.5×), or `:size-q8_0` (~2×) and select the tag in `/model`.

### Shell configuration

By default, glue uses `$SHELL` (or `sh` if unset) in non-interactive mode. Override via config or env vars:

```yaml
# ~/.glue/config.yaml
shell:
  executable: zsh # bash, zsh, fish, pwsh, sh
  mode: interactive # non_interactive | interactive | login
```

Interactive mode loads your rc files (`~/.bashrc`, `~/.zshrc`, etc.), giving access to aliases and shell functions.
Login mode loads profile files.

### Docker sandbox

Run all agent shell commands inside ephemeral Docker containers for isolation:

```yaml
# ~/.glue/config.yaml
docker:
  enabled: true
  image: ubuntu:24.04 # container image
  shell: sh # shell inside container
  fallback_to_host: true # fall back if Docker unavailable
  mounts: # always-mounted directories
    - /path/to/shared/libs
    - /path/to/data:ro # read-only mount
```

Or via environment: `GLUE_DOCKER_ENABLED=1 GLUE_DOCKER_IMAGE=alpine:latest glue`

The current working directory is always mounted at `/workspace` inside the container. Additional directories can be
mounted per-session (persisted in session state). Cloud sandboxes (`daytona`, `sprites`, `modal`) are also supported via
`runtime:` / `GLUE_RUNTIME`.

### Debug logging & tracing

Local observability span records are **always** written to `~/.glue/logs/spans-YYYY-MM-DD.jsonl`.

Enabling debug mode with `--debug` / `-d`, `GLUE_DEBUG=1`, `observability.debug: true`, or `/debug` at runtime
additionally wraps outbound HTTP clients and writes redacted HTTP request/response traces to
`~/.glue/logs/http-YYYY-MM-DD.jsonl`.

Optional OTLP/HTTP JSON trace export (`observability.otel` in `~/.glue/config.yaml` or `OTEL_EXPORTER_OTLP_*` /
`PHOENIX_*` env vars) exports spans to any OpenTelemetry collector independently of debug mode.

## Justfile commands

Inside `cli/` (`cli/justfile`):

```bash
just                    # list available commands
just build              # compile AOT native binary (→ ../dist/glue)
just install            # build + symlink to ~/.local/bin/glue
just uninstall          # remove ~/.local/bin/glue symlink
just reinstall          # unlink, rebuild from scratch, relink
just run                # build and run interactively
just test               # run cli package tests (pass args: just test test/llm/)
just e2e                # run e2e tests (needs ollama + qwen3:1.7b)
just integration        # run network-backed integration tests
just check-layers       # enforce harness layer-import boundaries
just check-architecture # run architecture governance rules
just gen                # regenerate cli snapshots (models, version, share/web assets, schemas)
just docs               # generate dartdoc API docs
just docs-serve         # generate and serve dartdoc locally
just release <ver>      # bump version, commit, tag, build
```

Workspace-wide quality targets (`just analyze`, `just check`, `just test`, `just gen`, `just format`, `just clean`) live in the repository root `justfile`.

## Testing

```bash
# From repo root — runs 2,700+ tests across all 7 workspace packages
just test

# From cli/ — CLI unit tests or Ollama-backed E2E tests
dart test
just e2e                               # or: dart test --run-skipped -t e2e
```

E2E tests exercise the full agent loop (LLM → tool call → tool execution → LLM response) headlessly via `AgentRunner`,
no terminal required. They require Ollama running locally:

```bash
ollama pull qwen3:1.7b                 # one-time setup
dart test --run-skipped -t e2e         # run e2e tests
```

> **Note:** `qwen3:1.7b` is the expected Ollama model for the current e2e suite. Small models are non-deterministic —
> e2e tests use a retry wrapper (3 attempts).

## Tools

The agent has access to these tools:

| Tool                       | Description                                                                                                       |
|----------------------------|-------------------------------------------------------------------------------------------------------------------|
| `read_file`                | Read file contents (400-line default cap on large files; supports `start_line`, `end_line`, and `numbered` lines) |
| `write_file`               | Create or overwrite a file                                                                                        |
| `edit_file`                | Apply exact find-and-replace edits, `replace_all`, or atomic multi-edit `edits[]` batches                         |
| `bash`                     | Run shell commands (configurable timeout)                                                                         |
| `grep`                     | Search file contents with regex (`glob`, `case_insensitive`, `context_lines`, `files_only`, `max_results`)        |
| `glob`                     | Find files by glob pattern (`**`, `*`, `?`, `{a,b}`) while skipping common build/VCS directories                  |
| `list_directory`           | List directory entries                                                                                            |
| `spawn_subagent`           | Spawn a read-only child agent for a subtask                                                                       |
| `spawn_parallel_subagents` | Run multiple subagents concurrently                                                                               |
| `web_fetch`                | Fetch URL content as markdown; handles PDFs with OCR fallback                                                     |
| `web_search`               | Search the web via Brave, Tavily, Firecrawl, or keyless DuckDuckGo fallback                                       |
| `web_browser`              | Browser automation via Chrome DevTools Protocol (screenshots, navigation, interaction)                            |
| `skill`                    | List, search (`query`), or activate Agent Skills from agentskills.io-compatible definitions                       |
| `tool_search`              | Search deferred built-in and MCP tools to inspect parameter schemas without bloating the system prompt            |
| `call_tool`                | Invoke a deferred built-in or MCP tool by name while preserving per-target permission checks                      |
| MCP tools                  | Dynamically discovered from configured MCP servers (`McpClientPool`), exposed via `tool_search`/`call_tool`       |

## Architecture

Glue is organized as a 7-package Dart pub workspace:

- `packages/glue_core` — shared data model (`Message`, `LlmChunk`, `AgentEvent`, `Tool`, `ModelCatalog`, `UsageStats`)
- `packages/glue_jsonrpc` — JSON-RPC 2.0 codec and stdio / WebSocket transports
- `packages/glue_strategies` — LLM clients & provider adapters, credentials, MCP client pool, shell/Docker executors, web fetch/search/browser
- `packages/glue_runtimes` — cloud sandbox runtimes (`daytona`, `sprites`, `modal`)
- `packages/glue_harness` — `AgentCore`, `AgentManager`, `ContextManager`, `TurnCheckpointTracker`, `PermissionGate`, `SessionStore`, `SkillRegistry`, `Observability`
- `packages/glue_server` — ACP server (`AcpServer`, `AcpHttpHost`) and local Web UI host (`WebHost`, embedded assets)
- `cli` — interactive TUI, CLI commands (`glue`, `glue web`, `glue acp`, …), and wiring

```
Surfaces
  ├─ Interactive TUI (cli)
  │    ├─ Terminal (raw I/O, DEC-2026 sync frames, CSI/SGR mouse, paste, TerminalEnhancements)
  │    ├─ Layout (output zone, floating overlay, hairline divider, PromptAttachmentStrip, multiline input, B2 footer)
  │    ├─ AppFramePainter + TranscriptModel (block projection, drag selection, live tool rows, toast)
  │    ├─ TextAreaEditor (multiline editing, history, word motion, FollowUpQueue while streaming)
  │    └─ Panels & Overlays (PanelModal, ConfirmModal, SkillsDockedPanel, Slash/Shell/@file overlays)
  ├─ Web UI (`glue web` → WebHost + WebSessionBridge over JSON-RPC WebSocket)
  └─ ACP Server (`glue acp` → AcpServer + CliAcpDelegate over stdio or WebSocket)

Harness (`glue_harness`)
  ├─ AgentCore (ReAct streaming loop, parallel tool calls, maxIterations guard)
  │    ├─ ContextManager (proactive/overflow compaction, ToolOutputSpiller)
  │    ├─ TurnCheckpointTracker (pre-edit file snapshots for `/rewind`)
  │    ├─ PermissionGate (ApprovalMode + ToolTrust + deferred target resolution)
  │    └─ AgentManager (depth-limited subagents with JSONL event persistence)
  ├─ Tools (`read_file`, `write_file`, `edit_file`, `bash`, `grep`, `glob`, `list_directory`,
  │         `web_*`, `skill`, `spawn_*`, `tool_search`, `call_tool`, DeferredToolCatalog)
  ├─ SessionStore (schema v5 `meta.json`, `conversation.jsonl`, `.lock`, `attachments/`, `tool-outputs/`)
  ├─ Skills (SkillRegistry across 8 discovery roots, compact prompt index + `skill(query:)`)
  └─ Observability (`JsonlFileSink` for `spans-*.jsonl` & debug `http-*.jsonl`, `OtlpHttpTraceSink`, `LoggingHttpClient`)

Strategies & Runtimes (`glue_strategies`, `glue_runtimes`)
  ├─ Provider Adapters (Anthropic, OpenAI Chat/Responses, Gemini, Ollama, Copilot across 10 catalog providers)
  ├─ McpClientPool (stdio / HTTP+SSE / WebSocket transports, OAuth discovery & token storage)
  ├─ Runtimes (Host, Docker, Daytona, Sprites, Modal via RuntimeFactory)
  └─ Web (Fetch HTML/PDF/OCR/Jina, Search Brave/Tavily/Firecrawl/DuckDuckGo, Browser Local/Docker/Browserbase/Browserless/Steel/Anchor/Hyperbrowser)
```

The TUI and agent core run on separate async tracks — the UI stays responsive because input events and agent events
merge into a single throttled render cycle (~60fps) via Dart streams.

## Keyboard shortcuts

| Shortcut                 | Action                                                                                          |
|--------------------------|-------------------------------------------------------------------------------------------------|
| `Enter`                  | Submit input (or queue a follow-up prompt / run slash command while streaming)                  |
| `Shift+Enter` / `\`+`Enter` | Insert a newline in the multiline prompt                                                     |
| `Shift+Tab`              | Toggle approval mode (`confirm` ↔ `auto`)                                                       |
| `Esc`                    | Clear transcript selection, dismiss overlay/panel, pop last pending image (idle), or cancel run |
| `Ctrl+C`                 | Cancel active run / double-tap to exit                                                          |
| `Ctrl+D`                 | EOF on empty prompt (toggles diagnostics tab inside `/skills`)                                  |
| `Ctrl+Shift+C`           | Copy active transcript selection to clipboard                                                   |
| `Ctrl+End`               | Jump to bottom of transcript and resume follow-tail                                             |
| `Ctrl+U`                 | Clear line before cursor                                                                        |
| `Ctrl+K`                 | Kill line after cursor                                                                          |
| `Ctrl+W` / `Alt+Backspace` | Delete previous word                                                                          |
| `Alt+Left` / `Alt+Right` | Move cursor to previous / next word                                                             |
| `Ctrl+A` / `Home`        | Move to start of line                                                                           |
| `Ctrl+E` / `End`         | Move to end of line                                                                             |
| `Up` / `Down`            | Move across logical lines or navigate input history                                             |
| `Tab`                    | Accept autocomplete (or trigger shell completion in `!` bash mode)                              |
| `PageUp` / `PageDown`    | Scroll output                                                                                   |
| Mouse drag / `Shift`-drag | Drag to select & copy transcript text (`Shift`-drag bypasses capture for native terminal select) |
| `!`                      | Enter bash mode (at start of empty line; `Backspace` at column 0 exits)                         |

## Brand

- **Yellow**: `#FACC15` — primary accent, prompt chevron, status highlights
- **Near-black**: `#0A0A0B` — dark terminal backgrounds, surfaces
- **Warm white**: `#FAFAFA` — primary text on dark surfaces
- **Gold**: `#EAB308` — hover states, secondary accent
- **Amber**: `#F59E0B` — warnings, tool call highlights

The TUI uses an adaptive `SurfacePalette` that flips automatically via terminal color-scheme reporting (`CSI ? 996 n` / `CSI ? 2031 h`):
- **Dark obsidian** (default): 256-color surfaces `234` (surface), `237` (selection), `236` (chip), `238` (hairline border)
- **Light stone**: 256-color surfaces `255` (surface), `253` (selection), `254` (chip), `250` (hairline border)
