extends SceneTree

# G5-B0 real-window smoke: formal setup, command start, purchase, construction
# input, observer switch and save/continue. Run without --headless.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const FactionAIStateScript = preload("res://scripts/FactionAIState.gd")

var _main = null
var _shot_dir: String = ""


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_shot_dir = OS.get_environment("FORMAL_SHOT_DIR").strip_edges()
	if _shot_dir == "":
		printerr("[FormalWindow] FORMAL_SHOT_DIR is required")
		quit(2)
		return
	DirAccess.make_dir_recursive_absolute(_shot_dir)
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "FormalWindow_Main"
	_main.selected_grid_size = 40
	_main.selected_palette_name = "缁忓吀"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await create_timer(0.8).timeout
	await _shot("01_menu")

	_main._show_formal_setup()
	await create_timer(0.4).timeout
	await _shot("02_setup")
	_main._close_formal_setup()
	await create_timer(0.2).timeout

	var config := FormalMatchConfigScript.make(
		"command", 2, [2, 2, 1, 2], [0, 1, 2, 3], 20001, 40,
		"elimination", 15, 2, 2, 5
	)
	if not _main.start_formal_match(config):
		printerr("[FormalWindow] formal command failed to start")
		quit(3)
		return
	await create_timer(1.2).timeout
	await _shot("03_command")

	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	if panel == null:
		printerr("[FormalWindow] formal panel missing")
		quit(4)
		return
	if not _main.runtime.development.import_state({
		"modes": [0, 0, int(DevelopmentState.Mode.RESERVE), 0],
		"reserve_balances": [0, 0, 200, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	}):
		printerr("[FormalWindow] reserve fixture failed")
		quit(5)
		return
	_main._apply_development_derived(2)
	panel._on_ball(2)
	await create_timer(0.5).timeout
	await _shot("04_purchase")

	if not _main.runtime.development.import_state({
		"modes": [0, 0, int(DevelopmentState.Mode.CONSTRUCTION), 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [0, 0, 50, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	}):
		printerr("[FormalWindow] material fixture failed")
		quit(6)
		return
	_main._apply_development_derived(2)
	panel._on_build(2)
	await create_timer(0.3).timeout
	var cell: Vector2i = _main._find_default_construction_cell(2)
	var field = _main.runtime.battlefield
	var local: Vector2 = (Vector2(cell) + Vector2(0.5, 0.5)) * field.cell_size
	var viewport_pos: Vector2 = field.get_global_transform_with_canvas() * local
	var click := InputEventMouseButton.new()
	click.button_index = MOUSE_BUTTON_LEFT
	click.pressed = true
	click.position = viewport_pos
	_main._unhandled_input(click)
	await create_timer(0.8).timeout
	var built: bool = _main.runtime.development.auxiliary_id(2) > 0
	await _shot("05_build")

	panel._on_observe(0)
	await create_timer(0.3).timeout
	await _shot("06_observe")
	if not built:
		printerr("[FormalWindow] construction input did not build")
		quit(7)
		return

	var saved: Dictionary = _main._save_game_progress()
	if not bool(saved.get("ok", false)):
		printerr("[FormalWindow] formal save failed")
		quit(8)
		return
	_main._continue_saved_game()
	await create_timer(1.0).timeout
	await _shot("07_restore")
	if _main.runtime == null or not bool(_main.runtime.formal_mode):
		printerr("[FormalWindow] formal restore lost identity")
		quit(9)
		return
	print("[FormalWindow] PASS mode=%s human=%d observed=%d aux=%d balls=%d" % [
		str(_main.runtime.formal_config.get("play_mode", "")),
		int(_main.runtime.human_faction), int(_main.runtime.observed_faction),
		int(_main.runtime.development.auxiliary_id(2)),
		int(_main.runtime.chambers[2].balls.size()),
	])

	var spectate := FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], 20001, 40,
		"elimination", 15, 0, 2, 4
	)
	if not _main.start_formal_match(spectate):
		printerr("[FormalWindow] spectate failed to start")
		quit(10)
		return
	await create_timer(0.8).timeout
	await _shot("08_spectate")
	for faction in range(4):
		if int(_main.runtime.ai_state.controller_kind[faction]) != int(FactionAIStateScript.Controller.AI):
			printerr("[FormalWindow] spectate controller is not AI")
			quit(11)
			return

	var lab := FormalMatchConfigScript.make(
		"lab", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20002, 40,
		"elimination", 15, 0, 2, 3
	)
	if not _main.start_formal_match(lab):
		printerr("[FormalWindow] lab failed to start")
		quit(12)
		return
	await create_timer(0.8).timeout
	await _shot("09_lab")
	var lab_panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	if lab_panel == null:
		printerr("[FormalWindow] lab panel missing")
		quit(13)
		return
	lab_panel._on_toggle_controller(1)
	await create_timer(0.3).timeout
	await _shot("10_lab_switch")
	if int(_main.runtime.ai_state.controller_kind[1]) != int(FactionAIStateScript.Controller.HUMAN):
		printerr("[FormalWindow] lab UI controller toggle failed")
		quit(14)
		return
	print("[FormalWindow] PASS all entries")
	quit(0)


func _shot(name: String) -> void:
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image == null:
		printerr("[FormalWindow] no viewport image for %s" % name)
		return
	var path: String = _shot_dir.path_join("%s.png" % name)
	var error: Error = image.save_png(path)
	print("[FormalWindow] shot %s rc=%d" % [path, int(error)])

