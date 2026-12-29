#!/usr/bin/env bash
# Interactive terminal visual showcase of 3 improved `glue catalog show` layouts.
# Run directly in any 24-bit color terminal:
#   ./docs/prototypes/catalog-show-preview.sh          # interactive switcher
#   ./docs/prototypes/catalog-show-preview.sh 1        # print Option 1 only
#   ./docs/prototypes/catalog-show-preview.sh all      # print all 3 stacked

set -euo pipefail

# Exact Glue terminal design tokens
RST=$'\033[0m'
BOLD=$'\033[1m'
DIM=$'\033[2m'
YELLOW=$'\033[38;2;250;204;21m'   # Brand dot #facc15 (used sparingly)
AMBER=$'\033[38;2;234;179;8m'
GREEN=$'\033[38;2;34;197;94m'
GRAY=$'\033[38;2;130;130;142m'
MUTED=$'\033[38;2;85;85;96m'
LINE=$'\033[38;2;56;56;66m'
WHITE=$'\033[38;2;236;236;240m'
RED=$'\033[38;2;239;68;68m'
BG_PILL=$'\033[48;2;28;28;34m'

DOT="${YELLOW}●${RST}"
OK="${GREEN}✓${RST}"
REC="${YELLOW}★${RST}"
OFF="${MUTED}○${RST}"

rule() {
  local w="${1:-86}"
  printf '%s' "$LINE"
  printf '─%.0s' $(seq 1 "$w")
  printf '%s\n' "$RST"
}

section_banner() {
  local tag="$1"
  local title="$2"
  local desc="$3"
  echo
  printf '%s %s%s%s  %s%s%s\n' "${BG_PILL}${YELLOW} ${tag} ${RST}" "${BOLD}${WHITE}" "$title" "$RST" "$GRAY" "$desc" "$RST"
  rule 88
  echo
}

# ─────────────────────────────────────────────────────────────────────────────
# OPTION 1 — Global-Aligned Table with Subtle Provider Hairlines
# Single column grid shared across every provider: zero column zig-zagging.
# ─────────────────────────────────────────────────────────────────────────────
render_option_1() {
  section_banner "OPTION 1" "Global-Aligned Table" "Single vertical grid across all providers + context, capabilities, auth status"

  printf '%s %sGlue Catalog%s  %sv1 · updated 2026-12-29 · 10 providers · 45 models%s\n' \
    "$DOT" "${BOLD}${WHITE}" "$RST" "$GRAY" "$RST"
  echo
  printf '  %s%-8s%s %-30s  %s%-7s%s %-22s  %s%-7s%s %s\n' \
    "$MUTED" "default" "$RST" "${WHITE}anthropic/claude-sonnet-5-6${RST}" \
    "$MUTED" "small" "$RST" "${WHITE}openai/gpt-6-luna${RST}" \
    "$MUTED" "local" "$RST" "${WHITE}ollama/qwen3.8:27b${RST}"
  echo

  printf '  %s%-24s  %-24s  %6s  %-17s  %s%s\n' \
    "$MUTED" "MODEL" "NAME" "CTX" "CAPABILITIES" "FLAGS" "$RST"
  printf '  ' && rule 84

  _p1_hdr() {
    local id="$1" name="$2" status="$3"
    echo
    printf '  %s%-13s%s %s%-18s%s %s\n' "${BOLD}${WHITE}" "$id" "$RST" "$GRAY" "$name" "$RST" "$status"
  }
  _p1_row() {
    local id="$1" name="$2" ctx="$3" caps="$4" flags="$5"
    printf '  %-24s  %s%-24s%s  %s%6s%s  %s%-17s%s  %s\n' \
      "$id" "$GRAY" "$name" "$RST" "$WHITE" "$ctx" "$RST" "$MUTED" "$caps" "$RST" "$flags"
  }

  _p1_hdr "anthropic" "Anthropic" "${OK} ${GREEN}connected${RST}"
  _p1_row "claude-sonnet-5-6" "Claude Sonnet 5.6"   "1M"    "tools vision think" "${OK} ${GREEN}default${RST}  ${REC} ${AMBER}rec${RST}"
  _p1_row "claude-opus-5-6"   "Claude Opus 5.6"     "1M"    "tools vision think" "${REC} ${AMBER}rec${RST}"
  _p1_row "claude-fable-5-2"  "Claude Fable 5.2"    "1M"    "tools vision think" ""
  _p1_row "claude-haiku-5-5"  "Claude Haiku 5.5"    "1M"    "tools vision think" ""

  _p1_hdr "openai" "OpenAI" "${OFF} ${MUTED}\$OPENAI_API_KEY${RST}"
  _p1_row "gpt-6.2-sol"       "GPT-6.2 Sol"         "1.05M" "tools vision think" "${OK} ${GREEN}default${RST}  ${REC} ${AMBER}rec${RST}"
  _p1_row "gpt-6-luna"        "GPT-6 Luna"          "1.05M" "tools vision think" "${REC} ${AMBER}rec${RST}"
  _p1_row "gpt-6.3-astra"     "GPT-6.3 Astra"       "1.05M" "tools vision think" ""
  _p1_row "gpt-6.1-terra"     "GPT-6.1 Terra"       "1.05M" "tools vision think" ""

  _p1_hdr "gemini" "Google Gemini" "${OFF} ${MUTED}\$GEMINI_API_KEY${RST}"
  _p1_row "gemini-helium"     "Gemini Helium"       "1M"    "tools vision think" "${OK} ${GREEN}default${RST}  ${REC} ${AMBER}rec${RST}"
  _p1_row "gemini-4-neon"     "Gemini 4 Neon"       "1M"    "tools vision think" "${REC} ${AMBER}rec${RST}"
  _p1_row "gemini-4-carbon"   "Gemini 4 Carbon"     "1M"    "tools vision think" ""
  _p1_row "gemini-3.5-flash-lite" "Gemini 3.5 Flash-Lite" "1M" "tools vision think" ""

  _p1_hdr "opencode-go" "OpenCode Go" "${OFF} ${MUTED}\$OPENCODE_API_KEY${RST}"
  _p1_row "deepseek-v4.1-flash" "DeepSeek V4.1 Flash" "1M"  "tools vision think" "${OK} ${GREEN}default${RST}  ${REC} ${AMBER}rec${RST}"
  _p1_row "kimi-k3.2-flash"   "Kimi K3.2 Flash"     "1M"    "tools vision think" ""
  _p1_row "glm-5.3"           "GLM-5.3"             "1M"    "tools think"        ""
  _p1_row "deepseek-v4-pro"   "DeepSeek V4 Pro"     "1M"    "tools think"        ""

  _p1_hdr "malm" "Malm (Local M2 Max)" "${OK} ${GREEN}local${RST}  ${MUTED}override${RST}"
  _p1_row "qwen4-35b-a3b"     "Qwen4 35B-A3B"       "64K"   "tools vision think" "${OK} ${GREEN}default${RST}  ${REC} ${AMBER}rec${RST}"

  _p1_hdr "ollama" "Ollama" "${OK} ${GREEN}local${RST}"
  _p1_row "qwen3.8:27b"       "Qwen3.8 27B"         "256K"  "tools vision think" "${OK} ${GREEN}default${RST}  ${REC} ${AMBER}rec${RST}"
  _p1_row "qwen4:35b-a3b"     "Qwen4 35B-A3B (MoE)" "1M"    "tools vision think" "${REC} ${AMBER}rec${RST}"
  _p1_row "gemma4:26b"        "Gemma 4 26B (MoE)"   "256K"  "tools vision think" ""
  _p1_row "devstral-small-2:24b" "Devstral Small 2 24B" "384K" "tools vision"    ""
  _p1_row "mistral-5-nano:95b-a7b" "Mistral 5 Nano 95B" "1M" "tools think"       ""
  _p1_row "gemma4:e4b"        "Gemma 4 E4B"         "128K"  "tools vision think" ""

  _p1_hdr "groq" "Groq" "${OFF} ${MUTED}\$GROQ_API_KEY${RST}"
  _p1_row "gpt-oss-120b"      "GPT-OSS 120B"        "128K"  "tools think"        "${OK} ${GREEN}default${RST}  ${REC} ${AMBER}rec${RST}"
  _p1_row "qwen3.8-27b"       "Qwen3.8 27B"         "128K"  "tools vision think" ""
  _p1_row "gpt-oss-20b"       "GPT-OSS 20B"         "128K"  "tools think"        ""
  echo
}

# ─────────────────────────────────────────────────────────────────────────────
# OPTION 2 — Quiet TUI Roster (Ruled Sections + Left Indicator Gutter)
# Matches Glue TUI minimal theme: ultra-clean breathing room, minimal noise.
# ─────────────────────────────────────────────────────────────────────────────
render_option_2() {
  section_banner "OPTION 2" "Quiet TUI Roster" "Matches Glue TUI minimal theme — left marker gutter, ruled headers, zero clutter"

  printf '%s %sGlue Catalog%s\n' "$DOT" "${BOLD}${WHITE}" "$RST"
  printf '  %sversion 1  ·  updated 2026-12-29%s\n' "$MUTED" "$RST"
  echo
  printf '  %sdefault%s  %s\n' "$MUTED" "$RST" "anthropic/claude-sonnet-5-6"
  printf '  %ssmall  %s  %s\n' "$MUTED" "$RST" "openai/gpt-6-luna"
  printf '  %slocal  %s  %s\n' "$MUTED" "$RST" "ollama/qwen3.8:27b"

  _p2_hdr() {
    local id="$1" name="$2" auth="$3"
    local pad=$(( 52 - ${#id} - ${#name} ))
    (( pad < 2 )) && pad=2
    local dashes
    dashes=$(printf '─%.0s' $(seq 1 "$pad"))
    echo
    printf '  %s%s%s %s%s%s %s%s%s %s\n' \
      "${BOLD}${WHITE}" "$id" "$RST" "$GRAY" "$name" "$RST" "$LINE" "$dashes" "$RST" "$auth"
  }
  _p2_row() {
    local mark="$1" id="$2" ctx="$3" tier="$4" note="$5"
    printf '  %s %-24s  %s%5s%s  %s%-7s%s  %s%s%s\n' \
      "$mark" "$id" "$GRAY" "$ctx" "$RST" "$MUTED" "$tier" "$RST" "$GRAY" "$note" "$RST"
  }

  _p2_hdr "anthropic" "Anthropic" "${GREEN}connected${RST}"
  _p2_row "${OK}"  "claude-sonnet-5-6"      "1M"    "medium"  "Claude Sonnet 5.6  ${AMBER}★${RST}"
  _p2_row "${REC}" "claude-opus-5-6"        "1M"    "premium" "Claude Opus 5.6"
  _p2_row " "      "claude-fable-5-2"       "1M"    "premium" "Claude Fable 5.2"
  _p2_row " "      "claude-haiku-5-5"       "1M"    "low"     "Claude Haiku 5.5"

  _p2_hdr "openai" "OpenAI" "${MUTED}OPENAI_API_KEY${RST}"
  _p2_row "${OK}"  "gpt-6.2-sol"            "1.05M" "medium"  "GPT-6.2 Sol  ${AMBER}★${RST}"
  _p2_row "${REC}" "gpt-6-luna"             "1.05M" "low"     "GPT-6 Luna"
  _p2_row " "      "gpt-6.3-astra"          "1.05M" "premium" "GPT-6.3 Astra"
  _p2_row " "      "gpt-6.1-terra"          "1.05M" "medium"  "GPT-6.1 Terra"

  _p2_hdr "gemini" "Google Gemini" "${MUTED}GEMINI_API_KEY${RST}"
  _p2_row "${OK}"  "gemini-helium"          "1M"    "medium"  "Gemini Helium  ${AMBER}★${RST}"
  _p2_row "${REC}" "gemini-4-neon"          "1M"    "high"    "Gemini 4 Neon"
  _p2_row " "      "gemini-4-carbon"        "1M"    "high"    "Gemini 4 Carbon"
  _p2_row " "      "gemini-3.5-flash-lite"  "1M"    "low"     "Gemini 3.5 Flash-Lite"

  _p2_hdr "opencode-go" "OpenCode Go" "${MUTED}OPENCODE_API_KEY${RST}"
  _p2_row "${OK}"  "deepseek-v4.1-flash"    "1M"    "sub"     "DeepSeek V4.1 Flash  ${AMBER}★${RST}"
  _p2_row " "      "kimi-k3.2-flash"        "1M"    "sub"     "Kimi K3.2 Flash"
  _p2_row " "      "glm-5.3"                "1M"    "sub"     "GLM-5.3"
  _p2_row " "      "deepseek-v4-pro"        "1M"    "sub"     "DeepSeek V4 Pro"

  _p2_hdr "malm" "Malm (Local M2 Max)" "${GREEN}local${RST}"
  _p2_row "${OK}"  "qwen4-35b-a3b"          "64K"   "local"   "Qwen4 35B-A3B  ${AMBER}★${RST}"

  _p2_hdr "ollama" "Ollama" "${GREEN}local${RST}"
  _p2_row "${OK}"  "qwen3.8:27b"            "256K"  "local"   "Qwen3.8 27B  ${AMBER}★${RST}"
  _p2_row "${REC}" "qwen4:35b-a3b"          "1M"    "local"   "Qwen4 35B-A3B (MoE)"
  _p2_row " "      "gemma4:26b"             "256K"  "local"   "Gemma 4 26B (MoE)"
  _p2_row " "      "devstral-small-2:24b"   "384K"  "local"   "Devstral Small 2 24B"
  _p2_row " "      "mistral-5-nano:95b-a7b" "1M"    "local"   "Mistral 5 Nano 95B-A7B"
  _p2_row " "      "gemma4:e4b"             "128K"  "local"   "Gemma 4 E4B"

  echo
  printf '  %sLegend:%s  %s provider default   %s recommended   %s(use --all for disabled providers)%s\n' \
    "$MUTED" "$RST" "$OK" "$REC" "$MUTED" "$RST"
  echo
}

# ─────────────────────────────────────────────────────────────────────────────
# OPTION 3 — Flat Copy-Pasteable Matrix (provider/model first column)
# Great for wide terminals, grep, and copy-pasting directly into `glue -m ...`.
# ─────────────────────────────────────────────────────────────────────────────
render_option_3() {
  section_banner "OPTION 3" "Flat Copy-Pasteable Matrix" "Direct provider/model refs ready for 'glue -m <ref>' + dense telemetry"

  printf '%s %sGlue Catalog%s  %sv1 · 2026-12-29 · default: anthropic/claude-sonnet-5-6 · small: openai/gpt-6-luna%s\n' \
    "$DOT" "${BOLD}${WHITE}" "$RST" "$GRAY" "$RST"
  echo
  printf '  %s%-36s  %6s  %5s  %-13s  %-7s  %s%s\n' \
    "$MUTED" "MODEL REF" "CTX" "OUT" "REASONING" "COST" "STATUS" "$RST"
  printf '  ' && rule 86

  _p3_row() {
    local prov="$1" mod="$2" ctx="$3" out="$4" reas="$5" cost="$6" flags="$7"
    local ref="${prov}/${mod}"
    local pad=$(( 36 - ${#ref} ))
    (( pad < 1 )) && pad=1
    printf '  %s%s/%s%s%s%*s  %s%6s%s  %s%5s%s  %s%-13s%s  %s%-7s%s  %s\n' \
      "$GRAY" "$prov" "$RST" "${WHITE}" "$mod" "$pad" "" \
      "$WHITE" "$ctx" "$RST" "$MUTED" "$out" "$RST" "$GRAY" "$reas" "$RST" "$MUTED" "$cost" "$RST" "$flags"
  }

  _p3_row "anthropic"   "claude-sonnet-5-6"      "1M"    "128K" "low..max"     "medium"  "${OK} default  ${REC}"
  _p3_row "anthropic"   "claude-opus-5-6"        "1M"    "128K" "low..max"     "premium" "${REC}"
  _p3_row "anthropic"   "claude-fable-5-2"       "1M"    "128K" "low..max"     "premium" ""
  _p3_row "anthropic"   "claude-haiku-5-5"       "1M"    "128K" "off..max"     "low"     ""
  printf '  %s%s%s\n' "$LINE" "──────────────────────────────────────────────────────────────────────────────────────" "$RST"
  _p3_row "openai"      "gpt-6.2-sol"            "1.05M" "128K" "low..max"     "medium"  "${OK} default  ${REC}"
  _p3_row "openai"      "gpt-6-luna"             "1.05M" "128K" "off..max"     "low"     "${REC} small"
  _p3_row "openai"      "gpt-6.3-astra"          "1.05M" "128K" "low..max"     "premium" ""
  _p3_row "openai"      "gpt-6.1-terra"          "1.05M" "128K" "off..max"     "medium"  ""
  printf '  %s%s%s\n' "$LINE" "──────────────────────────────────────────────────────────────────────────────────────" "$RST"
  _p3_row "gemini"      "gemini-helium"          "1M"    "64K"  "min..xhigh"   "medium"  "${OK} default  ${REC}"
  _p3_row "gemini"      "gemini-4-neon"          "1M"    "64K"  "low..xhigh"   "high"    "${REC}"
  _p3_row "gemini"      "gemini-4-carbon"        "1M"    "64K"  "low..high"    "high"    ""
  _p3_row "gemini"      "gemini-3.5-flash-lite"  "1M"    "64K"  "min..high"    "low"     ""
  printf '  %s%s%s\n' "$LINE" "──────────────────────────────────────────────────────────────────────────────────────" "$RST"
  _p3_row "opencode-go" "deepseek-v4.1-flash"    "1M"    "128K" "low/high/max" "sub"     "${OK} default  ${REC}"
  _p3_row "opencode-go" "kimi-k3.2-flash"        "1M"    "128K" "low/high/max" "sub"     ""
  _p3_row "opencode-go" "glm-5.3"                "1M"    "128K" "low/high/max" "sub"     ""
  _p3_row "opencode-go" "deepseek-v4-pro"        "1M"    "128K" "high/max"     "sub"     ""
  printf '  %s%s%s\n' "$LINE" "──────────────────────────────────────────────────────────────────────────────────────" "$RST"
  _p3_row "malm"        "qwen4-35b-a3b"          "64K"   "8K"   "off..max"     "local"   "${OK} default  ${REC}"
  _p3_row "ollama"      "qwen3.8:27b"            "256K"  "—"    "off..high"    "local"   "${OK} local    ${REC}"
  _p3_row "ollama"      "qwen4:35b-a3b"          "1M"    "—"    "off..xhigh"   "local"   "${REC}"
  _p3_row "ollama"      "gemma4:26b"             "256K"  "—"    "off/auto"     "local"   ""
  _p3_row "ollama"      "devstral-small-2:24b"   "384K"  "—"    "—"            "local"   ""
  echo
}

case "${1:-}" in
  1) render_option_1; exit 0 ;;
  2) render_option_2; exit 0 ;;
  3) render_option_3; exit 0 ;;
  all) render_option_1; render_option_2; render_option_3; exit 0 ;;
esac

# Interactive switcher when run in a terminal window
while true; do
  clear
  printf '%s %sGlue Catalog Show — Terminal Layout Preview%s\n' "$DOT" "${BOLD}${WHITE}" "$RST"
  printf '  %sPress [1] Global Table  [2] Quiet TUI Roster  [3] Flat Matrix  [a] All  [c] Current  [q] Quit%s\n' "$GRAY" "$RST"
  case "${VIEW:-1}" in
    1) render_option_1 ;;
    2) render_option_2 ;;
    3) render_option_3 ;;
    a) render_option_1; render_option_2; render_option_3 ;;
    c)
      section_banner "CURRENT" "Existing 'glue catalog show'" "For side-by-side comparison"
      glue catalog show | head -n 48
      echo
      ;;
  esac
  printf '%sSelect view [1/2/3/a/c/q]: %s' "$GRAY" "$RST"
  read -rsn1 key || break
  case "$key" in
    1|2|3|a|c) VIEW="$key" ;;
    q|Q|$'\x1b') echo; break ;;
  esac
done
