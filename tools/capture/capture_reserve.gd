extends SceneTree

# G4-B4 visuals: reserve gates off/on, the left gate switching to fixed reserve
# income and the debug panel with balances and paid-item states. The tree is
# paused so no volley changes the state between mutation and screenshot.

const MAIN_SCENE = preload("res://scenes/Main.tscn")

var _main = null
var _out_dir: String = ""
var _shot_count: int = 0
var _exit_code: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://g4b_capture"))
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "G4BReserveProbe"
	get_root().add_child(_main)
	for i in range(8):
		await process_frame
	_main.selected_grid_size = 40
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 5
	_main.selected_save_slot = 7
	_main.match_seed = 20001

	if not _main.start_reserve_lab(40, ReserveEconomy.PricePreset.HALF_PRICE, ReserveEconomy.IncomeModel.MULTIPLIER):
		print("[G4BCapture] ERROR: reserve lab failed")
		quit(4)
		return
	paused = true
	for i in range(3):
		await process_frame
	_refresh_panel()
	await _shot("01_gates_off")

	for faction_id in range(4):
		_main._toggle_reserve_gate(faction_id)
	for chamber in _main.runtime.chambers.values():
		if chamber != null and is_instance_valid(chamber):
			chamber.queue_redraw()
	var debug_chamber: ControlChamber = _main.runtime.chambers[0]
	print("[G4BCapture] reserve enabled=%s model=%d gate_x=%.2f rect=%s left=%s size=%s" % [
		str(debug_chamber.reserve_enabled),
		debug_chamber.reserve_income_mode,
		debug_chamber._reserve_gate_x(),
		str(debug_chamber._build_draw_snapshot().get("reserve_rect", Rect2())),
		str(debug_chamber._build_draw_snapshot().get("left_gate_text", "")),
		str(debug_chamber.chamber_size),
	])
	_refresh_panel()
	for i in range(3):
		await process_frame
	await _shot("02_gates_on")

	var economy = _main.runtime.reserve_economy
	for i in range(30):
		economy.claim_multiplier_reserve(0)
	for i in range(16):
		economy.claim_multiplier_reserve(1)
	var chamber: ControlChamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	chamber.pending_count = 200
	chamber.chamber_state.pending_count = 200
	chamber._on_left_gate(chamber.balls[0])
	_refresh_panel()
	for i in range(3):
		await process_frame
	await _shot("03_reserve_paid")

	print("[G4BCapture] done exit=%d shots=%d" % [_exit_code, _shot_count])
	quit(_exit_code)


func _refresh_panel() -> void:
	if _main == null or not is_instance_valid(_main) or _main.game_layer == null:
		return
	var panel = _main.game_layer.get_node_or_null("ReserveLabPanel")
	if panel != null and is_instance_valid(panel) and panel.has_method("_refresh"):
		panel._refresh()


func _shot(label: String) -> void:
	await RenderingServer.frame_post_draw
	var texture: ViewportTexture = get_root().get_texture()
	if texture == null:
		_exit_code = 3
		return
	var image: Image = texture.get_image()
	if image == null:
		_exit_code = 3
		return
	_shot_count += 1
	var path: String = "%s/%02d_%s.png" % [_out_dir, _shot_count, label]
	image.save_png(path)
	print("[G4BCapture] shot %s" % path)


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback
