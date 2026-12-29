# Configuration

Glue resolves configuration from CLI flags → environment variables → your
personal config file → defaults. This page covers all four and — most
importantly — tells you **where those files actually live** on your machine.

## Where configuration lives

Everything Glue stores on your machine lives under a single home directory we
call `GLUE_HOME`. By default that's `~/.glue`.

| Purpose                            | Path (default)             | Written by | Safe to commit?                     |
| ---------------------------------- | -------------------------- | ---------- | ----------------------------------- |
| Personal YAML config               | `~/.glue/config.yaml`      | You        | Usually no — may hold defaults only |
| Provider credentials               | `~/.glue/credentials.json` | You        | **No**                              |
| Machine-managed preferences        | `~/.glue/preferences.json` | Glue       | No — internal state                 |
| Session logs (append-only JSONL)   | `~/.glue/sessions/<id>/`   | Glue       | No                                  |
| Debug logs                         | `~/.glue/logs/`            | Glue       | No                                  |
| Cache (bundled catalogs, etc.)     | `~/.glue/cache/`           | Glue       | No                                  |
| Optional: per-user model overrides | `~/.glue/models.yaml`      | You        | Yes if curated                      |

### Platform specifics

`~` expands to your user home directory, so the full path depends on your OS:

| OS               | `~/.glue/` resolves to  |
| ---------------- | ----------------------- |
| macOS            | `/Users/<you>/.glue/`   |
| Linux            | `/home/<you>/.glue/`    |
| Windows (WSL)    | `/home/<you>/.glue/`    |
| Windows (native) | `C:\Users\<you>\.glue\` |

::: tip Point Glue somewhere else
Set the `GLUE_HOME` environment variable to use a different directory — handy
for keeping per-project config in the project itself, or for dotfiles-managed
setups.

```sh
export GLUE_HOME="$HOME/.config/glue"
```

Everything else (sessions, logs, cache) moves with it.
:::

## `config.yaml` — your personal config

The main file you edit is `~/.glue/config.yaml`. Minimal example:

```yaml
active_model: anthropic/claude-sonnet-5-6
```

That's enough to start. Credentials come from the environment in this
example (`ANTHROPIC_API_KEY`).

Create an annotated starter file with:

```sh
glue config init
```

Use `glue config init --force` to replace an existing starter file.

## Scriptable config helpers

```sh
glue config path
glue config validate
glue doctor
glue doctor --verbose
```

Use `glue config path` to print the resolved `config.yaml` location.
`glue config validate` parses the active config and checks whether the selected
provider setup is usable. `glue doctor` runs a broader read-only health check
across `GLUE_HOME`; pass `--verbose` to include informational findings alongside
warnings and errors.

A fuller example covering models, reasoning, context budgets, shell, Docker,
web tools, and MCP servers:

```yaml
active_model: anthropic/claude-sonnet-5-6

# Optional cheap/fast model used for session-title generation and background tasks.
small_model: openai/gpt-6-luna

# Named shortcuts for `/model @<name>` switching.
profiles:
  fast: anthropic/claude-haiku-5-5
  reasoning: openai/gpt-6.3-astra
  local: ollama/qwen3.8:27b

reasoning:
  effort: auto # auto | off | minimal | low | medium | high | xhigh | max
  show_thoughts: false

anthropic_prompt_cache: true

catalog:
  refresh: manual # never | manual | daily | startup
  remote_url: https://getglue.dev/models.yaml

context:
  auto_compact: true
  reserve_tokens: 16000
  keep_recent_tokens: 20000
  tool_output_max_chars: 40000
  tool_output_max_lines: 1500
  lazy_tools: auto # auto | always | never
  skill_prompt_mode: auto # auto | compact | full
  compact_skill_threshold: 12

approval_mode: confirm # confirm | auto

shell:
  executable: zsh
  mode: non_interactive # non_interactive | interactive | login

docker:
  enabled: false
  image: ubuntu:24.04
  fallback_to_host: true
  mounts:
    - /Users/<you>/code/shared

web:
  search:
    provider: brave # brave | tavily | firecrawl | duckduckgo
  browser:
    backend: local # local | docker | steel | browserbase | browserless | anchor | hyperbrowser

mcp:
  call_timeout_seconds: 60
  servers:
    docs:
      transport: stdio # stdio | http | sse | ws
      command: npx
      args: ["-y", "@example/mcp-server"]

skills:
  paths:
    - /opt/glue-skills
```

For local span logs and optional OTLP trace export settings under
`observability:`, see [Observability](/docs/advanced/observability). The full
schema is tracked in the canonical reference at
[`docs/reference/config-yaml.md`](https://github.com/helgesverre/glue/blob/main/docs/reference/config-yaml.md).

::: warning Keep secrets out of `config.yaml`
Glue never requires API keys in `config.yaml`. Use env vars or
`~/.glue/credentials.json` (see below). If you commit `~/.glue/config.yaml`
as part of your dotfiles, scrub it for keys first.
:::

## `credentials.json` — API keys

Credentials live in their own file (created or updated by `/provider add` or
`glue web`) so they stay out of any config you version-control:

```json
{
  "version": 1,
  "providers": {
    "anthropic": { "api_key": "sk-ant-..." },
    "openai": { "api_key": "sk-..." },
    "openrouter": { "api_key": "sk-or-..." }
  }
}
```

Permissions are set to `0600` (owner read/write only) on write. OAuth
providers such as GitHub Copilot store their token fields under the same
`providers` map.

Alternative: environment variables. Glue reads the standard names without
any config:

| Variable             | Purpose       |
| -------------------- | ------------- |
| `ANTHROPIC_API_KEY`  | Anthropic     |
| `OPENAI_API_KEY`     | OpenAI        |
| `GEMINI_API_KEY`     | Google Gemini |
| `OPENCODE_API_KEY`   | OpenCode Go   |
| `MISTRAL_API_KEY`    | Mistral       |
| `GROQ_API_KEY`       | Groq          |
| `OPENROUTER_API_KEY` | OpenRouter    |

## `sessions/` — one directory per run

```
~/.glue/sessions/<session-id>/
├── .lock                      # advisory PID lock while a live session owns the directory
├── meta.json                  # identity: model_ref, cwd, git context, totals (meta-v5)
├── conversation.jsonl         # append-only event log (conversation-event-v1)
├── state.json                 # optional mutable per-session state (Docker mounts, etc.)
├── attachments/<sha256>.<ext> # optional content-addressed raster image attachments
└── tool-outputs/<callId>.txt  # optional spilled oversized tool outputs
```

Safe to read, grep, and `tail -f`. See [Sessions](/sessions) for the event
schema.

## Environment overrides

Most config keys can be overridden by an env var prefixed with `GLUE_`:

| Variable                         | Override                                                          |
| -------------------------------- | ----------------------------------------------------------------- |
| `GLUE_HOME`                      | Root config directory                                             |
| `GLUE_MODEL`                     | Active model (`provider/model`)                                   |
| `GLUE_REASONING`                 | Reasoning effort (`auto`, `off`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`) |
| `GLUE_RUNTIME`                   | Active runtime adapter (`host`, `docker`, `daytona`, …)           |
| `GLUE_SHELL` / `GLUE_SHELL_MODE` | Shell binary and mode                                             |
| `GLUE_DOCKER_ENABLED` etc.       | Docker runtime toggles (`GLUE_DOCKER_IMAGE`, `_SHELL`, `_MOUNTS`) |
| `GLUE_SEARCH_PROVIDER`           | Web search backend                                                |
| `GLUE_BROWSER_BACKEND`           | Browser automation backend                                        |
| `GLUE_OCR_PROVIDER`              | OCR provider used for PDF extraction                              |
| `GLUE_APPROVAL_MODE`             | `confirm` or `auto`                                               |
| `GLUE_AUTO_COMPACT`              | Toggle automatic context compaction (`1`/`0`)                     |
| `GLUE_LAZY_TOOLS`                | Deferred tool catalog mode (`auto`, `always`, `never`)            |
| `GLUE_SKILL_PROMPT_MODE`         | Skill prompt layout (`auto`, `compact`, `full`)                   |
| `GLUE_TITLE_GENERATION_ENABLED`  | Toggle automatic session-title generation (`1`/`0`)               |
| `GLUE_ANTHROPIC_PROMPT_CACHE`    | Toggle Anthropic prompt caching (`1`/`0`)                         |
| `GLUE_CATALOG_CACHE`             | Override path to the cached model catalog                         |
| `GLUE_DEBUG=1`                   | Enables verbose debug logging                                     |
| `GLUE_SKILLS_PATHS`              | Extra skill discovery roots                                       |
| `GLUE_BUNDLED_SKILLS_DIR`        | Override path to bundled Agent Skills                             |

Full list in the [canonical config reference](https://github.com/helgesverre/glue/blob/main/docs/reference/config-yaml.md).

## Resolution order

When the same setting is defined in multiple places, Glue uses the **first**
match:

1. CLI flags (e.g. `--model`, `--resume`)
2. Environment variables (e.g. `GLUE_MODEL`)
3. `~/.glue/config.yaml`
4. Built-in defaults

::: tip
Use CLI flags for one-off overrides, env vars for machine-level
defaults, and `config.yaml` for personal preferences.
:::

## Finding everything on a fresh install

```sh
# Show where Glue will read from.
glue --where      # prints GLUE_HOME and resolved paths

# Open the config directory in Finder / Explorer / xdg-open.
open "$GLUE_HOME"  # macOS
xdg-open "$GLUE_HOME"  # Linux
explorer "%USERPROFILE%\.glue"  # Windows
```

## See also

- [Installation](./installation) — prerequisites and install steps
- [Quick Start](./quick-start) — first-session walkthrough
- [Models & Providers](/docs/using-glue/models-and-providers) — how
  `provider/model` IDs and adapters work
- Canonical reference:
  [`docs/reference/config-yaml.md`](https://github.com/helgesverre/glue/blob/main/docs/reference/config-yaml.md)
  and
  [`docs/reference/glue-home-layout.md`](https://github.com/helgesverre/glue/blob/main/docs/reference/glue-home-layout.md)
