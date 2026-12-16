extends SceneTree

# M1-3 controlled real-window acceptance for strategic_crossroads:
# formal setup preview (6 maps, 40x40, neutral region + permanent/breakable walls),
# formal command match with mixed walls and 64 neutral cells, a real human
# purchase, gate destruction visual/state check, and board-only screenshots.
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 --script res://tools/capture/capture_crossroads.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const GRID: int = 40
const SEED: int = 20303

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.STRATEGIC_CROSSROADS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _dispose_main() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	await create_timer(0.12).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null


func _shot(file_name: String) -> void:
	for i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	var err: int = image.save_png("%s/%s.png" % [_out_dir, file_name])
	print("[CrossroadsCapture] %s -> %s" % [file_name, "ok" if err == OK else "err %d" % err])
	if err != OK:
		_failures += 1


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[CrossroadsCapture] check ok: %s" % label)
	else:
		_failures += 1
		print("[CrossroadsCapture] check FAIL: %s" % label)


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://crossroads_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "CrossroadsCaptureProbe"
	get_root().add_child(_main)
	for i in range(8):
		await process_frame
	_main.selected_grid_size = GRID
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	# 1) Formal setup preview with strategic_crossroads selected.
	_main._show_formal_setup()
	for i in range(3):
		await process_frame
	var setup = _main._formal_setup_panel
	_check(setup != null, "formal setup panel opens")
	if setup != null:
		_check(setup._map_option.item_count == 7, "setup lists seven formal maps")
		var cross_index: int = setup._map_ids.find(MapRules.STRATEGIC_CROSSROADS)
		_check(cross_index >= 0, "setup lists strategic_crossroads")
		if cross_index >= 0:
			setup._map_option.select(cross_index)
			setup._on_map_selected(cross_index)
		for i in range(3):
			await process_frame
		_check(setup._faction_option.item_count == 4, "crossroads setup offers four command factions")
		_check(setup._controller_options.size() == 4, "crossroads lab rows show four factions")
		_check(setup._grid_option.get_selected_id() == 40, "crossroads setup defaults to 40x40")
		_check(setup._grid_option.item_count == 1, "crossroads setup offers only 40x40")
		_check(setup._map_preview.map_id == MapRules.STRATEGIC_CROSSROADS, "crossroads preview map id")
		_check(setup._map_preview.grid_size == 40, "crossroads preview uses 40 grid")
		await _shot("m3_crossroads_setup_preview")
		_main._close_formal_setup()
		await process_frame
	# 2) Real formal command match on strategic_crossroads (normal entry).
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	if not _main.start_formal_match(_config(), false):
		print("[CrossroadsCapture] ERROR: strategic crossroads formal match failed to start")
		await _dispose_main()
		quit(4)
		return
	for i in range(160):
		await physics_frame
	for i in range(2):
		await process_frame
	var runtime = _main.runtime
	var field = runtime.battlefield
	var terrain = field.fortress
	_check(runtime.map_id == MapRules.STRATEGIC_CROSSROADS, "runtime map is strategic_crossroads")
	_check(runtime.faction_count == 4, "runtime has four factions")
	_check(field.grid_size == 40 and field.total_cells() == 1600, "battlefield is 40x40 with denominator 1600")
	_check(field.count_cells_by_team() == {0: 384, 1: 384, 2: 384, 3: 384}, "initial territory 384 each")
	_check(field.count_neutral_cells() == 64, "central 8x8 neutral region has 64 cells")
	_check(terrain != null and terrain.wall_count() == 8, "eight walls attached")
	if terrain != null:
		var types_ok: bool = true
		for id in range(1, 9):
			if terrain.is_wall_breakable(id) != (id in [2, 4, 6, 8]):
				types_ok = false
		_check(types_ok, "four permanent walls and four breakable gates")
		_check(terrain.wall_hp(2) == 3, "breakable gate baseline HP 3")
		_check(terrain.blocked_cells().size() == 72, "72 cells blocked by active walls")
	_check(runtime.turrets.size() == 4 and runtime.chambers.size() == 4, "four turrets and four chambers exist")
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_segments", {})
	_check(segments.size() == 4, "top bar has four faction cards")
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	_check(panel != null, "formal command panel exists")
	if panel != null:
		panel._refresh()
		_check((panel.get("_info_labels") as Array).size() == 4, "formal panel has four faction rows")
	await _shot("m3_crossroads_board")
	if panel != null:
		panel.visible = false
	await _shot("m3_crossroads_board_only")
	if panel != null:
		panel.visible = true
	# 3) Real human operation through panel buttons (reserve mode + buy ball).
	var economy = _main._active_reserve_economy()
	if economy != null:
		var add: int = 200 - int(economy.balance(0))
		if add > 0:
			economy.commit_divert(0, add)
	if panel != null:
		var mode_buttons = panel.get("_mode_buttons")
		if mode_buttons is Array and (mode_buttons as Array).size() >= 4:
			var row0 = (mode_buttons as Array)[0]
			if row0 is Array and (row0 as Array).size() >= 2:
				(row0 as Array)[1].emit_signal("pressed")
		panel._refresh()
		var ball_buttons = panel.get("_ball_buttons")
		if ball_buttons is Array and (ball_buttons as Array).size() >= 4:
			var balls_before: int = runtime.chambers[0].balls.size()
			(ball_buttons as Array)[0].emit_signal("pressed")
			_check(runtime.chambers[0].balls.size() == balls_before + 1, "human panel purchase buys a control ball")
	# 4) Destroy north gate and capture breach state/visual (no land reward).
	if terrain != null:
		var owners_at_breach: String = JSON.stringify(field.owners)
		var neutral_at_breach: int = int(field.count_neutral_cells())
		terrain.damage_wall(2, FortressTerrain.WALL_HEALTH)
		_check(terrain.wall_hp(2) == 0, "north gate destroyed to HP 0")
		_check(terrain.blocked_cells().size() == 68, "destroyed gate removes four blocked cells")
		_check(JSON.stringify(field.owners) == owners_at_breach, "gate destruction does not change owners")
		_check(field.total_cells() == 1600 and int(field.count_neutral_cells()) == neutral_at_breach,
			"denominator 1600 and neutral count remain unchanged by gate destruction")
		for i in range(150):
			await physics_frame
		if panel != null:
			panel.visible = false
		await _shot("m3_crossroads_breach_board_only")
		if panel != null:
			panel.visible = true
	print("[CrossroadsCapture] failures=%d" % _failures)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _dispose_main()
	quit(0 if _failures == 0 else 1)
