# Editor & Harness Integration (ACP)

Glue can run headless as an [Agent Client Protocol](https://agentclientprotocol.com) (ACP) agent, so editors, multi-agent workspaces, and notebooks that speak ACP can drive a Glue session directly. ACP is an open JSON-RPC protocol initiated by Zed Industries — the same protocol used across Zed, JetBrains Air, Splash, T3 Code, VS Code extensions, Neovim, Emacs, and terminal/web harnesses.

The entry point is `glue acp`. It exposes Glue's core harness (file & shell tools, runtimes, permission gating, per-session ACP MCP servers, models, and opt-in session persistence) over stdin/stdout or WebSocket. Client apps spawn it; you don't normally invoke it by hand.

## Quick start (Zed)

1. Install Glue and make sure `glue` is on your `PATH`.
2. Open `~/.config/zed/settings.json` and add:

   ```json
   {
     "agent_servers": {
       "Glue": {
         "type": "custom",
         "command": "glue",
         "args": ["acp"],
         "env": {}
       }
     }
   }
   ```

3. Open the agent panel and pick **Glue**. (Zed hot-reloads `settings.json` — no restart needed.)

Zed spawns `glue acp` over stdio, opens an ACP session, and routes prompts, diffs, and tool approvals through Glue's harness.

## Tool surface & session persistence

- **Tool surface (v1):** Each ACP session registers `buildCoreTools` — the core file and shell tools (`read_file`, `write_file`, `edit_file`, `bash`, `list_directory`, `grep`, `glob`) — plus any per-session MCP servers passed by the client in ACP `session/new` `mcpServers` (`stdio`, `http`, `sse`, `ws`). Web (`web_fetch`, `web_search`, `web_browser`), `skill`, and subagent tools are intentionally omitted in v1.
- **Sessions are ephemeral by default (ADR-0002):** Because the host editor or workspace owns the transcript and lifecycle, `glue acp` does not write to `~/.glue/sessions/` unless you opt in. Pass `--persist` (`glue acp --persist`) to lazily persist each conversation on its first prompt so it appears in `glue session list`, `glue --resume`, and `glue web` (releasing the advisory lock cleanly on session close).

## Transports

`glue acp` supports two transports. Editors and desktop harnesses use **stdio**; browser and notebook clients use **WebSocket**.

| Transport | Use when                                                          | Flag                              |
| --------- | ----------------------------------------------------------------- | --------------------------------- |
| stdio     | Default. Client spawns Glue as a subprocess and pipes JSON-RPC.   | `--stdio` (default)               |
| WebSocket | Browser and notebook clients that can't spawn a local subprocess. | `--port N` (implies `--no-stdio`) |

### stdio (editors & workspaces)

```sh
glue acp              # what the client runs
```

In stdio mode, stdin and stdout are the line-delimited JSON-RPC protocol channel — `glue acp` writes nothing to stdout or stderr on startup.

If you run it interactively, it waits for JSON-RPC messages on stdin and looks idle. Press Ctrl+D (closes stdin) or Ctrl+C to exit.

### WebSocket (browser & notebook)

```sh
glue acp --port 3000                                  # loopback, no auth
glue acp --port 3000 --host 0.0.0.0 --token secret123 # LAN, token required
```

On startup, the WebSocket transport prints a multi-line status banner to **stderr** (stdout is reserved for the protocol). Loopback, no token:

```
● glue acp ACP over WebSocket
  ✓ url  ws://127.0.0.1:3000/acp
  · docs https://getglue.dev/docs/advanced/acp-server
  · stop Ctrl+C
```

With `--token`, an additional warning line appears between `url` and `docs`:

```
  ! auth bearer token required
```

::: warning Non-loopback hosts require a token
Binding `--host` to anything other than `127.0.0.1` requires `--token <secret>`. The token is sent as `Authorization: Bearer …` (or `?token=…` query string). Glue refuses to start without one — exposing an unauthenticated agent on a LAN means anyone on that LAN can run shell commands as you.
:::

## `glue acp` command reference

```
glue acp [--stdio] [--port N] [--host H] [--ws-path P]
         [--token T] [--protocol acp] [--persist] [--debug]
```

| Flag               | Default     | Purpose                                                                                                                               |
| ------------------ | ----------- | ------------------------------------------------------------------------------------------------------------------------------------- |
| `--stdio`          | `true`      | Speak ACP over stdin/stdout. This is what editors and harnesses expect.                                                               |
| `--port N`, `-p N` | —           | Bind a WebSocket server on the given port. `0` picks an ephemeral port. Implies `--no-stdio`.                                         |
| `--host H`         | `127.0.0.1` | Bind address for `--port`. Pass `0.0.0.0` to expose on all interfaces (requires `--token`).                                           |
| `--ws-path P`      | `/acp`      | HTTP path that accepts the WebSocket upgrade. `*` accepts any path.                                                                   |
| `--token T`        | —           | Bearer token required on every WebSocket connection. Required when `--host` is non-loopback.                                          |
| `--protocol`       | `acp`       | Protocol to serve (`acp`). For connecting Glue to third-party MCP servers as a client, see [MCP Servers](./mcp.md).                   |
| `--persist`        | `false`     | Persist ACP conversations lazily to `~/.glue/sessions/` on first prompt so they can be resumed in CLI or `glue web` (ephemeral by default). |
| `--debug`, `-d`    | `false`     | Enable debug observability sinks for the agent loop.                                                                                  |

::: tip Passing model and credentials per client
Most clients forward an `env` map into the spawned `glue acp` process, so you can pin a model per client via `GLUE_MODEL=<provider>/<model>` without touching `~/.glue/config.yaml`:

```jsonc
"env": {
  "GLUE_MODEL": "ollama/qwen3.8:27b",
  "OLLAMA_HOST": "http://localhost:11434"
}
```

API keys (`ANTHROPIC_API_KEY`, `OPENAI_API_KEY`, `GEMINI_API_KEY`, `OPENCODE_API_KEY`, …) can be passed in `env` too, or configured once with `glue setup` / `glue provider add`. Clients without per-agent env inherit the launching shell's environment.
:::

## Editors and IDEs

Always check upstream client docs for the latest config shape.

### Zed (official)

`~/.config/zed/settings.json` (`Cmd+,` → `zed: open settings file`):

```json
{
  "agent_servers": {
    "Glue": {
      "type": "custom",
      "command": "glue",
      "args": ["acp"],
      "env": {}
    }
  }
}
```

Open the agent panel and pick **Glue**. Settings hot-reload — no restart needed. Inspect raw JSON-RPC via Command Palette → `dev: open acp logs`. Pass `"args": ["acp", "--persist"]` to save Zed sessions into `~/.glue/sessions/`.

If `glue` isn't on Zed's `$PATH` (common when installed via `~/.local/bin` or a version manager), use an absolute path from `which glue`: `"command": "/Users/you/.local/bin/glue"`.

Zed reference: [External agents](https://zed.dev/docs/ai/external-agents) · [Agent server extensions](https://zed.dev/docs/extensions/agent-servers) · [ACP registry](https://zed.dev/blog/acp-registry).

::: info Custom-agent icons
Zed does not currently expose an `icon` field for custom agents in `settings.json` — only TOML-packaged agent extensions and entries in the public ACP registry get icons. Follow [zed#51149](https://github.com/zed-industries/zed/discussions/51149) for status.
:::

### JetBrains Air (official)

**JetBrains Air in IDEs** (IntelliJ IDEA, WebStorm, PyCharm, GoLand, Rider, PhpStorm, and other JetBrains IDEs) includes built-in ACP support for custom local agents — **no JetBrains AI subscription required**.

1. Open the **Agents** page: click next to the agent widget in the main toolbar and choose **Manage Agents** (or use the launch picker next to **New Session** in the Agent Sessions tool window).
2. Click **Edit acp.json** in the bottom-left corner of the page. If the file doesn't exist yet, Air creates it at:
   - **macOS:** `/Users/<username>/.jetbrains/acp.json`
   - **Linux:** `/home/<username>/.jetbrains/acp.json`
   - **Windows:** `C:\Users\<username>\.jetbrains\acp.json`
3. Add Glue under `agent_servers` (merge with any existing agents rather than overwriting):

```json
{
  "agent_servers": {
    "Glue": {
      "command": "/Users/you/.local/bin/glue",
      "args": ["acp"],
      "env": {
        "GLUE_MODEL": "anthropic/claude-sonnet-5-6"
      },
      "use_idea_mcp": true,
      "use_custom_mcp": true
    }
  }
}
```

4. Save `acp.json` and **restart the IDE**, then select **Glue** from the agent widget or any launch picker.

Key fields in Air's `acp.json` (note there is **no** `"type"` field, unlike Zed):

- `command` — **absolute path** to the `glue` binary (`which glue` in your terminal). JetBrains IDEs do not reliably inherit your shell `$PATH`.
- `args` — `["acp"]` (or `["acp", "--persist"]` to also save transcripts in `~/.glue/sessions/`).
- `env` — optional environment variables forwarded to Glue (such as `GLUE_MODEL` or provider API keys).
- `use_idea_mcp` — expose the IDE's integrated MCP server (symbol navigation, refactors, run configurations) to Glue.
- `use_custom_mcp` — also pass any custom MCP servers configured in the IDE to Glue.

#### WSL in JetBrains Air (Windows)

To run a Linux `glue` binary installed inside WSL from a Windows JetBrains IDE, point `command` at the WSL path and set `execution_environment.type` to `"wsl"`:

```json
{
  "agent_servers": {
    "Glue (WSL)": {
      "command": "/home/you/.local/bin/glue",
      "args": ["acp"],
      "use_idea_mcp": true,
      "use_custom_mcp": true,
      "execution_environment": {
        "type": "wsl"
      }
    }
  }
}
```

::: info Local-only & governance notes
- Custom agents defined in `acp.json` run strictly as local subprocesses on your machine — they are **not** available in JetBrains Air Cloud Tasks.
- If your organization disables custom ACP agents in its Air Governance AI policy, **Edit acp.json** is hidden and local `acp.json` entries are ignored.
- If AI is disabled on your IDE license (`aiEnabled = false`), custom ACP agents still work as long as Air isn't disabled on the machine (`allowAir = false`) — create `~/.jetbrains/acp.json` by hand and restart the IDE.
:::

JetBrains reference: [Air in IDEs — Manage agents](https://www.jetbrains.com/help/air/air-in-ides-manage-agents.html) · [Supported agents](https://www.jetbrains.com/help/air/supported-agents.html).

### VS Code & forks (Cursor, Windsurf, Trae)

VS Code itself does not ship native ACP support yet ([microsoft/vscode#265496](https://github.com/microsoft/vscode/issues/265496)), so connect Glue via the actively maintained **[ACP Client](https://marketplace.visualstudio.com/items?itemName=formulahendry.acp-client)** extension ([`formulahendry/vscode-acp`](https://github.com/formulahendry/vscode-acp)), published on both the VS Code Marketplace and [Open VSX](https://open-vsx.org/extension/formulahendry/acp-client) (for Cursor, Windsurf, Trae, and VSCodium).

1. Install **ACP Client** (`formulahendry.acp-client`).
2. Add Glue to your VS Code `settings.json` under `acp.agents` (or click **+** in the ACP Client panel):

```json
{
  "acp.agents": {
    "Glue": {
      "command": "glue",
      "args": ["acp"],
      "env": {
        "GLUE_MODEL": "anthropic/claude-sonnet-5-6"
      }
    }
  }
}
```

3. Open the ACP Client panel from the Activity Bar (`Cmd+Shift+A` / `Ctrl+Shift+A`), click **Glue** to connect, and start prompting.

Useful settings & commands: `acp.autoApprovePermissions` (`ask` or `allowAll`), `acp.logTraffic` (`true` by default), and Command Palette → `ACP: Show Protocol Traffic` to inspect raw JSON-RPC frames.

### Neovim (community)

Three actively maintained plugins implement ACP. Pick one — they are mutually exclusive.

#### `carlos-algms/agentic.nvim` — simplest

```lua
{
  "carlos-algms/agentic.nvim",
  opts = {
    acp_providers = {
      glue = {
        name = "Glue",
        command = "glue",
        args = { "acp" }, -- add "--persist" to save sessions to ~/.glue/sessions/
        env = {
          GLUE_MODEL = "anthropic/claude-sonnet-5-6",
        },
      },
    },
  },
}
```

Only `command` is strictly required; `name` appears in the provider picker. Pass `"--persist"` in `args` to share sessions with terminal `glue` and `glue web`.

#### `olimorris/codecompanion.nvim` — full-featured

```lua
require("codecompanion").setup({
  adapters = {
    acp = {
      glue = function()
        local helpers = require("codecompanion.adapters.acp.helpers")
        return {
          name = "glue",
          formatted_name = "Glue",
          type = "acp",
          roles = { llm = "assistant", user = "user" },
          commands = {
            default = { "glue", "acp" },
          },
          defaults = {
            mcpServers = "inherit_from_config",
            timeout = 20000,
          },
          parameters = {
            protocolVersion = 1,
            clientCapabilities = {
              fs = { readTextFile = true, writeTextFile = true },
            },
            clientInfo = { name = "CodeCompanion.nvim", version = "1.0.0" },
          },
          handlers = {
            setup = function(self) return true end,
            auth = function(self) return true end,
            form_messages = function(self, messages, capabilities)
              return helpers.form_messages(self, messages, capabilities)
            end,
            on_exit = function(self, code) end,
          },
        }
      end,
    },
  },
})
```

ACP adapters in CodeCompanion work in the chat buffer, not inline assist. See [adapters-acp](https://codecompanion.olimorris.dev/configuration/adapters-acp).

#### `yetone/avante.nvim` — terse

```lua
{
  "yetone/avante.nvim",
  opts = {
    provider = "glue",
    acp_providers = {
      glue = {
        command = "glue",
        args = { "acp" },
      },
    },
  },
}
```

Known quirks: ACP providers don't appear in `:AvanteSwitchProvider` ([#2958](https://github.com/yetone/avante.nvim/issues/2958)), so set `provider = "glue"` in config. If switching from a non-ACP provider mid-session errors, clear `~/.local/state/nvim/avante/projects`.

### Emacs (community)

Use **[`xenodium/acp.el`](https://github.com/xenodium/acp.el)** directly, or **[`xenodium/agent-shell`](https://github.com/xenodium/agent-shell)** for a full interactive shell UI on top of it.

```elisp
(require 'acp)

(setq glue-client
  (acp-make-client
    :command "glue"
    :command-params '("acp")
    :environment-variables '("GLUE_MODEL=anthropic/claude-sonnet-5-6")))
```

Keyword names matter: `:command-params` (not `:args`) and `:environment-variables` takes `"KEY=value"` strings. The `*acp traffic*` buffer logs the raw JSON-RPC traffic for debugging.

::: warning Early-stage
`acp.el` is still evolving its Elisp API; install from GitHub via `use-package` `:vc` and check upstream release notes when updating.
:::

## Multi-agent workspaces & harnesses

Beyond editors, a growing set of desktop workspaces, terminal multiplexers, and knowledge tools drive coding agents over ACP.

### Splash (built-in)

**[Splash](https://splash.computer)** ships native, first-class Glue support out of the box — **no manual config required**.

1. Make sure `glue` is installed and on your `PATH`.
2. Verify credentials and providers pass:

   ```sh
   glue doctor
   ```

3. Open Splash. Splash detects `glue` automatically, checks readiness via `glue doctor`, spawns `glue acp` natively over stdio, and also reads Glue skills from `~/.glue/skills/` (alongside `.agents/skills/`).

::: info Session history note
`glue acp` does not yet implement ACP `session/list`, so Splash runs live Glue sessions without importing past CLI transcripts into its session browser.
:::

### T3 Code

**[T3 Code](https://github.com/pingdotgg/t3code)** can run any local ACP-compatible command alongside its built-in and Registry agents. T3 Code negotiates ACP v2 preview when available and falls back automatically to ACP v1 (which `glue acp` speaks).

1. Open **Settings → Providers → Add provider → Set up manually → Run a local command** (on mobile: **Add provider → Enter manually**, then set **Agent source** to **Local command**).
2. Configure the local command:
   - **Display name:** `Glue`
   - **Command:** `glue` (or the absolute path from `which glue`)
   - **Arguments** *(one literal argument per row — no shell expansion)*:
     - Row 1: `acp`
     - Row 2 *(optional)*: `--persist`
3. Click **Add provider**. If you haven't already configured credentials via `glue setup`, add your model and API key variables (`GLUE_MODEL`, `ANTHROPIC_API_KEY`, …) under the instance's **Environment variables**.

T3 Code maps its thread permission modes (**Supervised**, **Auto-accept edits**, **Auto**, **Full access**) directly onto Glue's ACP `session/request_permission` prompts. See [T3 Code — ACP providers](https://github.com/pingdotgg/t3code/blob/main/docs/user/providers-acp.md).

### Toad (terminal UI)

**[Toad](https://github.com/batrachianai/toad)** is a unified terminal interface for ACP agents by Will McGugan. Launch Glue directly with `toad acp`:

```sh
toad acp "glue acp" --title Glue

# Target a specific project directory and persist transcripts in ~/.glue/sessions/
toad acp "glue acp --persist" ~/projects/my-app --title Glue
```

### acpx (headless scripting)

**[acpx](https://github.com/openclaw/acpx)** is a headless CLI client for driving ACP agents from scripts and multi-agent orchestrators. Pass Glue via the `--agent` escape hatch (Unix):

```sh
acpx --agent "glue acp" "summarize the recent commits in this repo"
acpx --agent "glue acp" --format json "list all TODO comments under lib/"
```

### Obsidian

The **[Agent Client](https://github.com/RAIT-09/obsidian-agent-client)** Community Plugin lets you chat with any ACP agent alongside your Obsidian vault — `@`-mentioning notes, editing Markdown with word-level diffs, or pointing a chat at any project directory.

1. Install **Agent Client** from **Settings → Community Plugins**.
2. Open **Settings → Agent Client**, scroll to **Custom Agents**, and click **Add custom agent**:
   - **Agent ID:** `glue`
   - **Display name:** `Glue`
   - **Path:** `glue` (or absolute path from `which glue` / click **Auto-detect**)
   - **Arguments** *(one per line)*: `acp` (add `--persist` on a second line if desired)
   - **Environment variables** *(optional, one `KEY=VALUE` per line)*: e.g. `GLUE_MODEL=anthropic/claude-sonnet-5-6`
3. Click the robot icon in the ribbon (or run `Open chat view`), select **Glue** in the agent dropdown, and start chatting.

See [Agent Client — Custom Agents Setup](https://rait-09.github.io/obsidian-agent-client/agent-setup/custom-agents.html).

## Web and notebook clients (WebSocket)

These clients use the **WebSocket** transport — start Glue with `glue acp --port 3000` (see [WebSocket transport](#websocket-browser-notebook) above).

- **[`jupyter-ai-acp-client`](https://github.com/jupyter-ai-contrib/jupyter-ai-acp-client)** — official Jupyter AI v3.0 ACP client (`pip install jupyter_ai_acp_client`). Defines agents via a `persona` with an `executable` field.
- **[`agent-client-kernel`](https://github.com/wiki3-ai/agent-client-kernel)** — alternative Jupyter kernel; points at an ACP agent via the `ACP_AGENT_COMMAND` environment variable.
- **marimo** — the built-in [agent panel](https://docs.marimo.io/guides/editor_features/agents/) currently ships preset agents (Claude Code, Gemini, Codex, OpenCode) without arbitrary custom-agent configuration yet; for custom browser UIs talking to `ws://127.0.0.1:3000/acp`, marimo publishes `@marimo-team/use-acp` React hooks.

A canonical, community-maintained directory of ACP clients lives at <https://agentclientprotocol.com/get-started/clients>.

## Security

`glue acp` exposes Glue's core file and shell tools. Treat it like SSH access.

- **stdio is implicitly trusted** — only the parent process can talk to it.
- **WebSocket on loopback (`127.0.0.1`)** is reachable only from the host. Still consider a token if other users share the machine.
- **WebSocket on non-loopback hosts** requires `--token`. Glue refuses to start without one.
- **Permission gating still applies.** Every tool call goes through `PermissionGate`. In v1, ACP sessions run in `confirm` mode: read-only and trusted tools run automatically, while mutating tools are routed to the client as an ACP `session/request_permission` so you click Approve/Deny in your editor or workspace.

## See also

- [Server](/api/acp/server) — `AcpServer` API
- [CliAcpDelegate](/api/acp/cli-acp-delegate) — delegate that owns the per-session `AgentCore`
- [HttpHost](/api/acp/http-host) — WebSocket transport
- [MCP Servers](./mcp.md) — Glue as an MCP **client** (the symmetric setup: editor → Glue → MCP servers)
- [Agent Client Protocol spec](https://agentclientprotocol.com) — upstream protocol reference
