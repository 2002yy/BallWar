extends SceneTree

# G5-E3-B/C continuous vs cold-start hash check with real active bullets and an
# active gravity lens. Phases: baseline, save (cut at 300), resume.
#
# The baseline and the resumed run are stored in separate dictionaries. The
# resume verdict requires every tick in CUT_TICK+1..END_TICK to be actually
# observed; a missing tick is a failure, never a silent pass against the
# baseline file. G5E3B_HASH_DROP_TICK deliberately skips one tick so the
# negative control can prove the check fails when evidence is missing.
#
# Usage (same APPDATA for save/resume):
#   G5E3B_HASH_PHASE=baseline G5E3B_HASH_FILE=... godot ...
#   G5E3B_HASH_PHASE=save     G5E3B_HASH_FILE=... godot ...
#   G5E3B_HASH_PHASE=resume   G5E3B_HASH_FILE=... godot ...

const GRID: int = 20
const APPLY_TICK: int = 120
const END_TICK: int = 500
const CUT_TICK: int = 300
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

var _main = null
var _phase: String = ""
var _hash_path: String = ""
var _baseline_hashes: Dictionary = {}
var _resume_hashes: Dictionary = {}
var _spawned: bool = false
var _drop_tick: int = -1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_phase = OS.get_environment("G5E3B_HASH_PHASE").strip_edges().to_lower()
	_hash_path = OS.get_environment("G5E3B_HASH_FILE").strip_edges()
	_drop_tick = _env_int("G5E3B_HASH_DROP_TICK", -1)
	if not _phase in ["baseline", "save", "resume"] or _hash_path.is_empty():
		printerr("[G5E3BHash] set G5E3B_HASH_PHASE and G5E3B_HASH_FILE")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_main = MainScene.new()
	_main.name = "G5E3BHash"
	_main.match_seed = 20001
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 10
	_main.selected_save_slot = 7
	get_root().add_child(_main)
	await process_frame
	if _phase == "resume":
		_main._continue_saved_game()
		var guard: int = 0
		while guard < 600:
			guard += 1
			if _main.runtime != null and _main.runtime.battlefield != null \
				and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
				break
			await process_frame
		_baseline_hashes = _read_hashes()
		_spawned = true
	else:
		var config := FormalMatchConfigScript.make(
			"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, GRID,
			"elimination", 15, 0, 2, 5, true,
			MapRules.CLASSIC_PLAINS, 1, MapRules.TERRITORY_CLASSIC
		)
		if not _main.start_formal_match(config):
			printerr("[G5E3BHash] match failed")
			quit(4)
			return
		await create_timer(0.2).timeout
		if not _main.enable_gravity_lens_event(60, APPLY_TICK, END_TICK, 1.0):
			printerr("[G5E3BHash] lens enable failed")
			quit(4)
			return
		if _phase == "resume":
			_baseline_hashes = _read_hashes()
	await _run_loop()


func _run_loop() -> void:
	var guard: int = 0
	while _main.match_tick < END_TICK and guard < 8000:
		guard += 1
		await physics_frame
		var tick: int = int(_main.match_tick)
		if tick >= 70 and not _spawned:
			_spawn_wave()
			_spawned = true
		if _phase == "save" and tick >= CUT_TICK:
			_main.runtime.telemetry.tick = _main.match_tick
			var saved: Dictionary = _main._save_game_progress()
			if not bool(saved.get("ok", false)):
				printerr("[G5E3BHash] save failed: %s" % str(saved.get("error_message", "")))
				quit(5)
				return
			print("[G5E3BHash] SAVED tick=%d" % _main.match_tick)
			quit(0)
			return
		if _phase == "baseline":
			_baseline_hashes[str(tick)] = _bullet_hash()
			if tick >= 300 and tick <= 310:
				_dump_or_compare(tick)
		elif _phase == "resume":
			if tick == _drop_tick:
				print("[G5E3BHash] NEGATIVE_CONTROL dropped tick=%d" % tick)
			else:
				_resume_hashes[str(tick)] = _bullet_hash()
			if tick >= 300 and tick <= 310:
				_dump_or_compare(tick)
	if _phase == "baseline":
		_write_hashes()
		print("[G5E3BHash] BASELINE ticks=%d" % _baseline_hashes.size())
		quit(0)
	elif _phase == "resume":
		var missing: int = 0
		var mismatches: int = 0
		var checked: int = 0
		for tick in range(CUT_TICK + 1, END_TICK + 1):
			var key := str(tick)
			if not _resume_hashes.has(key):
				missing += 1
				if missing <= 3:
					printerr("[G5E3BHash] missing resume tick=%d" % tick)
				continue
			if not _baseline_hashes.has(key):
				missing += 1
				if missing <= 3:
					printerr("[G5E3BHash] missing baseline tick=%d" % tick)
				continue
			checked += 1
			if int(_baseline_hashes[key]) != int(_resume_hashes[key]):
				mismatches += 1
				if mismatches <= 3:
					printerr("[G5E3BHash] mismatch tick=%d baseline=%s resume=%s" % [
						tick, str(_baseline_hashes[key]), str(_resume_hashes[key])
					])
		print("[G5E3BHash] RESUME required=%d checked=%d missing=%d mismatches=%d" % [
			END_TICK - CUT_TICK, checked, missing, mismatches
		])
		quit(0 if missing == 0 and mismatches == 0 and checked == END_TICK - CUT_TICK else 1)


func _env_int(name: String, fallback: int) -> int:
	var text: String = OS.get_environment(name).strip_edges()
	if text.is_valid_int():
		return int(text)
	return fallback


func _spawn_wave() -> void:
	var map_size: float = float(_main.runtime.battlefield.grid_size * _main.runtime.battlefield.cell_size)
	for index in range(40):
		var position := Vector2(map_size * 0.25, map_size * 0.12 + float(index) * (map_size * 0.20 / 39.0))
		_main.runtime.bullet_pool.spawn_bullet(
			0, _main.runtime.battlefield.to_global(position), Vector2.DOWN,
			_main.runtime.battlefield, _main.runtime.combat_turrets
		)


func _dump_or_compare(tick: int) -> void:
	var dump_path: String = OS.get_environment("G5E3B_HASH_DUMP").strip_edges()
	if dump_path.is_empty():
		return
	var states: Array[String] = _bullet_states()
	var file_path: String = "%s.%d" % [dump_path, tick]
	if _phase == "baseline":
		var file: FileAccess = FileAccess.open(file_path, FileAccess.WRITE)
		if file != null:
			for line in states:
				file.store_line(line)
			file.close()
		return
	if not FileAccess.file_exists(file_path):
		return
	var baseline: Array[String] = []
	var read_file: FileAccess = FileAccess.open(file_path, FileAccess.READ)
	while not read_file.eof_reached():
		var line: String = read_file.get_line().strip_edges()
		if not line.is_empty():
			baseline.append(line)
	read_file.close()
	baseline.sort()
	states.sort()
	if baseline != states:
		printerr("[G5E3BHash] state dump differs at tick %d baseline=%d resume=%d" % [tick, baseline.size(), states.size()])
		for index in range(mini(baseline.size(), states.size())):
			if baseline[index] != states[index]:
				printerr("  B: %s" % baseline[index])
				printerr("  R: %s" % states[index])
				break


func _bullet_states() -> Array[String]:
	var parts: Array[String] = []
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet == null or not is_instance_valid(bullet) or not bool(bullet.is_active):
			continue
		var local: Vector2 = _main.runtime.battlefield.to_local(bullet.global_position)
		parts.append("%d|%.6f|%.6f|%.6f|%.6f|%d|%.4f|%d|%d" % [
			int(bullet.spawn_serial), local.x, local.y, bullet.direction.x, bullet.direction.y,
			int(bullet.faction_id), float(bullet.age), int(bullet.last_cell.x), int(bullet.last_cell.y),
		])
	return parts


func _bullet_hash() -> int:
	var parts: Array[String] = _bullet_states()
	parts.sort()
	return hash("|".join(parts))


func _write_hashes() -> void:
	var file: FileAccess = FileAccess.open(_hash_path, FileAccess.WRITE)
	if file == null:
		printerr("[G5E3BHash] cannot write %s" % _hash_path)
		return
	for tick in range(0, END_TICK + 1):
		var key := str(tick)
		if _baseline_hashes.has(key):
			file.store_line("%d\t%d" % [tick, int(_baseline_hashes[key])])
	file.close()


func _read_hashes() -> Dictionary:
	var out: Dictionary = {}
	if not FileAccess.file_exists(_hash_path):
		return out
	var file: FileAccess = FileAccess.open(_hash_path, FileAccess.READ)
	if file == null:
		return out
	while not file.eof_reached():
		var line: String = file.get_line().strip_edges()
		if line.is_empty():
			continue
		var parts: PackedStringArray = line.split("\t")
		if parts.size() != 2:
			continue
		out[parts[0]] = int(parts[1])
	file.close()
	return out
