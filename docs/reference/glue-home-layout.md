# `~/.glue/` Directory Layout

The `~/.glue/` directory (overridable via `GLUE_HOME`; inspect with `glue --where`) is the user's Glue home. It stores configuration, credentials, session history, skills, and observability logs. Managed by `Environment` (`packages/glue_harness/lib/src/core/environment.dart`).

## Directory Structure

```
~/.glue/
├── config.yaml            # User-edited configuration (model, reasoning, context, MCP, runtimes, etc.)
├── credentials.json       # Stored API keys and OAuth tokens (0600)
├── models.yaml            # Optional local model catalog overrides
├── preferences.json       # Machine-managed runtime state (trusted tools)
├── cache/
│   └── models.yaml        # Cached remote catalog (overridable via GLUE_CATALOG_CACHE)
├── skills/                # User-global Agent Skills (agentskills.io)
├── sessions/
│   └── <session-id>/
│       ├── .lock                      # Advisory PID lock held while open
│       ├── meta.json                  # Session metadata (schema v5; updated over lifecycle)
│       ├── conversation.jsonl         # Append-only conversation event log (schema v1)
│       ├── state.json                 # Optional mutable per-session runtime state
│       ├── attachments/<sha256>.<ext> # Content-addressed image attachments (0600)
│       └── tool-outputs/<callId>.txt  # Spilled oversized tool outputs
└── logs/
    ├── spans-YYYY-MM-DD.jsonl         # Local observability spans (always written)
    └── http-YYYY-MM-DD.jsonl          # HTTP request/response logs (when --debug / debug: true)
```

## Files

### `config.yaml` — User Configuration

**Owner:** User (hand-edited or generated via `glue config init`).  
**Format:** YAML.  
**Schema:** See [config-yaml.md](config-yaml.md).

Loaded once at startup by `GlueConfig.load()`. Resolution order: CLI args → env vars → `config.yaml` → catalog/built-in defaults.

### `credentials.json` — Provider Credentials

**Owner:** Glue (`/provider add` / Web UI Providers modal; `0600` permissions).  
**Format:** JSON.

Stores API keys and OAuth tokens (such as GitHub Copilot device-flow credentials) separately from `config.yaml`.

### `preferences.json` — Runtime Preferences Store

**Owner:** Glue application (machine-written).  
**Format:** JSON.  
**Schema:** See [config-store-json.md](config-store-json.md).  
**Stability:** Internal; may change between versions.

Managed by `ConfigStore` (`packages/glue_harness/lib/src/storage/config_store.dart`). Read on demand with filesystem-change detection (mtime + size) and written atomically via temp-file rename.

### `sessions/<id>/meta.json` — Session Metadata

**Owner:** `SessionStore` (created on first turn and updated on title, model, reasoning, usage, message count, runtime patch, and close).  
**Format:** JSON (`schema_version: 5`).  
**Schema:** See [session-storage.md](session-storage.md).

Contains session identity, `model_ref`, reasoning settings, git context, title lifecycle, token/cache totals, and cloud runtime patch metadata.

### `sessions/<id>/conversation.jsonl` — Conversation Log

**Owner:** `SessionStore` (append-only during session, `0600` permissions).  
**Format:** JSONL (one JSON object per line, `schema_version: 1`).  
**Schema:** See [session-storage.md](session-storage.md).

### `sessions/<id>/attachments/<sha256>.<ext>` — Image Attachments

**Owner:** `SessionAttachmentStore` (`0700` dir, `0600` files, deduplicated by SHA-256).  
Stores binary raster images (`png`, `jpg`, `webp`, `gif`, ≤ 10 MiB) referenced by `user_message.images` for Web UI display, session replay/fork, and `/share` HTML embedding.

### `sessions/<id>/tool-outputs/<callId>.txt` — Spilled Tool Outputs

**Owner:** `ToolOutputSpiller`.  
Stores full outputs of oversized tool calls bounded at execution time so conversation history stays cache-friendly while retaining full inspectable content on disk.

### `sessions/<id>/state.json` — Session Runtime State

**Owner:** Application (created on first write; missing file = default state).  
Stores mutable per-session settings such as Docker mount whitelist and browser container IDs.

## Lifecycle & Cleanup

- **Creation:** `Environment.ensureDirectories()` creates `sessions/`, `logs/`, and `cache/` on startup.
- **Deletion:** Removing a session directory (e.g., from `glue web` or manually) removes its metadata, transcript, attachments, spilled tool outputs, and state together.
