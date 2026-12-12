extends SceneTree

# G5-C4 cross-process regression: a real bullet saved next to a permanent B1
# wall must reflect after a cold restart while the player-built auxiliary keeps
# its identity and health.
#
# Usage (same APPDATA for both phases):
#   G5C4_XPHASE=save   godot --headless --path . --script res://scripts/tests/fortress_cross_process.gd
#   G5C4_XPHASE=resume godot --headless --path . --script res://scripts/tests/fortress_cross_process.gd

const GRID: int = 20
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var phase: String = OS.get_environment("G5C4_XPHASE").strip_edges().to_lower()
	if not phase in ["save", "resume"]:
		printerr("[G5C4X] set G5C4_XPHASE=save|resume")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_main = MainScene.new()
	_main.name = "G5C4CrossProcess"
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
		MapRules.BORDER_FORTRESS, 1, MapRules.TERRITORY_CLASSIC
	)
	if not _main.start_formal_match(config):
		printerr("[G5C4X] formal fortress start failed")
		quit(4)
		return
	await create_timer(0.5).timeout
	var development: DevelopmentState = _main.runtime.development
	var state: Dictionary = development.export_state()
	var materials: Array = state.get("material_balances", [0, 0, 0, 0])
	materials[0] = 50
	state["material_balances"] = materials
	var modes: Array = state.get("modes", [0, 0, 0, 0])
	modes[0] = int(DevelopmentState.Mode.CONSTRUCTION)
	state["modes"] = modes
	if not development.import_state(state):
		printerr("[G5C4X] development fixture import failed")
		quit(4)
		return
	_main._apply_development_derived(0)
	var cell: Vector2i = _main._find_default_construction_cell(0)
	if not _main._try_build_auxiliary(0, cell, int(FactionAIState.Controller.HUMAN)):
		printerr("[G5C4X] auxiliary build failed")
		quit(4)
		return
	var aux = _main.runtime.combat_turrets.get(5)
	if aux == null or not is_instance_valid(aux):
		printerr("[G5C4X] auxiliary 5 missing")
		quit(4)
		return
	var field = _main.runtime.battlefield
	var terrain = field.fortress
	if terrain == null:
		printerr("[G5C4X] fortress terrain missing")
		quit(4)
		return
	var wall_rect: Rect2 = terrain.wall_rect(terrain.active_wall_ids()[0])
	var start_local := Vector2(wall_rect.get_center().x, wall_rect.position.y - 4.0)
	var bullet = _main.runtime.bullet_pool.spawn_bullet(
		0, field.to_global(start_local), Vector2.DOWN, field, _main.runtime.combat_turrets
	)
	if bullet == null:
		printerr("[G5C4X] bullet spawn failed")
		quit(4)
		return
	var saved: Dictionary = _main._save_game_progress()
	if not bool(saved.get("ok", false)):
		printerr("[G5C4X] save failed: %s" % str(saved.get("error_message", "")))
		quit(4)
		return
	print("[G5C4X] SAVED aux=%d health=%d/%d walls=%d reflections=%d bullets=%d" % [
		int(_main.runtime.turret_roster.id_of(aux)), int(aux.health), int(aux.max_health),
		terrain.wall_count(), int(terrain.total_reflections), _main.runtime.bullet_pool.get_active_count(),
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
	var field = _main.runtime.battlefield
	var terrain = field.fortress if field != null else null
	var aux = _main.runtime.combat_turrets.get(5)
	if terrain == null or aux == null or not is_instance_valid(aux):
		printerr("[G5C4X] restored fortress or auxiliary 5 missing")
		quit(5)
		return
	var health_max: int = int(aux.max_health)
	var health_before: int = int(aux.health)
	var reflections_before: int = int(terrain.total_reflections)
	var ticks: int = 0
	while ticks < 180 and int(terrain.total_reflections) <= 0:
		await physics_frame
		ticks += 1
	var reflections_after: int = int(terrain.total_reflections)
	var health_after: int = int(aux.health)
	print("[G5C4X] RESUME aux=%d health=%d->%d/%d walls=%d reflections=%d->%d ticks=%d" % [
		int(_main.runtime.turret_roster.id_of(aux)), health_before, health_after, health_max,
		terrain.wall_count(), reflections_before, reflections_after, ticks,
	])
	if reflections_after >= 1 and health_after == health_max:
		print("[G5C4X] PASS")
		quit(0)
	else:
		printerr("[G5C4X] FAIL expected reflection and intact auxiliary")
		quit(1)
