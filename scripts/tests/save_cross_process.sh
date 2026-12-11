#!/usr/bin/env bash
# Cross-process save/continue check.
#
# Phase 1 saves at <save_at> seconds and exits the process.
# Phase 2 is a brand new process that continues that save and keeps the same
# tick numbering, then both traces are compared against an uninterrupted run.
#
# Usage: GODOT_BIN=/path/to/godot save_cross_process.sh [save_at] [total_seconds] [label]
# Optional: BALLWAR_GODOT_WRAP=<wrapper script> when the local environment needs
# one (for example a script that injects Windows environment variables).
set -uo pipefail

SAVE_AT="${1:-20}"
TOTAL="${2:-150}"
PREFIX="${3:-xproc}"
SEED="${BALLWAR_MATCH_SEED:-12345}"
GODOT_BIN="${GODOT_BIN:?set GODOT_BIN to the Godot executable}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)" || exit 2
PROJ="$(cd "$HERE/../.." && pwd)" || exit 2
OUT_ROOT="${OUT_ROOT:-$(cd "$PROJ/.." && pwd)/determinism_runs}"
STAMP="$(date +%s)"
BASE_DIR="$OUT_ROOT/${PREFIX}_base.$STAMP"
PAIR_DIR="$OUT_ROOT/${PREFIX}_pair.$STAMP"

GO=("$GODOT_BIN")
if [[ -n "${BALLWAR_GODOT_WRAP:-}" ]]; then
  GO=(bash "$BALLWAR_GODOT_WRAP" "$GODOT_BIN")
fi

dir_win() {
  if out="$(cd "$1" && pwd -W 2>/dev/null)"; then printf '%s' "$out"; else printf '%s' "$1"; fi
}

run() {
  local app="$1"; shift
  local app_win
  app_win="$(dir_win "$app")"
  # ISO_APPDATA 供 run-iso.sh 之类的包装脚本注入；APPDATA 供 probe 自身校验。
  # Clear save/continue switches inherited from the caller; each phase sets the
  # ones it actually needs. Otherwise an exported adaptive-save flag would make
  # the uninterrupted baseline exit early and leave no overlap to compare.
  env APPDATA="$app_win" ISO_APPDATA="$app_win" \
    BALLWAR_CONTINUE_SAVED= BALLWAR_START_TICK= \
    BALLWAR_SAVE_ONLY_AT= BALLWAR_SAVE_WHEN= BALLWAR_SAVE_MIN_AT= \
    "$@" "${GO[@]}" --headless --fixed-fps 60 \
    --path "$PROJ" --script res://scripts/tests/MatchBaselineRunner.gd
}

mkdir -p "$BASE_DIR" "$PAIR_DIR" || exit 2
printf '%s' "${BASE_DIR##*/}" > "$BASE_DIR/.ballwar-probe"
printf '%s' "${PAIR_DIR##*/}" > "$PAIR_DIR/.ballwar-probe"

COMMON=(BALLWAR_MATCH_SEED="$SEED" BALLWAR_MATCH_SECONDS="$TOTAL" BALLWAR_TEST_SPEED=1)
for key in BALLWAR_ENTITY_MODE BALLWAR_FORTRESS_LAYOUT BALLWAR_FIXTURE_KIND \
  BALLWAR_FIXTURE_TICK BALLWAR_FIXTURE_WALL BALLWAR_FIXTURE_HP \
  BALLWAR_TEST_PALETTE BALLWAR_RESERVE_LAB BALLWAR_RESERVE_PRESET BALLWAR_RESERVE_INCOME \
  BALLWAR_CONSTRUCTION_LAB BALLWAR_DEVELOPMENT_LAB BALLWAR_DEV_POST_TICK \
  BALLWAR_DEV_PRICE_MODE BALLWAR_TELEM_AT BALLWAR_AI_LAB BALLWAR_AI_PERSONALITIES \
  BALLWAR_AI_PROFILE BALLWAR_AI_FIXTURE BALLWAR_INDUSTRIALIZATION \
  BALLWAR_AI_TRACE; do
  if [[ -n "${!key:-}" ]]; then
    COMMON+=("$key=${!key}")
  fi
done
if [[ -n "${BALLWAR_DETAIL_FROM:-}" ]]; then
  COMMON+=("BALLWAR_DETAIL_FROM=$BALLWAR_DETAIL_FROM" "BALLWAR_DETAIL_TO=${BALLWAR_DETAIL_TO:-$BALLWAR_DETAIL_FROM}")
fi
if [[ -n "${BALLWAR_T21_TRACE:-}" ]]; then
  COMMON+=("BALLWAR_T21_TRACE=$BALLWAR_T21_TRACE")
fi

echo "[xproc] baseline  ${TOTAL}s"
run "$BASE_DIR" BALLWAR_PROBE_TOKEN="${BASE_DIR##*/}" "${COMMON[@]}" \
  BALLWAR_TRACE_LABEL="${PREFIX}_base" > "$BASE_DIR/probe.log" 2>&1
echo "[xproc] baseline rc=$?"

echo "[xproc] save at ${SAVE_AT}s (process A)"
SAVE_ENV=()
if [[ -z "${BALLWAR_SAVE_WHEN:-}" ]]; then
  SAVE_ENV+=("BALLWAR_SAVE_ONLY_AT=$SAVE_AT")
else
  SAVE_ENV+=("BALLWAR_SAVE_WHEN=$BALLWAR_SAVE_WHEN")
  if [[ -n "${BALLWAR_SAVE_MIN_AT:-}" ]]; then
    SAVE_ENV+=("BALLWAR_SAVE_MIN_AT=$BALLWAR_SAVE_MIN_AT")
  fi
fi
if [[ ${#SAVE_ENV[@]} -gt 0 ]]; then
  run "$PAIR_DIR" BALLWAR_PROBE_TOKEN="${PAIR_DIR##*/}" "${COMMON[@]}" "${SAVE_ENV[@]}" \
    BALLWAR_TRACE_LABEL="${PREFIX}_save" > "$PAIR_DIR/save.log" 2>&1
else
  run "$PAIR_DIR" BALLWAR_PROBE_TOKEN="${PAIR_DIR##*/}" "${COMMON[@]}" \
    BALLWAR_TRACE_LABEL="${PREFIX}_save" > "$PAIR_DIR/save.log" 2>&1
fi
echo "[xproc] save rc=$?"

if [[ -n "${BALLWAR_FIXTURE_KIND:-}" ]]; then
  FIX_TICK="${BALLWAR_FIXTURE_TICK:-0}"
  SAVE_TICK=$(( ${SAVE_AT%.*} * 60 ))
  if [[ "$FIX_TICK" -le "$SAVE_TICK" ]] && ! grep -q 'FIXTURE_APPLY' "$PAIR_DIR/save.log"; then
    echo "[xproc] fixture requested before the save but never applied"
    tail -40 "$PAIR_DIR/save.log"
    exit 6
  fi
  if grep -Eq 'FIXTURE_FAIL|fixture_failed' "$PAIR_DIR/save.log"; then
    echo "[xproc] fixture target state failed"
    grep -E 'FIXTURE_FAIL|fixture_failed|FAIL' "$PAIR_DIR/save.log" | tail -20
    exit 6
  fi
fi

CUT_TICK="$(grep -o '\[T21CUT\] tick=[0-9]*' "$PAIR_DIR/save.log" | tail -1 | cut -d= -f2)"
if [[ -z "$CUT_TICK" ]]; then
  echo "[xproc] save process did not report a cut tick"
  tail -40 "$PAIR_DIR/save.log"
  exit 4
fi

printf '%s' "${PAIR_DIR##*/}" > "$PAIR_DIR/.ballwar-probe-resume"
START_TICK="$CUT_TICK"
echo "[xproc] continue (process B, cold start at tick $START_TICK)"
run "$PAIR_DIR" BALLWAR_PROBE_TOKEN="${PAIR_DIR##*/}" "${COMMON[@]}" \
  BALLWAR_CONTINUE_SAVED=1 BALLWAR_START_TICK="$START_TICK" \
  BALLWAR_TRACE_LABEL="${PREFIX}_resume" > "$PAIR_DIR/resume.log" 2>&1
echo "[xproc] continue rc=$?"
if grep -Eq '存档恢复失败|恢复失败|ABORT|ERROR: continue aborted' "$PAIR_DIR/resume.log"; then
  echo "[xproc] restore aborted; refusing to compare"
  tail -40 "$PAIR_DIR/resume.log"
  exit 5
fi

# G5-A1: the bounded observation window is AI input, so the cold process must
# reproduce the save-cut window byte for byte, not just the bullet trace.
CUT_TELEM="$(grep -o '\[TELEM\] cut .*' "$PAIR_DIR/save.log" | tail -1 | sed 's/^\[TELEM\] cut probe_tick=[0-9]* //')"
RESUME_TELEM="$(grep -o '\[TELEM\] resume .*' "$PAIR_DIR/resume.log" | tail -1 | sed 's/^\[TELEM\] resume probe_tick=[0-9]* //')"
if [[ -z "$CUT_TELEM" || -z "$RESUME_TELEM" ]]; then
  echo "[xproc] telemetry window evidence is missing; refusing to pass"
  echo "  cut:    ${CUT_TELEM:-<none>}"
  echo "  resume: ${RESUME_TELEM:-<none>}"
  exit 8
fi
if [[ "$CUT_TELEM" != "$RESUME_TELEM" ]]; then
  echo "[xproc] TELEMETRY WINDOW MISMATCH"
  echo "  cut:    $CUT_TELEM"
  echo "  resume: $RESUME_TELEM"
  exit 7
fi
echo "[xproc] TELEMETRY WINDOW MATCH"

# Compare the window after the cut as well: the restored run must keep producing
# the same samples as the uninterrupted run, not merely replay the saved one.
if [[ -n "${BALLWAR_TELEM_AT:-}" ]]; then
  IFS=',' read -ra TELEM_TICKS <<< "$BALLWAR_TELEM_AT"
  for tick in "${TELEM_TICKS[@]}"; do
    base_line="$(grep -F "[TELEM] at tick=$tick " "$BASE_DIR/probe.log" | tail -1)"
    resume_line="$(grep -F "[TELEM] at tick=$tick " "$PAIR_DIR/resume.log" | tail -1)"
    base_json="${base_line#\[TELEM\] at tick=$tick }"
    resume_json="${resume_line#\[TELEM\] at tick=$tick }"
    if [[ -z "$base_line" || -z "$resume_line" ]]; then
      echo "[xproc] telemetry tail missing at tick $tick"
      echo "  base:   ${base_line:-<none>}"
      echo "  resume: ${resume_line:-<none>}"
      exit 8
    fi
    if [[ "$base_json" != "$resume_json" ]]; then
      echo "[xproc] TELEMETRY TAIL MISMATCH at tick $tick"
      echo "  base:   $base_json"
      echo "  resume: $resume_json"
      exit 7
    fi
  done
  echo "[xproc] TELEMETRY TAIL MATCH"
fi

# G5-A2: with real AI controllers every decision from the cut onward must match,
# including goals, scores, actions and charges.
if [[ "${BALLWAR_AI_LAB:-0}" == "1" ]]; then
  CUT_AI_TICK="$(printf '%s' "$CUT_TELEM" | sed -n 's/.*"tick":\([0-9][0-9]*\).*/\1/p')"
  if [[ -z "$CUT_AI_TICK" ]]; then
    echo "[xproc] AI decision trace has no cut tick"
    exit 8
  fi
  awk -v cut="$CUT_AI_TICK" '/^\[AI\] tick=/{split($2,a,"="); if (a[2] >= cut) print}' \
    "$BASE_DIR/probe.log" > "$PAIR_DIR/ai_base.log"
  grep '^\[AI\]' "$PAIR_DIR/resume.log" > "$PAIR_DIR/ai_resume.log" || true
  if [[ ! -s "$PAIR_DIR/ai_base.log" || ! -s "$PAIR_DIR/ai_resume.log" ]]; then
    echo "[xproc] AI decision trace is missing; refusing to pass"
    exit 8
  fi
  if ! diff -q "$PAIR_DIR/ai_base.log" "$PAIR_DIR/ai_resume.log" > /dev/null; then
    echo "[xproc] AI DECISION MISMATCH"
    diff -u "$PAIR_DIR/ai_base.log" "$PAIR_DIR/ai_resume.log" | head -30
    exit 7
  fi
  echo "[xproc] AI DECISION MATCH ($(wc -l < "$PAIR_DIR/ai_resume.log") rounds from tick $CUT_AI_TICK)"
fi

BASE_TRACE="$(ls "$BASE_DIR"/Godot/app_userdata/*/trace_"${PREFIX}_base".tsv 2>/dev/null | head -1)"
RESUME_TRACE="$(ls "$PAIR_DIR"/Godot/app_userdata/*/trace_"${PREFIX}_resume".tsv 2>/dev/null | head -1)"
if [[ -z "$BASE_TRACE" || -z "$RESUME_TRACE" ]]; then
  echo "[xproc] missing trace files"
  echo "  baseline: $BASE_DIR/probe.log"
  echo "  save    : $PAIR_DIR/save.log"
  echo "  continue: $PAIR_DIR/resume.log"
  exit 3
fi

echo "[xproc] compare"
bash "$HERE/compare_traces.sh" "$BASE_TRACE" "$RESUME_TRACE"
rc=$?
echo "[xproc] base=$BASE_DIR"
echo "[xproc] pair=$PAIR_DIR"
exit "$rc"
