extends SceneTree

# G4-C visual smoke: materials gate, valid/invalid preview, successful build,
# locked build and destroyed auxiliary. Test-only funding; no production save.

const MAIN_SCENE = preload("res://scenes/Main.tscn")

var _main = null
var _out_dir: String = ""
var _shot_count: int = 0
var _exit_code: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://g4c_capture"))
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "G4CConstructionProbe"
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

	if not _main.start_construction_lab(40):
		print("[G4CCapture] ERROR: construction lab failed")
		quit(4)
		return
	paused = true
	for i in range(3):
		await process_frame
	var banner = _main._hud_ref("opening_banner")
	if banner != null and is_instance_valid(banner):
		banner.visible = false
	_refresh_panel()
	await _shot("01_panel_gate_off")

	for faction_id in range(4):
		_main._toggle_construction_gate(faction_id)
	for chamber in _main.runtime.chambers.values():
		if chamber != null and is_instance_valid(chamber):
			chamber.queue_redraw()
	_refresh_panel()
	for i in range(3):
		await process_frame
	await _shot("02_panel_gate_on")

	var state: ConstructionState = _main.runtime.construction
	var valid_cell: Vector2i = _visible_valid_cell(0, 8, 19, 15, 19)
	if valid_cell.x < 0:
		valid_cell = _main._find_default_construction_cell(0)
	state.import_state({
		"balances": [50, 50, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"gate_enabled": [true, true, false, false],
	})
	_main.runtime.chambers[0].set_construction_materials_enabled(true)
	_main.runtime.chambers[1].set_construction_materials_enabled(true)
	paused = false
	_main._begin_construction_placement(0)
	_main._update_construction_preview(valid_cell)
	paused = true
	_refresh_panel()
	for i in range(3):
		await process_frame
	await _shot("03_preview_valid")

	var enemy_cell := Vector2i(39, 39)
	if int(_main.runtime.battlefield.owners[enemy_cell.x][enemy_cell.y]) == 0:
		enemy_cell = Vector2i(0, 0)
	_main._update_construction_preview(enemy_cell)
	for i in range(3):
		await process_frame
	await _shot("04_preview_invalid")

	_main._cancel_construction_placement()
	paused = false
	var built: bool = _main._try_build_auxiliary(0, valid_cell)
	paused = true
	print("[G4CCapture] build0=%s cell=%s aux=%d" % [str(built), str(valid_cell), state.auxiliary_id(0)])
	_refresh_panel()
	for i in range(3):
		await process_frame
	await _shot("05_built")

	var chamber1: ControlChamber = _main.runtime.chambers[1]
	chamber1.pending_count = 50
	chamber1.chamber_state.pending_count = 50
	chamber1.start_locked(50)
	var cell1: Vector2i = _visible_valid_cell(1, 20, 29, 10, 19)
	if cell1.x < 0:
		cell1 = _main._find_default_construction_cell(1)
	paused = false
	var built1: bool = _main._try_build_auxiliary(1, cell1)
	paused = true
	print("[G4CCapture] build1=%s cell=%s aux=%d locked=%s" % [str(built1), str(cell1), state.auxiliary_id(1), str(chamber1.is_locked)])
	_refresh_panel()
	for i in range(3):
		await process_frame
	await _shot("06_locked_build")

	var aux = _main.runtime.combat_turrets.get(state.auxiliary_id(0))
	if aux != null and is_instance_valid(aux):
		aux.take_damage(aux.health)
	_refresh_panel()
	for i in range(3):
		await process_frame
	await _shot("07_aux_destroyed")

	print("[G4CCapture] done exit=%d shots=%d" % [_exit_code, _shot_count])
	quit(_exit_code)


func _visible_valid_cell(faction_id: int, x0: int, x1: int, y0: int, y1: int) -> Vector2i:
	for y in range(y0, y1 + 1):
		for x in range(x0, x1 + 1):
			var cell := Vector2i(x, y)
			if _main._construction_site_issue(faction_id, cell).is_empty():
				return cell
	return Vector2i(-1, -1)


func _refresh_panel() -> void:
	if _main == null or not is_instance_valid(_main) or _main.game_layer == null:
		return
	var panel = _main.game_layer.get_node_or_null("ConstructionLabPanel")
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
	print("[G4CCapture] shot %s" % path)


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback
