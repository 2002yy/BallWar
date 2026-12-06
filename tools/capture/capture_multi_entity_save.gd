extends SceneTree

# G2-D D10: real-window save -> exit -> fresh process -> continue.
# Two phases share one isolated APPDATA directory and one save slot:
#   SAVE_PHASE=save    start fortress/fortress_multi, fire, damage walls, save
#   SAVE_PHASE=restore fresh process, load the save, compare key state, continue
# The exact per-tick trajectory is covered by MatchBaselineRunner; this probe
# proves the real menu/save/restart/continue path and provides screenshots.

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const LAYOUTS = preload("res://scripts/FortressLayouts.gd")

var _main = null
var _out_dir: String = ""
var _phase: String = "save"
var _mode: String = "fortress_multi"
var _layout: String = "B1"
var _shot_count: int = 0
var _exit_code: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_phase = _env_string("SAVE_PHASE", "save").strip_edges().to_lower()
	_mode = _env_string("ENTITY_MODE", "fortress_multi").strip_edges().to_lower()
	_layout = _env_string("FORTRESS_LAYOUT", "B1")
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://g2d_capture"))
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "G2DSaveProbe"
	get_root().add_child(_main)
	for i in 8:
		await process_frame
	_main.selected_grid_size = 40
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_TIMED
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 1
	_main.match_seed = 20001

	if _phase == "restore":
		await _restore_phase()
	else:
		await _save_phase()
	print("[G2DCapture] %s done exit=%d" % [_phase, _exit_code])
	quit(_exit_code)


func _save_phase() -> void:
	_start_mode()
	if _main.runtime == null or _main.runtime.battlefield == null:
		print("[G2DCapture] ERROR: match did not start")
		_exit_code = 4
		return
	await _advance_to(3.0)
	_fire_volleys()
	_damage_walls()
	# Let the volley and the pass-through bullet settle so D10 compares stable
	# entity/wall/owner state; D03/D08 already cover in-flight bullet cuts.
	await _advance_to(4.5)
	await process_frame
	var state: Dictionary = _collect_state()
	_write_json("saved_state.json", state)
	await _shot("01_before_save")
	var saved: Dictionary = _main._save_game_progress()
	print("[G2DCapture] save ok=%s err=%s entities=%d walls=%s bullets=%d" % [
		str(saved.get("ok", false)), str(saved.get("error_message", "")),
		int(state.get("entity_count", 0)), str(state.get("wall_hp", [])), int(state.get("bullet_count", 0))])
	if not bool(saved.get("ok", false)):
		_exit_code = 6
		return
	await _shot("02_saved")


func _restore_phase() -> void:
	_main.selected_save_slot = 1
	_main._continue_saved_game()
	var guard: int = 0
	while guard < 600:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await process_frame
	var before: Dictionary = _read_json("saved_state.json")
	var after: Dictionary = _collect_state()
	_write_json("restored_state.json", after)
	print("[G2DCapture] restore entities=%d walls=%s bullets=%d elapsed=%.3f" % [
		int(after.get("entity_count", 0)), str(after.get("wall_hp", [])),
		int(after.get("bullet_count", 0)), float(after.get("elapsed", 0.0))])
	var ok: bool = _compare_states(before, after)
	if not ok:
		_exit_code = 4
	await _shot("03_restored")
	await _advance_to(float(after.get("elapsed", 0.0)) + 2.0)
	await _shot("04_continued")


func _start_mode() -> void:
	match _mode:
		"fortress":
			_main.start_fortress_lab(40, _layout)
		_:
			_main.start_multi_turret_lab(40)
			var specs: Array = LAYOUTS.specs(_layout, 40)
			var terrain = FortressTerrain.new(40, _main.runtime.battlefield.cell_size, false, [], specs) if not specs.is_empty() else FortressTerrain.new(40, _main.runtime.battlefield.cell_size, false, [2, 3])
			if terrain.is_valid_layout():
				for turret in _main.runtime.combat_turrets.values():
					if turret == null or not is_instance_valid(turret):
						continue
					if not terrain.has_turret_clearance(_main.runtime.battlefield.to_local(turret.global_position), GameConfig.TURRET_RADIUS):
						print("[G2DCapture] ERROR: turret overlaps wall")
						return
				_main.runtime.battlefield.attach_fortress(terrain)
				_main.runtime.fortress_lab = true


func _fire_volleys() -> void:
	for faction_id in _main.runtime.chambers.keys():
		var chamber = _main.runtime.chambers[faction_id]
		if chamber != null and is_instance_valid(chamber) and not chamber.is_locked:
			_main._on_chamber_release_requested(faction_id, 10, chamber)


func _damage_walls() -> void:
	var terrain = _main.runtime.battlefield.fortress
	if terrain == null:
		return
	if int(terrain.wall_hp(2)) > 1:
		terrain.damage_wall(2, int(terrain.wall_hp(2)) - 1)
	if int(terrain.wall_hp(3)) > 0:
		terrain.damage_wall(3, int(terrain.wall_hp(3)))
	var wall: Rect2 = terrain.wall_rect(3)
	var start := Vector2(wall.position.x - 0.5, wall.position.y + wall.size.y * 0.5)
	var cell: Vector2i = _main.runtime.battlefield.world_to_cell(_main.runtime.battlefield.to_global(start))
	var faction_id: int = int(_main.runtime.battlefield.owners[cell.x][cell.y]) if _main.runtime.battlefield.is_inside(cell) else 0
	var bullet = _main.runtime.bullet_pool.spawn_bullet(faction_id, _main.runtime.battlefield.to_global(start), Vector2.RIGHT, _main.runtime.battlefield, {})
	bullet.spawn_frame = -1


func _collect_state() -> Dictionary:
	var entity_rows: Array = []
	var source: Dictionary = _main.runtime.combat_turrets if _main.runtime.multi_turret_lab else _main.runtime.turrets
	var ids: Array = source.keys()
	ids.sort()
	for key in ids:
		var turret = source[key]
		if turret == null or not is_instance_valid(turret):
			continue
		entity_rows.append({
			"id": int(key),
			"faction": int(turret.faction_id),
			"health": int(turret.health),
			"max_health": int(turret.max_health),
			"destroyed": bool(turret.is_destroyed),
			"pos": _main.runtime.battlefield.to_local(turret.global_position),
			"burst": int(turret.burst_remaining),
		})
	var terrain = _main.runtime.battlefield.fortress
	var wall_hp: Array = terrain.export_wall_health() if terrain != null else []
	var wall_specs: Array = terrain.export_specs() if terrain != null else []
	return {
		"elapsed": float(_main.game_elapsed_time),
		"entity_count": entity_rows.size(),
		"entities": entity_rows,
		"wall_hp": wall_hp,
		"wall_specs": wall_specs,
		"owner_counts": _main.runtime.battlefield.owner_counts.duplicate(),
		"bullet_count": int(_main.runtime.bullet_pool.get_active_count()),
		"next_spawn_serial": int(_main.runtime.bullet_pool.next_spawn_serial),
		"roster_next": int(_main.runtime.turret_roster.next_id()),
		"selected_next": _main.runtime.selected_next_turret.duplicate(),
		"last_dispatched": _main.runtime.last_dispatched_turret.duplicate(),
	}


func _compare_states(before: Dictionary, after: Dictionary) -> bool:
	var ok: bool = true
	if before.is_empty():
		print("[G2DCapture] ERROR: missing saved_state.json")
		return false
	if int(before.get("entity_count", -1)) != int(after.get("entity_count", -2)):
		print("[G2DCapture] MISMATCH entity_count")
		ok = false
	if _norm_ints(before.get("wall_hp", [])) != _norm_ints(after.get("wall_hp", [])):
		print("[G2DCapture] MISMATCH wall_hp ", before.get("wall_hp", []), " vs ", after.get("wall_hp", []))
		ok = false
	if _norm_specs(before.get("wall_specs", [])) != _norm_specs(after.get("wall_specs", [])):
		print("[G2DCapture] MISMATCH wall_specs")
		ok = false
	if _norm_int_dict(before.get("owner_counts", {})) != _norm_int_dict(after.get("owner_counts", {})):
		print("[G2DCapture] MISMATCH owner_counts ", before.get("owner_counts", {}), " vs ", after.get("owner_counts", {}))
		ok = false
	if int(before.get("roster_next", -1)) != int(after.get("roster_next", -2)):
		print("[G2DCapture] MISMATCH roster_next")
		ok = false
	if _norm_int_dict(before.get("selected_next", {})) != _norm_int_dict(after.get("selected_next", {})):
		print("[G2DCapture] MISMATCH selected_next")
		ok = false
	if _norm_int_dict(before.get("last_dispatched", {})) != _norm_int_dict(after.get("last_dispatched", {})):
		print("[G2DCapture] MISMATCH last_dispatched ", before.get("last_dispatched", {}), " vs ", after.get("last_dispatched", {}))
		ok = false
	var b_entities: Array = before.get("entities", [])
	var a_entities: Array = after.get("entities", [])
	if b_entities.size() != a_entities.size():
		ok = false
	else:
		for i in range(b_entities.size()):
			var b = b_entities[i]
			var a = a_entities[i]
			if int(b.get("id", -1)) != int(a.get("id", -2)) or int(b.get("faction", -1)) != int(a.get("faction", -2)):
				print("[G2DCapture] MISMATCH entity identity ", b, " vs ", a)
				ok = false
			if int(b.get("health", -1)) != int(a.get("health", -2)) or bool(b.get("destroyed", false)) != bool(a.get("destroyed", true)):
				print("[G2DCapture] MISMATCH entity state ", b, " vs ", a)
				ok = false
	print("[G2DCapture] state_compare=%s" % str(ok))
	return ok


func _norm_ints(raw) -> Array:
	var out: Array = []
	if raw is Array:
		for value in raw:
			out.append(int(value))
	return out


func _norm_int_dict(raw) -> Dictionary:
	var out: Dictionary = {}
	if raw is Dictionary:
		for key in raw.keys():
			out[str(key)] = int(raw[key])
	return out


func _norm_specs(raw) -> Array:
	var out: Array = []
	if raw is Array:
		for spec in raw:
			if not spec is Dictionary:
				continue
			var origin = spec.get("origin", [])
			var size = spec.get("size", [])
			out.append([
				int(origin[0]) if origin is Array and origin.size() == 2 else -1,
				int(origin[1]) if origin is Array and origin.size() == 2 else -1,
				int(size[0]) if size is Array and size.size() == 2 else -1,
				int(size[1]) if size is Array and size.size() == 2 else -1,
				bool(spec.get("breakable", false)),
			])
	return out


func _advance_to(target: float) -> void:
	var guard: int = 0
	while guard < 20000:
		guard += 1
		if _main == null or not is_instance_valid(_main):
			return
		if float(_main.game_elapsed_time) >= target:
			return
		await process_frame


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var tex: ViewportTexture = get_root().get_texture()
	if tex == null:
		_exit_code = 3
		return
	var img: Image = tex.get_image()
	if img == null:
		_exit_code = 3
		return
	_shot_count += 1
	var path: String = "%s/%02d_%s.png" % [_out_dir, _shot_count, label]
	img.save_png(path)
	print("[G2DCapture] shot %s" % path)


func _write_json(name: String, data: Dictionary) -> void:
	var file: FileAccess = FileAccess.open("%s/%s" % [_out_dir, name], FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(data, "  "))
		file.close()


func _read_json(name: String) -> Dictionary:
	var path: String = "%s/%s" % [_out_dir, name]
	if not FileAccess.file_exists(path):
		return {}
	var file: FileAccess = FileAccess.open(path, FileAccess.READ)
	if file == null:
		return {}
	var parsed = JSON.parse_string(file.get_as_text())
	file.close()
	return parsed if parsed is Dictionary else {}


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback
