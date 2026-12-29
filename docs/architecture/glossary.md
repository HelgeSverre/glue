# Glue — Glossary

Canonical terminology for the Glue CLI, TUI, ACP server, and Web UI. Use these terms consistently in code, UI strings, documentation, and agent instructions.

## Hierarchy

```
Workspace / Project directory (cwd / detected git root)
 └─ Session (resumable agent conversation stored under ~/.glue/sessions/<id>/)
```

Multiple sessions can target the same project directory independently — using different models, reasoning settings, or runtimes — while sharing a single on-disk session store across the TUI, `glue web`, `glue session`, and `glue acp --persist`.

## Core Concepts

### Project / Workspace

The local directory (typically a git repository, or any directory) that a session runs against.

- **Launch directory (`cwd`)** — the working directory where `glue` was started.
- **Project path (`project_path`)** — detected git root or workspace directory recorded in `SessionMeta`.
- **Git context** — optional snapshot metadata captured from the repo (`branch`, `base_branch`, `worktree_path`, `repo_remote`, `head_sha`) and optional PR fields (`pr_url`, `pr_status`).

In `glue web`, the sidebar can group sessions by project (`workspace`) or by day.

### Session

The primary unit of work. A session is a resumable agent conversation that combines:

- A **working directory** (`cwd`) and optional **project root** (`project_path`)
- A fully-qualified **model reference** (`model_ref`, e.g. `anthropic/claude-sonnet-5-6` or `openai/gpt-6.2-sol`) and optional **reasoning effort**
- A **conversation history** (`conversation.jsonl`: user messages, assistant responses, thinking traces, tool calls/results, subagent events, notices, compaction checkpoints, usage)
- A unique **session ID** used for resumption
- **Metrics** (token count, cache read/creation tokens, message count, timing)
- Optional **git/PR context** and **cloud runtime metadata** (for Daytona, Sprites, or Modal sandboxes)

Sessions are fully independent — one session may be writing docs using a GPT-6.x model while another reviews code using Claude Sonnet 5.6 in the same repository.

> **Note:** The Dart classes `SessionStore`, `SessionMeta`, and `SessionLock` live in `packages/glue_harness/lib/src/storage/session_store.dart`.

### Session Directory Layout

Each persisted session lives under `~/.glue/sessions/<session-id>/`:

```
~/.glue/sessions/<session-id>/
├── .lock               ← Advisory PID lock (SessionLock) guarding concurrent writes
├── meta.json           ← SessionMeta (schema v5)
├── conversation.jsonl  ← Append-only transcript event log (transcript schema v1)
├── attachments/        ← SHA-256 deduplicated image attachments (SessionAttachmentStore)
└── tool-outputs/       ← Raw outputs spilled to disk by ToolOutputSpiller
```

### Git Context vs. Unbuilt Isolation Ideas

`SessionMeta` includes optional git fields (`worktree_path`, `branch`, `base_branch`, `repo_remote`, `head_sha`) and PR tracking fields (`pr_url`, `pr_status`) to record repository context when a session runs inside a repo or existing git worktree. Glue does **not** currently manage automatic git worktree creation/deletion, auto-generated branch prefixes, session archiving, or per-project config override files.

## Session Metadata (`SessionMeta`)

Each session stores metadata in `meta.json` (defined in `packages/glue_harness/lib/src/storage/session_store.dart`, current `schema_version: 5`). Legacy v1–v2 files with separate `model`/`provider` fields are read-compatible and upgraded to `model_ref` on write.

| Field                       | Type       | Description                                                                   |
| --------------------------- | ---------- | ----------------------------------------------------------------------------- |
| `schema_version`            | int        | Metadata schema version (current: `5`)                                        |
| `id`                        | string     | Unique session identifier                                                     |
| `glue_version`              | string     | Glue version that wrote the session                                           |
| `transcript_schema_version` | int        | Event schema version for `conversation.jsonl` (current: `1`)                  |
| `cwd`                       | string     | Launch directory where `glue` was invoked                                     |
| `project_path`              | string?    | Detected project / git root directory                                         |
| `model_ref`                 | string     | Fully-qualified `<provider>/<model>` reference (e.g. `anthropic/claude-sonnet-5-6`) |
| `reasoning_effort`          | string?    | Active reasoning effort (`auto`, `off`, `minimal`, `low`, `medium`, `high`, `xhigh`, `max`) |
| `show_thoughts`             | bool?      | Whether reasoning traces are shown/persisted                                  |
| `start_time`                | ISO 8601   | Session creation timestamp (UTC)                                              |
| `end_time`                  | ISO 8601?  | Session close timestamp (UTC)                                                 |
| `termination_status`        | string     | Lifecycle status: `running`, `completed`, `cancelled`, `failed`, `interrupted`|
| `forked_from`               | string?    | Parent session ID when created by `/history` forking                          |
| `worktree_path`             | string?    | Git worktree path if running inside one                                       |
| `branch`                    | string?    | Current git branch                                                            |
| `base_branch`               | string?    | Base git branch                                                               |
| `repo_remote`               | string?    | Git remote URL (e.g. origin)                                                  |
| `head_sha`                  | string?    | Commit SHA at session start                                                   |
| `title`                     | string?    | Display title (auto-generated or user-renamed)                                |
| `title_source`              | string?    | `auto` or `user`                                                              |
| `title_state`               | string?    | `provisional` or `stable`                                                     |
| `title_generation_count`    | int        | Number of auto-title generations run (omitted when `0`)                       |
| `title_generated_at`        | ISO 8601?  | Last auto-title generation timestamp (UTC)                                    |
| `title_last_evaluated_at`   | ISO 8601?  | Last time title freshness was evaluated (UTC)                                 |
| `title_renamed_at`          | ISO 8601?  | Timestamp of manual rename (UTC)                                              |
| `tags`                      | string[]?  | Optional tags for grouping/filtering                                          |
| `pr_url`                    | string?    | Associated PR URL, if recorded                                                |
| `pr_status`                 | string?    | Associated PR status, if recorded                                             |
| `token_count`               | int?       | Cumulative billed tokens across main agent, subagents, and summaries          |
| `cache_read_tokens`         | int?       | Cumulative prompt-cache read tokens (when reported by provider)               |
| `cache_creation_tokens`     | int?       | Cumulative prompt-cache write tokens (when reported by provider)              |
| `message_count`             | int?       | Recorded message count                                                        |
| `summary`                   | string?    | Auto-generated session recap/summary                                          |
| `runtime_id`                | string?    | Cloud runtime adapter ID (`daytona`, `sprites`, `modal`)                      |
| `sandbox_id`                | string?    | Remote sandbox identifier                                                     |
| `runtime_bootstrap_sha`     | string?    | Git commit SHA bootstrapped into the sandbox                                  |
| `runtime_remote_url`        | string?    | Remote repository URL used to bootstrap the sandbox                           |
| `runtime_patch_path`        | string?    | Path to captured workspace diff patch on disk                                 |
| `runtime_closed_at`         | ISO 8601?  | Timestamp when the cloud sandbox was closed (UTC)                             |

## Session Lifecycle (`SessionTerminationStatus`)

| Status        | Meaning                                                                             |
| ------------- | ----------------------------------------------------------------------------------- |
| `running`     | Session is currently open (guarded on disk by `.lock` holding the owning PID)       |
| `completed`   | Session closed normally (`SessionStore.close()` recorded `end_time` and released `.lock`) |
| `cancelled`   | Session ended after user cancellation                                               |
| `failed`      | Session terminated due to an unrecoverable error                                    |
| `interrupted` | Session interrupted externally (e.g. signal)                                        |

Stale `.lock` files left behind by dead POSIX processes are automatically reclaimed on resume; a `.lock` held by another live Glue process raises `SessionInUseException`.

## Settings Hierarchy

Configuration resolves in priority order (highest priority first):

1. **CLI flags** — e.g. `--model`, `--reasoning`, `--debug`
2. **Environment variables** — e.g. `GLUE_HOME`, `GLUE_MODEL`, `GLUE_REASONING`, `GLUE_APPROVAL_MODE`, `GLUE_RUNTIME`, `GLUE_AUTO_COMPACT`, `GLUE_LAZY_TOOLS`, `GLUE_SKILL_PROMPT_MODE`, `GLUE_DEBUG`
3. **User config file** — `~/.glue/config.yaml`
4. **Catalog & built-in defaults** — bundled model catalog (merged with cached remote and `~/.glue/models.yaml` overrides) and `AppConstants`

Credentials (API keys and OAuth tokens) are kept outside `config.yaml` in environment variables and `~/.glue/credentials.json` (`CredentialStore`).

## CLI Resumption

### `glue --resume`

Opens the interactive resume panel listing saved sessions across `~/.glue/sessions/` (sorted newest first).

### `glue --resume <ID>`

Resumes a specific session by ID or matching query. An optional trailing prompt (`glue --resume <ID> "continue"`) sends immediately after replay.

### `glue --continue`

Resumes the most recent saved session.

## UI Zones

### Terminal UI (TUI — B2 Minimal Layout)

Implemented in `cli/lib/src/terminal/layout.dart`, `cli/lib/src/app/frame_painter.dart`, and `cli/lib/src/ui/status_bar.dart`:

- **Output Zone** — scrollable conversation transcript (markdown blocks, thinking traces, live in-place tool call rows with inline diffs, collapsible subagent groups, and inline Kitty images).
- **Floating Overlay Zone** — `0–N` rows floating over the bottom rows of the output zone for slash commands, shell completions, and `@file` hints with **zero layout shift** of the transcript.
- **Hairline Divider** — single dim horizontal rule (`─`) separating the transcript from the prompt band.
- **Prompt Attachment Strip** — `0–4` pinned rows (`PromptAttachmentStrip`) immediately above the prompt showing pending pasted images (with optional Kitty thumbnails) and live `@image` references.
- **Input Zone** — multiline `TextAreaEditor` (`1–10` visible rows, `❯` prompt, dimmed `·` continuation markers, `!` bash mode).
- **B2 Status Footer** — quiet, un-filled single metadata row at the bottom of the screen (left: mode indicator, active model, reasoning effort; right: approval mode, shortened cwd, image/queue/scroll/MCP indicators, context occupancy gauge, total tokens). Uses adaptive dark obsidian / light stone `SurfacePalette`.
- **Modals & Docked Panels** — inline `ConfirmModal` for approvals, floating bottom sheets (`DockManager`, e.g. `SkillsDockedPanel`), top-right transient `Toast` chip, and full-screen `PanelModal`s (`/resume`, `/history`, `/model`, `/help`).

### Web UI (`glue web`)

Served locally by `WebHost` (`packages/glue_server/lib/src/web/`, default `http://127.0.0.1:4583/`) over same-origin HTTP + JSON-RPC WebSocket:

- **Topbar** — sidebar toggle, workspace + inline-editable session title breadcrumbs, model selector chip, and context-percentage toggle.
- **Left Sidebar** — `+ New session` button, session & transcript search, view menu (group by **Project** or **Day**, **Compact** or **Detailed** rows, collapse/expand all), session list, and footer actions (**Providers**, **Skills**, connection status). Resizable by dragging.
- **Main Stage** — scrollable conversation transcript and multiline prompt composer (supports slash commands, image attachments, and tool approval cards).
- **Context & Stats Dock** — collapsible floating card on the right of the main stage displaying context window progress bar + `/compact`, live context breakdown (`System`, `Guidance`, `Skills`, `Tools`, `Chat`), token/cache/reasoning/turn counters, touched files, `/rewind` checkpoints, and active provider/reasoning/runtime metadata.

## Approval Mode & Tool Trust

`ApprovalMode` (`packages/glue_harness/lib/src/config/approval_mode.dart`) controls whether untrusted mutating tools need confirmation. `Shift+Tab` toggles it; the active mode appears in the status footer.

| Mode      | Behavior                                                   |
| --------- | ---------------------------------------------------------- |
| `confirm` | Ask for confirmation on untrusted mutating tools (default) |
| `auto`    | Auto-approve all tools                                     |

Approval interacts with `ToolTrust` (`packages/glue_core/lib/src/tool.dart`) inside `PermissionGate` (`packages/glue_harness/lib/src/orchestrator/permission_gate.dart`):

| `ToolTrust` | Examples                                                                                     | Behavior in `confirm`                |
| ----------- | -------------------------------------------------------------------------------------------- | ------------------------------------ |
| `safe`      | `read_file`, `list_directory`, `grep`, `glob`, `skill`, `web_search`, `web_fetch`, `web_browser`, `tool_search`, `spawn_subagent`, `spawn_parallel_subagents` | Auto-approved                        |
| `fileEdit`  | `write_file`, `edit_file`                                                                    | Requires confirmation unless trusted |
| `command`   | `bash`, fallback trust for `call_tool`                                                       | Requires confirmation unless trusted |

For `call_tool`, `PermissionGate` resolves the underlying deferred tool target (`CallTool.resolveTarget`) so safe deferred targets auto-approve, mutating targets prompt under their real tool name, and trusting one deferred tool never blanket-trusts `call_tool`.

## Skills

A **Skill** is a directory containing a `SKILL.md` file with YAML frontmatter (`name`, `description`, optional `license`, `compatibility`, `allowed-tools`, `argument-hint`, `metadata`) and markdown instructions, following the [agentskills.io](https://agentskills.io/specification) standard.

Skills are discovered from **8 roots** in precedence order (first match wins):

1. `<cwd>/.glue/skills/` (project native)
2. `<cwd>/.agents/skills/` (project `.agents`)
3. `<cwd>/.claude/skills/` (project `.claude`)
4. Extra paths from `skills.paths` in `config.yaml` or `GLUE_SKILLS_PATHS`
5. `~/.glue/skills/` (user global)
6. `~/.agents/skills/` (user `.agents`)
7. `~/.claude/skills/` (user `.claude`)
8. Bundled skills (`GLUE_BUNDLED_SKILLS_DIR` or CLI package `skills/`)

`SkillRegistry` (`packages/glue_harness/lib/src/skills/skill_registry.dart`) indexes frontmatter and resource files (`scripts/`, `references/`, `assets/`). `Prompts.buildDetailed()` injects either full `<available_skills>` XML or a compact tiered prompt index (`context.skill_prompt_mode`, env `GLUE_SKILL_PROMPT_MODE`), and `SkillTool` (`skill`) lets the model search (`query`), list, or lazily activate (`name`) skills. In the TUI, `/skills` opens `SkillsDockedPanel` (`cli/lib/src/ui/skills_docked_panel.dart`), a floating bottom sheet with search filtering and a `Tab` grouped diagnostics view.

See `SkillMeta`, `SkillRegistry`, `SkillRuntime`, and `SkillTool` in `packages/glue_harness/lib/src/skills/`.

## Web Tools

Three tools provide web access to the agent (wrappers in `packages/glue_harness/lib/src/tools/`):

| Tool          | Class            | Purpose                                                                        |
| ------------- | ---------------- | ------------------------------------------------------------------------------ |
| `web_fetch`   | `WebFetchTool`   | Fetch a URL and return clean markdown. Handles HTML pages and PDF documents.   |
| `web_search`  | `WebSearchTool`  | Search the web via configurable providers (with keyless DuckDuckGo fallback).  |
| `web_browser` | `WebBrowserTool` | Control a browser via Chrome DevTools Protocol for dynamic/JS-heavy pages.     |

### Fetch pipeline (`packages/glue_strategies/lib/src/web/fetch/`)

`WebFetchClient` fetches a URL (guarded by `ssrf_guard.dart`), detects content type, and converts to markdown:

- **HTML** — `HtmlExtractor` strips boilerplate, `HtmlToMarkdown` converts to markdown
- **PDF** — `PdfTextExtractor` uses `pdftotext` CLI with OCR fallback via `OcrClient` (Mistral/OpenAI vision)
- **Truncation** — `TokenTruncation` enforces a token budget on the output

An optional Jina Reader fallback (`JinaReaderClient`) delegates fetching to the Jina Reader API.

### Search providers (`packages/glue_strategies/lib/src/web/search/`)

`SearchRouter` auto-detects the best available provider from configured API keys and falls back automatically to DuckDuckGo:

- **Brave** (`BraveSearchProvider`)
- **Tavily** (`TavilySearchProvider`)
- **Firecrawl** (`FirecrawlSearchProvider`)
- **DuckDuckGo** (`DuckDuckGoSearchProvider`, keyless fallback)

### Browser backends (`packages/glue_strategies/lib/src/web/browser/`)

`BrowserManager` manages a session-scoped browser lifecycle. `BrowserEndpointProvider` implementations provision Chrome CDP endpoints:

- **Local** — launch a local Chrome process (`LocalProvider`)
- **Docker** — spin up a headless Chrome container (`DockerBrowserProvider`)
- **Cloud** — `BrowserbaseProvider`, `BrowserlessProvider`, `SteelProvider`, `AnchorProvider`, or `HyperbrowserProvider`

Browser actions: `navigate`, `screenshot`, `click`, `type`, `extract_text`, `evaluate`.

Configuration lives in `WebConfig`, `PdfConfig`, and `BrowserConfig` under `packages/glue_strategies/lib/src/web/`.

## Observability

The observability subsystem traces turns, LLM streams, tool executions, subagents, and debug HTTP traffic as spans routed to pluggable sinks. Core classes live in `packages/glue_harness/lib/src/observability/`.

| Class               | Role                                                                    |
| ------------------- | ----------------------------------------------------------------------- |
| `Observability`     | Central coordinator — starts/ends Zone-scoped spans, routes to sinks    |
| `ObservabilitySpan` | A span with trace ID, parent ID, name, kind, events, attributes, timing |
| `ObservabilitySink` | Abstract interface for span export                                      |
| `LoggingHttpClient` | Wrapping `http.Client` recording redacted outbound HTTP spans in debug mode |
| `DebugController`   | Toggles runtime debug HTTP tracing                                      |

### Sinks

| Sink                | Backend                                                                | Activation                                                |
| ------------------- | ---------------------------------------------------------------------- | --------------------------------------------------------- |
| `JsonlFileSink`     | Local JSONL files (`spans-YYYY-MM-DD.jsonl` & debug `http-YYYY-MM-DD.jsonl`) | `spans-*` always active; `http-*` when debug is enabled   |
| `OtlpHttpTraceSink` | OTLP/HTTP JSON trace export (`OtelConfig`)                             | When `observability.otel` / `OTEL_EXPORTER_OTLP_*` / `PHOENIX_*` is configured |

Configuration lives in `ObservabilityConfig` and `OtelConfig` (`packages/glue_harness/lib/src/observability/observability_config.dart`).

## Configuration Files

- **`~/.glue/config.yaml`** — User-edited global configuration (active model, small model, profiles, shell/Docker/cloud runtimes, context compaction, skills paths, MCP servers, web tools, observability). See `docs/reference/config-yaml.md` for the full schema.
- **`~/.glue/credentials.json`** — Provider API keys, OAuth tokens, and MCP credentials managed by `CredentialStore`.
- **`~/.glue/models.yaml`** — Optional local catalog overrides merged on top of the bundled catalog and cached remote catalog (`~/.glue/cache/models.yaml`).
