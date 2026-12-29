#!/usr/bin/env bash
# Visual preview of 3 restrained, native-CLI layouts for `glue catalog show`.
# Prints cleanly to normal scrollback (no fake TUI chrome, no star/emoji spam).
#
# Usage:
#   ./docs/prototypes/catalog-show-preview.sh          # prints A, B, C cleanly
#   ./docs/prototypes/catalog-show-preview.sh a|b|c    # prints one layout only

set -euo pipefail

RST=$'\033[0m'
BOLD=$'\033[1m'
DIM=$'\033[2m'
YELLOW=$'\033[38;2;250;204;21m'   # Glue brand dot only
GREEN=$'\033[38;2;74;222;128m'
GRAY=$'\033[38;2;140;140;152m'
MUTED=$'\033[38;2;92;92;104m'
LINE=$'\033[38;2;48;48;56m'
WHITE=$'\033[38;2;236;236;240m'

DOT="${YELLOW}●${RST}"

rule() {
  local w="${1:-78}"
  printf '%s' "$LINE"
  printf '─%.0s' $(seq 1 "$w")
  printf '%s\n' "$RST"
}

heading() {
  echo
  printf '%s%s%s  %s%s%s\n' "${BOLD}${WHITE}" "$1" "$RST" "$MUTED" "$2" "$RST"
  rule 78
  echo
}

# ─────────────────────────────────────────────────────────────────────────────
# LAYOUT A — Global-Aligned Minimal (Direct upgrade of current `catalog show`)
# Same quiet voice as `glue doctor`, single global alignment across providers,
# right-aligned context window, zero repeated capability clutter.
# ─────────────────────────────────────────────────────────────────────────────
render_a() {
  heading "A. Global-Aligned Minimal" "same quiet Glue voice, fixed vertical alignment across every provider"

  printf '%s %sGlue Catalog%s  %sv1 · 2026-12-29%s\n' "$DOT" "${BOLD}${WHITE}" "$RST" "$MUTED" "$RST"
  echo
  printf '  %s%-8s%s %s\n' "$MUTED" "default" "$RST" "anthropic/claude-sonnet-5-6"
  printf '  %s%-8s%s %s\n' "$MUTED" "small"   "$RST" "openai/gpt-6-luna"
  printf '  %s%-8s%s %s\n' "$MUTED" "local"   "$RST" "ollama/qwen3.8:27b"

  _a_prov() {
    local id="$1" name="$2" status="$3"
    echo
    printf '%s%-13s%s %s%-20s%s %s\n' "${BOLD}${WHITE}" "$id" "$RST" "$GRAY" "$name" "$RST" "$status"
  }
  _a_row() {
    local id="$1" ctx="$2" name="$3" tag="$4"
    printf '  %-24s  %s%5s%s  %s%-22s%s  %s\n' \
      "$id" "$MUTED" "$ctx" "$RST" "$GRAY" "$name" "$RST" "$tag"
  }

  _a_prov "anthropic"   "Anthropic"        "${GREEN}connected${RST}"
  _a_row  "claude-sonnet-5-6"      "1M"    "Claude Sonnet 5.6"     "${GREEN}default${RST}  ${GRAY}recommended${RST}"
  _a_row  "claude-opus-5-6"        "1M"    "Claude Opus 5.6"       "${GRAY}recommended${RST}"
  _a_row  "claude-fable-5-2"       "1M"    "Claude Fable 5.2"      ""
  _a_row  "claude-haiku-5-5"       "1M"    "Claude Haiku 5.5"      ""

  _a_prov "openai"      "OpenAI"           "${MUTED}OPENAI_API_KEY${RST}"
  _a_row  "gpt-6.2-sol"            "1.05M" "GPT-6.2 Sol"           "${GREEN}default${RST}  ${GRAY}recommended${RST}"
  _a_row  "gpt-6-luna"             "1.05M" "GPT-6 Luna"            "${GRAY}recommended${RST}"
  _a_row  "gpt-6.3-astra"          "1.05M" "GPT-6.3 Astra"         ""
  _a_row  "gpt-6.1-terra"          "1.05M" "GPT-6.1 Terra"         ""

  _a_prov "gemini"      "Google Gemini"    "${MUTED}GEMINI_API_KEY${RST}"
  _a_row  "gemini-helium"          "1M"    "Gemini Helium"         "${GREEN}default${RST}  ${GRAY}recommended${RST}"
  _a_row  "gemini-4-neon"          "1M"    "Gemini 4 Neon"         "${GRAY}recommended${RST}"
  _a_row  "gemini-4-carbon"        "1M"    "Gemini 4 Carbon"       ""
  _a_row  "gemini-3.5-flash-lite"  "1M"    "Gemini 3.5 Flash-Lite" ""

  _a_prov "opencode-go" "OpenCode Go"      "${MUTED}OPENCODE_API_KEY${RST}"
  _a_row  "deepseek-v4.1-flash"    "1M"    "DeepSeek V4.1 Flash"   "${GREEN}default${RST}  ${GRAY}recommended${RST}"
  _a_row  "kimi-k3.2-flash"        "1M"    "Kimi K3.2 Flash"       ""
  _a_row  "glm-5.3"                "1M"    "GLM-5.3"               ""
  _a_row  "deepseek-v4-pro"        "1M"    "DeepSeek V4 Pro"       ""

  _a_prov "malm"        "Malm (M2 Max)"    "${GREEN}local${RST}"
  _a_row  "qwen4-35b-a3b"          "64K"   "Qwen4 35B-A3B"         "${GREEN}default${RST}  ${GRAY}recommended${RST}"

  _a_prov "ollama"      "Ollama"           "${GREEN}local${RST}"
  _a_row  "qwen3.8:27b"            "256K"  "Qwen3.8 27B"           "${GREEN}default${RST}  ${GRAY}recommended${RST}"
  _a_row  "qwen4:35b-a3b"          "1M"    "Qwen4 35B-A3B (MoE)"   "${GRAY}recommended${RST}"
  _a_row  "gemma4:26b"             "256K"  "Gemma 4 26B (MoE)"     ""
  _a_row  "devstral-small-2:24b"   "384K"  "Devstral Small 2 24B"  ""
  _a_row  "mistral-5-nano:95b-a7b" "1M"    "Mistral 5 Nano 95B"    ""
  _a_row  "gemma4:e4b"             "128K"  "Gemma 4 E4B"           ""
  echo
}

# ─────────────────────────────────────────────────────────────────────────────
# LAYOUT B — Structured Table (gh / docker / stripe CLI discipline)
# Single clean column header with hairline rule; drops redundant display names
# where the ID already says it, showing context, max out, reasoning, and tier.
# ─────────────────────────────────────────────────────────────────────────────
render_b() {
  heading "B. Structured CLI Table" "gh/docker-style single header, numeric columns, zero redundant prose"

  printf '%s %sGlue Catalog%s  %sv1 · 2026-12-29 · 11 providers · 45 models%s\n' \
    "$DOT" "${BOLD}${WHITE}" "$RST" "$MUTED" "$RST"
  echo
  printf '  %s%-25s  %6s  %5s  %-11s  %-8s  %s%s\n' \
    "$MUTED" "MODEL" "CTX" "OUT" "REASONING" "TIER" "FLAGS" "$RST"
  printf '  ' && rule 76

  _b_prov() {
    local id="$1" auth="$2"
    echo
    printf '  %s%s%s  %s\n' "${BOLD}${WHITE}" "$id" "$RST" "$auth"
  }
  _b_row() {
    local id="$1" ctx="$2" out="$3" reas="$4" tier="$5" flags="$6"
    printf '  %-25s  %s%6s%s  %s%5s%s  %s%-11s%s  %s%-8s%s  %s\n' \
      "$id" "$WHITE" "$ctx" "$RST" "$MUTED" "$out" "$RST" "$GRAY" "$reas" "$RST" "$MUTED" "$tier" "$RST" "$flags"
  }

  _b_prov "anthropic"   "${GREEN}connected${RST}"
  _b_row  "claude-sonnet-5-6"      "1M"    "128K" "low..max"  "medium"  "${GREEN}default${RST}  ${GRAY}rec${RST}"
  _b_row  "claude-opus-5-6"        "1M"    "128K" "low..max"  "premium" "${GRAY}rec${RST}"
  _b_row  "claude-fable-5-2"       "1M"    "128K" "low..max"  "premium" ""
  _b_row  "claude-haiku-5-5"       "1M"    "128K" "off..max"  "low"     ""

  _b_prov "openai"      "${MUTED}OPENAI_API_KEY${RST}"
  _b_row  "gpt-6.2-sol"            "1.05M" "128K" "low..max"  "medium"  "${GREEN}default${RST}  ${GRAY}rec${RST}"
  _b_row  "gpt-6-luna"             "1.05M" "128K" "off..max"  "low"     "${GRAY}rec · small${RST}"
  _b_row  "gpt-6.3-astra"          "1.05M" "128K" "low..max"  "premium" ""
  _b_row  "gpt-6.1-terra"          "1.05M" "128K" "off..max"  "medium"  ""

  _b_prov "gemini"      "${MUTED}GEMINI_API_KEY${RST}"
  _b_row  "gemini-helium"          "1M"    "64K"  "min..xhigh" "medium" "${GREEN}default${RST}  ${GRAY}rec${RST}"
  _b_row  "gemini-4-neon"          "1M"    "64K"  "low..xhigh" "high"   "${GRAY}rec${RST}"
  _b_row  "gemini-4-carbon"        "1M"    "64K"  "low..high"  "high"   ""
  _b_row  "gemini-3.5-flash-lite"  "1M"    "64K"  "min..high"  "low"    ""

  _b_prov "opencode-go" "${MUTED}OPENCODE_API_KEY${RST}"
  _b_row  "deepseek-v4.1-flash"    "1M"    "128K" "low/hi/max" "sub"    "${GREEN}default${RST}  ${GRAY}rec${RST}"
  _b_row  "kimi-k3.2-flash"        "1M"    "128K" "low/hi/max" "sub"    ""
  _b_row  "glm-5.3"                "1M"    "128K" "low/hi/max" "sub"    ""
  _b_row  "deepseek-v4-pro"        "1M"    "128K" "high/max"   "sub"    ""

  _b_prov "malm"        "${GREEN}local${RST}"
  _b_row  "qwen4-35b-a3b"          "64K"   "8K"   "off..max"   "local"  "${GREEN}default${RST}  ${GRAY}rec${RST}"

  _b_prov "ollama"      "${GREEN}local${RST}"
  _b_row  "qwen3.8:27b"            "256K"  "—"    "off..high"  "local"  "${GREEN}default${RST}  ${GRAY}rec · local${RST}"
  _b_row  "qwen4:35b-a3b"          "1M"    "—"    "off..xhigh" "local"  "${GRAY}rec${RST}"
  _b_row  "gemma4:26b"             "256K"  "—"    "off/auto"   "local"  ""
  _b_row  "devstral-small-2:24b"   "384K"  "—"    "—"          "local"  ""
  echo
}

# ─────────────────────────────────────────────────────────────────────────────
# LAYOUT C — Flat Copy-Pasteable Refs (ollama list / kubectl style)
# Every row starts with the exact `provider/model` string ready for `glue -m`.
# ─────────────────────────────────────────────────────────────────────────────
render_c() {
  heading "C. Flat Copy-Pasteable Refs" "exact 'provider/model' refs ready for 'glue -m <ref>' or grep"

  printf '%s %sGlue Catalog%s  %sv1 · 2026-12-29%s\n' "$DOT" "${BOLD}${WHITE}" "$RST" "$MUTED" "$RST"
  echo
  printf '  %s%-37s  %6s  %-10s  %-10s  %s%s\n' \
    "$MUTED" "MODEL" "CTX" "REASONING" "AUTH" "ROLE" "$RST"
  printf '  ' && rule 76

  _c_row() {
    local prov="$1" mod="$2" ctx="$3" reas="$4" auth="$5" role="$6"
    local ref="${prov}/${mod}"
    local pad=$(( 37 - ${#ref} ))
    (( pad < 1 )) && pad=1
    printf '  %s%s/%s%s%s%*s  %s%6s%s  %s%-10s%s  %s  %s\n' \
      "$GRAY" "$prov" "$RST" "$WHITE" "$mod" "$pad" "" \
      "$WHITE" "$ctx" "$RST" "$MUTED" "$reas" "$RST" "$auth" "$role"
  }

  _c_row "anthropic"   "claude-sonnet-5-6"      "1M"    "low..max"   "${GREEN}ready     ${RST}" "${GREEN}default${RST}  ${GRAY}rec${RST}"
  _c_row "anthropic"   "claude-opus-5-6"        "1M"    "low..max"   "${GREEN}ready     ${RST}" "${GRAY}rec${RST}"
  _c_row "anthropic"   "claude-fable-5-2"       "1M"    "low..max"   "${GREEN}ready     ${RST}" ""
  _c_row "anthropic"   "claude-haiku-5-5"       "1M"    "off..max"   "${GREEN}ready     ${RST}" ""
  echo
  _c_row "openai"      "gpt-6.2-sol"            "1.05M" "low..max"   "${MUTED}api key   ${RST}" "${GREEN}default${RST}  ${GRAY}rec${RST}"
  _c_row "openai"      "gpt-6-luna"             "1.05M" "off..max"   "${MUTED}api key   ${RST}" "${GRAY}rec · small${RST}"
  _c_row "openai"      "gpt-6.3-astra"          "1.05M" "low..max"   "${MUTED}api key   ${RST}" ""
  _c_row "openai"      "gpt-6.1-terra"          "1.05M" "off..max"   "${MUTED}api key   ${RST}" ""
  echo
  _c_row "gemini"      "gemini-helium"          "1M"    "min..xhigh" "${MUTED}api key   ${RST}" "${GREEN}default${RST}  ${GRAY}rec${RST}"
  _c_row "gemini"      "gemini-4-neon"          "1M"    "low..xhigh" "${MUTED}api key   ${RST}" "${GRAY}rec${RST}"
  _c_row "gemini"      "gemini-4-carbon"        "1M"    "low..high"  "${MUTED}api key   ${RST}" ""
  _c_row "gemini"      "gemini-3.5-flash-lite"  "1M"    "min..high"  "${MUTED}api key   ${RST}" ""
  echo
  _c_row "opencode-go" "deepseek-v4.1-flash"    "1M"    "low/hi/max" "${MUTED}api key   ${RST}" "${GREEN}default${RST}  ${GRAY}rec${RST}"
  _c_row "opencode-go" "kimi-k3.2-flash"        "1M"    "low/hi/max" "${MUTED}api key   ${RST}" ""
  _c_row "opencode-go" "glm-5.3"                "1M"    "low/hi/max" "${MUTED}api key   ${RST}" ""
  _c_row "opencode-go" "deepseek-v4-pro"        "1M"    "high/max"   "${MUTED}api key   ${RST}" ""
  echo
  _c_row "malm"        "qwen4-35b-a3b"          "64K"   "off..max"   "${GREEN}local     ${RST}" "${GREEN}default${RST}  ${GRAY}rec${RST}"
  _c_row "ollama"      "qwen3.8:27b"            "256K"  "off..high"  "${GREEN}local     ${RST}" "${GREEN}local${RST}    ${GRAY}rec${RST}"
  _c_row "ollama"      "qwen4:35b-a3b"          "1M"    "off..xhigh" "${GREEN}local     ${RST}" "${GRAY}rec${RST}"
  _c_row "ollama"      "gemma4:26b"             "256K"  "off/auto"   "${GREEN}local     ${RST}" ""
  echo
}

case "${1:-all}" in
  a|A|1) render_a ;;
  b|B|2) render_b ;;
  c|C|3) render_c ;;
  all|*) render_a; render_b; render_c ;;
esac
