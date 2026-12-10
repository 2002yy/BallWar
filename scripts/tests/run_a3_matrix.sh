#!/usr/bin/env bash
# G5-A3 eight-match matrix: four paired configurations, fixed vs dynamic AI.
#
# Pair 1: seed 20001, rotation 0
# Pair 2: seed 20001, rotation 180
# Pair 3: seed 20002, rotation 90
# Pair 4: seed 20002, rotation 270
#
# Each pair runs the fixed P/R1/R2/D scripts and the matching AI personalities
# with identical seed, geometry and slot mapping. Results are JSON next to the
# logs under _G0_acceptance/a3_runs.
set -uo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
PROJ="$(cd "$HERE/../.." && pwd)" || exit 2
GODOT_BIN="${GODOT_BIN:?set GODOT_BIN to the Godot console executable}"
OUT="${A3_OUT_ROOT:-$(cd "$PROJ/../.." && pwd)/_G0_acceptance/a3_runs}"
SECONDS_PER_MATCH="${A3_SECONDS:-900}"
SPEED="${A3_SPEED:-10}"
mkdir -p "$OUT" || exit 2

PROJ_WIN="$PROJ"
dir_win() {
  if out="$(cd "$1" && pwd -W 2>/dev/null)"; then printf '%s' "$out"; else printf '%s' "$1"; fi
}
if command -v cygpath > /dev/null 2>&1; then
  PROJ_WIN="$(dir_win "$PROJ")"
fi

PAIRS=("20001:0" "20001:180" "20002:90" "20002:270")
PAIR_INDEX=0
for pair in "${PAIRS[@]}"; do
  SEED="${pair%%:*}"
  ROT="${pair##*:}"
  PAIR_INDEX=$((PAIR_INDEX + 1))
  for mode in fixed ai; do
    LABEL="pair${PAIR_INDEX}_${mode}_s${SEED}_r${ROT}"
    APP="$OUT/app_$LABEL"
    rm -rf "$APP"
    mkdir -p "$APP" || exit 2
    APP_WIN="$(dir_win "$APP")"
    echo "[a3] $LABEL"
    env APPDATA="$APP_WIN" XDG_DATA_HOME="$APP_WIN" \
      A3_MODE="$mode" A3_SEED="$SEED" A3_ROTATION="$ROT" \
      A3_SECONDS="$SECONDS_PER_MATCH" A3_SPEED="$SPEED" A3_LABEL="$LABEL" \
      "$GODOT_BIN" --headless --audio-driver Dummy --path "$PROJ_WIN" \
      --script res://scripts/tests/A3MatchRunner.gd > "$OUT/$LABEL.log" 2>&1
    rc=$?
    JSON="$(find "$APP" -name a3_result.json 2>/dev/null | head -1)"
    if [[ -n "$JSON" ]]; then
      cp "$JSON" "$OUT/$LABEL.json"
    fi
    echo "[a3] $LABEL rc=$rc json=$([[ -n "$JSON" ]] && echo yes || echo no)"
  done
done

echo "[a3] matrix complete: $OUT"
