#!/usr/bin/env bash
# G5-E1-B: Profile 2 dynamic AI, industrialization off/on, four paired seeds.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
PROJ="$(cd "$HERE/../.." && pwd)" || exit 2
GODOT_BIN="${GODOT_BIN:?set GODOT_BIN to the Godot console executable}"
OUT="${E1B_OUT_ROOT:-$(cd "$PROJ/../.." && pwd)/_G0_acceptance/e1b_runs}"
SECONDS_PER_MATCH="${A3_SECONDS:-900}"
SPEED="${A3_SPEED:-10}"
PYTHON="${PYTHON:-py -3.12}"
mkdir -p "$OUT" || exit 2

dir_win() {
  if out="$(cd "$1" && pwd -W 2>/dev/null)"; then printf '%s' "$out"; else printf '%s' "$1"; fi
}
PROJ_WIN="$PROJ"
if command -v cygpath > /dev/null 2>&1; then
  PROJ_WIN="$(dir_win "$PROJ")"
fi

PAIRS=("20001:0" "20001:180" "20002:90" "20002:270")
COUNT=0
for pair in "${PAIRS[@]}"; do
  SEED="${pair%%:*}"
  ROT="${pair##*:}"
  for event in off on; do
    LABEL="e1b_${event}_pair$((COUNT / 2 + 1))_s${SEED}_r${ROT}"
    APP="$OUT/app_$LABEL"
    rm -rf "$APP"
    rm -f "$OUT/$LABEL.json" "$OUT/$LABEL.log"
    mkdir -p "$APP" || exit 2
    APP_WIN="$(dir_win "$APP")"
    echo "[e1b] $LABEL"
    EVENT_NAME="off"
    if [[ "$event" == "on" ]]; then EVENT_NAME="industrialization"; fi
    set +e
    env APPDATA="$APP_WIN" XDG_DATA_HOME="$APP_WIN" \
      A3_MODE="ai" A3_PROFILE="2" A3_EVENT="$EVENT_NAME" \
      A3_SEED="$SEED" A3_ROTATION="$ROT" A3_SECONDS="$SECONDS_PER_MATCH" \
      A3_SPEED="$SPEED" A3_LABEL="$LABEL" \
      "$GODOT_BIN" --headless --audio-driver Dummy --path "$PROJ_WIN" \
      --script res://scripts/tests/A3MatchRunner.gd > "$OUT/$LABEL.log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]]; then
      echo "[e1b] $LABEL failed rc=$rc" >&2
      tail -30 "$OUT/$LABEL.log" >&2 || true
      exit 4
    fi
    JSON="$(find "$APP" -name a3_result.json 2>/dev/null | head -1)"
    if [[ -z "$JSON" ]]; then
      echo "[e1b] $LABEL produced no JSON" >&2
      tail -30 "$OUT/$LABEL.log" >&2 || true
      exit 5
    fi
    cp "$JSON" "$OUT/$LABEL.json"
    if ! $PYTHON "$HERE/validate_a3_result.py" "$OUT/$LABEL.json" \
      --mode ai --seed "$SEED" --rotation "$ROT" --profile 2 --label "$LABEL" \
      --seconds "$SECONDS_PER_MATCH"; then
      echo "[e1b] $LABEL failed identity/integrity validation" >&2
      exit 6
    fi
    COUNT=$((COUNT + 1))
    echo "[e1b] $LABEL ok"
  done
done
if [[ "$COUNT" -ne 8 ]]; then
  echo "[e1b] produced $COUNT matches, expected 8" >&2
  exit 7
fi
echo "[e1b] matrix complete: $OUT ($COUNT matches)"
