# Testing

## Running Tests

The root `justfile` runs unit tests across every Dart package in dependency
order, and exposes `cli` and `website` submodules (`just cli::…`,
`just website::…`).

```bash
# Run all unit tests across the monorepo (all packages)
just test

# CLI unit tests only (from repo root)
just cli::test

# Run CLI tests in a specific directory
just cli::test test/llm/

# Run CLI e2e integration tests (requires: ollama + qwen3:1.7b)
just cli::e2e

# Run network-backed CLI integration tests
just cli::integration

# Live cloud runtime suites (require provider credentials/CLI)
just daytona
just sprites
just modal
```

Or using Dart directly inside any package (for example, `cli/` or
`packages/glue_harness/`):

```bash
dart test
dart test test/llm/
dart test --run-skipped -t e2e
```

## Test Conventions

- Tests live in `test/` mirroring the `lib/src/` structure
- Unit tests use the standard `package:test` framework
- Test files are named `*_test.dart`
- Use descriptive `group()` and `test()` names
- E2E tests are tagged with `@Tags(['e2e'])` and skipped by default

## Static Analysis & Quality Gate

Workspace-wide quality checks run from the repo root (and layer/architecture
checks live in the `cli::` module):

```bash
just analyze                   # dart analyze --fatal-infos (all packages)
just format                    # dart format . + Prettier on generated site reference
just format-check              # fail if any Dart file is unformatted
just gen-check                 # fail if any generated file is out of date
just cli::check-layers         # strict package layer-import hygiene check
just cli::check-architecture   # strict architecture governance rules check
just check                     # full monorepo quality gate (all of the above + tests + website::check)
```

::: tip
Run `just check` from the repo root before submitting a PR to catch formatting,
codegen drift, static analysis, layer hygiene, test, and site consistency
issues across the whole monorepo.
:::
