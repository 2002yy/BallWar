extends SceneTree

# G5-E2-A cross-process regression: save before the 360-second trigger, resume
# in a cold process, and prove the cross fires exactly once at the configured
# tick with the same 144-cell neutralization on a 20x20 controlled fixture.
#
# Usage (same APPDATA for both phases):
#   G5E2A_XPHASE=save   godot --headless --path . --script res://scripts/tests/central_collapse_cross_process.gd
#   G5E2A_XPHASE=resume godot --headless --path . --script res://scripts/tests/central_collapse_cross_process.gd

const GRID: int = 20
const PREVIEW_TICK: int = 120
const APPLY_TICK: int = 180
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var phase: String = OS.get_environment("G5E2A_XPHASE").strip_edges().to_lower()
	if not phase in ["save", "resume"]:
		printerr("[G5E2A] set G5E2A_XPHASE=save|resume")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_main = MainScene.new()
	_main.name = "G5E2ACrossProcess"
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


func _start_match() -> bool:
	var config := FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, 1, MapRules.TERRITORY_NEUTRAL_EXPERIMENT
	)
	if not _main.start_formal_match(config):
		return false
	await create_timer(0.2).timeout
	return _main.enable_central_collapse_event(PREVIEW_TICK, APPLY_TICK)


func _run_save() -> void:
	var started: bool = await _start_match()
	if not started:
		printerr("[G5E2A] match or event start failed")
		quit(4)
		return
	var guard: int = 0
	while _main.match_tick < 60 and guard < 600:
		guard += 1
		await process_frame
	var saved: Dictionary = _main._save_game_progress()
	if not bool(saved.get("ok", false)):
		printerr("[G5E2A] save failed: %s" % str(saved.get("error_message", "")))
		quit(4)
		return
	print("[G5E2A] SAVED tick=%d neutral=%d triggered=%s" % [
		_main.match_tick, _main.runtime.battlefield.count_neutral_cells(),
		str(_main.runtime.central_collapse.is_triggered()),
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
	if _main.runtime.central_collapse == null:
		printerr("[G5E2A] restored event missing")
		quit(5)
		return
	var before_trigger: bool = bool(_main.runtime.central_collapse.is_triggered())
	guard = 0
	while _main.match_tick < APPLY_TICK + 20 and guard < 4000:
		guard += 1
		await process_frame
	var field = _main.runtime.battlefield
	var triggered: bool = bool(_main.runtime.central_collapse.is_triggered())
	var applied_tick: int = int(_main.runtime.central_collapse.applied_tick())
	var changed: int = int(_main.runtime.central_collapse.changed_cells())
	var neutral: int = field.count_neutral_cells()
	print("[G5E2A] RESUME tick=%d before=%s triggered=%s applied=%d changed=%d neutral=%d" % [
		_main.match_tick, str(before_trigger), str(triggered), applied_tick, changed, neutral,
	])
	if not before_trigger and triggered and applied_tick == APPLY_TICK and changed == 144 and neutral >= 100:
		print("[G5E2A] PASS")
		quit(0)
	else:
		printerr("[G5E2A] FAIL expected one 144-cell application at tick %d" % APPLY_TICK)
		quit(1)
