# Development Setup

## Prerequisites

- Dart SDK 3.14+
- Git
- [just](https://github.com/casey/just) command runner (recommended)

## Clone and Install

```bash
git clone https://github.com/helgesverre/glue.git
cd glue
just deps       # runs `dart pub get` across the workspace + `npm ci` in website/
```

## Run from Source

```bash
# Run directly
dart run cli/bin/glue.dart

# Or build and install from the repo root
just install    # compiles → dist/glue, symlinks ~/.local/bin/glue
```

## Available Just Commands

The root `justfile` owns workspace-wide recipes (formatting, static analysis,
code generation, tests, and full checks) and imports two submodules: `cli` and
`website` (invoked as `just cli::<recipe>` or `just website::<recipe>`). The
library packages under `packages/` do not define separate `just` modules — run
root recipes or run `dart test` directly inside a package directory.

### From the repo root

```bash
just deps           # Resolve Dart pub workspace + website npm dependencies
just build          # Monorepo build pass (CLI binary + unified site)
just install        # Build CLI binary and symlink ~/.local/bin/glue
just format         # Format every Dart package + generated site reference
just format-check   # Fail if any Dart file is unformatted
just analyze        # Static analysis (`dart analyze --fatal-infos`) across the workspace
just gen            # Regenerate all committed codegen (mappers, Modal sidecar, CLI snapshots, site reference)
just gen-check      # Fail if any generated file is out of date
just test           # Run unit tests across every package in dependency order
just check          # Full monorepo quality gate (deps, format, gen, analyze, test, layers, architecture, site)
just clean          # Remove build artifacts across the workspace
```

### `cli::` module recipes (run from the repo root, or unqualified inside `cli/`)

```bash
just cli::build               # Compile AOT binary → dist/glue
just cli::install             # Build CLI binary and symlink to ~/.local/bin/glue
just cli::run                 # Build and run interactively
just cli::test                # Run CLI unit tests (accepts path args, e.g. `just cli::test test/llm/`)
just cli::e2e                 # CLI e2e tests (requires ollama + qwen3:1.7b)
just cli::integration         # Network-backed integration tests
just cli::check-layers        # Layer-import hygiene checker (`--strict`)
just cli::check-architecture  # Architecture-rules checker (`--strict`)
just cli::gen                 # Regenerate CLI snapshots: bundled model catalog, version constants, share HTML assets, Web UI assets, and session JSON schemas
just cli::docs                # Generate API docs (→ cli/doc/api)
```

Run `just --list` from the repo root (or `just cli::` / `just website::`) to
inspect all available recipes.

::: tip
Run `just check` from the repo root before submitting a pull request to run the
full monorepo quality gate.
:::

## Project Structure

The repo is a [Dart pub workspace](https://dart.dev/tools/pub/workspaces): a
single `pubspec.lock` and `.dart_tool/` at the root are shared by every member
package. Each package's `pubspec.yaml` opts in with `resolution: workspace`.

```text
glue/
  pubspec.yaml               # Workspace root (Dart 3.14+, lists members)
  analysis_options.yaml      # Shared lint + analyzer config (each package includes it)
  cli/                       # Binary entry, App controller, TUI, slash commands, Web/ACP wiring
  packages/
    glue_core/               # Pure data types and contracts
    glue_jsonrpc/            # Shared JSON-RPC 2.0 codec and stdio/WebSocket transports
    glue_strategies/         # Strategy interfaces + built-in impls (LLM clients, providers, MCP client, runtimes, web, credentials)
    glue_runtimes/           # Cloud runtime adapters (daytona, sprites, modal)
    glue_harness/            # Agent loop, LlmClientFactory, context/compaction, config, sessions, skills, share, tools, observability
    glue_server/             # ACP server + AgentEvent → ACP mapping, and `glue web` HTTP/WS host + embedded Web UI assets
  website/                   # Unified marketing + docs site (VitePress)
  docs/                      # Canonical reference material (models.yaml, plans, design)
  dist/glue                  # AOT binary output (gitignored, from `just cli::build`)
```
