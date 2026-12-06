extends SceneTree

# G3 read-only density probe (corrected).
#
# For every tick we snapshot the bullets that were active at tick start, compute
# their actual submitted movement plan (same plan the sim will use, including the
# current boundary clamp), and test enemy pairs with continuous relative-motion
# TOI. This counts:
#   - candidate pair-ticks
#   - unique candidate serial pairs
#   - actual one-per-bullet pairs (pairable)
#   - pairs where both bullets survived the tick
#   - pairs where at least one bullet was recycled during the tick
#
# Identity is spawn_serial, not node instance id: the pool reuses nodes.
#
# Usage:
#   G3_MODE=classic|multi G3_SECONDS=60 G3_SEED=20001 \
#     godot --headless --fixed-fps 60 --path . \
#     --script res://tools/tests/g3_crossing_probe.gd

const MainScene = preload("res://scripts/Main.gd")
const GRID_SIZE: int = 40
const STEP: float = 1.0 / 60.0
const RADIUS_SUM: float = 10.0

var _main = null
var _bf = null
var _started_ticks: int = 0
var _survived_ticks: int = 0
var _new_skipped: int = 0
var _expiring_skipped: int = 0
var _new_after_tick: int = 0
var _recycled_after_tick: int = 0
var _static_started: int = 0
var _candidate_pair_ticks: int = 0
var _pairable_pair_ticks: int = 0
var _surviving_pair_ticks: int = 0
var _recycled_pair_ticks: int = 0
var _unique_candidates: Dictionary = {}
var _unique_pairable: Dictionary = {}
var _faction_pair_counts: Dictionary = {}
var _min_contact_time: float = 999999.0
var _spawns_initial: int = 0
var _spawns_final: int = 0
var _recycled_initial: int = 0
var _recycled_final: int = 0
var _ticks: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var mode: String = _env_string("G3_MODE", "classic").strip_edges().to_lower()
	if not mode in ["classic", "multi"]:
		printerr("[G3Probe] G3_MODE must be classic|multi")
		quit(2)
		return
	var seconds: float = _env_float("G3_SECONDS", 60.0)
	if not is_finite(seconds) or seconds <= 0.0:
		printerr("[G3Probe] G3_SECONDS must be positive")
		quit(2)
		return
	var seed_value: int = _env_int("G3_SEED", 20001)

	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)

	_main = MainScene.new()
	_main.name = "G3CrossingProbe"
	_main.match_seed = seed_value
	_main.selected_grid_size = GRID_SIZE
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 1
	get_root().add_child(_main)
	await process_frame
	await process_frame

	var started: bool = false
	if mode == "classic":
		_main._start_game(GRID_SIZE, true, false)
		started = _main.runtime != null and _main.runtime.battlefield != null
	else:
		started = _main.start_multi_turret_lab(GRID_SIZE)
	if not started:
		printerr("[G3Probe] match failed to start")
		quit(3)
		return
	_bf = _main.runtime.battlefield
	if _bf == null:
		printerr("[G3Probe] no battlefield")
		quit(3)
		return
	_spawns_initial = int(_main.runtime.bullet_pool.next_spawn_serial)
	_recycled_initial = int(_main.runtime.bullet_pool.recycled_bullets_total)

	var total_ticks: int = int(round(seconds * 60.0))
	while _ticks < total_ticks:
		var frame: int = Engine.get_physics_frames()
		var entries: Dictionary = _snapshot_before_tick(frame)
		await physics_frame
		if _main == null or not is_instance_valid(_main):
			break
		_ticks += 1
		var alive_after: Dictionary = _alive_serials()
		_evaluate_tick(entries, alive_after)

	var pool = _main.runtime.bullet_pool if _main != null and is_instance_valid(_main) else null
	if pool != null:
		_spawns_final = int(pool.next_spawn_serial)
		_recycled_final = int(pool.recycled_bullets_total)

	print("[G3Probe] mode=%s seed=%d seconds=%.1f ticks=%d" % [mode, seed_value, seconds, _ticks])
	print("[G3Probe] bullet_start_ticks=%d bullet_survived_ticks=%d new_skipped=%d expiring_skipped=%d static_started=%d" % [
		_started_ticks, _survived_ticks, _new_skipped, _expiring_skipped, _static_started])
	print("[G3Probe] new_after_tick=%d recycled_after_tick=%d spawns=%d recycled=%d" % [
		_new_after_tick, _recycled_after_tick,
		maxi(0, _spawns_final - _spawns_initial), maxi(0, _recycled_final - _recycled_initial)])
	print("[G3Probe] candidate_pair_ticks=%d unique_candidates=%d pairable=%d surviving_pairs=%d recycled_pairs=%d" % [
		_candidate_pair_ticks, _unique_candidates.size(), _pairable_pair_ticks,
		_surviving_pair_ticks, _recycled_pair_ticks])
	print("[G3Probe] unique_pairable=%d min_contact_time=%.4f faction_pairs=%s" % [
		_unique_pairable.size(), _min_contact_time if _unique_candidates.size() > 0 else -1.0, str(_faction_pair_counts)])
	quit(0)


func _snapshot_before_tick(frame: int) -> Dictionary:
	var entries: Dictionary = {}
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or _main.runtime.bullet_pool == null:
		return entries
	var pool = _main.runtime.bullet_pool
	for bullet in pool.get_active_bullets():
		if bullet == null or not is_instance_valid(bullet) or not bullet.is_active:
			continue
		if int(bullet.spawn_frame) == frame:
			_new_skipped += 1
			continue
		if float(bullet.age) + STEP >= GameConfig.BULLET_MAX_LIFETIME:
			_expiring_skipped += 1
			continue
		# Read-only planning for the snapshot; the probe never submits it.
		if not bullet.plan_step(STEP, float(bullet.age) + STEP):
			continue
		var start: Vector2 = bullet.plan_start_local()
		var end: Vector2 = bullet.plan_end_local()
		if start.is_equal_approx(end):
			_static_started += 1
		_started_ticks += 1
		entries[int(bullet.spawn_serial)] = {
			"serial": int(bullet.spawn_serial),
			"faction": int(bullet.faction_id),
			"start": start,
			"delta": end - start,
		}
	return entries


func _alive_serials() -> Dictionary:
	var alive: Dictionary = {}
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or _main.runtime.bullet_pool == null:
		return alive
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bullet.is_active:
			alive[int(bullet.spawn_serial)] = true
	_survived_ticks += alive.size()
	return alive


func _evaluate_tick(entries: Dictionary, alive_after: Dictionary) -> void:
	for serial in alive_after.keys():
		if not entries.has(serial):
			_new_after_tick += 1
	for serial in entries.keys():
		if not alive_after.has(serial):
			_recycled_after_tick += 1
	if entries.size() < 2:
		return
	var candidates: Array = []
	var serials: Array = entries.keys()
	for i in range(serials.size()):
		var first: Dictionary = entries[serials[i]]
		for j in range(i + 1, serials.size()):
			var second: Dictionary = entries[serials[j]]
			if int(first["faction"]) == int(second["faction"]):
				continue
			var t: float = BulletCollision.first_contact_time(
				Vector2(first["start"]), Vector2(first["delta"]),
				Vector2(second["start"]), Vector2(second["delta"]),
				RADIUS_SUM
			)
			if t < 0.0:
				continue
			var min_serial: int = mini(int(first["serial"]), int(second["serial"]))
			var max_serial: int = maxi(int(first["serial"]), int(second["serial"]))
			candidates.append({
				"first": int(first["serial"]),
				"second": int(second["serial"]),
				"min": min_serial,
				"max": max_serial,
				"key": "%d-%d" % [min_serial, max_serial],
				"contact_key": BulletCollision.contact_key(t),
			})
			_min_contact_time = minf(_min_contact_time, t)
			_candidate_pair_ticks += 1
			_unique_candidates["%d-%d" % [min_serial, max_serial]] = true
			var faction_key: String = "%d-%d" % [mini(int(first["faction"]), int(second["faction"])), maxi(int(first["faction"]), int(second["faction"]))]
			_faction_pair_counts[faction_key] = int(_faction_pair_counts.get(faction_key, 0)) + 1
	if candidates.is_empty():
		return
	candidates.sort_custom(_sort_candidate)
	var paired: Dictionary = {}
	for candidate in candidates:
		if paired.has(candidate["first"]) or paired.has(candidate["second"]):
			continue
		paired[candidate["first"]] = true
		paired[candidate["second"]] = true
		_pairable_pair_ticks += 1
		var key: String = str(candidate["key"])
		_unique_pairable[key] = true
		if alive_after.has(candidate["first"]) and alive_after.has(candidate["second"]):
			_surviving_pair_ticks += 1
		else:
			_recycled_pair_ticks += 1


func _sort_candidate(first: Dictionary, second: Dictionary) -> bool:
	if int(first["contact_key"]) != int(second["contact_key"]):
		return int(first["contact_key"]) < int(second["contact_key"])
	if int(first["min"]) != int(second["min"]):
		return int(first["min"]) < int(second["min"])
	return int(first["max"]) < int(second["max"])


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var value: String = OS.get_environment(key).strip_edges()
	return float(value) if value.is_valid_float() else fallback
