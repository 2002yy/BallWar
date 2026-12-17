extends SceneTree

# M1-3 strategic crossroads map prototype:
# - map definition/wall layout/neutral region/90-degree rotational symmetry
# - experimental (or formal once promoted) entry, 4-faction classic layout and economy
# - mixed permanent/breakable walls, gate destruction route opening, save/restore
# - wall/territory separation, lucky blast/transfer/elimination interactions
# - shared wall layer on polygon maps (legal/illegal geometry + state roundtrip)

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const ReserveEconomyScript = preload("res://scripts/ReserveEconomy.gd")

const SEED: int = 20303
const SLOT: int = 5
const MAP_ID: String = MapRules.STRATEGIC_CROSSROADS
const GRID: int = 40

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[StrategicCrossroadsTest] map definition, walls, neutral zone, save, interactions, polygon wall layer")
	_test_definition_and_symmetry(t)
	await _test_entry_and_save_restore(t)
	await _test_gate_destroy_route_and_interactions(t)
	await _test_polygon_wall_layer(t)
	await _dispose_async(_main)
	_main = null
	t.report("StrategicCrossroadsTest")
	quit(0 if t.failures.is_empty() else 1)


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


func _config(play_mode: String, human_faction: int, controllers: Array, personalities: Array, grid: int = GRID) -> Dictionary:
	return FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, personalities, SEED, grid,
		"elimination", 15, 0, 2, SLOT, true,
		MAP_ID, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _start_cross(play_mode: String, human_faction: int, controllers: Array, personalities: Array) -> bool:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "StrategicCrossroads_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var ok: bool = _main.start_formal_match(_config(play_mode, human_faction, controllers, personalities), true)
	await process_frame
	if ok:
		_main.enable_war_review()
	return ok


func _wait_restore() -> void:
	var guard: int = 0
	while guard < 1200:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame


func _expected_specs() -> Array:
	return [
		{"origin": Vector2i(19, 7), "size": Vector2i(2, 7), "breakable": false},
		{"origin": Vector2i(19, 14), "size": Vector2i(2, 2), "breakable": true},
		{"origin": Vector2i(26, 19), "size": Vector2i(7, 2), "breakable": false},
		{"origin": Vector2i(24, 19), "size": Vector2i(2, 2), "breakable": true},
		{"origin": Vector2i(19, 26), "size": Vector2i(2, 7), "breakable": false},
		{"origin": Vector2i(19, 24), "size": Vector2i(2, 2), "breakable": true},
		{"origin": Vector2i(7, 19), "size": Vector2i(7, 2), "breakable": false},
		{"origin": Vector2i(14, 19), "size": Vector2i(2, 2), "breakable": true},
	]


func _wall_cells_set(specs: Array) -> Dictionary:
	var out: Dictionary = {}
	for spec in specs:
		var origin: Vector2i = spec["origin"]
		var size: Vector2i = spec["size"]
		for dx in range(size.x):
			for dy in range(size.y):
				out[origin + Vector2i(dx, dy)] = true
	return out


func _rotate_cell_cw(cell: Vector2i, grid: int) -> Vector2i:
	return Vector2i(grid - 1 - cell.y, cell.x)


func _test_definition_and_symmetry(t: TestAssert) -> void:
	t.that(MapRules.is_known(MAP_ID), "M1-3 strategic crossroads is a known map id")
	t.eq(MapRules.faction_count(MAP_ID), 4, "M1-3 map declares four factions")
	t.eq(MapRules.default_grid_size(MAP_ID), GRID, "M1-3 default grid is 40x40")
	t.eq(MapRules.allowed_grid_sizes(MAP_ID), [GRID], "M1-3 only 40x40 is allowed")
	t.eq(MapRules.fortress_layout(MAP_ID), "strategic_crossroads", "M1-3 wall layout identity")
	t.that(MapRules.has_initial_neutral_regions(MAP_ID), "M1-3 map declares initial neutral regions")
	t.that(MapRules.neutral_allowed_for_map(MAP_ID, MapRules.TERRITORY_CLASSIC), "M1-3 neutral region needs no legacy neutral experiment rule")
	t.that(not MapRules.neutral_allowed_for_map(MapRules.CLASSIC_PLAINS, MapRules.TERRITORY_CLASSIC), "classic plains still disallows neutral territory")
	t.eq(MapRules.is_experimental_available(MAP_ID), true, "M1-3 map exposes experimental availability")
	t.eq(MapRules.is_playable_available(MAP_ID), MapRules.is_formal_available(MAP_ID) or MapRules.is_experimental_available(MAP_ID), "M1-3 playable gate combines formal/experimental")
	var regions: Array = MapRules.initial_neutral_regions(MAP_ID)
	t.eq(regions.size(), 1, "M1-3 has one initial neutral region")
	if regions.size() == 1:
		t.eq(regions[0].get("origin", []), [16, 16], "M1-3 neutral region origin (16,16)")
		t.eq(regions[0].get("size", []), [8, 8], "M1-3 neutral region size 8x8 (64 cells)")
	var specs: Array = MapRules.wall_specs(MAP_ID, GRID)
	var expected: Array = _expected_specs()
	t.eq(specs.size(), 8, "M1-3 has eight wall specs")
	var specs_match: bool = specs.size() == expected.size()
	if specs_match:
		for i in range(expected.size()):
			if specs[i]["origin"] != expected[i]["origin"] or specs[i]["size"] != expected[i]["size"] or bool(specs[i]["breakable"]) != bool(expected[i]["breakable"]):
				specs_match = false
	t.that(specs_match, "M1-3 wall origins/sizes/types match candidate A exactly")
	t.eq(FortressLayouts.specs("strategic_crossroads", 30).size(), 0, "M1-3 layout refuses unsupported grid 30")
	var cells_set: Dictionary = _wall_cells_set(specs)
	t.eq(cells_set.size(), 72, "M1-3 wall cells total 72 (56 permanent + 16 breakable)")
	var rotated_set: Dictionary = {}
	for cell in cells_set.keys():
		rotated_set[_rotate_cell_cw(cell, GRID)] = true
	var symmetric_cells: bool = rotated_set.size() == cells_set.size()
	if symmetric_cells:
		for cell in cells_set.keys():
			if not rotated_set.has(cell):
				symmetric_cells = false
				break
	t.that(symmetric_cells, "M1-3 wall cells are 90-degree rotationally symmetric")
	var type_symmetric: bool = true
	for cell in cells_set.keys():
		var rot: Vector2i = _rotate_cell_cw(cell, GRID)
		if not cells_set.has(rot):
			type_symmetric = false
			break
	t.that(type_symmetric, "M1-3 rotated wall cells stay in wall set")
	# Breakable gate set rotates onto breakable gate set, permanent onto permanent.
	var breakable_set: Dictionary = {}
	var permanent_set: Dictionary = {}
	for spec in specs:
		var target: Dictionary = breakable_set if bool(spec["breakable"]) else permanent_set
		var origin: Vector2i = spec["origin"]
		var size: Vector2i = spec["size"]
		for dx in range(size.x):
			for dy in range(size.y):
				target[origin + Vector2i(dx, dy)] = true
	var type_rotation_ok: bool = true
	for cell in breakable_set.keys():
		if not breakable_set.has(_rotate_cell_cw(cell, GRID)):
			type_rotation_ok = false
	for cell in permanent_set.keys():
		if not permanent_set.has(_rotate_cell_cw(cell, GRID)):
			type_rotation_ok = false
	t.that(type_rotation_ok, "M1-3 wall types are 90-degree rotationally symmetric")
	# Config validation: only 40x40, four slots, standard war on this map.
	var cfg4: Dictionary = _config("spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], GRID)
	t.that(bool(FormalMatchConfigScript.validate(cfg4).get("ok", false)), "M1-3 formal config validates at 40x40")
	var bad_grid: Dictionary = _config("spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], 30)
	t.that(not bool(FormalMatchConfigScript.validate(bad_grid).get("ok", true)), "M1-3 config rejects grid 30")
	var bad_slots: Dictionary = cfg4.duplicate(true)
	bad_slots["initial_controllers"] = [2, 2, 2, 2, 2, 2]
	t.that(not bool(FormalMatchConfigScript.validate(bad_slots).get("ok", true)), "M1-3 config rejects six faction slots")


func _test_entry_and_save_restore(t: TestAssert) -> void:
	var controllers: Array = [2, 2, 2, 2]
	var personalities: Array = [0, 1, 2, 3]
	t.that(MapRules.is_formal_available(MAP_ID), "M1-3 strategic crossroads is open as a formal map")
	t.eq(MapRules.formal_map_ids().size(), 8, "M1-3 formal map list now has eight maps after M1-5")
	t.eq(MapRules.formal_map_ids()[5] if MapRules.formal_map_ids().size() > 5 else "", MAP_ID,
		"M1-3 strategic crossroads appears in formal map list")
	if not MapRules.is_formal_available(MAP_ID):
		var cfg: Dictionary = _config("spectate", -1, controllers, personalities)
		await _dispose_async(_main)
		_main = null
		_main = MainScene.new()
		_main.name = "StrategicCrossroads_Gate"
		_main.selected_grid_size = GRID
		_main.selected_palette_name = "blue"
		_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
		_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
		_main.selected_save_slot = SLOT
		get_root().add_child(_main)
		await process_frame
		t.that(not _main.start_formal_match(cfg, false), "M1-3 experimental map rejected by normal formal entry")
		t.that(bool(FormalMatchConfigScript.validate(cfg).get("ok", false)), "M1-3 experimental map config itself is valid")
	# Normal formal entry (without experimental flag) must start once formal.
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "StrategicCrossroads_NormalEntry"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var normal_cfg: Dictionary = _config("spectate", -1, controllers, personalities)
	t.that(_main.start_formal_match(normal_cfg, false), "M1-3 normal formal entry starts strategic crossroads")
	await process_frame
	t.eq(str(_main.runtime.map_id), MAP_ID, "M1-3 normal formal entry runtime map id")
	t.eq(_main.runtime.battlefield.fortress.wall_count() if _main.runtime.battlefield != null and _main.runtime.battlefield.fortress != null else -1, 8,
		"M1-3 normal formal entry attaches eight walls")
	# Setup panel preview/list includes the map and its default 40 grid.
	_main._show_formal_setup()
	await process_frame
	var setup_panel = _main._formal_setup_panel
	t.that(setup_panel != null, "M1-3 formal setup panel opens")
	if setup_panel != null:
		t.eq(setup_panel._map_option.item_count, 8, "M1-3 setup lists eight formal maps")
		var cross_index: int = setup_panel._map_ids.find(MAP_ID)
		t.that(cross_index >= 0, "M1-3 setup includes strategic_crossroads")
		if cross_index >= 0:
			setup_panel._map_option.select(cross_index)
			setup_panel._on_map_selected(cross_index)
			await process_frame
			t.eq(setup_panel._faction_option.item_count, 4, "M1-3 setup has four command factions")
			t.eq(setup_panel._grid_option.get_selected_id(), 40, "M1-3 setup defaults to 40x40")
			t.eq(setup_panel._grid_option.item_count, 1, "M1-3 setup offers only 40x40")
			t.eq(setup_panel._map_preview.map_id, MAP_ID, "M1-3 setup preview shows strategic crossroads")
			t.eq(setup_panel._map_preview.grid_size, 40, "M1-3 setup preview uses 40 grid")
	_main._close_formal_setup()
	await process_frame
	var ok: bool = await _start_cross("spectate", -1, controllers, personalities)
	t.that(ok, "M1-3 strategic crossroads match starts (experimental or formal)")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	t.eq(str(runtime.map_id), MAP_ID, "M1-3 runtime map id")
	t.eq(int(runtime.faction_count), 4, "M1-3 runtime has four factions")
	t.eq(int(field.grid_size), GRID, "M1-3 battlefield grid 40")
	t.eq(int(field.total_cells()), 1600, "M1-3 effective territory denominator stays 1600")
	t.eq(field.count_cells_by_team(), {0: 384, 1: 384, 2: 384, 3: 384}, "M1-3 initial faction territory is 384 each")
	t.eq(int(field.count_neutral_cells()), 64, "M1-3 central 8x8 region starts neutral (64 cells)")
	var neutral_ok: bool = true
	for x in range(16, 24):
		for y in range(16, 24):
			if int(field.owners[x][y]) != field.neutral_owner_id():
				neutral_ok = false
	t.that(neutral_ok, "M1-3 all 64 central cells carry neutral owner 4")
	t.that(not field.is_neutral_cell(Vector2i(15, 16)) and not field.is_neutral_cell(Vector2i(24, 16)),
		"M1-3 neutral region boundary is exactly 8x8")
	# 90-degree rotational symmetry of initial owners: (x,y)->(39-y,x),
	# faction permutation blue0->red1->yellow3->green2->blue0, neutral4 fixed.
	var rotation_map: Dictionary = {0: 1, 1: 3, 3: 2, 2: 0, 4: 4}
	var owners_symmetric: bool = true
	for x in range(GRID):
		for y in range(GRID):
			var rot: Vector2i = _rotate_cell_cw(Vector2i(x, y), GRID)
			var expected_owner: int = int(rotation_map.get(int(field.owners[x][y]), -99))
			if int(field.owners[rot.x][rot.y]) != expected_owner:
				owners_symmetric = false
				break
		if not owners_symmetric:
			break
	t.that(owners_symmetric, "M1-3 initial territory is 90-degree rotationally symmetric")
	var terrain = field.fortress
	t.that(terrain != null and terrain.is_valid_layout(), "M1-3 mixed wall terrain attached")
	if terrain != null:
		t.eq(terrain.wall_count(), 8, "M1-3 terrain has eight walls")
		t.eq(terrain.active_wall_ids(), [1, 2, 3, 4, 5, 6, 7, 8], "M1-3 all eight wall IDs active initially")
		t.eq(terrain.blocked_cells().size(), 72, "M1-3 active wall cells 72")
		var types_ok: bool = true
		for i in range(1, 9):
			var expect_breakable: bool = i in [2, 4, 6, 8]
			if terrain.is_wall_breakable(i) != expect_breakable:
				types_ok = false
		t.that(types_ok, "M1-3 walls 1/3/5/7 permanent and 2/4/6/8 breakable")
		t.eq(terrain.wall_hp(2), 3, "M1-3 breakable gate starts at baseline HP 3")
		t.eq(terrain.wall_hp(1), 3, "M1-3 permanent wall stores full HP 3")
	t.eq(runtime.turrets.size(), 4, "M1-3 four classic primary turrets")
	t.eq(runtime.chambers.size(), 4, "M1-3 four classic chambers")
	t.that(not runtime.map_has_facilities, "M1-3 has no facilities")
	t.eq(runtime.development.construction.max_auxiliary_id, 8, "M1-3 keeps classic auxiliary capacity 8")
	t.that(runtime.map_allows_neutral, "M1-3 runtime allows map-defined neutral territory")
	# E: wall-cell ownership is symmetric per faction (14 permanent + 4 gate
	# cells each) and remains part of the fixed 1600-cell denominator.
	var wall_owner_counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	var wall_perm_counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	var wall_gate_counts: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	for spec in MapRules.wall_specs(MAP_ID, GRID):
		var origin_w: Vector2i = spec["origin"]
		var size_w: Vector2i = spec["size"]
		for dx in range(size_w.x):
			for dy in range(size_w.y):
				var wcell: Vector2i = origin_w + Vector2i(dx, dy)
				var wowner: int = int(field.owners[wcell.x][wcell.y])
				wall_owner_counts[wowner] = int(wall_owner_counts.get(wowner, 0)) + 1
				if bool(spec["breakable"]):
					wall_gate_counts[wowner] = int(wall_gate_counts.get(wowner, 0)) + 1
				else:
					wall_perm_counts[wowner] = int(wall_perm_counts.get(wowner, 0)) + 1
	t.eq(wall_owner_counts, {0: 18, 1: 18, 2: 18, 3: 18}, "M1-3 wall-cell ownership is symmetric 18 cells per faction")
	t.eq(wall_perm_counts, {0: 14, 1: 14, 2: 14, 3: 14}, "M1-3 permanent-wall ownership is symmetric 14 cells per faction")
	t.eq(wall_gate_counts, {0: 4, 1: 4, 2: 4, 3: 4}, "M1-3 gate-cell ownership is symmetric 4 cells per faction")
	t.that(runtime.diplomacy != null and runtime.local_gravity != null, "M1-3 reuses diplomacy and local gravity layers")
	t.eq(int(runtime.fire_system.inventory.size()), 4, "M1-3 reuses four-faction fire system")
	# Save / validate / restore.
	_main.match_tick = 30
	_main.game_elapsed_time = 0.5
	runtime.telemetry.tick = 30
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-3 strategic crossroads save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-3 save validates: %s" % str(validate.get("_invalid_reason", "")))
	t.eq(str(payload.get("map_id", "")), MAP_ID, "M1-3 save carries strategic_crossroads map id")
	var fortress_block: Dictionary = payload.get("fortress", {})
	t.eq((fortress_block.get("specs", []) as Array).size(), 8, "M1-3 save carries eight wall specs")
	t.eq(fortress_block.get("wall_health", []), [3, 3, 3, 3, 3, 3, 3, 3], "M1-3 save carries mixed wall health")
	# Tampering: breakable hp 0..3 legal, permanent damage/type/position rejected.
	var hp0: Dictionary = payload.duplicate(true)
	hp0["fortress"]["wall_health"][1] = 0
	t.that(not SaveGameCodec.validate_save_data(hp0).has("_invalid_reason"), "M1-3 formal save accepts breakable gate at 0 HP")
	var hp_bad: Dictionary = payload.duplicate(true)
	hp_bad["fortress"]["wall_health"][1] = FortressTerrain.WALL_HEALTH + 1
	t.that(str(SaveGameCodec.validate_save_data(hp_bad).get("_invalid_reason", "")).contains("wall hp"), "M1-3 save rejects breakable HP above maximum")
	var perm_damaged: Dictionary = payload.duplicate(true)
	perm_damaged["fortress"]["wall_health"][0] = 2
	t.that(str(SaveGameCodec.validate_save_data(perm_damaged).get("_invalid_reason", "")).contains("wall hp"), "M1-3 save rejects damaged permanent wall")
	var type_tamper: Dictionary = payload.duplicate(true)
	type_tamper["fortress"]["specs"][1]["breakable"] = false
	t.that(str(SaveGameCodec.validate_save_data(type_tamper).get("_invalid_reason", "")).contains("type mismatch"), "M1-3 save rejects breakable->permanent type tamper")
	var perm_tamper: Dictionary = payload.duplicate(true)
	perm_tamper["fortress"]["specs"][0]["breakable"] = true
	t.that(str(SaveGameCodec.validate_save_data(perm_tamper).get("_invalid_reason", "")).contains("must be permanent"), "M1-3 save rejects permanent->breakable type tamper")
	var pos_tamper: Dictionary = payload.duplicate(true)
	pos_tamper["fortress"]["specs"][1]["origin"][0] = int(pos_tamper["fortress"]["specs"][1]["origin"][0]) + 1
	t.that(str(SaveGameCodec.validate_save_data(pos_tamper).get("_invalid_reason", "")).contains("formal fortress wall position"), "M1-3 save rejects moved gate")
	var owners_before: String = JSON.stringify(field.owners)
	var walls_before: Array = terrain.export_wall_health()
	_main._continue_saved_game()
	await _wait_restore()
	await process_frame
	runtime = _main.runtime
	field = runtime.battlefield
	t.that(runtime.formal_mode and str(runtime.map_id) == MAP_ID, "M1-3 restore keeps map identity")
	t.eq(int(field.total_cells()), 1600, "M1-3 restore keeps denominator 1600")
	t.eq(int(field.count_neutral_cells()), 64, "M1-3 restore keeps 64 neutral cells")
	t.eq(JSON.stringify(field.owners), owners_before, "M1-3 restore keeps exact owners grid")
	t.that(runtime.battlefield.fortress != null and runtime.battlefield.fortress.wall_count() == 8, "M1-3 restore reattaches 8 walls")
	if runtime.battlefield.fortress != null:
		t.eq(runtime.battlefield.fortress.export_wall_health(), walls_before, "M1-3 restore keeps wall health")
		t.that(runtime.battlefield.fortress.is_wall_breakable(2) and not runtime.battlefield.fortress.is_wall_breakable(1),
			"M1-3 restore keeps mixed wall types")
	SaveFlowController._remove_if_exists(save_path)


func _test_gate_destroy_route_and_interactions(t: TestAssert) -> void:
	var controllers: Array = [1, 1, 1, 1]
	var personalities: Array = [0, 1, 2, 3]
	var ok: bool = await _start_cross("lab", 0, controllers, personalities)
	t.that(ok, "M1-3 interactions fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	var terrain = field.fortress
	var counts_before: Dictionary = field.count_cells_by_team().duplicate()
	var owners_before: String = JSON.stringify(field.owners)
	var neutral_before: int = int(field.count_neutral_cells())
	# Destroy north gate wall 2; ownership/denominator/neutral count must not change.
	var destroyed: Dictionary = terrain.damage_wall(2, FortressTerrain.WALL_HEALTH)
	t.that(bool(destroyed.get("ok", false)) and int(destroyed.get("hp", -1)) == 0, "M1-3 north gate reaches 0 HP")
	t.eq(terrain.blocked_cells().size(), 68, "M1-3 destroyed gate removes four blocked cells")
	t.eq(JSON.stringify(field.owners), owners_before, "M1-3 gate destruction does not change owners")
	t.eq(field.count_cells_by_team(), counts_before, "M1-3 gate destruction does not change faction counts")
	t.eq(int(field.total_cells()), 1600, "M1-3 gate destruction keeps denominator 1600")
	t.eq(int(field.count_neutral_cells()), neutral_before, "M1-3 gate destruction does not reward neutral land")
	# Route opens: a blue shell through the destroyed north gate claims neutral cell (19,16).
	var cs: float = float(field.cell_size)
	var start_cell := Vector2i(19, 14)  # inside the destroyed gate footprint, below permanent wall
	var start_local := (Vector2(start_cell) + Vector2(0.5, 0.5)) * cs
	var bullet = runtime.bullet_pool.spawn_bullet(0, field.to_global(start_local), Vector2.DOWN, field, {}, 1)
	bullet.spawn_frame = -1
	bullet.speed = 360.0
	var target_cell := Vector2i(19, 16)
	for i in range(20):
		if not bullet.is_active:
			break
		bullet.step_tick(1.0 / 60.0)
		if int(field.owners[target_cell.x][target_cell.y]) == 0:
			break
	t.eq(int(field.owners[target_cell.x][target_cell.y]), 0, "M1-3 destroyed north gate opens a route to central neutral cell")
	t.eq(int(field.count_neutral_cells()), neutral_before - 1, "M1-3 neutral count drops after capture through gate")
	bullet.is_active = false
	# Wall-cell ownership interactions: lucky blast / territory transfer / elimination
	# can move owners of wall cells but never damage/disable walls or move the denominator.
	var permanent_cell := Vector2i(20, 7)  # north permanent wall owned by red (1)
	t.eq(int(field.owners[20][7]), 1, "M1-3 north permanent wall red half starts red-owned")
	var candidates: Array = _main._lucky_blast_candidates(0)
	t.that(candidates.has(permanent_cell), "M1-3 lucky blast candidate scan sees enemy-owned wall cells")
	var hp_before: Array = terrain.export_wall_health()
	var blocked_before: int = terrain.blocked_cells().size()
	var total_before: int = int(field.total_cells())
	var blast_changed: int = int(_main._apply_lucky_blast(permanent_cell, 0, 0))
	t.eq(blast_changed, 1, "M1-3 lucky blast can capture an enemy-owned wall cell as territory")
	t.eq(int(field.owners[20][7]), 0, "M1-3 lucky blast transfers wall-cell owner")
	t.eq(terrain.export_wall_health(), hp_before, "M1-3 lucky blast does not damage walls")
	t.eq(terrain.blocked_cells().size(), blocked_before, "M1-3 lucky blast does not change active wall cells")
	t.eq(int(field.total_cells()), total_before, "M1-3 lucky blast keeps denominator")
	var transfer_changed: int = field.transfer_cells([permanent_cell], 0, 2)
	t.eq(transfer_changed, 1, "M1-3 territory transfer can transfer wall-cell ownership")
	t.eq(int(field.owners[20][7]), 2, "M1-3 territory transfer updates wall-cell owner")
	t.eq(terrain.export_wall_health(), hp_before, "M1-3 territory transfer keeps wall HP")
	t.eq(terrain.blocked_cells().size(), blocked_before, "M1-3 territory transfer keeps active wall cells")
	# Wall-cell ownership does not alter win threshold math: the denominator
	# remains the full 1600 grid and neutral territory still counts as contested.
	var occ: Dictionary = WinConditionEvaluator.evaluate_occupation(field.count_cells_by_team(), int(field.total_cells()), 60, 4)
	t.that(not bool(occ.get("ended", true)), "M1-3 initial/small changes do not trigger occupation win")
	# Elimination does not alter walls/denominator/neutral region semantics.
	var hp_before_elim: Array = terrain.export_wall_health()
	var blocked_before_elim: int = terrain.blocked_cells().size()
	var neutral_before_elim: int = int(field.count_neutral_cells())
	for entity_id in runtime.turret_roster.live_ids(0):
		var turret = runtime.turret_roster.entity(entity_id)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)
	t.that(runtime.turret_roster.live_ids(0).is_empty(), "M1-3 faction 0 eliminated by turret destruction")
	t.eq(terrain.export_wall_health(), hp_before_elim, "M1-3 elimination leaves wall HP unchanged")
	t.eq(terrain.blocked_cells().size(), blocked_before_elim, "M1-3 elimination leaves active wall cells unchanged")
	t.eq(int(field.total_cells()), total_before, "M1-3 elimination keeps denominator 1600")
	t.eq(int(field.count_neutral_cells()), neutral_before_elim, "M1-3 elimination does not change neutral territory")
	# Save/restore with one gate destroyed (HP 0) and changed owners.
	_main.match_tick = 60
	_main.game_elapsed_time = 1.0
	runtime.telemetry.tick = 60
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-3 destroyed-gate save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-3 destroyed-gate save validates: %s" % str(validate.get("_invalid_reason", "")))
	t.eq(int(payload.get("fortress", {}).get("wall_health", [])[1]), 0, "M1-3 destroyed gate saved at HP 0")
	var owners_destroyed: String = JSON.stringify(field.owners)
	_main._continue_saved_game()
	await _wait_restore()
	await process_frame
	runtime = _main.runtime
	field = runtime.battlefield
	t.that(runtime.battlefield.fortress != null and runtime.battlefield.fortress.wall_count() == 8, "M1-3 destroyed-gate restore reattaches walls")
	if runtime.battlefield.fortress != null:
		t.eq(runtime.battlefield.fortress.wall_hp(2), 0, "M1-3 restore keeps destroyed gate at HP 0")
		t.eq(runtime.battlefield.fortress.blocked_cells().size(), 68, "M1-3 restore keeps 68 active wall cells")
		t.that(runtime.battlefield.fortress.is_wall_breakable(2), "M1-3 restore keeps destroyed gate breakable type")
	t.eq(JSON.stringify(field.owners), owners_destroyed, "M1-3 destroyed-gate restore keeps exact owners")
	t.eq(int(field.total_cells()), 1600, "M1-3 destroyed-gate restore keeps denominator")
	SaveFlowController._remove_if_exists(save_path)


func _test_polygon_wall_layer(t: TestAssert) -> void:
	# Shared wall layer on polygon maps: legal walls inside mask/polygon accepted,
	# out-of-bounds/excluded rejected, and exported specs/health roundtrip.
	var legal_hex_specs: Array = [{"origin": Vector2i(18, 18), "size": Vector2i(2, 2), "breakable": true}]
	var hex_terrain := FortressTerrain.new(40, 10, false, [], legal_hex_specs, MapDefinition.SHAPE_HEXAGON_6)
	t.that(hex_terrain.is_valid_layout(), "M1-3 hexagon legal wall terrain valid")
	t.that(hex_terrain.shape_id() == MapDefinition.SHAPE_HEXAGON_6, "M1-3 hexagon wall terrain keeps polygon shape")
	var illegal_hex_specs: Array = [{"origin": Vector2i(0, 0), "size": Vector2i(2, 2), "breakable": false}]
	t.that(not FortressTerrain.new(40, 10, false, [], illegal_hex_specs, MapDefinition.SHAPE_HEXAGON_6).is_valid_layout(),
		"M1-3 hexagon wall outside polygon/excluded mask rejected")
	var oct_legal: Array = [{"origin": Vector2i(19, 19), "size": Vector2i(2, 2), "breakable": true}]
	var oct_terrain := FortressTerrain.new(40, 10, false, [], oct_legal, MapDefinition.SHAPE_OCTAGON_8)
	t.that(oct_terrain.is_valid_layout(), "M1-3 octagon legal wall terrain valid")
	var oct_clipped: Array = [{"origin": Vector2i(31, 36), "size": Vector2i(1, 1), "breakable": false}]
	t.that(not FortressTerrain.new(40, 10, false, [], oct_clipped, MapDefinition.SHAPE_OCTAGON_8).is_valid_layout(),
		"M1-3 octagon wall crossing continuous polygon edge rejected")
	# State roundtrip (wall specs/types/HP) for polygon terrain through the
	# same JSON-style array spec shape used by saves.
	var exported_raw: Array = hex_terrain.export_specs()
	var exported: Array = []
	for raw_spec in exported_raw:
		var o: Array = raw_spec.get("origin", [])
		var sz: Array = raw_spec.get("size", [])
		exported.append({
			"origin": Vector2i(int(o[0]), int(o[1])),
			"size": Vector2i(int(sz[0]), int(sz[1])),
			"breakable": bool(raw_spec.get("breakable", false)),
		})
	t.that(hex_terrain.damage_wall(1, 1).get("ok", false), "M1-3 polygon breakable wall takes damage")
	var roundtrip_terrain := FortressTerrain.new(40, 10, false, [], exported, MapDefinition.SHAPE_HEXAGON_6)
	t.that(roundtrip_terrain.is_valid_layout(), "M1-3 exported polygon wall specs reconstruct terrain")
	t.that(roundtrip_terrain.restore_wall_health(hex_terrain.export_wall_health()), "M1-3 exported polygon wall HP restores")
	t.eq(roundtrip_terrain.wall_hp(1), FortressTerrain.WALL_HEALTH - 1, "M1-3 polygon wall HP roundtrip retains damage")
	t.that(roundtrip_terrain.is_wall_breakable(1) and roundtrip_terrain.blocked_cells().size() == 4,
		"M1-3 polygon wall type and blocked cells roundtrip")
	# Attach to a real hexagon battlefield and verify a bullet reflects from the wall.
	var holder := Node2D.new()
	get_root().add_child(holder)
	var bf = Battlefield.new()
	bf.configure(40, MapDefinition.SHAPE_HEXAGON_6, 6, MapRules.HEXAGON_6)
	holder.add_child(bf)
	await process_frame
	var attach_terrain := FortressTerrain.new(40, bf.cell_size, false, [], legal_hex_specs, MapDefinition.SHAPE_HEXAGON_6)
	t.that(bf.attach_fortress(attach_terrain), "M1-3 polygon battlefield accepts legal wall layer")
	var pool = BulletPool.new()
	holder.add_child(pool)
	var perm_specs: Array = [{"origin": Vector2i(18, 18), "size": Vector2i(2, 2), "breakable": false}]
	var perm_terrain := FortressTerrain.new(40, bf.cell_size, false, [], perm_specs, MapDefinition.SHAPE_HEXAGON_6)
	bf.attach_fortress(perm_terrain)
	var wall_rect: Rect2 = perm_terrain.wall_rect(1)
	var start := Vector2(wall_rect.position.x - 1.0, wall_rect.position.y + wall_rect.size.y * 0.5)
	var start_cell_local: Vector2i = Vector2i(int(start.x / float(bf.cell_size)), int(start.y / float(bf.cell_size)))
	var start_owner: int = int(bf.owner_at(start_cell_local))
	var bullet = pool.spawn_bullet(start_owner, bf.to_global(start), Vector2.RIGHT, bf, {})
	bullet.spawn_frame = -1
	bullet.step_tick(1.0 / 60.0)
	t.that(bool(bullet.is_active) and float(bullet.direction.x) < 0.0, "M1-3 polygon bullet reflects off shared permanent wall")
	t.that(perm_terrain.first_contact(start, Vector2(wall_rect.size.x + 20.0, 0.0)).get("ok", false),
		"M1-3 polygon wall collision sweep works with shared terrain")
	bullet.is_active = false
	bf.attach_fortress(attach_terrain)
	# Neutral summary diagnostic separates effective mask, owners and walls.
	var mask: Array = MapDefinition.effective_mask(MapDefinition.SHAPE_HEXAGON_6, 40)
	var owners: Array = []
	for x in range(40):
		var col: Array = []
		for y in range(40):
			col.append((x + y) % 6 if bool(mask[x][y]) else MapDefinition.CELL_EXCLUDED)
		owners.append(col)
	var summary: Dictionary = attach_terrain.territory_summary(owners, 6, mask, MapDefinition.RUNTIME_NEUTRAL_OWNER_MULTI)
	t.that(bool(summary.get("ok", false)) and (summary.get("counts", []) as Array).size() == 6,
		"M1-3 polygon wall terrain supports dynamic six-faction diagnostic")
	t.eq(int(summary.get("excluded", -1)), 572, "M1-3 polygon diagnostic reports excluded mask cells")
	t.eq(int(summary.get("blocked", -1)), 4, "M1-3 polygon diagnostic reports active blocked cells")
	holder.queue_free()
	await process_frame
