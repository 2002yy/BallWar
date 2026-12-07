extends SceneTree

# G4-B2: reserve economy natural-match probe.
#
# One policy per process:
#   A immediate attack: reserve gates closed, no purchases
#   B production: gates open, buy add-ball whenever affordable
#   C burst: gates open, save for lucky blast whenever affordable
#
# Records diverted fire, queued fire, actual shots, balances, control balls,
# purchases, territory, turret damage and blast retention at +10 s / +30 s.
#
# Usage:
#   G4B_POLICY=A|B|C G4B_SEED=20001 G4B_SECONDS=300 \
#   godot --headless --fixed-fps 60 --path . \
#   --script res://tools/tests/reserve_natural.gd

const MainScene = preload("res://scripts/Main.gd")
const GRID: int = 40

var _main = null
var _policy: String = "A"
var _ticks: int = 0
var _balance_samples: Array = []
var _ball_samples: Array = []
var _blasts: Array = []
var _purchase_counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
var _add_ball_purchases: int = 0
var _blast_purchases: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_policy = _env_string("G4B_POLICY", "A").strip_edges().to_upper()
	if not _policy in ["A", "B", "C"]:
		printerr("[G4B] G4B_POLICY must be A|B|C")
		quit(2)
		return
	var seed_value: int = _env_int("G4B_SEED", 20001)
	var seconds: float = _env_float("G4B_SECONDS", 300.0)
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)

	_main = MainScene.new()
	_main.name = "G4BReserveProbe"
	_main.match_seed = seed_value
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 7
	get_root().add_child(_main)
	await process_frame
	await process_frame

	if not _main.start_reserve_lab(GRID):
		printerr("[G4B] reserve lab failed to start")
		quit(3)
		return
	if _policy in ["B", "C"]:
		for faction_id in range(4):
			_main._toggle_reserve_gate(faction_id)

	var initial_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var initial_health: Dictionary = _health_snapshot()
	var initial_serial: int = int(_main.runtime.bullet_pool.next_spawn_serial)
	var total_ticks: int = int(round(seconds * 60.0))
	while _ticks < total_ticks:
		await physics_frame
		if _main == null or not is_instance_valid(_main):
			break
		_ticks += 1
		if _ticks % 6 == 0:
			_script_purchases()
		if _ticks % 60 == 0:
			_sample()
		_update_blast_retention()
		if bool(_main.is_game_over):
			break

	_finalize_blast_retention()
	var end_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var economy = _main.runtime.reserve_economy
	var result: Dictionary = {
		"policy": _policy,
		"seed": seed_value,
		"requested_seconds": seconds,
		"ticks": _ticks,
		"elapsed_seconds": snappedf(float(_main.game_elapsed_time), 0.01),
		"ended_early": bool(_main.is_game_over),
		"diverted_total": int(_main.reserve_diverted_total),
		"queued_total": int(_main.reserve_queued_total),
		"spawned": maxi(0, int(_main.runtime.bullet_pool.next_spawn_serial) - initial_serial),
		"add_ball_purchases": _add_ball_purchases,
		"blast_purchases": _blast_purchases,
		"purchases_by_faction": _purchase_counts,
		"balances_end": _balance_array(economy),
		"gate_states": _main.runtime.reserve_gates.duplicate(),
		"territory_end": _counts_array(end_counts),
		"territory_delta": _delta_array(initial_counts, end_counts),
		"health_end": _counts_array(_health_snapshot()),
		"health_delta": _delta_array(initial_health, _health_snapshot()),
		"live_counts": _live_counts(),
		"balances_curve": _balance_samples,
		"ball_curve": _ball_samples,
		"blasts": _blasts,
	}
	var debug_end: Array = []
	for faction_id in range(4):
		var chamber = _main.runtime.chambers.get(faction_id)
		debug_end.append({
			"faction": faction_id,
			"balance": economy.balance(faction_id) if economy != null else -1,
			"balls": chamber.balls.size() if chamber != null and is_instance_valid(chamber) else -1,
			"locked": bool(chamber.is_locked) if chamber != null and is_instance_valid(chamber) else false,
			"damaged": bool(chamber.is_damaged) if chamber != null and is_instance_valid(chamber) else false,
			"can_add": chamber.can_add_control_ball() if chamber != null and is_instance_valid(chamber) else false,
		})
	result["debug_end"] = debug_end
	print("[G4B] " + JSON.stringify(result))
	quit(0)


func _script_purchases() -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime.reserve_economy == null:
		return
	if _policy == "B":
		for faction_id in range(4):
			if _main._buy_add_ball(faction_id):
				_add_ball_purchases += 1
				_purchase_counts[faction_id] = int(_purchase_counts.get(faction_id, 0)) + 1
	elif _policy == "C":
		var field = _main.runtime.battlefield
		for faction_id in range(4):
			var before: Array = field.owners.duplicate(true)
			var changed: int = _main._buy_lucky_blast(faction_id)
			if changed > 0:
				_blast_purchases += 1
				_purchase_counts[faction_id] = int(_purchase_counts.get(faction_id, 0)) + 1
				var cells: Array = []
				for x in range(field.grid_size):
					for y in range(field.grid_size):
						if int(field.owners[x][y]) == faction_id and int(before[x][y]) != faction_id:
							cells.append(Vector2i(x, y))
				_blasts.append({
					"faction": faction_id,
					"t": snappedf(float(_main.game_elapsed_time), 0.01),
					"changed": changed,
					"cells": cells,
					"retained_10": -1,
					"retained_30": -1,
				})


func _update_blast_retention() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	var now: float = float(_main.game_elapsed_time)
	var field = _main.runtime.battlefield
	for blast in _blasts:
		if int(blast["retained_10"]) < 0 and now >= float(blast["t"]) + 10.0:
			blast["retained_10"] = _retained_cells(field, blast)
		if int(blast["retained_30"]) < 0 and now >= float(blast["t"]) + 30.0:
			blast["retained_30"] = _retained_cells(field, blast)


func _finalize_blast_retention() -> void:
	# Do not invent a +10/+30 sample that the match never reached; leave -1 so
	# the report can state the actual horizon.
	pass


func _retained_cells(field, blast: Dictionary) -> int:
	var faction_id: int = int(blast["faction"])
	var count: int = 0
	for cell in blast["cells"]:
		if field.is_inside(cell) and int(field.owners[cell.x][cell.y]) == faction_id:
			count += 1
	return count


func _sample() -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime.reserve_economy == null:
		return
	var economy = _main.runtime.reserve_economy
	_balance_samples.append([snappedf(float(_main.game_elapsed_time), 0.01), _balance_array(economy)])
	var balls: Array = []
	for faction_id in range(4):
		var chamber = _main.runtime.chambers.get(faction_id)
		balls.append(int(chamber.balls.size()) if chamber != null and is_instance_valid(chamber) else 0)
	_ball_samples.append([snappedf(float(_main.game_elapsed_time), 0.01), balls])


func _balance_array(economy) -> Array:
	if economy == null:
		return [0, 0, 0, 0]
	return [economy.balance(0), economy.balance(1), economy.balance(2), economy.balance(3)]


func _counts_array(counts: Dictionary) -> Array:
	return [int(counts.get(0, 0)), int(counts.get(1, 0)), int(counts.get(2, 0)), int(counts.get(3, 0))]


func _delta_array(before: Dictionary, after: Dictionary) -> Array:
	var out: Array = []
	for faction_id in range(4):
		out.append(int(after.get(faction_id, 0)) - int(before.get(faction_id, 0)))
	return out


func _health_snapshot() -> Dictionary:
	var out: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	if _main == null or not is_instance_valid(_main) or _main.runtime == null:
		return out
	for faction_id in _main.runtime.turrets.keys():
		var turret = _main.runtime.turrets[faction_id]
		if turret == null or not is_instance_valid(turret):
			continue
		out[int(faction_id)] = int(out.get(int(faction_id), 0)) + maxi(0, int(turret.health))
	return out


func _live_counts() -> Array:
	var out: Array = [0, 0, 0, 0]
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or _main.runtime.turret_roster == null:
		return out
	for faction_id in range(4):
		out[faction_id] = _main.runtime.turret_roster.live_ids(faction_id).size()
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
