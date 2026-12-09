extends SceneTree

# G4-D3: combined-development mixed-strategy probe.
#
# Four fixed strategies compete in one match. Every strategy occupies each
# faction slot three times across the 12-game matrix (3 seeds x 4 geometric
# rotations), so initial position and faction-bound RNG streams are averaged out.
#
# Strategy assignment is in faction-slot order [BLUE, RED, GREEN, YELLOW], which
# is the corner order [top-left, top-right, bottom-left, bottom-right]. A 90
# degree clockwise board rotation maps TL->TR->BR->BL->TL.
#
# Usage:
#   G4D_SEED=20001 G4D_ROTATION=0 G4D_SECONDS=300 \
#   godot --headless --fixed-fps 60 --path . \
#   --script res://tools/tests/development_natural.gd

const MainScene = preload("res://scripts/Main.gd")
const GRID: int = 40
const DECISION_INTERVAL: int = 6      # 0.1 s, identical for every strategy
const SAMPLE_INTERVAL: int = 60       # 1 s

const STRATEGY_PRODUCTION := "P"
const STRATEGY_RESERVE_BALL := "R1"
const STRATEGY_RESERVE_BLAST := "R2"
const STRATEGY_DEFENSE := "D"

var _main = null
var _seed: int = 20001
var _rotation: int = 0
var _seconds: float = 300.0
var _add_ball_price: int = 50
var _lucky_blast_price: int = 100
var _ticks: int = 0
var _elapsed: float = 0.0

var _layout: Array = []
var _strategy_by_faction: Array = ["P", "P", "P", "P"]
var _done: Array = [true, true, true, true]
var _first_affordable: Array = [-1.0, -1.0, -1.0, -1.0]
var _first_action: Array = [-1.0, -1.0, -1.0, -1.0]
var _action_kind: Array = ["", "", "", ""]
var _return_to_production: Array = [-1.0, -1.0, -1.0, -1.0]
var _action_attempts: Array = [0, 0, 0, 0]
var _action_fail: Array = [{}, {}, {}, {}]
var _mode_switches: Array = [[], [], [], []]
var _aux_ids: Array = [0, 0, 0, 0]
var _aux_cells: Array = [[-1, -1], [-1, -1], [-1, -1], [-1, -1]]
var _aux_distance: Array = [-1.0, -1.0, -1.0, -1.0]
var _reserve_hits: Array = [0, 0, 0, 0]
var _material_hits: Array = [0, 0, 0, 0]
var _foregone: Array = [0, 0, 0, 0]
var _first_reserve_hit: Array = [-1.0, -1.0, -1.0, -1.0]
var _first_material_hit: Array = [-1.0, -1.0, -1.0, -1.0]
var _primary_destroyed_t: Array = [-1.0, -1.0, -1.0, -1.0]
var _aux_destroyed_t: Array = [-1.0, -1.0, -1.0, -1.0]
var _eliminated_t: Array = [-1.0, -1.0, -1.0, -1.0]
var _shot_samples: Array = []
var _territory_samples: Array = []
var _ball_samples: Array = []
var _blast_records: Array = []
var _pending_blasts: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_seed = _env_int("G4D_SEED", 20001)
	_rotation = clampi(_env_int("G4D_ROTATION", 0), 0, 3)
	_seconds = _env_float("G4D_SECONDS", 300.0)
	_add_ball_price = _env_int("G4D_ADD_BALL_PRICE", 50)
	_lucky_blast_price = _env_int("G4D_LUCKY_BLAST_PRICE", 100)
	if not DevelopmentState.is_valid_add_ball_price(_add_ball_price):
		printerr("[G4D] G4D_ADD_BALL_PRICE must be 50 or 80")
		quit(2)
		return
	if not DevelopmentState.is_valid_lucky_blast_price(_lucky_blast_price):
		printerr("[G4D] G4D_LUCKY_BLAST_PRICE must be 100 or 70")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)

	_layout = _rotated_layout(_seed, _rotation)
	_strategy_by_faction = _layout.duplicate()

	_main = MainScene.new()
	_main.name = "G4DDevelopmentProbe"
	_main.match_seed = _seed
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	# The 300 s window is an observation cutoff, not the match limit: keep a
	# longer limit so a natural elimination can end a game before 300 s.
	_main.selected_time_limit_minutes = maxi(10, int(ceil(_seconds / 60.0)) + 5)
	_main.selected_save_slot = 7
	get_root().add_child(_main)
	await process_frame
	await process_frame

	if not _main.start_development_lab(GRID, _add_ball_price, _lucky_blast_price):
		printerr("[G4D] development lab failed to start")
		quit(3)
		return

	_done = [true, true, true, true]
	for faction_id in range(4):
		var strategy: String = String(_strategy_by_faction[faction_id])
		match strategy:
			STRATEGY_RESERVE_BALL, STRATEGY_RESERVE_BLAST:
				_main.set_development_mode(faction_id, int(DevelopmentState.Mode.RESERVE))
				_done[faction_id] = false
			STRATEGY_DEFENSE:
				_main.set_development_mode(faction_id, int(DevelopmentState.Mode.CONSTRUCTION))
				_done[faction_id] = false
			_:
				_done[faction_id] = true
		_mode_switches[faction_id].append([0.0, _main.runtime.development.mode(faction_id)])

	for faction_id in range(4):
		var chamber = _main.runtime.chambers.get(faction_id)
		if chamber != null and is_instance_valid(chamber):
			chamber.gate_hit.connect(_on_gate_hit)

	var initial_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var initial_serial: int = int(_main.runtime.bullet_pool.next_spawn_serial)
	var total_ticks: int = int(round(_seconds * 60.0))
	while _ticks < total_ticks:
		await physics_frame
		if _main == null or not is_instance_valid(_main):
			break
		_ticks += 1
		_elapsed = float(_main.game_elapsed_time)
		_track_destroyed()
		_update_blast_retention()
		if _ticks % DECISION_INTERVAL == 0:
			_script_step()
		if _ticks % SAMPLE_INTERVAL == 0:
			_sample()
		if bool(_main.is_game_over):
			break

	var end_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var winner_text: String = ""
	var winner_label = _main._hud_ref("winner_label")
	if winner_label != null and is_instance_valid(winner_label):
		winner_text = String(winner_label.text)
	var leader: int = _argmax_counts(end_counts)
	var result: Dictionary = {
		"seed": _seed,
		"rotation": _rotation,
		"layout": _layout,
		"add_ball_price": _add_ball_price,
		"lucky_blast_price": _lucky_blast_price,
		"requested_seconds": _seconds,
		"ticks": _ticks,
		"elapsed_seconds": snappedf(_elapsed, 0.01),
		"ended_early": bool(_main.is_game_over),
		"winner_text": winner_text,
		"leader_at_cutoff": leader,
		"spawned": maxi(0, int(_main.runtime.bullet_pool.next_spawn_serial) - initial_serial),
		"territory_end": _counts_array(end_counts),
		"territory_delta": _delta_array(initial_counts, end_counts),
		"live_counts": _live_counts(),
		"per_faction": _per_faction_report(),
		"blast_records": _blast_records,
		"shot_curve": _shot_samples,
		"territory_curve": _territory_samples,
		"ball_curve": _ball_samples,
	}
	print("[G4D] " + JSON.stringify(result))
	await _shutdown()
	quit(0)


func _shutdown() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	var audio = _main.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.12).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null


func _base_layout(seed_value: int) -> Array:
	match seed_value:
		20001:
			return ["P", "R1", "R2", "D"]
		20002:
			return ["P", "R1", "D", "R2"]
		20003:
			return ["P", "R2", "D", "R1"]
	return ["P", "R1", "R2", "D"]


# 90 degree clockwise corner rotation: TL(0)->TR(1)->BR(3)->BL(2)->TL(0).
# Assignment arrays are indexed by faction slot, so moving a strategy from corner
# i to rot(i) means new[rot(i)] = old[i].
func _rotated_layout(seed_value: int, rotation: int) -> Array:
	var current: Array = _base_layout(seed_value).duplicate()
	var rot: Array = [1, 3, 0, 2]
	for step in range(rotation):
		var next: Array = ["", "", "", ""]
		for old_index in range(4):
			next[int(rot[old_index])] = current[old_index]
		current = next
	return current


func _on_gate_hit(faction_id: int, gate_kind: String, pending_before: int, _award: int, _ball_id: int) -> void:
	var now: float = snappedf(float(_main.game_elapsed_time), 0.01)
	if gate_kind == "reserve":
		_reserve_hits[faction_id] += 1
		if float(_first_reserve_hit[faction_id]) < 0.0:
			_first_reserve_hit[faction_id] = now
		_count_foregone(faction_id, pending_before)
	elif gate_kind == "materials":
		_material_hits[faction_id] += 1
		if float(_first_material_hit[faction_id]) < 0.0:
			_first_material_hit[faction_id] = now
		_count_foregone(faction_id, pending_before)


func _count_foregone(faction_id: int, pending_before: int) -> void:
	var multiplier: int = GameConfig.get_gate_multiplier()
	var max_pending: int = GameConfig.get_max_pending_count()
	_foregone[faction_id] += mini(pending_before * multiplier, max_pending) - pending_before


func _script_step() -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime.development == null:
		return
	var development: DevelopmentState = _main.runtime.development
	for faction_id in range(4):
		if bool(_done[faction_id]):
			continue
		var strategy: String = String(_strategy_by_faction[faction_id])
		match strategy:
			STRATEGY_RESERVE_BALL:
				_try_reserve_ball(faction_id, development)
			STRATEGY_RESERVE_BLAST:
				_try_reserve_blast(faction_id, development)
			STRATEGY_DEFENSE:
				_try_defense_build(faction_id, development)


func _try_reserve_ball(faction_id: int, development: DevelopmentState) -> void:
	var cost: int = development.reserve.add_ball_cost()
	var balance: int = development.reserve_balance(faction_id)
	if balance >= cost and float(_first_affordable[faction_id]) < 0.0:
		_first_affordable[faction_id] = _elapsed
	if balance < cost:
		return
	_action_attempts[faction_id] += 1
	if _main._buy_add_ball(faction_id):
		_done[faction_id] = true
		_first_action[faction_id] = _elapsed
		_action_kind[faction_id] = "add_ball"
		_return_after_purchase(faction_id)
	else:
		_bump_fail(faction_id, _main._reserve_add_ball_block(faction_id))


func _try_reserve_blast(faction_id: int, development: DevelopmentState) -> void:
	var cost: int = development.reserve.lucky_blast_cost()
	var balance: int = development.reserve_balance(faction_id)
	if balance >= cost and float(_first_affordable[faction_id]) < 0.0:
		_first_affordable[faction_id] = _elapsed
	if balance < cost:
		return
	_action_attempts[faction_id] += 1
	var owners_before: Array = _snapshot_owners()
	var changed: int = _main._buy_lucky_blast(faction_id)
	if changed > 0:
		_done[faction_id] = true
		_first_action[faction_id] = _elapsed
		_action_kind[faction_id] = "lucky_blast"
		var cells: Array = _diff_new_cells(owners_before, faction_id)
		var record: Dictionary = {
			"faction": faction_id,
			"t": snappedf(_elapsed, 0.01),
			"changed": changed,
			"cells": cells.size(),
			"cell_list": cells.duplicate(),
			"kept_10": -1,
			"kept_30": -1,
		}
		_pending_blasts.append({"faction": faction_id, "t": _elapsed, "cells": cells, "record": record})
		_blast_records.append(record)
		_return_after_purchase(faction_id)
	else:
		_bump_fail(faction_id, _main._reserve_blast_block(faction_id))


func _try_defense_build(faction_id: int, development: DevelopmentState) -> void:
	var cost: int = ConstructionState.COST
	var balance: int = development.material_balance(faction_id)
	if balance >= cost and float(_first_affordable[faction_id]) < 0.0:
		_first_affordable[faction_id] = _elapsed
	if balance < cost:
		return
	_action_attempts[faction_id] += 1
	var cell: Vector2i = _choose_farthest_site(faction_id)
	if cell.x < 0:
		_bump_fail(faction_id, "no_site")
		return
	if _main._try_build_auxiliary(faction_id, cell):
		_done[faction_id] = true
		_first_action[faction_id] = _elapsed
		_action_kind[faction_id] = "build"
		var aux_id: int = development.auxiliary_id(faction_id)
		_aux_ids[faction_id] = aux_id
		_aux_cells[faction_id] = [cell.x, cell.y]
		var field: Battlefield = _main.runtime.battlefield
		var map_center := Vector2.ONE * float(field.grid_size * field.cell_size) * 0.5
		var local := (Vector2(cell) + Vector2(0.5, 0.5)) * float(field.cell_size)
		_aux_distance[faction_id] = snappedf(local.distance_to(map_center), 0.01)
		# The build transaction already returned the faction to PRODUCTION.
		_mode_switches[faction_id].append([snappedf(_elapsed, 0.01), development.mode(faction_id)])
		_return_to_production[faction_id] = snappedf(_elapsed, 0.01)
	else:
		_bump_fail(faction_id, _main._construction_build_block(faction_id))


func _return_after_purchase(faction_id: int) -> void:
	if _main.set_development_mode(faction_id, int(DevelopmentState.Mode.PRODUCTION)):
		_mode_switches[faction_id].append([snappedf(_elapsed, 0.01), int(DevelopmentState.Mode.PRODUCTION)])
		_return_to_production[faction_id] = snappedf(_elapsed, 0.01)


func _bump_fail(faction_id: int, reason: String) -> void:
	var key: String = reason if not reason.is_empty() else "refused"
	_action_fail[faction_id][key] = int(_action_fail[faction_id].get(key, 0)) + 1


func _choose_farthest_site(faction_id: int) -> Vector2i:
	var field: Battlefield = _main.runtime.battlefield
	var map_size: float = float(field.grid_size * field.cell_size)
	var map_center := Vector2.ONE * map_size * 0.5
	var best := Vector2i(-1, -1)
	var best_score: float = -1.0
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			var cell := Vector2i(x, y)
			if not _main._construction_site_issue(faction_id, cell).is_empty():
				continue
			var local := (Vector2(cell) + Vector2(0.5, 0.5)) * float(field.cell_size)
			var score: float = local.distance_squared_to(map_center)
			if score > best_score:
				best_score = score
				best = cell
	return best


func _snapshot_owners() -> Array:
	var field: Battlefield = _main.runtime.battlefield
	var copy: Array = []
	for x in range(field.grid_size):
		var column: Array = []
		for y in range(field.grid_size):
			column.append(int(field.owners[x][y]))
		copy.append(column)
	return copy


func _diff_new_cells(owners_before: Array, faction_id: int) -> Array:
	var field: Battlefield = _main.runtime.battlefield
	var cells: Array = []
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			if int(field.owners[x][y]) != faction_id:
				continue
			if int(owners_before[x][y]) == faction_id:
				continue
			cells.append([x, y])
	return cells


func _update_blast_retention() -> void:
	if _pending_blasts.is_empty():
		return
	var field: Battlefield = _main.runtime.battlefield
	var keep: Array = []
	for entry in _pending_blasts:
		var record: Dictionary = entry["record"]
		var age: float = _elapsed - float(entry["t"])
		if int(record.get("kept_10", -1)) < 0 and age >= 10.0:
			record["kept_10"] = _count_owned(field, entry["cells"], int(entry["faction"]))
		if int(record.get("kept_30", -1)) < 0 and age >= 30.0:
			record["kept_30"] = _count_owned(field, entry["cells"], int(entry["faction"]))
		if int(record.get("kept_10", -1)) < 0 or int(record.get("kept_30", -1)) < 0:
			keep.append(entry)
	_pending_blasts = keep


func _count_owned(field: Battlefield, cells: Array, faction_id: int) -> int:
	var total: int = 0
	for cell in cells:
		var x: int = int(cell[0])
		var y: int = int(cell[1])
		if int(field.owners[x][y]) == faction_id:
			total += 1
	return total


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
	var balls: Array = []
	for faction_id in range(4):
		var primary: Turret = _main.runtime.turret_roster.entity(faction_id + 1)
		var aux_id: int = int(_aux_ids[faction_id])
		var aux = _main.runtime.turret_roster.entity(aux_id) if aux_id > 0 else null
		shots.append([
			int(primary.shots_fired_total) if primary != null and is_instance_valid(primary) else 0,
			int(aux.shots_fired_total) if aux != null and is_instance_valid(aux) else 0,
		])
		var chamber = _main.runtime.chambers.get(faction_id)
		balls.append(chamber.balls.size() if chamber != null and is_instance_valid(chamber) else 0)
	_shot_samples.append([now, shots])
	_ball_samples.append([now, balls])
	var counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	_territory_samples.append([now, _counts_array(counts)])


func _per_faction_report() -> Array:
	var out: Array = []
	if _main == null or not is_instance_valid(_main) or _main.runtime.development == null:
		return out
	var development: DevelopmentState = _main.runtime.development
	for faction_id in range(4):
		var primary: Turret = _main.runtime.turret_roster.entity(faction_id + 1)
		var aux_id: int = int(_aux_ids[faction_id])
		var aux = _main.runtime.turret_roster.entity(aux_id) if aux_id > 0 else null
		var primary_destroyed: float = float(_primary_destroyed_t[faction_id])
		var eliminated: float = float(_eliminated_t[faction_id])
		var survival_after_primary: float = -1.0
		if primary_destroyed >= 0.0:
			if eliminated >= 0.0:
				survival_after_primary = maxf(0.0, eliminated - primary_destroyed)
			else:
				survival_after_primary = maxf(0.0, _elapsed - primary_destroyed)
		var chamber = _main.runtime.chambers.get(faction_id)
		out.append({
			"faction": faction_id,
			"strategy": String(_strategy_by_faction[faction_id]),
			"mode_switches": _mode_switches[faction_id],
			"first_affordable_t": _first_affordable[faction_id],
			"first_action_t": _first_action[faction_id],
			"action_kind": _action_kind[faction_id],
			"return_to_production_t": _return_to_production[faction_id],
			"action_attempts": _action_attempts[faction_id],
			"action_fail": _action_fail[faction_id].duplicate(),
			"reserve_hits": _reserve_hits[faction_id],
			"material_hits": _material_hits[faction_id],
			"first_reserve_hit_t": _first_reserve_hit[faction_id],
			"first_material_hit_t": _first_material_hit[faction_id],
			"foregone_pending_total": _foregone[faction_id],
			"reserve_end": development.reserve_balance(faction_id),
			"materials_end": development.material_balance(faction_id),
			"aux_id": aux_id,
			"aux_cell": _aux_cells[faction_id],
			"aux_distance_to_center": _aux_distance[faction_id],
			"control_balls_end": chamber.balls.size() if chamber != null and is_instance_valid(chamber) else 0,
			"primary_shots": int(primary.shots_fired_total) if primary != null and is_instance_valid(primary) else -1,
			"aux_shots": int(aux.shots_fired_total) if aux != null and is_instance_valid(aux) else 0,
			"primary_health": int(primary.health) if primary != null and is_instance_valid(primary) else -1,
			"primary_damage_taken": (int(primary.max_health) - int(primary.health)) if primary != null and is_instance_valid(primary) else -1,
			"aux_health": int(aux.health) if aux != null and is_instance_valid(aux) else -1,
			"faction_health_total": _faction_health_total(faction_id),
			"primary_destroyed_t": primary_destroyed,
			"aux_destroyed_t": float(_aux_destroyed_t[faction_id]),
			"eliminated_t": eliminated,
			"survival_after_primary_s": snappedf(survival_after_primary, 0.01),
			"territory_end": 0,
		})
	var counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	for entry in out:
		entry["territory_end"] = int(counts.get(int(entry["faction"]), 0))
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


func _argmax_counts(counts: Dictionary) -> int:
	var best: int = 0
	var best_value: int = -1
	for faction_id in range(4):
		var value: int = int(counts.get(faction_id, 0))
		if value > best_value:
			best_value = value
			best = faction_id
	return best


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var value: String = OS.get_environment(key).strip_edges()
	return float(value) if value.is_valid_float() else fallback
