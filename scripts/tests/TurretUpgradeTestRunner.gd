extends SceneTree

# F2-C1 turret upgrade: per-entity levels paid in construction materials,
# regular-fire interval factor only, AI/player shared rules, save/restore and
# validation. Integration level: real Main / DevelopmentState / ConstructionState
# / Turret / TurretRoster / Save flow.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const GRID: int = 40
const SEED: int = 20002

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[TurretUpgradeTest] materials, levels, rate, AI parity, save/restore")
	_test_tables(t)
	await _test_upgrade_flow(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("TurretUpgradeTest")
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


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _start() -> bool:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "TurretUpgrade_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var ok: bool = _main.start_formal_match(_config())
	await process_frame
	return ok


func _wait_restore() -> void:
	var guard: int = 0
	while guard < 1200:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame


func _grant_materials(faction: int, target: int) -> int:
	var construction = _main.runtime.development.construction
	var guard: int = 0
	while int(construction.balance(faction)) < target and guard < 200:
		guard += 1
		if int(construction.claim_multiplier_materials(faction)) <= 0:
			break
	return int(construction.balance(faction))


func _test_tables(t: TestAssert) -> void:
	t.eq(GameConfig.TURRET_UPGRADE_MAX_LEVEL, 2, "F2-C1 three displayed levels (internal 0..2)")
	t.eq(GameConfig.get_turret_upgrade_cost(0), 30, "F2-C1 Lv.1 -> Lv.2 costs 30 materials")
	t.eq(GameConfig.get_turret_upgrade_cost(1), 60, "F2-C1 Lv.2 -> Lv.3 costs 60 materials")
	t.eq(GameConfig.get_turret_upgrade_cost(2), 0, "F2-C1 max level has no next cost")
	var previous: float = 1.0
	for level in range(GameConfig.TURRET_UPGRADE_MAX_LEVEL + 1):
		var factor: float = GameConfig.get_turret_upgrade_interval_factor(level)
		t.that(factor > 0.0 and factor <= previous, "F2-C1 interval factor decreases by level %d" % level)
		previous = factor
	t.that(is_equal_approx(GameConfig.get_turret_upgrade_interval_factor(1), 2.0 / 3.0), "F2-C1 Lv.2 interval factor is 2/3 (45 shots/s)")
	t.that(is_equal_approx(GameConfig.get_turret_upgrade_interval_factor(2), 0.5), "F2-C1 Lv.3 interval factor is 0.5 (60 shots/s)")


func _test_upgrade_flow(t: TestAssert) -> void:
	var ok: bool = await _start()
	t.that(ok, "F2-C1 formal match starts")
	if not ok:
		return
	var runtime = _main.runtime
	var development: DevelopmentState = runtime.development
	t.that(development != null, "F2-C1 formal match has development economy")
	var roster = runtime.turret_roster
	var primary_id: int = int(roster.id_of(runtime.turrets[0]))
	var primary = runtime.combat_turrets.get(primary_id)
	t.that(primary != null and int(primary.upgrade_level) == 0, "F2-C1 primary starts at level 0")

	# Failure paths do not mutate materials or level.
	t.that(not bool(_main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.AI)).get("ok", true)),
		"F2-C1 upgrade fails without materials")
	t.eq(int(primary.upgrade_level), 0, "F2-C1 failed upgrade keeps the level")
	t.that(not bool(_main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.HUMAN)).get("ok", true)),
		"F2-C1 human actor is refused for an AI-controlled faction")
	t.that(not bool(_main.upgrade_turret(999, 0, int(FactionAIState.Controller.AI)).get("ok", true)),
		"F2-C1 upgrade fails for a missing entity")

	# Grant 60 materials: Lv.1 -> Lv.2 (30), then Lv.2 -> Lv.3 fails with 30 < 60.
	t.eq(_grant_materials(0, 60), 60, "F2-C1 materials funded to 60")
	var r1: Dictionary = _main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.AI))
	t.that(bool(r1.get("ok", false)), "F2-C1 Lv.1 -> Lv.2 succeeds")
	t.eq(int(r1.get("cost", 0)), 30, "F2-C1 Lv.2 costs 30")
	t.eq(int(primary.upgrade_level), 1, "F2-C1 primary is internal level 1 (Lv.2)")
	t.eq(development.material_balance(0), 30, "F2-C1 materials deducted by 30")
	t.that(float(primary.upgrade_flash) > 0.0, "F2-C1 upgrade sets the one-shot flash")
	var r_fail: Dictionary = _main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.AI))
	t.that(not bool(r_fail.get("ok", true)), "F2-C1 Lv.2 -> Lv.3 fails with 30 materials")
	t.eq(str(r_fail.get("reason", "")), "materials", "F2-C1 insufficient materials reason")
	t.eq(development.material_balance(0), 30, "F2-C1 failed upgrade does not deduct materials")
	t.eq(int(primary.upgrade_level), 1, "F2-C1 failed upgrade keeps level 1")
	_grant_materials(0, 60)
	t.eq(development.material_balance(0), 60, "F2-C1 materials funded back to 60")
	var r2: Dictionary = _main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.AI))
	t.that(bool(r2.get("ok", false)), "F2-C1 Lv.2 -> Lv.3 succeeds")
	t.eq(int(r2.get("cost", 0)), 60, "F2-C1 Lv.3 costs 60")
	t.eq(int(primary.upgrade_level), 2, "F2-C1 primary reaches max level (Lv.3)")
	t.eq(development.material_balance(0), 0, "F2-C1 materials after Lv.3")
	var r_max: Dictionary = _main.upgrade_turret(primary_id, 0, int(FactionAIState.Controller.AI))
	t.that(not bool(r_max.get("ok", true)), "F2-C1 max level rejects another upgrade")
	t.eq(str(r_max.get("reason", "")), "max_level", "F2-C1 max level reason")

	# Rate: only the regular fire interval changes (pulse pattern * factor).
	primary.burst_index = 0
	t.that(is_equal_approx(float(primary._next_burst_interval()), 0.028 * GameConfig.get_turret_upgrade_interval_factor(2)),
		"F2-C1 upgraded turret fires at the shortened interval")
	var wrong: Dictionary = _main.upgrade_turret(2, 0, int(FactionAIState.Controller.AI))
	t.that(not bool(wrong.get("ok", true)), "F2-C1 cannot upgrade another faction's turret")

	# Auxiliary: entity-level upgrade, paid from the same materials account.
	t.that(not bool(_main.upgrade_turret(5, 0, int(FactionAIState.Controller.AI)).get("ok", true)),
		"F2-C1 upgrading an unbuilt auxiliary fails")
	_grant_materials(0, 50)
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.AI)),
		"F2-C1 switch to construction for the auxiliary fixture")
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(_main._try_build_auxiliary(0, cell, int(FactionAIState.Controller.AI)), "F2-C1 auxiliary built")
	await process_frame
	var aux_id: int = int(development.auxiliary_id(0))
	t.that(aux_id > 0, "F2-C1 auxiliary entity id present")
	t.eq(development.material_balance(0), 0, "F2-C1 building the auxiliary spent 50 materials")
	_grant_materials(0, 30)
	var aux = runtime.combat_turrets.get(aux_id)
	t.that(aux != null, "F2-C1 auxiliary entity exists")
	var raux: Dictionary = _main.upgrade_turret(aux_id, 0, int(FactionAIState.Controller.AI))
	t.that(bool(raux.get("ok", false)), "F2-C1 auxiliary can be upgraded independently")
	t.that(aux != null and int(aux.upgrade_level) == 1, "F2-C1 auxiliary reaches Lv.2")
	t.eq(int(primary.upgrade_level), 2, "F2-C1 upgrading the auxiliary leaves the primary level unchanged")
	t.eq(development.material_balance(0), 0, "F2-C1 auxiliary upgrade cost deducted")

	# Save / restore keeps both entity levels and the materials balance.
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "F2-C1 save with upgraded turrets succeeds")
	var save_path: String = _main._get_save_path(5)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	var primary_written: bool = false
	var aux_written: bool = false
	for row in payload.get("combat_entities", []):
		if row is Dictionary:
			if int(row.get("entity_id", -1)) == primary_id:
				primary_written = int(row.get("turret_upgrade_level", 0)) == 2
			if int(row.get("entity_id", -1)) == aux_id:
				aux_written = int(row.get("turret_upgrade_level", 0)) == 1
	t.that(primary_written and aux_written, "F2-C1 save carries per-entity upgrade levels")
	# Validation rejects malformed upgrade levels.
	var bad_level: Dictionary = payload.duplicate(true)
	bad_level.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	for row in bad_level.get("combat_entities", []):
		if row is Dictionary and int(row.get("entity_id", -1)) == primary_id:
			row["turret_upgrade_level"] = 99
	t.that(SaveGameCodec.validate_save_data(bad_level).has("_invalid_reason"), "F2-C1 codec rejects an out-of-range upgrade level")
	var bad_type: Dictionary = payload.duplicate(true)
	bad_type.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	for row in bad_type.get("combat_entities", []):
		if row is Dictionary and int(row.get("entity_id", -1)) == primary_id:
			row["turret_upgrade_level"] = "3"
	t.that(SaveGameCodec.validate_save_data(bad_type).has("_invalid_reason"), "F2-C1 codec rejects a non-int upgrade level")

	_main._continue_saved_game()
	await _wait_restore()
	t.eq(_main.get_turret_upgrade_level(primary_id), 2, "F2-C1 restore keeps the primary at max level (Lv.3)")
	t.eq(_main.get_turret_upgrade_level(aux_id), 1, "F2-C1 restore keeps the auxiliary at Lv.2")
	t.eq(_main.runtime.development.material_balance(0), 0, "F2-C1 restore keeps the materials balance")
	var restored_primary = _main.runtime.combat_turrets.get(primary_id)
	if restored_primary != null:
		restored_primary.burst_index = 0
		t.that(is_equal_approx(float(restored_primary._next_burst_interval()), 0.028 * GameConfig.get_turret_upgrade_interval_factor(2)),
			"F2-C1 restored turret keeps the upgraded fire interval")
	SaveFlowController._remove_if_exists(save_path)
