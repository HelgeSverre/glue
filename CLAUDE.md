# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Repository Structure

Monorepo with three components:

- `cli/` — Main Glue CLI application (Dart). This is where most development happens.
- `website/` — Unified marketing + docs site (VitePress), served at getglue.dev
- `docs/` — Canonical reference material (models.yaml, plans, design docs)

## CLI Command Surface Conventions

When adding user-facing commands, prefer these surfaces consistently:

- **Top-level CLI subcommands** (`glue <noun> <verb>`) for non-interactive, scriptable, setup, diagnostic, and filesystem-oriented workflows.
  - Existing: `glue completions install`, `glue config init|path|validate`, `glue catalog show`, `glue doctor`
- **Slash commands** (`/command`) for interactive TUI actions inside a running Glue session.
  - Examples: `/model`, `/resume`, `/provider`, `/config`
- **Global flags** on the root `glue` command for cross-cutting concerns: `--version`, `--where` (paths report), `--print`/`-p`, `--json`, `--model`, `--resume`/`-r`, `--continue`, `--debug`.

Naming guidance:

- Prefer **noun namespaces** for extensible CLI areas: `glue config init`, `glue config show`, `glue doctor`.
- Avoid adding one-off top-level verbs when the feature naturally belongs under an existing noun namespace.
- Keep interactive slash command behavior and non-interactive CLI behavior aligned where practical, but do not force them to share the same exact grammar if that harms UX.
- If introducing a new command family, document the reasoning in `docs/plans/` first when the surface area is non-trivial.
- For any user-facing stdout from a `Command<int>`, follow `docs/design/cli-output-formatting.md` — brand markers (`brandDot`, `markerOk/Warn/Error/Info`), the `*_format.dart` extraction pattern, and `styledOrPlain()` for TTY/`NO_COLOR` safety.

## Toolchain

CI pins Dart **3.14.1** (`.github/workflows/*.yml`). `dart format` output
changes between SDK releases, so `just check` is only meaningful on the pinned
version — a newer local SDK will report formatting drift that CI does not have.
Install 3.14.1 (or bump the pin and run `dart format .` in the same commit).

## Common Commands

The repo is a Dart pub workspace, so `deps`, `format`, and `analyze` are
single repo-wide commands and live only in the **root** justfile. Run these
from the repo root. `cli/` and `website/` keep justfiles for their own
build/run/release workflows.

```sh
# Quality gate (run before committing)
just check                                 # format + gen-check + analyze + test + layers + architecture + site
just analyze                               # dart analyze --fatal-infos, whole workspace
just format                                # dart format . + prettier on website/generated
just test                                  # unit tests for every package
just cli::test test/llm/                   # path filters are per-package, not repo-wide

# Architecture guardrails (`just check` runs both)
just cli::check-layers        # package/subsystem import direction, all packages
just cli::check-architecture  # banned legacy files, single-owner paths, entropy budgets

# Codegen (build_runner, model catalog, version, site reference)
just gen                                   # regenerate everything committed
just gen-check                             # fail if any generated file is stale

# Build & run
just cli::build                            # AOT binary → dist/glue
just cli::run                              # build, then run interactively
cd cli && dart run bin/glue.dart           # run from source, no build

# CLI-only test loops (from repo root)
just cli::test                             # cli package tests only
just cli::e2e                              # requires Ollama + qwen3:1.7b
just cli::integration                      # live DuckDuckGo, Hyperbrowser, etc.

# Live cloud-runtime suites (opt-in, need credentials)
just daytona / just sprites / just modal
```

## Architecture

Glue is a terminal-native coding agent. The codebase is a Dart monorepo:

- `packages/glue_core/` — pure data types and contracts shared everywhere (`AgentEvent`, `ContentPart`, `WorkspaceMapping`, `RunningCommandHandle`).
- `packages/glue_jsonrpc/` — JSON-RPC 2.0 message types, codec, stdio/WebSocket transports. Shared by the ACP server and the MCP client; depends on nothing else.
- `packages/glue_strategies/` — strategy interfaces and built-in implementations (`CommandExecutor` + `HostExecutor` + `DockerExecutor`, `Workspace` + `LocalWorkspace`, `RuntimeFactory` + `RuntimeSession`, web search/browser providers).
- `packages/glue_runtimes/` — cloud runtime adapters (`daytona/`, `sprites/`, `modal/`) registered with `RuntimeFactory` from the cli surface. Shared bootstrap + FS transport live under `src/common/`.
- `packages/glue_harness/` — agent loop and supporting machinery: `AgentCore`/`AgentRunner`/`AgentManager`, `LlmClient` impls (`anthropic/`, `openai/`, `ollama/`) + `LlmFactory`, provider adapters (`AnthropicAdapter`, `OpenAiCompatibleAdapter`, `CopilotAdapter`), model catalog, tool implementations, `ServiceLocator`, MCP client, observability.
- `packages/glue_server/` — ACP server (JSON-RPC framing, stdio/WS transport) + `agent_event_mapping` from `AgentEvent` to ACP updates.
- `cli/` — the user-facing binary (`bin/glue.dart`) and surface-only code: `lib/src/app.dart` (App controller), `lib/src/terminal/` + `lib/src/rendering/` + `lib/src/ui/` (TUI), `lib/src/input/` (LineEditor, file-ref expansion), `lib/src/commands/` (subcommands + slash registry), `lib/src/doctor/`, `lib/src/conversation/`.

Cross-cutting layers:

**Agent loop** (`glue_harness/agent/`): `AgentCore` runs the LLM↔tool ReAct loop, streaming `AgentEvent`s (sealed class — use switch/case pattern matching). `AgentRunner` executes agents headlessly. `AgentManager` spawns subagents. Every surface builds its file/shell tools from `buildCoreTools` in `agent/tool_registry.dart` — do not hand-list them.

**App controller** (`cli/lib/src/app.dart`): Event-driven architecture merging terminal input and agent events into a single stream. 60fps async rendering with scroll regions. Never blocks. It is orchestration only — the state it drives lives in dedicated modules under `cli/lib/src/app/`: `transcript_model.dart` (laid-out transcript, selection, scroll), `transcript_projection.dart` (blocks → rows), `tool_call_ui.dart` (tool-call lifecycle), `bash_runner.dart` (`! command` execution), `print_runner.dart` (headless `--print`/`--json`).

**LLM clients** (`glue_strategies/lib/src/llm/`): `LlmClient` interface with implementations for Anthropic (SSE), OpenAI/Mistral (SSE), and Ollama (NDJSON). `LlmFactory` creates clients from config. `MessageMapper` bridges Glue's internal message shape to each provider wire format.

**Provider adapters** (`glue_strategies/lib/src/providers/`): Higher-level provider abstraction layered on top of `llm/`. Handles auth (API key, OAuth device code for Copilot), model resolution, and compatibility quirks per provider.

**Model catalog** (`glue_harness/catalog/`): Parses `docs/reference/models.yaml` into an in-memory catalog. `models_generated.dart` is the bundled snapshot regenerated via `just gen` (checked by `just gen-check`).

**Runtimes** (`glue_strategies/shell/` + `glue_strategies/fs/` + `glue_strategies/runtime/` + `glue_runtimes/`): `CommandExecutor` + `Workspace` + `RuntimeSession` contracts in `glue_strategies`; built-in `host`/`docker` adapters there; `daytona`/`sprites`/`modal` adapters in `glue_runtimes` registered at startup from `cli/bin/glue.dart` via `register*Runtime()`. `RuntimeFactory.create` resolves the active runtime per session.

**Config & storage** (`glue_harness/config/`, `storage/`, `session/`, `core/`, and `glue_strategies/credentials/`): `GlueConfig` resolves CLI args → env vars → `~/.glue/config.yaml` → defaults. `CredentialStore` holds API keys/tokens. `SessionStore`/`SessionManager` persist conversation sessions. `core/environment.dart` centralizes GLUE_HOME path resolution.

**Rendering** (`cli/lib/src/terminal/` + `rendering/` + `ui/`): Raw terminal I/O and ANSI rendering; layout with output/overlay/status/input zones; markdown renderer. `ui/` holds higher-level interactive components — modals, docked panels, autocomplete overlays, responsive tables, theme tokens/recipes.

**Input** (`cli/lib/src/input/`): `LineEditor`, `TextAreaEditor`, file-reference expansion (`@file`), and streaming input handling.

**Commands** (`cli/lib/src/commands/`): Top-level CLI subcommands (`ConfigCommand`, `DoctorCommand`, `McpCommand`), slash-command registry, completions, and per-slash command classes (`/model`, `/runtime`, `/mcp`, …).

**Orchestration** (`glue_harness/orchestrator/`): Permission gating for tool execution (approval modes, allow/deny lists).

**Web** (`glue_strategies/lib/src/web/`): Split into `web/search/` (providers: Brave, DuckDuckGo, Firecrawl, Tavily) and `web/browser/` (local + remote providers: Anchor, Browserbase, Browserless, Docker, Hyperbrowser, Steel) plus `web/fetch/` (HTML→markdown, Jina reader, PDF/OCR, truncation).

**Doctor** (`cli/lib/src/doctor/`): Installation and config health checks surfaced by `glue doctor`, including a per-runtime block (host / docker / daytona / sprites / modal).

**Other key modules**: `glue_harness/skills/` (skill discovery and execution), `glue_harness/tools/` (web/subagent tools), `glue_harness/observability/` (tracing + OTLP/HTTP export via `otlp_http_trace_sink.dart` — emits a stable `session.id` resource attribute per Glue CLI process so observability backends following the OpenInference convention can group multiple traces from one invocation).

## Architecture guardrails

Two checkers run inside `just check` and are meant to be treated as build
errors, not suggestions:

- `cli/tool/check_layers.dart` — a package may import only from lower-rank
  packages (`core 0 → strategies 10 → harness 20 → adapter 25 → surface 30`).
- `cli/tool/check_architecture.dart` — deletes-stay-deleted (`session_event.dart`
  and friends), single-owner rules (the Glue home directory, atomic writes), a
  **hard rule** that a `catch (_)` body may not be empty (use
  `bestEffort`/`bestEffortSync` from `glue_core` for cleanup, or put the reason
  inside the braces), and **ratchets**: files reading `Platform.environment`,
  non-command console writers, and per-file line budgets for the known god
  objects.

When a ratchet fires, the fix is a module or a deletion, not a bigger budget.
Lowering a budget after an extraction is part of the same PR. The rationale and
per-round history live in `docs/architecture/governance/`.

## Code Conventions

- **Imports**: Always use `package:glue/` imports (enforced by lint rule `always_use_package_imports`). Barrel export via `lib/glue.dart`.
- **Events/unions**: Sealed classes for `AgentEvent`, `LlmChunk`, `TerminalEvent` — pattern match with switch/case destructuring.
- **Streaming**: Use `Stream<T> async*` generators.
- **Tool interface**: `abstract class Tool` with `execute(Map<String, dynamic>) → Future<String>`.
- **Tests**: Mirror `lib/src/` structure in `test/`. E2E tests tagged `@Tags(['e2e'])` and network-backed integration tests tagged `@Tags(['integration'])` are both skipped by default — run explicitly with `just e2e` / `just integration`.
- **Linting**: Based on `package:lints/recommended.yaml` with strict additions (see `analysis_options.yaml`).
- **Functional over imperative**: Prefer `.where(...)`, `.map(...)`, `.toList()`, `.join('\n')`, `Map.fromEntries(...)` and small extensions like `sortBy` over `for`/`if` collection literals or `StringBuffer` loops when the code is a pure filter, transform, or aggregate. Mutation-heavy or multi-stage logic stays imperative.
- **Inline the chain**: When building a structured map literal, inline the `.map(...)` / `Map.fromEntries(...)` call directly at the value position rather than extracting `final properties = ...` / `final required = ...` locals — the literal stays the structural shape, and the chains read top-to-bottom alongside the keys they belong to.
- **Block body for map builders**: Methods that return a multi-key map literal (e.g. `toSchema`, `toJson`) should use a block body with `return { ... };` rather than an arrow expression body. The block makes intermediate steps and the literal's shape easier to scan.
- **SVG/banner geometry**: The `website/scripts/og/` and `website/scripts/badges/` generators must derive every position and width from named padding/font-metric constants — no hardcoded text x or `+ 26`-style magic offsets. If you change either generator, run the geometry debug snippet (see comments in `design-tokens.mjs`) before rendering, and visually inspect at least one descender-bearing headline and the largest icon size. Use the `svg-text-geometry` skill for the general pattern.

## CI

- **ci-monorepo-check.yml**: Runs on PR/push — formatting, analyze, tests
- **ci-matrix-os.yml**: Cross-platform tests (Ubuntu, macOS, Windows)
- **integration-e2e-nightly.yml**: Nightly Ollama e2e tests with qwen3:1.7b
