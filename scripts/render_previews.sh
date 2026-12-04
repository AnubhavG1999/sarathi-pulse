#!/bin/bash
# Renders the panel screenshots in docs/screenshots from the fixtures (dollars, subscription plan, API-key fallback;
# dark and light). Never touches a real Hermes folder. Run from anywhere: bash scripts/render_previews.sh
set -euo pipefail
cd "$(dirname "$0")/.."

swift build
BIN="$(swift build --show-bin-path)/SarathiPulse"
OUT=docs/screenshots
NOW=1790000000
mkdir -p "$OUT"

for a in dark light; do
  "$BIN" --render-preview "$OUT/panel-$a.png" --root fixtures/hermes --appearance "$a" --now "$NOW"
  "$BIN" --render-preview "$OUT/panel-plan-$a.png" --root fixtures/hermes-plan \
    --seed-history fixtures/variants/plan_history.json --appearance "$a" --now "$NOW"
  "$BIN" --render-preview "$OUT/panel-fallback-$a.png" --root fixtures/hermes-fallback --appearance "$a" --now "$NOW"
  "$BIN" --render-preview "$OUT/panel-settings-$a.png" --root fixtures/hermes-plan --settings \
    --seed-history fixtures/variants/plan_history.json --appearance "$a" --now "$NOW"
done

# Menu bar item in each billing mode (plan, plan at the warn level, API-key fallback, dollars), dark and light bars.
"$BIN" --render-menubar "$OUT/menubar-plan.png"
