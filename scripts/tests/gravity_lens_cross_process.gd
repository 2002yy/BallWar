extends SceneTree

# G5-E3-B cross-process: save while the lens is active, resume, and prove the
# saved bullet keeps bending; after the end tick the field detaches and leaves
# the current direction alone.
#
# Usage (same APPDATA for both phases):
#   G5E3B_XPHASE=save   godot --headless --path . --script res://scripts/tests/gravity_lens_cross_process.gd
#   G5E3B_XPHASE=resume godot --headless --path . --script res://scripts/tests/gravity_lens_cross_process.gd

const GRID: int = 20
const PREVIEW_TICK: int = 30
const APPLY_TICK: int = 60
const END_TICK: int = 240
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var phase: String = OS.get_environment("G5E3B_XPHASE").strip_edges().to_lower()
	if not phase in ["save", "resume"]:
		printerr("[G5E3B] set G5E3B_XPHASE=save|resume")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_main = MainScene.new()
	_main.name = "G5E3BCrossProcess"
	_main.match_seed = 20001
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 10
	_main.selected_save_slot = 7
	get_root().add_child(_main)
	await process_frame
	await process_frame
	if phase == "save":
		await _run_save()
	else:
		await _run_resume()


func _run_save() -> void:
	var config := FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, 1, MapRules.TERRITORY_CLASSIC
	)
	if not _main.start_formal_match(config):
		printerr("[G5E3B] formal match failed")
		quit(4)
		return
	await create_timer(0.2).timeout
	if not _main.enable_gravity_lens_event(PREVIEW_TICK, APPLY_TICK, END_TICK, 1.0):
		printerr("[G5E3B] lens enable failed")
		quit(4)
		return
	var guard: int = 0
	while _main.match_tick < APPLY_TICK + 20 and guard < 600:
		guard += 1
		await process_frame
	var field = _main.runtime.gravity_field
	if field == null or not bool(field.active):
		printerr("[G5E3B] lens not active before save")
		quit(4)
		return
	var field_pos: Vector2 = field.center + Vector2(-field.outer_radius * 0.3, -60.0)
	var bullet = _main.runtime.bullet_pool.spawn_bullet(
		0, _main.runtime.battlefield.to_global(field_pos), Vector2.DOWN,
		_main.runtime.battlefield, _main.runtime.combat_turrets
	)
	if bullet == null:
		printerr("[G5E3B] bullet spawn failed")
		quit(4)
		return
	var saved: Dictionary = _main._save_game_progress()
	if not bool(saved.get("ok", false)):
		printerr("[G5E3B] save failed: %s" % str(saved.get("error_message", "")))
		quit(4)
		return
	print("[G5E3B] SAVED tick=%d active=%s dir=(%.3f,%.3f) serial=%d" % [
		_main.match_tick, str(field.active), bullet.direction.x, bullet.direction.y, int(bullet.spawn_serial),
	])
	quit(0)


func _run_resume() -> void:
	_main._continue_saved_game()
	var guard: int = 0
	while guard < 600:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await process_frame
	var field = _main.runtime.gravity_field
	if field == null or not bool(field.active):
		printerr("[G5E3B] restored lens missing or inactive")
		quit(5)
		return
	var bullet = null
	for candidate in _main.runtime.bullet_pool.get_active_bullets():
		if int(candidate.faction_id) == 0:
			bullet = candidate
			break
	if bullet == null:
		printerr("[G5E3B] restored bullet missing")
		quit(5)
		return
	var before: Vector2 = bullet.direction
	for index in range(30):
		await physics_frame
	var after: Vector2 = bullet.direction
	var bent: float = absf(before.angle_to(after))
	print("[G5E3B] RESUME tick=%d active=%s bent=%.4f dir=(%.3f,%.3f)" % [
		_main.match_tick, str(field.active), bent, after.x, after.y,
	])
	guard = 0
	while _main.match_tick < END_TICK + 5 and guard < 4000:
		guard += 1
		await process_frame
	if not bool(field.ended) or _main.runtime.bullet_pool.gravity_field != null:
		printerr("[G5E3B] lens did not end cleanly")
		quit(6)
		return
	var stable_before: Vector2 = Vector2.ZERO
	var stable_after: Vector2 = Vector2.ZERO
	var stable_ok: bool = true
	if is_instance_valid(bullet) and bool(bullet.is_active):
		stable_before = bullet.direction
		for index in range(10):
			await physics_frame
		stable_after = bullet.direction
		stable_ok = stable_before.distance_to(stable_after) <= 0.0001
	if bent > 0.01 and stable_ok:
		print("[G5E3B] PASS bent=%.4f stable=%s" % [bent, str(stable_ok)])
		quit(0)
	else:
		printerr("[G5E3B] FAIL bent=%.4f stable=%s" % [bent, str(stable_ok)])
		quit(1)
