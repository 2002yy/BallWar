extends SceneTree

# M1-5 central citadel (7-faction hexagonal free-for-all):
# - T0 map-defined polygon partition (hexagon geometry with 7 factions),
#   analytic polar spawns, optional 360-degree ring scan, 7-faction HUD/
#   chambers/random streams/diplomacy/war review, entities 1..7 + aux 8..14,
#   neutral sentinel 8 kept separate from auxiliary entity IDs.
# - T1 central_citadel map: 416/322/320/320/322/320/320 = 2340, central
#   walls (6 blocks), attributes 3 balls/II/256 fire, outer 1 ball/I.
# - T2/T3 initial once, ring scan determinism + restore, all seven human
#   factions skills, 14-turret save/restore, final-two diplomacy dissolution,
#   classic/map switch/restart residue, wall layer invariants.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const SEED: int = 20505
const SLOT: int = 5
const MAP_ID: String = MapRules.CENTRAL_CITADEL
const GRID: int = 60
const FC: int = 7
const AI_CONTROLLERS: Array = [2, 2, 2, 2, 2, 2, 2]
const HUMAN_CONTROLLERS: Array = [1, 1, 1, 1, 1, 1, 1]
const PERSONALITIES: Array = [0, 1, 2, 3, 0, 1, 2]

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[CentralCitadelTest] 7-faction hexagon, inner region, ring scan, 14 entities, saves, diplomacy, regression")
	_test_definition_and_geometry(t)
	await _test_entry_initial_ui_and_ring(t)
	await _test_initial_save_restore_ring(t)
	await _test_human_command_all_factions(t)
	await _test_seven_factions_actions_and_14_entity_save(t)
	await _test_switch_restart_and_final_two(t)
	await _dispose_async(_main)
	_main = null
	t.report("CentralCitadelTest")
	quit(0 if t.failures.is_empty() else 1)


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.05).timeout
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()


func _config(map_id: String, play_mode: String, human_faction: int, controllers: Array, personalities: Array, seed_value: int = SEED) -> Dictionary:
	return FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, personalities, seed_value, GRID,
		"elimination", 15, 0, 2, SLOT, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _fresh_main(name: String) -> void:
	await _dispose_async(_main)
	_main = null
	paused = false
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = name
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))


func _start_central(play_mode: String, human_faction: int, controllers: Array, personalities: Array, pause_after: bool = false) -> bool:
	await _fresh_main("CentralCitadel_Main")
	paused = false
	var ok: bool = _main.start_formal_match(_config(MAP_ID, play_mode, human_faction, controllers, personalities), true)
	if ok and pause_after:
		paused = true
	await process_frame
	if ok and _main.runtime.ai_state != null and play_mode != "lab":
		_main.enable_war_review()
	return ok


func _wait_restore(pause_after: bool = true) -> void:
	var guard: int = 0
	while guard < 1800:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	if pause_after:
		paused = true


func _advance_ticks(count: int) -> void:
	for _i in range(count):
		await physics_frame


func _expected_outer_cell(k: int) -> Vector2:
	var angle: float = deg_to_rad(float(k) * 60.0)
	return Vector2(30.0, 30.0) + Vector2(cos(angle), sin(angle)) * 23.0


func _test_definition_and_geometry(t: TestAssert) -> void:
	t.that(MapRules.is_known(MAP_ID), "M1-5 central_citadel is a known map id")
	t.eq(MapRules.faction_count(MAP_ID), 7, "M1-5 central_citadel declares seven factions")
	t.eq(MapRules.entity_capacity(MAP_ID), 14, "M1-5 entity capacity 14 (7 primaries + 7 auxiliaries)")
	t.eq(MapRules.auxiliary_max_id(MAP_ID), 14, "M1-5 auxiliary max entity id 14 (ids 8..14)")
	t.eq(MapRules.shape_id(MAP_ID), MapDefinition.SHAPE_HEXAGON_6, "M1-5 uses hexagon geometry")
	t.eq(MapRules.layout_id(MAP_ID), "polygon_inner_region_sector", "M1-5 custom polygon partition layout")
	t.eq(MapRules.default_grid_size(MAP_ID), GRID, "M1-5 default grid 60x60")
	t.eq(MapRules.allowed_grid_sizes(MAP_ID), [GRID], "M1-5 only offers 60x60")
	t.eq(MapRules.fortress_layout(MAP_ID), "central_citadel", "M1-5 wall layout identity")
	t.eq(MapRules.is_experimental_available(MAP_ID), true, "M1-5 exposes experimental availability")
	t.that(MapRules.is_playable_available(MAP_ID), "M1-5 playable gate open")
	t.that(MapRules.uses_polygon_layout(MAP_ID), "M1-5 uses polygon runtime")
	t.eq(MapDefinition.neutral_owner_for_faction_count(FC), 8, "M1-5 neutral sentinel for 7 factions is 8")
	t.that(not MapRules.allows_neutral(MAP_ID), "M1-5 disallows neutral territory")
	t.eq(MapRules.planned_map_ids().size(), 5, "M1-5 planned map registry includes central citadel")
	# Shape and faction count are decoupled: standard hex partition rejects 7,
	# while the map's custom inner-region partition accepts 7 on hex geometry.
	var standard_bad: Dictionary = MapDefinition.partition_cells(MapDefinition.SHAPE_HEXAGON_6, GRID, 7)
	t.that(not bool(standard_bad.get("ok", true)), "M1-5 standard equal-angle hex partition still rejects 7 factions")
	var standard_hex6: Dictionary = MapDefinition.partition_cells(MapDefinition.SHAPE_HEXAGON_6, GRID, 6)
	t.that(bool(standard_hex6.get("ok", false)), "M1-5 standard hexagon 6-faction partition unchanged")
	var spec: Dictionary = MapRules.initial_polygon_partition(MAP_ID)
	t.eq(int(spec.get("inner_faction", -1)), 0, "M1-5 inner faction is 0")
	t.that(absf(float(spec.get("inner_scale", 0.0)) - 0.42) <= 1e-9, "M1-5 inner region scale 0.42")
	t.eq(spec.get("outer_factions", []), [1, 2, 3, 4, 5, 6], "M1-5 outer factions 1..6")
	var check: Dictionary = MapRules.validate_initial_conditions(MAP_ID, GRID)
	t.that(bool(check.get("ok", false)), "M1-5 initial conditions validate: %s" % str(check.get("error", "")))
	var expected_counts: Array = [416, 322, 320, 320, 322, 320, 320]
	t.eq(check.get("counts", []), expected_counts, "M1-5 counts exact 416/322/320/320/322/320/320")
	t.eq(int(check.get("total", -1)), 2340, "M1-5 effective total 2340")
	var partition: Dictionary = MapDefinition.partition_cells_inner_region(
		MapDefinition.SHAPE_HEXAGON_6, GRID, 0, 0.42, [1, 2, 3, 4, 5, 6], FC
	)
	t.that(bool(partition.get("ok", false)), "M1-5 custom polygon partition ok")
	t.eq(partition.get("counts", []), expected_counts, "M1-5 custom partition counts match")
	t.eq(int(partition.get("total", -1)), 2340, "M1-5 custom partition total 2340")
	t.eq(int(partition.get("excluded", -1)), 3600 - 2340, "M1-5 excluded cells 1260")
	var owners: Array = partition.get("owners", [])
	var mask: Array = partition.get("mask", [])
	var counts_check: Array[int] = []
	for _f in range(FC):
		counts_check.append(0)
	var excluded_ok: bool = true
	var effective_total: int = 0
	for x in range(GRID):
		for y in range(GRID):
			if not bool(mask[x][y]):
				if int(owners[x][y]) != MapDefinition.CELL_EXCLUDED:
					excluded_ok = false
				continue
			effective_total += 1
			var owner: int = int(owners[x][y])
			if owner < 0 or owner >= FC:
				excluded_ok = false
			else:
				counts_check[owner] += 1
	t.that(excluded_ok, "M1-5 all excluded cells carry CELL_EXCLUDED (-1), never neutral")
	t.eq(effective_total, 2340, "M1-5 effective mask covers exactly 2340 cells")
	t.eq(counts_check, expected_counts, "M1-5 owners grid counts match partition")
	for f in range(FC):
		t.that(MapDefinition.faction_connected(owners, mask, GRID, f), "M1-5 faction %d territory 4-connected" % f)
	# Boundary/inner rules: centre cell is inner faction; far-east cell is outer 1;
	# inner is exact scaled hexagon (normal dot p <= apothem*0.42 + eps).
	t.eq(int(owners[30][30]), 0, "M1-5 centre cell (30,30) belongs to inner faction")
	t.eq(int(owners[53][30]), 1, "M1-5 far-east cell (53,30) belongs to outer faction 1")
	t.eq(int(owners[4][4]), MapDefinition.CELL_EXCLUDED, "M1-5 corner outside hex mask is excluded")
	# Neighbour/adjacency structure: central touches all six; six outer ring pairs.
	var edges: Dictionary = MapDefinition.region_adjacency_edges(owners, GRID, FC)
	var central_neighbours: Array = []
	for f in range(1, FC):
		if int(edges.get("0-%d" % f, 0)) > 0:
			central_neighbours.append(f)
	t.eq(central_neighbours, [1, 2, 3, 4, 5, 6], "M1-5 central faction borders all six outer factions")
	var ring_pairs: Array = [[1, 2], [2, 3], [3, 4], [4, 5], [5, 6], [1, 6]]
	for pair in ring_pairs:
		var key: String = "%d-%d" % [int(pair[0]), int(pair[1])]
		t.that(int(edges.get(key, 0)) > 0, "M1-5 outer neighbours %s share a real border" % key)
	t.that(not edges.has("1-3") and not edges.has("1-4") and not edges.has("2-5"), "M1-5 non-adjacent outer factions have no border")
	# Invalid partition specs are rejected.
	t.that(not bool(MapDefinition.partition_cells_inner_region(MapDefinition.SHAPE_HEXAGON_6, GRID, 0, 1.0, [1,2,3,4,5,6], FC).get("ok", true)),
		"M1-5 partition rejects inner scale >= 1")
	t.that(not bool(MapDefinition.partition_cells_inner_region(MapDefinition.SHAPE_HEXAGON_6, GRID, 0, 0.42, [1,2,3,4,5,1], FC).get("ok", true)),
		"M1-5 partition rejects duplicate outer faction")
	t.that(not bool(MapDefinition.partition_cells_inner_region(MapDefinition.SHAPE_HEXAGON_6, GRID, 0, 0.42, [1,2,3,4,5,6], 8).get("ok", true)),
		"M1-5 partition rejects faction count mismatch")
	# Spawns: analytic polar coordinates, central ring360, outer aim centre.
	var spawns: Array = MapRules.turret_spawns(MAP_ID)
	t.eq(spawns.size(), 7, "M1-5 declares seven turret spawns")
	if spawns.size() == 7:
		t.eq(int(spawns[0].get("faction", -1)), 0, "M1-5 spawn 0 central")
		t.eq(spawns[0].get("cell", Vector2.ZERO), Vector2(30.0, 30.0), "M1-5 central spawn continuous (30,30)")
		t.eq(str(spawns[0].get("aim", "")), "ring360", "M1-5 central spawn ring360")
		t.that(absf(float(spawns[0].get("scan_speed", 0.0)) - 0.95) <= 1e-9, "M1-5 central ring speed 0.95 rad/s")
		for k in range(6):
			var entry: Dictionary = spawns[k + 1]
			var expected: Vector2 = _expected_outer_cell(k)
			t.eq(int(entry.get("faction", -1)), k + 1, "M1-5 outer spawn faction %d" % (k + 1))
			t.that((entry.get("cell", Vector2.ZERO) as Vector2).distance_to(expected) <= 1e-5,
				"M1-5 outer spawn %d computed from centre/radius23/k60° trig" % (k + 1))
			t.eq(str(entry.get("aim", "")), "center", "M1-5 outer spawn %d aims at centre" % (k + 1))
		t.that(spawns[2].get("cell", Vector2.ZERO) != Vector2(41.5, 49.919), "M1-5 outer spawn uses trig, not rounded constant table")
	for raw in spawns:
		var fid: int = int(raw.get("faction", -1))
		var cell: Vector2 = raw.get("cell", Vector2.ZERO)
		var ci := Vector2i(floori(cell.x), floori(cell.y))
		t.eq(int(owners[ci.x][ci.y]), fid, "M1-5 spawn %d lies in its faction territory" % fid)
	# Walls: six 2x2 (or configured) permanent blocks inside central territory.
	var specs: Array = MapRules.wall_specs(MAP_ID, GRID)
	t.eq(specs.size(), 6, "M1-5 has six central wall groups")
	var expected_specs: Array = [
		[Vector2i(37, 29), "east"], [Vector2i(33, 36), "southeast"], [Vector2i(25, 36), "southwest"],
		[Vector2i(21, 29), "west"], [Vector2i(25, 22), "northwest"], [Vector2i(33, 22), "northeast"],
	]
	for i in range(mini(specs.size(), 6)):
		var spec_i: Dictionary = specs[i]
		t.eq(spec_i.get("origin", Vector2i.ZERO), expected_specs[i][0], "M1-5 %s wall origin" % str(expected_specs[i][1]))
		t.eq(bool(spec_i.get("breakable", true)), false, "M1-5 %s wall permanent" % str(expected_specs[i][1]))
	var terrain := FortressTerrain.new(GRID, 9, false, [], specs, MapDefinition.SHAPE_HEXAGON_6)
	t.that(terrain.is_valid_layout(), "M1-5 wall terrain valid inside hexagon polygon")
	var blocked: Array = terrain.blocked_cells()
	t.eq(blocked.size(), 24, "M1-5 six walls block 24 cells")
	var walls_central: bool = true
	for cell in blocked:
		if int(owners[cell.x][cell.y]) != 0:
			walls_central = false
	t.that(walls_central, "M1-5 every wall cell lies in central territory")
	var all_clear: bool = true
	for raw in spawns:
		var cell: Vector2 = raw.get("cell", Vector2.ZERO)
		if not terrain.has_turret_clearance(cell * 9.0, GameConfig.TURRET_RADIUS):
			all_clear = false
	t.that(all_clear, "M1-5 all seven spawns keep clearance from walls")
	t.that(not terrain.is_wall_breakable(1) and not terrain.is_wall_breakable(6), "M1-5 walls cannot be destroyed by damage")
	# Counter / attributes.
	var setup: Array = MapRules.faction_setup(MAP_ID)
	t.eq(setup.size(), 7, "M1-5 faction setup seven entries")
	if setup.size() == 7:
		t.eq(str(setup[0].get("display", "")), "中央", "M1-5 central display name")
		t.eq(int(setup[0].get("initial_control_balls", 0)), 3, "M1-5 central starts with 3 control balls")
		t.eq(int(setup[0].get("turret_level", 0)), 2, "M1-5 central starts with UI II turret")
		t.eq(int((setup[0].get("extra_resources", {}) as Dictionary).get("fire_inventory", -1)), 256, "M1-5 central initial fire 256")
		t.eq(int((setup[0].get("extra_resources", {}) as Dictionary).get("reserve", -1)), 0, "M1-5 central extra reserve 0")
		t.eq(int((setup[0].get("extra_resources", {}) as Dictionary).get("materials", -1)), 0, "M1-5 central extra materials 0")
		for f in range(1, 7):
			t.eq(str(setup[f].get("display", "")), "外围%d" % f, "M1-5 outer faction %d display name" % f)
			t.eq(int(setup[f].get("initial_control_balls", 0)), 1, "M1-5 outer faction %d one ball" % f)
			t.eq(int(setup[f].get("turret_level", 0)), 1, "M1-5 outer faction %d UI I" % f)
			var res: Dictionary = setup[f].get("extra_resources", {})
			t.eq(int(res.get("fire_inventory", -1)), 0, "M1-5 outer faction %d initial fire 0" % f)
			t.eq(int(res.get("reserve", -1)), 0, "M1-5 outer faction %d initial reserve 0" % f)
			t.eq(int(res.get("materials", -1)), 0, "M1-5 outer faction %d initial materials 0" % f)
	t.eq(str(MapRules.faction_display_name(MAP_ID, 0)), "中央", "M1-5 display name lookup central")
	t.eq(str(MapRules.faction_display_name(MAP_ID, 6)), "外围6", "M1-5 display name lookup outer6")


func _test_entry_initial_ui_and_ring(t: TestAssert) -> void:
	var formal_now: bool = MapRules.is_formal_available(MAP_ID)
	t.eq(formal_now, true, "M1-5 central_citadel is open as a formal map after acceptance")
	var formal_ids: Array[String] = MapRules.formal_map_ids()
	t.eq(formal_ids.size(), 8, "M1-5 formal map list has eight maps")
	t.that(formal_ids.has(MAP_ID), "M1-5 central_citadel appears in formal map list")
	# Normal formal entry (no experimental flag) and experimental-flag path.
	await _fresh_main("CentralCitadel_NormalEntry")
	paused = false
	var normal_ok: bool = _main.start_formal_match(_config(MAP_ID, "spectate", -1, AI_CONTROLLERS, PERSONALITIES), false)
	t.that(normal_ok, "M1-5 normal formal entry starts central_citadel")
	paused = true
	await process_frame
	var runtime = _main.runtime
	var field = runtime.battlefield
	t.eq(str(runtime.map_id), MAP_ID, "M1-5 runtime map id")
	t.eq(int(runtime.faction_count), 7, "M1-5 runtime has seven factions")
	t.eq(int(field.grid_size), GRID, "M1-5 battlefield grid 60")
	t.eq(int(field.total_cells()), 2340, "M1-5 effective territory denominator 2340")
	t.eq(field.count_cells_by_team(), {0: 416, 1: 322, 2: 320, 3: 320, 4: 322, 5: 320, 6: 320}, "M1-5 initial territory exact counts")
	t.eq(int(field.count_neutral_cells()), 0, "M1-5 no initial neutral cells")
	t.eq(field.neutral_owner_id(), 8, "M1-5 battlefield neutral sentinel is 8")
	# Turret positions, central ring360 + outer centre aim.
	var cs: float = float(field.cell_size)
	for f in range(FC):
		var turret = runtime.turrets[f]
		var local_pos: Vector2 = field.to_local(turret.global_position)
		var expected_cell: Vector2 = Vector2(30.0, 30.0) if f == 0 else _expected_outer_cell(f - 1)
		t.that(local_pos.distance_to(expected_cell * cs) <= 1e-4, "M1-5 turret %d at analytic continuous spawn" % f)
		var cell_index: Vector2i = field.world_to_cell(turret.global_position)
		t.eq(field.owner_at(cell_index), f, "M1-5 turret %d lies inside own territory" % f)
		if f == 0:
			t.that(bool(turret.ring_scan), "M1-5 central turret ring scan enabled")
			t.that(not bool(turret.aim_at_center), "M1-5 central turret does not use centre aim")
			t.that(absf(float(turret.ring_scan_speed) - 0.95) <= 1e-9, "M1-5 central ring speed 0.95")
			t.that(absf(float(turret.center_angle)) <= 1e-6, "M1-5 central ring base angle 0")
		else:
			t.that(not bool(turret.ring_scan), "M1-5 outer turret %d uses default sweep" % f)
			t.that(bool(turret.aim_at_center), "M1-5 outer turret %d aims at centre" % f)
			var expected_angle: float = (Vector2(30.0, 30.0) * cs - local_pos).angle()
			t.that(absf(angle_difference(float(turret.center_angle), expected_angle)) <= 0.0001,
				"M1-5 outer turret %d center_angle matches direction to centre" % f)
	# Initial attributes.
	var expected_balls: Array = [3, 1, 1, 1, 1, 1, 1]
	var expected_levels: Array = [1, 0, 0, 0, 0, 0, 0]
	for f in range(FC):
		t.eq(runtime.chambers[f].balls.size(), expected_balls[f], "M1-5 chamber %d starts with %d balls" % [f, expected_balls[f]])
		t.eq(int(runtime.turrets[f].upgrade_level), expected_levels[f], "M1-5 turret %d internal level %d" % [f, expected_levels[f]])
		t.eq(int(runtime.combat_turrets[f + 1].upgrade_level), expected_levels[f], "M1-5 entity %d level %d" % [f + 1, expected_levels[f]])
		t.eq(runtime.development.reserve_balance(f), 0, "M1-5 faction %d reserve 0" % f)
		t.eq(runtime.development.material_balance(f), 0, "M1-5 faction %d materials 0" % f)
		var expected_fire: int = 256 if f == 0 else 0
		t.eq(int(runtime.fire_system.inventory[f]), expected_fire, "M1-5 faction %d initial fire %d" % [f, expected_fire])
		t.eq(int(runtime.fire_system.accepted_total[f]), 0, "M1-5 faction %d initial fire not production" % f)
		t.eq(int(runtime.fire_system.conservation_gap(f)), 0, "M1-5 faction %d conservation gap 0" % f)
	t.that(bool(runtime.map_initial_setup_applied), "M1-5 initial setup applied flag")
	t.eq(runtime.development.construction.max_auxiliary_id, 14, "M1-5 construction auxiliary ids 8..14")
	t.eq(runtime.combat_turrets.size(), 7, "M1-5 starts with seven primary entities")
	var balls_snapshot: Array = []
	for f in range(FC):
		balls_snapshot.append(runtime.chambers[f].balls.size())
	var fire_snapshot: int = int(runtime.fire_system.inventory[0])
	t.that(_main._apply_map_initial_setup(), "M1-5 repeated initial setup call is guarded no-op")
	var balls_after: Array = []
	for f in range(FC):
		balls_after.append(runtime.chambers[f].balls.size())
	t.eq(balls_after, balls_snapshot, "M1-5 repeated setup does not re-grant balls")
	t.eq(int(runtime.fire_system.inventory[0]), fire_snapshot, "M1-5 repeated setup does not re-grant central fire")
	# Walls attached.
	var terrain = field.fortress
	t.that(terrain != null and terrain.is_valid_layout(), "M1-5 central walls attach")
	if terrain != null:
		t.eq(terrain.wall_count(), 6, "M1-5 six wall groups attached")
		t.eq(terrain.blocked_cells().size(), 24, "M1-5 24 wall cells active")
		t.eq(terrain.export_wall_health(), [3, 3, 3, 3, 3, 3], "M1-5 six walls at full HP 3")
		t.that(not terrain.is_wall_breakable(1) and not terrain.is_wall_breakable(6), "M1-5 walls permanent")
	# 4-left / 3-right chambers and HUD / panel / names.
	var left_ids: Array = []
	var right_ids: Array = []
	var map_center_x: float = _main.runtime.battlefield.position.x + 270.0
	for f in range(FC):
		if runtime.chambers[f].global_position.x < map_center_x:
			left_ids.append(f)
		else:
			right_ids.append(f)
	t.eq(left_ids, [0, 2, 4, 6], "M1-5 chambers left column is 4 (factions 0,2,4,6)")
	t.eq(right_ids, [1, 3, 5], "M1-5 chambers right column is 3 (factions 1,3,5)")
	t.eq(runtime.diplomacy.faction_count, 7, "M1-5 diplomacy dynamic seven factions")
	t.eq(runtime.local_gravity.faction_count, 7, "M1-5 local gravity dynamic seven factions")
	t.eq(int(runtime.fire_system.inventory.size()), 7, "M1-5 fire system seven factions")
	t.eq(int(runtime.ai_state.controller_kind.size()), 7, "M1-5 AI state seven factions")
	_main._on_scores_changed(field.count_cells_by_team())
	var segments: Dictionary = _main._ui_runtime_ref("top_bar_segments", {})
	var name_labels: Dictionary = _main._ui_runtime_ref("top_bar_name_labels", {})
	t.eq(segments.size(), 7, "M1-5 HUD top bar has seven cards")
	var expected_names: Array = ["中央", "外围1", "外围2", "外围3", "外围4", "外围5", "外围6"]
	for f in range(FC):
		var label = name_labels.get(f, null)
		t.that(label != null and str(label.text) == expected_names[f], "M1-5 HUD card %d name %s" % [f, expected_names[f]])
	var leader_label = _main._hud_ref("leader_label", null)
	t.that(leader_label != null and str(leader_label.text).contains("中央"), "M1-5 leader label uses central name")
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	t.that(panel != null, "M1-5 formal panel exists")
	if panel != null:
		panel._refresh()
		t.eq((panel.get("_info_labels") as Array).size(), 7, "M1-5 formal panel has seven rows")
		t.that(panel._diplomacy_target != null and panel._diplomacy_target.item_count == 7, "M1-5 panel diplomacy target lists seven factions")
		t.that(str(panel._diplomacy_target.get_item_text(0)).contains("中央"), "M1-5 panel diplomacy target uses central name")
		t.eq((panel.get("_gravity_buttons") as Array).size(), 7, "M1-5 panel has seven gravity buttons")
		t.eq((panel.get("_mode_buttons") as Array).size(), 7, "M1-5 panel has seven mode rows")
		var resume_for_label: bool = paused
		paused = false
		panel._refresh()
		var info0: String = str((panel.get("_info_labels") as Array)[0].text)
		t.that(info0.contains("引力缺储备") and not info0.contains("引力就绪"), "M1-6A panel gravity label reflects missing reserve")
		var flood_btn = (panel.get("_flood_buttons") as Array)[0]
		var fs_panel = _main.runtime.fire_system
		var planned_plan: int = int(fs_panel.flood_plan_amount(0))
		t.that(str(flood_btn.text).contains(str(planned_plan)), "M1-6B flood button shows planned release amount")
		t.that(str(flood_btn.tooltip_text).contains("预计释放 %d" % planned_plan), "M1-6B flood tooltip shows planned logical fire")
		var inv_saved: int = int(fs_panel.inventory[0])
		fs_panel.inventory[0] = 1
		panel._refresh()
		t.that(str(flood_btn.text).contains("1"), "M1-6B low-inventory flood button still shows amount")
		t.that(str(flood_btn.tooltip_text).contains("库存较低") and str(flood_btn.tooltip_text).contains("冷却"), "M1-6B low-inventory flood tooltip warns of full cooldown")
		fs_panel.inventory[0] = inv_saved
		panel._refresh()
		paused = resume_for_label
		panel._refresh()
		var toggle_btn = panel.get("_panel_toggle_button")
		var panel_box = panel.get("_panel_container")
		t.that(toggle_btn != null and panel_box != null, "M1-6A panel provides collapse toggle and container")
		if toggle_btn != null and panel_box != null:
			t.that(bool(panel_box.visible) and not bool(panel.is_panel_collapsed()), "M1-6A command panel starts expanded")
			toggle_btn.emit_signal("pressed")
			t.that(not bool(panel_box.visible) and bool(panel.is_panel_collapsed()), "M1-6A toggle collapses command panel")
			t.eq(str(toggle_btn.text), "展开指挥", "M1-6A collapsed toggle offers expand")
			toggle_btn.emit_signal("pressed")
			t.that(bool(panel_box.visible) and not bool(panel.is_panel_collapsed()), "M1-6A toggle expands command panel")
			t.eq(str(toggle_btn.text), "收起指挥", "M1-6A expanded toggle offers collapse")
	var subtitle: String = _main._formal_banner_subtitle(_config(MAP_ID, "command", 0, HUMAN_CONTROLLERS, PERSONALITIES))
	t.that(subtitle.contains("中央"), "M1-5 command subtitle uses central name")
	t.that(_main.runtime.war_review != null, "M1-5 war review recorder available")
	_main._war_review_summary(0)
	var opened: bool = _main.open_war_review()
	await process_frame
	t.that(opened and _main._war_review_page != null, "M1-5 war review opens")
	if _main._war_review_page != null:
		t.eq(_main._war_review_page._faction_label(0), "中央", "M1-5 war review label central")
		t.eq(_main._war_review_page._faction_label(6), "外围6", "M1-5 war review label outer6")
		_main.close_war_review()
	# Setup panel/preview.
	_main._show_formal_setup()
	await process_frame
	var setup_panel = _main._formal_setup_panel
	t.that(setup_panel != null, "M1-5 setup panel opens")
	if setup_panel != null:
		t.eq(setup_panel._map_option.item_count, 8, "M1-5 setup lists eight formal maps")
		var idx: int = setup_panel._map_ids.find(MAP_ID)
		t.that(idx >= 0, "M1-5 setup includes central_citadel")
		if idx >= 0:
			setup_panel._map_option.select(idx)
			setup_panel._on_map_selected(idx)
			await process_frame
			t.eq(setup_panel._faction_option.item_count, 7, "M1-5 setup offers seven command factions")
			t.eq(setup_panel._controller_options.size(), 7, "M1-5 setup lab rows seven")
			t.eq(setup_panel._grid_option.get_selected_id(), 60, "M1-5 setup defaults 60x60")
			t.eq(setup_panel._grid_option.item_count, 1, "M1-5 setup only offers 60x60")
			t.eq(setup_panel._map_preview.map_id, MAP_ID, "M1-5 setup preview map id")
			t.eq(setup_panel._map_preview.grid_size, 60, "M1-5 setup preview grid 60")
			t.that(str(setup_panel._faction_option.get_item_text(0)).contains("中央"), "M1-5 setup option central name")
			t.that(str(setup_panel._faction_option.get_item_text(6)).contains("外围6"), "M1-5 setup option outer6 name")
			var rules_text: String = str(setup_panel._map_rules_label.text)
			t.that(rules_text.contains("中央") and rules_text.contains("外围"), "M1-5 setup explains central/outer countries")
			t.that(rules_text.contains("416") and rules_text.contains("256"), "M1-5 setup lists central cells and initial fire")
	_main._close_formal_setup()
	await process_frame
	# Ring scan basic motion: central unwrapped monotonic full rotation while
	# outer keeps bounded reciprocal sweep. Paused checks above are exact; now
	# advance a short real simulation.
	paused = false
	var start_rotation: float = float(runtime.turrets[0].rotation)
	var start_phase: float = float(runtime.turrets[0].sweep_phase)
	var outer_center: float = float(runtime.turrets[1].center_angle)
	var outer_seen_min: float = 999.0
	var outer_seen_max: float = -999.0
	for _i in range(120):
		await physics_frame
		var rel: float = angle_difference(outer_center, float(runtime.turrets[1].rotation))
		outer_seen_min = minf(outer_seen_min, rel)
		outer_seen_max = maxf(outer_seen_max, rel)
	var delta_rot: float = float(runtime.turrets[0].rotation) - start_rotation
	var delta_phase: float = float(runtime.turrets[0].sweep_phase) - start_phase
	var expected_delta: float = 2.0 * 0.95
	t.that(absf(delta_rot - expected_delta) <= 0.05, "M1-5 central ring rotation ~2s*0.95 rad/s (actual %.4f)" % delta_rot)
	t.that(absf(delta_phase - expected_delta) <= 0.05, "M1-5 central ring phase advances at 0.95 rad/s")
	t.that(delta_rot > 1.8, "M1-5 central rotation monotonic over 2s")
	t.that(outer_seen_min >= -deg_to_rad(50.01) and outer_seen_max <= deg_to_rad(50.01), "M1-5 outer turret keeps default +/-50 degree sweep")
	# Same-seed phase determinism across fresh matches.
	var first_phase: float = start_phase
	await _fresh_main("CentralCitadel_PhaseRepeat")
	paused = false
	_main.start_formal_match(_config(MAP_ID, "spectate", -1, AI_CONTROLLERS, PERSONALITIES), true)
	paused = true
	await process_frame
	t.that(absf(float(_main.runtime.turrets[0].sweep_phase) - first_phase) <= 0.0001,
		"M1-5 same-seed fresh match reproduces ring scan initial phase")


func _test_initial_save_restore_ring(t: TestAssert) -> void:
	var ok: bool = await _start_central("spectate", -1, AI_CONTROLLERS, PERSONALITIES, true)
	t.that(ok, "M1-5 initial save fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	var owners_before: String = JSON.stringify(field.owners)
	var phase_before: float = float(runtime.turrets[0].sweep_phase)
	var rotation_before: float = float(runtime.turrets[0].rotation)
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-5 initial save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-5 initial save validates: %s" % str(validate.get("_invalid_reason", "")))
	t.eq(str(payload.get("map_id", "")), MAP_ID, "M1-5 save carries central_citadel map id")
	t.eq(str(payload.get("formal_state", {}).get("initial_config", {}).get("map_id", "")), MAP_ID, "M1-5 formal initial config map id")
	t.eq((payload.get("fortress", {}).get("specs", []) as Array).size(), 6, "M1-5 save carries six wall specs")
	t.eq(payload.get("fortress", {}).get("wall_health", []), [3, 3, 3, 3, 3, 3], "M1-5 save carries six wall HP")
	var entities: Array = payload.get("combat_entities", [])
	t.eq(entities.size(), 7, "M1-5 initial save has seven primary entities")
	var entity_ids: Array = []
	for row in entities:
		if row is Dictionary:
			entity_ids.append(int(row.get("entity_id", 0)))
	entity_ids.sort()
	t.eq(entity_ids, [1, 2, 3, 4, 5, 6, 7], "M1-5 initial primary entity IDs 1..7")
	var entity4: Dictionary = {}
	for row in entities:
		if row is Dictionary and int(row.get("entity_id", 0)) == 1:
			entity4 = row
	if not entity4.is_empty():
		t.eq(int(entity4.get("turret_upgrade_level", 0)), 1, "M1-5 save records central internal upgrade_level 1")
	var faction_rows: Array = payload.get("factions", [])
	t.eq(faction_rows.size(), 7, "M1-5 save carries seven faction rows")
	var fire_block: Dictionary = payload.get("fire_system", {})
	var fire_factions: Array = fire_block.get("factions", [])
	if fire_factions.size() == 7:
		t.eq(int((fire_factions[0] as Dictionary).get("inventory", -1)), 256, "M1-5 save keeps central initial fire 256")
	# Tamper checks: damaged permanent wall/moved wall rejected.
	var damaged: Dictionary = payload.duplicate(true)
	damaged["fortress"]["wall_health"][0] = 2
	t.that(str(SaveGameCodec.validate_save_data(damaged).get("_invalid_reason", "")).contains("wall hp"), "M1-5 save rejects damaged permanent central wall")
	var moved: Dictionary = payload.duplicate(true)
	moved["fortress"]["specs"][0]["origin"][0] = int(moved["fortress"]["specs"][0]["origin"][0]) + 1
	t.that(str(SaveGameCodec.validate_save_data(moved).get("_invalid_reason", "")).contains("formal fortress wall position"), "M1-5 save rejects moved central wall")
	# Restore initial state; ring phase/rotation must match saved state, no re-grant.
	paused = false
	_main._continue_saved_game()
	await _wait_restore(true)
	runtime = _main.runtime
	field = runtime.battlefield
	t.eq(str(runtime.map_id), MAP_ID, "M1-5 restore keeps map id")
	t.eq(JSON.stringify(field.owners), owners_before, "M1-5 restore keeps exact owners grid")
	t.eq(int(field.total_cells()), 2340, "M1-5 restore keeps denominator 2340")
	t.eq(field.fortress.wall_count() if field.fortress != null else -1, 6, "M1-5 restore reattaches six walls")
	if field.fortress != null:
		t.eq(field.fortress.export_wall_health(), [3, 3, 3, 3, 3, 3], "M1-5 restore keeps wall health")
		t.that(not field.fortress.is_wall_breakable(1), "M1-5 restore keeps walls permanent")
	var expected_balls: Array = [3, 1, 1, 1, 1, 1, 1]
	var expected_levels: Array = [1, 0, 0, 0, 0, 0, 0]
	for f in range(FC):
		t.eq(runtime.chambers[f].balls.size(), expected_balls[f], "M1-5 restore keeps balls faction %d (no re-grant)" % f)
		t.eq(int(runtime.turrets[f].upgrade_level), expected_levels[f], "M1-5 restore keeps level faction %d" % f)
		t.that(bool(runtime.turrets[f].ring_scan) == (f == 0), "M1-5 restore keeps scan mode faction %d" % f)
	# Restore barrier may release a few ticks before the paused check; phase and
	# rotation must continue monotonically from the saved value, not reset.
	var phase_delta_saved: float = float(runtime.turrets[0].sweep_phase) - phase_before
	t.that(phase_delta_saved >= -0.0001 and phase_delta_saved <= 0.5, "M1-5 restore keeps central ring sweep_phase continuity")
	var rotation_delta_saved: float = angle_difference(rotation_before, float(runtime.turrets[0].rotation))
	t.that(rotation_delta_saved >= -0.001 and rotation_delta_saved <= 0.5, "M1-5 restore keeps central ring rotation continuity")
	t.that(int(runtime.fire_system.inventory[0]) <= 256 and int(runtime.fire_system.inventory[0]) >= 220, "M1-5 restore keeps central fire near saved 256 (no re-grant)")
	t.that(not bool(runtime.map_initial_setup_applied), "M1-5 restore does not re-run initial setup")
	# After restore, ring continues at configured speed (deterministic post-restore behavior).
	paused = false
	var rot0: float = float(runtime.turrets[0].rotation)
	for _i in range(30):
		await physics_frame
	var delta_after: float = float(runtime.turrets[0].rotation) - rot0
	t.that(absf(delta_after - 0.5 * 0.95) <= 0.05, "M1-5 restored central ring continues at 0.95 rad/s")
	SaveFlowController._remove_if_exists(save_path)


func _test_human_command_all_factions(t: TestAssert) -> void:
	for human_f in range(FC):
		await _fresh_main("CentralCitadel_Command_%d" % human_f)
		paused = false
		var controllers: Array = [2, 2, 2, 2, 2, 2, 2]
		controllers[human_f] = 1
		var cfg: Dictionary = _config(MAP_ID, "command", human_f, controllers, PERSONALITIES)
		var ok: bool = _main.start_formal_match(cfg, true)
		t.that(ok, "M1-5 human command faction %d starts" % human_f)
		if not ok:
			continue
		paused = true
		await process_frame
		var runtime = _main.runtime
		t.eq(int(runtime.human_faction), human_f, "M1-5 human faction %d identity" % human_f)
		t.that(not runtime.ai_state.is_ai(human_f), "M1-5 human faction %d is not AI" % human_f)
		var others_ai: bool = true
		for f in range(FC):
			if f != human_f and not runtime.ai_state.is_ai(f):
				others_ai = false
		t.that(others_ai, "M1-5 human faction %d other six are AI" % human_f)
		t.eq(runtime.battlefield.count_cells_by_team(), {0: 416, 1: 322, 2: 320, 3: 320, 4: 322, 5: 320, 6: 320},
			"M1-5 human %d fresh territory exact" % human_f)
		var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
		t.that(panel != null, "M1-5 human %d command panel exists" % human_f)
		if panel != null:
			panel._refresh()
			t.eq((panel.get("_info_labels") as Array).size(), 7, "M1-5 human %d panel seven rows" % human_f)
			var toggle_btn = panel.get("_panel_toggle_button")
			t.that(toggle_btn != null, "M1-6B human %d panel has collapse toggle" % human_f)
			if toggle_btn != null:
				toggle_btn.emit_signal("pressed")
				t.that(bool(panel.is_panel_collapsed()), "M1-6B human %d panel collapses" % human_f)
				t.that(str(toggle_btn.text).contains("展开指挥") and str(toggle_btn.text).contains("生产"),
					"M1-6B human %d collapsed toggle shows expand entry and current mode" % human_f)
				toggle_btn.emit_signal("pressed")
				t.that(not bool(panel.is_panel_collapsed()), "M1-6B human %d panel expands again" % human_f)
		paused = false


func _test_seven_factions_actions_and_14_entity_save(t: TestAssert) -> void:
	var ok: bool = await _start_central("lab", 0, HUMAN_CONTROLLERS, PERSONALITIES, true)
	t.that(ok, "M1-5 seven-faction lab fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	var dev = runtime.development
	# All seven factions build one auxiliary through the normal human action path.
	var aux_ids: Dictionary = {}
	for f in range(FC):
		paused = false
		t.that(_main.set_development_mode(f, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN)),
			"M1-5 faction %d enters construction" % f)
		for _i in range(5):
			dev.construction.claim_multiplier_materials(f)
		var site: Dictionary = _main.query_buildable_site(f)
		t.that(bool(site.get("ok", false)), "M1-5 faction %d has legal auxiliary site" % f)
		var built: bool = false
		if bool(site.get("ok", false)):
			built = _main._try_build_auxiliary(f, site.get("cell", Vector2i(-1, -1)), int(FactionAIState.Controller.HUMAN))
		t.that(built, "M1-5 faction %d builds auxiliary" % f)
		paused = true
		var aux_id: int = int(dev.auxiliary_id(f))
		aux_ids[f] = aux_id
		t.eq(aux_id, 8 + f, "M1-5 faction %d auxiliary entity id %d" % [f, 8 + f])
		var aux = runtime.combat_turrets.get(aux_id, null)
		t.that(aux != null and is_instance_valid(aux) and int(aux.faction_id) == f, "M1-5 faction %d auxiliary entity valid" % f)
		# Upgrade the auxiliary with gathered materials.
		for _i in range(4):
			dev.construction.claim_multiplier_materials(f)
		paused = false
		var upg: Dictionary = _main.upgrade_turret(aux_id, f, int(FactionAIState.Controller.HUMAN))
		t.that(bool(upg.get("ok", false)), "M1-5 faction %d upgrades auxiliary" % f)
		paused = true
		# Local gravity for each faction.
		paused = false
		dev.reserve.commit_divert(f, GameConfig.LOCAL_GRAVITY_RESERVE_COST + 10)
		var center_local: Vector2 = field.to_local(runtime.turrets[f].global_position)
		var gravity: Dictionary = _main.activate_local_gravity(f, center_local, int(FactionAIState.Controller.HUMAN))
		t.that(bool(gravity.get("ok", false)), "M1-5 faction %d activates local gravity" % f)
		# Fire flood for each faction.
		runtime.fire_system.add(f, 100)
		var flood: Dictionary = _main._request_fire_flood(f, int(FactionAIState.Controller.HUMAN))
		t.that(bool(flood.get("ok", false)), "M1-5 faction %d requests fire flood" % f)
		paused = true
	t.eq(runtime.combat_turrets.size(), 14, "M1-5 all seven primaries + seven auxiliaries = 14 entities")
	var all_ids: Array = []
	for id in runtime.combat_turrets.keys():
		all_ids.append(int(id))
	all_ids.sort()
	t.eq(all_ids, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14], "M1-5 entity ids 1..14 exactly once")
	t.eq(runtime.turret_roster.live_ids(0).size(), 2, "M1-5 central faction has two live turrets")
	# Save all 14 entities, validate and restore.
	paused = false
	await _advance_ticks(30)
	paused = true
	var owners_before: Array = []
	for x in range(GRID):
		owners_before.append((field.owners[x] as Array).duplicate())
	var walls_before: Array = field.fortress.export_wall_health() if field.fortress != null else []
	var level_by_id: Dictionary = {}
	for id in runtime.combat_turrets.keys():
		var t_ent = runtime.combat_turrets[id]
		if t_ent != null and is_instance_valid(t_ent):
			level_by_id[int(id)] = int(t_ent.upgrade_level)
	var balls_before: Array = []
	var fire_before: int = int(runtime.fire_system.inventory[0])
	for f in range(FC):
		balls_before.append(runtime.chambers[f].balls.size())
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-5 14-entity developed save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-5 14-entity save validates: %s" % str(validate.get("_invalid_reason", "")))
	var payload_ids: Array = []
	for row in payload.get("combat_entities", []):
		if row is Dictionary:
			payload_ids.append(int(row.get("entity_id", 0)))
	payload_ids.sort()
	t.eq(payload_ids, [1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14], "M1-5 save carries all 14 entity ids")
	var dev_block: Dictionary = payload.get("development_state", {})
	var aux_array: Array = dev_block.get("auxiliary_ids", [])
	t.eq(aux_array, [8, 9, 10, 11, 12, 13, 14], "M1-5 save development auxiliary ids 8..14")
	# Mutate state, restore, verify exact preservation and no re-grant.
	runtime.combat_turrets[8].upgrade_level = 0
	runtime.chambers[0].add_control_ball()
	runtime.fire_system.add(0, 50)
	paused = false
	_main._continue_saved_game()
	await _wait_restore(true)
	runtime = _main.runtime
	field = runtime.battlefield
	var owner_diff: int = 0
	for x in range(GRID):
		for y in range(GRID):
			if int(field.owners[x][y]) != int(owners_before[x][y]):
				owner_diff += 1
	t.that(owner_diff <= 20, "M1-5 14-entity restore keeps owners (tiny post-barrier tick delta allowed, actual %d)" % owner_diff)
	t.eq(int(field.total_cells()), 2340, "M1-5 14-entity restore keeps denominator 2340")
	t.eq(field.fortress.export_wall_health() if field.fortress != null else [], walls_before, "M1-5 14-entity restore keeps wall health")
	t.eq(runtime.combat_turrets.size(), 14, "M1-5 14-entity restore rebuilds 14 entities")
	for id in level_by_id.keys():
		var restored_ent = runtime.combat_turrets.get(id, null)
		t.that(restored_ent != null and is_instance_valid(restored_ent), "M1-5 restore entity %d exists" % int(id))
		if restored_ent != null:
			t.eq(int(restored_ent.upgrade_level), int(level_by_id[id]), "M1-5 restore entity %d upgrade level" % int(id))
	var balls_after: Array = []
	for f in range(FC):
		balls_after.append(runtime.chambers[f].balls.size())
	t.eq(balls_after, balls_before, "M1-5 restore keeps seven chamber ball counts (no re-grant/reset)")
	t.that(bool(runtime.turrets[0].ring_scan), "M1-5 restore keeps central ring scan mode")
	t.that(int(runtime.fire_system.inventory[0]) <= fire_before and int(runtime.fire_system.inventory[0]) >= fire_before - 40,
		"M1-5 restore keeps central fire inventory near saved value (no re-grant)")
	for f in range(FC):
		t.eq(int(runtime.development.auxiliary_id(f)), 8 + f, "M1-5 restore keeps auxiliary id faction %d" % f)
	# Diplomacy: central can propose/ally every outer; outer adjacent pair works;
	# non-adjacent outer pair returns no_border; betray works; final-two dissolves.
	paused = false
	var propose: Dictionary = _main.propose_alliance(0, 3, int(FactionAIState.Controller.HUMAN))
	t.that(bool(propose.get("ok", false)) and bool(propose.get("pending", false)), "M1-5 central human proposal to outer3 creates pending")
	var accept: Dictionary = _main.respond_alliance(0, 3, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(accept.get("ok", false)), "M1-5 outer3 human accepts alliance with central")
	t.that(runtime.diplomacy.are_allies(0, 3), "M1-5 central and outer3 are allies")
	var no_border: Dictionary = _main.propose_alliance(1, 4, int(FactionAIState.Controller.HUMAN))
	t.that(not bool(no_border.get("ok", true)) and str(no_border.get("reason", "")) == "no_border", "M1-5 non-adjacent outer1/outer4 proposal rejected no_border")
	var outer_ok: Dictionary = _main.propose_alliance(1, 2, int(FactionAIState.Controller.HUMAN))
	t.that(bool(outer_ok.get("ok", false)), "M1-5 adjacent outer1/outer2 can propose")
	var outer_accept: Dictionary = _main.respond_alliance(1, 2, true, int(FactionAIState.Controller.HUMAN))
	t.that(bool(outer_accept.get("ok", false)), "M1-5 adjacent outer1/outer2 alliance accepted")
	var betray: Dictionary = _main.betray_alliance(0, int(FactionAIState.Controller.HUMAN))
	t.that(bool(betray.get("ok", false)), "M1-5 central can betray alliance")
	t.that(not runtime.diplomacy.are_allies(0, 3), "M1-5 betrayal dissolves alliance")
	# Final-two dissolution: free outer1 from its 1-2 alliance first, create 0-1
	# alliance, eliminate 2..6, then tick diplomacy.
	var free_outer: Dictionary = _main.betray_alliance(1, int(FactionAIState.Controller.HUMAN))
	t.that(bool(free_outer.get("ok", false)), "M1-5 outer1 can betray outer2 to free alliance slot")
	var p2: Dictionary = _main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
	if bool(p2.get("ok", false)) and bool(p2.get("pending", false)):
		_main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	if not runtime.diplomacy.are_allies(0, 1):
		_main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN))
		_main.respond_alliance(0, 1, true, int(FactionAIState.Controller.HUMAN))
	t.that(runtime.diplomacy.are_allies(0, 1), "M1-5 final-two fixture has 0-1 alliance")
	for f in [2, 3, 4, 5, 6]:
		for entity_id in runtime.turret_roster.live_ids(f):
			var turrent = runtime.turret_roster.entity(entity_id)
			if turrent != null and is_instance_valid(turrent):
				turrent.take_damage(99999)
	_main._tick_diplomacy()
	t.that(not runtime.diplomacy.are_allies(0, 1), "M1-5 final two survivors force-dissolve alliance")
	t.that(not bool(_main.propose_alliance(0, 1, int(FactionAIState.Controller.HUMAN)).get("ok", true)),
		"M1-5 final two cannot form a new alliance")
	SaveFlowController._remove_if_exists(save_path)


func _test_switch_restart_and_final_two(t: TestAssert) -> void:
	# Map switch central -> classic -> central fresh; restart central fresh.
	await _fresh_main("CentralCitadel_SwitchClassic")
	paused = false
	var classic_ok: bool = _main.start_formal_match(_config(MapRules.CLASSIC_PLAINS, "spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3]), false)
	t.that(classic_ok, "M1-5 switch starts classic plains")
	paused = true
	await process_frame
	var crt = _main.runtime
	t.eq(str(crt.map_id), MapRules.CLASSIC_PLAINS, "M1-5 switch classic map id")
	t.eq(crt.battlefield.count_cells_by_team(), {0: 900, 1: 900, 2: 900, 3: 900}, "M1-5 switch classic 60x60 territory 900 each")
	t.that(crt.battlefield.fortress == null, "M1-5 switch classic no walls")
	for f in range(4):
		t.eq(crt.chambers[f].balls.size(), 1, "M1-5 switch classic faction %d one ball" % f)
		t.eq(int(crt.turrets[f].upgrade_level), 0, "M1-5 switch classic faction %d level 0" % f)
		t.that(not bool(crt.turrets[f].ring_scan), "M1-5 switch classic faction %d no ring scan residue" % f)
	t.eq(int(crt.fire_system.inventory[0]), 32, "M1-5 switch classic fire inventory equals M1-6C symmetric 32 (no central residue)")
	await _fresh_main("CentralCitadel_SwitchBack")
	paused = false
	var back_ok: bool = _main.start_formal_match(_config(MAP_ID, "spectate", -1, AI_CONTROLLERS, PERSONALITIES), true)
	t.that(back_ok, "M1-5 switch back starts central_citadel")
	paused = true
	await process_frame
	var frt = _main.runtime
	t.eq(frt.battlefield.count_cells_by_team(), {0: 416, 1: 322, 2: 320, 3: 320, 4: 322, 5: 320, 6: 320}, "M1-5 switch back fresh territory")
	t.eq(frt.chambers[0].balls.size(), 3, "M1-5 switch back central 3 balls")
	t.eq(int(frt.turrets[0].upgrade_level), 1, "M1-5 switch back central level II")
	t.eq(int(frt.fire_system.inventory[0]), 256, "M1-5 switch back central fire 256")
	t.that(bool(frt.turrets[0].ring_scan), "M1-5 switch back central ring scan")
	t.eq(frt.battlefield.fortress.export_wall_health() if frt.battlefield.fortress != null else [], [3, 3, 3, 3, 3, 3], "M1-5 switch back walls fresh")
	paused = false
	await _advance_ticks(20)
	var restarted: bool = _main.restart_formal_match()
	t.that(restarted, "M1-5 restart_formal_match succeeds")
	paused = true
	await process_frame
	var rrt = _main.runtime
	t.eq(rrt.chambers[0].balls.size(), 3, "M1-5 restart central still exactly 3 balls")
	t.eq(rrt.chambers[1].balls.size(), 1, "M1-5 restart outer still exactly 1 ball")
	t.eq(int(rrt.turrets[0].upgrade_level), 1, "M1-5 restart central still level II")
	t.eq(int(rrt.fire_system.inventory[0]), 256, "M1-5 restart central still exactly 256 fire")
	t.eq(int(rrt.fire_system.accepted_total[0]), 0, "M1-5 restart central fire not production stats")
	t.that(bool(rrt.turrets[0].ring_scan), "M1-5 restart central ring scan")
	t.eq(rrt.battlefield.count_cells_by_team(), {0: 416, 1: 322, 2: 320, 3: 320, 4: 322, 5: 320, 6: 320}, "M1-5 restart territory exact")
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))


func _test_wall_layer_and_sentinel(t: TestAssert) -> void:
	var ok: bool = await _start_central("lab", 0, HUMAN_CONTROLLERS, PERSONALITIES, true)
	t.that(ok, "M1-5 wall layer fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	var terrain = field.fortress
	var wall_cell := Vector2i(37, 29)
	t.eq(int(field.owners[wall_cell.x][wall_cell.y]), 0, "M1-5 east wall cell starts central-owned")
	var hp_before: Array = terrain.export_wall_health()
	var blocked_before: int = terrain.blocked_cells().size()
	var total_before: int = int(field.total_cells())
	# Lucky blast from outer1 can capture a central wall cell without touching walls.
	var candidates: Array = _main._lucky_blast_candidates(1)
	t.that(candidates.has(wall_cell), "M1-5 lucky blast candidate scan sees central wall cell")
	var changed: int = int(_main._apply_lucky_blast(wall_cell, 0, 1))
	t.eq(changed, 1, "M1-5 lucky blast captures central wall cell as territory")
	t.eq(int(field.owners[wall_cell.x][wall_cell.y]), 1, "M1-5 wall-cell owner changes to outer1")
	t.eq(terrain.export_wall_health(), hp_before, "M1-5 wall capture leaves HP unchanged")
	t.eq(terrain.blocked_cells().size(), blocked_before, "M1-5 wall capture leaves blocked cells unchanged")
	t.eq(int(field.total_cells()), total_before, "M1-5 wall capture leaves denominator 2340")
	var transfer: int = field.transfer_cells([wall_cell], 1, 2)
	t.eq(transfer, 1, "M1-5 territory transfer can move central wall-cell ownership")
	t.eq(terrain.blocked_cells().size(), blocked_before, "M1-5 wall transfer leaves active walls unchanged")
	t.eq(terrain.export_wall_health(), hp_before, "M1-5 wall transfer leaves wall HP unchanged")
	# Real polygon boundary/wall reflection: own central bullet fired east from
	# just west of the east wall reflects off the wall.
	var wall_rect: Rect2 = terrain.wall_rect(1)
	var start := Vector2(wall_rect.position.x - 1.0, wall_rect.position.y + wall_rect.size.y * 0.5)
	var bullet = runtime.bullet_pool.spawn_bullet(0, field.to_global(start), Vector2.RIGHT, field, rt_turrets(runtime), 1)
	if bullet != null:
		bullet.spawn_frame = -1
		bullet.step_tick(1.0 / 60.0)
		t.that(bool(bullet.is_active) and float(bullet.direction.x) < 0.0, "M1-5 shell reflects off central permanent wall")
		bullet.is_active = false
	# Elimination leaves walls/denominator unchanged.
	var hp_before_elim: Array = terrain.export_wall_health()
	var blocked_before_elim: int = terrain.blocked_cells().size()
	for entity_id in runtime.turret_roster.live_ids(6):
		var turret = runtime.turret_roster.entity(entity_id)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)
	t.eq(terrain.export_wall_health(), hp_before_elim, "M1-5 outer elimination leaves central walls unchanged")
	t.eq(terrain.blocked_cells().size(), blocked_before_elim, "M1-5 outer elimination leaves active walls unchanged")
	t.eq(int(field.total_cells()), total_before, "M1-5 outer elimination keeps denominator 2340")
	# Neutral sentinel 8 is a different namespace from auxiliary entity IDs 8..14:
	# saves of the map disallow neutral owner 8/aux aliasing, while aux ids 8..14 validate.
	t.eq(MapDefinition.neutral_owner_for_faction_count(7), 8, "M1-5 neutral sentinel remains 8")
	t.eq(int((MapRules.validate_initial_conditions(MAP_ID, GRID).get("faction_setup", []) as Array).size()), 7, "M1-5 setup has seven factions while aux ids reach 14")
	t.that(MapRules.auxiliary_max_id(MAP_ID) == 14 and TurretRoster.MAX_ENTITY_ID >= 14, "M1-5 entity id space reaches 14 independent of neutral sentinel 8")


func rt_turrets(runtime) -> Dictionary:
	return runtime.combat_turrets
