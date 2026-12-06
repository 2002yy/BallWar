extends SceneTree

# G2-C C10 natural-match probe. Starts a real Main match with a fixed seed and
# never injects bullets or edits wall HP. Optional walls and 4/8 turrets are
# experimental configurations; the probe only observes.
#
# Usage (headless stats):
#   NATURAL_GRID=40 NATURAL_SEED=20001 NATURAL_SECONDS=180 \
#   NATURAL_WALLS=1 NATURAL_TURRETS=4 NATURAL_OUT=<file>.json \
#   <godot> --headless --fixed-fps 60 --path . \
#     --script res://tools/tests/fortress_natural.gd
#
# Windowed screenshots: NATURAL_SHOTS=1 NATURAL_SHOT_DIR=<dir>
# NATURAL_SHOT_TIMES=20,60,120 (comma separated seconds)

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FORTRESS_LAYOUTS = preload("res://scripts/FortressLayouts.gd")

var _main = null
var _bf = null
var _terrain = null
var _grid: int = 40
var _seed_value: int = 20001
var _seconds: float = 180.0
var _walls: bool = true
var _turrets: int = 4
var _layout: String = "A"
var _out_path: String = ""
var _label: String = "natural"

var _initial_counts: Dictionary = {}
var _last_counts: Dictionary = {}
var _first_capture_time: float = -1.0
var _owner_changes: int = 0
var _last_change_time: float = 0.0
var _max_active: int = 0
var _stuck_bullets: int = 0
var _bullet_seen: Dictionary = {}
var _samples: Array = []
var _next_sample: float = 0.0

var _heat: Array = []
var _capture_heat: Array = []
var _dirs: Array = [0, 0, 0, 0, 0, 0, 0, 0]
var _last_owners: Array = []
var _capture_events: int = 0
var _capture_check: int = 0
var _shots_fired: int = 0
var _bullet_cells: Dictionary = {}

var _wall_hits: Dictionary = {}
var _wall_reflections: Dictionary = {}
var _wall_destroy_time: Dictionary = {}
var _first_wall_hit_time: float = -1.0

var _shot_dir: String = ""
var _shot_times: Array = []
var _next_shot: int = 0
var _shot_count: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_grid = _env_int("NATURAL_GRID", 40)
	_seed_value = _env_int("NATURAL_SEED", 20001)
	_seconds = clampf(_env_float("NATURAL_SECONDS", 180.0), 20.0, 900.0)
	_walls = _env_int("NATURAL_WALLS", 1) == 1
	_turrets = _env_int("NATURAL_TURRETS", 4)
	_layout = _env_string("NATURAL_LAYOUT", "A")
	_out_path = _env_string("NATURAL_OUT", "")
	_label = _env_string("NATURAL_LABEL", "g%d_%dt_%s_%s" % [_grid, _turrets, "wall" if _walls else "nowall", _layout])
	_shot_dir = _env_string("NATURAL_SHOT_DIR", "")
	_shot_times = _parse_times(_env_string("NATURAL_SHOT_TIMES", "20,60,120"))

	GameConfig.reset_runtime_defaults()
	_main = MAIN_SCENE.instantiate()
	_main.name = "NaturalProbeMain"
	_main.match_seed = _seed_value
	_main.selected_grid_size = _grid
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = _env_string("NATURAL_QUALITY", GameConfig.QUALITY_MEDIUM)
	_main.selected_game_mode_name = GameConfig.GAME_MODE_TIMED
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	for i in 4:
		await process_frame

	var started: bool = false
	if _turrets >= 8:
		started = bool(_main.start_multi_turret_lab(_grid))
		if started and _walls:
			started = _attach_fortress()
	elif _walls:
		started = bool(_main.start_fortress_lab(_grid, _layout))
	else:
		_main._start_game(_grid, true, false)
		started = true
	if not started or _main.runtime == null or _main.runtime.battlefield == null:
		print("[Natural] ERROR: match did not start")
		quit(4)
		return

	# Test-only match length; the production menu minimum stays 5 minutes.
	GameConfig.set_lab_time_limit_seconds(_seconds)
	_bf = _main.runtime.battlefield
	_terrain = _bf.fortress
	if _terrain != null:
		_terrain.wall_damaged.connect(_on_wall_damaged)
		_terrain.wall_destroyed.connect(_on_wall_destroyed)
		_terrain.wall_reflected.connect(_on_wall_reflected)
		for wall_id in _terrain.active_wall_ids():
			_wall_hits[wall_id] = 0
			_wall_reflections[wall_id] = 0
	_initial_counts = _bf.owner_counts.duplicate()
	_last_counts = _initial_counts.duplicate()
	_init_heat()
	_last_owners = _owners_flat()

	var banner = _main._hud_ref("opening_banner")
	if banner != null and is_instance_valid(banner):
		banner.visible = false

	print("[Natural] label=%s grid=%d seed=%d seconds=%.0f walls=%s turrets=%d layout=%s terrain=%s wall_count=%d wall_cells=%d" % [
		_label, _grid, _seed_value, _seconds, str(_walls), _turrets, _layout, str(_terrain != null),
		_terrain.wall_count() if _terrain != null else 0,
		_terrain.blocked_cells().size() if _terrain != null else 0])

	var cap: float = _seconds + 2.0
	while is_instance_valid(_main):
		if bool(_main.is_game_over):
			break
		if float(_main.game_elapsed_time) >= cap:
			break
		await process_frame
		_sample(float(_main.game_elapsed_time))
		_sample_heat()
		_maybe_shot(float(_main.game_elapsed_time))

	_shots_fired = maxi(0, int(_main.runtime.bullet_pool.next_spawn_serial) - 1)
	var result: Dictionary = _build_result()
	_write_result(result)
	print("[Natural] done elapsed=%.2f reason=%s counts=%s first_capture=%.2f changes=%d reflections=%d absorbed=%d max_active=%d stuck=%d shots=%d" % [
		float(result["elapsed"]), str(result["end_reason"]), str(result["final_counts"]),
		float(result["first_capture_time"]), int(result["owner_changes"]),
		int(result["reflections"]), int(result["absorptions"]),
		int(result["max_active_bullets"]), int(result["stuck_bullets"]), _shots_fired])
	_main.queue_free()
	await process_frame
	quit(0)


func _attach_fortress() -> bool:
	var specs: Array = FORTRESS_LAYOUTS.specs(_layout, _grid)
	var terrain
	if specs.is_empty():
		terrain = FortressTerrain.new(_grid, _main.runtime.battlefield.cell_size, false, [2, 3])
	else:
		terrain = FortressTerrain.new(_grid, _main.runtime.battlefield.cell_size, false, [], specs)
	if not terrain.is_valid_layout():
		return false
	for turret in _main.runtime.combat_turrets.values():
		if turret == null or not is_instance_valid(turret):
			continue
		if not terrain.has_turret_clearance(_main.runtime.battlefield.to_local(turret.global_position), GameConfig.TURRET_RADIUS):
			print("[Natural] ERROR: turret overlaps a wall")
			return false
	return bool(_main.runtime.battlefield.attach_fortress(terrain))


func _on_wall_damaged(wall_id: int, _hp: int) -> void:
	_wall_hits[wall_id] = int(_wall_hits.get(wall_id, 0)) + 1
	if _first_wall_hit_time < 0.0:
		_first_wall_hit_time = float(_main.game_elapsed_time)


func _on_wall_destroyed(wall_id: int) -> void:
	_wall_hits[wall_id] = int(_wall_hits.get(wall_id, 0)) + 1
	if _first_wall_hit_time < 0.0:
		_first_wall_hit_time = float(_main.game_elapsed_time)
	_wall_destroy_time[wall_id] = float(_main.game_elapsed_time)


func _on_wall_reflected(wall_id: int, _point: Vector2, _normal: Vector2) -> void:
	_wall_reflections[wall_id] = int(_wall_reflections.get(wall_id, 0)) + 1
	if _first_wall_hit_time < 0.0:
		_first_wall_hit_time = float(_main.game_elapsed_time)


func _sample(now: float) -> void:
	var counts: Dictionary = _bf.owner_counts.duplicate()
	if counts != _last_counts:
		_owner_changes += 1
		_last_change_time = now
		if _first_capture_time < 0.0:
			_first_capture_time = now
		_last_counts = counts
	if now >= _next_sample:
		_next_sample = now + 2.0
		var active: int = int(_main.runtime.bullet_pool.get_active_count())
		_max_active = maxi(_max_active, active)
		_track_stuck(active)
		var hp: Array = _terrain.export_wall_health() if _terrain != null else []
		_samples.append({
			"t": snappedf(now, 0.01),
			"counts": counts,
			"active": active,
			"hp": hp,
		})


func _track_stuck(active: int) -> void:
	var live: Dictionary = {}
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		var id: int = int(bullet.get_instance_id())
		var pos: Vector2 = _bf.to_local(bullet.global_position)
		var state: Dictionary = _bullet_seen.get(id, {"pos": pos, "still": 0, "counted": false})
		if state["pos"].distance_to(pos) < 0.5:
			state["still"] = int(state["still"]) + 1
		else:
			state["still"] = 0
		state["pos"] = pos
		if int(state["still"]) >= 8 and not bool(state["counted"]):
			state["counted"] = true
			_stuck_bullets += 1
		live[id] = state
	_bullet_seen = live


func _init_heat() -> void:
	_heat = []
	_capture_heat = []
	for x in range(_bf.grid_size):
		var heat_row: Array = []
		var capture_row: Array = []
		for y in range(_bf.grid_size):
			heat_row.append(0)
			capture_row.append(0)
		_heat.append(heat_row)
		_capture_heat.append(capture_row)
	_dirs = [0, 0, 0, 0, 0, 0, 0, 0]
	_capture_events = 0
	_capture_check = 0
	_bullet_cells.clear()


func _owners_flat() -> Array:
	var flat: Array = []
	for x in range(_bf.grid_size):
		for y in range(_bf.grid_size):
			flat.append(int(_bf.owners[x][y]))
	return flat


func _sample_heat() -> void:
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet == null or not is_instance_valid(bullet):
			continue
		var id: int = int(bullet.get_instance_id())
		var serial: int = int(bullet.spawn_serial)
		var state: Dictionary = _bullet_cells.get(id, {"serial": -1, "cell": Vector2i(-1, -1)})
		if int(state["serial"]) != serial:
			state = {"serial": serial, "cell": Vector2i(-1, -1)}
		var cell: Vector2i = _bf.world_to_cell(bullet.global_position)
		if _bf.is_inside(cell) and cell != state["cell"]:
			_heat[cell.x][cell.y] = int(_heat[cell.x][cell.y]) + 1
			var angle: float = bullet.direction.angle()
			var bin: int = int(floor((angle + PI) / (TAU / 8.0))) % 8
			_dirs[bin] = int(_dirs[bin]) + 1
			state["cell"] = cell
		_bullet_cells[id] = state
	_capture_check += 1
	if _capture_check % 30 != 0:
		return
	var current: Array = _owners_flat()
	for index in range(current.size()):
		if int(current[index]) == int(_last_owners[index]):
			continue
		var x: int = index / _bf.grid_size
		var y: int = index % _bf.grid_size
		_capture_heat[x][y] = int(_capture_heat[x][y]) + 1
		_capture_events += 1
	_last_owners = current


func _build_result() -> Dictionary:
	var final_counts: Dictionary = _bf.owner_counts.duplicate()
	var hp: Array = _terrain.export_wall_health() if _terrain != null else []
	var end_reason: String = "game_over" if bool(_main.is_game_over) else "cap"
	var elapsed: float = float(_main.game_elapsed_time)
	var spread: int = 0
	if not final_counts.is_empty():
		var values: Array = []
		for faction_id in [0, 1, 2, 3]:
			values.append(int(final_counts.get(faction_id, 0)))
		values.sort()
		spread = int(values[3]) - int(values[0])
	return {
		"label": _label,
		"grid": _grid,
		"seed": _seed_value,
		"seconds": _seconds,
		"walls": _walls,
		"turrets": _turrets,
		"layout": _layout,
		"quality": GameConfig.get_quality_name(),
		"end_reason": end_reason,
		"elapsed": snappedf(elapsed, 0.01),
		"initial_counts": _initial_counts,
		"final_counts": final_counts,
		"first_capture_time": snappedf(_first_capture_time, 0.01),
		"owner_changes": _owner_changes,
		"last_change_time": snappedf(_last_change_time, 0.01),
		"stalemate_seconds": snappedf(maxf(0.0, elapsed - _last_change_time), 0.01),
		"faction_spread": spread,
		"max_active_bullets": _max_active,
		"stuck_bullets": _stuck_bullets,
		"wall_hp": hp,
		"wall_hits": _wall_hits,
		"wall_reflections": _wall_reflections,
		"wall_destroy_time": _wall_destroy_time,
		"first_wall_hit_time": snappedf(_first_wall_hit_time, 0.01),
		"reflections": int(_terrain.total_reflections) if _terrain != null else 0,
		"absorptions": int(_terrain.total_absorbed) if _terrain != null else 0,
		"shots_fired": _shots_fired,
		"capture_events": _capture_events,
		"heat": _heat,
		"capture_heat": _capture_heat,
		"dirs": _dirs,
		"samples": _samples,
	}


func _write_result(result: Dictionary) -> void:
	if _out_path.is_empty():
		return
	var file: FileAccess = FileAccess.open(_out_path, FileAccess.WRITE)
	if file == null:
		print("[Natural] WARN: cannot write %s" % _out_path)
		return
	file.store_string(JSON.stringify(result, "  "))
	file.close()


func _maybe_shot(now: float) -> void:
	if _shot_dir.is_empty() or _next_shot >= _shot_times.size():
		return
	if now < float(_shot_times[_next_shot]):
		return
	_next_shot += 1
	_shot("t%03d" % int(round(now)))


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var tex: ViewportTexture = get_root().get_texture()
	if tex == null:
		return
	var img: Image = tex.get_image()
	if img == null:
		return
	DirAccess.make_dir_recursive_absolute(_shot_dir)
	_shot_count += 1
	var path: String = "%s/%02d_%s.png" % [_shot_dir, _shot_count, label]
	img.save_png(path)
	print("[Natural] shot %s" % path)


func _parse_times(raw: String) -> Array:
	var result: Array = []
	for chunk in raw.split(",", false):
		var value: String = chunk.strip_edges()
		if value.is_valid_float():
			result.append(float(value))
	result.sort()
	return result


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var value: String = OS.get_environment(key).strip_edges()
	return float(value) if value.is_valid_float() else fallback
