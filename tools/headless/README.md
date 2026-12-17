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

Output is one `[HeadlessRunner] {json}` line: per-faction fire accounting,
territory, active-bullet peak and average, tick time average/max, action log,
invariant checks and failures, and `state_digest_light`. Fire accounting keeps
these quantities separate:
- `initial_inventory` (map-granted starting fire, captured once after match start)
- `natural_produced` (chamber output = `accepted_total - injected_fire`)
- `injected_fire` (accepted amount from scenario `add_inventory` actions)
- `regular_drawn` (logical fire deducted from inventory by regular turrets,
  including `pending_regular_emission` / `emit_accum` still awaiting shell assembly)
- `regular_fired` / `regular_emitted` (logical fire actually carried by regular shells)
- `flood_fired`, `flood_casts`, `flood_entities`
- `remaining_inventory`, `reserved_for_flood`, `inventory_peak`,
  `inventory_positive_seconds`
- `fire_balance_gap` (epoch-aware: on a fresh match equals `initial + natural +
  injected - regular_fired - flood_fired - pending_regular_emission -
  remaining_inventory`; after save/restore the counters restart from the
  restored inventory baseline so `epoch_index > 0` and the same identity is
  checked for the post-restore epoch)

`produced` is retained as the historical `accepted_total` alias and includes
test injection; new reports should read `natural_produced`, `injected_fire` and
`initial_inventory` explicitly. F3 adds top-level `aggregation_weight`,
per-faction `regular_entities`, and `flood_entities`.

FireSystem save schema v4 records the locked gear `aggregation_weight` and
per-faction `emit_accum` / `flood_emit_budget`; v1–v3 saves still restore with
gear 1 and zero accumulators. Gear values are 1/2/4; a tail shell may carry
weight 1/2/3/4 (`FIRE_BULLET_WEIGHTS`). Bullets save `fire_weight` /
`remaining_fire` only when they differ from an ordinary 1-point shell, so W=1
save shapes stay unchanged and historical bullets default to 1/1.

**Scenario errors are explicit failures**: a missing/unreadable/invalid
scenario file, an unknown action type, or any planned action that the match
ends before reaching (early game over or tick limit) makes the run `ok: false`
and exits non-zero. `load` verifies the restored tick, inventory, reserved
shots and active-cast state against the snapshot taken at `save`; a mismatch is
a failure. `save` also reads the written payload back and records its tick.

**Diagnostics across save/restore**: FireSystem counters stay cumulative in a
process; the conservation check uses an epoch baseline rebuilt at every import
(`accepted - drawn - flood - inventory` relative to the imported inventory), so
a restore does not look like a conservation violation and is not mistaken for
lost or created fire.

### Scenario JSON

All keys optional; `actions` run once when `match_tick` reaches `tick`.
Top-level `"aggregation"` selects the match-start F3 fire aggregation gear
(1/2/4, default 1) through `FormalMatchConfig`; it is locked once the match
starts (there is no live set_aggregation action).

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
| `set_stockpile` | fire reserve target: `{"faction": 0, "enabled": true}` sets the default 512 reserve target, `false` returns to continuous fire; `{"faction": 0, "target": 256}` selects an allowed target (0/256/512/1024). Turrets fire only above the target; flood may spend it |
| `add_materials` | test-only funding of the construction-materials account (up to its cap) via the normal claim path: `{"faction": 0, "amount": 300}` |
| `add_reserve` | test-only reserve funding through the normal reserve account: `{"faction": 0, "amount": 300}` (clamped to capacity) |
| `activate_local_gravity` | D2 shared activation entry with battlefield-local center: `{"faction": 0, "x": 260, "y": 300}`; reports ok/reason/end_tick/cooldown_until/cost/radius |
| `upgrade_turret` | upgrade one concrete turret: `{"faction": 0, "target": "primary"}` or `"aux"`; uses the normal Main.upgrade_turret transaction and reports cost/level |
| `kill_faction` | destroys every live turret of a faction (controlled end) |
| `save` / `load` | real save + continue flow, including restore barrier wait; compares local_gravity state and reserve too |

### Invariants (diagnostic mode)

Enabled with `BALLWAR_HEADLESS_INVARIANTS=1` or `"invariants": true`. Full scan
per tick; keep it off for long fast-forward runs (use incremental counters
there). Checked per tick:

- fire conservation on **logical fire**: `accepted - drawn - flood_emitted - inventory == 0`
  (stays valid with F3 aggregation: drawn counts logical fire leaving inventory
  into shells or the emission accumulator; do not check bullet object counts)
- F3 emission relation: `drawn - regular_emitted - emit_accum == 0` within the
  current save/restore epoch (baselines reset at import)
- `0 <= inventory <= cap`, `reserved <= inventory`, reserve never grows past the
  cast total, inactive cast keeps no reserve; active/inactive cast pacing
  budget stays within bounds and zero when inactive
- `0 <= emit_accum <= locked gear`, and gear 1 never keeps an accumulator
- every active bullet carries a valid `fire_weight` (1/2/3/4; tail weight 3 is
  legal) and `1 <= remaining_fire <= fire_weight`
- flood per-tick logical budget is 2 points (not 2 entities); physical entity
  cap per tick and the active-bullet ceiling stay independent of weight
- active bullets `<=` cap and peak `<=` cap (entity count is the protection)
- territory total `<=` grid area, no negative counts
- running war has at least two live factions; every live faction has a valid
  representative turret
- D2 local gravity: at most one field per faction, field ownership matches its
  slot, active fields satisfy `start_tick <= match_tick <= end_tick`, and
  cooldown values stay within `match_tick + LOCAL_GRAVITY_COOLDOWN_TICKS`

Not yet checked: alliance legality (D1) has dedicated runner coverage; deep
multi-faction invariant checks wait for M1.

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

`state_digest_light` hashes tick, game-over, territory counts/owners, fire
totals, active bullet count, spawn serial and live turret state. It is a
**lightweight summary only**: it does not cover bullet positions/directions,
control balls or full RNG state, so equal digests do not prove identical
simulation state. Full determinism verification compares complete save payloads
or uses the tick-by-tick trace of `scripts/tests/MatchBaselineRunner.gd`.

FAST mode parity: the same scenario run with `BALLWAR_HEADLESS_FAST=1` and with
it unset produced the same `state_digest_light` and a byte-identical save file
(48,314 bytes, same sha256).

## Limitations

- No rendering, input, audio or visual feedback: layer 3 is still required for
  player-facing questions.
- `save` uses save slot 5; each run has its own isolated profile.
- `add_inventory` is a test injection, not a gameplay path.
- Full invariant scans cost time; compare wall time with invariants off when
  measuring performance.
- Scenario ticks are simulation ticks at 60 Hz (60 ticks = 1 second).
