extends SceneTree

# G4-C3: construction natural-match probe.
#
# A: no construction, normal multiplier.
# B: materials mode, build at the own cell farthest from the map centre, then
#    close materials mode.
# C: materials mode, build at the own cell closest to the map centre, then
#    close materials mode. This is a "centre-near" deployment, not an actual
#    front-line detection algorithm.
#
# The site rule is fixed before the run and depends only on current ownership,
# turret clearance and map geometry; it never looks at the outcome.
#
# Usage:
#   G4C_POLICY=A|B|C G4C_SEED=20001 G4C_SECONDS=300 \
#   godot --headless --fixed-fps 60 --path . \
#   --script res://tools/tests/construction_natural.gd

const MainScene = preload("res://scripts/Main.gd")
const GRID: int = 40

var _main = null
var _policy: String = "A"
var _ticks: int = 0
var _elapsed: float = 0.0
var _material_hits: Array = [[], [], [], []]
var _foregone: Array = [0, 0, 0, 0]
var _first_affordable: Array = [-1.0, -1.0, -1.0, -1.0]
var _first_build: Array = [-1.0, -1.0, -1.0, -1.0]
var _gate_off_t: Array = [-1.0, -1.0, -1.0, -1.0]
var _aux_ids: Array = [0, 0, 0, 0]
var _build_attempts: Array = [0, 0, 0, 0]
var _build_fail: Array = [{}, {}, {}, {}]
var _build_events: Array = []
var _primary_destroyed_t: Array = [-1.0, -1.0, -1.0, -1.0]
var _aux_destroyed_t: Array = [-1.0, -1.0, -1.0, -1.0]
var _eliminated_t: Array = [-1.0, -1.0, -1.0, -1.0]
var _shot_samples: Array = []
var _territory_samples: Array = []
var _attempt_cooldown: Array = [0, 0, 0, 0]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_policy = _env_string("G4C_POLICY", "A").strip_edges().to_upper()
	if not _policy in ["A", "B", "C"]:
		printerr("[G4C] G4C_POLICY must be A|B|C")
		quit(2)
		return
	var seed_value: int = _env_int("G4C_SEED", 20001)
	var seconds: float = _env_float("G4C_SECONDS", 300.0)
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)

	_main = MainScene.new()
	_main.name = "G4CConstructionProbe"
	_main.match_seed = seed_value
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = maxi(5, int(ceil(seconds / 60.0)))
	_main.selected_save_slot = 7
	get_root().add_child(_main)
	await process_frame
	await process_frame

	if not _main.start_construction_lab(GRID):
		printerr("[G4C] construction lab failed to start")
		quit(3)
		return
	for faction_id in range(4):
		var chamber = _main.runtime.chambers.get(faction_id)
		if chamber != null and is_instance_valid(chamber):
			chamber.gate_hit.connect(_on_gate_hit)
	if _policy in ["B", "C"]:
		for faction_id in range(4):
			_main._toggle_construction_gate(faction_id)

	var initial_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var initial_serial: int = int(_main.runtime.bullet_pool.next_spawn_serial)
	var total_ticks: int = int(round(seconds * 60.0))
	while _ticks < total_ticks:
		await physics_frame
		if _main == null or not is_instance_valid(_main):
			break
		_ticks += 1
		_elapsed = float(_main.game_elapsed_time)
		_track_destroyed()
		if _ticks % 6 == 0:
			_script_builds()
		if _ticks % 60 == 0:
			_sample()
		if bool(_main.is_game_over):
			break

	var end_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var result: Dictionary = {
		"policy": _policy,
		"seed": seed_value,
		"requested_seconds": seconds,
		"ticks": _ticks,
		"elapsed_seconds": snappedf(_elapsed, 0.01),
		"ended_early": bool(_main.is_game_over),
		"spawned": maxi(0, int(_main.runtime.bullet_pool.next_spawn_serial) - initial_serial),
		"territory_end": _counts_array(end_counts),
		"territory_delta": _delta_array(initial_counts, end_counts),
		"health_end": _counts_array(_health_snapshot()),
		"live_counts": _live_counts(),
		"per_faction": _per_faction_report(),
		"build_events": _build_events,
		"shot_curve": _shot_samples,
		"territory_curve": _territory_samples,
	}
	print("[G4C] " + JSON.stringify(result))
	quit(0)


func _on_gate_hit(faction_id: int, gate_kind: String, pending_before: int, award: int, _ball_id: int) -> void:
	if gate_kind != "materials":
		return
	var now: float = snappedf(float(_main.game_elapsed_time), 0.01)
	_material_hits[faction_id].append(now)
	var multiplier: int = GameConfig.get_gate_multiplier()
	var max_pending: int = GameConfig.get_max_pending_count()
	_foregone[faction_id] += mini(pending_before * multiplier, max_pending) - pending_before


func _script_builds() -> void:
	if _policy == "A" or _main == null or not is_instance_valid(_main):
		return
	var state: ConstructionState = _main.runtime.construction
	if state == null:
		return
	for faction_id in range(4):
		if int(_aux_ids[faction_id]) > 0:
			continue
		_attempt_cooldown[faction_id] -= 1
		if _attempt_cooldown[faction_id] > 0:
			continue
		var balance: int = state.balance(faction_id)
		if balance >= ConstructionState.COST and float(_first_affordable[faction_id]) < 0.0:
			_first_affordable[faction_id] = _elapsed
		if balance < ConstructionState.COST:
			continue
		_build_attempts[faction_id] += 1
		_attempt_cooldown[faction_id] = 12
		var cell: Vector2i = _choose_site(faction_id, _policy == "C")
		if cell.x < 0:
			_bump_fail(faction_id, "no_site")
			continue
		var issue: String = _main._construction_site_issue(faction_id, cell)
		if not issue.is_empty():
			_bump_fail(faction_id, issue)
			continue
		if _main._try_build_auxiliary(faction_id, cell):
			var aux_id: int = state.auxiliary_id(faction_id)
			_aux_ids[faction_id] = aux_id
			_first_build[faction_id] = _elapsed
			_gate_off_t[faction_id] = _elapsed
			var field: Battlefield = _main.runtime.battlefield
			var map_center := Vector2.ONE * float(field.grid_size * field.cell_size) * 0.5
			var local := (Vector2(cell) + Vector2(0.5, 0.5)) * float(field.cell_size)
			_build_events.append({
				"faction": faction_id,
				"t": snappedf(_elapsed, 0.01),
				"cell": [cell.x, cell.y],
				"distance_to_center": snappedf(local.distance_to(map_center), 0.01),
				"aux_id": aux_id,
			})
		else:
			_bump_fail(faction_id, "build_refused")


func _choose_site(faction_id: int, front: bool) -> Vector2i:
	var field: Battlefield = _main.runtime.battlefield
	var map_size: float = float(field.grid_size * field.cell_size)
	var map_center := Vector2.ONE * map_size * 0.5
	var best := Vector2i(-1, -1)
	var best_score: float = INF if front else -1.0
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			var cell := Vector2i(x, y)
			if not _main._construction_site_issue(faction_id, cell).is_empty():
				continue
			var local := (Vector2(cell) + Vector2(0.5, 0.5)) * float(field.cell_size)
			var score: float = local.distance_squared_to(map_center)
			if front:
				if score < best_score:
					best_score = score
					best = cell
			else:
				if score > best_score:
					best_score = score
					best = cell
	return best


func _bump_fail(faction_id: int, reason: String) -> void:
	_build_fail[faction_id][reason] = int(_build_fail[faction_id].get(reason, 0)) + 1


func _track_destroyed() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	for faction_id in range(4):
		var primary: Turret = _main.runtime.turret_roster.entity(faction_id + 1)
		if primary != null and is_instance_valid(primary) and primary.is_destroyed and float(_primary_destroyed_t[faction_id]) < 0.0:
			_primary_destroyed_t[faction_id] = _elapsed
		var aux_id: int = int(_aux_ids[faction_id])
		if aux_id > 0:
			var aux = _main.runtime.turret_roster.entity(aux_id)
			if aux != null and is_instance_valid(aux) and aux.is_destroyed and float(_aux_destroyed_t[faction_id]) < 0.0:
				_aux_destroyed_t[faction_id] = _elapsed
		var chamber = _main.runtime.chambers.get(faction_id)
		if chamber != null and is_instance_valid(chamber) and chamber.is_damaged and float(_eliminated_t[faction_id]) < 0.0:
			_eliminated_t[faction_id] = _elapsed


func _sample() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	var now: float = snappedf(_elapsed, 0.01)
	var shots: Array = []
	for faction_id in range(4):
		var primary: Turret = _main.runtime.turret_roster.entity(faction_id + 1)
		var aux_id: int = int(_aux_ids[faction_id])
		var aux = _main.runtime.turret_roster.entity(aux_id) if aux_id > 0 else null
		shots.append([
			int(primary.shots_fired_total) if primary != null and is_instance_valid(primary) else 0,
			int(aux.shots_fired_total) if aux != null and is_instance_valid(aux) else 0,
		])
	_shot_samples.append([now, shots])
	var counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	_territory_samples.append([now, _counts_array(counts)])


func _per_faction_report() -> Array:
	var out: Array = []
	if _main == null or not is_instance_valid(_main) or _main.runtime.construction == null:
		return out
	var state: ConstructionState = _main.runtime.construction
	for faction_id in range(4):
		var primary: Turret = _main.runtime.turret_roster.entity(faction_id + 1)
		var aux_id: int = state.auxiliary_id(faction_id)
		var aux = _main.runtime.turret_roster.entity(aux_id) if aux_id > 0 else null
		var primary_destroyed: float = float(_primary_destroyed_t[faction_id])
		var eliminated: float = float(_eliminated_t[faction_id])
		var survival_after_primary: float = -1.0
		if primary_destroyed >= 0.0:
			if eliminated >= 0.0:
				survival_after_primary = maxf(0.0, eliminated - primary_destroyed)
			else:
				survival_after_primary = maxf(0.0, _elapsed - primary_destroyed)
		var hits: Array = _material_hits[faction_id]
		out.append({
			"faction": faction_id,
			"first_affordable_t": _first_affordable[faction_id],
			"first_build_t": _first_build[faction_id],
			"gate_off_t": _gate_off_t[faction_id],
			"build_attempts": _build_attempts[faction_id],
			"build_fail": _build_fail[faction_id].duplicate(),
			"aux_id": aux_id,
			"material_hits_total": hits.size(),
			"material_hits_60": _count_before(hits, 60.0),
			"material_hits_120": _count_before(hits, 120.0),
			"material_hits_150": _count_before(hits, 150.0),
			"foregone_pending_total": _foregone[faction_id],
			"balance_end": state.balance(faction_id),
			"primary_shots": int(primary.shots_fired_total) if primary != null and is_instance_valid(primary) else -1,
			"aux_shots": int(aux.shots_fired_total) if aux != null and is_instance_valid(aux) else 0,
			"primary_health": int(primary.health) if primary != null and is_instance_valid(primary) else -1,
			"aux_health": int(aux.health) if aux != null and is_instance_valid(aux) else -1,
			"aux_max_health": int(aux.max_health) if aux != null and is_instance_valid(aux) else -1,
			"faction_health_total": _faction_health_total(faction_id),
			"primary_destroyed_t": primary_destroyed,
			"aux_destroyed_t": float(_aux_destroyed_t[faction_id]),
			"eliminated_t": eliminated,
			"survival_after_primary_s": snappedf(survival_after_primary, 0.01),
		})
	return out


func _count_before(times: Array, limit: float) -> int:
	var count: int = 0
	for value in times:
		if float(value) <= limit:
			count += 1
	return count


func _health_snapshot() -> Dictionary:
	var out: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	if _main == null or not is_instance_valid(_main) or _main.runtime == null:
		return out
	for faction_id in range(4):
		out[faction_id] = _faction_health_total(faction_id)
	return out


func _faction_health_total(faction_id: int) -> int:
	var total: int = 0
	if _main == null or not is_instance_valid(_main) or _main.runtime == null:
		return 0
	for turret in _main.runtime.combat_turrets.values():
		if turret == null or not is_instance_valid(turret):
			continue
		if int(turret.faction_id) == faction_id:
			total += maxi(0, int(turret.health))
	return total


func _live_counts() -> Array:
	var out: Array = [0, 0, 0, 0]
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or _main.runtime.turret_roster == null:
		return out
	for faction_id in range(4):
		out[faction_id] = _main.runtime.turret_roster.live_ids(faction_id).size()
	return out


func _counts_array(counts: Dictionary) -> Array:
	return [int(counts.get(0, 0)), int(counts.get(1, 0)), int(counts.get(2, 0)), int(counts.get(3, 0))]


func _delta_array(before: Dictionary, after: Dictionary) -> Array:
	var out: Array = []
	for faction_id in range(4):
		out.append(int(after.get(faction_id, 0)) - int(before.get(faction_id, 0)))
	return out


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var value: String = OS.get_environment(key).strip_edges()
	return float(value) if value.is_valid_float() else fallback
