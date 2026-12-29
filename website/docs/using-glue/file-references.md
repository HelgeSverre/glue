# File References

Type `@` in your message to open a fuzzy file picker. Text files are expanded inline into your prompt wrapped in fenced code blocks with syntax highlighting, and image files are attached as multimodal vision inputs.

## Usage

```bash
# Fuzzy search across the project
❯ Refactor @auth_middleware     # opens autocomplete

# Browse a specific directory
❯ Review @lib/src/routes/       # lists files in that dir

# Paths with spaces
❯ Check @"my project/config.yaml"

# Attach an image for vision-capable models
❯ What is misaligned in @screenshots/header.png
```

## How It Works

- **Fuzzy matching** — exact matches rank first, then prefix matches, then substrings.
- **Directory browsing** — type `@dir/` to list contents of a directory.
- **Language detection** — text files get syntax tags based on extension (`.dart`, `.ts`, `.py`, `.rs`, etc.).
- **Smart expansion** — text content is wrapped in fenced code blocks, backtick-aware.

## Multimodal Image Attachments (`@image`)

Referencing a supported raster image (`.png`, `.jpg`, `.jpeg`, `.webp`, `.gif`, up to **10 MB**) attaches the image as a multimodal `ImagePart` instead of trying to inline binary bytes as text:

- **Live prompt strip:** Valid `@image` references (along with clipboard images from `/paste` or OSC 5522 terminal pastes) are pinned directly above the composer in the attachment strip, with inline Kitty placeholder previews on supporting terminals.
- **Prompt & persistence:** On submit, each `@image` token becomes a concise `[attached image: <path>]` marker in text while the binary payload is sent to the model and saved once under `~/.glue/sessions/<id>/attachments/<sha256>.<ext>`.
- **Managing pending images:** Press `Escape` while idle to pop the last clipboard-attached image, or run `/paste clear` to drop all pending clipboard images.

## Limits

| Limit                             | Value                                           |
| --------------------------------- | ----------------------------------------------- |
| Max text file size for expansion  | 100 KB                                          |
| Max image attachment size         | 10 MB (`.png`, `.jpg`, `.jpeg`, `.webp`, `.gif`)|
| Max tree entries in autocomplete  | 2,000                                           |
| Max directory depth scanned       | 4 levels below root (5 levels total)            |
| Autocomplete cache TTL            | 2 seconds                                       |

::: warning
Text files larger than 100 KB and images larger than 10 MB are skipped during expansion with an inline `[too large]` marker. For large text files, ask the agent to inspect specific slices with `read_file` (`start_line`/`end_line`).
:::

## See also

- [Interactive Mode](./interactive-mode.md) — `/paste` clipboard images and attachment strip
- [FileExpander](/api/input/file-expander)
