extends SceneTree

# G5-E2-B real-window probe: before the collapse, at the collapse, and after
# partial reclaim. Ticks are accelerated for the screenshot run; geometry and
# the neutralization transaction are the production implementation.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var shot_dir: String = OS.get_environment("E2B_SHOT_DIR").strip_edges()
	if shot_dir.is_empty():
		printerr("[E2BProbe] set E2B_SHOT_DIR")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "E2BProbe"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], 20001, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, 1, MapRules.TERRITORY_NEUTRAL_EXPERIMENT
	)
	if not _main.start_formal_match(config):
		printerr("[E2BProbe] match failed")
		quit(3)
		return
	await create_timer(0.3).timeout
	if not _main.enable_central_collapse_event(60, 120):
		printerr("[E2BProbe] collapse enable failed")
		quit(4)
		return
	if not await _wait_ticks(55):
		printerr("[E2BProbe] pre-collapse tick missed")
		quit(5)
		return
	await _shot(shot_dir.path_join("collapse_before.png"))
	print("[E2BProbe] before tick=%d neutral=%d" % [_main.match_tick, _main.runtime.battlefield.count_neutral_cells()])
	if not await _wait_ticks(130):
		printerr("[E2BProbe] collapse tick missed")
		quit(5)
		return
	await _shot(shot_dir.path_join("collapse_instant.png"))
	print("[E2BProbe] instant tick=%d neutral=%d" % [_main.match_tick, _main.runtime.battlefield.count_neutral_cells()])
	if not await _wait_ticks(2400):
		printerr("[E2BProbe] reclaim tick missed")
		quit(5)
		return
	await _shot(shot_dir.path_join("collapse_reclaim.png"))
	print("[E2BProbe] reclaim tick=%d neutral=%d" % [_main.match_tick, _main.runtime.battlefield.count_neutral_cells()])
	quit(0)


func _wait_ticks(target: int) -> bool:
	var guard: int = 0
	while _main.match_tick < target and guard < 4000:
		guard += 1
		await process_frame
	return _main.match_tick >= target


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image != null:
		image.save_png(path)
