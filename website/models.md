---
pageClass: page-marketing
title: Models and Providers
description: The providers and models Glue ships with, how configuration binds to them, and how to add an OpenAI-compatible endpoint.
sidebar: false
aside: false
outline: false
---

<script setup>
import recommended from './generated/models.recommended.json'

const hosted = recommended.filter((m) => m.provider !== 'ollama')
const local = recommended.filter((m) => m.provider === 'ollama')
</script>

# Models and Providers

Glue ships with a curated catalog. Selected models are always written as
`provider/model` — for example `anthropic/claude-sonnet-5-6`. Credentials never
live in project config; they come from env vars, `~/.glue/credentials.json`, or
an OS keychain layer later.

Canonical source: [`docs/reference/models.yaml`](https://github.com/helgesverre/glue/blob/main/docs/reference/models.yaml).
<FeatureStatus status="shipping" />

## Recommended coding models

<ModelTable
  caption="Anthropic, OpenAI, Gemini, OpenCode Go, Mistral, Groq, GitHub Copilot, and OpenRouter."
  :models="hosted"
/>

## Local models

<ModelTable
  caption="Ollama runs on localhost via its native adapter; capability depends on hardware."
  :models="local"
/>

## Provider adapters

Glue ships five provider adapters, so each major backend speaks its native wire
protocol rather than shoehorning everything through one layer:

- `adapter: anthropic` — native Anthropic Messages API (prompt caching and
  adaptive thinking).
- `adapter: openai` — OpenAI Responses / Chat Completions wire format, also
  used by OpenAI-compatible gateways including **OpenCode Go**
  (`opencode-go`, `OPENCODE_API_KEY`), Mistral, Groq, OpenRouter, vLLM, and
  LM Studio.
- `adapter: gemini` — native Google Gemini API (`GEMINI_API_KEY`).
- `adapter: ollama` — native Ollama API on `http://localhost:11434` (supports
  local thinking controls and vision; no API key required).
- `adapter: copilot` — GitHub Copilot via OAuth device-code flow
  (`/provider add` or `glue web`).

Any additional endpoint that speaks the OpenAI wire format (vLLM, LM Studio,
or an internal gateway) can be added in `~/.glue/models.yaml` with
`adapter: openai`:

<ConfigSnippet title="~/.glue/models.yaml — OpenAI-compatible provider">

```yaml
providers:
  local-vllm:
    adapter: openai
    base_url: http://localhost:8000/v1
    auth:
      api_key: none
```

</ConfigSnippet>

## Reasoning controls

Supported models expose explicit reasoning effort levels (`auto`, `off`,
`minimal`, `low`, `medium`, `high`, `xhigh`, `max`, depending on the model).
Set the default in `~/.glue/config.yaml` under `reasoning.effort`, override a
single run with `glue --reasoning high`, or change it mid-session with
`/reasoning`.

## Minimal config

<ConfigSnippet title="~/.glue/config.yaml — quickest path to a running agent">

```yaml
active_model: anthropic/claude-sonnet-5-6
```

</ConfigSnippet>

Credentials come from the environment in this example
(`ANTHROPIC_API_KEY`). To override any catalog entry or add a provider of
your own, drop a `models.yaml` into `~/.glue/` — it merges on top of the
bundled catalog.

<p><a href="/docs/using-glue/models-and-providers">Configuration reference →</a></p>
