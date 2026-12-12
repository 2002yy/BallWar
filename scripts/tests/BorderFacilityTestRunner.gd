extends SceneTree

# G5-C3: formal border facility map. Four primaries, two neutral facilities,
# and up to four player-built auxiliaries on the same development economy.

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
	await _start(t)
	await _test_initial_entities(t)
	await _test_capture(t)
	await _test_build_and_capacity(t)
	await _test_blast_is_territory_only(t)
	await _test_save_restore(t)
	await _test_primary_destroyed_continues(t)
	await _dispose_async()
	t.report("BorderFacilityTest")
	quit(0 if t.failures.is_empty() else 1)


func _start(t: TestAssert) -> void:
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "BorderFacility"
	_main.selected_grid_size = 20
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	get_root().add_child(_main)
	await process_frame
	var config := FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], 20001, 20,
		"elimination", 15, 0, 2, 5, true,
		MapRules.BORDER_FACILITY, 1, MapRules.TERRITORY_CLASSIC
	)
	t.that(_main.start_formal_match(config), "C3 formal border facility match starts")
	await create_timer(0.3).timeout


func _test_initial_entities(t: TestAssert) -> void:
	t.eq(_main.runtime.map_id, MapRules.BORDER_FACILITY, "C3 runtime map id")
	t.that(_main.runtime.map_has_facilities, "C3 map has facilities")
	t.eq(_main.runtime.map_facility_layout, "LR", "C3 facility layout is LR")
	t.eq(_main.runtime.development.construction.max_auxiliary_id, 10, "C3 auxiliary id capacity is ten")
	t.eq(_main.runtime.combat_turrets.size(), 6, "C3 starts with six entities")
	for entity_id in range(1, 7):
		t.that(_main.runtime.combat_turrets.has(entity_id), "C3 entity %d exists" % entity_id)
	for facility_id in [5, 6]:
		var facility = _main.runtime.combat_turrets[facility_id]
		t.that(bool(facility.facility), "C3 entity %d is a facility" % facility_id)
		t.eq(int(facility.faction_id), -1, "C3 facility %d starts neutral" % facility_id)
		t.eq(int(facility.health), int(facility.max_health), "C3 facility %d starts at full health" % facility_id)
		t.that(facility.sweep_random != null, "C3 facility %d has its own sweep stream" % facility_id)
	t.eq(_main.runtime.turret_roster.next_id(), 7, "C3 next entity id reserves facilities 5 and 6")
	t.eq(_main.runtime.chambers.size(), 4, "C3 keeps four control chambers")


func _test_capture(t: TestAssert) -> void:
	var facility = _main.runtime.combat_turrets[5]
	var before_reserve: int = _main.runtime.development.reserve_balance(0)
	var before_materials: int = _main.runtime.development.material_balance(0)
	_main._on_neutral_claim_requested(facility, 0)
	t.eq(int(facility.faction_id), 0, "C3 facility 5 is claimed by faction 0")
	t.that(_main.runtime.turret_roster.live_ids(0).has(5), "C3 claimed facility joins the live roster")
	t.eq(_main.runtime.chambers.size(), 4, "C3 claim creates no fifth chamber")
	t.eq(_main.runtime.development.reserve_balance(0), before_reserve, "C3 claim does not change reserve")
	t.eq(_main.runtime.development.material_balance(0), before_materials, "C3 claim does not change materials")
	t.eq(int(_main.runtime.combat_turrets[6].faction_id), -1, "C3 the other facility stays neutral")


func _test_build_and_capacity(t: TestAssert) -> void:
	var development = _main.runtime.development
	var state: Dictionary = development.export_state()
	var materials: Array = state.get("material_balances", [0, 0, 0, 0])
	materials[0] = 50
	state["material_balances"] = materials
	var modes: Array = state.get("modes", [0, 0, 0, 0])
	modes[0] = int(DevelopmentState.Mode.CONSTRUCTION)
	state["modes"] = modes
	t.that(development.import_state(state), "C3 build fixture imports materials")
	_main._apply_development_derived(0)
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(_main._try_build_auxiliary(0, cell, int(FactionAIState.Controller.HUMAN)), "C3 auxiliary build succeeds on legal territory")
	var aux = _main.runtime.combat_turrets.get(7)
	t.that(aux != null and is_instance_valid(aux), "C3 auxiliary uses id 7 after facilities 5/6")
	t.eq(int(aux.faction_id), 0, "C3 auxiliary belongs to the builder")
	t.that(not bool(aux.facility), "C3 auxiliary is not a facility")
	t.that(aux.sweep_random != null, "C3 auxiliary has its own sweep stream")
	t.eq(int(_main.runtime.combat_turrets[5].faction_id), 0, "C3 building does not disturb the claimed facility")
	t.eq(int(_main.runtime.combat_turrets[6].faction_id), -1, "C3 building does not claim the other facility")
	t.eq(_main.runtime.development.auxiliary_id(0), 7, "C3 development account records id 7")
	t.eq(_main.runtime.combat_turrets.size(), 7, "C3 build adds one entity")
	t.that(_main.runtime.turret_roster.next_id() > 7, "C3 roster advances past the auxiliary")


func _test_blast_is_territory_only(t: TestAssert) -> void:
	var facility = _main.runtime.combat_turrets[5]
	var cell: Vector2i = _main.runtime.battlefield.world_to_cell(facility.global_position)
	var health_before: int = int(facility.health)
	var owner_before: int = int(facility.faction_id)
	_main.runtime.battlefield.owners[cell.x][cell.y] = 1
	_main.runtime.battlefield.rebuild_owner_counts()
	var changed: int = _main._apply_lucky_blast(cell, 0, 0)
	t.eq(changed, 1, "C3 lucky blast changes one territory cell")
	t.eq(int(facility.faction_id), owner_before, "C3 lucky blast does not capture the facility")
	t.eq(int(facility.health), health_before, "C3 lucky blast does not damage the facility")
	t.eq(_main.runtime.battlefield.owner_at(cell), 0, "C3 lucky blast changes territory only")


func _test_save_restore(t: TestAssert) -> void:
	_main.match_tick = 30
	_main.game_elapsed_time = 0.5
	_main.runtime.telemetry.tick = 30
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "C3 facility save succeeds: %s" % str(saved.get("error_message", "")))
	var payload: Dictionary = _read_payload()
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "C3 facility save validates: %s" % str(clean.get("_invalid_reason", "")))
	t.eq(str(payload.get("map_id", "")), MapRules.BORDER_FACILITY, "C3 save carries the facility map")
	t.eq(str(payload.get("entity_mode", "")), "construction", "C3 save keeps the development entity mode")
	var entities: Array = payload.get("combat_entities", [])
	t.eq(entities.size(), 7, "C3 save carries seven entities")
	_main._continue_saved_game()
	await create_timer(0.8).timeout
	t.that(_main.runtime != null and _main.runtime.battlefield != null, "C3 facility cold restore creates the battlefield")
	t.eq(_main.runtime.combat_turrets.size(), 7, "C3 restore keeps seven entities")
	t.that(_main.runtime.combat_turrets.has(5) and _main.runtime.combat_turrets.has(6), "C3 restore keeps facilities 5/6")
	t.that(_main.runtime.combat_turrets.has(7), "C3 restore keeps auxiliary 7")
	t.eq(int(_main.runtime.combat_turrets[5].faction_id), 0, "C3 restore keeps the claimed facility owner")
	t.eq(int(_main.runtime.combat_turrets[6].faction_id), -1, "C3 restore keeps the neutral facility")
	t.eq(int(_main.runtime.combat_turrets[7].faction_id), 0, "C3 restore keeps the auxiliary owner")
	t.eq(_main.runtime.development.auxiliary_id(0), 7, "C3 restore keeps the auxiliary id")
	t.eq(_main.runtime.development.construction.max_auxiliary_id, 10, "C3 restore keeps capacity ten")


func _test_primary_destroyed_continues(t: TestAssert) -> void:
	var primary = _main.runtime.turrets[0]
	primary.health = 0
	primary.is_destroyed = true
	_main._on_turret_destroyed(0, primary)
	var live: Array = _main.runtime.turret_roster.live_ids(0)
	t.that(not live.is_empty(), "C3 faction 0 still has a live turret")
	t.that(live.has(5) or live.has(7), "C3 claimed facility or auxiliary keeps faction 0 alive")
	var representative = _main.runtime.turrets[0]
	t.that(representative != null and is_instance_valid(representative) and not bool(representative.is_destroyed),
		"C3 representative switches to a live turret")
	var chamber = _main.runtime.chambers[0]
	t.that(chamber.linked_turret != null and is_instance_valid(chamber.linked_turret) and not bool(chamber.linked_turret.is_destroyed),
		"C3 chamber links to the live turret")
	t.that(not bool(_main.is_game_over), "C3 primary destruction alone does not end the match")


func _read_payload() -> Dictionary:
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	return read_result.get("data", {}) if read_result is Dictionary else {}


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


