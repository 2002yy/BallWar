extends SceneTree

# M1-4 four nations asymmetric map:
# - T0 map-defined initial conditions: territory regions, continuous turret
#   spawns/aim, control-ball counts, per-entity upgrade levels, initial
#   resources, wall layout (generic helpers, no fake purchase/build/production)
# - T1 candidate B layout, candidates attributes, preview/setup panel names
# - T2/T3 initial setup once, save/restore without re-grant, restart/map switch
#   residue, four-human-faction construction/gravity/diplomacy/flood/upgrade,
#   classic/hex/oct/crossroads regression, wall independence and tamper checks

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const SEED: int = 20404
const SLOT: int = 5
const MAP_ID: String = MapRules.FOUR_NATIONS
const GRID: int = 40

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[FourNationsTest] initial conditions, map B, walls, save/restore, human actions, regression")
	_test_definition_and_geometry(t)
	await _test_entry_initial_state_and_ui(t)
	await _test_save_restore_initial_and_once(t)
	await _test_human_actions_all_factions(t)
	await _test_restart_switch_and_developed_restore(t)
	await _test_wall_layer_and_t0_helpers(t)
	await _dispose_async(_main)
	_main = null
	t.report("FourNationsTest")
	quit(0 if t.failures.is_empty() else 1)


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.06).timeout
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


func _start_four(play_mode: String, human_faction: int, controllers: Array, personalities: Array, experimental: bool = true, pause_after: bool = false) -> bool:
	await _fresh_main("FourNations_Main")
	paused = false
	var ok: bool = _main.start_formal_match(_config(MAP_ID, play_mode, human_faction, controllers, personalities), experimental)
	if ok and pause_after:
		paused = true
	await process_frame
	if ok and _main.runtime.ai_state != null:
		_main.enable_war_review()
	return ok


func _wait_restore(pause_after: bool = true) -> void:
	var guard: int = 0
	while guard < 1200:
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


func _copy_owners(field) -> Array:
	var out: Array = []
	for x in range(field.grid_size):
		out.append((field.owners[x] as Array).duplicate())
	return out


func _test_definition_and_geometry(t: TestAssert) -> void:
	t.that(MapRules.is_known(MAP_ID), "M1-4 four_nations is a known map id")
	t.eq(MapRules.faction_count(MAP_ID), 4, "M1-4 four_nations declares four factions")
	t.eq(MapRules.default_grid_size(MAP_ID), GRID, "M1-4 default grid is 40x40")
	t.eq(MapRules.allowed_grid_sizes(MAP_ID), [GRID], "M1-4 only 40x40 is allowed")
	t.eq(MapRules.fortress_layout(MAP_ID), "four_nations", "M1-4 wall layout identity")
	t.eq(MapRules.design_id(MAP_ID), MapDefinition.FOUR_NATIONS_DESIGN_ID, "M1-4 design id preserved")
	t.eq(MapRules.is_experimental_available(MAP_ID), true, "M1-4 exposes experimental availability")
	t.that(MapRules.is_playable_available(MAP_ID), "M1-4 is playable through formal or experimental gate")
	t.that(not MapRules.has_initial_territory_regions(MapRules.CLASSIC_PLAINS), "classic keeps historical quadrant territory")
	var check: Dictionary = MapRules.validate_initial_conditions(MAP_ID, GRID)
	t.that(bool(check.get("ok", false)), "M1-4 initial conditions validate: %s" % str(check.get("error", "")))
	t.eq(check.get("counts", []), [336, 380, 504, 380], "M1-4 region counts 336/380/504/380 sum 1600")
	t.eq((check.get("territory_regions", []) as Array).size(), 4, "M1-4 declares four region entries")
	var spawns: Array = MapRules.turret_spawns(MAP_ID)
	var expected_cells: Array = [Vector2(5.5, 5.5), Vector2(32.5, 5.5), Vector2(33.5, 33.5), Vector2(6.5, 33.5)]
	t.eq(spawns.size(), 4, "M1-4 declares four turret spawns")
	if spawns.size() == 4:
		for f in range(4):
			t.eq(int(spawns[f].get("faction", -1)), f, "M1-4 spawn faction order %d" % f)
			t.eq(spawns[f].get("cell", Vector2.ZERO), expected_cells[f], "M1-4 continuous turret cell %d = %s" % [f, str(expected_cells[f])])
			t.eq(str(spawns[f].get("aim", "")), "center", "M1-4 spawn %d aims at centre" % f)
	# Candidate B exact partition: build owners and check every cell for gaps/overlap.
	var fill: Dictionary = MapDefinition.fill_region_owners(MapRules.initial_territory_regions(MAP_ID), GRID, 4)
	t.that(bool(fill.get("ok", false)), "M1-4 candidate B fills the 40x40 grid")
	if bool(fill.get("ok", false)):
		var owners: Array = fill.get("owners", [])
		var mask: Array = []
		var counts: Array[int] = [0, 0, 0, 0]
		for x in range(GRID):
			var col: Array[bool] = []
			for y in range(GRID):
				col.append(true)
				var o: int = int(owners[x][y])
				counts[o] += 1
			mask.append(col)
		t.eq(counts, [336, 380, 504, 380], "M1-4 all 1600 cells assigned without gap/overlap")
		for f in range(4):
			t.that(MapDefinition.faction_connected(owners, mask, GRID, f), "M1-4 faction %d territory is 4-connected" % f)
		# Exact B coordinate membership on decisive cells.
		t.eq(int(owners[0][0]), 0, "M1-4 fortress owns (0,0)")
		t.eq(int(owners[15][20]), 0, "M1-4 fortress owns (15,20)")
		t.eq(int(owners[16][0]), 1, "M1-4 industry owns (16,0)")
		t.eq(int(owners[35][18]), 1, "M1-4 industry owns (35,18)")
		t.eq(int(owners[36][18]), 2, "M1-4 expansion owns north-east corridor (36,18)")
		t.eq(int(owners[16][19]), 2, "M1-4 expansion owns connector (16,19)")
		t.eq(int(owners[39][20]), 2, "M1-4 expansion owns connector (39,20)")
		t.eq(int(owners[20][21]), 2, "M1-4 expansion owns south body (20,21)")
		t.eq(int(owners[0][21]), 3, "M1-4 military owns (0,21)")
		t.eq(int(owners[19][39]), 3, "M1-4 military owns (19,39)")
		t.eq(int(owners[19][20]), 2, "M1-4 connector/fortress boundary (19,20) is expansion")
		t.eq(int(owners[20][18]), 1, "M1-4 industry south boundary (20,18) is industry")
		t.eq(int(owners[20][19]), 2, "M1-4 connector (20,19) is expansion")
		# Adjacency edge lengths from candidate B.
		var edges: Dictionary = MapDefinition.region_adjacency_edges(owners, GRID, 4)
		t.eq(int(edges.get("0-1", -1)), 19, "M1-4 fortress-industry border 19 edges")
		t.eq(int(edges.get("0-2", -1)), 2, "M1-4 fortress-expansion border 2 edges")
		t.eq(int(edges.get("0-3", -1)), 16, "M1-4 fortress-military border 16 edges")
		t.eq(int(edges.get("1-2", -1)), 39, "M1-4 industry-expansion border 39 edges")
		t.eq(int(edges.get("2-3", -1)), 23, "M1-4 expansion-military border 23 edges")
		t.that(not edges.has("1-3"), "M1-4 industry and military do not share an initial border")
		var neighbours: Dictionary = {0: [], 1: [], 2: [], 3: []}
		for key in edges.keys():
			var parts: PackedStringArray = str(key).split("-")
			var a: int = int(parts[0])
			var b: int = int(parts[1])
			neighbours[a].append(b)
			neighbours[b].append(a)
		t.eq((neighbours[0] as Array).size(), 3, "M1-4 fortress initially neighbours three factions")
		t.eq((neighbours[1] as Array).size(), 2, "M1-4 industry initially neighbours two factions")
		t.eq((neighbours[2] as Array).size(), 3, "M1-4 expansion initially neighbours three factions")
		t.eq((neighbours[3] as Array).size(), 2, "M1-4 military initially neighbours two factions")
	# Internal A reference remains only geometry data, never a map id.
	var alt_a: Dictionary = MapDefinition.fill_region_owners(MapDefinition.four_nations_alt_a_regions(), GRID, 4)
	t.that(bool(alt_a.get("ok", false)), "M1-4 internal A reference still partitions 1600 cells")
	if bool(alt_a.get("ok", false)):
		var edges_a: Dictionary = MapDefinition.region_adjacency_edges(alt_a.get("owners", []), GRID, 4)
		t.that(not edges_a.has("0-1"), "M1-4 internal A has no fortress-industry border")
		t.eq(edges_a.size(), 4, "M1-4 internal A has four neighbouring pairs vs B five")
	t.that(not MapRules.is_known("four_nations_alt_a"), "M1-4 internal A is not a registered/formal map")
	# Fill validation rejects overlap/gap/out-of-bounds/unknown faction.
	var overlap: Array = [{"faction": 0, "rects": [[0, 0, 20, 20]]}, {"faction": 1, "rects": [[10, 10, 20, 20]]}]
	t.that(not bool(MapDefinition.fill_region_owners(overlap, 40, 2).get("ok", true)), "region fill rejects overlap")
	var gap: Array = [{"faction": 0, "rects": [[0, 0, 20, 20]]}, {"faction": 1, "rects": [[21, 0, 19, 20]]}]
	t.that(not bool(MapDefinition.fill_region_owners(gap, 40, 2).get("ok", true)), "region fill rejects uncovered cells")
	var oob: Array = [{"faction": 0, "rects": [[0, 0, 41, 40]]}, {"faction": 1, "rects": [[0, 0, 1, 1]]}]
	t.that(not bool(MapDefinition.fill_region_owners(oob, 40, 2).get("ok", true)), "region fill rejects out-of-bounds rect")
	var bad_faction: Array = [{"faction": 0, "rects": [[0, 0, 20, 40]]}, {"faction": 2, "rects": [[20, 0, 20, 40]]}]
	t.that(not bool(MapDefinition.fill_region_owners(bad_faction, 40, 2).get("ok", true)), "region fill rejects unknown faction id")
	# Walls: exact two permanent 7x2/2x7 groups, 28 cells, all inside fortress.
	var specs: Array = MapRules.wall_specs(MAP_ID, GRID)
	t.eq(specs.size(), 2, "M1-4 fortress has two wall groups")
	if specs.size() == 2:
		t.eq(specs[0].get("origin", Vector2i.ZERO), Vector2i(12, 3), "M1-4 east wall origin (12,3)")
		t.eq(specs[0].get("size", Vector2i.ZERO), Vector2i(2, 7), "M1-4 east wall size 2x7")
		t.eq(bool(specs[0].get("breakable", true)), false, "M1-4 east wall is permanent")
		t.eq(specs[1].get("origin", Vector2i.ZERO), Vector2i(3, 16), "M1-4 south wall origin (3,16)")
		t.eq(specs[1].get("size", Vector2i.ZERO), Vector2i(7, 2), "M1-4 south wall size 7x2")
		t.eq(bool(specs[1].get("breakable", true)), false, "M1-4 south wall is permanent")
	t.eq(FortressLayouts.specs("four_nations", 30).size(), 0, "M1-4 layout refuses unsupported grid 30")
	var terrain := FortressTerrain.new(GRID, 13, false, [], specs, "")
	t.that(terrain.is_valid_layout(), "M1-4 wall terrain valid")
	t.eq(terrain.blocked_cells().size(), 28, "M1-4 wall cells total 28 (14 + 14, no overlap)")
	t.that(not terrain.is_wall_breakable(1) and not terrain.is_wall_breakable(2), "M1-4 walls cannot be damaged/broken")
	var owners_b: Array = fill.get("owners", [])
	var walls_in_fortress: bool = owners_b.size() == GRID
	if walls_in_fortress:
		for cell in terrain.blocked_cells():
			if int(owners_b[cell.x][cell.y]) != 0:
				walls_in_fortress = false
				break
	t.that(walls_in_fortress, "M1-4 all wall cells lie inside fortress territory")
	var spawn_clear: bool = true
	for entry in spawns:
		var p_cell: Vector2 = entry.get("cell", Vector2.ZERO)
		if not terrain.has_turret_clearance(p_cell * 13.0, GameConfig.TURRET_RADIUS):
			spawn_clear = false
	t.that(spawn_clear, "M1-4 all turret spawns keep radius clearance from walls")
	# Central firing lane from fortress turret to map centre is clear.
	var fort_start := Vector2(5.5, 5.5) * 13.0
	var to_center: Vector2 = Vector2(260.0, 260.0) - fort_start
	var center_contact: Dictionary = terrain.first_contact(fort_start, to_center)
	t.that(bool(center_contact.get("ok", false)) and int(center_contact.get("wall_id", 0)) == 0,
		"M1-4 fortress direct centre firing lane is not blocked by its own walls")
	# Candidate attributes.
	var setup: Array = MapRules.faction_setup(MAP_ID)
	t.eq(setup.size(), 4, "M1-4 faction setup has four entries")
	if setup.size() == 4:
		var expected_balls: Array = [1, 2, 1, 1]
		var expected_levels: Array = [1, 1, 1, 2]
		var expected_names: Array = ["要塞", "工业", "扩张", "军事"]
		var expected_arch: Array = ["fortress", "industry", "expansion", "military"]
		for f in range(4):
			t.eq(int(setup[f].get("faction", -1)), f, "M1-4 setup faction %d" % f)
			t.eq(int(setup[f].get("initial_control_balls", 0)), expected_balls[f], "M1-4 faction %d control balls %d" % [f, expected_balls[f]])
			t.eq(int(setup[f].get("turret_level", 0)), expected_levels[f], "M1-4 faction %d turret UI level %d" % [f, expected_levels[f]])
			t.eq(str(setup[f].get("display", "")), expected_names[f], "M1-4 faction %d display name" % f)
			t.eq(str(setup[f].get("archetype", "")), expected_arch[f], "M1-4 faction %d archetype" % f)
			var res: Dictionary = setup[f].get("extra_resources", {})
			t.eq(int(res.get("reserve", -1)), 0, "M1-4 faction %d initial reserve 0" % f)
			t.eq(int(res.get("materials", -1)), 0, "M1-4 faction %d initial materials 0" % f)
			var expected_fire: int = 200 if f == 3 else 0
			t.eq(int(res.get("fire_inventory", -1)), expected_fire, "M1-4 faction %d initial fire inventory %d" % [f, expected_fire])
	# Candidate design profile consistency (initial cells / balls / levels).
	var design: Dictionary = MapDefinition.four_nations_candidate_design()
	var profiles: Array = design.get("profiles", [])
	if profiles.size() == 4 and setup.size() == 4:
		for f in range(4):
			t.eq(int(profiles[f].get("initial_cells", 0)), int(check.get("counts", [])[f]), "M1-4 profile cells match region count fraction %d" % f)
			t.eq(int(profiles[f].get("initial_control_balls", 0)), int(setup[f].get("initial_control_balls", -1)), "M1-4 profile balls match setup faction %d" % f)
			t.eq(int(profiles[f].get("turret_level", 0)), int(setup[f].get("turret_level", -1)), "M1-4 profile level match setup faction %d" % f)
		t.eq(int(profiles[0].get("defense_wall_groups", 0)) * 14, terrain.blocked_cells().size(), "M1-4 fortress two wall groups equal 28 wall cells")


func _test_entry_initial_state_and_ui(t: TestAssert) -> void:
	var formal_now: bool = MapRules.is_formal_available(MAP_ID)
	t.eq(formal_now, true, "M1-4 four_nations is open as a formal map after acceptance")
	var formal_ids: Array[String] = MapRules.formal_map_ids()
	t.eq(formal_ids.size(), 8, "M1-4 formal map list has eight maps after M1-5")
	t.that(formal_ids.has(MAP_ID), "M1-4 four_nations appears in formal map list")
	# Normal formal entry (experimental flag false) and experimental-path start.
	var controllers: Array = [2, 2, 2, 2]
	var personalities: Array = [0, 1, 2, 3]
	await _fresh_main("FourNations_NormalEntry")
	var normal_ok: bool = _main.start_formal_match(_config(MAP_ID, "spectate", -1, controllers, personalities), false)
	t.that(normal_ok, "M1-4 normal formal entry starts four_nations")
	paused = true
	await process_frame
	var runtime = _main.runtime
	var field = runtime.battlefield
	t.eq(str(runtime.map_id), MAP_ID, "M1-4 runtime map id")
	t.eq(int(runtime.faction_count), 4, "M1-4 runtime has four factions")
	t.eq(int(field.grid_size), GRID, "M1-4 battlefield grid 40")
	t.eq(int(field.total_cells()), 1600, "M1-4 effective territory denominator fixed 1600")
	t.eq(field.count_cells_by_team(), {0: 336, 1: 380, 2: 504, 3: 380}, "M1-4 initial territory exact 336/380/504/380")
	t.eq(int(field.count_neutral_cells()), 0, "M1-4 has no initial neutral cells")
	t.that(not runtime.map_allows_neutral, "M1-4 disallows neutral territory")
	# Turret positions and centre-facing aim.
	var cell_size: float = float(field.cell_size)
	var board_center := Vector2(260.0, 260.0)
	var expected_spawn: Array = [Vector2(5.5, 5.5), Vector2(32.5, 5.5), Vector2(33.5, 33.5), Vector2(6.5, 33.5)]
	for f in range(4):
		var turret = runtime.turrets[f]
		var local_pos: Vector2 = field.to_local(turret.global_position)
		t.that(local_pos.distance_to(expected_spawn[f] * cell_size) <= 0.01, "M1-4 turret %d at continuous spawn %s" % [f, str(expected_spawn[f])])
		var spawn_cell: Vector2i = field.world_to_cell(turret.global_position)
		t.eq(field.owner_at(spawn_cell), f, "M1-4 turret %d stands in its own territory" % f)
		t.that(bool(turret.aim_at_center), "M1-4 turret %d uses map-defined centre aim" % f)
		var expected_angle: float = (board_center - local_pos).angle()
		t.that(absf(angle_difference(float(turret.center_angle), expected_angle)) <= 0.0001,
			"M1-4 turret %d centre_angle matches direction to battlefield centre" % f)
	# Initial attributes and resources.
	var expected_balls: Array = [1, 2, 1, 1]
	var expected_levels: Array = [0, 0, 0, 1]
	for f in range(4):
		t.eq(runtime.chambers[f].balls.size(), expected_balls[f], "M1-4 chamber %d starts with %d control balls" % [f, expected_balls[f]])
		t.eq(int(runtime.turrets[f].upgrade_level), expected_levels[f], "M1-4 turret %d internal upgrade_level %d" % [f, expected_levels[f]])
		t.eq(int(runtime.combat_turrets[f + 1].upgrade_level), expected_levels[f], "M1-4 combat entity %d upgrade_level %d" % [f + 1, expected_levels[f]])
		t.eq(runtime.development.reserve_balance(f), 0, "M1-4 faction %d reserve starts 0" % f)
		t.eq(runtime.development.material_balance(f), 0, "M1-4 faction %d materials start 0" % f)
		var expected_fire: int = 200 if f == 3 else 0
		t.eq(int(runtime.fire_system.inventory[f]), expected_fire, "M1-4 faction %d fire inventory starts %d" % [f, expected_fire])
		t.eq(int(runtime.fire_system.accepted_total[f]), 0, "M1-4 faction %d initial fire inventory is not counted as production" % f)
		t.eq(int(runtime.fire_system.conservation_gap(f)), 0, "M1-4 faction %d conservation gap 0 after initial inventory" % f)
		t.eq(int(runtime.development.auxiliary_id(f)), 0, "M1-4 faction %d starts without auxiliary" % f)
	t.that(bool(runtime.map_initial_setup_applied), "M1-4 map initial setup applied flag true")
	# Second direct call must not grant anything again.
	var balls_snapshot: Array = [runtime.chambers[0].balls.size(), runtime.chambers[1].balls.size(), runtime.chambers[2].balls.size(), runtime.chambers[3].balls.size()]
	var fire_snapshot: int = int(runtime.fire_system.inventory[3])
	t.that(_main._apply_map_initial_setup(), "M1-4 repeated initial setup call is guarded no-op")
	t.eq([runtime.chambers[0].balls.size(), runtime.chambers[1].balls.size(), runtime.chambers[2].balls.size(), runtime.chambers[3].balls.size()], balls_snapshot,
		"M1-4 repeated initial setup does not add control balls")
	t.eq(int(runtime.fire_system.inventory[3]), fire_snapshot, "M1-4 repeated initial setup does not add fire inventory")
	# Walls attached as canonical independent layer.
	var terrain = field.fortress
	t.that(terrain != null and terrain.is_valid_layout(), "M1-4 fortress walls attach")
	if terrain != null:
		t.eq(terrain.wall_count(), 2, "M1-4 two wall groups attached")
		t.eq(terrain.blocked_cells().size(), 28, "M1-4 28 active wall cells")
		t.eq(terrain.export_wall_health(), [3, 3], "M1-4 permanent walls stored at HP 3")
		t.that(not terrain.is_wall_breakable(1) and not terrain.is_wall_breakable(2), "M1-4 both walls permanent")
	t.eq(runtime.turrets.size(), 4, "M1-4 four primary turrets")
	t.eq(runtime.chambers.size(), 4, "M1-4 four control chambers")
	t.that(runtime.diplomacy != null and runtime.local_gravity != null, "M1-4 reuses diplomacy and local gravity layers")
	t.eq(int(runtime.fire_system.inventory.size()), 4, "M1-4 reuses four-faction fire system")
	# HUD names and leader label.
	_main._on_scores_changed(field.count_cells_by_team())
	var name_labels: Dictionary = _main._ui_runtime_ref("top_bar_name_labels", {})
	var expected_names: Array = ["要塞", "工业", "扩张", "军事"]
	for f in range(4):
		var label = name_labels.get(f, null)
		t.that(label != null and str(label.text) == expected_names[f], "M1-4 HUD top bar %d shows country name %s" % [f, expected_names[f]])
	var leader_label = _main._hud_ref("leader_label", null)
	t.that(leader_label != null and str(leader_label.text).contains("扩张"), "M1-4 HUD leader label uses expansion country name")
	var subtitle: String = _main._formal_banner_subtitle(_config(MAP_ID, "command", 0, [1, 2, 2, 2], personalities))
	t.that(subtitle.contains("要塞"), "M1-4 command subtitle uses country name")
	var formal_panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	t.that(formal_panel != null, "M1-4 formal panel exists for country names")
	if formal_panel != null:
		formal_panel._refresh()
		t.that(formal_panel._diplomacy_target != null and str(formal_panel._diplomacy_target.get_item_text(0)).contains("要塞"),
			"M1-4 panel diplomacy target uses country name")
	# War review meta/labels.
	t.that(_main.runtime.war_review != null, "M1-4 war review recorder available")
	_main._war_review_summary(0)
	var opened: bool = _main.open_war_review()
	await process_frame
	t.that(opened and _main._war_review_page != null, "M1-4 war review opens")
	if _main._war_review_page != null:
		t.eq(_main._war_review_page._faction_label(0), "要塞", "M1-4 war review faction label 0 uses country name")
		t.eq(_main._war_review_page._faction_label(3), "军事", "M1-4 war review faction label 3 uses country name")
		_main.close_war_review()
	# Setup panel and preview.
	_main._show_formal_setup()
	await process_frame
	var setup_panel = _main._formal_setup_panel
	t.that(setup_panel != null, "M1-4 setup panel opens")
	if setup_panel != null:
		t.eq(setup_panel._map_option.item_count, 8, "M1-4 setup lists eight formal maps")
		var four_index: int = setup_panel._map_ids.find(MAP_ID)
		t.that(four_index >= 0, "M1-4 setup includes four_nations")
		if four_index >= 0:
			setup_panel._map_option.select(four_index)
			setup_panel._on_map_selected(four_index)
			await process_frame
			t.eq(setup_panel._faction_option.item_count, 4, "M1-4 setup offers four command factions")
			t.eq(setup_panel._controller_options.size(), 4, "M1-4 setup lab rows show four factions")
			t.eq(setup_panel._grid_option.get_selected_id(), 40, "M1-4 setup defaults to 40x40")
			t.eq(setup_panel._grid_option.item_count, 1, "M1-4 setup offers only 40x40")
			t.that(str(setup_panel._faction_option.get_item_text(0)).contains("要塞"), "M1-4 setup faction option 0 shows fortress name")
			t.that(str(setup_panel._faction_option.get_item_text(3)).contains("军事"), "M1-4 setup faction option 3 shows military name")
			t.eq(setup_panel._map_preview.map_id, MAP_ID, "M1-4 setup preview map id")
			t.eq(setup_panel._map_preview.grid_size, 40, "M1-4 setup preview uses 40 grid")
			var rules_text: String = str(setup_panel._map_rules_label.text)
			t.that(rules_text.contains("要塞") and rules_text.contains("工业") and rules_text.contains("扩张") and rules_text.contains("军事"),
				"M1-4 setup panel explains all four countries' advantages")
			t.that(rules_text.contains("336") and rules_text.contains("504") and rules_text.contains("200"),
				"M1-4 setup panel lists territory and initial fire candidate")
	_main._close_formal_setup()
	await process_frame
	# Experimental flag path also still accepted when flag is true/false as gate allows.
	await _fresh_main("FourNations_ExperimentalEntry")
	var exp_ok: bool = _main.start_formal_match(_config(MAP_ID, "spectate", -1, controllers, personalities), true)
	t.that(exp_ok, "M1-4 experimental-flag entry starts when playable")
	paused = true
	await process_frame


func _test_save_restore_initial_and_once(t: TestAssert) -> void:
	var controllers: Array = [2, 2, 2, 2]
	var personalities: Array = [0, 1, 2, 3]
	var ok: bool = await _start_four("spectate", -1, controllers, personalities, true, true)
	t.that(ok, "M1-4 initial save fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	var owners_before: String = JSON.stringify(field.owners)
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-4 initial save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-4 initial save validates: %s" % str(validate.get("_invalid_reason", "")))
	t.eq(str(payload.get("map_id", "")), MAP_ID, "M1-4 save carries map id")
	var fortress_block: Dictionary = payload.get("fortress", {})
	t.eq((fortress_block.get("specs", []) as Array).size(), 2, "M1-4 save carries two wall specs")
	t.eq(fortress_block.get("wall_health", []), [3, 3], "M1-4 save carries wall health")
	var entities: Array = payload.get("combat_entities", [])
	var entity_by_id: Dictionary = {}
	for row in entities:
		if row is Dictionary:
			entity_by_id[int(row.get("entity_id", -1))] = row
	t.that(entity_by_id.has(4), "M1-4 save carries military primary entity 4")
	if entity_by_id.has(4):
		t.eq(int(entity_by_id[4].get("turret_upgrade_level", 0)), 1, "M1-4 save records military internal upgrade_level 1")
		t.that(not entity_by_id[1].has("turret_upgrade_level"), "M1-4 non-upgraded entity omits upgrade_level key")
		var pos4 = entity_by_id[4].get("position", [])
		t.that(pos4 is Array and (pos4 as Array).size() == 2 and absf(float(pos4[0]) - 84.5) <= 0.01 and absf(float(pos4[1]) - 435.5) <= 0.01,
			"M1-4 save records military continuous spawn position")
	var faction_rows: Dictionary = {}
	for row in payload.get("factions", []):
		if row is Dictionary:
			faction_rows[int(row.get("faction_id", -1))] = row
	for f in range(4):
		if faction_rows.has(f):
			var expected_balls: int = [1, 2, 1, 1][f]
			t.eq((faction_rows[f].get("control_balls", []) as Array).size(), expected_balls, "M1-4 save faction row %d has %d control balls" % [f, expected_balls])
		else:
			t.that(false, "M1-4 save missing faction row %d" % f)
	var fire_block: Dictionary = payload.get("fire_system", {})
	var fire_factions: Array = fire_block.get("factions", [])
	if fire_factions.size() == 4:
		t.eq(int((fire_factions[3] as Dictionary).get("inventory", -1)), 200, "M1-4 save keeps military initial fire inventory 200")
	# Tamper checks for canonical walls.
	var perm_damaged: Dictionary = payload.duplicate(true)
	perm_damaged["fortress"]["wall_health"][0] = 2
	t.that(str(SaveGameCodec.validate_save_data(perm_damaged).get("_invalid_reason", "")).contains("wall hp"),
		"M1-4 save rejects damaged permanent wall")
	var moved: Dictionary = payload.duplicate(true)
	moved["fortress"]["specs"][0]["origin"][0] = int(moved["fortress"]["specs"][0]["origin"][0]) + 1
	t.that(str(SaveGameCodec.validate_save_data(moved).get("_invalid_reason", "")).contains("formal fortress wall position"),
		"M1-4 save rejects moved wall")
	var type_tamper: Dictionary = payload.duplicate(true)
	type_tamper["fortress"]["specs"][0]["breakable"] = true
	t.that(str(SaveGameCodec.validate_save_data(type_tamper).get("_invalid_reason", "")).contains("must be permanent"),
		"M1-4 save rejects permanent wall turned breakable")
	# Restore and verify exact state + no re-grant/reset.
	paused = false
	_main._continue_saved_game()
	await _wait_restore(true)
	runtime = _main.runtime
	field = runtime.battlefield
	t.that(runtime.formal_mode and str(runtime.map_id) == MAP_ID, "M1-4 restore keeps map identity")
	t.eq(JSON.stringify(field.owners), owners_before, "M1-4 restore keeps exact owners grid")
	t.eq(int(field.total_cells()), 1600, "M1-4 restore keeps denominator 1600")
	t.eq(runtime.battlefield.fortress.wall_count() if runtime.battlefield.fortress != null else -1, 2, "M1-4 restore reattaches two walls")
	if runtime.battlefield.fortress != null:
		t.eq(runtime.battlefield.fortress.export_wall_health(), [3, 3], "M1-4 restore keeps wall health")
		t.that(not runtime.battlefield.fortress.is_wall_breakable(1), "M1-4 restore keeps permanent wall type")
	var expected_balls_r: Array = [1, 2, 1, 1]
	var expected_levels_r: Array = [0, 0, 0, 1]
	for f in range(4):
		t.eq(runtime.chambers[f].balls.size(), expected_balls_r[f], "M1-4 restore does not re-grant or lose control balls faction %d" % f)
		t.eq(int(runtime.turrets[f].upgrade_level), expected_levels_r[f], "M1-4 restore keeps turret %d upgrade level" % f)
		t.that(bool(runtime.turrets[f].aim_at_center), "M1-4 restore keeps map-defined centre aim %d" % f)
		t.eq(runtime.development.reserve_balance(f), 0, "M1-4 restore does not re-grant reserve %d" % f)
		t.eq(runtime.development.material_balance(f), 0, "M1-4 restore does not re-grant materials %d" % f)
	t.that(int(runtime.fire_system.inventory[3]) <= 200 and int(runtime.fire_system.inventory[3]) >= 180,
		"M1-4 restore keeps saved military fire inventory near 200 (not added again)")
	t.that(not bool(runtime.map_initial_setup_applied), "M1-4 restore path does not run new-match initial setup")
	t.eq(runtime.multi_turret_lab, true, "M1-4 formal restore keeps development entity pipeline")
	SaveFlowController._remove_if_exists(save_path)


func _test_human_actions_all_factions(t: TestAssert) -> void:
	for human_f in range(4):
		var controllers: Array = [2, 2, 2, 2]
		controllers[human_f] = 1
		var personalities: Array = [0, 1, 2, 3]
		var ok: bool = await _start_four("command", human_f, controllers, personalities)
		t.that(ok, "M1-4 human control faction %d match starts" % human_f)
		if not ok:
			continue
		var runtime = _main.runtime
		t.eq(int(runtime.human_faction), human_f, "M1-4 human faction %d identity" % human_f)
		# Construction: switch to CONSTRUCTION, fund through gathered materials, build.
		var dev = runtime.development
		var mode_ok: bool = _main.set_development_mode(human_f, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN))
		t.that(mode_ok, "M1-4 human %d switches to construction mode" % human_f)
		for _i in range(5):
			runtime.development.construction.claim_multiplier_materials(human_f)
		var site: Dictionary = _main.query_buildable_site(human_f)
		t.that(bool(site.get("ok", false)), "M1-4 human %d has a legal auxiliary build site" % human_f)
		var built: bool = false
		if bool(site.get("ok", false)):
			built = _main._try_build_auxiliary(human_f, site.get("cell", Vector2i(-1, -1)), int(FactionAIState.Controller.HUMAN))
		t.that(built, "M1-4 human %d builds an auxiliary turret" % human_f)
		t.that(runtime.development.auxiliary_id(human_f) > 0, "M1-4 human %d auxiliary recorded" % human_f)
		# Upgrade (auxiliary exists; material currency above threshold).
		var aux_id: int = int(runtime.development.auxiliary_id(human_f))
		for _i in range(4):
			runtime.development.construction.claim_multiplier_materials(human_f)
		var upg: Dictionary = _main.upgrade_turret(aux_id, human_f, int(FactionAIState.Controller.HUMAN))
		t.that(bool(upg.get("ok", false)), "M1-4 human %d upgrades auxiliary turret" % human_f)
		if bool(upg.get("ok", false)):
			t.gte(int(upg.get("level", 0)), 1, "M1-4 human %d auxiliary level increased" % human_f)
		# Local gravity (reserve funded through gathered reserve).
		runtime.development.reserve.commit_divert(human_f, GameConfig.LOCAL_GRAVITY_RESERVE_COST + 10)
		var field = runtime.battlefield
		var gravity: Dictionary = _main.activate_local_gravity(
			human_f, Vector2(260.0, 260.0), int(FactionAIState.Controller.HUMAN)
		)
		t.that(bool(gravity.get("ok", false)), "M1-4 human %d activates local gravity" % human_f)
		# Fire flood (shared inventory path).
		runtime.fire_system.add(human_f, 100)
		var flood: Dictionary = _main._request_fire_flood(human_f, int(FactionAIState.Controller.HUMAN))
		t.that(bool(flood.get("ok", false)), "M1-4 human %d requests fire flood" % human_f)
		# Diplomacy proposal to an AI neighbour.
		var target: int = (human_f + 1) % 4
		var diplo: Dictionary = _main.propose_alliance(human_f, target, int(FactionAIState.Controller.HUMAN))
		t.that(bool(diplo.get("ok", false)), "M1-4 human %d can propose alliance to faction %d" % [human_f, target])
		# No AI action was allowed to modify this human's initial balls/level unexpectedly before our actions.
		t.that(runtime.chambers.size() == 4 and runtime.turrets.size() == 4, "M1-4 human %d keeps four chambers/turrets" % human_f)
		_main._clear_bullets()
		await process_frame


func _test_restart_switch_and_developed_restore(t: TestAssert) -> void:
	# Start a lab all-human four_nations match to develop industry/military state.
	var ok: bool = await _start_four("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3])
	t.that(ok, "M1-4 developed-state fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	# Industry buys nothing free: add a real third control ball via chamber API (no purchase stats).
	t.that(runtime.chambers[1].add_control_ball(), "M1-4 industry can gain a third control ball through gameplay")
	t.eq(runtime.chambers[1].balls.size(), 3, "M1-4 industry temporary third ball")
	# Build + upgrade industry auxiliary through real APIs.
	_main.set_development_mode(1, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN))
	for _i in range(5):
		runtime.development.construction.claim_multiplier_materials(1)
	var site: Dictionary = _main.query_buildable_site(1)
	if bool(site.get("ok", false)):
		_main._try_build_auxiliary(1, site.get("cell", Vector2i(-1, -1)), int(FactionAIState.Controller.HUMAN))
	var aux_id: int = int(runtime.development.auxiliary_id(1))
	t.that(aux_id > 0, "M1-4 developed fixture industry auxiliary built")
	for _i in range(4):
		runtime.development.construction.claim_multiplier_materials(1)
	var upg: Dictionary = _main.upgrade_turret(aux_id, 1, int(FactionAIState.Controller.HUMAN))
	t.that(bool(upg.get("ok", false)), "M1-4 developed fixture auxiliary upgraded")
	# Give military fire inventory by real production and reserve/materials account changes via gameplay claims.
	runtime.fire_system.add(3, 50)
	runtime.development.reserve.commit_divert(2, 40)
	for _i in range(2):
		runtime.development.construction.claim_multiplier_materials(2)
	# Move some ownership through territory transfer.
	var first_cell := Vector2i(20, 21)
	t.eq(field.owner_at(first_cell), 2, "M1-4 expansion cell (20,21) starts expansion")
	var transferred: int = field.transfer_cells([first_cell], 2, 3)
	t.eq(transferred, 1, "M1-4 developed fixture transfers one expansion cell to military")
	# Advance a few ticks so state is not just initial (telemetry samples stay consistent).
	await _advance_ticks(45)
	var owners_before: String = JSON.stringify(field.owners)
	var walls_before: Array = field.fortress.export_wall_health()
	var industries_balls_before: int = runtime.chambers[1].balls.size()
	var military_level_before: int = int(runtime.turrets[3].upgrade_level)
	var aux_level_before: int = int(runtime.combat_turrets[aux_id].upgrade_level) if runtime.combat_turrets.has(aux_id) else -1
	var mil_fire_before: int = int(runtime.fire_system.inventory[3])
	var expansion_reserve_before: int = runtime.development.reserve_balance(2)
	var expansion_mats_before: int = runtime.development.material_balance(2)
	paused = true
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "M1-4 developed-state save succeeds")
	var save_path: String = _main._get_save_path(SLOT)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var validate: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not validate.has("_invalid_reason"), "M1-4 developed save validates: %s" % str(validate.get("_invalid_reason", "")))
	var entity_ids_payload: Array = []
	for row in payload.get("combat_entities", []):
		if row is Dictionary:
			entity_ids_payload.append(int(row.get("entity_id", 0)))
	t.that(entity_ids_payload.has(aux_id), "M1-4 developed save carries built auxiliary entity id %d" % aux_id)
	t.that(entity_ids_payload.size() > 4, "M1-4 developed save has more than four entities")
	# Mutate runtime after save to prove restore overwrites with saved state.
	runtime.chambers[1].add_control_ball()
	runtime.turrets[3].upgrade_level = 0
	runtime.fire_system.add(3, 77)
	paused = false
	# Restore and compare.
	_main._continue_saved_game()
	await _wait_restore(true)
	runtime = _main.runtime
	field = runtime.battlefield
	t.eq(str(runtime.map_id), MAP_ID, "M1-4 developed restore keeps map id")
	t.eq(JSON.stringify(field.owners), owners_before, "M1-4 developed restore keeps exact owners")
	t.eq(field.fortress.export_wall_health() if field.fortress != null else [], walls_before, "M1-4 developed restore keeps wall health")
	t.eq(runtime.chambers[1].balls.size(), industries_balls_before, "M1-4 developed restore keeps saved industry control-ball count (no re-grant/reset)")
	t.eq(int(runtime.turrets[3].upgrade_level), military_level_before, "M1-4 developed restore keeps military initial level 1 (not reset)")
	t.eq(int(runtime.development.auxiliary_id(1)), aux_id, "M1-4 developed restore keeps industry auxiliary id")
	var restored_aux = runtime.combat_turrets.get(aux_id, null)
	t.that(restored_aux != null and is_instance_valid(restored_aux), "M1-4 developed restore rebuilds auxiliary entity")
	if restored_aux != null:
		t.eq(int(restored_aux.upgrade_level), aux_level_before, "M1-4 developed restore keeps auxiliary upgrade level")
	t.that(int(runtime.fire_system.inventory[3]) <= mil_fire_before and int(runtime.fire_system.inventory[3]) >= mil_fire_before - 20,
		"M1-4 developed restore keeps saved military fire inventory (no re-grant)")
	t.eq(runtime.development.reserve_balance(2), expansion_reserve_before, "M1-4 developed restore keeps expansion reserve")
	t.eq(runtime.development.material_balance(2), expansion_mats_before, "M1-4 developed restore keeps expansion materials")
	# Map switch to classic -> no residue; switch back fresh -> initial attrs exactly once.
	SaveFlowController._remove_if_exists(save_path)
	await _fresh_main("FourNations_SwitchClassic")
	var classic_cfg: Dictionary = _config(MapRules.CLASSIC_PLAINS, "spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3])
	var classic_ok: bool = _main.start_formal_match(classic_cfg, false)
	t.that(classic_ok, "M1-4 map switch starts classic plains")
	paused = true
	await process_frame
	var crt = _main.runtime
	t.eq(str(crt.map_id), MapRules.CLASSIC_PLAINS, "M1-4 switch runtime map classic")
	t.eq(crt.battlefield.count_cells_by_team(), {0: 400, 1: 400, 2: 400, 3: 400}, "M1-4 switch classic territory 400 each (no four-nations residue)")
	t.that(crt.battlefield.fortress == null, "M1-4 switch classic has no fortress walls")
	for f in range(4):
		t.eq(crt.chambers[f].balls.size(), 1, "M1-4 switch classic faction %d has one ball" % f)
		t.eq(int(crt.turrets[f].upgrade_level), 0, "M1-4 switch classic faction %d level 0" % f)
		t.eq(int(crt.fire_system.inventory[f]), 32, "M1-4 switch classic faction %d fire inventory equals M1-6C symmetric 32 (no four-nations residue)" % f)
		t.that(not bool(crt.turrets[f].aim_at_center), "M1-4 switch classic keeps historical corner aim %d" % f)
	# Switch back to four_nations fresh.
	await _fresh_main("FourNations_SwitchBack")
	var back_ok: bool = _main.start_formal_match(_config(MAP_ID, "spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3]), false)
	t.that(back_ok, "M1-4 switch back starts four_nations")
	paused = true
	await process_frame
	var frt = _main.runtime
	t.eq(frt.battlefield.count_cells_by_team(), {0: 336, 1: 380, 2: 504, 3: 380}, "M1-4 switch back territory exact fresh")
	t.eq(frt.chambers[1].balls.size(), 2, "M1-4 switch back industry has exactly two balls")
	t.eq(int(frt.turrets[3].upgrade_level), 1, "M1-4 switch back military has exactly level 1")
	t.eq(int(frt.fire_system.inventory[3]), 200, "M1-4 switch back military has exactly 200 initial fire")
	t.eq(frt.battlefield.fortress.export_wall_health() if frt.battlefield.fortress != null else [], [3, 3], "M1-4 switch back walls fresh HP")
	# Restart formal match after some ticks -> fresh state, no cumulative grants.
	paused = false
	await _advance_ticks(30)
	var restarted: bool = _main.restart_formal_match()
	t.that(restarted, "M1-4 restart_formal_match succeeds")
	paused = true
	await process_frame
	var rrt = _main.runtime
	t.eq(rrt.battlefield.count_cells_by_team(), {0: 336, 1: 380, 2: 504, 3: 380}, "M1-4 restart resets territory exact")
	t.eq(rrt.chambers[1].balls.size(), 2, "M1-4 restart industry still exactly two balls")
	t.eq(int(rrt.turrets[3].upgrade_level), 1, "M1-4 restart military still exactly level 1")
	t.eq(int(rrt.fire_system.inventory[3]), 200, "M1-4 restart military still exactly 200 fire")
	t.eq(int(rrt.fire_system.accepted_total[3]), 0, "M1-4 restart initial fire still not production stats")
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))


func _test_wall_layer_and_t0_helpers(t: TestAssert) -> void:
	# Wall-cell ownership interactions and independence, plus real bullet reflection.
	var ok: bool = await _start_four("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3])
	t.that(ok, "M1-4 wall/helper fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var field = runtime.battlefield
	var terrain = field.fortress
	var wall_cell := Vector2i(12, 5)
	t.eq(int(field.owners[wall_cell.x][wall_cell.y]), 0, "M1-4 east wall cell (12,5) starts fortress-owned")
	var hp_before: Array = terrain.export_wall_health()
	var blocked_before: int = terrain.blocked_cells().size()
	var total_before: int = int(field.total_cells())
	var counts_before: Dictionary = field.count_cells_by_team().duplicate()
	# Lucky blast can change wall-cell ownership without touching walls/denominator.
	var candidates: Array = _main._lucky_blast_candidates(1)
	t.that(candidates.has(wall_cell), "M1-4 lucky blast candidate scan sees enemy-owned wall cell")
	var changed: int = int(_main._apply_lucky_blast(wall_cell, 0, 1))
	t.eq(changed, 1, "M1-4 lucky blast captures wall cell as territory")
	t.eq(int(field.owners[wall_cell.x][wall_cell.y]), 1, "M1-4 wall-cell owner changes to attacker")
	t.eq(terrain.export_wall_health(), hp_before, "M1-4 wall HP unchanged by wall-cell capture")
	t.eq(terrain.blocked_cells().size(), blocked_before, "M1-4 blocked cells unchanged by wall-cell capture")
	t.eq(int(field.total_cells()), total_before, "M1-4 denominator unchanged by wall-cell capture")
	var transferred: int = field.transfer_cells([wall_cell], 1, 2)
	t.eq(transferred, 1, "M1-4 territory transfer can move wall-cell ownership")
	t.eq(terrain.blocked_cells().size(), blocked_before, "M1-4 territory transfer leaves active walls unchanged")
	t.eq(terrain.export_wall_health(), hp_before, "M1-4 territory transfer leaves wall HP unchanged")
	# Real bullet reflection off east wall (own-territory shell so it is not consumed on an enemy cell first).
	var wall_rect: Rect2 = terrain.wall_rect(1)
	var start := Vector2(wall_rect.position.x - 1.0, wall_rect.position.y + wall_rect.size.y * 0.5)
	var bullet = runtime.bullet_pool.spawn_bullet(0, field.to_global(start), Vector2.RIGHT, field, {}, 1)
	bullet.spawn_frame = -1
	bullet.step_tick(1.0 / 60.0)
	t.that(bool(bullet.is_active) and float(bullet.direction.x) < 0.0, "M1-4 shell reflects off permanent fortress wall")
	if bullet != null and is_instance_valid(bullet):
		bullet.is_active = false
	# Elimination leaves walls/denominator unchanged.
	var hp_before_elim: Array = terrain.export_wall_health()
	var blocked_before_elim: int = terrain.blocked_cells().size()
	for entity_id in runtime.turret_roster.live_ids(0):
		var turret = runtime.turret_roster.entity(entity_id)
		if turret != null and is_instance_valid(turret):
			turret.take_damage(99999)
	t.eq(terrain.export_wall_health(), hp_before_elim, "M1-4 elimination leaves wall HP unchanged")
	t.eq(terrain.blocked_cells().size(), blocked_before_elim, "M1-4 elimination leaves active walls unchanged")
	t.eq(int(field.total_cells()), total_before, "M1-4 elimination keeps denominator 1600")
	# T0 generic initial-resource helpers: pure state assignment, conservation gap.
	var dev = runtime.development
	t.that(dev.apply_initial_resources(1, {"reserve": 40, "materials": 20, "fire_inventory": 0}),
		"M1-4 generic initial resource helper accepts reserve/materials")
	t.eq(dev.reserve_balance(1), 40, "M1-4 reserve initial balance assigned")
	t.eq(dev.material_balance(1), 20, "M1-4 materials initial balance assigned")
	t.that(not dev.apply_initial_resources(1, {"reserve": -1}), "M1-4 initial resources rejects negative reserve")
	t.that(not dev.apply_initial_resources(1, {"reserve": ReserveEconomy.CAPACITY + 1}), "M1-4 initial resources rejects reserve cap overflow")
	t.that(not dev.apply_initial_resources(1, {"bad_key": 1}), "M1-4 initial resources rejects unknown key")
	var accepted_before: int = int(runtime.fire_system.accepted_total[0])
	t.that(runtime.fire_system.grant_initial_inventory(0, 100), "M1-4 fire initial inventory helper accepts amount")
	t.eq(int(runtime.fire_system.inventory[0]), 100, "M1-4 fire initial inventory assigned")
	t.eq(int(runtime.fire_system.accepted_total[0]), accepted_before, "M1-4 fire initial inventory not counted as production")
	t.eq(int(runtime.fire_system.conservation_gap(0)), 0, "M1-4 fire initial inventory keeps conservation gap 0")
	t.that(not runtime.fire_system.grant_initial_inventory(0, -1), "M1-4 fire initial inventory rejects negative")
	t.that(not runtime.fire_system.grant_initial_inventory(0, runtime.fire_system.inventory_cap() + 1), "M1-4 fire initial inventory rejects cap overflow")
	# ControlChamber silent count helper: no signals, exact count (use living chamber 2).
	var signal_count: Array = [0]
	var count_cb := func(_f, _n): signal_count[0] += 1
	runtime.chambers[2].ball_count_changed.connect(count_cb)
	t.that(runtime.chambers[2].set_initial_control_ball_count(3), "M1-4 chamber silent initial count accepts 3")
	t.eq(runtime.chambers[2].balls.size(), 3, "M1-4 chamber silent initial count exact 3")
	t.that(runtime.chambers[2].set_initial_control_ball_count(1), "M1-4 chamber silent initial count reduces to 1")
	t.eq(runtime.chambers[2].balls.size(), 1, "M1-4 chamber silent initial count exact 1")
	t.eq(signal_count[0], 0, "M1-4 chamber silent initial count emits no purchase/ball signals")
	runtime.chambers[2].ball_count_changed.disconnect(count_cb)
	t.that(not runtime.chambers[2].set_initial_control_ball_count(GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER + 1),
		"M1-4 chamber initial count rejects above max")
