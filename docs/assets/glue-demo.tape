# Reproducible VHS showcase tape for Glue TUI.
# Run with `GLUE_HOME`, `GLUE_DEMO_HOME`, and `GLUE_DEMO_CWD` set.
Output "/private/tmp/glue-showcase/glue-tui-demo.mp4"

Set Shell "bash"
Set Width 1440
Set Height 860
Set FontSize 17
Set FontFamily "JetBrains Mono"
Set Padding 18
Set Framerate 12
Set Theme {"name": "Glue Obsidian", "background": "#09090b", "foreground": "#ececf0", "cursor": "#facc15", "selection": "#27272a", "black": "#18181b", "red": "#f87171", "green": "#4ade80", "yellow": "#facc15", "blue": "#60a5fa", "magenta": "#c084fc", "cyan": "#22d3ee", "white": "#e4e4e7", "brightBlack": "#71717a", "brightRed": "#fca5a5", "brightGreen": "#86efac", "brightYellow": "#fde047", "brightBlue": "#93c5fd", "brightMagenta": "#d8b4fe", "brightCyan": "#67e8f9", "brightWhite": "#fafafa"}

Env GLUE_TITLE_GENERATION_ENABLED "false"
Env ANTHROPIC_API_KEY ""
Env OPENAI_API_KEY ""

Hide
Type@1ms `cd "${GLUE_DEMO_CWD:-/private/tmp/glue-showcase/home/slugify}" && HOME="${GLUE_DEMO_HOME:-/private/tmp/glue-showcase/home}" GLUE_HOME="${GLUE_HOME:-/private/tmp/glue-showcase/glue-home}" glue`
Enter
Sleep 1.8s
Show

Sleep 0.5s

# 1. Prompt with @image (pins image attachment strip above prompt before send)
Type@26ms "Fix the edge-hyphen bug in @assets/bug-report.png and run tests"
Sleep 1.4s
Enter

# Wait for live streaming thinking + read_file + edit_file (inline diff) + bash + reply
Sleep 3.6s
Screenshot "docs/assets/glue-tui-chat.png"
Sleep 1.2s

# 2. Floating slash-command palette (zero transcript shift)
Type@90ms "/"
Sleep 0.8s
Down
Sleep 0.35s
Down
Sleep 0.35s
Screenshot "docs/assets/glue-tui-slash.png"
Sleep 0.6s
Escape
Ctrl+U
Sleep 0.3s

# 3. Live /context breakdown & token headroom
Type@45ms "/context"
Sleep 0.25s
Escape
Sleep 0.1s
Enter
Sleep 1.9s

# 4. Bottom floating obsidian /skills sheet
Type@45ms "/skills"
Sleep 0.25s
Escape
Sleep 0.1s
Enter
Sleep 0.7s
Down
Sleep 0.6s
Screenshot "docs/assets/glue-tui-skills.png"
Sleep 0.8s
Escape
Sleep 0.4s

# 5. Pre-turn file-edit checkpoint picker (/rewind)
Type@45ms "/rewind"
Sleep 0.25s
Escape
Sleep 0.1s
Enter
Sleep 1.7s
Escape
Sleep 0.7s
