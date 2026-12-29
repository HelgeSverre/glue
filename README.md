<h1 align="center">Glue</h1>

<p align="center"><strong>A small coding agent for the terminal — with a local Web UI and ACP server.</strong></p>

<p align="center">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-22c55e?style=flat-square&labelColor=0a0a0b" alt="license MIT"></a>
  <img src="https://img.shields.io/badge/dart-3.14+-3b82f6?style=flat-square&labelColor=0a0a0b" alt="dart 3.14+">
  <img src="https://img.shields.io/badge/platform-macos%20%7C%20linux%20%7C%20windows-7a7a7a?style=flat-square&labelColor=0a0a0b" alt="platform macos linux windows">
  <img src="https://img.shields.io/badge/status-alpha-facc15?style=flat-square&labelColor=0a0a0b" alt="status alpha">
  <a href="https://getglue.dev"><img src="https://img.shields.io/badge/website-getglue.dev-facc15?style=flat-square&labelColor=0a0a0b" alt="getglue.dev"></a>
</p>

---

Edits files, runs shell commands, keeps resumable sessions, and ships with both an interactive terminal UI (`glue`) and a local browser workspace (`glue web`) over the same session store. The web tooling is a bit more developed than in most coding agents — Chrome DevTools browser automation, fetch with PDF/OCR fallback, and search — because I use Glue for scraping and automation about as much as for coding. Runs on your host, in a Docker sandbox, or in cloud sandboxes (Daytona, Sprites, Modal).

## Terminal UI

![Glue TUI walkthrough — @image prompt attachment, live in-place tool calls and inline diff, floating slash menu, /context breakdown, docked /skills sheet, and /rewind checkpoints](docs/assets/glue-demo.webp)

[Chat & inline diff](docs/assets/glue-tui-chat.png) · [Floating slash menu](docs/assets/glue-tui-slash.png) · [Docked `/skills` sheet](docs/assets/glue-tui-skills.png)

## Local Web UI (`glue web`)

Run `glue web` to open a loopback-authenticated browser workspace (`http://127.0.0.1:4583/`) backed by the exact same `~/.glue/sessions/` store as the TUI — with grouped project/day session navigation, inline image attachments + lightbox, expandable unified diffs, live Context & Stats breakdown, `/skills` browser, and in-browser provider auth.

![Glue Web UI walkthrough — grouped session sidebar, inline image preview and lightbox, expanded unified diff, live Context & Stats panel, /skills modal, and slash autocomplete](docs/assets/glue-web-demo.webp)

[Web workspace screenshot](docs/assets/glue-web.png) · [Skills modal screenshot](docs/assets/glue-web-skills.png)

## Highlights

- **Interactive TUI & progressive terminal support:** live in-place tool calls with inline unified diffs, floating slash/`@file`/`!shell` overlays, prompt-pinned image attachments (`⌘V`, `/paste`, `@image.png`), follow-up queueing while streaming, and progressive terminal protocols (Kitty inline thumbnails, DEC-2026 synchronized frames, OSC 5522 clipboard, adaptive dark/light palette).
- **Lean context & safe edits:** lazy tool search (`tool_search` + `call_tool`), compact skill indexes, `/context` token breakdown, proactive + overflow `/compact` compaction, and per-turn file-edit checkpoints with `/rewind`.
- **Sessions & sharing:** persistent v5 sessions with content-addressed `attachments/`, `--resume` / `--continue`, `/history` forking, `glue session` CLI (`list`, `show`, `diff`, `apply`, `export`, `validate`), and self-contained `/share` HTML/Markdown exports with inlined images.
- **Extensible tooling:** built-in file, shell, grep/glob, web fetch/search/CDP browser, read-only parallel subagents, [Agent Skills](https://agentskills.io), and MCP servers (stdio, Streamable HTTP/SSE, WebSocket, OAuth) via `glue mcp`.
- **Editor integration:** built-in ACP server (`glue acp --stdio` or `--ws`, with opt-in `--persist`) for ACP-compatible editors.

## Packages

| Directory                  | Description                                                                                                |
| -------------------------- | ---------------------------------------------------------------------------------------------------------- |
| [`cli/`](cli/)             | Glue CLI, interactive TUI, and subcommands (`glue`, `glue web`, `glue acp`, `glue mcp`, `glue session`, …) |
| [`packages/`](packages/)   | Dart workspace libraries (`glue_core`, `glue_jsonrpc`, `glue_strategies`, `glue_runtimes`, `glue_harness`, `glue_server`) |
| [`schemas/`](schemas/)     | JSON Schemas for persisted session metadata (`meta-v5`) and transcript events (`conversation-event-v1`)    |
| [`website/`](website/)     | Unified marketing + docs site (VitePress) — served at `getglue.dev`                                        |
| [`docs/`](docs/)           | Canonical reference docs (`docs/reference/models.yaml`, config, sessions, TUI), architecture notes & ADRs  |
| [`backlog/`](backlog/)     | Backlog.md task and milestone tracking                                                                     |

## Quick start

Requires [Dart SDK](https://dart.dev/get-dart) ≥ 3.14 and [just](https://github.com/casey/just).

```bash
just install    # compile AOT binary → ~/.local/bin/glue
```

See [`cli/README.md`](cli/README.md#install) for run-from-source and additional install options.

Set an API key (or authenticate via `/provider` or `glue web`) and launch:

```bash
export ANTHROPIC_API_KEY=sk-...
glue
```

Enabled catalog providers out of the box: **Anthropic**, **OpenAI**, **Google Gemini**, **OpenCode Go**, **Mistral**, **Groq**, **GitHub Copilot** (OAuth device flow), and **Ollama** (local) — plus opt-in **OpenRouter** and **local vLLM** via `~/.glue/models.yaml`.

Common CLI commands:

```bash
glue -m claude-sonnet-5-6 -p "summarize this repo"   # choose model + print
glue --reasoning high                                # set reasoning effort
glue web                                             # open local browser workspace (:4583)
glue acp --stdio                                     # serve ACP over stdio for editors
glue --resume                                        # open session picker
glue --resume 1740654600000-abc "continue here"      # resume by ID and send a prompt
glue --continue                                      # resume most recent session
glue catalog show                                    # inspect bundled + local model catalog
glue mcp list                                        # manage MCP servers
glue session list                                    # inspect, diff, export, or validate sessions
glue doctor                                          # config, runtime, and install health check
glue completions install                             # shell completions (zsh/bash/fish/pwsh)
```

See [getglue.dev](https://getglue.dev) for the full feature tour, provider setup, and documentation.

## Development

The root `justfile` wraps the Dart pub workspace (`packages/*` + `cli/`) and the `website/` module.

```bash
just                          # list all recipes
just deps                     # dart pub get + website npm ci
just build                    # monorepo build (CLI binary + site)
just test                     # unit tests across all 7 workspace packages
just analyze                  # dart analyze --fatal-infos across the workspace
just check                    # full quality gate (format, gen, analyze, test, layers, arch, site)
just gen                      # regenerate mappers, model catalog, web/share assets, site reference
just clean                    # monorepo cleanup

just cli::build               # CLI only: AOT binary → dist/glue
just cli::install             # CLI only: build + symlink ~/.local/bin/glue
just cli::test                # CLI only: unit tests
just cli::e2e                 # e2e suite (requires Ollama + qwen3:1.7b)
just cli::check-layers        # strict package layer-import hygiene check
just cli::check-architecture  # strict architecture governance rules check

just website::dev             # serve getglue.dev locally
just website::build           # build the unified site
just website::check           # site consistency check + VitePress build
```

See [`CONTRIBUTING.md`](CONTRIBUTING.md) and [`cli/README.md`](cli/README.md) for deeper development guidance.
