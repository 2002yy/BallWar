extends SceneTree

# G5-C2 cross-process neutral territory fixture.
#
# Phase "save" creates a controlled border_facility match with the neutral
# territory rule, neutralizes a small region and writes slot 5. Phase "resume"
# cold-loads that save in a new process and verifies owner=4 and the counts.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const GRID: int = 20
const SLOT: int = 5
const REGION: Array = [Vector2i(1, 1), Vector2i(1, 2), Vector2i(2, 1)]

var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var phase: String = OS.get_environment("NEUTRAL_PHASE").strip_edges().to_lower()
	if not phase in ["save", "resume"]:
		printerr("[NeutralCross] set NEUTRAL_PHASE=save|resume")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	_main = MainScene.new()
	_main.name = "NeutralCross"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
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
		"elimination", 15, 0, 2, SLOT, true,
		MapRules.BORDER_FACILITY, 1, MapRules.TERRITORY_NEUTRAL_EXPERIMENT
	)
	if not _main.start_formal_match(config, true):
		printerr("[NeutralCross] match start failed")
		quit(3)
		return
	await process_frame
	var field = _main.runtime.battlefield
	var changed: int = field.neutralize_region(REGION)
	if changed != REGION.size():
		printerr("[NeutralCross] neutralize failed: %d" % changed)
		quit(4)
		return
	_main.match_tick = 30
	_main.game_elapsed_time = 0.5
	_main.runtime.telemetry.tick = 30
	var saved: Dictionary = _main._save_game_progress()
	if not bool(saved.get("ok", false)):
		printerr("[NeutralCross] save failed: %s" % str(saved.get("error_message", "")))
		quit(5)
		return
	var payload: Dictionary = _read_payload()
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	if clean.has("_invalid_reason"):
		printerr("[NeutralCross] save invalid: %s" % str(clean.get("_invalid_reason", "")))
		quit(5)
		return
	print("[NeutralCross] SAVED neutral=%d map=%s rule=%s" % [
		field.count_neutral_cells(), str(payload.get("map_id", "")), str(payload.get("territory_rule", "")),
	])
	quit(0)


func _run_resume() -> void:
	_main._continue_saved_game()
	var guard: int = 0
	while guard < 600 and (_main._restore_barrier_active or _main.bullet_restore_queue.pending_count() > 0):
		guard += 1
		await process_frame
	await process_frame
	if _main.runtime == null or _main.runtime.battlefield == null:
		printerr("[NeutralCross] restore lost the battlefield")
		quit(5)
		return
	var field = _main.runtime.battlefield
	if field.count_neutral_cells() != REGION.size():
		printerr("[NeutralCross] neutral count %d" % field.count_neutral_cells())
		quit(5)
		return
	for cell in REGION:
		if not field.is_neutral_cell(cell):
			printerr("[NeutralCross] cell %s is not neutral" % str(cell))
			quit(5)
			return
	print("[NeutralCross] RESUME neutral=%d map=%s rule=%s" % [
		field.count_neutral_cells(), _main.runtime.map_id, _main.runtime.territory_rule,
	])
	print("[NeutralCross] PASS")
	quit(0)


func _read_payload() -> Dictionary:
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(SLOT))
	return read_result.get("data", {}) if read_result is Dictionary else {}
