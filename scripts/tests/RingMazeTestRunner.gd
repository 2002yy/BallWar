extends SceneTree

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const SLOT := 5
const MAZE := MapRules.RING_MAZE


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t := TestAssert.new()
	_geometry(t)
	var main = load("res://scenes/Main.tscn").instantiate()
	root.add_child(main)
	await process_frame
	main.audio_manager.set_enabled(false)
	if main._has_save_file(SLOT):
		t.that(false, "Run with an isolated user directory and empty slot 5")
	else:
		await _play(t, main)
		SaveFlowController._remove_if_exists(main._get_save_path(SLOT))
	main.queue_free()
	await process_frame
	t.report("RingMazeTest")
	quit(0 if t.failures.is_empty() else 1)


func _geometry(t: TestAssert) -> void:
	t.that(MapRules.is_experimental_available(MAZE) and not MapRules.is_formal_available(MAZE), "lab map only")
	var terrain := FortressTerrain.new(40, 13, false, [], MapRules.wall_specs(MAZE, 40))
	t.eq(terrain.wall_count(), 20, "three rings including four gates")
	var cells := {}
	for cell in terrain.blocked_cells():
		cells[cell] = true
	t.eq(cells.size(), 152, "wall area")
	for cell in cells:
		t.that(cells.has(Vector2i(39 - cell.y, cell.x)), "quarter-turn symmetry")
	for i in range(1, 21):
		t.eq(terrain.is_wall_breakable(i), i >= 5 and i <= 8, "gate type %d" % i)
	var start := Vector2(260, 52)
	var step := Vector2(0, 39)
	t.eq(terrain.first_contact(start, step).wall_id, 5, "north gate blocks direct path")
	terrain.damage_wall(5, 3)
	t.eq(terrain.first_contact(start, step).wall_id, 0, "north gate opens")
	var route := MapPreview.maze_route()
	t.eq(route.size(), 3, "preview banks twice")
	if route.size() == 3:
		t.that(Rect2(208, 208, 104, 104).has_point(route.back()[1]), "preview reaches central region")


func _play(t: TestAssert, main) -> void:
	main._show_formal_setup()
	await process_frame
	var panel = main._formal_setup_panel
	panel._mode_option.select(0)
	panel._refresh_visibility()
	panel._open_maze()
	t.eq(panel._controller_options[0].selected, 0, "spectators keep AI controllers")
	panel._mode_option.select(1)
	panel._refresh_visibility()
	panel._open_maze()
	t.eq(panel._mode(), FormalMatchConfig.PLAY_LAB, "shortcut selects lab")
	t.eq(panel._controller_options[0].get_selected_id(), int(FactionAIState.Controller.HUMAN), "preserves player")
	t.that(panel._win_option.selected == 1 and panel._minutes_spin.value == 10, "ten-minute quick start")
	panel._win_option.select(0)
	panel._refresh_visibility()
	panel._open_maze()
	t.eq(panel._win_option.selected, 0, "keep explicit lab choice")
	t.eq(panel._map_ids.size(), 10, "lab adds one map")
	panel._mode_option.select(1)
	panel._refresh_visibility()
	t.eq(panel._map_ids.size(), 9, "command drops maze")
	t.eq(panel._selected_map_id(), MapRules.CLASSIC_PLAINS, "safe fallback")
	panel._rule_option.select(1)
	panel._refresh_rule_visibility()
	panel._open_maze()
	t.that(panel._maze_button.disabled and panel._selected_map_id() == MapRules.CLASSIC_PLAINS, "dynamic locks map")
	panel._rule_option.select(0)
	panel._refresh_rule_visibility()
	panel._open_maze()
	panel._slot_option.select(SLOT - 1)
	panel._seed_edit.text = "20505"
	panel._on_start()
	await process_frame
	t.eq(main.runtime.map_id, MAZE, "start via setup")
	if main.runtime.map_id != MAZE:
		return
	t.that(main.game_layer.get_node("FormalMatchPanel").is_panel_collapsed(), "clear initial view")
	var config: Dictionary = main.runtime.formal_config.duplicate(true)
	config.play_mode = FormalMatchConfig.PLAY_COMMAND
	t.that(not FormalMatchConfig.validate(config).ok, "command cannot inject lab map")
	t.that(not main.start_formal_match(config, true), "legacy flag cannot bypass validation")
	main.runtime.battlefield.fortress.damage_wall(5, 3)
	t.that(main.restart_formal_match(), "restart lab match")
	await process_frame
	var field = main.runtime.battlefield
	t.eq(field.count_neutral_cells(), 64, "central neutral region")
	t.eq(field.fortress.wall_hp(5), 3, "restart rebuilds gates")
	field.fortress.damage_wall(5, 3)
	var saved: Dictionary = main._save_game_progress()
	t.that(saved.get("ok", false), "save broken gate")
	if not saved.get("ok", false):
		return
	var data: Dictionary = SaveFlowController._read_save_dictionary(main._get_save_path(SLOT)).data
	t.that(not SaveGameCodec.validate_save_data(data).has("_invalid_reason"), "save validates")
	data.fortress.specs[0].origin[0] += 1
	t.that(SaveGameCodec.validate_save_data(data).has("_invalid_reason"), "moved wall rejected")
	main._continue_saved_game()
	for i in 1200:
		await process_frame
		if not main.is_simulation_frozen() and main.bullet_restore_queue.pending_count() == 0:
			break
	t.that(not main.is_simulation_frozen() and field != main.runtime.battlefield, "restore rebuilt field")
	t.eq(main.runtime.map_id, MAZE, "restore map identity")
	t.eq(main.runtime.battlefield.fortress.wall_hp(5), 0, "continue keeps north gate open")
	t.eq(main.runtime.battlefield.fortress.wall_hp(6), 3, "continue keeps east gate closed")
	var fire = main.runtime.fire_system
	fire.grant_initial_inventory(0, 200)
	main._finish_with_winner(0, "test")
	var reserve: int = main.get_faction_fire_inventory(0)
	for tick in 60:
		await physics_frame
	t.that(reserve > 0, "regression fixture has unspent fire")
	t.eq(main.get_faction_fire_inventory(0), reserve, "no inventory spent after game over")
	t.eq(main.runtime.bullet_pool.active_bullets.size(), 0, "no new shots after game over")
