extends SceneTree

# G5-C5: the normal setup entry offers only the accepted formal maps and keeps
# the chosen map identity through creation and save.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[MapSelectionTest] formal map list, setup panel, three map identities")
	_test_map_rules(t)
	_test_rotated_preview(t)
	await _start_main(t)
	await _test_setup_panel(t)
	await _test_classic(t)
	await _test_facility(t)
	await _test_fortress(t)
	await _test_m16c_initial_fire(t)
	await _dispose_async()
	t.report("MapSelectionTest")
	quit(0 if t.failures.is_empty() else 1)


func _test_rotated_preview(t: TestAssert) -> void:
	var preview := MapPreview.new()
	preview.size = Vector2(300, 300)
	root.add_child(preview)
	var original := preview.positions()
	preview.mark_seat(1)
	t.that(preview.positions()[1].is_equal_approx(original[2]), "player starts lower left")
	var picks := []
	preview.seat_selected.connect(func(id): picks.append(id))
	var tap := InputEventMouseButton.new()
	tap.button_index = MOUSE_BUTTON_LEFT
	tap.pressed = true
	tap.position = Vector2(75, 225)
	preview._gui_input(tap)
	t.eq(picks, [1], "rotated territory picks its real faction")
	preview.mark_seat(-1)
	t.eq(preview.positions(), original, "spectators retain map orientation")
	preview.free()


func _test_map_rules(t: TestAssert) -> void:
	var ids: Array[String] = MapRules.formal_map_ids()
	t.eq(ids.size(), 9, "C5 exactly nine formal maps")
	t.that(ids.has(MapRules.CLASSIC_PLAINS), "C5 classic plains is formal")
	t.that(ids.has(MapRules.BORDER_FACILITY), "C5 border facility is formal")
	t.that(ids.has(MapRules.BORDER_FORTRESS), "C5 border fortress is formal")
	t.that(ids.has(MapRules.HEXAGON_6), "C5 hexagon six is formal")
	t.that(ids.has(MapRules.OCTAGON_8), "C5 octagon eight is formal")
	t.that(ids.has(MapRules.STRATEGIC_CROSSROADS), "C5 strategic crossroads is formal")
	t.that(ids.has(MapRules.FOUR_NATIONS), "C5 four nations is formal")
	t.that(ids.has(MapRules.CENTRAL_CITADEL), "C5 central citadel is formal")
	for map_id in ids:
		t.that(MapRules.is_formal_available(map_id), "C5 %s passes the formal gate" % map_id)
		t.that(not MapRules.rules_summary(map_id).is_empty(), "C5 %s has a rules summary" % map_id)
	t.that(str(MapRules.rules_summary(MapRules.BORDER_FACILITY)).contains("中立设施"), "C5 facility summary mentions neutral facilities")
	t.that(str(MapRules.rules_summary(MapRules.BORDER_FORTRESS)).contains("B1"), "C5 fortress summary mentions B1")
	t.that(not str(MapRules.rules_summary(MapRules.CLASSIC_PLAINS)).contains("2 中立设施"), "C5 classic summary has no neutral facilities")


func _start_main(t: TestAssert) -> void:
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "MapSelection"
	_main.selected_grid_size = 20
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	t.that(_main != null, "C5 main is created")


func _test_setup_panel(t: TestAssert) -> void:
	_main._show_formal_setup()
	await process_frame
	var panel = _main._formal_setup_panel
	t.that(panel != null and is_instance_valid(panel), "C5 setup panel opens")
	if panel == null:
		return
	panel.refit(Vector2(1280, 720))
	var current := GameConfig.get_palette_name()
	_main.selected_palette_name = "默认随机"
	panel._seed_edit.text = "20505"
	panel._seed_edit.text_changed.emit("20505")
	t.eq(GameConfig.get_palette_name(), current, "preview keeps live palette untouched")
	GameConfig.set_random_palette(MatchRandom.new(20505).get_stream(MatchRandom.Stream.PALETTE))
	for side in 4:
		t.eq(panel._map_preview.preview_color(side), GameConfig.faction_color(side), "preview matches live color")
		t.that(panel._seats[side].text.contains(GameConfig.faction_name(side)), "seat matches live name")
		t.eq(panel._lab_box.get_child(side).get_child(0).text, GameConfig.faction_nickname(side), "lab matches live nickname")
	for preset in GameConfig.get_palette_names():
		GameConfig.set_palette_by_name(preset)
		var names := {}
		for side in 8:
			names[GameConfig.faction_name(side)] = true
		t.eq(names.size(), 8, "distinct diplomacy names " + preset)
		var commanders := {}
		for side in 8:
			var label := GameConfig.faction_nickname(side)
			commanders[label] = true
			t.that(label.length() == 2 and not label.begins_with("小"), "compact commander name")
		t.eq(commanders.size(), 8, "different names for each commander " + preset)
	GameConfig.set_palette_by_name(current)
	_main.selected_palette_name = "经典"
	panel._refresh_palette("20505")
	var option = panel._map_option
	t.that(option != null, "C5 setup panel has a map selector")
	t.eq(option.item_count, 9, "C5 setup panel lists nine maps")
	t.eq(panel._aggregation_option.get_selected_id(), 1, "M1-6B setup defaults classic 4-faction to W=1")
	for index in range(option.item_count):
		option.select(index)
		panel._on_map_selected(index)
		await process_frame
		var map_id: String = MapRules.formal_map_ids()[index]
		t.eq(str(panel._map_preview.map_id), map_id, "C5 preview follows selection %s" % map_id)
		t.that(str(panel._map_rules_label.text).contains(MapRules.display_name(map_id)),
			"C5 rules label names %s" % map_id)
		for frame in 3:
			await process_frame
		var guns: Array = panel._map_preview.positions()
		t.eq(guns.size(), MapRules.faction_count(map_id), "one clickable position per seat")
		t.that(not panel._scroll.get_v_scroll_bar().visible, "720p standard fits %s" % map_id)
		t.that(panel._scroll.get_global_rect().encloses(panel._options_box.get_global_rect()), "right controls fit %s" % map_id)
		t.that(not panel._options_scroll.get_v_scroll_bar().visible, "standard options fit %s" % map_id)
		for seat in guns.size():
			var ev := InputEventMouseButton.new()
			ev.button_index = MOUSE_BUTTON_LEFT
			# Each pick reorients the next view. Tap the new screen position.
			ev.position = panel._map_preview.positions()[seat]
			ev.pressed = true
			panel._map_preview._gui_input(ev)
			t.eq(panel._faction_option.selected, seat, "map picks seat %d on %s" % [seat, map_id])
			t.eq(panel._map_preview.seat, seat, "map marks chosen faction")
		panel._seats[0].pressed.emit()
		t.eq(panel._map_preview.seat, 0, "faction button picks same seat")
		if map_id == MapRules.BRIDGEHEADS:
			var land := InputEventMouseButton.new()
			land.button_index = MOUSE_BUTTON_LEFT
			land.pressed = true
			var center: Vector2 = panel._map_preview.size * 0.5
			panel._seats[1].pressed.emit()
			var spawns: Array = panel._map_preview._map_positions()
			land.position = center + Vector2(0, 46).rotated((spawns[1] - center).angle_to(Vector2.DOWN))
			panel._map_preview._gui_input(land)
			t.eq(panel._map_preview.seat, 0, "blue enclave selects its owner")
			land.position = center + Vector2(0, -118).rotated((spawns[0] - center).angle_to(Vector2.DOWN))
			panel._map_preview._gui_input(land)
			t.eq(panel._map_preview.seat, 6, "outer territory selects its owner")
			land.position = Vector2(8, 8)
			panel._map_preview._gui_input(land)
			t.eq(panel._map_preview.seat, 6, "outside the octagon leaves seat unchanged")
		var expected_w: int = FormalPlaySetupPanel.default_aggregation_weight_for_faction_count(MapRules.faction_count(map_id))
		t.eq(panel._aggregation_option.get_selected_id(), expected_w,
			"M1-6B setup recommends W=%d for %s" % [expected_w, map_id])
	panel._mode_tabs[0].pressed.emit()
	t.that(not panel._faction_row.visible and not panel._map_preview.selectable, "spectator seat selection hidden")
	panel._mode_tabs[1].pressed.emit()
	t.that(panel._faction_row.visible and panel._map_preview.selectable, "command seats return")
	panel._advanced_toggle.pressed.emit()
	await process_frame
	for frame in 4:
		await process_frame
	t.that(panel._advanced_box.visible and panel._start.visible, "advanced controls reachable")
	t.that(panel._scroll.get_global_rect().encloses(panel._map_preview.get_global_rect()), "full preview stays visible with advanced settings")
	t.that(panel._options_scroll.scroll_vertical > 0 and panel._scroll.scroll_vertical == 0, "only settings scroll on desktop")
	panel._advanced_toggle.pressed.emit()
	for i in option.item_count:
		panel._tiles[i].pressed.emit()
		t.eq(option.selected, i, "gallery changes the real map option")
		t.eq(panel._map_preview.map_id, panel._map_ids[i], "gallery changes preview")
		t.that(panel._tiles[i].button_pressed and not panel._map_tip.text.is_empty(), "selected tile has a briefing")
	panel._rule_option.select(1)
	panel._refresh_rule_visibility()
	panel._choose_tile(3)
	t.eq(panel._selected_map_id(), MapRules.CLASSIC_PLAINS, "dynamic wars stay on plains")
	t.that(panel._tiles[3].disabled, "gallery reflects dynamic map restriction")
	panel._rule_option.select(0)
	panel._refresh_rule_visibility()
	t.that(not panel._tiles[3].disabled, "gallery unlocks in standard wars")
	# Explicit manual choice survives later map changes.
	var oct_index: int = panel._map_ids.find(MapRules.OCTAGON_8)
	var classic_index: int = panel._map_ids.find(MapRules.CLASSIC_PLAINS)
	if oct_index >= 0 and classic_index >= 0:
		panel._map_option.select(oct_index)
		panel._on_map_selected(oct_index)
		t.eq(panel._aggregation_option.get_selected_id(), 4, "M1-6B octagon default starts at W=4")
		panel._select_aggregation_weight(1)
		panel._on_aggregation_selected(panel._aggregation_option.selected)
		panel._map_option.select(classic_index)
		panel._on_map_selected(classic_index)
		panel._map_option.select(oct_index)
		panel._on_map_selected(oct_index)
		t.eq(panel._aggregation_option.get_selected_id(), 1, "M1-6B manual aggregation choice survives map changes")
		# Explicit select on a 6-faction map is still allowed (manual W=2).
		var hex_index: int = panel._map_ids.find(MapRules.HEXAGON_6)
		panel._aggregation_option.select(panel._aggregation_option.get_item_index(2))
		panel._on_aggregation_selected(panel._aggregation_option.selected)
		panel._map_option.select(hex_index)
		panel._on_map_selected(hex_index)
		t.eq(panel._aggregation_option.get_selected_id(), 2, "M1-6B six-faction manual/default recommendation is W=2")
	_main._close_formal_setup()
	await process_frame


func _config(map_id: String) -> Dictionary:
	return FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, 20,
		"elimination", 15, 0, 2, 5, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC
	)


func _start_map(t: TestAssert, map_id: String) -> bool:
	var started: bool = _main.start_formal_match(_config(map_id))
	t.that(started, "C5 %s formal match starts" % map_id)
	if not started:
		return false
	await create_timer(0.4).timeout
	t.eq(_main.runtime.map_id, map_id, "C5 runtime keeps map %s" % map_id)
	return true


func _save_map(t: TestAssert, map_id: String) -> void:
	_main.match_tick = maxi(int(_main.match_tick), 30)
	_main.game_elapsed_time = maxf(float(_main.game_elapsed_time), 0.5)
	_main.runtime.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "C5 %s save succeeds: %s" % [map_id, str(saved.get("error_message", ""))])
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	t.eq(str(payload.get("map_id", "")), map_id, "C5 %s save carries the map id" % map_id)
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "C5 %s save validates: %s" % [map_id, str(clean.get("_invalid_reason", ""))])


func _test_classic(t: TestAssert) -> void:
	if not await _start_map(t, MapRules.CLASSIC_PLAINS):
		return
	t.eq(_main.runtime.combat_turrets.size(), 4, "C5 classic starts with four primaries")
	t.that(_main.runtime.battlefield.fortress == null, "C5 classic has no wall layer")
	t.that(not _main.runtime.map_has_facilities, "C5 classic has no facilities")
	t.eq(_main.runtime.development.construction.max_auxiliary_id, 8, "C5 classic capacity is eight")
	await _save_map(t, MapRules.CLASSIC_PLAINS)


func _test_facility(t: TestAssert) -> void:
	if not await _start_map(t, MapRules.BORDER_FACILITY):
		return
	t.eq(_main.runtime.combat_turrets.size(), 6, "C5 facility starts with six entities")
	t.that(_main.runtime.map_has_facilities, "C5 facility map enables facilities")
	t.that(_main.runtime.combat_turrets.has(5) and _main.runtime.combat_turrets.has(6), "C5 facility ids are 5 and 6")
	t.eq(int(_main.runtime.combat_turrets[5].faction_id), -1, "C5 facility 5 starts neutral")
	t.eq(_main.runtime.development.construction.max_auxiliary_id, 10, "C5 facility capacity is ten")
	await _save_map(t, MapRules.BORDER_FACILITY)


func _test_fortress(t: TestAssert) -> void:
	if not await _start_map(t, MapRules.BORDER_FORTRESS):
		return
	t.eq(_main.runtime.combat_turrets.size(), 4, "C5 fortress starts with four primaries")
	t.that(_main.runtime.battlefield.fortress != null, "C5 fortress attaches its wall layer")
	t.eq(_main.runtime.battlefield.fortress.wall_count(), 4, "C5 B1 has four walls")
	t.eq(_main.runtime.development.construction.max_auxiliary_id, 8, "C5 fortress capacity is eight")
	await _save_map(t, MapRules.BORDER_FORTRESS)


func _test_m16c_initial_fire(t: TestAssert) -> void:
	# M1-6C ruling: classic_plains and octagon_8 start every faction with 32
	# silent initial fire once; four_nations/central_citadel keep their maps.
	for map_id in [MapRules.CLASSIC_PLAINS, MapRules.OCTAGON_8]:
		t.eq(MapRules.initial_fire_inventory(map_id), 32, "M1-6C %s declares 32 symmetric initial fire" % map_id)
		var check: Dictionary = MapRules.validate_initial_conditions(map_id, 40)
		t.that(bool(check.get("ok", false)) and int(check.get("initial_fire_inventory", 0)) == 32,
			"M1-6C %s validation exposes symmetric fire 32" % map_id)
		t.that(bool(MapRules.has_custom_initial_setup(map_id)), "M1-6C %s counts as custom initial setup" % map_id)
	t.eq(MapRules.initial_fire_inventory(MapRules.FOUR_NATIONS), 0, "M1-6C four nations symmetric fire stays 0")
	t.eq(MapRules.initial_fire_inventory(MapRules.CENTRAL_CITADEL), 0, "M1-6C central citadel symmetric fire stays 0")
	t.eq(int((MapRules.faction_setup(MapRules.FOUR_NATIONS)[3].get("extra_resources", {}) as Dictionary).get("fire_inventory", -1)), 200,
		"M1-6C four nations military initial 200 unchanged")
	t.eq(int((MapRules.faction_setup(MapRules.CENTRAL_CITADEL)[0].get("extra_resources", {}) as Dictionary).get("fire_inventory", -1)), 256,
		"M1-6C central initial 256 unchanged")

	# Fresh classic start: exact 32 inventory, not accepted production, gap 0.
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "MapSelectionInitialFire"
	_main.selected_grid_size = 40
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = 20001
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	t.that(_main.start_formal_match(_config(MapRules.CLASSIC_PLAINS)), "M1-6C classic formal start succeeds")
	var rt = _main.runtime
	for f in range(4):
		t.eq(int(rt.fire_system.inventory[f]), 32, "M1-6C classic faction %d starts with 32 fire" % f)
		t.eq(int(rt.fire_system.accepted_total[f]), 0, "M1-6C classic faction %d initial fire is not production" % f)
		t.eq(int(rt.fire_system.conservation_gap(f)), 0, "M1-6C classic faction %d conservation gap 0" % f)
	t.that(bool(rt.map_initial_setup_applied), "M1-6C classic initial setup applied once")
	t.that(_main._apply_map_initial_setup(), "M1-6C repeated initial setup call is no-op")
	for f in range(4):
		t.eq(int(rt.fire_system.inventory[f]), 32, "M1-6C repeated setup does not re-grant fire %d" % f)
	# Let shots fire, then save/restore: inventory must resume actual state,
	# never re-grant 32 or reset to initial.
	for _i in range(12):
		await physics_frame
	var before_save: Array = rt.fire_system.inventory.duplicate()
	var accepted_before_save: Array = rt.fire_system.accepted_total.duplicate()
	t.that(int(before_save[0]) < 32, "M1-6C classic turret consumed initial fire before save")
	_main.match_tick = maxi(int(_main.match_tick), 30)
	_main.game_elapsed_time = maxf(float(_main.game_elapsed_time), 0.5)
	rt.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-6C classic save succeeds")
	await _dispose_async()
	_main = MainScene.new()
	_main.name = "MapSelectionInitialFireRestore"
	_main.selected_grid_size = 40
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = 20001
	get_root().add_child(_main)
	await process_frame
	_main._continue_saved_game()
	var guard: int = 0
	while guard < 900:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	var rr = _main.runtime
	t.that(not bool(rr.map_initial_setup_applied), "M1-6C restore does not re-run initial setup")
	for f in range(4):
		t.that(int(rr.fire_system.inventory[f]) <= int(before_save[f]), "M1-6C restore inventory %d is continuous (no re-grant)" % f)
		t.eq(int(rr.fire_system.conservation_gap(f)), 0, "M1-6C restored faction %d conservation gap 0" % f)
	t.that(int(rr.fire_system.accepted_total[0]) <= int(accepted_before_save[0]) + 10,
		"M1-6C restore does not fabricate a new initial-fire production grant")
	await _dispose_async()

	# Octagon 8 factions: all eight start at 32 silent fire, gap 0.
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "MapSelectionOctagonFire"
	_main.selected_grid_size = 60
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = 20002
	get_root().add_child(_main)
	await process_frame
	var oct_cfg: Dictionary = FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2, 2, 2, 2, 2], [0, 1, 2, 3, 0, 1, 2, 3], 20002, 60,
		"elimination", 15, 0, int(FactionAIState.PROFILE_VERSION), 5, true,
		MapRules.OCTAGON_8, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC
	)
	t.that(_main.start_formal_match(oct_cfg), "M1-6C octagon formal start succeeds")
	for f in range(8):
		t.eq(int(_main.runtime.fire_system.inventory[f]), 32, "M1-6C octagon faction %d starts with 32 fire" % f)
		t.eq(int(_main.runtime.fire_system.accepted_total[f]), 0, "M1-6C octagon faction %d initial fire not production" % f)
		t.eq(int(_main.runtime.fire_system.conservation_gap(f)), 0, "M1-6C octagon faction %d conservation gap 0" % f)


func _dispose_async() -> void:
	if _main != null and is_instance_valid(_main):
		var audio = _main.get("audio_manager")
		if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
			audio.stop_all()
		await create_timer(0.1).timeout
		if _main.get_parent() != null:
			_main.get_parent().remove_child(_main)
		_main.free()
		_main = null
