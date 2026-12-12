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
	await _test_all_four_auxiliaries(t)
	await _test_blast_is_territory_only(t)
	await _test_damaged_facility_restore(t)
	await _test_destroyed_facility_restore(t)
	await _test_primary_destroyed_continues(t)
	await _test_facility_only_war_restore(t)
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


func _test_all_four_auxiliaries(t: TestAssert) -> void:
	# One controlled build per faction: ids 7/8/9/10. The facilities keep 5/6.
	for faction_id in range(1, 4):
		_grant_construction(faction_id)
		var expected_id: int = faction_id + 7
		var actor: int = int(_main.runtime.ai_state.controller_kind[faction_id])
		var cell: Vector2i = _main._find_default_construction_cell(faction_id)
		t.that(
			_main._try_build_auxiliary(faction_id, cell, actor),
			"C3 faction %d builds auxiliary %d" % [faction_id, expected_id]
		)
		var aux = _main.runtime.combat_turrets.get(expected_id)
		t.that(aux != null and is_instance_valid(aux), "C3 auxiliary %d exists" % expected_id)
		if aux == null:
			continue
		t.eq(int(aux.faction_id), faction_id, "C3 auxiliary %d belongs to faction %d" % [expected_id, faction_id])
		t.eq(_main.runtime.development.auxiliary_id(faction_id), expected_id, "C3 development account records id %d" % expected_id)
	t.eq(_main.runtime.combat_turrets.size(), 10, "C3 all four factions reach ten entities")
	t.eq(_main.runtime.turret_roster.next_id(), 11, "C3 next entity id is eleven")
	for entity_id in range(1, 11):
		t.that(_main.runtime.combat_turrets.has(entity_id), "C3 entity %d exists in the ten-entity state" % entity_id)
	var stream_ids: Dictionary = {}
	for aux_id in range(7, 11):
		var aux = _main.runtime.combat_turrets[aux_id]
		t.eq((aux.all_turrets as Dictionary).size(), 10, "C3 auxiliary %d sees the shared ten-entity fire table" % aux_id)
		t.that(aux.sweep_random != null, "C3 auxiliary %d has a sweep stream" % aux_id)
		t.that(aux.projectile_random != null, "C3 auxiliary %d has a projectile stream" % aux_id)
		stream_ids[aux.sweep_random.get_instance_id()] = true
	t.eq(stream_ids.size(), 4, "C3 each auxiliary has a distinct sweep stream")
	t.eq((_main.runtime.bullet_pool.tracked_turrets as Dictionary).size(), 10, "C3 bullet pool tracks all ten entities")
	var payload: Dictionary = await _save_and_restore(t, "C3 ten-entity")
	t.eq((payload.get("combat_entities", []) as Array).size(), 10, "C3 save carries ten entities")
	t.eq(_main.runtime.combat_turrets.size(), 10, "C3 restore keeps ten entities")
	for faction_id in range(4):
		var expected_id: int = faction_id + 7
		var aux = _main.runtime.combat_turrets.get(expected_id)
		t.that(aux != null and is_instance_valid(aux), "C3 restore keeps auxiliary %d" % expected_id)
		if aux == null:
			continue
		t.eq(int(aux.faction_id), faction_id, "C3 restore keeps auxiliary %d owner" % expected_id)
		t.eq(_main.runtime.development.auxiliary_id(faction_id), expected_id, "C3 restore keeps development account %d" % faction_id)
		t.that(aux.sweep_random != null, "C3 restored auxiliary %d has a sweep stream" % expected_id)
		t.that(aux.projectile_random != null, "C3 restored auxiliary %d has a projectile stream" % expected_id)
	t.eq(_main.runtime.turret_roster.next_id(), 11, "C3 restore keeps next entity id eleven")
	t.eq(_main.runtime.development.construction.max_auxiliary_id, 10, "C3 restore keeps capacity ten")
	t.eq((_main.runtime.bullet_pool.tracked_turrets as Dictionary).size(), 10, "C3 restored bullet pool tracks ten entities")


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


func _test_damaged_facility_restore(t: TestAssert) -> void:
	var facility = _main.runtime.combat_turrets[5]
	t.eq(int(facility.faction_id), 0, "C3 damaged fixture uses the claimed facility")
	facility.take_damage(17)
	var damaged_health: int = int(facility.health)
	t.that(damaged_health > 0 and damaged_health < int(facility.max_health), "C3 owned facility takes partial damage")
	var payload: Dictionary = await _save_and_restore(t, "C3 damaged facility")

	# A facility slot is map-owned, not save-owned. Moving it must be rejected.
	var moved: Dictionary = payload.duplicate(true)
	for row in moved.get("combat_entities", []):
		if int(row.get("entity_id", 0)) == 5:
			var position: Array = row.get("position", [])
			position[0] = float(position[0]) + 8.0
			row["position"] = position
	var moved_clean: Dictionary = SaveGameCodec.validate_save_data(moved)
	t.that(str(moved_clean.get("_invalid_reason", "")).contains("facility position"), "C3 a moved facility slot is rejected")

	# A neutral facility must stay at full health; only owned ones may be damaged.
	var neutral_damaged: Dictionary = payload.duplicate(true)
	for row in neutral_damaged.get("combat_entities", []):
		if int(row.get("entity_id", 0)) == 6:
			row["turret_health"] = int(row.get("max_health", 1)) - 1
	var neutral_clean: Dictionary = SaveGameCodec.validate_save_data(neutral_damaged)
	t.that(str(neutral_clean.get("_invalid_reason", "")).contains("neutral construction facility"),
		"C3 a damaged neutral facility is rejected")

	var restored = _main.runtime.combat_turrets.get(5)
	t.that(restored != null and is_instance_valid(restored), "C3 damaged facility survives restore")
	if restored != null:
		t.eq(int(restored.health), damaged_health, "C3 damaged facility keeps its health")
		t.eq(int(restored.faction_id), 0, "C3 damaged facility keeps its owner")
		t.that(not bool(restored.is_destroyed), "C3 damaged facility stays alive")


func _test_destroyed_facility_restore(t: TestAssert) -> void:
	var facility = _main.runtime.combat_turrets[6]
	t.eq(int(facility.faction_id), -1, "C3 destroyed fixture starts from the neutral facility")
	_main._on_neutral_claim_requested(facility, 1)
	t.eq(int(facility.faction_id), 1, "C3 facility 6 is claimed by faction 1")
	facility.take_damage(999999)
	t.that(bool(facility.is_destroyed), "C3 owned facility can be destroyed")
	t.eq(int(facility.health), 0, "C3 destroyed facility has zero health")
	t.eq(int(facility.burst_remaining), 0, "C3 destroyed facility clears its queue")
	await _save_and_restore(t, "C3 destroyed facility")
	var restored = _main.runtime.combat_turrets.get(6)
	t.that(restored != null and is_instance_valid(restored), "C3 destroyed facility keeps its stable id")
	if restored != null:
		t.eq(int(restored.faction_id), 1, "C3 destroyed facility keeps its owner")
		t.eq(int(restored.health), 0, "C3 destroyed facility stays at zero health")
		t.that(bool(restored.is_destroyed), "C3 destroyed facility stays destroyed")
		t.that(not bool(restored.is_neutral()), "C3 destroyed facility does not return to neutral")
	t.that(not _main.runtime.turret_roster.live_ids(1).has(6), "C3 destroyed facility is not live")


func _test_primary_destroyed_continues(t: TestAssert) -> void:
	var primary = _main.runtime.turrets[0]
	primary.take_damage(999999)
	t.that(bool(primary.is_destroyed), "C3 primary 1 is destroyed")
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


func _test_facility_only_war_restore(t: TestAssert) -> void:
	var aux = _main.runtime.combat_turrets.get(7)
	t.that(aux != null and is_instance_valid(aux), "C3 facility-only fixture keeps auxiliary 7 before the cut")
	if aux != null:
		aux.take_damage(999999)
		t.that(bool(aux.is_destroyed), "C3 auxiliary 7 is destroyed")
	var facility = _main.runtime.combat_turrets[5]
	t.that(not bool(facility.is_destroyed), "C3 claimed facility 5 is the last live turret of faction 0")
	var live: Array = _main.runtime.turret_roster.live_ids(0)
	t.eq(live.size(), 1, "C3 faction 0 has exactly one live turret")
	t.eq(int(live[0]), 5, "C3 the surviving live turret is facility 5")
	var representative = _main.runtime.turrets[0]
	t.eq(_main.runtime.turret_roster.id_of(representative), 5, "C3 representative is facility 5 before the cut")
	await _save_and_restore(t, "C3 facility-only war")
	var restored_primary = _main.runtime.turrets.get(0)
	t.that(restored_primary != null and is_instance_valid(restored_primary), "C3 facility-only restore keeps a representative")
	if restored_primary == null:
		return
	t.eq(_main.runtime.turret_roster.id_of(restored_primary), 5, "C3 facility-only restore keeps facility 5 as the representative")
	t.eq(int(restored_primary.faction_id), 0, "C3 restored representative keeps the faction")
	t.that(not bool(restored_primary.is_neutral()), "C3 restored representative is not neutral")
	t.that(restored_primary.battlefield != null, "C3 restored representative keeps its battlefield")
	t.that(restored_primary.bullet_container != null, "C3 restored representative keeps its bullet container")
	var chamber = _main.runtime.chambers.get(0)
	t.that(chamber != null and chamber.linked_turret != null, "C3 facility-only restore keeps the chamber link")
	if chamber != null and chamber.linked_turret != null:
		t.eq(_main.runtime.turret_roster.id_of(chamber.linked_turret), 5, "C3 chamber links to restored facility 5")

	var fired: bool = false
	for attempt in range(180):
		if restored_primary.can_fire_burst():
			fired = restored_primary.fire_burst(2)
			break
		await process_frame
	t.that(fired, "C3 restored facility-only faction accepts a burst")
	var observed: bool = false
	for attempt in range(180):
		await process_frame
		for bullet in _main.runtime.bullet_pool.get_active_bullets():
			if int(bullet.faction_id) == 0:
				observed = true
				break
		if observed:
			break
	t.that(observed, "C3 restored facility-only faction actually fires a bullet")


func _grant_construction(faction_id: int) -> void:
	var development = _main.runtime.development
	var state: Dictionary = development.export_state()
	var materials: Array = state.get("material_balances", [0, 0, 0, 0])
	materials[faction_id] = 50
	state["material_balances"] = materials
	var modes: Array = state.get("modes", [0, 0, 0, 0])
	modes[faction_id] = int(DevelopmentState.Mode.CONSTRUCTION)
	state["modes"] = modes
	development.import_state(state)
	_main._apply_development_derived(faction_id)


func _save_and_restore(t: TestAssert, label: String) -> Dictionary:
	_main.match_tick = maxi(int(_main.match_tick), 60)
	_main.game_elapsed_time = maxf(float(_main.game_elapsed_time), 1.0)
	_main.runtime.telemetry.tick = _main.match_tick
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "%s save succeeds: %s" % [label, str(saved.get("error_message", ""))])
	var payload: Dictionary = _read_payload()
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "%s save validates: %s" % [label, str(clean.get("_invalid_reason", ""))])
	_main._continue_saved_game()
	await create_timer(0.8).timeout
	return payload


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


