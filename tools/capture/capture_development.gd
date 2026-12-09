extends SceneTree

# G4-D visual smoke: the combined development panel with four different
# directions, one paid add-ball, one successful build and a destroyed auxiliary.
# Test-only funding; no production save.

const MAIN_SCENE = preload("res://scenes/Main.tscn")

var _main = null
var _out_dir: String = ""
var _shot_count: int = 0
var _exit_code: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_out_dir = _env_string("CAPTURE_OUT", ProjectSettings.globalize_path("user://g4d_capture"))
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "G4DDevelopmentProbe"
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

	if not _main.start_development_lab(40):
		print("[G4DCapture] ERROR: development lab failed")
		quit(4)
		return

	var development: DevelopmentState = _main.runtime.development
	development.import_state({
		"modes": [
			int(DevelopmentState.Mode.RESERVE),
			int(DevelopmentState.Mode.CONSTRUCTION),
			int(DevelopmentState.Mode.PRODUCTION),
			int(DevelopmentState.Mode.RESERVE),
		],
		"reserve_balances": [80, 0, 0, 70],
		"material_balances": [0, 50, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	})
	for faction_id in range(4):
		_main._apply_development_derived(faction_id)

	paused = true
	for i in range(3):
		await process_frame
	var banner = _main._hud_ref("opening_banner")
	if banner != null and is_instance_valid(banner):
		banner.visible = false
	_refresh_panel()
	await _shot("01_panel_mixed_modes")

	paused = false
	var bought: bool = _main._buy_add_ball(0)
	print("[G4DCapture] paid_ball=%s reserve0=%d" % [str(bought), development.reserve_balance(0)])
	var cell: Vector2i = _main._find_default_construction_cell(1)
	var built: bool = _main._try_build_auxiliary(1, cell)
	print("[G4DCapture] build1=%s cell=%s aux=%d mode1=%d" % [
		str(built), str(cell), development.auxiliary_id(1), development.mode(1),
	])
	paused = true
	_refresh_panel()
	for i in range(3):
		await process_frame
	await _shot("02_after_purchase_and_build")

	var aux = _main.runtime.combat_turrets.get(development.auxiliary_id(1))
	if aux != null and is_instance_valid(aux):
		aux.take_damage(aux.health)
	paused = false
	var reenter: bool = _main.set_development_mode(1, int(DevelopmentState.Mode.CONSTRUCTION))
	print("[G4DCapture] built_reenter_construction=%s" % str(reenter))
	paused = true
	_refresh_panel()
	for i in range(3):
		await process_frame
	await _shot("03_destroyed_aux_locked_construction")

	print("[G4DCapture] done exit=%d shots=%d" % [_exit_code, _shot_count])
	quit(_exit_code)


func _refresh_panel() -> void:
	if _main == null or not is_instance_valid(_main) or _main.game_layer == null:
		return
	var panel = _main.game_layer.get_node_or_null("DevelopmentLabPanel")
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
	print("[G4DCapture] shot %s" % path)


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback
