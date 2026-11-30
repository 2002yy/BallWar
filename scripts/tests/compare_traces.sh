#!/usr/bin/env bash
# Compare two probe traces by tick id, not by row position.
# Exit 0 = every tick present in both files has the same sim_hash, and the
# overlap covers at least one tick. Termination footers are reported but the
# cross-process resume trace legitimately ends where the baseline ends.
set -uo pipefail

if [[ $# -ne 2 || ! -f "$1" || ! -f "$2" ]]; then
  echo "usage: compare_traces.sh <traceA> <traceB>" >&2
  exit 2
fi

awk -F'\t' '
  function invalid(message) {
    print "INVALID " FILENAME ":" FNR ": " message > "/dev/stderr"
    bad = 1
    exit 2
  }
  FNR == 1 { file++; if ($1 != "# tick" || $2 != "sim_hash" || NF != 13) invalid("header"); next }
  FNR == 2 { if ($0 !~ /^# NOTE:/) invalid("metadata"); next }
  $1 == "# end" { end_reason[file] = $2; end_tick[file] = $3; next }
  {
    if (NF != 13 || $1 !~ /^[0-9]+$/ || $2 !~ /^[0-9]+$/) invalid("malformed tick row")
    tick = $1 + 0
    if (tick in seen[file]) invalid("duplicate tick " tick)
    seen[file, tick] = 1
    hash[file, tick] = $2
    if (!(file in min_tick) || tick < min_tick[file]) min_tick[file] = tick
    if (!(file in max_tick) || tick > max_tick[file]) max_tick[file] = tick
  }
  END {
    if (bad) exit 2
    if (file != 2) { print "INVALID: expected two trace files" > "/dev/stderr"; exit 2 }
    overlap = 0
    first_diff = -1
    for (key in seen) {
      split(key, parts, SUBSEP)
      if (parts[1] != "1") continue
      tick = parts[2] + 0
      if (!((2, tick) in seen)) continue
      overlap++
      if (hash[1, tick] != hash[2, tick] && (first_diff < 0 || tick < first_diff)) first_diff = tick
    }
    if (overlap == 0) { print "NO OVERLAP"; exit 1 }
    if (first_diff >= 0) { printf "DIVERGES at tick %d\n", first_diff; exit 1 }
    printf "SIMULATION HASHES MATCH (ticks %d..%d on A, %d..%d on B, overlap %d)\n",
      min_tick[1], max_tick[1], min_tick[2], max_tick[2], overlap
    if (end_reason[1] != end_reason[2] && end_tick[1] != end_tick[2]) {
      printf "NOTE: termination differs: A %s@%s vs B %s@%s\n",
        end_reason[1], end_tick[1], end_reason[2], end_tick[2]
    }
  }' "$1" "$2"
