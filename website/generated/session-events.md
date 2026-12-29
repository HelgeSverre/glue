<!-- Generated from docs/reference/session-storage.md. Do not edit by hand. -->
<!-- Re-run: `just website::generate-reference` (or `dart run tool/generate_site_reference.dart` in cli/) -->

# Session event types

Current event types appended to `conversation.jsonl`. The event
schema is expanding — tracked by the session JSONL schema plan.

| Event                | Payload fields                                                                                                                            |
| -------------------- | ----------------------------------------------------------------------------------------------------------------------------------------- |
| `user_message`       | `text`, plus optional `images[]` referencing `attachments/<sha256>.<ext>` (`id`, `path`, `name`, `mime_type`, `bytes`, `width`, `height`) |
| `assistant_message`  | `text`, `model_ref`                                                                                                                       |
| `assistant_thinking` | `text`, `model_ref` (when reasoning retention is enabled)                                                                                 |
| `tool_call`          | `id`, `name`, `arguments`                                                                                                                 |
| `tool_result`        | `call_id`, `content`, `success`, `status`, optional `summary` and `metadata`                                                              |
| `usage`              | `role`, `model_ref`, `input_tokens`, `output_tokens`, `turn_count`, optional cache/reasoning token fields                                 |
| `title_generated`    | `title`                                                                                                                                   |
| `title_reevaluated`  | `title`                                                                                                                                   |
| `agent_notice`       | `kind`, `message`                                                                                                                         |
| `subagent_spawned`   | subagent launch metadata                                                                                                                  |
| `subagent_event`     | forwarded subagent activity                                                                                                               |
| `subagent_usage`     | subagent token usage                                                                                                                      |
| `subagent_completed` | subagent completion status and summary                                                                                                    |
| `compaction`         | durable context-compaction checkpoint (`CompactionRecord`)                                                                                |
