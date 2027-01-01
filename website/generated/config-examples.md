<!-- Generated from docs/reference/config-yaml.md. Do not edit by hand. -->
<!-- Re-run: `just website::generate-reference` (or `dart run tool/generate_site_reference.dart` in cli/) -->

# Config examples

Extracted from the `~/.glue/config.yaml` reference. Keep editing
the source file, not this one.

## Example 1

```yaml
# Primary model for agent conversations. CLI --model and GLUE_MODEL override it.
# active_model: anthropic/claude-sonnet-5-6

# Cheap/fast model for session titles and other background tasks.
# small_model: openai/gpt-6-luna

# Named model shortcuts.
# profiles:
#   fast: anthropic/claude-haiku-5-5
#   reasoning: openai/gpt-6.3-astra
#   local: ollama/qwen3.8:27b

# reasoning:
#   effort: auto                 # auto | off | minimal | low | medium | high | xhigh | max
#   show_thoughts: false

# anthropic_prompt_cache: true   # overridden by GLUE_ANTHROPIC_PROMPT_CACHE

# catalog:
#   refresh: manual              # never | manual | daily | startup
#   remote_url: https://getglue.dev/models.yaml

# context:
#   auto_compact: true           # overridden by GLUE_AUTO_COMPACT
#   reserve_tokens: 16000
#   keep_recent_tokens: 20000
#   compaction_model: null
#   tool_output_max_chars: 40000
#   tool_output_max_lines: 1500
#   lazy_tools: auto             # auto | always | never (GLUE_LAZY_TOOLS)
#   skill_prompt_mode: auto      # auto | compact | full (GLUE_SKILL_PROMPT_MODE)
#   compact_skill_threshold: 12

# bash:
#   max_lines: 200

# shell:
#   executable: zsh
#   mode: non_interactive        # non_interactive | interactive | login

# Runtime adapter selection. Defaults to host. Set to docker, daytona,
# sprites, or modal to route command + filesystem work elsewhere.
# Overridden by GLUE_RUNTIME.
# runtime: host

# docker:
#   enabled: false
#   image: ubuntu:24.04
#   shell: sh
#   fallback_to_host: true
#   mounts:
#     - /absolute/path
#     - /absolute/path:ro

# daytona:
#   api_key: env:DAYTONA_API_KEY
#   api_base_url: https://api.daytona.com       # v2 default
#   # api_version: 2                            # explicit legacy /api URLs infer v0
#   # toolbox_base_url: https://proxy.staging   # proxy override; usually omit
#   # image: my-converted-image                 # provider default if omitted
#   # region_id: eu                             # provider default if omitted
#   # sandbox_timeout_seconds: 14400            # v2 hard lifetime cap

# sprites:
#   sprite_cli: sprite                          # path to the `sprite` binary
#   # sprite_name: my-sandbox                   # reuse a named sprite across sessions
#   delete_on_close: true                       # auto-sleep + delete on session end

# modal:
#   app_name: glue                              # Modal App that hosts the sandbox
#   # python_path: /opt/venvs/glue/bin/python   # interpreter with `modal` importable
#   modal_cli: modal                            # used only for `glue doctor` auth check
#   # image: python:3.12-slim                   # registry tag; default is Modal's Debian base
#   sandbox_timeout_seconds: 1800               # hard cap; sandbox terminates after this
#   delete_on_close: true                       # terminate on session end

# web:
#   fetch:
#     jina_api_key: your-jina-key
#     allow_jina_fallback: true
#     timeout_seconds: 30
#     max_bytes: 5242880
#     max_tokens: 50000
#
#   search:
#     provider: brave            # brave | tavily | firecrawl | duckduckgo
#     brave_api_key: your-brave-key
#     tavily_api_key: your-tavily-key
#     firecrawl_api_key: your-firecrawl-key
#     firecrawl_base_url: https://api.firecrawl.dev
#     timeout_seconds: 20
#     max_results: 8
#
#   pdf:
#     mistral_api_key: your-mistral-key
#     openai_api_key: your-openai-key
#     ocr_provider: mistral      # mistral | openai
#     max_bytes: 20971520
#     timeout_seconds: 60
#     enable_ocr_fallback: true
#
#   browser:
#     backend: local             # local | docker | steel | browserbase | browserless | anchor | hyperbrowser
#     headed: false
#     docker:
#       image: browserless/chrome:latest
#       port: 3000
#     steel:
#       api_key: your-steel-key
#     browserbase:
#       api_key: your-browserbase-key
#       project_id: your-browserbase-project
#     browserless:
#       base_url: https://chrome.browserless.io
#       api_key: your-browserless-key
#     anchor:
#       api_key: your-anchor-key
#     hyperbrowser:
#       api_key: your-hyperbrowser-key

# observability:
#   debug: false
#   max_body_bytes: 65536
#   redact: true
#   otel:
#     enabled: false
#     endpoint: https://app.phoenix.arize.com/s/your-org
#     timeout_milliseconds: 5000
#     headers:
#       Authorization: Bearer <token>
#     service_name: glue
#     resource_attributes:
#       openinference.project.name: glue

# mcp:
#   call_timeout_seconds: 60
#   servers:
#     docs:
#       transport: stdio         # stdio | http | sse | ws
#       command: npx
#       args: ["-y", "@example/mcp-server"]

# approval_mode: confirm         # confirm | auto

# title_generation_enabled: true

# skills:
#   paths:
#     - /opt/glue-skills
```
