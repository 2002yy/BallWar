extends SceneTree

# G5-E4-A formal dynamic war contract: rule identity, start path, event arming,
# restart, save identity and map rejection. No long natural matrix.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const GRID: int = 40
const SEED: int = 20002

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[DynamicWarTest] config, start, event arming, restart, save identity")
	_test_config(t)
	_test_event_contract(t)
	await _test_dynamic_start(t)
	await _test_restart(t)
	await _test_save_identity(t)
	await _test_standard_start(t)
	await _test_command_start(t)
	await _test_short_match(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("DynamicWarTest")
	quit(0 if t.failures.is_empty() else 1)


func _dynamic_config(grid: int = GRID, win_condition: String = "elimination", minutes: int = 15) -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, grid,
		win_condition, minutes, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION,
		MapRules.TERRITORY_NEUTRAL_EXPERIMENT,
		FormalMatchConfigScript.RULE_DYNAMIC,
		FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE,
		FormalMatchConfigScript.EVENT_VERSION_CENTRAL,
		FormalMatchConfigScript.CENTRAL_PREVIEW_TICK,
		FormalMatchConfigScript.CENTRAL_APPLY_TICK,
		0
	)


func _standard_config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, ""
	)


func _test_config(t: TestAssert) -> void:
	var dynamic := _dynamic_config()
	t.that(bool(FormalMatchConfigScript.validate(dynamic).get("ok", false)),
		"E4 dynamic classic plains config validates")
	var standard := _standard_config()
	t.that(bool(FormalMatchConfigScript.validate(standard).get("ok", false)),
		"E4 standard config validates")
	var legacy := standard.duplicate(true)
	legacy.erase("rule_preset")
	legacy.erase("event_id")
	legacy.erase("event_version")
	legacy.erase("event_preview_tick")
	legacy.erase("event_apply_tick")
	legacy.erase("event_width")
	t.that(bool(FormalMatchConfigScript.validate(legacy).get("ok", false)),
		"E4 a historical config without rule fields validates as standard")
	var border := dynamic.duplicate(true)
	border["map_id"] = MapRules.BORDER_FACILITY
	t.that(not bool(FormalMatchConfigScript.validate(border).get("ok", true)),
		"E4 dynamic war rejects a non-classic map")
	var classic_territory := dynamic.duplicate(true)
	classic_territory["territory_rule"] = MapRules.TERRITORY_CLASSIC
	t.that(not bool(FormalMatchConfigScript.validate(classic_territory).get("ok", true)),
		"E4 dynamic war requires the neutral territory rule")
	var wrong_event := dynamic.duplicate(true)
	wrong_event["event_id"] = "gravity_lens"
	t.that(not bool(FormalMatchConfigScript.validate(wrong_event).get("ok", true)),
		"E4 dynamic war rejects an unknown event")
	var wrong_version := dynamic.duplicate(true)
	wrong_version["event_version"] = 2
	t.that(not bool(FormalMatchConfigScript.validate(wrong_version).get("ok", true)),
		"E4 dynamic war rejects an unknown event version")
	var early_apply := dynamic.duplicate(true)
	early_apply["event_apply_tick"] = 600
	t.that(not bool(FormalMatchConfigScript.validate(early_apply).get("ok", true)),
		"E4 dynamic war freezes the 360 second trigger")
	var shifted_window := dynamic.duplicate(true)
	shifted_window["event_preview_tick"] = 600
	shifted_window["event_apply_tick"] = 660
	t.that(not bool(FormalMatchConfigScript.validate(shifted_window).get("ok", true)),
		"E4 dynamic war freezes the 350 second preview")
	var wrong_width := dynamic.duplicate(true)
	wrong_width["event_width"] = 7
	t.that(not bool(FormalMatchConfigScript.validate(wrong_width).get("ok", true)),
		"E4 dynamic war rejects an unsupported width")
	var frozen_widths: Dictionary = {20: 4, 30: 4, 40: 6, 50: 8, 60: 10}
	for grid in frozen_widths:
		t.eq(FormalMatchConfigScript.event_width_for_grid(int(grid)), int(frozen_widths[grid]),
			"E4 %dx%d collapse width is frozen" % [int(grid), int(grid)])
	for grid in [20, 30, 40, 50, 60]:
		var expected_width: int = FormalMatchConfigScript.event_width_for_grid(grid)
		var auto_width := _dynamic_config(grid)
		t.that(bool(FormalMatchConfigScript.validate(auto_width).get("ok", false)),
			"E4 %dx%d dynamic war derives its collapse width" % [grid, grid])
		var explicit_width := _dynamic_config(grid)
		explicit_width["event_width"] = expected_width
		t.that(bool(FormalMatchConfigScript.validate(explicit_width).get("ok", false)),
			"E4 %dx%d dynamic war accepts the derived width %d" % [grid, grid, expected_width])
		var off_width := _dynamic_config(grid)
		off_width["event_width"] = 4 if expected_width != 4 else 6
		t.that(not bool(FormalMatchConfigScript.validate(off_width).get("ok", true)),
			"E4 %dx%d dynamic war rejects a foreign width" % [grid, grid])
	var standard_event := standard.duplicate(true)
	standard_event["event_id"] = FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE
	t.that(not bool(FormalMatchConfigScript.validate(standard_event).get("ok", true)),
		"E4 standard war cannot select an event")


func _test_event_contract(t: TestAssert) -> void:
	t.eq(FormalMatchConfigScript.event_runtime_id(FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE),
		CentralCollapseEvent.EVENT_ID, "E4 the formal event id maps to the live block id")
	t.eq(FormalMatchConfigScript.event_runtime_id("unknown_event"), "",
		"E4 an unknown formal event id has no live mapping")
	t.eq(FormalMatchConfigScript.event_runtime_id(FormalMatchConfigScript.EVENT_GRAVITY_LENS),
		"radial_inbound_v2", "E4 the gravity id maps to its live field")
	var config: Dictionary = FormalMatchConfigScript.validate(_dynamic_config()).get("config", {})
	var block := {
		"version": FormalMatchConfigScript.EVENT_VERSION_CENTRAL,
		"event_id": CentralCollapseEvent.EVENT_ID,
		"width": 6,
		"preview_tick": FormalMatchConfigScript.CENTRAL_PREVIEW_TICK,
		"apply_tick": FormalMatchConfigScript.CENTRAL_APPLY_TICK,
	}
	t.that(bool(FormalMatchConfigScript.check_live_event_state(config, block, GRID).get("ok", false)),
		"E4 the live block matches the frozen contract")
	for key in ["event_id", "version", "preview_tick", "apply_tick", "width"]:
		var tampered: Dictionary = block.duplicate(true)
		match key:
			"event_id":
				tampered["event_id"] = FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE
			"version":
				tampered["version"] = 2
			"preview_tick":
				tampered["preview_tick"] = 600
			"apply_tick":
				tampered["apply_tick"] = 660
			"width":
				tampered["width"] = 4
		t.that(not bool(FormalMatchConfigScript.check_live_event_state(config, tampered, GRID).get("ok", true)),
			"E4 the shared check rejects a tampered %s" % key)
	t.that(not bool(FormalMatchConfigScript.check_live_event_state(config, {}, GRID).get("ok", true)),
		"E4 the shared check rejects a missing live block")


func _test_dynamic_start(t: TestAssert) -> void:
	await _dispose_async(_main)
	_main = _make_main()
	get_root().add_child(_main)
	await process_frame
	t.that(_main.start_formal_match(_dynamic_config()), "E4 dynamic formal match starts")
	t.that(_main.runtime.central_collapse != null, "E4 dynamic match arms the central collapse")
	if _main.runtime.central_collapse != null:
		t.eq(_main.runtime.central_collapse.preview_tick(), FormalMatchConfigScript.CENTRAL_PREVIEW_TICK,
			"E4 dynamic preview tick is 350 seconds")
		t.eq(_main.runtime.central_collapse.apply_tick(), FormalMatchConfigScript.CENTRAL_APPLY_TICK,
			"E4 dynamic apply tick is 360 seconds")
		t.eq(_main.runtime.central_collapse.width(), 6, "E4 40x40 dynamic collapse is six cells wide")
		t.that(not bool(_main.runtime.central_collapse.is_triggered()),
			"E4 dynamic event is not triggered at match start")
	t.eq(_main.runtime.territory_rule, MapRules.TERRITORY_NEUTRAL_EXPERIMENT,
		"E4 dynamic match carries the neutral territory rule")
	t.eq(str(_main.runtime.formal_config.get("rule_preset", "")),
		FormalMatchConfigScript.RULE_DYNAMIC, "E4 runtime carries the dynamic rule identity")
	t.eq(str(_main.runtime.formal_config.get("event_id", "")),
		FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE, "E4 runtime carries the event identity")
	t.eq(int(_main.runtime.formal_config.get("seed", -1)), SEED, "E4 dynamic match keeps the seed")


func _test_restart(t: TestAssert) -> void:
	var before_seed: int = int(_main.runtime.formal_config.get("seed", -1))
	var before_rule: String = str(_main.runtime.formal_config.get("rule_preset", ""))
	var before_event: String = str(_main.runtime.formal_config.get("event_id", ""))
	t.that(_main.restart_formal_match(), "E4 dynamic restart succeeds")
	t.eq(int(_main.runtime.formal_config.get("seed", -1)), before_seed,
		"E4 restart keeps the same seed")
	t.eq(str(_main.runtime.formal_config.get("rule_preset", "")), before_rule,
		"E4 restart keeps the dynamic rule")
	t.eq(str(_main.runtime.formal_config.get("event_id", "")), before_event,
		"E4 restart keeps the same event")
	t.that(_main.runtime.central_collapse != null, "E4 restart re-arms the event")
	if _main.runtime.central_collapse != null:
		t.that(not bool(_main.runtime.central_collapse.is_triggered()),
			"E4 restart does not inherit a triggered event")


func _test_save_identity(t: TestAssert) -> void:
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "E4 dynamic save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	var valid: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not valid.has("_invalid_reason"), "E4 dynamic save validates: %s" % str(valid.get("_invalid_reason", "")))
	var formal: Dictionary = payload.get("formal_state", {})
	var initial: Dictionary = formal.get("initial_config", {})
	t.eq(str(initial.get("rule_preset", "")), FormalMatchConfigScript.RULE_DYNAMIC,
		"E4 save carries the dynamic rule identity")
	t.eq(str(initial.get("event_id", "")), FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE,
		"E4 save carries the central collapse identity")
	var central: Dictionary = payload.get("central_collapse", {})
	t.that(not central.is_empty(), "E4 dynamic save carries the live event block")

	var missing_event := payload.duplicate(true)
	missing_event.erase("central_collapse")
	var missing_check: Dictionary = SaveGameCodec.validate_save_data(missing_event)
	t.that(missing_check.has("_invalid_reason"), "E4 a dynamic save without the event block is rejected")

	var foreign_width := payload.duplicate(true)
	foreign_width["central_collapse"] = {
		"version": FormalMatchConfigScript.EVENT_VERSION_CENTRAL,
		"event_id": CentralCollapseEvent.EVENT_ID,
		"width": 4,
		"preview_tick": FormalMatchConfigScript.CENTRAL_PREVIEW_TICK,
		"apply_tick": FormalMatchConfigScript.CENTRAL_APPLY_TICK,
		"announced": false,
		"triggered": false,
		"failed": false,
		"applied_tick": -1,
		"changed_cells": 0,
		"loss": [0, 0, 0, 0],
		"excluded_cells": 0,
		"region_cells": 304,
	}
	var foreign_clean: Dictionary = SaveGameCodec.validate_save_data(foreign_width)
	t.that(str(foreign_clean.get("_invalid_reason", "")).contains("width"),
		"E4 the Codec rejects a dynamic save with a foreign collapse width: %s" % str(foreign_clean.get("_invalid_reason", "")))

	var bad_map := payload.duplicate(true)
	bad_map["formal_state"]["initial_config"]["map_id"] = MapRules.BORDER_FACILITY
	bad_map["map_id"] = MapRules.BORDER_FACILITY
	t.that(not bool(SaveGameCodec.validate_formal_state_block(bad_map).get("ok", true)),
		"E4 the Codec rejects dynamic war on an unverified map")


func _test_standard_start(t: TestAssert) -> void:
	await _dispose_async(_main)
	_main = _make_main()
	get_root().add_child(_main)
	await process_frame
	t.that(_main.start_formal_match(_standard_config()), "E4 standard formal match starts")
	t.that(_main.runtime.central_collapse == null, "E4 standard war has no global event")
	t.that(_main.runtime.gravity_field == null, "E4 standard war has no gravity lens")
	t.that(_main.runtime.phase_event == null or not _main.runtime.phase_event.is_active(),
		"E4 standard war has no active lab event")
	t.that(not _main.enable_industrialization_event(60, 120),
		"E4 the normal formal entry cannot arm the lab event")
	t.eq(str(_main.runtime.formal_config.get("rule_preset", "")),
		FormalMatchConfigScript.RULE_STANDARD, "E4 standard runtime carries the standard rule")


func _test_command_start(t: TestAssert) -> void:
	await _dispose_async(_main)
	_main = _make_main()
	get_root().add_child(_main)
	await process_frame
	var config := _dynamic_config()
	config["play_mode"] = "command"
	config["human_faction"] = 0
	config["observed_faction"] = 0
	config["initial_controllers"] = [1, 2, 2, 2]
	t.that(_main.start_formal_match(config), "E4 command mode can start a dynamic war")
	t.that(_main.runtime.central_collapse != null, "E4 command dynamic war arms the event")
	t.eq(str(_main.runtime.formal_config.get("rule_preset", "")),
		FormalMatchConfigScript.RULE_DYNAMIC, "E4 command dynamic war keeps the rule identity")
	t.eq(int(_main.runtime.human_faction), 0, "E4 command dynamic war keeps the human faction")


func _test_short_match(t: TestAssert) -> void:
	await _dispose_async(_main)
	_main = _make_main()
	get_root().add_child(_main)
	await process_frame
	var config := _dynamic_config(20, "time_limit", 5)
	t.that(_main.start_formal_match(config), "E4 short dynamic match starts")
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var guard: int = 0
	while not _main.is_game_over and guard < 40000:
		guard += 1
		await physics_frame
	t.that(_main.is_game_over, "E4 short dynamic match reaches a natural end")
	t.that(_main.runtime.central_collapse != null, "E4 short dynamic match still owns the event")
	if _main.runtime.central_collapse != null:
		t.that(not bool(_main.runtime.central_collapse.is_triggered()),
			"E4 a short match may legally end before the event triggers")
	var short_save: Dictionary = _main._save_game_progress()
	t.that(bool(short_save.get("ok", false)),
		"E4 a short dynamic match can be saved: %s / %s" % [
			str(short_save.get("error_message", "")), str(short_save.get("verify_error", "")),
		])
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND


func _make_main() -> Node2D:
	GameConfig.reset_runtime_defaults()
	var main: Node2D = MainScene.new()
	main.name = "DynamicWar_Main"
	main.selected_grid_size = GRID
	main.selected_palette_name = "经典"
	main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 15
	main.selected_save_slot = 5
	main.match_seed = SEED
	return main


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.4).timeout
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()
