# Skills

Skills are reusable prompt templates following the [Agent Skills](https://agentskills.io) format that guide the agent through specific workflows. They let you codify repeatable processes — code reviews, migrations, scaffolding — so the agent follows a consistent approach every time.

## Discovery Roots & Precedence

Glue discovers skills across **8 roots** in first-seen-wins precedence order (earlier roots shadow later ones with the same skill name, and symlinked directories across `.agents/skills` and `.claude/skills` are deduplicated automatically):

| Priority | Source label     | Location                                                                     |
| -------- | ---------------- | ---------------------------------------------------------------------------- |
| 1        | `project`        | `.glue/skills/`                                                              |
| 2        | `project-agents` | `.agents/skills/`                                                            |
| 3        | `project-claude` | `.claude/skills/`                                                            |
| 4        | `custom`         | Extra directories from `skills.paths` in `config.yaml` and `GLUE_SKILLS_PATHS` |
| 5        | `global`         | `~/.glue/skills/`                                                            |
| 6        | `user-agents`    | `~/.agents/skills/`                                                          |
| 7        | `user-claude`    | `~/.claude/skills/`                                                          |
| 8        | `bundled`        | Bundled CLI skills (`GLUE_BUNDLED_SKILLS_DIR` or the CLI package's `skills/`) |

## Skill Structure & Resources

Each skill is a directory containing a `SKILL.md` file with YAML frontmatter and markdown instructions, plus optional resource subdirectories:

```text
.glue/skills/
  my-skill/
    SKILL.md
    scripts/       # executable helpers or templates
    references/    # supplementary documentation
    assets/        # static files referenced by the skill
```

Glue automatically discovers files under `scripts/`, `references/`, and `assets/` (up to 100 files per skill). When a skill is activated, Glue lists its discovered resources and notes that relative paths resolve from the skill directory.

## `SKILL.md` Format

`SKILL.md` uses YAML frontmatter for metadata followed by markdown instructions:

```markdown
---
name: my-skill
description: Describe what this skill does and when to trigger it
argument-hint: "<target-module>"
disable-model-invocation: false
allowed-tools: read_file grep glob
license: MIT
compatibility: Requires git
metadata:
  owner: platform
---

Instructions for the agent when this skill is activated...
```

Supported frontmatter fields:

- `name` — skill identifier (defaults to directory name with a warning if omitted; lowercase alphanumeric with single hyphens recommended)
- `description` — required summary used by the model and keyword search to match tasks
- `argument-hint` — optional usage hint displayed in skill listings and search results
- `disable-model-invocation` — when `true`, hides the skill from the model's prompt index while keeping it manually invocable via `/skills`
- `allowed-tools` — optional space/comma-separated string or YAML list of tools expected by the skill
- `license`, `compatibility`, `metadata` — optional metadata (scalar ecosystem extension fields such as `version` or `author` are also preserved leniently)

## Prompt Indexing (`skill_prompt_mode`)

To keep Turn-1 prompt size low when many skills are installed, Glue supports a tiered compact skill index configured under `context:` in `~/.glue/config.yaml`:

```yaml
context:
  skill_prompt_mode: auto       # auto | compact | full
  compact_skill_threshold: 12   # switch to compact index when > N visible skills
```

- **`auto` (default):** Inlines full `<available_skills>` XML when there are `≤ 12` visible skills, and automatically switches to a compact tiered index (1-line project summaries + dense global name list) above the threshold so the agent can look up details on demand with `skill(query: ...)`.
- **`compact`:** Always emit the compact tiered index.
- **`full`:** Always emit full `<available_skills>` XML for every visible skill.

## Using Skills

- **Interactive TUI (`/skills`):**
  - `/skills` opens a bottom floating obsidian sheet with live search, a detail pane (`Args`, `Tools`, `Resources`, `License`, `Metadata`), and an inline cause-grouped diagnostics toggle (`Tab` / `Ctrl+D`).
  - `/skills <name>` activates a skill directly into the conversation.
  - `/skills diagnostics` (alias `/skills diag`) prints grouped discovery warnings and errors.
- **Agent tool (`skill`):** The agent can call `skill()` to list skills, `skill(query: "<keywords>", limit: 8)` to search across names, descriptions, argument hints, allowed tools, and metadata, or `skill(name: "<skill-name>")` to activate a skill.
- **Web UI (`/skills` modal):** In [`glue web`](../using-glue/web-ui.md), open the Skills dialog (or type `/skills [name|diagnostics]`) to browse, filter, activate skills, and view cause-grouped diagnostics.

::: tip
Start with project skills in `.glue/skills/` (or `.agents/skills/`) for repo-specific workflows. Move them to `~/.glue/skills/` once they prove useful across multiple projects.
:::

## See also

- [SkillRegistry](/api/skills/skill-registry)
- [SkillParser](/api/skills/skill-parser)
- [SkillTool](/api/skills/skill-tool)
