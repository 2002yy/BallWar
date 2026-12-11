extends SceneTree

# G5-B0 formal match contract: config identity, start path, live permission,
# observer vs controller, panel gating and save identity.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[FormalMatchTest] config, start, permission, observer, save identity")
	_test_config(t)
	await _test_start_and_permission(t)
	await _test_setup_panel(t)
	await _test_save_identity(t)
	await _dispose_async(_main)
	_main = null
	await create_timer(0.2).timeout
	t.report("FormalMatchTest")
	quit(0 if t.failures.is_empty() else 1)


func _test_config(t: TestAssert) -> void:
	var spectate := FormalMatchConfigScript.make("spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], 20001, 40)
	t.that(bool(FormalMatchConfigScript.validate(spectate).get("ok", false)), "G5B spectate config validates")
	var command := FormalMatchConfigScript.make("command", 2, [2, 2, 1, 2], [0, 1, 2, 3], 20001, 40)
	t.that(bool(FormalMatchConfigScript.validate(command).get("ok", false)), "G5B command config validates")
	var lab := FormalMatchConfigScript.make("lab", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20002, 50, "time_limit", 10)
	t.that(bool(FormalMatchConfigScript.validate(lab).get("ok", false)), "G5B lab config validates")

	var bad_spectate := spectate.duplicate(true)
	bad_spectate["initial_controllers"][0] = 1
	t.that(not bool(FormalMatchConfigScript.validate(bad_spectate).get("ok", true)), "G5B spectate rejects a human")
	var bad_command := command.duplicate(true)
	bad_command["initial_controllers"][0] = 1
	t.that(not bool(FormalMatchConfigScript.validate(bad_command).get("ok", true)), "G5B command rejects two humans")
	var bad_lab := lab.duplicate(true)
	bad_lab["initial_controllers"] = [0, 0, 0, 0]
	t.that(not bool(FormalMatchConfigScript.validate(bad_lab).get("ok", true)), "G5B lab rejects no live controller")
	var multi_human := lab.duplicate(true)
	multi_human["initial_controllers"] = [1, 1, 2, 2]
	multi_human["human_faction"] = 0
	var multi_check = FormalMatchConfigScript.validate(multi_human)
	t.that(bool(multi_check.get("ok", false)), "G5B lab allows multiple human controllers: %s cfg=%s" % [str(multi_check.get("error", "")), JSON.stringify(multi_human)])
	var bad_grid := command.duplicate(true)
	bad_grid["grid_size"] = 35
	t.that(not bool(FormalMatchConfigScript.validate(bad_grid).get("ok", true)), "G5B rejects an unsupported grid")
	var bad_seed := command.duplicate(true)
	bad_seed["seed"] = "x"
	t.that(not bool(FormalMatchConfigScript.validate(bad_seed).get("ok", true)), "G5B rejects a non-integer seed")


func _test_start_and_permission(t: TestAssert) -> void:
	await _dispose_async(_main)
	_main = _make_main()
	get_root().add_child(_main)
	await process_frame
	var background = _main.get_node_or_null("MainBackground")
	t.that(background != null and background.mouse_filter == Control.MOUSE_FILTER_IGNORE,
		"G5B background does not consume board input")
	var slot_path: String = _main._get_save_path(5)
	var f: FileAccess = FileAccess.open(slot_path, FileAccess.WRITE)
	if f != null:
		f.store_string("{\"sentinel\":true}")
		f.close()
	_main.selected_save_slot = 5
	var config := FormalMatchConfigScript.make(
		"command", 2, [2, 2, 1, 2], [0, 1, 2, 3], 20001, 40,
		"elimination", 15, 2, 2, 5
	)
	t.that(_main.start_formal_match(config), "G5B formal command starts")
	t.that(bool(_main.runtime.formal_mode), "G5B runtime carries formal mode")
	t.eq(int(_main.runtime.human_faction), 2, "G5B human faction is persisted")
	t.eq(int(_main.runtime.ai_state.controller_kind[2]), int(FactionAIState.Controller.HUMAN), "G5B human controller applied")
	t.eq(int(_main.runtime.ai_state.controller_kind[0]), int(FactionAIState.Controller.AI), "G5B AI controllers applied")
	t.eq(int(_main.runtime.ai_state.profile_version), 2, "G5B formal match uses profile 2")
	t.eq(GameConfig.get_game_mode_name(), GameConfig.GAME_MODE_BASIC, "G5B basic elimination has no timed mode")
	t.that(FileAccess.file_exists(slot_path), "G5B formal start does not delete an existing save")
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	t.that(panel != null, "G5B formal panel exists")
	if panel != null:
		panel._refresh()
		t.that(bool(panel._ball_buttons[0].disabled), "G5B AI purchase button is disabled")
		t.that(not bool(panel._ball_buttons[2].disabled) or int(_main.runtime.development.reserve_balance(2)) < 80, "G5B human purchase button is not permission-blocked")

	var before: Array = _main.runtime.ai_state.controller_kind.duplicate()
	t.that(_main.set_observed_faction(0), "G5B observer can switch to another faction")
	t.eq(int(_main.runtime.observed_faction), 0, "G5B observed faction updated")
	t.eq(_main.runtime.ai_state.controller_kind, before, "G5B observer does not change controllers")
	t.that(not _main._buy_add_ball(0, int(FactionAIState.Controller.HUMAN)), "G5B human cannot buy for AI")
	t.that(not _main._buy_add_ball(2, int(FactionAIState.Controller.AI)), "G5B AI cannot buy for human")
	t.that(not _main.set_faction_controller(0, int(FactionAIState.Controller.HUMAN)), "G5B command cannot change controllers")

	t.that(_main.runtime.development.import_state({
		"modes": [0, 0, int(DevelopmentState.Mode.RESERVE), 0],
		"reserve_balances": [0, 0, 200, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	}), "G5B formal purchase fixture imports")
	_main._apply_development_derived(2)
	t.that(_main._buy_add_ball(2, int(FactionAIState.Controller.HUMAN)), "G5B human can buy for own faction")
	t.eq(_main.runtime.chambers[2].balls.size(), 2, "G5B human purchase applied")


func _test_setup_panel(t: TestAssert) -> void:
	_main._show_formal_setup()
	await create_timer(0.1).timeout
	t.that(_main._formal_setup_panel != null, "G5B formal setup panel opens")
	var setup = _main._formal_setup_panel
	t.that(setup._mode_option != null and setup._seed_edit != null, "G5B setup exposes mode and seed")
	t.eq(setup._mode_option.item_count, 3, "G5B setup exposes three formal entries")
	_main._close_formal_setup()
	await create_timer(0.1).timeout
	t.that(_main._formal_setup_panel == null, "G5B formal setup closes")


func _test_save_identity(t: TestAssert) -> void:
	var blocked: Dictionary = _main._save_game_progress()
	t.that(not bool(blocked.get("ok", true)), "G5B occupied slot requires overwrite confirmation")
	t.that(FileAccess.file_exists(_main._get_save_path(5)), "G5B blocked save leaves the old file")
	_main.runtime.formal_overwrite_confirmed = true
	var result: Dictionary = _main._save_game_progress()
	t.that(bool(result.get("ok", false)), "G5B confirmed formal save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	var valid = SaveGameCodec.validate_save_data(payload)
	t.that(not valid.has("_invalid_reason"), "G5B formal save validates: %s" % str(valid.get("_invalid_reason", "")))
	var formal: Dictionary = payload.get("formal_state", {})
	t.eq(str(formal.get("play_mode", "")), "command", "G5B save carries play mode")
	t.eq(int(formal.get("human_faction", -1)), 2, "G5B save carries human faction")
	var bad := payload.duplicate(true)
	bad["formal_state"]["human_faction"] = 0
	t.that(not bool(SaveGameCodec.validate_formal_state_block(bad).get("ok", true)), "G5B rejects a formal human mismatch")
	var bad_script := payload.duplicate(true)
	bad_script["ai_state"]["controller_kind"][0] = int(FactionAIState.Controller.SCRIPT)
	t.that(not bool(SaveGameCodec.validate_formal_state_block(bad_script).get("ok", true)), "G5B rejects SCRIPT in a formal live state")
	var bad_grid := payload.duplicate(true)
	bad_grid["grid_size"] = 30
	t.that(not bool(SaveGameCodec.validate_formal_state_block(bad_grid).get("ok", true)), "G5B rejects a formal grid mismatch")

	# Same-process cold restore from the written file: identity, live controller,
	# observer and economy must come from the save, not from a fresh default.
	var balls_before: int = int(_main.runtime.chambers[2].balls.size())
	t.that(_main.set_observed_faction(1), "G5B observer set before restore")
	t.that(bool(_main._save_game_progress().get("ok", false)), "G5B second save carries the observer")
	_main._continue_saved_game()
	await create_timer(0.4).timeout
	t.that(_main.runtime != null and bool(_main.runtime.formal_mode), "G5B restore keeps formal mode")
	t.eq(int(_main.runtime.human_faction), 2, "G5B restore keeps human faction")
	t.eq(int(_main.runtime.observed_faction), 1, "G5B restore keeps observer")
	t.eq(int(_main.runtime.ai_state.controller_kind[2]), int(FactionAIState.Controller.HUMAN), "G5B restore keeps live controller")
	t.eq(int(_main.runtime.chambers[2].balls.size()), balls_before, "G5B restore keeps the purchased ball")
	t.that(_main.game_layer.get_node_or_null("FormalMatchPanel") != null, "G5B restore recreates the formal panel")

	# Lab mid-match controller changes must survive restore; the initial config
	# must not overwrite the live controller state.
	var lab := FormalMatchConfigScript.make(
		"lab", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20002, 40,
		"elimination", 15, 0, 2, 5, true
	)
	t.that(_main.start_formal_match(lab), "G5B lab starts")
	var lab_panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	t.that(lab_panel != null, "G5B lab panel exists")
	if lab_panel != null:
		lab_panel._on_toggle_controller(1)
	t.eq(int(_main.runtime.ai_state.controller_kind[1]), int(FactionAIState.Controller.HUMAN), "G5B lab UI switches a second faction to human")
	t.that(bool(_main._save_game_progress().get("ok", false)), "G5B lab save succeeds")
	_main._continue_saved_game()
	await create_timer(0.4).timeout
	t.eq(int(_main.runtime.ai_state.controller_kind[1]), int(FactionAIState.Controller.HUMAN), "G5B lab restore keeps the switched controller")
	t.eq(int(_main.runtime.formal_config.get("initial_controllers", [])[1]), int(FactionAIState.Controller.AI), "G5B lab initial config stays historical")


func _make_main() -> Node2D:
	GameConfig.reset_runtime_defaults()
	var main: Node2D = MainScene.new()
	main.name = "FormalMatch_Main"
	main.selected_grid_size = 40
	main.selected_palette_name = "缁忓吀"
	main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 15
	main.selected_save_slot = 5
	main.match_seed = 20001
	return main


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.12).timeout
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()

