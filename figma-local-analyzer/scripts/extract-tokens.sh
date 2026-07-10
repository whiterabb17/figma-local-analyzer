#!/usr/bin/env bash
# =============================================================================
# extract-tokens.sh — Figma Design Token Extractor (Bash version)
# Part of the figma-local-analyzer Antigravity skill.
# Matches: scripts/extract-tokens.ps1
#
# REQUIRES: jq >= 1.6  (https://jqlang.github.io/jq/)
#   Install: brew install jq  |  apt install jq  |  winget install jqlang.jq
#
# USAGE:
#   ./extract-tokens.sh -f design.json
#   ./extract-tokens.sh -f design.json -o tokens.json -t w3c
#   ./extract-tokens.sh -f design.json -o tokens.css  -t css
#   ./extract-tokens.sh -f design.json -o tokens.json -t raw
#
# OUTPUT FORMATS:
#   w3c  — W3C Design Token Format (default)
#   css  — CSS custom properties (:root { --color-primary: #... })
#   raw  — Flat JSON with all token categories
# =============================================================================

set -euo pipefail

# ── Colours ───────────────────────────────────────────────────────────────────
CYAN='\033[0;36m'
GREEN='\033[0;32m'
RED='\033[0;31m'
YELLOW='\033[1;33m'
RESET='\033[0m'
BOLD='\033[1m'

# ── Usage ─────────────────────────────────────────────────────────────────────
usage() {
  cat <<EOF
Usage: $(basename "$0") -f <json_path> [-o <output_path>] [-t <format>]

  -f  Path to Figma JSON file
  -o  Output file path (default: tokens.<format> in same directory as input)
  -t  Format: w3c | css | raw  (default: w3c)

Examples:
  $(basename "$0") -f design.json
  $(basename "$0") -f design.json -o my-tokens.json -t w3c
  $(basename "$0") -f design.json -o variables.css  -t css
EOF
  exit 1
}

# ── Args ──────────────────────────────────────────────────────────────────────
JSON_PATH=""
OUTPUT_PATH=""
FORMAT="w3c"

while getopts "f:o:t:h" opt; do
  case $opt in
    f) JSON_PATH="$OPTARG"  ;;
    o) OUTPUT_PATH="$OPTARG" ;;
    t) FORMAT="$OPTARG"     ;;
    h) usage ;;
    *) usage ;;
  esac
done

[[ -z "$JSON_PATH" ]] && usage
[[ "$FORMAT" != "w3c" && "$FORMAT" != "css" && "$FORMAT" != "raw" ]] && {
  echo -e "${RED}ERROR: Format must be w3c, css, or raw${RESET}"
  usage
}

# ── Preflight ─────────────────────────────────────────────────────────────────
if ! command -v jq &>/dev/null; then
  echo -e "${RED}ERROR: jq is not installed.${RESET}"
  echo "Install: brew install jq  |  apt install jq  |  winget install jqlang.jq"
  exit 1
fi

[[ ! -f "$JSON_PATH" ]] && { echo -e "${RED}File not found: $JSON_PATH${RESET}"; exit 1; }

# Default output path
if [[ -z "$OUTPUT_PATH" ]]; then
  DIR=$(dirname "$JSON_PATH")
  OUTPUT_PATH="$DIR/tokens.$FORMAT"
fi

SIZE_MB=$(awk "BEGIN {printf \"%.2f\", $(wc -c < "$JSON_PATH") / 1048576}")
echo -e "${CYAN}Loading $JSON_PATH ($SIZE_MB MB)...${RESET}"

# ── Helper: Sanitize token name ───────────────────────────────────────────────
# "Color/Primary/500" → "color-primary-500"
# Applied inline in jq via: gsub("[/\\\\]"; "-") | gsub("[^a-zA-Z0-9\\-]"; "") | ascii_downcase

SANITIZE_JQ='gsub("[/\\\\]"; "-") | gsub("[^a-zA-Z0-9\\-]"; "") | gsub("-+"; "-") | ascii_downcase | ltrimstr("-") | rtrimstr("-")'

# ── Color Token Extraction ────────────────────────────────────────────────────
echo -e "${CYAN}Extracting color tokens...${RESET}"

# The styles map gives us names + IDs, but NOT the actual color values.
# Color values are on nodes that USE the style. We must correlate both.
# Step 1: collect (styleId → RGBA) from any node with a fill+style reference
# Step 2: join with the styles map

COLOR_TOKENS=$(jq --argjson sanitize_fn null '
  # Build map: styleId -> first SOLID fill color found on any node using that style
  def fmt_hex($c):
    "#" +
    (($c.r * 255 | round) | tostring | ltrimstr("0") | if length == 1 then "0" + . else . end |
     (if (($c.r * 255 | round) < 16) then "0" else "" end) + (($c.r * 255 | round) | tostring)) +
    (if (($c.g * 255 | round) < 16) then "0" else "" end) + (($c.g * 255 | round) | tostring) +
    (if (($c.b * 255 | round) < 16) then "0" else "" end) + (($c.b * 255 | round) | tostring);

  def r_to_hex($v): ($v * 255 | round) | if . < 16 then "0" + tostring else tostring end;
  def to_hex($c): "#" + r_to_hex($c.r) + r_to_hex($c.g) + r_to_hex($c.b);
  def to_hexa($c):
    if ($c.a // 1) < 1 then
      "#" + r_to_hex($c.r) + r_to_hex($c.g) + r_to_hex($c.b) + r_to_hex($c.a)
    else to_hex($c) end;

  def walk_nodes:
    ., (if .children? then .children[] | walk_nodes else empty end);

  # Collect style→color mapping from all nodes
  (.document | walk_nodes | select(.styles?.fill? and (.fills? | arrays | length > 0)) |
    { (.styles.fill): (.fills[0] | select(.type == "SOLID" and .color) | .color) }) as $colorMap |

  # Build tokens from styles
  (.styles // {} | to_entries | map(select(.value.styleType == "FILL")) |
    map({
      key: (.value.name | gsub("[/\\\\]"; "-") | gsub("[^a-zA-Z0-9\\-]"; "") | ascii_downcase),
      value: {
        name:  .value.name,
        value: ($colorMap[.key]? | if . then to_hexa(.) else "unknown" end),
        type:  "color"
      }
    }) | from_entries)
' "$JSON_PATH")

COLOR_COUNT=$(echo "$COLOR_TOKENS" | jq 'keys | length')

# ── Typography Token Extraction ───────────────────────────────────────────────
echo -e "${CYAN}Extracting typography tokens...${RESET}"

TYPO_TOKENS=$(jq '
  def walk_nodes:
    ., (if .children? then .children[] | walk_nodes else empty end);

  # Collect style→textStyle mapping from TEXT nodes
  (.document | walk_nodes | select(.type == "TEXT" and .styles?.text? and .style?) |
    { (.styles.text): .style }) as $styleMap |

  (.styles // {} | to_entries | map(select(.value.styleType == "TEXT")) |
    map({
      key: (.value.name | gsub("[/\\\\]"; "-") | gsub("[^a-zA-Z0-9\\-]"; "") | ascii_downcase),
      value: {
        name: .value.name,
        type: "typography",
        value: ($styleMap[.key]? // {} | {
          fontFamily:    (.fontFamily? // null),
          fontSize:      (if .fontSize? then "\(.fontSize)px" else null end),
          fontWeight:    (.fontWeight? // null),
          lineHeight:    (if .lineHeightPx? then "\(.lineHeightPx | round * 10 / 10)px" else null end),
          letterSpacing: (if .letterSpacing? then "\(.letterSpacing)px" else null end),
          textAlign:     (.textAlignHorizontal? | if . then ascii_downcase else null end)
        } | with_entries(select(.value != null)))
      }
    }) | from_entries)
' "$JSON_PATH")

TYPO_COUNT=$(echo "$TYPO_TOKENS" | jq 'keys | length')

# ── Effect Token Extraction ───────────────────────────────────────────────────
echo -e "${CYAN}Extracting effect/shadow tokens...${RESET}"

EFFECT_TOKENS=$(jq '
  def r_to_hex($v): ($v * 255 | round) | if . < 16 then "0" + tostring else tostring end;
  def to_hexa($c):
    if ($c.a // 1) < 1 then
      "#" + r_to_hex($c.r) + r_to_hex($c.g) + r_to_hex($c.b) + r_to_hex($c.a)
    else "#" + r_to_hex($c.r) + r_to_hex($c.g) + r_to_hex($c.b) end;

  def walk_nodes:
    ., (if .children? then .children[] | walk_nodes else empty end);

  (.document | walk_nodes | select(.styles?.effect? and (.effects? | arrays | length > 0)) |
    { (.styles.effect): .effects }) as $styleMap |

  (.styles // {} | to_entries | map(select(.value.styleType == "EFFECT")) |
    map({
      key: (.value.name | gsub("[/\\\\]"; "-") | gsub("[^a-zA-Z0-9\\-]"; "") | ascii_downcase),
      value: {
        name:  .value.name,
        type:  "shadow",
        value: ($styleMap[.key]? // [] | map({
          type:   .type,
          color:  (if .color then to_hexa(.color) else null end),
          x:      (.offset?.x? // null),
          y:      (.offset?.y? // null),
          blur:   (.radius? // null),
          spread: (.spread? // null)
        } | with_entries(select(.value != null))))
      }
    }) | from_entries)
' "$JSON_PATH")

EFFECT_COUNT=$(echo "$EFFECT_TOKENS" | jq 'keys | length')

# ── Variable Extraction (Enterprise) ─────────────────────────────────────────
echo -e "${CYAN}Extracting variables (Enterprise plan)...${RESET}"

VAR_TOKENS=$(jq '
  if has("variables") then
    .variables | to_entries | map({
      key: (.value.name | gsub("[/\\\\]"; "-") | gsub("[^a-zA-Z0-9\\-]"; "") | ascii_downcase),
      value: {
        name: .value.name,
        type: (.value.resolvedType | ascii_downcase),
        value: (
          if .value.valuesByMode? then
            (.value.valuesByMode | to_entries | .[0].value)
          else null end
        )
      }
    }) | from_entries
  else {} end
' "$JSON_PATH")

VAR_COUNT=$(echo "$VAR_TOKENS" | jq 'keys | length')

# ── Summary ───────────────────────────────────────────────────────────────────
echo -e "\n${BOLD}── Token Summary ──${RESET}"
echo "  Colors       : $COLOR_COUNT"
echo "  Typography   : $TYPO_COUNT"
echo "  Effects      : $EFFECT_COUNT"
echo "  Variables    : $VAR_COUNT"

# ── Output ────────────────────────────────────────────────────────────────────
case "$FORMAT" in

  # ── W3C Design Token Format ─────────────────────────────────────────────────
  w3c)
    jq -n \
      --argjson colors "$COLOR_TOKENS" \
      --argjson typo "$TYPO_TOKENS" \
      --argjson effects "$EFFECT_TOKENS" \
      --argjson vars "$VAR_TOKENS" \
    '{
      color: ($colors | to_entries | map({
        key: .key,
        value: { "$value": .value.value, "$type": "color", "$description": .value.name }
      }) | from_entries),
      typography: ($typo | to_entries | map({
        key: .key,
        value: { "$value": .value.value, "$type": "typography", "$description": .value.name }
      }) | from_entries),
      shadow: ($effects | to_entries | map({
        key: .key,
        value: { "$value": .value.value, "$type": "shadow", "$description": .value.name }
      }) | from_entries),
      variables: ($vars | to_entries | map({
        key: .key,
        value: { "$value": .value.value, "$type": .value.type, "$description": .value.name }
      }) | from_entries)
    }' > "$OUTPUT_PATH"
    echo -e "\n${GREEN}W3C Design Tokens written to: $OUTPUT_PATH${RESET}"
    ;;

  # ── CSS Custom Properties ───────────────────────────────────────────────────
  css)
    {
      echo ":root {"
      echo ""

      echo "$COLOR_TOKENS" | jq -r '
        to_entries | sort_by(.key)[] |
        "  --color-\(.key): \(.value.value);  /* \(.value.name) */"
      '

      echo ""

      echo "$TYPO_TOKENS" | jq -r '
        to_entries | sort_by(.key)[] |
        .key as $k | .value.value |
        (if .fontSize    then "  --font-size-\($k): \(.fontSize);"     else empty end),
        (if .fontFamily  then "  --font-family-\($k): \(.fontFamily);" else empty end),
        (if .fontWeight  then "  --font-weight-\($k): \(.fontWeight);" else empty end),
        (if .lineHeight  then "  --line-height-\($k): \(.lineHeight);"  else empty end)
      '

      echo "}"
    } > "$OUTPUT_PATH"

    echo -e "\n${GREEN}CSS custom properties written to: $OUTPUT_PATH${RESET}"
    echo -e "\nPreview (first 25 lines):"
    head -n 25 "$OUTPUT_PATH" | while IFS= read -r line; do echo "  $line"; done
    ;;

  # ── Raw JSON ────────────────────────────────────────────────────────────────
  raw)
    jq -n \
      --argjson colors "$COLOR_TOKENS" \
      --argjson typo "$TYPO_TOKENS" \
      --argjson effects "$EFFECT_TOKENS" \
      --argjson vars "$VAR_TOKENS" \
    '{ colors: $colors, typography: $typo, effects: $effects, variables: $vars }' \
    > "$OUTPUT_PATH"
    echo -e "\n${GREEN}Raw tokens JSON written to: $OUTPUT_PATH${RESET}"
    ;;
esac

echo -e "${GREEN}Done.${RESET}"
