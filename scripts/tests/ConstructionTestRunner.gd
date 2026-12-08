extends SceneTree

# G4-C1/C2: construction account, gate, build transaction, dynamic entity save.
# Integration level: real Main/Battlefield/TurretRoster/ControlChamber.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const Fixtures = preload("res://scripts/tests/TestFixtures.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[ConstructionTest] materials, build transaction and dynamic save")
	await _test_materials(t)
	await _test_build(t)
	await _test_existing_bullet_and_shared_volley(t)
	await _test_save_restore(t)
	await _test_entity_counts(t)
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
		await process_frame
	t.report("ConstructionTest")
	quit(0 if t.failures.is_empty() else 1)


func _make_main() -> Node2D:
	GameConfig.reset_runtime_defaults()
	var main: Node2D = MainScene.new()
	main.name = "Construction_Main"
	main.selected_grid_size = 40
	main.selected_palette_name = "经典"
	main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 5
	main.selected_save_slot = 7
	main.match_seed = 20001
	return main


func _flush(frames: int = 3) -> void:
	for i in range(frames):
		await process_frame


func _start(t: TestAssert) -> bool:
	_main = _make_main()
	get_root().add_child(_main)
	await _flush()
	var ok: bool = _main.start_construction_lab(40)
	t.that(ok, "G4C construction lab starts")
	await _flush(1)
	return ok


func _restart(t: TestAssert) -> bool:
	if _main != null and is_instance_valid(_main):
		Fixtures.cleanup_node(_main)
		_main = null
	return await _start(t)


func _test_materials(t: TestAssert) -> void:
	await _start(t)
	var state: ConstructionState = _main.runtime.construction
	var chamber: ControlChamber = _main.runtime.chambers[0]
	t.that(state != null, "G4C construction account exists")
	t.that(not state.gate_enabled(0), "G4C materials gate starts closed")
	t.eq(state.balance(0), 0, "G4C materials start at zero")

	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	_main._toggle_construction_gate(0)
	t.that(state.gate_enabled(0), "G4C gate toggles on")
	t.that(chamber.construction_materials_enabled, "G4C chamber enters materials mode")
	chamber._on_left_gate(chamber.balls[0])
	t.eq(state.balance(0), 10, "G4C materials hit awards 10")
	t.eq(chamber.pending_count, 8, "G4C materials hit keeps pending")
	t.that(not chamber.is_locked, "G4C materials hit does not lock")
	for i in range(4):
		chamber.pending_count = 8
		chamber.chamber_state.pending_count = 8
		chamber._on_left_gate(chamber.balls[0])
	t.eq(state.balance(0), 50, "G4C five hits fund one build")
	t.eq(_main._construction_build_block(0), "", "G4C 50 materials is buildable")

	# Full reserve falls back to the multiplier instead of swallowing it.
	await _restart(t)
	state = _main.runtime.construction
	chamber = _main.runtime.chambers[0]
	state.import_state({"balances": [400, 0, 0, 0], "auxiliary_ids": [0, 0, 0, 0], "gate_enabled": [true, false, false, false]})
	chamber.set_construction_materials_enabled(true)
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(state.balance(0), 400, "G4C full materials keeps the balance")
	t.eq(chamber.pending_count, 16, "G4C full materials falls back to multiplier")

	# Jam and barrier do not create materials.
	await _restart(t)
	state = _main.runtime.construction
	chamber = _main.runtime.chambers[0]
	_main._toggle_construction_gate(0)
	chamber.apply_jammed(1.0)
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(state.balance(0), 0, "G4C jammed chamber earns no materials")
	t.eq(chamber.pending_count, 16, "G4C jammed chamber still uses multiplier")
	chamber.chamber_state.jammed_time_left = 0.0
	chamber.jammed_time_left = 0.0
	_main._restore_barrier_active = true
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(state.balance(0), 0, "G4C barrier earns no materials")
	_main._restore_barrier_active = false


func _test_build(t: TestAssert) -> void:
	await _restart(t)
	var state: ConstructionState = _main.runtime.construction
	var chamber: ControlChamber = _main.runtime.chambers[0]
	state.import_state({"balances": [50, 50, 0, 0], "auxiliary_ids": [0, 0, 0, 0], "gate_enabled": [false, false, false, false]})
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(cell.x >= 0 and _main._construction_site_issue(0, cell).is_empty(), "G4C finds a legal site")
	var primary: Turret = _main.runtime.turrets[0]
	var linked_before = chamber.linked_turret
	chamber.pending_count = 50
	chamber.chamber_state.pending_count = 50
	chamber.start_locked(50)
	t.that(_main._try_build_auxiliary(0, cell), "G4C builds while the chamber is locked")
	t.eq(state.balance(0), 0, "G4C build charges 50")
	t.eq(state.auxiliary_id(0), 5, "G4C first auxiliary gets stable ID 5")
	t.eq(chamber.pending_count, 50, "G4C build does not change pending")
	t.eq(chamber.locked_remaining, 50, "G4C build does not change the running burst")
	t.that(chamber.linked_turret == linked_before, "G4C build does not change linked turret")
	t.that(_main.runtime.turrets[0] == primary, "G4C build keeps the primary representative")
	t.that(not state.gate_enabled(0), "G4C successful build closes the materials gate")
	t.that(not chamber.construction_materials_enabled, "G4C chamber leaves materials mode")
	t.eq(_main.runtime.combat_turrets.size(), 5, "G4C build adds one combat entity")
	var aux: Turret = _main.runtime.combat_turrets[5]
	t.that(aux != null and is_instance_valid(aux), "G4C auxiliary node exists")
	t.eq(aux.max_health, ceili(float(GameConfig.get_turret_max_health(40)) / 2.0), "G4C auxiliary has half main health")
	t.that(aux.aim_at_center, "G4C auxiliary aims at the map centre")
	t.eq(_main.runtime.turret_roster.next_id(), 6, "G4C next entity id advances")
	chamber.set_locked(false)

	t.that(not _main._try_build_auxiliary(0, cell), "G4C second build is refused")
	t.that(not _main._toggle_construction_gate(0), "G4C built faction cannot reopen materials")
	aux.take_damage(aux.health)
	t.that(not _main._try_build_auxiliary(0, cell), "G4C destroyed auxiliary cannot be rebuilt")
	t.that(state.auxiliary_id(0) == 5, "G4C destroyed auxiliary keeps its ID")
	t.that(_main.runtime.combat_turrets.has(5), "G4C destroyed auxiliary keeps its entity record")

	# Enemy-owned site and too-close site are rejected without debit.
	await _restart(t)
	state = _main.runtime.construction
	state.import_state({"balances": [50, 0, 0, 0], "auxiliary_ids": [0, 0, 0, 0], "gate_enabled": [false, false, false, false]})
	var enemy_cell := Vector2i(39, 39)
	if int(_main.runtime.battlefield.owners[enemy_cell.x][enemy_cell.y]) == 0:
		enemy_cell = Vector2i(0, 0)
	t.that(not _main._try_build_auxiliary(0, enemy_cell), "G4C enemy territory is refused")
	t.eq(state.balance(0), 50, "G4C failed site keeps the balance")
	var primary_cell: Vector2i = _main.runtime.battlefield.world_to_cell(_main.runtime.turrets[0].global_position)
	t.that(not _main._try_build_auxiliary(0, primary_cell), "G4C site on a turret is refused")
	t.eq(state.balance(0), 50, "G4C too-close site keeps the balance")

	# Tracking preflight failure must not add a node, debit materials, consume
	# the candidate ID or advance the extra-turret RNG stream.
	await _restart(t)
	state = _main.runtime.construction
	state.import_state({"balances": [50, 0, 0, 0], "auxiliary_ids": [0, 0, 0, 0], "gate_enabled": [false, false, false, false]})
	var stream = _main.runtime.match_random.get_extra_turret_stream(5)
	var stream_before: int = int(stream.state)
	var dummy := Turret.new()
	t.that(_main.runtime.bullet_pool.track_turret(5, dummy), "G4C tracking-preflight fixture occupies candidate ID")
	var block_cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(not _main._try_build_auxiliary(0, block_cell), "G4C tracking preflight failure refuses the build")
	t.eq(state.balance(0), 50, "G4C tracking failure keeps materials")
	t.eq(state.auxiliary_id(0), 0, "G4C tracking failure keeps build eligibility")
	t.eq(_main.runtime.combat_turrets.size(), 4, "G4C tracking failure leaves no new node")
	t.eq(_main.runtime.turret_roster.next_id(), 5, "G4C tracking failure does not consume the candidate ID")
	t.eq(int(stream.state), stream_before, "G4C tracking failure does not advance the extra stream")
	dummy.free()


func _test_existing_bullet_and_shared_volley(t: TestAssert) -> void:
	await _restart(t)
	var state: ConstructionState = _main.runtime.construction
	state.import_state({"balances": [0, 50, 0, 0], "auxiliary_ids": [0, 0, 0, 0], "gate_enabled": [false, false, false, false]})
	var bullet := Bullet.new()
	bullet.setup(0, Vector2.ZERO, Vector2.RIGHT, _main.runtime.battlefield, _main.runtime.combat_turrets)
	var cell: Vector2i = _main._find_default_construction_cell(1)
	t.that(_main._try_build_auxiliary(1, cell), "G4C builds a second faction auxiliary")
	var aux: Turret = _main.runtime.combat_turrets[5]
	t.that(aux != null and is_instance_valid(aux), "G4C existing-bullet fixture has auxiliary")
	var health_before: int = int(aux.health)
	bullet.global_position = aux.global_position
	t.that(bullet._try_hit_enemy_turret(), "G4C an already-created enemy bullet sees the new auxiliary")
	t.eq(int(aux.health), health_before - GameConfig.BULLET_DAMAGE, "G4C new auxiliary takes bullet damage")
	bullet.free()

	var chamber: ControlChamber = _main.runtime.chambers[1]
	var primary: Turret = _main.runtime.turrets[1]
	chamber.pending_count = 100
	chamber.chamber_state.pending_count = 100
	t.that(_main._on_chamber_release_requested(1, 100, chamber), "G4C shared volley starts")
	var queued: int = int(primary.burst_remaining) + int(aux.burst_remaining)
	t.eq(queued, 100, "G4C shared volley does not duplicate ammo")
	primary.cancel_burst()
	aux.cancel_burst()
	chamber.set_locked(false)


func _test_save_restore(t: TestAssert) -> void:
	await _restart(t)
	var state: ConstructionState = _main.runtime.construction
	state.import_state({"balances": [50, 0, 50, 0], "auxiliary_ids": [0, 0, 0, 0], "gate_enabled": [false, false, false, false]})
	var blue_cell: Vector2i = _main._find_default_construction_cell(0)
	var green_cell: Vector2i = _main._find_default_construction_cell(2)
	t.that(_main._try_build_auxiliary(0, blue_cell), "G4C save fixture builds blue")
	t.that(_main._try_build_auxiliary(2, green_cell), "G4C save fixture builds green")
	var blue_aux: Turret = _main.runtime.combat_turrets[5]
	var green_aux: Turret = _main.runtime.combat_turrets[6]
	t.that(blue_aux != null and green_aux != null, "G4C save fixture has both auxiliaries")
	blue_aux.take_damage(blue_aux.health)

	var save_path: String = _main._get_save_path(7)
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "G4C construction save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	t.eq(str(payload.get("entity_mode", "")), "construction", "G4C payload marks construction mode")
	var entities: Array = payload.get("combat_entities", [])
	t.eq(entities.size(), 6, "G4C payload has six entities")
	t.eq(int(payload.get("next_entity_id", -1)), 7, "G4C payload keeps next entity id 7")
	var block: Dictionary = payload.get("construction_state", {})
	t.eq(block.get("auxiliary_ids", []), [5, 0, 6, 0], "G4C payload keeps auxiliary ids")
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "G4C construction payload validates")

	var bad_burst: Dictionary = payload.duplicate(true)
	for row in bad_burst.get("combat_entities", []):
		if int(row.get("entity_id", 0)) == 5:
			row["turret_burst_total"] = 1
	t.that(SaveGameCodec.validate_save_data(bad_burst).has("_invalid_reason"), "G4C destroyed auxiliary queue is rejected")
	var bad_gate: Dictionary = payload.duplicate(true)
	bad_gate["construction_state"]["gate_enabled"][0] = true
	t.that(SaveGameCodec.validate_save_data(bad_gate).has("_invalid_reason"), "G4C built faction gathering is rejected")
	var bad_aux: Dictionary = payload.duplicate(true)
	bad_aux["construction_state"]["auxiliary_ids"][0] = 6
	t.that(SaveGameCodec.validate_save_data(bad_aux).has("_invalid_reason"), "G4C auxiliary/faction mismatch is rejected")
	var bad_link: Dictionary = payload.duplicate(true)
	bad_link["chamber_linked_turrets"]["0"] = 5
	if not bad_link.get("factions", []).is_empty():
		bad_link["factions"][0]["chamber_is_locked"] = true
		bad_link["factions"][0]["chamber_locked_remaining"] = 10
		bad_link["factions"][0]["chamber_state_locked_remaining"] = 10
	t.that(SaveGameCodec.validate_save_data(bad_link).has("_invalid_reason"), "G4C destroyed linked turret with locked chamber is rejected")

	Fixtures.cleanup_node(_main)
	_main = null
	await _flush()
	var second: Node2D = _make_main()
	second.selected_save_slot = 7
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
	t.that(bool(second.runtime.construction_lab), "G4C construction mode is restored")
	var restored: ConstructionState = second.runtime.construction
	t.that(restored != null, "G4C construction account is restored")
	t.eq(restored.auxiliary_id(0), 5, "G4C destroyed blue auxiliary keeps ID 5")
	t.eq(restored.auxiliary_id(2), 6, "G4C live green auxiliary keeps ID 6")
	t.eq(second.runtime.combat_turrets.size(), 6, "G4C restore keeps six entities")
	t.that(second.runtime.combat_turrets.has(5), "G4C destroyed auxiliary record survives restore")
	t.that(bool(second.runtime.combat_turrets[5].is_destroyed), "G4C destroyed auxiliary restores destroyed")
	t.that(not bool(second.runtime.combat_turrets[6].is_destroyed), "G4C live auxiliary restores live")
	t.eq(int(second.runtime.combat_turrets[6].max_health), ceili(float(GameConfig.get_turret_max_health(40)) / 2.0), "G4C restored auxiliary keeps half health")
	t.eq(second.runtime.turret_roster.next_id(), 7, "G4C restored next entity id")
	t.eq(second._construction_build_block(0), "already_built", "G4C destroyed auxiliary still blocks rebuild")
	t.eq(restored.balance(0), 0, "G4C restore does not replay the build charge")
	Fixtures.cleanup_node(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_entity_counts(t: TestAssert) -> void:
	await _restart(t)
	var state: ConstructionState = _main.runtime.construction
	var save_paths: Dictionary = {}
	for entity_count in range(4, 9):
		if entity_count > 4:
			var faction_id: int = entity_count - 5
			for i in range(5):
				state.claim_multiplier_materials(faction_id)
			var cell: Vector2i = _main._find_default_construction_cell(faction_id)
			t.that(_main._try_build_auxiliary(faction_id, cell), "G4C entity-count fixture builds %d" % entity_count)
		var slot: int = entity_count - 3
		_main.selected_save_slot = slot
		var save_path: String = _main._get_save_path(slot)
		var saved: Dictionary = _main._save_game_progress()
		t.that(bool(saved.get("ok", false)), "G4C entity-count save %d" % entity_count)
		var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
		var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
		t.eq(str(payload.get("entity_mode", "")), "construction", "G4C entity-count mode %d" % entity_count)
		t.eq((payload.get("combat_entities", []) as Array).size(), entity_count, "G4C entity-count rows %d" % entity_count)
		t.eq(int(payload.get("next_entity_id", -1)), entity_count + 1, "G4C entity-count next id %d" % entity_count)
		var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
		t.that(not clean.has("_invalid_reason"), "G4C entity-count payload %d validates" % entity_count)
		save_paths[entity_count] = save_path
	t.eq(state.auxiliary_id(0), 5, "G4C entity-count aux 0")
	t.eq(state.auxiliary_id(3), 8, "G4C entity-count aux 3")
	Fixtures.cleanup_node(_main)
	_main = null
	await _flush()
	for entity_count in range(4, 9):
		var slot: int = entity_count - 3
		var second: Node2D = _make_main()
		second.selected_save_slot = slot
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
		t.that(bool(second.runtime.construction_lab), "G4C %d-entity save restores construction" % entity_count)
		t.eq(second.runtime.combat_turrets.size(), entity_count, "G4C %d-entity save restores all entities" % entity_count)
		t.eq(second.runtime.turret_roster.next_id(), entity_count + 1, "G4C %d-entity save restores next id" % entity_count)
		if entity_count > 4:
			t.eq(second.runtime.construction.auxiliary_id(entity_count - 5), entity_count, "G4C %d-entity save restores newest auxiliary" % entity_count)
		Fixtures.cleanup_node(second)
		await _flush()
		SaveFlowController._remove_if_exists(save_paths[entity_count])
