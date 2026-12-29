<!-- Generated from cli/lib/src/ui/theme_tokens.dart. Do not edit by hand. -->
<!-- Re-run: `just website::generate-reference` (or `dart run tool/generate_site_reference.dart` in cli/) -->

## Terminal design tokens

The TUI ships two theme modes: **minimal** (the default; quiet,
low-contrast) and **highContrast** (for environments where
default ANSI contrast is insufficient). Both modes share the
same token surface; only the ANSI chain differs.

> Tokens are ANSI styling chains — read them as calls on a
> `styled` builder. For example, `bold.yellow` means the text
> is rendered bold and foreground-yellow.

### Brand dot

The brand dot is `●` (U+25CF). It prefixes section headings,
selected list items, and prompt rows.

### Token styling

| Token           | Minimal                       | High contrast                  | Description                                      |
| --------------- | ----------------------------- | ------------------------------ | ------------------------------------------------ |
| `textPrimary`   | `fg256(252)`                  | `brightWhite`                  | Main transcript text.                            |
| `textSecondary` | `fg256(245)`                  | `fg256(252)`                   | Supporting text (timestamps, inline meta).       |
| `textMuted`     | `fg256(240)`                  | `fg256(245)`                   | De-emphasised, dim, or placeholder copy.         |
| `accent`        | `bold.yellow`                 | `bold.brightYellow`            | Brand accent — prompts, highlights, active chip. |
| `accentSubtle`  | `yellow`                      | `yellow`                       | Quieter accent — borders, focused backgrounds.   |
| `surfaceBorder` | `fg256(238)`                  | `fg256(245)`                   | Panel and divider lines.                         |
| `surfaceMuted`  | `bg256(234).fg256(252)`       | `bg256(234).brightWhite`       | Subtle panel fill.                               |
| `focus`         | `underline`                   | `bold.underline`               | Focus indicator.                                 |
| `selection`     | `bg256(237).bold.brightWhite` | `bg256(237).bold.brightYellow` | Selected text / row.                             |
| `info`          | `fg256(248)`                  | `brightWhite`                  | Informational messages.                          |
| `success`       | `fg256(78)`                   | `brightGreen`                  | Successful tool calls, passing tests.            |
| `warning`       | `fg256(214)`                  | `brightYellow`                 | Non-fatal warnings.                              |
| `danger`        | `fg256(203)`                  | `brightRed`                    | Errors and destructive prompts.                  |

### Tones

`GlueTone` maps each semantic role to one of the tokens above,
so components pick a tone without hardcoding a style.

| Tone      | Backing token | Description            |
| --------- | ------------- | ---------------------- |
| `accent`  | `accent`      | Brand accent.          |
| `info`    | `info`        | Informational.         |
| `success` | `success`     | Success, complete, OK. |
| `warning` | `warning`     | Non-fatal warning.     |
| `danger`  | `danger`      | Error, destructive.    |
| `muted`   | `textMuted`   | De-emphasised.         |
