extends SceneTree

# M1-6A T1 real-window verification of the command-panel collapse toggle on the
# 8-faction octagon board (where the expanded panel previously covered almost
# the whole board). Usage:
#   CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 \
#     --script res://tools/capture/capture_m16a_panel_collapse.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

var _main = null
var _out_dir: String = ""
var _failures: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2, 2, 2, 2, 2], [0, 1, 2, 3, 0, 1, 2, 3], 20505, 60,
		"elimination", 15, 0, 2, 5, true,
		MapRules.OCTAGON_8, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _shot(name: String) -> void:
	for _i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var img: Image = get_root().get_texture().get_image()
	var err: int = img.save_png("%s/%s.png" % [_out_dir, name])
	if err != OK:
		_failures += 1
	print("[M16APanelCapture] shot %s %s" % [name, "ok" if err == OK else "FAIL %d" % err])


func _check(cond: bool, label: String) -> void:
	print("[M16APanelCapture] %s: %s" % ["ok" if cond else "FAIL", label])
	if not cond:
		_failures += 1


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://m16a_panel")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "M16APanelCaptureProbe"
	get_root().add_child(_main)
	for _i in range(8):
		await process_frame
	_main.selected_grid_size = 60
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = 20505
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	if not _main.start_formal_match(_config(), false):
		_check(false, "octagon command match starts")
		await _cleanup()
		quit(2)
		return
	for _i in range(12):
		await physics_frame
	await process_frame
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	_check(panel != null, "formal command panel exists")
	if panel == null:
		await _cleanup()
		quit(3)
		return
	var toggle = panel.get("_panel_toggle_button")
	var box = panel.get("_panel_container")
	_check(toggle != null and box != null, "collapse toggle and panel container exist")
	_check(bool(box.visible) and not bool(panel.is_panel_collapsed()), "panel starts expanded")
	await _shot("m6a_panel_expanded_octagon8")
	if toggle != null:
		toggle.emit_signal("pressed")
	_check(not bool(box.visible) and bool(panel.is_panel_collapsed()), "pressing toggle hides panel")
	_check(toggle != null and str(toggle.text).contains("展开指挥") and str(toggle.text).contains("生产"), "toggle text changes to expand + current mode")
	_check(toggle != null and not bool(toggle.disabled), "toggle remains clickable while panel hidden")
	await _shot("m6a_panel_collapsed_octagon8")
	if toggle != null:
		toggle.emit_signal("pressed")
	_check(bool(box.visible) and not bool(panel.is_panel_collapsed()), "pressing toggle restores panel")
	_check(toggle != null and str(toggle.text) == "收起指挥", "toggle text changes back to collapse")
	# 7-faction central board also uses the same shared panel.
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var cfg7: Dictionary = FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2, 2, 2, 2], [0, 1, 2, 3, 0, 1, 2], 20505, 60,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CENTRAL_CITADEL, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)
	_check(_main.start_formal_match(cfg7, false), "central citadel command match starts")
	for _i in range(12):
		await physics_frame
	await process_frame
	panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	_check(panel != null, "central formal panel exists")
	if panel != null:
		toggle = panel.get("_panel_toggle_button")
		box = panel.get("_panel_container")
		if toggle != null:
			toggle.emit_signal("pressed")
		_check(not bool(box.visible), "central seven-faction panel collapses")
		await _shot("m6a_panel_collapsed_central")
		if toggle != null:
			toggle.emit_signal("pressed")
		_check(bool(box.visible), "central seven-faction panel expands")
	print("[M16APanelCapture] failures=%d" % _failures)
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _cleanup()
	quit(0 if _failures == 0 else 1)


func _cleanup() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	paused = false
	await create_timer(0.05).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	await process_frame
