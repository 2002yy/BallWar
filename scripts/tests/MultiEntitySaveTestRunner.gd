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
	_test_payload_shape(t)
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
		entities.append([int(key), int(turret.faction_id), int(turret.health), bool(turret.is_destroyed)])
	var terrain = main.runtime.battlefield.fortress
	return {
		"entities": entities,
		"walls": terrain.export_wall_health() if terrain != null else [],
		"specs": terrain.export_specs() if terrain != null else [],
		"roster_next": int(main.runtime.turret_roster.next_id()),
		"selected": main.runtime.selected_next_turret.duplicate(),
		"last": main.runtime.last_dispatched_turret.duplicate(),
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
	cases.append(short)
	var duplicate: Dictionary = base.duplicate(true)
	duplicate["combat_entities"][1]["entity_id"] = duplicate["combat_entities"][0]["entity_id"]
	cases.append(duplicate)
	var dangling: Dictionary = base.duplicate(true)
	dangling["representative_entity_ids"]["0"] = 99
	cases.append(dangling)
	var short_health: Dictionary = base.duplicate(true)
	short_health["fortress"]["wall_health"].pop_back()
	cases.append(short_health)
	var bad_hp: Dictionary = base.duplicate(true)
	bad_hp["fortress"]["wall_health"][0] = 9
	cases.append(bad_hp)
	var bad_time: Dictionary = base.duplicate(true)
	bad_time["lab_time_limit_seconds"] = -1
	cases.append(bad_time)
	for index in range(cases.size()):
		var clean: Dictionary = SaveGameCodec.validate_save_data(cases[index])
		t.that(clean.has("_invalid_reason"), "malformed multi payload %d rejected" % index)
