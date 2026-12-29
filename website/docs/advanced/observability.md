# Observability

Glue writes spans and debug HTTP traces to local JSONL files, validates saved
session transcripts against versioned JSON Schemas, and can export the same
spans to any OTLP/HTTP-compatible collector (Phoenix, Tempo, Jaeger, Honeycomb,
etc.) or to Firefox Profiler.

## Debug Logging

Toggle verbose logging during a session with `/debug`, or start with `--debug`
/ `GLUE_DEBUG=1` (or `observability.debug: true` in `~/.glue/config.yaml`):

- `~/.glue/logs/spans-YYYY-MM-DD.jsonl` — daily span records across turns, LLM
  streams, tool calls, and subagents.
- `~/.glue/logs/http-YYYY-MM-DD.jsonl` — outbound HTTP request/response traces
  recorded by `LoggingHttpClient` when debug mode is active, with redacted
  authorization headers, API keys, and bodies truncated at
  `observability.max_body_bytes` (default `65536`).

::: tip
Debug logging is useful for inspecting prompt assembly, raw provider payloads,
tool calls, and token usage. Use `jq` or `grep` on the JSONL files to slice the
stream.
:::

## Local JSONL schema

Each span is serialized with snake_case keys:

```json
{
  "trace_id": "...",
  "span_id": "...",
  "parent_span_id": "...",
  "name": "llm.stream",
  "kind": "llm",
  "start_time": "2026-04-19T12:00:00.000Z",
  "end_time": "2026-04-19T12:00:01.234Z",
  "duration_ms": 1234,
  "attributes": {}
}
```

## Session Schemas & Validation

Persisted session logs follow the shipped versioned contracts —
**`meta-v5`** for `meta.json` and **`conversation-event-v1`** for
`conversation.jsonl` (covering messages, image attachments, tool calls/results,
subagent events, usage rollups, and compaction checkpoints).

Validate one session or the entire `~/.glue/sessions/` store against the
compiled JSON Schemas:

```sh
glue session validate <id-or-path>
glue session validate --all
glue session validate --all --json
```

## OpenTelemetry export

When an OTLP endpoint is configured, the same spans are forwarded to a
collector via `OtlpHttpTraceSink`. Spans flush every 5 seconds while a session
is running and flush on exit.

Glue dual-emits **OpenTelemetry GenAI semantic conventions** (`gen_ai.operation.name`,
`gen_ai.provider.name`, `gen_ai.request.model`, `gen_ai.response.model`,
`gen_ai.usage.input_tokens`, `gen_ai.usage.output_tokens`,
`gen_ai.usage.cache_read.input_tokens`, `gen_ai.usage.cache_creation.input_tokens`,
`gen_ai.usage.reasoning.output_tokens`, `gen_ai.input.messages`,
`gen_ai.output.messages`, `gen_ai.conversation.id`, `gen_ai.agent.name`,
`gen_ai.tool.*`) alongside **OpenInference** attributes (`openinference.span.kind`,
`llm.model_name`, `llm.provider`, `llm.token_count.*`, `tool.*`, `input.value`,
`output.value`, `session.id`) and OTel HTTP semantic conventions, so traces
render natively with token counts, cache hits, cost rollups, sessions, and
nested tool trees across **Arize Phoenix**, **LLMFlow**, **Jaeger**,
**Grafana Tempo**, and other OTLP collectors.

Export defaults to **`http/protobuf`** (`Content-Type: application/x-protobuf`),
the standard OTLP/HTTP wire format required by Arize Phoenix and accepted by
Jaeger, LLMFlow, Tempo, and the OpenTelemetry Collector. Set `protocol: http/json`
(or `OTEL_EXPORTER_OTLP_PROTOCOL=http/json`) if a receiver only accepts JSON.

Configure under `observability.otel` in `~/.glue/config.yaml`:

```yaml
observability:
  debug: false
  max_body_bytes: 65536
  redact: true
  otel:
    enabled: true
    endpoint: https://app.phoenix.arize.com/s/your-space
    protocol: http/protobuf
    headers:
      Authorization: Bearer <token>
    service_name: glue
    resource_attributes:
      openinference.project.name: glue
```

### Supported config keys

| Key                                      | Type    | Notes                                                                    |
| ---------------------------------------- | ------- | ------------------------------------------------------------------------ |
| `observability.otel.enabled`             | boolean | Defaults to on when an endpoint is set and `OTEL_SDK_DISABLED` ≠ 1       |
| `observability.otel.endpoint`            | string  | OTLP/HTTP traces endpoint (`/v1/traces` appended automatically if absent) |
| `observability.otel.protocol`            | string  | `http/protobuf` (default) or `http/json`                                 |
| `observability.otel.headers`             | map     | Sent on every export request (auth tokens, project headers)              |
| `observability.otel.service_name`        | string  | Defaults to `glue`                                                       |
| `observability.otel.resource_attributes` | map     | Merged into the OTLP `Resource` block                                    |

### Environment-variable fallbacks

If a key is not set in `config.yaml`, Glue reads the standard OTEL env vars:

| Setting            | Environment variables (first match wins)                                                          |
| ------------------ | ------------------------------------------------------------------------------------------------- |
| Endpoint           | `OTEL_EXPORTER_OTLP_TRACES_ENDPOINT`, `OTEL_EXPORTER_OTLP_ENDPOINT`, `PHOENIX_COLLECTOR_ENDPOINT` |
| Protocol           | `OTEL_EXPORTER_OTLP_TRACES_PROTOCOL`, `OTEL_EXPORTER_OTLP_PROTOCOL` (`http/protobuf` / `http/json`) |
| Headers            | `OTEL_EXPORTER_OTLP_TRACES_HEADERS`, `OTEL_EXPORTER_OTLP_HEADERS`, `PHOENIX_API_KEY`              |
| Service name       | `OTEL_SERVICE_NAME`                                                                               |
| Resource attrs     | `OTEL_RESOURCE_ATTRIBUTES`, `PHOENIX_PROJECT_NAME`                                                |
| Master kill switch | `OTEL_SDK_DISABLED=1` disables export even when an endpoint is set                                |

`PHOENIX_PROJECT_NAME`, when set, is mapped to the
`openinference.project.name` resource attribute (and a default of `glue` is
applied if nothing else provides one) so traces show up under the expected
Phoenix project.

### Collector quickstarts

```sh
# Arize Phoenix (local Docker or Phoenix Cloud)
PHOENIX_COLLECTOR_ENDPOINT=http://127.0.0.1:6006 PHOENIX_PROJECT_NAME=glue glue

# Jaeger v2 (OTLP/HTTP receiver on :4318)
OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:4318 glue

# LLMFlow (local OTLP/HTTP collector)
OTEL_EXPORTER_OTLP_ENDPOINT=http://127.0.0.1:1337 glue
```

## Firefox Profiler export

For ad-hoc local inspection without an OTLP backend, convert recorded spans
into a Chrome Trace Event JSON file that
[Firefox Profiler](https://profiler.firefox.com) imports natively:

```sh
glue trace export <sessionId>            # writes <sessionDir>/trace.json
glue trace export --latest               # most recent session
glue trace export <id> -o trace.json     # custom output path
glue trace export <id> --open            # also opens profiler.firefox.com
```

The command reads `~/.glue/logs/spans-YYYY-MM-DD.jsonl`, filters spans whose
`start_time` falls in the session's `meta.json` window, and writes a
`{ "traceEvents": [...], "displayTimeUnit": "ms", "otherData": {...} }`
envelope. Drag the resulting file into <https://profiler.firefox.com> to load
it.

Each Glue span becomes a Complete (`X`) event. Spans sharing a `trace_id` get
the same thread id, so agent turns and the LLM/tool calls underneath them
appear as visually nested intervals. `glue` is `pid=1`; each trace is its own
thread named after its root span (e.g. `agent.turn`, `session.create`).

## See also

- [ObservabilityConfig](/api/observability/observability-config)
- [DebugController](/api/observability/debug-controller)
- [JsonlFileSink](/api/observability/jsonl-file-sink)
