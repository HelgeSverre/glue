# Built-in Tools

The agent has access to these tools for interacting with your codebase, shell, and the web. Independent tool calls execute in parallel.

## Tool Reference

| Tool                       | Description                                                                                                                                                                                             | Approval     |
| -------------------------- | ------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- | ------------ |
| `read_file`                | Read text file contents (max 1 MB). Unbounded reads cap at 400 lines by default; pass 1-indexed inclusive `start_line`/`end_line` and optional `numbered` (`N\| line`, on by default for sliced/capped reads). | Auto         |
| `write_file`               | Create or overwrite a file. Shows diff preview before writing.                                                                                                                                          | Required     |
| `edit_file`                | Replace an exact string match (with optional `replace_all: true`) or apply an atomic batch of non-overlapping `{old_string, new_string}` replacements via `edits[]` validated before writing.           | Required     |
| `bash`                     | Run shell commands. Streams output in real-time. 30 second default timeout (`timeout_seconds: 0` disables timeout).                                                                                     | Required     |
| `list_directory`           | List directory entry paths from the active workspace (appending `/` to subdirectories). Max 1,000 entries.                                                                                              | Auto         |
| `glob`                     | Recursively find files matching a glob pattern (`**`, `*`, `?`, `{a,b}`) via the active workspace. Skips `.git`, `.dart_tool`, `node_modules`, `build`, `.next`, `target`, and `__pycache__` by default. Default max 100 results (up to 500). | Auto |
| `grep`                     | Regex search across files using `rg` (with `grep` fallback). Supports `glob`, `case_insensitive`, `context_lines` (0–10), `files_only`, and `max_results` (default 100, max 500). 15 second timeout.    | Auto         |
| `spawn_subagent`           | Spawn a single focused subagent for an isolated task.                                                                                                                                                   | Auto         |
| `spawn_parallel_subagents` | Spawn multiple subagents to work concurrently on independent tasks.                                                                                                                                     | Auto         |
| `web_fetch`                | Fetch URL content as markdown. Handles PDFs with OCR fallback via Mistral/OpenAI vision.                                                                                                                | Auto         |
| `web_search`               | Search the web via Brave, DuckDuckGo, Tavily, or Firecrawl. Auto-detects configured providers with DuckDuckGo fallback.                                                                                 | Auto         |
| `web_browser`              | Browser automation via Chrome DevTools Protocol. Actions: `navigate`, `screenshot`, `click`, `type`, `extract_text`, `evaluate`.                                                                        | Auto         |
| `skill`                    | List available skills (no args), search skills by keyword (`query`, `limit`), or activate a skill by exact `name`.                                                                                      | Auto         |
| `tool_search`              | Search deferred built-in and MCP tools (`query`, `server`, `limit`) to inspect full parameter schemas on demand without adding upfront prompt overhead.                                                 | Auto         |
| `call_tool`                | Invoke a deferred built-in or MCP tool by exact `name` and `arguments`. Approval resolves against the real target tool's trust level.                                                                   | Target-based |

## Approval Levels

Each tool has one of three approval levels:

- **Auto** — the tool runs without asking. Read-only tools (`read_file`, `list_directory`, `glob`, `grep`), web tools (`web_fetch`, `web_search`, `web_browser`), subagent tools, `skill`, and `tool_search` fall into this category.
- **Required** — Glue shows a confirmation modal before running the tool. Tools that modify your codebase or execute arbitrary commands (`write_file`, `edit_file`, `bash`) require explicit approval. For `call_tool`, Glue resolves the underlying target tool's trust level rather than treating every deferred tool uniformly. See [Tool Approval](./tool-approval.md) for details.
- **Always** — the user has permanently trusted a specific tool. Any tool can be promoted to this level through the approval modal or by editing `~/.glue/preferences.json`.

::: tip
Tools that are independent of each other run in parallel automatically. For example, the agent can read multiple files or search across different directories at the same time.
:::

## MCP-sourced & deferred tools

Tools advertised by configured [MCP servers](../advanced/mcp.md) are namespaced as `<server-id>__<tool-name>` (for example, `playwright__browser_navigate`), route through the same permission gate, and emit the same observability spans.

By default (`context.lazy_tools: auto` in `~/.glue/config.yaml`), Glue places MCP tools into `DeferredToolCatalog` instead of injecting every schema into the top-level `tools[]` array on every request:

- **Zero upfront schema bloat:** Dozens of MCP tools cost ~0 prompt tokens until needed.
- **Prefix-cache stability:** Connecting or refreshing MCP servers mid-session never mutates `tools[]`, keeping cloud prompt caches and local KV caches warm.
- **Small-window deferral:** On models with context windows `≤ 64K` tokens, `lazy_tools: auto` also defers optional web built-ins (`web_browser`, `web_search`, `web_fetch`).
- **On-demand discovery:** The agent calls `tool_search` to inspect parameter schemas and `call_tool` to execute the target tool.

Set `context.lazy_tools: always` to defer optional web built-ins on all models, or `context.lazy_tools: never` to register all built-in and MCP tool schemas directly in `tools[]`.

Native tool names always win on conflict — an MCP server advertising `read_file` is silently superseded by the built-in. Use the server-namespaced form to address the MCP version explicitly.

## See also

- [Tool Approval](./tool-approval.md) — permission gating for built-ins and `call_tool` targets
- [MCP Servers](../advanced/mcp.md) — configure third-party servers as tool sources
- [AgentCore](/api/agent/agent-core)
- [Tools](/api/agent/tools)
