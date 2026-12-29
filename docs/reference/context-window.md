# Context Window Management & Compaction

Glue manages long multi-turn sessions using a **cache-preserving, durable checkpoint** architecture across cloud prompt-cached APIs (Anthropic, OpenAI, Gemini) and local single-slot KV-cached engines (Malm, Ollama).

**Research & design rationale:** [2026-12-29-context-compaction-research-and-design.md](../plans/2026-12-29-context-compaction-research-and-design.md)  
**Source:** `packages/glue_core/lib/src/context_config.dart`, `packages/glue_strategies/lib/src/llm/overflow_classifier.dart`, `packages/glue_harness/lib/src/context/`, `cli/lib/src/commands/slash/compact.dart`

---

## How it works

1. **Strictly append-only prefix between compactions:** Glue never mutates earlier tool outputs retroactively (which would bust Anthropic/OpenAI prompt caches and force full cold prefills on local KV-cached engines). Instead, oversized tool outputs are bounded **once at execution time** (`ToolOutputSpiller`) before entering history, with the full raw output spilled to `<sessionDir>/tool-outputs/<callId>.txt` and a head+tail preview pointing to that file (`skill` tool outputs are permanently exempt).
2. **Hybrid anchor + trailing-delta token accounting (`ContextEstimator`):** Anchors on authoritative provider-reported occupancy (`inputTokens + cacheReadTokens + cacheCreationTokens + outputTokens + reasoningTokens`) and adds `ceil(chars / 4)` + media estimates (`1,500` tokens/image) only for messages appended after the anchor. Invalidated cleanly on compaction, `/clear`, or `/model` switch.
3. **Proactive auto-compaction & cache-safe in-place summarization:** When estimated occupancy reaches `contextWindow - reserveTokens`:
   - **Attempt 1 (cache-safe in-place):** Appends the structured compaction prompt directly onto the warm active prefix (same active model, system prompt, tools, and conversation) — reusing warm cloud prompt caches and local KV prefixes.
   - **Attempt 2 (flattened progressive-shrink fallback):** If the warm prefix exceeds summarizer headroom, reactive overflow occurred, `context.compaction_model` is overridden, or Attempt 1 emitted tool calls, Glue degrades a standalone `<conversation>` transcript across 4 levels (`full → outputsClipped → outputsRemoved → userAndAssistantOnly`) and up to 4 shrink factors (`1.0 → 0.85 → 0.65 → 0.45`).
4. **Anchored iterative summary + deterministic artifact ledger (`ArtifactLedger`):**
   - Consolidates any prior checkpoint incrementally across 6 structured Markdown sections (`Objective`, `Constraints & Preferences`, `Progress`, `Key Decisions`, `Next Steps`, `Critical Context`) with a prompt-injection guard and 1 structure-validation retry nudge.
   - Deterministically extracts file paths from read/write/edit tool calls and activated skills, appending `<read-files>`, `<modified-files>`, `<active-skills>`, and `<transcript-path>` (pointing to `conversation.jsonl` for recoverable lookup).
5. **Token-budgeted cut point + split-turn safety (`CompactionCutPoint`):** Walks backwards up to `keepRecentTokens`, cutting only at valid `user` or `assistant` boundaries (never `toolResult`), so even single-user 40-tool-call coding loops compact cleanly without orphaning tool pairs or producing consecutive user roles. Reasoning artifacts are stripped across the compaction seam.
6. **Durable persistence & safety guards:**
   - Persisted as an append-only `type: "compaction"` event in `conversation.jsonl`. Raw conversation history stays intact for scrollback, `/history`, `/share`, and `/usage`; `/resume` and `/fork` restore the latest checkpoint automatically.
   - Aborts non-forced compaction if the summary did not shrink context; bounds reactive `OverflowClassifier` compact-and-retry to 1 attempt per turn; halts auto-compaction via a thrashing circuit breaker after 2 consecutive compactions that stay ≥90% of `compactAt`.

---

## Budget defaults

| Window | Default `reserve_tokens` | Auto-compact trigger (`compactAt`) | Default `keep_recent_tokens` |
|---|---:|---:|---:|
| **64K** (`65,536`, e.g. local MoE) | `16,000` | `49,536` (~75.6%) | `16,384` |
| **128K** (`128,000`, e.g. Groq / compact local) | `19,200` (15%) | `108,800` (85%) | `20,000` |
| **200K** (`200,000`) | `30,000` (15%) | `170,000` (85%) | `20,000` |
| **1M** (`1,000,000`, e.g. Claude 5.x / GPT-6.x / Gemini 4) | `150,000` (15%) | `850,000` (85%) | `20,000` |
| **8K** (`8,192`, small local) | `2,730` | `5,462` (66.7%) | `2,048` |

---

## Configuration

All knobs are optional in `~/.glue/config.yaml` (`GLUE_AUTO_COMPACT`, `GLUE_LAZY_TOOLS`, and `GLUE_SKILL_PROMPT_MODE` override their matching keys):

```yaml
context:
  auto_compact: true
  reserve_tokens: 16000          # omit for automatic scaling
  keep_recent_tokens: 20000      # omit for automatic scaling
  compaction_model: null         # omit for cache-safe in-place active model
  tool_output_max_chars: 40000   # execution-time spill-to-disk char cap (0 disables)
  tool_output_max_lines: 1500    # execution-time spill-to-disk line cap (0 disables)
  lazy_tools: auto               # auto | always | never (routes MCP + heavy web tools via tool_search/call_tool)
  skill_prompt_mode: auto        # auto | compact | full
  compact_skill_threshold: 12    # switch to compact name-only skill index above this count
```

---

## Live inspection & manual compaction

- `/context` — displays live context-window occupancy segmented by System, Guidance, Skills, Tools, and Chat, plus tokens saved by compact skill indexing and deferred tool lookup (also surfaced in the `glue web` Context & Stats panel).
- `/compact [optional focus instructions]` — forces compaction immediately (when idle), persists the checkpoint to `conversation.jsonl`, records compaction token usage under role `compaction`, resets the thrashing breaker, and prints the token reduction and tracked file count.
- `/rewind [checkpoint]` — restores workspace files modified during earlier turns via `TurnCheckpointTracker`.
