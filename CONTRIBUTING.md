# Contributing

Thanks for contributing to Glue.

This repository is a Dart monorepo. Most code changes happen under `cli/` or `packages/`.

## Prerequisites

- [Dart SDK](https://dart.dev/get-dart) 3.14.1 (pinned — CI uses exactly
  this version, and `dart format` output differs between releases)
- [`just`](https://github.com/casey/just) for the repo shortcuts used throughout this project
- Node.js if you are working on `website/`

## Repository Layout

```text
cli/                       User-facing binary (bin/glue.dart) + TUI, commands, doctor
packages/
  glue_core/               Pure data types and contracts (AgentEvent, ContentPart, ...)
  glue_jsonrpc/            JSON-RPC 2.0 codec and stdio / WebSocket transports
  glue_strategies/         LLM clients, provider adapters, MCP client, shell/Docker executors, web tools
  glue_runtimes/           Cloud runtime adapters (daytona, sprites, modal)
  glue_harness/            Agent loop, ContextManager, TurnCheckpointTracker, PermissionGate, SessionStore, skills, observability
  glue_server/             ACP server + local Web UI host (`glue web`) and embedded assets
schemas/                   JSON Schemas for persisted sessions (`meta-v5`, `conversation-event-v1`)
website/                   Unified marketing + docs site (VitePress), served at getglue.dev
docs/                      Reference docs, architecture notes, ADRs, and model catalog source
```

See `CLAUDE.md` for a deeper architectural overview.

## Development Setup

From the repository root (Dart pub workspace resolves `cli/` and all `packages/*` together):

```sh
just deps          # dart pub get + npm ci --prefix website
```

Or individually:

```sh
dart pub get
npm ci --prefix website
```

## Common Commands

From the repository root (wraps `cli` and `website` `just` submodules):

```sh
just              # list available recipes
just build        # monorepo build (CLI binary + website)
just test         # unit tests across all 7 workspace packages
just analyze      # dart analyze --fatal-infos across the workspace
just check        # full quality gate (deps, format-check, gen-check, analyze, test, layer/arch checks, website::check)
just gen          # regenerate build_runner mappers, model catalog, version, web/share assets, site reference
just gen-check    # verify generated files are up to date
just format       # format every Dart package + generated site reference
just clean        # clean build artifacts everywhere
```

Module shortcuts (`cli` and `website`):

```sh
just cli::build
just cli::install
just cli::test                # CLI package tests only (accepts path filters)
just cli::e2e                 # Ollama-backed e2e suite (requires qwen3:1.7b)
just cli::integration         # Network-backed integration suite
just cli::check-layers        # Layer-import hygiene checker (--strict)
just cli::check-architecture  # Architecture governance rules checker (--strict)
just website::dev             # serve getglue.dev locally
just website::build           # build the unified site
just website::check           # consistency check + VitePress build
```

Live cloud runtime suites (require credentials):

```sh
just daytona     # DAYTONA_API_KEY
just sprites     # SPRITES_TOKEN
just modal       # modal CLI + login
```

For CLI-focused work, you can also run commands inside `cli/`:

```sh
cd cli

dart run bin/glue.dart                    # run from source
just build                                # build AOT binary → ../dist/glue (with version metadata)

# quick inner-loop checks
dart format --output=none --set-exit-if-changed .
dart analyze --fatal-infos                # zero-warning bar
dart test

# single test file
dart test test/llm/anthropic_client_test.dart

# CLI codegen snapshots (whole workspace: `just gen` / `just gen-check` at root)
just gen          # regenerate bundled model catalog, version, share/web assets, schemas
```

## Before Opening a Pull Request

Run the relevant validation for your change from the repository root:

### For most CLI changes

```sh
just format-check
just analyze
just cli::test
just cli::check-layers
just cli::check-architecture
```

### For changes inside `packages/`

Run targeted package tests during iteration, then the workspace gate to catch cross-package regressions:

```sh
(cd packages/glue_harness && dart test)
just check
```

### For generated model catalog, mapper, or web/share asset changes

If you touch `docs/reference/models.yaml`, `@MappableClass` models, `cli/lib/src/web/`, or `docs/reference/` sources used by the site:

```sh
just gen
just gen-check
```

### For monorepo-wide or website changes

```sh
just check
```

## Pull Request Guidelines

Keep pull requests focused, reviewable, and easy to validate.

1. Keep changes scoped to a single problem where practical.
2. Add or update tests for behavior changes.
3. Update documentation for user-facing changes.
4. Regenerate derived files when required (`just gen` / `just gen-check`).
5. Write a clear PR description that explains:
    - the problem
    - the approach
    - any tradeoffs or follow-up work

## Code Style Notes

For CLI code in `cli/`:

- Use `package:glue/` imports (enforced by `always_use_package_imports`).
- Prefer small, targeted diffs.
- Match existing patterns and naming in the surrounding code.
- Treat `dart analyze --fatal-infos` as a zero-warning bar.
- Sealed classes (`AgentEvent`, `LlmChunk`, `TerminalEvent`) — pattern match with switch/case destructuring.
- Prefer functional collection idioms (`.where`, `.map`, `.toList`, `Map.fromEntries`) over imperative loops for pure filter/transform/aggregate code.

For user-facing stdout from a `Command<int>`, follow `docs/design/cli-output-formatting.md` —
brand markers (`brandDot`, `markerOk/Warn/Error/Info`), the `*_format.dart` extraction pattern,
and `styledOrPlain()` for TTY/`NO_COLOR` safety.

## Reporting Issues

When opening an issue, include:

- expected behavior
- actual behavior
- reproduction steps
- environment details such as OS, Dart version, shell, and provider configuration if relevant

## Need More Context?

See:

- [`README.md`](README.md) for the top-level project overview
- [`cli/README.md`](cli/README.md) for CLI-specific details
- [`CLAUDE.md`](CLAUDE.md) for repository architecture and workflow guidance used by coding agents
