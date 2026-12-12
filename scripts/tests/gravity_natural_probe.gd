extends SceneTree

# G5-E3-B real-window natural match probe. Four AI factions fight normally; the
# lens is enabled on an accelerated window so the screenshot can be captured
# during an actual engagement. No owner grid tampering.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var shot_dir: String = OS.get_environment("G5E3B_SHOT_DIR").strip_edges()
	if shot_dir.is_empty():
		printerr("[G5E3BNatural] set G5E3B_SHOT_DIR")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "G5E3BNatural"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	if not _main.start_ai_lab(GRID, [2, 2, 2, 2], [0, 1, 2, 3], 2):
		printerr("[G5E3BNatural] match failed")
		quit(3)
		return
	await create_timer(0.2).timeout
	if not _main.enable_gravity_lens_event(60, 120, 3000, 1.0):
		printerr("[G5E3BNatural] lens enable failed")
		quit(4)
		return
	if not await _wait_ticks(1800):
		printerr("[G5E3BNatural] first window missed")
		quit(5)
		return
	await _shot(shot_dir.path_join("gravity_natural_1.png"))
	print("[G5E3BNatural] shot1 tick=%d active=%s bullets=%d" % [
		_main.match_tick, str(_main.runtime.gravity_field.active), _main.runtime.bullet_pool.get_active_count(),
	])
	if not await _wait_ticks(2400):
		printerr("[G5E3BNatural] second window missed")
		quit(5)
		return
	await _shot(shot_dir.path_join("gravity_natural_2.png"))
	print("[G5E3BNatural] shot2 tick=%d active=%s bullets=%d" % [
		_main.match_tick, str(_main.runtime.gravity_field.active), _main.runtime.bullet_pool.get_active_count(),
	])
	quit(0)


func _wait_ticks(target: int) -> bool:
	var guard: int = 0
	while _main.match_tick < target and guard < 6000:
		guard += 1
		await process_frame
	return _main.match_tick >= target


func _shot(path: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image != null:
		image.save_png(path)
