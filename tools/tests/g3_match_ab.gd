extends SceneTree

# G3-B real switch comparison for natural matches.
#
# Starts one ordinary 40x40 match (four-turret classic, or the eight-turret
# dual-gun lab that uses normal chambers/turrets/events), flips ONLY
# BulletPool.bullet_collision_enabled, runs for N seconds and reports actual
# simulation results. Nothing else is changed: no radius, no fire rate, no
# walls, no special bullets.
#
# Usage:
#   G3B_MODE=classic|multi G3B_SEED=20001 G3B_SECONDS=300 G3B_COLLISION=on|off
#   godot --headless --fixed-fps 60 --path . --script res://tools/tests/g3_match_ab.gd

const MainScene = preload("res://scripts/Main.gd")
const GRID_SIZE: int = 40

var _main = null
var _pool = null
var _bf = null
var _ticks: int = 0
var _cancellations: Array = []
var _start_counts: Dictionary = {}
var _start_health: Dictionary = {}
var _start_live: Dictionary = {}
var _start_next_serial: int = 0
var _wall_start_usec: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var mode: String = _env_string("G3B_MODE", "classic").strip_edges().to_lower()
	if not mode in ["classic", "multi"]:
		printerr("[G3B] G3B_MODE must be classic|multi")
		quit(2)
		return
	var seed_value: int = _env_int("G3B_SEED", 20001)
	var seconds: float = _env_float("G3B_SECONDS", 300.0)
	if not is_finite(seconds) or seconds <= 0.0:
		printerr("[G3B] G3B_SECONDS must be positive")
		quit(2)
		return
	var collision: bool = _env_string("G3B_COLLISION", "on").strip_edges().to_lower() == "on"

	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)

	_main = MainScene.new()
	_main.name = "G3MatchAB"
	_main.match_seed = seed_value
	_main.selected_grid_size = GRID_SIZE
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	await process_frame

	var started: bool = false
	if mode == "classic":
		_main._start_game(GRID_SIZE, true, false)
		started = _main.runtime != null and _main.runtime.battlefield != null and not _main.runtime.multi_turret_lab
	else:
		started = _main.start_multi_turret_lab(GRID_SIZE)
	if not started:
		printerr("[G3B] match failed to start")
		quit(3)
		return
	_pool = _main.runtime.bullet_pool
	_bf = _main.runtime.battlefield
	if _pool == null or _bf == null:
		printerr("[G3B] missing battlefield/pool")
		quit(3)
		return

	# The only experimental switch. Normal chambers, turrets, events, speeds and
	# spawn rates stay exactly as they are in a regular match.
	_pool.bullet_collision_enabled = collision
	_pool.bullets_collided.connect(_on_bullets_collided)
	_start_counts = _bf.count_cells_by_team().duplicate()
	_start_health = _health_snapshot()
	_start_live = _live_counts()
	_start_next_serial = int(_pool.next_spawn_serial)
	_wall_start_usec = Time.get_ticks_usec()

	var total_ticks: int = int(round(seconds * 60.0))
	while _ticks < total_ticks:
		await physics_frame
		if _main == null or not is_instance_valid(_main):
			break
		_ticks += 1
		if bool(_main.is_game_over):
			break

	var wall_usec: int = Time.get_ticks_usec() - _wall_start_usec
	var end_counts: Dictionary = _bf.count_cells_by_team()
	var end_health: Dictionary = _health_snapshot()
	var end_live: Dictionary = _live_counts()
	var spawned: int = maxi(0, int(_pool.next_spawn_serial) - _start_next_serial)
	var pairs: int = int(_pool.bullet_collision_pairs_total)
	var candidates: int = int(_pool.bullet_collision_candidates_total)

	var result: Dictionary = {
		"mode": mode,
		"seed": seed_value,
		"collision": collision,
		"requested_seconds": seconds,
		"ticks": _ticks,
		"elapsed_seconds": snappedf(float(_main.game_elapsed_time), 0.01),
		"ended_early": bool(_main.is_game_over),
		"spawned": spawned,
		"pairs": pairs,
		"cancelled_bullets": pairs * 2,
		"cancel_ratio": snappedf(float(pairs * 2) / float(maxi(1, spawned)), 0.0001),
		"candidate_records": candidates,
		"territory_start": _counts_array(_start_counts),
		"territory_end": _counts_array(end_counts),
		"territory_delta": _delta_array(_start_counts, end_counts),
		"turret_health_start": _counts_array(_start_health),
		"turret_health_end": _counts_array(end_health),
		"turret_damage": _delta_array(end_health, _start_health),
		"live_turrets_start": _counts_array(_start_live),
		"live_turrets_end": _counts_array(end_live),
		"eliminated": _eliminated(end_live),
		"cancellations": _cancellations.size(),
		"cancellations_vs_leader": _leader_events(),
		"wall_ms": int(wall_usec / 1000),
	}
	print("[G3B] " + JSON.stringify(result))
	quit(0)


func _on_bullets_collided(_point: Vector2, first_faction: int, second_faction: int) -> void:
	# Called after the tick's simulation state settled. Territory counts are the
	# post-tick snapshot, which is enough to classify leader/trailer involvement.
	var counts: Dictionary = _bf.count_cells_by_team()
	var leader: int = -1
	var leader_count: int = -1
	for faction_id in [0, 1, 2, 3]:
		var value: int = int(counts.get(faction_id, 0))
		if value > leader_count:
			leader_count = value
			leader = faction_id
	_cancellations.append({
		"t": snappedf(float(_main.game_elapsed_time), 0.01),
		"first": first_faction,
		"second": second_faction,
		"leader": leader,
		"leader_count": leader_count,
	})


func _leader_events() -> int:
	var total: int = 0
	for event in _cancellations:
		if int(event["leader"]) == int(event["first"]) or int(event["leader"]) == int(event["second"]):
			total += 1
	return total


func _turrets() -> Dictionary:
	if _main.runtime.multi_turret_lab:
		return _main.runtime.combat_turrets
	return _main.runtime.turrets


func _health_snapshot() -> Dictionary:
	var out: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	for entity_id in _turrets():
		var turret = _turrets()[entity_id]
		if turret == null or not is_instance_valid(turret):
			continue
		var faction_id: int = int(turret.faction_id)
		out[faction_id] = int(out.get(faction_id, 0)) + maxi(0, int(turret.health))
	return out


func _live_counts() -> Dictionary:
	var out: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	for entity_id in _turrets():
		var turret = _turrets()[entity_id]
		if turret == null or not is_instance_valid(turret) or bool(turret.is_destroyed):
			continue
		var faction_id: int = int(turret.faction_id)
		out[faction_id] = int(out.get(faction_id, 0)) + 1
	return out


func _eliminated(live: Dictionary) -> Array:
	var out: Array = []
	for faction_id in [0, 1, 2, 3]:
		if int(live.get(faction_id, 0)) <= 0:
			out.append(faction_id)
	return out


func _counts_array(counts: Dictionary) -> Array:
	return [
		int(counts.get(0, 0)), int(counts.get(1, 0)),
		int(counts.get(2, 0)), int(counts.get(3, 0)),
	]


func _delta_array(before: Dictionary, after: Dictionary) -> Array:
	return [
		int(after.get(0, 0)) - int(before.get(0, 0)),
		int(after.get(1, 0)) - int(before.get(1, 0)),
		int(after.get(2, 0)) - int(before.get(2, 0)),
		int(after.get(3, 0)) - int(before.get(3, 0)),
	]


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var value: String = OS.get_environment(key).strip_edges()
	return float(value) if value.is_valid_float() else fallback
