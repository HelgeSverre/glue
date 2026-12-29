---
pageClass: page-marketing
title: Sessions
description: Every Glue session is an append-only JSONL log you can read, resume, and replay.
sidebar: false
aside: false
outline: false
---

# Sessions

Every session Glue runs is stored as plain text on your machine. No hosted
dashboard, no telemetry upload, no agent ID tied to an account. The file is
JSONL — one event per line, `tail`-able and `grep`-able.

Canonical sources:

- [`docs/reference/session-storage.md`](https://github.com/helgesverre/glue/blob/main/docs/reference/session-storage.md)
- [`docs/reference/glue-home-layout.md`](https://github.com/helgesverre/glue/blob/main/docs/reference/glue-home-layout.md)

## Where sessions live

```text
~/.glue/sessions/<session-id>/
├── .lock                          # advisory PID lock while a live Glue process owns the session
├── meta.json                      # identity, model_ref, reasoning, git context, totals (meta-v5)
├── conversation.jsonl             # append-only event log (conversation-event-v1)
├── state.json                     # optional session-scoped runtime state (Docker mounts, browser containers)
├── attachments/<sha256>.<ext>     # optional content-addressed raster image attachments
├── tool-outputs/<callId>.txt      # optional spilled oversized tool outputs
├── runtime.mbox                   # cloud runtimes only: git format-patch mbox captured at shutdown
└── runtime.mbox.meta.json         # cloud runtimes only: sandbox and capture metadata
```

The `<session-id>` is a timestamp-based ID. Directories accumulate over time;
prune old ones with `rm -rf` or from `glue web` when you want the space back.

## The event log

<FeatureStatus status="shipping" /> Session metadata uses the `meta-v5` schema
and every line in `conversation.jsonl` conforms to `conversation-event-v1`
(UTC ISO-8601 timestamp, `schema_version`, `event_id`, `session_id`, monotonic
`sequence`, plus `turn_id` and `request_id` when available). Legacy unversioned
lines remain readable.

The 13 schema event types plus context compaction checkpoints:

- `user_message` — prompt you typed, plus optional `images[]` referencing `attachments/<sha256>.<ext>`
- `assistant_message` — streamed model response (`text`, `model_ref`)
- `assistant_thinking` — model reasoning trace when thinking retention is enabled
- `tool_call` — tool invocation (`id`, `name`, `arguments`)
- `tool_result` — result returned to the agent (`call_id`, `content`, `success`, `status`, optional `summary` / `metadata`)
- `usage` — per-turn token, cache, and reasoning accounting
- `title_generated` / `title_reevaluated` — automatic session title lifecycle
- `agent_notice` — structured harness notices (`kind`, `message`)
- `subagent_spawned` / `subagent_event` / `subagent_usage` / `subagent_completed` — subagent lifecycle and forwarded activity
- `compaction` — durable context-compaction checkpoint written by `/compact` and auto-compaction

## Example

```jsonl
{"schema_version":1,"event_id":"1740654600000-abc:1","session_id":"1740654600000-abc","sequence":1,"timestamp":"2026-12-29T10:30:00.000Z","type":"user_message","turn_id":"1740654600000-abc:turn:1","text":"explain the retry logic in http_client.dart"}
{"schema_version":1,"event_id":"1740654600000-abc:2","session_id":"1740654600000-abc","sequence":2,"timestamp":"2026-12-29T10:30:00.420Z","type":"assistant_message","model_ref":"anthropic/claude-sonnet-5-6","text":"Reading the file and the tests around it."}
{"schema_version":1,"event_id":"1740654600000-abc:3","session_id":"1740654600000-abc","sequence":3,"timestamp":"2026-12-29T10:30:00.510Z","type":"tool_call","id":"t_1","name":"read_file","arguments":{"path":"packages/glue_strategies/lib/src/web/http_client.dart"}}
{"schema_version":1,"event_id":"1740654600000-abc:4","session_id":"1740654600000-abc","sequence":4,"timestamp":"2026-12-29T10:30:00.630Z","type":"tool_result","call_id":"t_1","content":"…","success":true,"status":"completed"}
{"schema_version":1,"event_id":"1740654600000-abc:5","session_id":"1740654600000-abc","sequence":5,"timestamp":"2026-12-29T10:30:01.900Z","type":"title_generated","title":"HTTP client retry logic walkthrough"}
```

## Resume, fork, rewind, and inspect

<FeatureStatus status="shipping" /> Pick up where you left off from the CLI,
manage transcripts and cloud patches with `glue session`, or persist editor
sessions from ACP:

```sh
glue --continue                               # resume the most recent session
glue --resume                                 # open the interactive session picker
glue --resume <session-id>                    # resume a specific session
glue --resume <session-id> "continue from here"

glue session list                             # list local sessions and cloud patches
glue session show <session-id>                # inspect session metadata and summary
glue session diff <session-id>                # view captured cloud runtime.mbox diff
glue session apply <session-id>               # apply cloud runtime.mbox via git am
glue session export <session-id>              # export a session patch or transcript
glue session validate --all                   # validate sessions against meta-v5 + event-v1

glue acp --persist                            # persist ACP editor sessions into ~/.glue/sessions/
```

Inside a session:

- **`/history`** — browse past turns and fork a new, self-contained session
  from any point (referenced image attachments are copied into the fork).
- **`/rewind`** — list per-turn file-edit checkpoints and roll back workspace
  changes cleanly without touching git history.
- **`/share`** — export the current session as Markdown, self-contained HTML
  (with attached images base64-inlined as `data:` URIs), GitHub Gist, or
  `/share download` to trigger a terminal save dialog.

## Local browser & replay UI

<FeatureStatus status="shipping" /> Run `glue web` to open the local browser
workspace on port `4583` (`http://127.0.0.1:4583`). It reads
`~/.glue/sessions/` directly so you can browse, search, replay transcripts with
tool-call diffs and attached images, inspect context usage, and continue any
session from your browser. For offline sharing, `/share` writes a portable HTML
or Markdown file.

## Why JSONL

- **No vendor lock-in.** The file is text. Any language can read it.
- **Append-only.** Crash-safe: a partial line at the tail doesn't corrupt
  earlier events.
- **Debug-friendly.** `tail -f` + `jq` is a reasonable observability stack
  for a local-first coding agent.
- **Durable.** Session history doesn't disappear because a hosted service
  rotated its database.

Sessions are the primary local transcript, alongside local observability spans
written to `~/.glue/logs/spans-YYYY-MM-DD.jsonl` and optional OTLP trace export
configured via `observability.otel` (see
[Observability](/docs/advanced/observability)).

<p><a href="/docs/using-glue/sessions">Sessions guide →</a></p>
