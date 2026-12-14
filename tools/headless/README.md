# Headless verification tools (BallWar)

Lightweight, long-lived infrastructure for validating simulation behaviour
without opening a game window or waiting real time. It runs the **same**
`Main` / `Turret` / `Bullet` / `FireSystem` / AI code as the windowed game; it
is not a second simplified simulator.

## Three layers

| Layer | Tool | Use for |
|---|---|---|
| 1. Controlled scenario | `tools/headless/headless_runner.gd` + scenario JSON | Mechanic checks: fire conservation, flood, save/load mid-state, controlled ends. Construct the state instead of waiting for it to happen naturally. |
| 2. Natural match fast-forward | Same runner without actions, `run_matrix.py` for seeds | War pacing, AI behaviour, strategic payoff, performance. |
| 3. Real windowed playtest | `win_cu.ps1` + screenshots/OCR | Input, visuals, information feedback, player decisions only. |

Most mechanic checks belong in layer 1; do not open a window for every tuning
change.

## Runner

```powershell
$env:APPDATA = "$env:TEMP\bw-iso"; $env:XDG_DATA_HOME = $env:APPDATA
$env:BALLWAR_HEADLESS_FAST = "1"           # skip presentation-only _process work
$env:BALLWAR_HEADLESS_INVARIANTS = "1"     # optional per-tick invariants (diagnostic)
$env:BALLWAR_HEADLESS_SCENARIO = "tools/headless/scenarios/flood_smoke.json"
& $godot --headless --fixed-fps 60 --audio-driver Dummy --path . -s res://tools/headless/headless_runner.gd
```

Environment overrides: `BALLWAR_HEADLESS_SEED`, `BALLWAR_HEADLESS_SECONDS`,
`BALLWAR_HEADLESS_INVARIANTS=1`, `BALLWAR_HEADLESS_FAST=1`,
`BALLWAR_HEADLESS_SCENARIO=<path>`.

Output is one `[HeadlessRunner] {json}` line: per-faction produced / regular
fired / flood fired / flood casts / inventory peak / inventory-positive time /
conservation gap, territory, active-bullet peak and average, tick time
average/max, action log, invariant checks and failures, and a final state
digest for determinism comparison.

### Scenario JSON

All keys optional; `actions` run once when `match_tick` reaches `tick`.

```json
{
  "name": "flood_smoke",
  "seed": 1798343750367,
  "seconds": 120,
  "rule": "standard",
  "play_mode": "spectate",
  "actions": [
    {"tick": 1800, "type": "add_inventory", "faction": 0, "amount": 800},
    {"tick": 1860, "type": "flood", "faction": 0},
    {"tick": 2400, "type": "cancel_flood", "faction": 0},
    {"tick": 4800, "type": "kill_faction", "faction": 3},
    {"tick": 5400, "type": "save"},
    {"tick": 5460, "type": "load"}
  ]
}
```

| Action | Effect |
|---|---|
| `add_inventory` | diagnostic injection of fire into a faction's shared inventory (stored in the same pool as normal production; use only for scenario setup) |
| `flood` | calls the normal `Main._request_fire_flood` entry with the faction's controller |
| `cancel_flood` | cancels a running cast (reserve released, inventory unchanged) |
| `kill_faction` | destroys every live turret of a faction (controlled end) |
| `save` / `load` | real save + continue flow, including restore barrier wait |

### Invariants (diagnostic mode)

Enabled with `BALLWAR_HEADLESS_INVARIANTS=1` or `"invariants": true`. Full scan
per tick; keep it off for long fast-forward runs (use incremental counters
there). Checked per tick:

- fire conservation on **logical fire**: `accepted - drawn - flood_emitted - inventory == 0`
  (stays valid when F3 aggregation makes one bullet carry several fire points;
  do not check bullet object counts)
- `0 <= inventory <= cap`, `reserved <= inventory`, reserve never grows past the
  cast total, inactive cast keeps no reserve
- active bullets `<=` cap and peak `<=` cap
- territory total `<=` grid area, no negative counts
- running war has at least two live factions; every live faction has a valid
  representative turret

Not yet checked (planned with the corresponding mechanics): alliance legality
(D1), local gravity fields (D2), aggregated bullet residual fire (F3).

## Seed matrix

```powershell
python tools/headless/run_matrix.py --godot "D:/Godot/4.7.1/Godot_v4.7.1-stable_win64_console.exe" `
  --seeds 1798343750367,20001,20002 --seconds 600 --jobs 2 --invariants --out results.jsonl
```

Each run gets an isolated `APPDATA`. `--jobs` defaults to 2 (16 GB machine);
try 4 only when idle. Parallelism improves total throughput, not single-run
latency.

## Headless fast mode

`BALLWAR_HEADLESS_FAST=1` skips presentation-only `Main._process` work (HUD
meta/fps labels, menu/fire animations). It is off by default, so headless test
runners still see the same HUD state. Physics tick, AI decisions, telemetry
that AI reads, collision, territory, RNG and timers are unchanged.

**Must stay identical**: bullet physics, collisions/territory, random streams,
AI decisions, simulation-affecting telemetry and timing.
**Skipped**: HUD refresh, UI animations, particles, trail visuals, audio playback
is already a Dummy driver in these runs.

## Determinism

The runner digest hashes tick, game-over, territory counts/owners, fire
totals, active bullet count, spawn serial and live turret state. Two runs with
the same seed and actions must print the same digest. For first-divergent-tick
tracing, `scripts/tests/MatchBaselineRunner.gd` remains the detailed probe.

## Limitations

- No rendering, input, audio or visual feedback: layer 3 is still required for
  player-facing questions.
- `save` uses save slot 5; each run has its own isolated profile.
- `add_inventory` is a test injection, not a gameplay path.
- Full invariant scans cost time; compare wall time with invariants off when
  measuring performance.
