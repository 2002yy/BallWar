extends SceneTree

# G5-E3-B real-window visual probe. The board is set to a single owner so the
# bullets are not consumed by territory capture; this is a trajectory
# visualization fixture, not a balance measurement.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var shot_dir: String = OS.get_environment("G5E3B_SHOT_DIR").strip_edges()
	if shot_dir.is_empty():
		printerr("[G5E3BProbe] set G5E3B_SHOT_DIR")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "G5E3BProbe"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, 1, MapRules.TERRITORY_CLASSIC
	)
	if not _main.start_formal_match(config):
		printerr("[G5E3BProbe] match failed")
		quit(3)
		return
	await create_timer(0.2).timeout
	if not _main.enable_gravity_lens_event(30, 60, 500, 1.0):
		printerr("[G5E3BProbe] lens enable failed")
		quit(4)
		return
	var guard: int = 0
	while _main.match_tick < 70 and guard < 600:
		guard += 1
		await process_frame
	var field = _main.runtime.gravity_field
	if field == null or not bool(field.active):
		printerr("[G5E3BProbe] lens not active")
		quit(4)
		return
	# Visualization fixture: one owner means no territory capture consumes the
	# bullets while the lens is on. The field math is unchanged.
	for x in range(_main.runtime.battlefield.grid_size):
		for y in range(_main.runtime.battlefield.grid_size):
			_main.runtime.battlefield.owners[x][y] = 0
	_main.runtime.battlefield.rebuild_owner_counts()
	var map_size: float = float(_main.runtime.battlefield.grid_size * _main.runtime.battlefield.cell_size)
	for index in range(60):
		var y: float = map_size * 0.20 + float(index) * (map_size * 0.60 / 59.0)
		_main.runtime.bullet_pool.spawn_bullet(
			0, _main.runtime.battlefield.to_global(Vector2(map_size * 0.22, y)),
			Vector2.RIGHT, _main.runtime.battlefield, _main.runtime.combat_turrets
		)
	await create_timer(2.0).timeout
	await RenderingServer.frame_post_draw
	_save_shot(shot_dir.path_join("gravity_lens_1.png"))
	print("[G5E3BProbe] shot1 tick=%d active=%s" % [_main.match_tick, str(field.active)])
	await create_timer(2.0).timeout
	await RenderingServer.frame_post_draw
	_save_shot(shot_dir.path_join("gravity_lens_2.png"))
	print("[G5E3BProbe] shot2 tick=%d active=%s" % [_main.match_tick, str(field.active)])
	quit(0)


func _save_shot(path: String) -> void:
	var image: Image = get_root().get_texture().get_image()
	if image != null:
		image.save_png(path)
