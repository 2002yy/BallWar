#!/usr/bin/env bash
# G5-A3/A4 paired matrix runner.
#
# Default: four paired configurations x fixed + dynamic profile 2.
# A3_MODES="ai" A3_PROFILE=2 A3_PREFIX=p2_ runs only the four new profile-2
# matches into a separate output root.
#
# The script fails on a non-zero Godot exit, a missing JSON, a wrong run
# identity, a duplicate configuration or an incomplete sample stream. It never
# silently reuses a JSON from a previous attempt.
set -euo pipefail

HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
PROJ="$(cd "$HERE/../.." && pwd)" || exit 2
GODOT_BIN="${GODOT_BIN:?set GODOT_BIN to the Godot console executable}"
OUT="${A3_OUT_ROOT:-$(cd "$PROJ/../.." && pwd)/_G0_acceptance/a3_runs}"
SECONDS_PER_MATCH="${A3_SECONDS:-900}"
SPEED="${A3_SPEED:-10}"
MODES="${A3_MODES:-fixed ai}"
PROFILE="${A3_PROFILE:-2}"
PREFIX="${A3_PREFIX:-}"
PYTHON="${PYTHON:-py -3.12}"
mkdir -p "$OUT" || exit 2

PROJ_WIN="$PROJ"
dir_win() {
  if out="$(cd "$1" && pwd -W 2>/dev/null)"; then printf '%s' "$out"; else printf '%s' "$1"; fi
}
if command -v cygpath > /dev/null 2>&1; then
  PROJ_WIN="$(dir_win "$PROJ")"
fi

PAIRS=("20001:0" "20001:180" "20002:90" "20002:270")
EXPECTED=0
for mode in $MODES; do
  EXPECTED=$((EXPECTED + 4))
done
PRODUCED=0
SEEN_KEYS=""
PAIR_INDEX=0

for pair in "${PAIRS[@]}"; do
  SEED="${pair%%:*}"
  ROT="${pair##*:}"
  PAIR_INDEX=$((PAIR_INDEX + 1))
  for mode in $MODES; do
    LABEL="${PREFIX}pair${PAIR_INDEX}_${mode}_s${SEED}_r${ROT}"
    KEY="${mode}:${SEED}:${ROT}:${PROFILE}"
    case "|${SEEN_KEYS}|" in
      *"|${KEY}|"*) echo "[a3] duplicate configuration $KEY" >&2; exit 3 ;;
    esac
    SEEN_KEYS="${SEEN_KEYS}|${KEY}"
    APP="$OUT/app_$LABEL"
    rm -rf "$APP"
    rm -f "$OUT/$LABEL.json" "$OUT/$LABEL.log"
    mkdir -p "$APP" || exit 2
    APP_WIN="$(dir_win "$APP")"
    echo "[a3] $LABEL profile=$PROFILE"
    set +e
    env APPDATA="$APP_WIN" XDG_DATA_HOME="$APP_WIN" \
      A3_MODE="$mode" A3_PROFILE="$PROFILE" A3_SEED="$SEED" A3_ROTATION="$ROT" \
      A3_SECONDS="$SECONDS_PER_MATCH" A3_SPEED="$SPEED" A3_LABEL="$LABEL" \
      "$GODOT_BIN" --headless --audio-driver Dummy --path "$PROJ_WIN" \
      --script res://scripts/tests/A3MatchRunner.gd > "$OUT/$LABEL.log" 2>&1
    rc=$?
    set -e
    if [[ "$rc" -ne 0 ]]; then
      echo "[a3] $LABEL failed with rc=$rc" >&2
      tail -30 "$OUT/$LABEL.log" >&2 || true
      exit 4
    fi
    JSON="$(find "$APP" -name a3_result.json 2>/dev/null | head -1)"
    if [[ -z "$JSON" ]]; then
      echo "[a3] $LABEL produced no JSON" >&2
      tail -30 "$OUT/$LABEL.log" >&2 || true
      exit 5
    fi
    cp "$JSON" "$OUT/$LABEL.json"
    if ! $PYTHON "$HERE/validate_a3_result.py" "$OUT/$LABEL.json" \
      --mode "$mode" --seed "$SEED" --rotation "$ROT" --profile "$PROFILE" --label "$LABEL" \
      --seconds "$SECONDS_PER_MATCH"; then
      echo "[a3] $LABEL failed identity/integrity validation" >&2
      exit 6
    fi
    PRODUCED=$((PRODUCED + 1))
    echo "[a3] $LABEL ok"
  done
done

if [[ "$PRODUCED" -ne "$EXPECTED" ]]; then
  echo "[a3] produced $PRODUCED matches, expected $EXPECTED" >&2
  exit 7
fi

echo "[a3] matrix complete: $OUT ($PRODUCED matches, profile=$PROFILE, modes=$MODES)"
