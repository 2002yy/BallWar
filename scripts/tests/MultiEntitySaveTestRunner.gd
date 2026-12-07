extends SceneTree

# G2-D multi-entity save regression. The full per-tick trajectory matrix lives in
# tools/tests (MatchBaselineRunner with SAVE_RESUME_AT); this runner keeps a CI
# guard for payload shape, stable IDs, wall HP, routing and classic compatibility.

const MainScene = preload("res://scripts/Main.gd")
const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const Fixtures = preload("res://scripts/tests/TestFixtures.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const Layouts = preload("res://scripts/FortressLayouts.gd")

var _saved_payload: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[MultiEntitySaveTest] entity IDs, wall HP, routing and classic payloads")
	await _test_roundtrip(t)
	await _test_lifecycle_roundtrip(t)
	await _test_facility_roundtrip(t)
	await _test_restore_abort(t)
	_test_payload_shape(t)
	_test_facility_payload(t)
	_test_facility_rejections(t)
	_test_classic_payload(t)
	_test_rejections(t)
	t.report("MultiEntitySaveTest")
	quit(0 if t.failures.is_empty() else 1)


func _make_main() -> Node2D:
	GameConfig.reset_runtime_defaults()
	var main: Node2D = MainScene.new()
	main.name = "MultiEntitySave_Main"
	main.selected_grid_size = 40
	main.selected_palette_name = "经典"
	main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	main.selected_game_mode_name = GameConfig.GAME_MODE_TIMED
	main.selected_time_limit_minutes = 5
	main.selected_save_slot = 1
	main.match_seed = 20001
	return main


func _flush(frames: int = 3) -> void:
	for i in range(frames):
		await process_frame


func _attach_b1(main: Node2D) -> bool:
	var bf = main.runtime.battlefield
	var specs: Array = Layouts.specs("B1", 40)
	var terrain = FortressTerrain.new(40, bf.cell_size, false, [], specs)
	if not terrain.is_valid_layout():
		return false
	for turret in main.runtime.combat_turrets.values():
		if turret == null or not is_instance_valid(turret):
			continue
		if not terrain.has_turret_clearance(bf.to_local(turret.global_position), GameConfig.TURRET_RADIUS):
			return false
	return bool(bf.attach_fortress(terrain))


func _state(main) -> Dictionary:
	var entities: Array = []
	var source: Dictionary = main.runtime.combat_turrets if main.runtime.multi_turret_lab else main.runtime.turrets
	var ids: Array = source.keys()
	ids.sort()
	for key in ids:
		var turret = source[key]
		if turret == null or not is_instance_valid(turret):
			continue
		var local_position: Vector2 = main.runtime.battlefield.to_local(turret.global_position)
		entities.append([int(key), int(turret.faction_id), int(turret.health), bool(turret.is_destroyed),
			float(local_position.x), float(local_position.y), int(turret.burst_remaining)])
	var terrain = main.runtime.battlefield.fortress
	var reps: Dictionary = {}
	var linked: Dictionary = {}
	if main.runtime.multi_turret_lab:
		for faction_id in range(4):
			reps[faction_id] = int(main.runtime.turret_roster.id_of(main.runtime.turrets.get(faction_id)))
		for faction_id in main.runtime.chambers.keys():
			var chamber = main.runtime.chambers[faction_id]
			var linked_id: int = 0
			if chamber != null and is_instance_valid(chamber) and chamber.linked_turret != null and is_instance_valid(chamber.linked_turret):
				linked_id = int(main.runtime.turret_roster.id_of(chamber.linked_turret))
			linked[int(faction_id)] = linked_id
	return {
		"entities": entities,
		"walls": terrain.export_wall_health() if terrain != null else [],
		"specs": terrain.export_specs() if terrain != null else [],
		"roster_next": int(main.runtime.turret_roster.next_id()),
		"selected": main.runtime.selected_next_turret.duplicate(),
		"last": main.runtime.last_dispatched_turret.duplicate(),
		"representatives": reps,
		"linked": linked,
		"multi": bool(main.runtime.multi_turret_lab),
		"fortress": terrain != null,
	}


func _test_roundtrip(t: TestAssert) -> void:
	var first: Node2D = _make_main()
	get_root().add_child(first)
	await _flush()
	t.that(first.start_multi_turret_lab(40), "multi lab starts")
	await _flush()
	t.that(_attach_b1(first), "B1 fortress attaches to the multi lab")
	await _flush()
	for faction_id in first.runtime.chambers.keys():
		first._on_chamber_release_requested(faction_id, 8, first.runtime.chambers[faction_id])
	for i in range(90):
		await process_frame
	var terrain = first.runtime.battlefield.fortress
	terrain.damage_wall(2, int(terrain.wall_hp(2)) - 1)
	terrain.damage_wall(3, int(terrain.wall_hp(3)))
	first._switch_next_turret(0)
	await _flush()
	var before: Dictionary = _state(first)
	var save_path: String = first._get_save_path(1)
	var save_result: Dictionary = first._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "fortress_multi save succeeds")
	_saved_payload = _read_saved(first)
	Fixtures.cleanup_node(first)
	await _flush()

	var second: Node2D = _make_main()
	get_root().add_child(second)
	await _flush()
	second.selected_save_slot = 1
	second._continue_saved_game()
	var guard: int = 0
	while guard < 600:
		guard += 1
		if second.runtime != null and second.runtime.battlefield != null and not second.is_simulation_frozen() and second.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await _flush()
	var after: Dictionary = _state(second)
	t.eq(after["entities"], before["entities"], "entity IDs/factions/health survive restore")
	t.eq(after["walls"], before["walls"], "wall HP survives restore, destroyed wall stays destroyed")
	t.eq(after["specs"], before["specs"], "exact wall specs survive restore")
	t.eq(after["roster_next"], before["roster_next"], "stable entity IDs and next_id survive")
	t.eq(after["selected"], before["selected"], "selected next turret survives")
	t.eq(after["last"], before["last"], "last dispatched turret survives")
	t.that(bool(after["multi"]) and bool(after["fortress"]), "combined mode restored")
	t.eq(second.runtime.combat_turrets.size(), 8, "eight entities restored")
	t.eq(second.runtime.chambers.size(), 4, "four chambers restored")
	Fixtures.cleanup_node(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_lifecycle_roundtrip(t: TestAssert) -> void:
	var first: Node2D = _make_main()
	first.selected_save_slot = 2
	get_root().add_child(first)
	await _flush()
	t.that(first.start_multi_turret_lab(40), "lifecycle multi lab starts")
	await _flush()
	t.that(_attach_b1(first), "lifecycle B1 fortress attaches")
	await _flush(45)
	var roster = first.runtime.turret_roster
	var live: Array[int] = roster.live_ids(0)
	t.that(live.size() == 2, "faction 0 starts with two live entities")
	var destroyed_id: int = int(roster.id_of(first.runtime.turrets.get(0)))
	if not live.has(destroyed_id):
		destroyed_id = live[0]
	var victim = roster.entity(destroyed_id)
	var linked_before: int = int(roster.id_of(first.runtime.chambers[0].linked_turret))
	var route_before: Dictionary = first.runtime.selected_next_turret.duplicate()
	victim.take_damage(int(victim.health))
	first._switch_next_turret(1)
	await _flush(2)
	var rep_after: int = int(roster.id_of(first.runtime.turrets.get(0)))
	var linked_after: int = int(roster.id_of(first.runtime.chambers[0].linked_turret))
	t.that(victim.is_destroyed, "lifecycle fixture destroys a real entity")
	t.that(rep_after > 0 and rep_after != destroyed_id, "representative moves to the survivor")
	t.that(linked_after > 0 and linked_after != destroyed_id, "chamber link moves to the survivor")
	t.that(first.runtime.selected_next_turret != route_before, "route switch actually changes selected_next_turret")
	var before: Dictionary = _state(first)
	var save_path: String = first._get_save_path(2)
	var save_result: Dictionary = first._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "lifecycle save succeeds")
	Fixtures.cleanup_node(first)
	await _flush()

	var second: Node2D = _make_main()
	second.selected_save_slot = 2
	get_root().add_child(second)
	await _flush()
	second._continue_saved_game()
	var guard: int = 0
	while guard < 600:
		guard += 1
		if second.runtime != null and second.runtime.battlefield != null and not second.is_simulation_frozen() and second.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await _flush()
	var after: Dictionary = _state(second)
	t.eq(after["entities"], before["entities"], "destroyed entity and survivor HP survive restore")
	t.eq(after["representatives"], before["representatives"], "representative reassignment survives restore")
	t.eq(after["linked"], before["linked"], "chamber link reassignment survives restore")
	t.eq(after["selected"], before["selected"], "recomputed route survives restore")
	t.eq(after["roster_next"], before["roster_next"], "destroyed ID is not reused after restore")
	var destroyed_row: Array = []
	for row in after["entities"]:
		if int(row[0]) == destroyed_id:
			destroyed_row = row
			break
	t.that(not destroyed_row.is_empty() and bool(destroyed_row[3]) and int(destroyed_row[2]) == 0,
		"destroyed entity is still present with zero HP")
	Fixtures.cleanup_node(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


var _facility_payload: Dictionary = {}


func _claim_with_bullet(main: Node2D, turret: Turret, faction_id: int) -> bool:
	var bullet := Bullet.new()
	bullet.pool = main.runtime.bullet_pool
	bullet.setup(faction_id, turret.global_position, Vector2.RIGHT, main.runtime.battlefield, main.runtime.combat_turrets)
	var consumed: bool = bullet._try_hit_enemy_turret()
	bullet.free()
	return consumed


func _facility_state(main: Node2D) -> Dictionary:
	var state: Dictionary = _state(main)
	var facilities: Array = []
	var anchors: Array = []
	for entity_id in main.runtime.combat_turrets:
		var turret = main.runtime.combat_turrets[entity_id]
		if turret == null or not is_instance_valid(turret) or not turret.facility:
			continue
		facilities.append([int(entity_id), bool(turret.is_neutral())])
		var field = main.runtime.battlefield
		var cell: Vector2i = field.world_to_cell(turret.global_position)
		anchors.append(int(field.owners[cell.x][cell.y]))
	state["facilities"] = facilities
	state["anchors"] = anchors
	state["facility_lab"] = bool(main.runtime.facility_lab)
	return state


func _test_facility_roundtrip(t: TestAssert) -> void:
	var first: Node2D = _make_main()
	first.selected_save_slot = 4
	get_root().add_child(first)
	await _flush()
	t.that(first.start_facility_lab(40, "lr"), "facility lab starts for the save roundtrip")
	await _flush()
	var roster: TurretRoster = first.runtime.turret_roster
	var facilities: Array = []
	for entity_id in first.runtime.combat_turrets:
		var turret = first.runtime.combat_turrets[entity_id]
		if turret != null and turret.facility:
			facilities.append(turret)
	facilities.sort_custom(func(a, b): return int(roster.id_of(a)) < int(roster.id_of(b)))
	t.eq(facilities.size(), 2, "facility roundtrip fixture has two facilities")

	# State coverage: claimed+alive, claimed+destroyed, primary destroyed.
	t.that(not _claim_with_bullet(first, facilities[0], GameConfig.Faction.BLUE), "roundtrip claim is not consumed")
	first.runtime.turrets[GameConfig.Faction.BLUE].take_damage(first.runtime.turrets[GameConfig.Faction.BLUE].health)
	t.that(not _claim_with_bullet(first, facilities[1], GameConfig.Faction.GREEN), "second facility claimed by green")
	facilities[1].take_damage(facilities[1].health)
	await _flush(2)

	var before: Dictionary = _facility_state(first)
	var save_path: String = first._get_save_path(4)
	var save_result: Dictionary = first._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "facility save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	_facility_payload = read_result.get("data", {}) if read_result is Dictionary else {}
	Fixtures.cleanup_node(first)
	await _flush()

	var second: Node2D = _make_main()
	second.selected_save_slot = 4
	get_root().add_child(second)
	await _flush()
	second._continue_saved_game()
	var guard: int = 0
	while guard < 600:
		guard += 1
		if second.runtime != null and second.runtime.battlefield != null and not second.is_simulation_frozen() and second.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await _flush(2)
	var after: Dictionary = _facility_state(second)
	t.eq(str(_facility_payload.get("entity_mode", "")), "facility_multi", "facility mode is written to the payload")
	t.eq(after["entities"], before["entities"], "facility entities, owners, HP and destruction survive restore")
	t.eq(after["representatives"], before["representatives"], "facility representatives survive restore")
	t.eq(after["linked"], before["linked"], "facility chamber links survive restore")
	t.eq(after["roster_next"], before["roster_next"], "facility entity ids are stable across restore")
	t.eq(after["facilities"], before["facilities"], "facility flags, neutrality and transient guard survive as designed")
	t.eq(after["anchors"], before["anchors"], "facility anchor cells survive restore")
	t.that(bool(after["facility_lab"]), "facility mode flag is restored")
	t.eq(second.runtime.combat_turrets.size(), 6, "six entities restored")
	var restored: Array = []
	for entity_id in second.runtime.combat_turrets:
		var turret = second.runtime.combat_turrets[entity_id]
		if turret != null and turret.facility:
			restored.append(turret)
	restored.sort_custom(func(a, b): return int(second.runtime.turret_roster.id_of(a)) < int(second.runtime.turret_roster.id_of(b)))
	for turret in restored:
		t.eq(int(turret.claim_guard_tick), -1, "claim protection is not restored as a shield")
	t.that(bool(second.runtime.turrets[GameConfig.Faction.BLUE].facility), "blue representative is the captured facility")
	t.that(not bool(second.runtime.turrets[GameConfig.Faction.GREEN].facility), "green representative is still its primary")

	# Restoring the board must not re-run a claim transaction.
	var green_rep = second.runtime.turrets[GameConfig.Faction.GREEN]
	var health_before: int = int(green_rep.health)
	var faction_before: int = int(green_rep.faction_id)
	second.runtime.bullet_pool.step_controlled(1.0 / 60.0)
	second.runtime.bullet_pool.step_controlled(1.0 / 60.0)
	t.eq(int(green_rep.health), health_before, "restore does not replay damage or claims")
	t.eq(int(green_rep.faction_id), faction_before, "restore does not reassign ownership")

	Fixtures.cleanup_node(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_facility_payload(t: TestAssert) -> void:
	t.that(not _facility_payload.is_empty(), "facility payload readable")
	var entities: Array = _facility_payload.get("combat_entities", [])
	t.eq(entities.size(), 6, "facility payload has six fixed entities")
	var ids: Array = []
	var factions: Dictionary = {}
	for row in entities:
		if not row is Dictionary:
			continue
		var entity_id: int = int(row.get("entity_id", 0))
		ids.append(entity_id)
		factions[entity_id] = int(row.get("faction_id", -2))
	ids.sort()
	t.eq(ids, [1, 2, 3, 4, 5, 6], "facility payload uses ids 1..6")
	t.eq(int(factions.get(5, -9)), GameConfig.Faction.BLUE, "facility 5 keeps the claiming faction")
	t.eq(int(factions.get(6, -9)), GameConfig.Faction.GREEN, "facility 6 keeps the claiming faction")
	t.eq(int(_facility_payload.get("next_entity_id", 0)), 7, "claim does not advance next_entity_id")
	t.that(not _facility_payload.has("fortress"), "facility payload has no fortress block")
	t.eq(int(_facility_payload.get("representative_entity_ids", {}).get("0", 0)), 5,
		"blue representative is the facility after the primary died")

	# Neutral rows are valid in this mode. The blue primary is destroyed in this
	# fixture, so a neutral facility plus the (destroyed) primary representative
	# must still validate: a fully destroyed faction may keep a dead rep.
	var neutral: Dictionary = _facility_payload.duplicate(true)
	for row in neutral["combat_entities"]:
		if int(row.get("entity_id", 0)) == 5:
			row["faction_id"] = -1
			row["turret_destroyed"] = false
			row["turret_health"] = int(row.get("max_health", 120))
	neutral["representative_entity_ids"]["0"] = 1
	for key in ["selected_next_turret", "last_dispatched_turret", "chamber_linked_turrets"]:
		var raw = neutral.get(key, {})
		if raw is Dictionary:
			raw["0"] = 1
	var clean_neutral: Dictionary = SaveGameCodec.validate_save_data(neutral)
	t.that(not clean_neutral.has("_invalid_reason"), "neutral facility with a destroyed-faction representative validates")


func _test_facility_rejections(t: TestAssert) -> void:
	var base: Dictionary = _facility_payload.duplicate(true)
	var missing: Dictionary = base.duplicate(true)
	missing["combat_entities"] = (base["combat_entities"] as Array).slice(0, 5)
	t.that(SaveGameCodec.validate_save_data(missing).has("_invalid_reason"), "five-entity facility save rejected")

	var extra: Dictionary = base.duplicate(true)
	var rows: Array = (base["combat_entities"] as Array).duplicate(true)
	rows.append(rows[0].duplicate(true))
	extra["combat_entities"] = rows
	t.that(SaveGameCodec.validate_save_data(extra).has("_invalid_reason"), "duplicate facility entity rejected")

	var neutral_faction: Dictionary = base.duplicate(true)
	for row in neutral_faction["combat_entities"]:
		if int(row.get("entity_id", 0)) == 5:
			row["faction_id"] = -2
	t.that(SaveGameCodec.validate_save_data(neutral_faction).has("_invalid_reason"), "out-of-range facility faction rejected")

	var bad_next: Dictionary = base.duplicate(true)
	bad_next["next_entity_id"] = 6
	t.that(SaveGameCodec.validate_save_data(bad_next).has("_invalid_reason"), "next_entity_id must exceed the facility ids")

	# Green is alive (primary 3) but points at its destroyed facility 6.
	var dead_rep: Dictionary = base.duplicate(true)
	dead_rep["representative_entity_ids"]["2"] = 6
	t.that(SaveGameCodec.validate_save_data(dead_rep).has("_invalid_reason"),
		"living faction cannot point at a destroyed facility")

	var bad_fortress: Dictionary = base.duplicate(true)
	bad_fortress["fortress"] = {"specs": [], "wall_health": []}
	t.that(SaveGameCodec.validate_save_data(bad_fortress).has("_invalid_reason"), "facility mode rejects a fortress block")


func _test_restore_abort(t: TestAssert) -> void:
	var main: Node2D = _make_main()
	main.selected_save_slot = 3
	get_root().add_child(main)
	await _flush()
	var save_path: String = main._get_save_path(3)
	SaveFlowController._write_json_atomically(save_path, Fixtures.build_realistic_save_payload())
	t.that(FileAccess.file_exists(save_path), "abort fixture writes an original save")

	# This payload is deliberately inconsistent (classic mode with a fortress
	# block). The continue path must reject it as a whole instead of warning and
	# continuing on a different rule set.
	var data: Dictionary = Fixtures.build_realistic_save_payload()
	data["entity_mode"] = "classic"
	data["fortress"] = {
		"specs": [
			{"origin": [0, 0], "size": [2, 2], "breakable": false},
			{"origin": [0, 0], "size": [2, 2], "breakable": true},
		],
		"wall_health": [3, 3],
	}
	var execution_plan: Dictionary = SaveFlowController.prepare_continue_start_plan(data, 5)
	var restore_plan: RestorePlan = RestorePlan.build_from_clean_data(data)
	main._apply_continue_start_plan(execution_plan, restore_plan)
	await _flush()
	t.that(main.runtime.battlefield == null, "aborted restore does not leave a mutated match")
	t.that(main.menu_layer != null and is_instance_valid(main.menu_layer), "aborted restore returns to the start menu")
	t.that(not main.is_simulation_frozen(), "aborted restore does not keep the simulation frozen")
	t.that(main.menu_status_label != null and str(main.menu_status_label.text).contains("恢复失败"),
		"aborted restore surfaces the failure on the menu")
	t.that(FileAccess.file_exists(save_path), "aborted restore keeps the original save")
	Fixtures.cleanup_node(main)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _read_saved(main) -> Dictionary:
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(main._get_save_path(1))
	return read_result.get("data", {}) if read_result is Dictionary else {}


func _test_payload_shape(t: TestAssert) -> void:
	t.that(not _saved_payload.is_empty(), "saved payload readable")
	t.eq(str(_saved_payload.get("entity_mode", "")), "fortress_multi", "combined mode in payload")
	var entities = _saved_payload.get("combat_entities", [])
	t.eq(entities.size() if entities is Array else -1, 8, "eight combat entities in payload")
	var fortress = _saved_payload.get("fortress", {})
	t.that(fortress is Dictionary and not (fortress as Dictionary).is_empty(), "fortress payload present")
	if fortress is Dictionary:
		t.eq((fortress.get("specs", []) as Array).size(), 4, "four wall specs")
		t.eq((fortress.get("wall_health", []) as Array).size(), 4, "four wall HP entries")
	t.that(_saved_payload.has("selected_next_turret"), "routing payload present")
	t.that(float(_saved_payload.get("lab_time_limit_seconds", 0.0)) == 60.0, "lab time limit saved")


func _test_classic_payload(t: TestAssert) -> void:
	var classic: Dictionary = Fixtures.build_realistic_save_payload()
	var clean: Dictionary = SaveGameCodec.validate_save_data(classic)
	t.that(not clean.has("_invalid_reason"), "classic save still validates")
	t.that(not clean.has("combat_entities"), "classic save has no combat entity list")
	t.that(not clean.has("fortress"), "classic save has no fortress block")


func _test_rejections(t: TestAssert) -> void:
	var base: Dictionary = _saved_payload.duplicate(true)
	var cases: Array = []
	var short: Dictionary = base.duplicate(true)
	short["combat_entities"].pop_back()
	cases.append({"name": "short entity list", "data": short})
	var duplicate: Dictionary = base.duplicate(true)
	duplicate["combat_entities"][1]["entity_id"] = duplicate["combat_entities"][0]["entity_id"]
	cases.append({"name": "duplicate entity id", "data": duplicate})
	var dangling: Dictionary = base.duplicate(true)
	dangling["representative_entity_ids"]["0"] = 99
	cases.append({"name": "dangling representative", "data": dangling})
	var short_health: Dictionary = base.duplicate(true)
	short_health["fortress"]["wall_health"].pop_back()
	cases.append({"name": "short wall health", "data": short_health})
	var bad_hp: Dictionary = base.duplicate(true)
	bad_hp["fortress"]["wall_health"][0] = 9
	cases.append({"name": "wall hp out of range", "data": bad_hp})
	var permanent_zero: Dictionary = base.duplicate(true)
	permanent_zero["fortress"]["wall_health"][0] = 0
	cases.append({"name": "permanent wall zero hp", "data": permanent_zero})
	var bad_time: Dictionary = base.duplicate(true)
	bad_time["lab_time_limit_seconds"] = -1
	cases.append({"name": "bad lab time", "data": bad_time})

	var mode_no_fortress: Dictionary = base.duplicate(true)
	mode_no_fortress["entity_mode"] = "fortress"
	mode_no_fortress.erase("fortress")
	cases.append({"name": "fortress mode without walls", "data": mode_no_fortress})
	var classic_with_fortress: Dictionary = base.duplicate(true)
	classic_with_fortress["entity_mode"] = "classic"
	cases.append({"name": "classic mode with walls", "data": classic_with_fortress})
	var faction_count: Dictionary = base.duplicate(true)
	faction_count["combat_entities"][1]["faction_id"] = 0
	cases.append({"name": "wrong faction count", "data": faction_count})
	var rep_faction: Dictionary = base.duplicate(true)
	rep_faction["representative_entity_ids"]["0"] = 2
	cases.append({"name": "representative wrong faction", "data": rep_faction})
	var route_faction: Dictionary = base.duplicate(true)
	route_faction["selected_next_turret"] = {"0": 2}
	cases.append({"name": "route wrong faction", "data": route_faction})
	var linked_faction: Dictionary = base.duplicate(true)
	linked_faction["chamber_linked_turrets"]["0"] = 2
	cases.append({"name": "chamber link wrong faction", "data": linked_faction})
	var primary_mapping: Dictionary = base.duplicate(true)
	primary_mapping["combat_entities"][0]["faction_id"] = 1
	cases.append({"name": "primary faction mapping", "data": primary_mapping})
	var next_reuse: Dictionary = base.duplicate(true)
	next_reuse["next_entity_id"] = 8
	cases.append({"name": "next id reuses live id", "data": next_reuse})
	var destroyed_with_hp: Dictionary = base.duplicate(true)
	destroyed_with_hp["combat_entities"][0]["turret_destroyed"] = true
	cases.append({"name": "destroyed with health", "data": destroyed_with_hp})
	var living_zero: Dictionary = base.duplicate(true)
	living_zero["combat_entities"][0]["turret_health"] = 0
	cases.append({"name": "living with zero health", "data": living_zero})
	var outside_board: Dictionary = base.duplicate(true)
	outside_board["combat_entities"][0]["position"] = [-1.0, 0.0]
	cases.append({"name": "turret outside board", "data": outside_board})
	var overlap_wall: Dictionary = base.duplicate(true)
	overlap_wall["combat_entities"][0]["position"] = [26.0, 260.0]
	cases.append({"name": "turret overlaps wall", "data": overlap_wall})
	var duplicate_spec: Dictionary = base.duplicate(true)
	duplicate_spec["fortress"]["specs"].append(duplicate_spec["fortress"]["specs"][0].duplicate(true))
	duplicate_spec["fortress"]["wall_health"].append(3)
	cases.append({"name": "overlapping wall specs", "data": duplicate_spec})

	for entry in cases:
		var clean: Dictionary = SaveGameCodec.validate_save_data(entry["data"])
		t.that(clean.has("_invalid_reason"), "malformed multi payload rejected: %s" % entry["name"])
