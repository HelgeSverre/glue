# Tool Approval

Tools that modify your codebase or run shell commands (`write_file`, `edit_file`, `bash`) require explicit approval. Read-only and non-mutating tools are auto-approved.

## Approval Modal

When a mutating tool is called in `confirm` mode, Glue shows a confirmation modal with three options:

- **Yes** — approve this specific call
- **No** — deny this call; the agent gets an error and can try something else
- **Always** — permanently trust this tool (saved to `~/.glue/preferences.json`)

::: info Note
You can configure permanent tool trust in `~/.glue/preferences.json`. Use with caution — trusting `bash` allows arbitrary shell commands without prompting.
:::

## Deferred tools (`call_tool`)

When deferred built-in or MCP tools are invoked through [`call_tool`](./tools.md#mcp-sourced--deferred-tools), `PermissionGate` resolves the **underlying target tool** from `DeferredToolCatalog` before deciding whether to allow, ask, or deny:

- **Safe targets auto-approve:** Calling a read-only deferred tool (such as `web_search` or `web_fetch` when deferred on a ≤ 64K model) auto-approves cleanly in `confirm` mode.
- **Mutating targets prompt with the real tool name:** Calling a mutating deferred tool (such as an MCP server tool) opens the approval prompt showing the real target tool name (for example, `filesystem__write_file`), not `call_tool`.
- **Scoped "Always" trust:** Picking **Always** trusts that specific target tool in `~/.glue/preferences.json`. It never grants a blanket trust bypass for `call_tool` as a whole.
- **Unknown or disallowed targets:** Unknown tool names are handed to `call_tool` solely to return a clean `"not found — run tool_search"` message without executing anything; targets blocked by a scope filter (such as mutating tools inside a subagent) are denied outright.

## Approval Modes

Glue has two approval modes:

| Mode      | Behavior                                          |
| --------- | ------------------------------------------------- |
| `confirm` | Ask for confirmation on untrusted tools (default) |
| `auto`    | Auto-approve everything — no confirmations at all |

Toggle between them at runtime with `Shift+Tab` or the `/approve` slash command. Set the default via config or env var:

```yaml
# ~/.glue/config.yaml
approval_mode: confirm # confirm | auto
```

```bash
export GLUE_APPROVAL_MODE=auto
```

::: warning
`auto` mode disables all confirmation prompts. The agent can run arbitrary shell commands, overwrite files, and make network requests without prompting. Only use it in disposable environments or when you fully trust the task.
:::
