# Session Storage Format

Each session is stored under `~/.glue/sessions/<session-id>/` (with owner-only `0700` directory and `0600` file permissions on POSIX).

Managed by:

- `SessionStore` (`packages/glue_harness/lib/src/storage/session_store.dart`)
- `SessionAttachmentStore` (`packages/glue_harness/lib/src/storage/session_attachments.dart`)
- `SessionState` (`packages/glue_harness/lib/src/storage/session_state.dart`)

## Directory Structure

```text
~/.glue/sessions/<session-id>/
├── .lock                          # advisory PID lock while a live Glue process owns the session
├── meta.json                      # session metadata (schema v5)
├── conversation.jsonl             # append-only event log (schema v1)
├── state.json                     # optional; created on first state mutation
├── attachments/<sha256>.<ext>     # optional; content-addressed raster image attachments
└── tool-outputs/<callId>.txt      # optional; spilled oversized tool outputs
```

## `meta.json`

Session metadata (`SessionMeta`). The authoritative contract is
[`schemas/session/meta-v5.schema.json`](../../schemas/session/meta-v5.schema.json).

```json
{
  "schema_version": 5,
  "id": "1740654600000-12345-abc",
  "glue_version": "0.12.0",
  "transcript_schema_version": 1,
  "cwd": "/Users/helge/code/project",
  "model_ref": "anthropic/claude-sonnet-5-6",
  "reasoning_effort": "auto",
  "show_thoughts": false,
  "start_time": "2026-12-29T10:30:00.000Z",
  "end_time": "2026-12-29T11:15:00.000Z",
  "termination_status": "completed",
  "forked_from": "1740650000000-12345-xyz",
  "title": "Fix flaky shell test",
  "title_source": "auto",
  "title_state": "stable"
}
```

Supported fields:

- Core: `schema_version`, `id`, `glue_version`, `transcript_schema_version`, `cwd`, `project_path`, `model_ref`, `reasoning_effort`, `show_thoughts`, `start_time`, `end_time`, `termination_status`, `forked_from`
- Git context: `worktree_path`, `branch`, `base_branch`, `repo_remote`, `head_sha`
- Title & display: `title`, `title_source`, `title_state`, `title_generation_count`, `title_generated_at`, `title_last_evaluated_at`, `title_renamed_at`, `tags`
- PR lifecycle: `pr_url`, `pr_status`
- Metrics: `token_count`, `cache_read_tokens`, `cache_creation_tokens`, `message_count`
- Summary: `summary`
- Cloud runtime: `runtime_id`, `sandbox_id`, `runtime_bootstrap_sha`, `runtime_remote_url`, `runtime_patch_path`, `runtime_closed_at`

## `conversation.jsonl`

Append-only JSON-lines event log.

Newly written lines conform to
[`schemas/session/conversation-event-v1.schema.json`](../../schemas/session/conversation-event-v1.schema.json).
Legacy unversioned lines remain readable and are not rewritten. Each v1 line
contains:

- `schema_version` (currently `1`)
- `event_id` and `session_id`
- `timestamp` (UTC ISO-8601)
- `type` (event type)
- monotonic `sequence`
- `turn_id` and `request_id` when available
- event payload fields

Common event types:

- `user_message` with `text`, plus optional `images[]` referencing `attachments/<sha256>.<ext>` (`id`, `path`, `name`, `mime_type`, `bytes`, `width`, `height`)
- `assistant_message` with `text`, `model_ref`
- `assistant_thinking` with `text`, `model_ref` (when reasoning retention is enabled)
- `tool_call` with `id`, `name`, `arguments`
- `tool_result` with `call_id`, `content`, `success`, `status`, optional `summary` and `metadata`
- `usage` with `role`, `model_ref`, `input_tokens`, `output_tokens`, `turn_count`, optional cache/reasoning token fields
- `title_generated` with `title`
- `title_reevaluated` with `title`
- `agent_notice` with `kind`, `message`
- `subagent_spawned` with subagent launch metadata
- `subagent_event` with forwarded subagent activity
- `subagent_usage` with subagent token usage
- `subagent_completed` with subagent completion status and summary
- `compaction` with durable context-compaction checkpoint (`CompactionRecord`)

Run `glue session validate <session-id-or-path>` to validate one session, or
`glue session validate --all` to validate the complete local archive.

## `attachments/`

Binary raster image attachments (`image/png`, `image/jpeg`, `image/webp`, `image/gif`, ≤ 10 MiB) persisted from TUI (`⌘V` / `/paste` / `@image`), Web UI (`glue web`), and `glue acp --persist`.

- Stored once per session under `attachments/<sha256>.<ext>` (deduplicated by content hash).
- Forking a session copies referenced blobs into the forked session directory so forks stay self-contained.
- Served over authenticated HTTP by `glue web` (`GET /sessions/<id>/attachments/<file>`) and base64-inlined as `data:<mime>;base64,...` in `/share` HTML exports.

### Runtime command events (in-process only)

The `RuntimeEvent` sealed class in
`packages/glue_core/lib/src/runtime_event.dart` defines an in-process runtime
command family emitted by the Docker / Daytona / Sprites / Modal executors via
`RuntimeEventSink`:

- `RuntimeCommandStarted` — `runtimeId`, `commandId`, `command`, `runtimeCwd`, optional `sandboxId`
- `RuntimeCommandCompleted` — `runtimeId`, `commandId`, `exitCode`, `duration`, optional `stdoutBytes` / `stderrBytes`
- `RuntimeCommandFailed` — `runtimeId`, `commandId`, `errorType`, `message` (transport/runtime failure)
- `RuntimeCommandCancelled` — `runtimeId`, `commandId`, `reason` (timeout, `/cancel`, shutdown)

These events are in-process telemetry and are not written to `conversation.jsonl`.

## `state.json`

Mutable per-session runtime state.

```json
{
  "version": 1,
  "docker": {
    "mounts": [{ "host_path": "/Users/helge/code/shared", "mode": "rw" }]
  },
  "browser": {
    "container_ids": ["abc123"]
  }
}
```

Fields:

- `version`: state schema version
- `docker.mounts[]`: serialized `MountEntry` records
- `browser.container_ids[]`: browser container identifiers used by browser backends

Unknown future `version` values are ignored safely by current clients.
