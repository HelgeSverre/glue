# Quick Start

This guide walks you through your first Glue session: setting an API key, launching the CLI, sending a prompt, and using common flags.

## Set Your API Key

Glue reads provider keys from environment variables. Export the key for your preferred provider:

```bash
# Anthropic (default provider)
export ANTHROPIC_API_KEY=sk-ant-...

# OpenAI
export OPENAI_API_KEY=sk-...

# Other supported providers
export GEMINI_API_KEY=...
export OPENCODE_API_KEY=...
export MISTRAL_API_KEY=...
export GROQ_API_KEY=...
export OPENROUTER_API_KEY=sk-or-...
```

Prefer guided setup or OAuth instead of shell exports?

- Run `glue setup` for step-by-step terminal credential setup guidance.
- Inside a session, run `/provider add` to save an API key to `~/.glue/credentials.json` or sign in to **GitHub Copilot** via its OAuth device-code flow.
- Local **Ollama** requires no key.

See [Configuration](./configuration#credentials-json-api-keys) for the full credential list.

::: tip
Add the export to your shell profile (`~/.zshrc`, `~/.bashrc`, etc.) so the key persists across terminal sessions.
:::

## Launch Glue

Navigate to a project directory and start an interactive session:

```bash
cd my-project
glue
```

Glue opens a conversational interface where you can describe tasks in plain language. It reads your project files, suggests edits, and runs commands on your behalf.

Prefer a browser workspace? Launch the local Web UI on the exact same harness and session store:

```bash
glue web
```

`glue web` starts a loopback server on port `4583` (`http://127.0.0.1:4583`) and opens it in your browser — you can also connect API-key or Copilot OAuth providers straight from the browser UI.

## Send Your First Prompt

You can pass a prompt directly when launching:

```bash
glue "add an auth endpoint"
```

Glue will analyze your project, propose changes, and ask for confirmation before applying them.

## CLI Flags

Common flags to customize your session:

| Flag             | Description                                        | Example                                    |
| ---------------- | -------------------------------------------------- | ------------------------------------------ |
| `glue "prompt"`  | Start with an initial prompt                       | `glue "add auth endpoint"`                 |
| `--model`, `-m`  | Select a specific model (`provider/model`)         | `glue -m openai/gpt-6.2-sol`               |
| `--reasoning`    | Set reasoning effort for supported models          | `glue --reasoning high "audit auth"`       |
| `--resume`, `-r` | Open the picker, or resume by ID                   | `glue --resume 1740654600000-abc`          |
| `--continue`     | Resume the most recent session                     | `glue --continue`                          |
| `--print`, `-p`  | Print response and exit (no interactive UI)        | `glue -p "summarise this repo"`            |
| `--json`         | Print conversation as JSON (implies `-p`)          | `glue --json "list TODOs"`                 |
| `--where`        | Print `GLUE_HOME` and resolved config/data paths   | `glue --where`                             |
| `--debug`, `-d`  | Enable verbose debug and HTTP observability logs   | `glue --debug`                             |
| `--version`, `-v`| Print installed Glue version and build info        | `glue --version`                           |

### Examples

Select a different model and reasoning effort for a single session:

```bash
glue -m openai/gpt-6.2-sol "refactor the database layer"
glue -m anthropic/claude-sonnet-5-6 --reasoning high "audit the retry loop"
```

Pick up a specific previous session by ID:

```bash
glue --resume 1740654600000-abc
```

Resume a session and send the next prompt immediately:

```bash
glue --resume 1740654600000-abc "continue fixing the auth flow"
```

Or use the runtime `/resume` slash command to pick from a list once you're inside a session.

Continue your most recent conversation without the picker:

```bash
glue --continue
```

::: info
CLI flags take the highest precedence and override any values set in config files or environment variables. See the [Configuration](./configuration) guide for the full precedence order.
:::

## Next Steps

Now that you have run your first session, learn how to customize Glue for your workflow in the [Configuration](./configuration) guide.

## See also

- [Installation](./installation) -- prerequisites and install steps
- [Configuration](./configuration) -- config files, environment variables, and precedence
- [GlueConfig](/api/config/glue-config) -- programmatic configuration API
