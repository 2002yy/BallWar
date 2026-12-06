extends SceneTree

# G3 read-only density probe.
#
# Starts one real fixed-seed match and counts how often two active bullets from
# different factions pass within one bullet diameter of each other during the
# same physics tick. No gameplay rule is changed and no production state is
# written; this only answers "is there enough natural crossing to justify a
# bullet-vs-bullet mechanic?".
#
# Usage:
#   G3_MODE=classic|multi G3_SECONDS=30 G3_SEED=20001 \
#     godot --headless --fixed-fps 60 --path . \
#     --script res://tools/tests/g3_crossing_probe.gd

const MainScene = preload("res://scripts/Main.gd")
const GRID_SIZE: int = 40

var _main = null
var _bf = null
var _prev: Dictionary = {}
var _pair_min: Dictionary = {}
var _pair_near_ticks: Dictionary = {}
var _pair_crosses: Dictionary = {}
var _faction_pair_counts: Dictionary = {}
var _bullet_ticks: int = 0
var _active_sum: int = 0
var _frames: int = 0
var _ticks: int = 0
var _spawns_initial: int = 0
var _spawns_final: int = 0
var _recycled_initial: int = 0
var _recycled_final: int = 0
var _losers_skipped: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var mode: String = _env_string("G3_MODE", "classic").strip_edges().to_lower()
	if not mode in ["classic", "multi"]:
		printerr("[G3Probe] G3_MODE must be classic|multi")
		quit(2)
		return
	var seconds: float = _env_float("G3_SECONDS", 30.0)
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
	_prev = _snapshot()
	_bullet_ticks += _prev.size()

	var total_ticks: int = int(round(seconds * 60.0))
	while _ticks < total_ticks:
		await physics_frame
		if _main == null or not is_instance_valid(_main) or _bf == null:
			break
		_ticks += 1
		var now: Dictionary = _snapshot()
		_compare(_prev, now)
		_prev = now
		_bullet_ticks += now.size()
		_active_sum += now.size()
		_frames += 1

	var pool = _main.runtime.bullet_pool if _main != null and is_instance_valid(_main) else null
	if pool != null:
		_spawns_final = int(pool.next_spawn_serial)
		_recycled_final = int(pool.recycled_bullets_total)

	var near10: int = 0
	var near20: int = 0
	var crossings: int = 0
	var min_distance: float = 999999.0
	for key in _pair_min.keys():
		var distance: float = float(_pair_min[key])
		min_distance = minf(min_distance, distance)
		if distance <= 10.0:
			near10 += 1
		if distance <= 20.0:
			near20 += 1
	for key in _pair_crosses.keys():
		if bool(_pair_crosses[key]):
			crossings += 1

	var avg_active: float = float(_active_sum) / float(maxi(1, _frames))
	print("[G3Probe] mode=%s seed=%d seconds=%.1f ticks=%d frames=%d" % [mode, seed_value, seconds, _ticks, _frames])
	print("[G3Probe] bullet_ticks=%d avg_active=%.2f spawns=%d recycled=%d" % [
		_bullet_ticks, avg_active, maxi(0, _spawns_final - _spawns_initial), maxi(0, _recycled_final - _recycled_initial)])
	print("[G3Probe] unique_enemy_pairs=%d near10=%d near20=%d crossings=%d min_distance=%.3f" % [
		_pair_min.size(), near10, near20, crossings, min_distance if _pair_min.size() > 0 else -1.0])
	print("[G3Probe] pair_ticks_near10=%d faction_pairs=%s" % [
		_count_near_ticks(), str(_faction_pair_counts)])
	quit(0)


func _snapshot() -> Dictionary:
	var result: Dictionary = {}
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or _main.runtime.bullet_pool == null:
		return result
	var pool = _main.runtime.bullet_pool
	for bullet in pool.get_active_bullets():
		if bullet == null or not is_instance_valid(bullet) or not bullet.is_active:
			continue
		if int(bullet.spawn_frame) == Engine.get_physics_frames():
			continue
		var local_position: Vector2 = _bf.to_local(bullet.global_position) if _bf != null else bullet.global_position
		result[bullet.get_instance_id()] = {
			"pos": local_position,
			"faction": int(bullet.faction_id),
			"serial": int(bullet.spawn_serial),
		}
	return result


func _compare(before: Dictionary, after: Dictionary) -> void:
	if before.size() < 2 or after.size() < 2:
		return
	var ids: Array = before.keys()
	for i in range(ids.size()):
		var a_id = ids[i]
		if not after.has(a_id) or not before.has(a_id):
			continue
		var a_before: Dictionary = before[a_id]
		var a_after: Dictionary = after[a_id]
		for j in range(i + 1, ids.size()):
			var b_id = ids[j]
			if not after.has(b_id) or not before.has(b_id):
				continue
			var b_before: Dictionary = before[b_id]
			var b_after: Dictionary = after[b_id]
			if int(a_before["faction"]) == int(b_before["faction"]):
				continue
			var a1: Vector2 = a_before["pos"]
			var a2: Vector2 = a_after["pos"]
			var b1: Vector2 = b_before["pos"]
			var b2: Vector2 = b_after["pos"]
			if a1 == a2 or b1 == b2:
				continue
			var distance: float = _segment_distance(a1, a2, b1, b2)
			var sa: int = int(a_before["serial"])
			var sb: int = int(b_before["serial"])
			var key: String = "%d-%d" % [mini(sa, sb), maxi(sa, sb)]
			if not _pair_min.has(key) or distance < float(_pair_min[key]):
				_pair_min[key] = distance
			if distance <= 10.0:
				_pair_near_ticks[key] = int(_pair_near_ticks.get(key, 0)) + 1
			if distance <= 0.0001:
				_pair_crosses[key] = true
			var faction_key: String = "%d-%d" % [mini(int(a_before["faction"]), int(b_before["faction"])), maxi(int(a_before["faction"]), int(b_before["faction"]))]
			_faction_pair_counts[faction_key] = int(_faction_pair_counts.get(faction_key, 0)) + 1


func _count_near_ticks() -> int:
	var total: int = 0
	for key in _pair_near_ticks.keys():
		total += int(_pair_near_ticks[key])
	return total


func _segment_distance(a1: Vector2, a2: Vector2, b1: Vector2, b2: Vector2) -> float:
	if _segments_intersect(a1, a2, b1, b2):
		return 0.0
	return minf(
		minf(_point_segment_distance(a1, b1, b2), _point_segment_distance(a2, b1, b2)),
		minf(_point_segment_distance(b1, a1, a2), _point_segment_distance(b2, a1, a2))
	)


func _point_segment_distance(point: Vector2, start: Vector2, end: Vector2) -> float:
	var segment: Vector2 = end - start
	var length_sq: float = segment.length_squared()
	if length_sq <= 0.0000001:
		return point.distance_to(start)
	var t: float = clampf((point - start).dot(segment) / length_sq, 0.0, 1.0)
	return point.distance_to(start + segment * t)


func _segments_intersect(a1: Vector2, a2: Vector2, b1: Vector2, b2: Vector2) -> bool:
	var d1: float = _cross(b2 - b1, a1 - b1)
	var d2: float = _cross(b2 - b1, a2 - b1)
	var d3: float = _cross(a2 - a1, b1 - a1)
	var d4: float = _cross(a2 - a1, b2 - a1)
	if ((d1 > 0.0 and d2 < 0.0) or (d1 < 0.0 and d2 > 0.0)) and ((d3 > 0.0 and d4 < 0.0) or (d3 < 0.0 and d4 > 0.0)):
		return true
	return false


func _cross(a: Vector2, b: Vector2) -> float:
	return a.x * b.y - a.y * b.x


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var value: String = OS.get_environment(key).strip_edges()
	return float(value) if value.is_valid_float() else fallback
