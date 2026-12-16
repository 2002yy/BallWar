extends SceneTree

# M1-1 controlled real-window acceptance for the playable six-faction hexagon:
# setup-panel hex preview/60 default, command match with six turrets/chambers/
# top-bar cards/panel rows, a real human purchase, and a real board click to
# activate local gravity inside the hexagon.
# Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 --script res://tools/capture/capture_hexagon6.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const GRID: int = 60
const SEED: int = 20101

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2, 2, 2], [0, 1, 2, 3, 0, 1], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.HEXAGON_6, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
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


func _shot(name: String) -> void:
	for i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	var path: String = "%s/%s.png" % [_out_dir, name]
	var err: int = image.save_png(path)
	print("[M1HexCapture] %s -> %s" % [name, "ok" if err == OK else "err %d" % err])
	if err != OK:
		_failures += 1


func _check(cond: bool, label: String) -> void:
	if cond:
		print("[M1HexCapture] check ok: %s" % label)
	else:
		_failures += 1
		print("[M1HexCapture] check FAIL: %s" % label)


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://hexagon6_capture")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "Hexagon6CaptureProbe"
	get_root().add_child(_main)
	for i in range(8):
		await process_frame
	_main.selected_grid_size = GRID
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	# 1) Setup panel with hex selected (60 default, six factions, compact 40 offered).
	_main._show_formal_setup()
	for i in range(3):
		await process_frame
	var setup = _main._formal_setup_panel
	_check(setup != null, "formal setup panel opens")
	if setup != null:
		_check(setup._map_option.item_count == 7, "setup lists seven formal maps")
		var hex_index: int = setup._map_ids.find(MapRules.HEXAGON_6)
		_check(hex_index >= 0, "setup lists hexagon_6")
		if hex_index >= 0:
			setup._map_option.select(hex_index)
			setup._on_map_selected(hex_index)
		for i in range(3):
			await process_frame
		_check(setup._faction_option.item_count == 6, "hex setup offers six command factions")
		_check(setup._controller_options.size() == 6, "hex lab rows show six factions")
		_check(setup._grid_option.get_selected_id() == 60, "hex setup defaults to 60x60")
		_check(setup._grid_option.item_count == 2, "hex setup offers 60 default and 40 compact")
		await _shot("m1_hex_setup_preview")
		_main._close_formal_setup()
		await process_frame
	# 2) Real formal command match on the hexagon.
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	if not _main.start_formal_match(_config()):
		print("[M1HexCapture] ERROR: hex formal match failed to start")
		await _dispose_main()
		quit(4)
		return
	for i in range(90):
		await physics_frame
	var runtime = _main.runtime
	var field = runtime.battlefield
	var pool = runtime.bullet_pool
	var state = runtime.local_gravity
	var economy = _main._active_reserve_economy()
	_check(runtime.map_id == MapRules.HEXAGON_6, "runtime map is hexagon_6")
	_check(runtime.faction_count == 6, "runtime has six factions")
	_check(field.shape_id == "hexagon_6" and field.total_cells() == 2340, "battlefield is 60x60 hex with 2340 effective cells")
	_check(runtime.turrets.size() == 6 and runtime.chambers.size() == 6, "six turrets and six chambers exist")
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_segments", {})
	_check(segments.size() == 6, "top bar has six faction cards")
	var panel = _main.find_child("FormalMatchPanel", true, false)
	_check(panel != null, "formal panel exists")
	if panel != null:
		panel._refresh()
		var info_labels = panel.get("_info_labels")
		_check(info_labels is Array and (info_labels as Array).size() == 6, "formal panel has six faction rows")
	await _shot("m1_hex_board")
	# 3) Real human purchase through panel button.
	if economy != null:
		var add: int = 200 - int(economy.balance(0))
		if add > 0:
			economy.commit_divert(0, add)
	if panel != null:
		# Real UI action: switch faction 0 into reserve mode, then buy a ball.
		var mode_buttons = panel.get("_mode_buttons")
		if mode_buttons is Array and (mode_buttons as Array).size() >= 6:
			var row0 = (mode_buttons as Array)[0]
			if row0 is Array and (row0 as Array).size() >= 2:
				(row0 as Array)[1].emit_signal("pressed")
		panel._refresh()
		var ball_buttons = panel.get("_ball_buttons")
		if ball_buttons is Array and (ball_buttons as Array).size() >= 6:
			var balls_before: int = runtime.chambers[0].balls.size()
			(ball_buttons as Array)[0].emit_signal("pressed")
			_check(runtime.chambers[0].balls.size() == balls_before + 1, "human panel purchase buys a control ball")
	# 4) Real board click activates local gravity inside the hexagon.
	var gravity_buttons = panel.get("_gravity_buttons") if panel != null else null
	_check(gravity_buttons is Array and (gravity_buttons as Array).size() == 6, "panel has six gravity buttons")
	if gravity_buttons is Array and (gravity_buttons as Array).size() >= 6 and state != null:
		var reserve_before: int = int(economy.balance(0))
		(gravity_buttons as Array)[0].emit_signal("pressed")
		_check(int(_main._local_gravity_target_faction) == 0, "gravity button enters placement targeting mode")
		var map_size: float = field.map_pixel_size()
		var target_local := Vector2(map_size * 0.5, map_size * 0.62)
		_check(field.contains_local_point(target_local, 0.0), "target point is inside hexagon")
		var viewport_pos: Vector2 = field.get_global_transform_with_canvas() * target_local
		var motion := InputEventMouseMotion.new()
		motion.device = 0
		motion.position = viewport_pos
		_main._unhandled_input(motion)
		if panel != null:
			panel._refresh()
		await _shot("m1_hex_gravity_preview")
		var click := InputEventMouseButton.new()
		click.device = 0
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		click.position = viewport_pos
		_main._unhandled_input(click)
		_check(state.has_active_field(0), "left click activates local gravity on hex board")
		_check(int(_main._local_gravity_target_faction) == -1, "activation exits targeting mode")
		_check(int(economy.balance(0)) == reserve_before - GameConfig.LOCAL_GRAVITY_RESERVE_COST, "activation charges configured reserve")
		for i in range(25):
			await physics_frame
		if panel != null:
			panel._refresh()
		await _shot("m1_hex_gravity_active")
		# Board-only view without the formal panel.
		var panel_was_visible: bool = panel.visible if panel != null else false
		if panel != null:
			panel.visible = false
		await _shot("m1_hex_board_only")
		if panel != null:
			panel.visible = panel_was_visible
	print("[M1HexCapture] failures=%d" % _failures)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _dispose_main()
	quit(0 if _failures == 0 else 1)
