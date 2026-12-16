extends SceneTree

# G5-C5 real-window probe: capture the setup panel for each formal map and a
# short board view after creating each map. Not part of the headless suite.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

const GRID: int = 40
var _main = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var shot_dir: String = OS.get_environment("C5_SHOT_DIR").strip_edges()
	if shot_dir.is_empty():
		printerr("[C5Probe] set C5_SHOT_DIR")
		quit(2)
		return
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "C5Probe"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	await process_frame
	_main._show_formal_setup()
	await process_frame
	await process_frame
	var panel = _main._formal_setup_panel
	if panel == null:
		printerr("[C5Probe] setup panel missing")
		quit(3)
		return
	var ids: Array[String] = MapRules.formal_map_ids()
	for index in range(ids.size()):
		panel._map_option.select(index)
		panel._on_map_selected(index)
		await process_frame
		await RenderingServer.frame_post_draw
		_save_shot(shot_dir.path_join("setup_%s.png" % ids[index]))
		print("[C5Probe] setup %s" % ids[index])
	_main._close_formal_setup()
	await process_frame
	for map_id in ids:
		var fc: int = MapRules.faction_count(map_id)
		var ctrls: Array = []
		var personas: Array = []
		for fi in range(fc):
			ctrls.append(1 if fi == 0 else 2)
			personas.append(fi % 4)
		var map_grid: int = MapRules.default_grid_size(map_id)
		var config := FormalMatchConfigScript.make(
			"command", 0, ctrls, personas, 20001, map_grid,
			"elimination", 15, 0, 2, 5, true,
			map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC
		)
		if not _main.start_formal_match(config):
			printerr("[C5Probe] start failed for %s" % map_id)
			quit(4)
			return
		await create_timer(3.0).timeout
		await RenderingServer.frame_post_draw
		_save_shot(shot_dir.path_join("board_%s.png" % map_id))
		print("[C5Probe] board %s tick=%d entities=%d" % [map_id, _main.match_tick, _main.runtime.combat_turrets.size()])
		_main._close_formal_setup()
		await process_frame
	quit(0)


func _save_shot(path: String) -> void:
	var image: Image = get_root().get_texture().get_image()
	if image == null:
		printerr("[C5Probe] no frame image")
		return
	image.save_png(path)
