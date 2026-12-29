# Models & Providers

Glue talks to LLMs through **five built-in provider adapters**:

| Adapter     | Wire protocol & capabilities                                                                             | Built-in catalog providers                                           |
| ----------- | -------------------------------------------------------------------------------------------------------- | -------------------------------------------------------------------- |
| `anthropic` | Anthropic Messages API (prompt caching, adaptive thinking)                                               | `anthropic`                                                          |
| `openai`    | OpenAI Chat Completions and Responses API (including `prompt_cache_key`, vision, and reasoning controls) | `openai`, `opencode-go`, `mistral`, `groq`, `openrouter`, `local-vllm` |
| `gemini`    | Google Gemini native API                                                                                 | `gemini`                                                             |
| `ollama`    | Local Ollama NDJSON API (with runtime context-window discovery)                                          | `ollama`                                                             |
| `copilot`   | GitHub Copilot OAuth device-code flow + Copilot API                                                      | `copilot`                                                            |

The full list of providers and models lives in the bundled catalog (browse it at [/models](/models)) and can be extended with a `~/.glue/models.yaml` overlay.

Set credentials with provider env vars (e.g. `ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, `OPENCODE_API_KEY`, `MISTRAL_API_KEY`, `GROQ_API_KEY`, `OPENROUTER_API_KEY`), sign in via `/provider add`, or configure them in `~/.glue/credentials.json`. See [Configuration](/docs/getting-started/configuration) for the full list.

## Managing providers (`/provider`)

Use `/provider` inside an interactive session (or the Providers modal in [`glue web`](./web-ui.md)) to inspect, connect, test, and disconnect providers:

```text
/provider                 # open the interactive provider picker (alias: /provider list, /provider ls)
/provider add             # pick a provider to authenticate
/provider add opencode-go # prompt for OPENCODE_API_KEY and store in ~/.glue/credentials.json
/provider add copilot     # start the GitHub Copilot OAuth device-code flow
/provider test anthropic  # validate adapter and credentials for a provider
/provider remove openai   # forget stored credentials (alias: /provider rm)
```

### OpenCode Go

`opencode-go` is bundled in the catalog (default model `opencode-go/deepseek-v4.1-flash`, alongside `kimi-k3.2-flash`, `glm-5.3`, and `deepseek-v4-pro`). Authenticate by setting `OPENCODE_API_KEY` or running `/provider add opencode-go`.

### GitHub Copilot (OAuth device flow)

`copilot` uses GitHub's OAuth device-code flow rather than a static API key. Run `/provider add copilot` (or connect from `glue web`), copy the device code shown in the panel, and authorize in your browser at `https://github.com/login/device`. Glue stores the resulting OAuth tokens in `~/.glue/credentials.json` (`0600`) and exchanges them automatically for Copilot API tokens.

## Picking the active model

Set it once in `~/.glue/config.yaml`:

```yaml
active_model: anthropic/claude-sonnet-5-6
```

Override per-invocation with the CLI flag (or `GLUE_MODEL`):

```bash
glue -m openai/gpt-6.2-sol
glue -m opencode-go/deepseek-v4.1-flash
glue -m ollama/qwen3.8:27b
```

For local Ollama, `ollama/qwen3.8:27b` is the current default coding model in the bundled catalog.

Or switch interactively:

```text
/model              # open the model picker (browse all models in the catalog)
/model gpt-6        # fuzzy-switch by name
```

## Reasoning effort

Models with catalog `reasoning` metadata support explicit reasoning-effort controls (`auto`, `off`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`). Glue validates explicit efforts against the active model's supported values.

Set the effort at launch via CLI flag, environment variable, or `config.yaml`:

```bash
glue --reasoning high
GLUE_REASONING=medium glue
```

```yaml
# ~/.glue/config.yaml
reasoning:
  effort: auto # auto | off | minimal | low | medium | high | xhigh | max
  show_thoughts: false
```

Or adjust live inside a session:

```text
/reasoning              # open the reasoning-effort picker
/reasoning high         # set effort directly
/reasoning thoughts on  # toggle displaying model thoughts (on | off)
```

## Profiles (model shortcuts)

Profiles are named shortcuts for model refs. They make `/model` switching faster — they do **not** assign models to subagents (subagents take a `model_ref` argument directly when spawned).

Define them in `~/.glue/config.yaml` as a flat map of `name: provider/model`:

```yaml
profiles:
  fast: openai/gpt-6-luna
  deep: anthropic/claude-opus-5-6
  local: ollama/qwen3.8:27b
```

Then switch with the `@` prefix:

```text
/model @fast
/model @deep
```

## Adding a model the catalog doesn't know about

Drop a `models.yaml` into `~/.glue/` with your provider/model entry — it merges on top of the bundled catalog. Or, for any OpenAI-compatible endpoint, define a provider with `adapter: openai` and a custom `base_url`. See [Troubleshooting → "The model I want isn't in the catalog"](/docs/advanced/troubleshooting).

## Catalog CLI

The catalog is layered: **bundled snapshot** (compiled into the binary) → **remote refresh** (cached at `~/.glue/cache/models.yaml`) → **local overlay** (`~/.glue/models.yaml`). Use `glue catalog` to inspect and refresh those layers without starting a session:

```sh
glue catalog refresh          # fetch the canonical models.yaml into the cache
glue catalog show             # print the active merged catalog (yaml)
glue catalog show --json      # same, as JSON
glue catalog path             # report where each layer is resolved from
glue catalog open             # open the canonical URL in your browser
glue catalog open --print     # print the URL instead of launching a browser
glue catalog edit             # open the cached models.yaml in $EDITOR
```

`refresh` writes YAML (not a one-line JSON dump) and preserves comments and key order from the upstream document, so the cached file stays readable in `glue catalog edit`. The canonical URL is `catalog.remote_url` in `~/.glue/config.yaml` if set, otherwise the bundled default. `GLUE_CATALOG_CACHE` overrides the cache path used by `edit`.

## See also

- [Configuration](/docs/getting-started/configuration) — credentials and config keys
- [LlmFactory](/api/agent/llm-factory) — adapter dispatch
- [AnthropicClient](/api/llm/anthropic-client)
- [OpenAiClient](/api/llm/openai-client)
- [OllamaClient](/api/llm/ollama-client)
