# Subagents

The main agent can spawn independent subagents for focused tasks. Each subagent gets its own fresh conversation context and a slimmed read-only toolset, preventing context bloat in the main session.

## Single Subagent

The `spawn_subagent` tool creates one focused worker:

```json
{
  "task": "Read all files in lib/src/auth/ and summarize the authentication flow",
  "model_ref": "anthropic/claude-haiku-5-5"
}
```

## Parallel Subagents

The `spawn_parallel_subagents` tool runs multiple tasks concurrently:

```json
{
  "tasks": [
    "Analyze the auth module structure",
    "Analyze the payments module structure",
    "Analyze the notifications module structure"
  ],
  "model_ref": "openai/gpt-6-luna"
}
```

## Safety Rules & Tool Allowlist

- **Read-only / non-mutating allowlist:** Subagents can only call `read_file`, `list_directory`, `grep`, `glob`, `web_fetch`, `web_search`, `web_browser`, and `tool_search` — plus a safe-only `call_tool` scoped strictly to allowlisted non-mutating deferred tools (for example, when web built-ins are deferred on `≤ 64K` models). Mutating tools (`write_file`, `edit_file`, `bash`) and mutating MCP tools are never exposed to subagents.
- **Depth limited:** Subagents can spawn nested subagents via `spawn_subagent` and `spawn_parallel_subagents`, up to 2 levels deep (`maxSubagentDepth = 2`).
- **Slim context:** Subagents omit the parent's `<available_skills>` index and receive schemas only for their allowlisted tools.
- **Model override:** Pass `model_ref` (for example, `"anthropic/claude-haiku-5-5"` or `"openai/gpt-6-luna"`) to use a faster or cheaper model for exploration; defaults to the active model.
- **Fresh context:** Each subagent starts clean with no inherited conversation history.

## See also

- [SubagentTools](/api/tools/subagent-tools)
- [AgentManager](/api/agent/agent-manager)
