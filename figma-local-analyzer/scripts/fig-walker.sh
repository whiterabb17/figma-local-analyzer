#!/usr/bin/env bash
# =============================================================================
# fig-walker.sh — Figma JSON Walker (Bash version)
# Part of the figma-local-analyzer Antigravity skill.
# Matches: scripts/fig-walker.ps1
#
# REQUIRES: jq >= 1.6  (https://jqlang.github.io/jq/)
#   Install: brew install jq  |  apt install jq  |  winget install jqlang.jq
#
# USAGE:
#   ./fig-walker.sh -f design.json -m summary
#   ./fig-walker.sh -f design.json -m components
#   ./fig-walker.sh -f design.json -m health
#   ./fig-walker.sh -f design.json -m node    -n "Button/Primary"
#   ./fig-walker.sh -f design.json -m props   -n "Button/Primary"
# =============================================================================

set -euo pipefail

# ── Colours ──────────────────────────────────────────────────────────────────
CYAN='\033[0;36m'
YELLOW='\033[1;33m'
GREEN='\033[0;32m'
RED='\033[0;31m'
GRAY='\033[0;90m'
RESET='\033[0m'
BOLD='\033[1m'

# ── Usage ─────────────────────────────────────────────────────────────────────
usage() {
  cat <<EOF
Usage: $(basename "$0") -f <json_path> -m <mode> [-n <node_name>]

  -f  Path to Figma JSON file (from fig2json or Figma plugin export)
  -m  Mode: summary | components | health | node | props
  -n  Node name (required for -m node and -m props)

Modes:
  summary     File overview: pages, node type totals, library counts
  components  Full component inventory with variant info
  health      Design system health check
  node        Deep-dive into a specific node by name
  props       Generate TypeScript props interface from a component

Examples:
  $(basename "$0") -f design.json -m summary
  $(basename "$0") -f design.json -m node -n "Button/Primary"
EOF
  exit 1
}

# ── Args ──────────────────────────────────────────────────────────────────────
JSON_PATH=""
MODE=""
NODE_NAME=""

while getopts "f:m:n:h" opt; do
  case $opt in
    f) JSON_PATH="$OPTARG" ;;
    m) MODE="$OPTARG" ;;
    n) NODE_NAME="$OPTARG" ;;
    h) usage ;;
    *) usage ;;
  esac
done

[[ -z "$JSON_PATH" || -z "$MODE" ]] && usage

# ── Preflight ─────────────────────────────────────────────────────────────────
if ! command -v jq &>/dev/null; then
  echo -e "${RED}ERROR: jq is not installed.${RESET}"
  echo "Install it with one of:"
  echo "  brew install jq          # macOS"
  echo "  apt-get install jq       # Debian/Ubuntu"
  echo "  winget install jqlang.jq # Windows (then restart shell)"
  exit 1
fi

if [[ ! -f "$JSON_PATH" ]]; then
  echo -e "${RED}ERROR: File not found: $JSON_PATH${RESET}"
  exit 1
fi

SIZE_MB=$(awk "BEGIN {printf \"%.2f\", $(wc -c < "$JSON_PATH") / 1048576}")
echo -e "${CYAN}Loading $JSON_PATH ($SIZE_MB MB)...${RESET}"

# ── Helpers ───────────────────────────────────────────────────────────────────

# Print a separator bar
sep() { printf '%s\n' "$(printf '━%.0s' {1..80})"; }

# Recursive jq walker — collects all node types
count_by_type() {
  jq -r '
    def walk_types:
      . as $n |
      ($n.type // "UNKNOWN"),
      (if $n.children? then ($n.children[] | walk_types) else empty end);
    [.document | walk_types] | group_by(.) | map({type: .[0], count: length}) | sort_by(-.count)[] |
    "\(.count)\t\(.type)"
  ' "$JSON_PATH"
}

# Find first node whose name contains $1
find_node() {
  local name="$1"
  jq --arg name "$name" '
    def find($n):
      if ($n.name // "") | ascii_downcase | contains($name | ascii_downcase) then $n
      elif $n.children? then ($n.children[] | find(.))
      else empty
      end;
    first(.document | find(.))
  ' "$JSON_PATH"
}

# ── Mode: Summary ─────────────────────────────────────────────────────────────
run_summary() {
  echo -e "\n${YELLOW}${BOLD}━━━ FIGMA FILE SUMMARY ━━━${RESET}"

  # Schema / version
  jq -r '"Schema Version : \(.schemaVersion // "N/A")\nFile Version   : \(.version // "N/A")"' "$JSON_PATH"

  # Pages
  echo -e "\nPages:"
  jq -r '.document.children[] | "  • \(.name)  [\( .children // [] | length ) top-level frames]"' "$JSON_PATH"

  # Node type breakdown
  echo -e "\nNode type breakdown:"
  count_by_type | while IFS=$'\t' read -r count type; do
    printf "  %-28s %s\n" "$type" "$count"
  done

  # Library summary
  echo -e "\nLibrary summary:"
  jq -r '
    "  Components       : \(.components // {} | keys | length)",
    "  Component Sets   : \(.componentSets // {} | keys | length) (variant groups)",
    "  Shared Styles    : \(.styles // {} | keys | length)"
  ' "$JSON_PATH"

  TOTAL=$(jq '[.. | objects | select(.id?)] | length' "$JSON_PATH" 2>/dev/null || echo "N/A")
  echo "  Total nodes      : $TOTAL"
}

# ── Mode: Components ──────────────────────────────────────────────────────────
run_components() {
  echo -e "\n${YELLOW}${BOLD}━━━ COMPONENT INVENTORY ━━━${RESET}"

  HAS_COMPS=$(jq 'has("components")' "$JSON_PATH")
  if [[ "$HAS_COMPS" != "true" ]]; then
    echo -e "${RED}No 'components' map found in JSON. This may be a simplified export.${RESET}"
    return
  fi

  printf "\n%-48s %-18s %-10s %-5s\n" "Component Name" "Type" "Variants" "Desc"
  printf '%s\n' "$(printf '─%.0s' {1..85})"

  jq -r '
    def walk($n):
      if $n.type == "COMPONENT" or $n.type == "COMPONENT_SET" then $n
      else (if $n.children? then $n.children[] | walk(.) else empty end)
      end;

    [.document | walk(.)] | sort_by(.name)[] |
    {
      name:     .name,
      type:     .type,
      variants: (.componentPropertyDefinitions // {} | to_entries | map(select(.value.type == "VARIANT")) | length),
      hasDesc:  (if (.description // "") != "" then "Yes" else "No" end)
    } |
    "\(.name[0:47])\t\(.type)\t\(.variants)\t\(.hasDesc)"
  ' "$JSON_PATH" | while IFS=$'\t' read -r name type variants hasdesc; do
    printf "%-48s %-18s %-10s %-5s\n" "$name" "$type" "$variants" "$hasdesc"
  done

  TOTAL=$(jq '
    def walk($n):
      if $n.type == "COMPONENT" or $n.type == "COMPONENT_SET" then 1
      else (if $n.children? then ([$n.children[] | walk(.)] | add // 0) else 0 end)
      end;
    .document | walk(.)
  ' "$JSON_PATH")
  echo -e "\nTotal: $TOTAL components/sets"
}

# ── Mode: Health ──────────────────────────────────────────────────────────────
run_health() {
  echo -e "\n${YELLOW}${BOLD}━━━ DESIGN SYSTEM HEALTH CHECK ━━━${RESET}"

  echo -e "\nFindings:"

  # 1. Text nodes without a shared text style
  UNSTYLED_TEXT=$(jq '
    [.. | objects | select(.type == "TEXT" and (.styles.text? == null))] | length
  ' "$JSON_PATH")
  echo "  [$UNSTYLED_TEXT TEXT nodes] have no shared text style (hard-coded typography)"

  # Sample unstyled text nodes
  jq -r '
    [.. | objects | select(.type == "TEXT" and (.styles.text? == null))] |
    .[0:5][] |
    "    • \(.name): \"\(.characters[0:40] // "")\""
  ' "$JSON_PATH" 2>/dev/null | while IFS= read -r line; do
    echo -e "${GRAY}$line${RESET}"
  done

  # 2. Hard-coded fill colors (no style reference)
  HARD_COLORS=$(jq '
    [.. | objects | select(
      (.fills? | arrays | length > 0) and
      (.styles.fill? == null)
    )] | length
  ' "$JSON_PATH")
  echo "  [$HARD_COLORS nodes] use hard-coded fill colors (not linked to a shared style)"

  # 3. Components without descriptions
  NO_DESC=$(jq '
    [.. | objects | select(.type == "COMPONENT" and ((.description? // "") == ""))] | length
  ' "$JSON_PATH")
  echo "  [$NO_DESC COMPONENTs] have no description"

  # 4. Naming conventions
  SLASH=$(jq '[.. | objects | select(.name?) | .name | select(contains("/"))] | length' "$JSON_PATH")
  CAMEL=$(jq '[.. | objects | select(.name?) | .name | select(test("[a-z][A-Z]"))] | length' "$JSON_PATH")
  echo "  [Naming] Slash notation: $SLASH nodes, camelCase: $CAMEL nodes"

  # 5. Hidden top-level frames
  HIDDEN=$(jq '
    [.document.children[].children[]? | select(.type == "FRAME" and .visible == false)] | length
  ' "$JSON_PATH")
  [[ "$HIDDEN" -gt 0 ]] && echo "  [$HIDDEN hidden FRAMEs] found — possible design clutter"

  echo ""
}

# ── Mode: Node Deep-Dive ──────────────────────────────────────────────────────
run_node() {
  [[ -z "$NODE_NAME" ]] && { echo -e "${RED}ERROR: -n <node_name> is required for -m node${RESET}"; exit 1; }

  echo -e "\n${YELLOW}${BOLD}━━━ NODE DEEP DIVE: '$NODE_NAME' ━━━${RESET}"

  NODE=$(find_node "$NODE_NAME")
  if [[ -z "$NODE" || "$NODE" == "null" ]]; then
    echo -e "${RED}Node matching '$NODE_NAME' not found.${RESET}"
    exit 1
  fi

  echo "$NODE" | jq -r '"Name   : \(.name)\nType   : \(.type)\nID     : \(.id)"'

  # Bounding box
  echo "$NODE" | jq -r '
    if .absoluteBoundingBox then
      "Bounds : x=\(.absoluteBoundingBox.x), y=\(.absoluteBoundingBox.y), w=\(.absoluteBoundingBox.width), h=\(.absoluteBoundingBox.height)"
    else empty end
  '

  # Fills
  FILL_COUNT=$(echo "$NODE" | jq '.fills? // [] | length')
  if [[ "$FILL_COUNT" -gt 0 ]]; then
    echo -e "\nFills ($FILL_COUNT):"
    echo "$NODE" | jq -r '
      (.fills? // [])[] |
      if .type == "SOLID" and .color then
        "  • SOLID  rgba(\((.color.r * 255) | round), \((.color.g * 255) | round), \((.color.b * 255) | round), \(.color.a // 1 | . * 100 | round / 100))"
      else
        "  • \(.type)"
      end
    '
  fi

  # Auto-layout
  echo "$NODE" | jq -r '
    if .layoutMode and .layoutMode != "NONE" then
      "\nAuto-Layout:",
      "  Direction : \(.layoutMode)",
      (if .itemSpacing then "  Gap       : \(.itemSpacing)px" else empty end),
      (if .paddingLeft then "  Padding   : T=\(.paddingTop) R=\(.paddingRight) B=\(.paddingBottom) L=\(.paddingLeft)" else empty end)
    else empty end
  '

  # Component properties
  PROP_COUNT=$(echo "$NODE" | jq '.componentPropertyDefinitions? // {} | keys | length')
  if [[ "$PROP_COUNT" -gt 0 ]]; then
    echo -e "\nComponent Properties:"
    echo "$NODE" | jq -r '
      .componentPropertyDefinitions | to_entries[] |
      "  • \(.key) (\(.value.type))" +
      (if .value.variantOptions then " → [\(.value.variantOptions | join(", "))]" else "" end) +
      "  default: \(.value.defaultValue)"
    '
  fi

  # Description
  echo "$NODE" | jq -r 'if .description and .description != "" then "\nDescription: \(.description)" else empty end'

  # Children
  CHILD_COUNT=$(echo "$NODE" | jq '.children? // [] | length')
  if [[ "$CHILD_COUNT" -gt 0 ]]; then
    echo -e "\nChildren ($CHILD_COUNT):"
    echo "$NODE" | jq -r '
      (.children? // [])[] |
      "  [\(.type)] \(.name)" +
      (if .type == "TEXT" and .characters then " → \"\(.characters[0:30])\"" else "" end)
    '
  fi
}

# ── Mode: Props → TypeScript Interface ────────────────────────────────────────
run_props() {
  [[ -z "$NODE_NAME" ]] && { echo -e "${RED}ERROR: -n <node_name> is required for -m props${RESET}"; exit 1; }

  echo -e "\n${YELLOW}${BOLD}━━━ TYPESCRIPT PROPS: '$NODE_NAME' ━━━${RESET}"

  NODE=$(find_node "$NODE_NAME")
  if [[ -z "$NODE" || "$NODE" == "null" ]]; then
    echo -e "${RED}Node matching '$NODE_NAME' not found.${RESET}"
    exit 1
  fi

  HAS_PROPS=$(echo "$NODE" | jq 'has("componentPropertyDefinitions")')
  if [[ "$HAS_PROPS" != "true" ]]; then
    echo -e "${YELLOW}Node has no componentPropertyDefinitions.${RESET}"
    return
  fi

  # Build interface name from node name
  IFACE_NAME=$(echo "$NODE" | jq -r '
    .name |
    gsub("[^a-zA-Z0-9 ]"; " ") |
    split(" ") |
    map(select(length > 0) | ascii_downcase | ltrimstr(" ") |
      if length > 0 then (.[0:1] | ascii_upcase) + .[1:] else "" end
    ) | join("") | . + "Props"
  ')

  echo -e "\ninterface $IFACE_NAME {"
  echo "$NODE" | jq -r '
    .componentPropertyDefinitions | to_entries[] |
    (.key | gsub("#[0-9]+$"; "") |
     .[0:1] | ascii_downcase) as $firstChar |
    (.key | gsub("#[0-9]+$"; "")[1:]) as $rest |
    ($firstChar + $rest) as $propName |
    .value as $prop |
    (if $prop.type == "TEXT"          then "string"
     elif $prop.type == "BOOLEAN"     then "boolean"
     elif $prop.type == "INSTANCE_SWAP" then "React.ReactNode"
     elif $prop.type == "VARIANT" then
       if $prop.variantOptions then
         ($prop.variantOptions | map("'\''"+.+"'\''") | join(" | "))
       else "string" end
     else "any" end) as $tsType |
    (if $prop.defaultValue != null then
       if $prop.type == "TEXT"    then "  // default: '\''\($prop.defaultValue)'\''"
       elif $prop.type == "BOOLEAN" then "  // default: \($prop.defaultValue)"
       else "  // default: \($prop.defaultValue)" end
     else "" end) as $comment |
    "  \($propName): \($tsType);\($comment)"
  '
  echo "}"
}

# ── Dispatch ──────────────────────────────────────────────────────────────────
case "$MODE" in
  summary)    run_summary    ;;
  components) run_components ;;
  health)     run_health     ;;
  node)       run_node       ;;
  props)      run_props      ;;
  *)
    echo -e "${RED}Unknown mode: $MODE${RESET}"
    usage
    ;;
esac

echo -e "\n${GREEN}Done.${RESET}"
