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
	await _test_production_after_build(t)
	await _test_ai_upgrade_intent(t)
	await _test_m16b_upgrade_without_aux_and_aux_survivor(t)
	await _test_m16b_flood_aux_after_primary_destroyed(t)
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


func _config(play_mode: String = "spectate", human_faction: int = -1) -> Dictionary:
	var controllers: Array = [2, 2, 2, 2]
	if play_mode == "command":
		controllers[human_faction] = int(FactionAIState.Controller.HUMAN)
	return FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, int(FactionAIState.PROFILE_VERSION), 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _start(play_mode: String = "spectate", human_faction: int = -1) -> bool:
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
	var ok: bool = _main.start_formal_match(_config(play_mode, human_faction))
	await process_frame
	return ok


# Real left-gate entry: chamber._on_left_gate -> gate_hit -> Main's reward
# callback -> ConstructionState (no test injection).
func _gate_hits(chamber, hits: int) -> void:
	for i in range(hits):
		if chamber.balls.is_empty():
			chamber.add_control_ball_for_purchase()
		chamber.pending_count = 8
		chamber.chamber_state.pending_count = 8
		chamber._on_left_gate(chamber.balls[0])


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


# F2-C1 economy wrap-up: in the new fire pipeline a built faction can still
# gather materials through the real gate reward entry and fund upgrades; the
# one-auxiliary limit stays; classic/lab legacy rule is unchanged (covered by
# DevelopmentTestRunner). Save/restore keeps the open materials mode.
func _test_production_after_build(t: TestAssert) -> void:
	var ok: bool = await _start("command", 0)
	t.that(ok, "F2-C1 command formal match starts for production path")
	if not ok:
		return
	var runtime = _main.runtime
	var development: DevelopmentState = runtime.development
	t.that(development != null and development.materials_after_build, "F2-C1 new fire economy enables materials after build")
	t.that(runtime.fire_system != null, "F2-C1 formal match runs the new fire pipeline")
	var chamber = runtime.chambers[0]
	var roster = runtime.turret_roster
	var primary_id: int = int(roster.id_of(runtime.turrets[0]))
	var human: int = int(FactionAIState.Controller.HUMAN)

	# Gather 50 materials through real left-gate hits, then build the auxiliary.
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), human),
		"F2-C1 human enters construction to fund the auxiliary")
	t.that(chamber.construction_materials_enabled, "F2-C1 chamber materials flag follows construction mode")
	_gate_hits(chamber, 5)
	t.eq(development.material_balance(0), 50, "F2-C1 five real left-gate hits fund 50 materials")
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(_main._try_build_auxiliary(0, cell, human), "F2-C1 auxiliary built from real materials")
	var aux_id: int = int(development.auxiliary_id(0))
	t.that(aux_id > 0, "F2-C1 auxiliary id recorded")
	t.eq(development.material_balance(0), 0, "F2-C1 build spent 50 materials")
	t.eq(development.mode(0), int(DevelopmentState.Mode.PRODUCTION), "F2-C1 build returns to production")
	t.that(not chamber.construction_materials_enabled, "F2-C1 build closes materials flag while in production")

	# Built faction can re-enter CONSTRUCTION and keep gathering.
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), human),
		"F2-C1 built faction re-enters construction for upgrade materials")
	t.that(chamber.construction_materials_enabled, "F2-C1 built faction gate produces materials")
	t.eq(_main._construction_build_block(0), "already_built", "F2-C1 second auxiliary remains blocked")
	t.that(not _main._try_build_auxiliary(0, cell, human), "F2-C1 duplicate build is refused")
	t.eq(runtime.combat_turrets.size(), 5, "F2-C1 only one auxiliary exists")
	_gate_hits(chamber, 3)
	t.eq(development.material_balance(0), 30, "F2-C1 built faction earns 30 materials from real gate hits")
	var r1: Dictionary = _main.upgrade_turret(primary_id, 0, human)
	t.that(bool(r1.get("ok", false)), "F2-C1 upgrade funded by post-build production succeeds")
	t.eq(_main.get_turret_upgrade_level(primary_id), 1, "F2-C1 primary reaches Lv.2 from real production")
	t.eq(development.material_balance(0), 0, "F2-C1 upgrade deducted the produced materials")
	_gate_hits(chamber, 6)
	t.eq(development.material_balance(0), 60, "F2-C1 built faction gathers 60 more materials")
	var r2: Dictionary = _main.upgrade_turret(primary_id, 0, human)
	t.that(bool(r2.get("ok", false)), "F2-C1 Lv.2 -> Lv.3 from real production succeeds")
	t.eq(_main.get_turret_upgrade_level(primary_id), 2, "F2-C1 primary reaches Lv.3 from real production")

	# Save while the built faction is in CONSTRUCTION with materials saved up.
	_gate_hits(chamber, 2)
	t.eq(development.material_balance(0), 20, "F2-C1 saved balance is 20")
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "F2-C1 save with built faction gathering succeeds")
	var save_path: String = _main._get_save_path(5)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	t.that(payload.has("fire_system"), "F2-C1 new save carries the fire_system pipeline marker")
	t.that(not SaveGameCodec.validate_save_data(payload).has("_invalid_reason"),
		"F2-C1 codec accepts built faction gathering in the new pipeline")
	var legacy_rule: Dictionary = payload.duplicate(true)
	legacy_rule.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	legacy_rule.erase("fire_system")
	t.that(SaveGameCodec.validate_save_data(legacy_rule).has("_invalid_reason"),
		"F2-C1 legacy saves still reject built faction gathering")

	_main._continue_saved_game()
	await _wait_restore()
	var restored_development: DevelopmentState = _main.runtime.development
	t.that(restored_development != null and restored_development.materials_after_build,
		"F2-C1 restore keeps materials-after-build enabled")
	t.that(_main.runtime.fire_system != null, "F2-C1 restore keeps the new fire pipeline")
	t.eq(restored_development.mode(0), int(DevelopmentState.Mode.CONSTRUCTION),
		"F2-C1 restore keeps the built faction in construction")
	var restored_chamber = _main.runtime.chambers[0]
	t.that(restored_chamber.construction_materials_enabled,
		"F2-C1 restore derives the materials gate for the built faction")
	t.eq(restored_development.material_balance(0), 20, "F2-C1 restore keeps the gathered materials")
	t.eq(_main.get_turret_upgrade_level(primary_id), 2, "F2-C1 restore keeps the upgraded primary")
	_gate_hits(restored_chamber, 1)
	t.eq(restored_development.material_balance(0), 30, "F2-C1 restored built faction still earns materials")
	var raux: Dictionary = _main.upgrade_turret(aux_id, 0, human)
	t.that(bool(raux.get("ok", false)), "F2-C1 restored production funds the auxiliary upgrade")
	t.eq(_main.get_turret_upgrade_level(aux_id), 1, "F2-C1 auxiliary reaches Lv.2 after restore")
	t.eq(restored_development.material_balance(0), 0, "F2-C1 restored upgrade deducted materials")
	SaveFlowController._remove_if_exists(save_path)


func _test_m16b_upgrade_without_aux_and_aux_survivor(t: TestAssert) -> void:
	# Profile 3: primary can be upgraded before any auxiliary exists, through the
	# shared AI executor and the regular 30-material cost.
	var ok: bool = await _start("spectate")
	t.that(ok, "M1-6B upgrade fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var ai: int = int(FactionAIState.Controller.AI)
	t.eq(int(runtime.ai_state.profile_version), 3, "M1-6B new formal match uses profile 3")
	t.eq(runtime.development.auxiliary_id(0), 0, "M1-6B fixture starts without auxiliary")
	t.eq(_grant_materials(0, 30), 30, "M1-6B fixture grants 30 materials")
	runtime.ai_state.goal[0] = int(FactionAIState.Goal.UPGRADE_TURRET)
	runtime.ai_state.goal_started_tick[0] = _main.match_tick
	runtime.ai_state.last_decision_tick[0] = _main.match_tick
	var snap_before = _main.battle_snapshot()
	var up_res: Dictionary = _main._execute_ai_goal(0, int(FactionAIState.Goal.UPGRADE_TURRET), snap_before)
	t.eq(int(up_res.get("action", -1)), int(FactionAIState.Action.UPGRADE_TURRET),
		"M1-6B AI upgrades primary before auxiliary exists (may enter construction in same round)")
	t.that(bool(up_res.get("ok", false)), "M1-6B primary upgrade without aux succeeds")
	t.eq(int(up_res.get("entity_id", 0)), 1, "M1-6B primary entity is upgrade target without aux")
	t.eq(int(runtime.turrets[0].upgrade_level), 1, "M1-6B primary reaches Lv.2 without aux")
	t.eq(int(runtime.development.mode(0)), int(DevelopmentState.Mode.CONSTRUCTION),
		"M1-6B upgrade work happens in construction mode")
	t.eq(int(runtime.development.material_balance(0)), 0, "M1-6B primary upgrade deducted 30 materials")

	# Fresh match: primary destroyed, auxiliary alive. Both upgrade target and
	# executor must use the auxiliary; no dangling primary assumption.
	ok = await _start("spectate")
	t.that(ok, "M1-6B aux-survivor fixture starts")
	if not ok:
		return
	runtime = _main.runtime
	t.eq(_grant_materials(0, 50), 50, "M1-6B aux-survivor fixture grants 50 materials")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), ai),
		"M1-6B aux-survivor enters construction")
	var site: Vector2i = _main._find_default_construction_cell(0, true)
	t.that(_main._try_build_auxiliary(0, site, ai), "M1-6B aux-survivor builds auxiliary via AI placement")
	var aux_id: int = int(runtime.development.auxiliary_id(0))
	t.gt(aux_id, 0, "M1-6B aux-survivor auxiliary recorded")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION), ai),
		"M1-6B aux-survivor returns to production")
	var primary = runtime.combat_turrets.get(1)
	primary.take_damage(99999)
	t.eq(int(runtime.turret_roster.live_ids(0).size()), 1, "M1-6B primary destroyed leaves one live turret")
	t.eq(int(runtime.turret_roster.live_ids(0)[0]), aux_id, "M1-6B surviving turret is the auxiliary")
	t.eq(_grant_materials(0, 30), 30, "M1-6B aux-survivor grants 30 materials")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), ai),
		"M1-6B aux-survivor enters construction for upgrade")
	var survivor_snap = _main.battle_snapshot()
	var surv_data: Dictionary = survivor_snap.faction(0)
	t.eq(int(surv_data.get("live_turrets", 0)), 1, "M1-6B snapshot sees one survivor")
	t.eq(int(surv_data.get("aux_id", 0)), aux_id, "M1-6B snapshot keeps aux id after primary death")
	var target: Dictionary = _main._ai_pick_upgrade_target(0, aux_id)
	t.eq(int(target.get("entity_id", 0)), aux_id, "M1-6B upgrade target picks surviving auxiliary")
	runtime.ai_state.goal[0] = int(FactionAIState.Goal.UPGRADE_TURRET)
	runtime.ai_state.goal_started_tick[0] = _main.match_tick
	runtime.ai_state.last_decision_tick[0] = _main.match_tick
	var aux_up: Dictionary = _main._execute_ai_goal(0, int(FactionAIState.Goal.UPGRADE_TURRET), survivor_snap)
	t.eq(int(aux_up.get("action", -1)), int(FactionAIState.Action.UPGRADE_TURRET),
		"M1-6B AI upgrades surviving auxiliary after primary destroyed")
	t.eq(int(aux_up.get("entity_id", 0)), aux_id, "M1-6B surviving auxiliary is executor target")
	t.eq(int(runtime.combat_turrets[aux_id].upgrade_level), 1, "M1-6B surviving auxiliary reaches Lv.2")
	t.eq(int(runtime.development.material_balance(0)), 0, "M1-6B surviving auxiliary upgrade deducted materials")


func _test_m16b_flood_aux_after_primary_destroyed(t: TestAssert) -> void:
	# Unified player/AI flood entry must find the surviving auxiliary when the
	# primary is gone (both permission paths).
	var ok: bool = await _start("command", 0)
	t.that(ok, "M1-6B human flood fixture starts")
	if not ok:
		return
	var runtime = _main.runtime
	var human: int = int(FactionAIState.Controller.HUMAN)
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), human),
		"M1-6B human enters construction for aux")
	t.eq(_grant_materials(0, 50), 50, "M1-6B human flood fixture grants aux materials")
	var site: Vector2i = _main._find_default_construction_cell(0, false)
	t.that(_main._try_build_auxiliary(0, site, human), "M1-6B human builds aux")
	var aux_id: int = int(runtime.development.auxiliary_id(0))
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION), human),
		"M1-6B human returns to production")
	runtime.combat_turrets.get(1).take_damage(99999)
	t.that(runtime.fire_system.grant_initial_inventory(0, 512), "M1-6B flood fixture grants 512 fire")
	var human_res: Dictionary = _main._request_fire_flood(0, human)
	t.that(bool(human_res.get("ok", false)), "M1-6B human can cast flood with aux after primary destroyed")
	t.eq(int(runtime.fire_system.flood_turret_entity[0]), aux_id, "M1-6B human flood uses surviving auxiliary entity")
	t.that(bool(runtime.fire_system.flood_active[0]), "M1-6B human flood becomes active")

	# AI path: fresh spectate match, same primary-dead/aux-alive setup and a
	# non-allied target in the fan so the profile-3 value decision can cast.
	ok = await _start("spectate")
	t.that(ok, "M1-6B AI flood fixture starts")
	if not ok:
		return
	runtime = _main.runtime
	var ai: int = int(FactionAIState.Controller.AI)
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), ai),
		"M1-6B AI enters construction for aux")
	t.eq(_grant_materials(0, 50), 50, "M1-6B AI flood fixture grants aux materials")
	t.that(_main._try_build_auxiliary(0, _find_ai_site(), ai), "M1-6B AI builds aux")
	aux_id = int(runtime.development.auxiliary_id(0))
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION), ai),
		"M1-6B AI returns to production")
	runtime.combat_turrets.get(1).take_damage(99999)
	var sel: Dictionary = _main._fire_flood_turret(0)
	t.eq(int(sel.get("entity_id", 0)), aux_id, "M1-6B shared flood selector finds surviving AI auxiliary")
	var turret = sel.get("turret", null)
	var field = runtime.battlefield
	var cs: float = float(field.cell_size)
	var local_pos: Vector2 = field.to_local(turret.global_position)
	var dir: Vector2 = Vector2.RIGHT.rotated(float(turret.rotation))
	var target_local: Vector2 = local_pos + dir * (float(field.grid_size) * cs * 0.35)
	var cell: Vector2i = field.world_to_cell(field.to_global(target_local))
	for dx in range(-2, 3):
		for dy in range(-2, 3):
			var cx: int = cell.x + dx
			var cy: int = cell.y + dy
			if cx < 0 or cy < 0 or cx >= field.grid_size or cy >= field.grid_size:
				continue
			var c := Vector2i(cx, cy)
			if field.is_effective_cell(c):
				field.owners[cx][cy] = 1
	field.rebuild_owner_counts()
	t.that(runtime.fire_system.grant_initial_inventory(0, 1400), "M1-6B AI flood fixture grants 1400 fire")
	var snap = _main.battle_snapshot()
	var decision: Dictionary = _main._maybe_ai_fire_flood(0, snap)
	t.that(bool(decision.get("cast", false)), "M1-6B AI profile-3 flood casts via surviving auxiliary")
	t.eq(int(runtime.fire_system.flood_turret_entity[0]), aux_id, "M1-6B AI flood uses surviving auxiliary entity")
	t.that(bool(runtime.fire_system.flood_active[0]), "M1-6B AI flood becomes active")


func _find_ai_site() -> Vector2i:
	return _main._find_default_construction_cell(0, true)


# F2-C1 AI intent: the planner only offers UPGRADE_TURRET after the auxiliary is
# built (building keeps priority), and the executor switches to CONSTRUCTION,
# waits for real production to reach the cost, then upgrades through the shared
# entry. Materials sitting below the build cost are never pre-spent on upgrades.
func _test_ai_upgrade_intent(t: TestAssert) -> void:
	var ok: bool = await _start()
	t.that(ok, "F2-C1 formal match starts for AI intent fixture")
	if not ok:
		return
	var runtime = _main.runtime
	var development: DevelopmentState = runtime.development
	var ai: int = int(FactionAIState.Controller.AI)
	# This fixture freezes the historical profile-2 auxiliary prerequisite.
	_main.runtime.ai_state.profile_version = int(FactionAIState.PROFILE_M16A)
	var state := FactionAIState.new()
	state.begin_match(int(FactionAIState.PROFILE_M16A))
	state.personality[0] = int(FactionAIState.Personality.ECONOMY)
	var fresh_snapshot = _main.battle_snapshot()
	var fresh_data: Dictionary = fresh_snapshot.faction(0)
	t.that(bool(fresh_data.get("fire_mode", false)), "F2-C1 snapshot marks the new fire pipeline")
	t.eq(int(fresh_data.get("aux_id", -1)), 0, "F2-C1 fresh faction has no auxiliary")
	t.eq(int(fresh_data.get("upgrade_cost", 0)), 30, "F2-C1 snapshot carries the next upgrade cost")
	var before_aux: Dictionary = FactionAIPlanner.score_goal(
		fresh_snapshot, state, 0, int(FactionAIState.Goal.UPGRADE_TURRET), 120)
	t.that(not bool(before_aux.get("ok", true)), "F2-C1 AI upgrade goal is unreachable before the auxiliary exists")
	t.eq(str(before_aux.get("reason", "")), "need_auxiliary", "F2-C1 upgrade goal reason before building")

	# Refuse upgrades before building even when the AI has 50 materials banked.
	var chamber = runtime.chambers[0]
	var human_blocked: Dictionary = _main._execute_ai_goal(
		0, int(FactionAIState.Goal.UPGRADE_TURRET), fresh_snapshot)
	t.that(not bool(human_blocked.get("ok", true)), "F2-C1 AI executor refuses upgrade without auxiliary")
	t.eq(str(human_blocked.get("reason", "")), "need_auxiliary", "F2-C1 executor reports need_auxiliary")
	t.eq(development.mode(0), int(DevelopmentState.Mode.PRODUCTION), "F2-C1 refused upgrade does not switch mode")

	# Build the auxiliary through real production (5 left-gate hits = 50).
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), ai),
		"F2-C1 AI enters construction to build")
	_gate_hits(chamber, 5)
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(_main._try_build_auxiliary(0, cell, ai), "F2-C1 AI builds auxiliary through the shared entry")
	var aux_id: int = int(development.auxiliary_id(0))
	t.that(aux_id > 0, "F2-C1 AI auxiliary recorded")
	t.eq(development.mode(0), int(DevelopmentState.Mode.PRODUCTION), "F2-C1 AI build returns to production")

	var built_snapshot = _main.battle_snapshot()
	var built_entry: Dictionary = FactionAIPlanner.score_goal(
		built_snapshot, state, 0, int(FactionAIState.Goal.UPGRADE_TURRET), 120)
	t.that(bool(built_entry.get("ok", false)), "F2-C1 AI upgrade goal becomes reachable after building")
	t.that(float(built_entry.get("score", 0.0)) > 0.0, "F2-C1 AI upgrade goal has a positive score")
	var start_switch: Dictionary = _main._execute_ai_goal(
		0, int(FactionAIState.Goal.UPGRADE_TURRET), built_snapshot)
	t.eq(int(start_switch.get("action", -1)), int(FactionAIState.Action.SWITCH_CONSTRUCTION),
		"F2-C1 AI upgrade intent switches to construction")
	t.that(bool(start_switch.get("ok", false)), "F2-C1 AI upgrade switch succeeds")
	t.eq(development.mode(0), int(DevelopmentState.Mode.CONSTRUCTION),
		"F2-C1 AI gathers upgrade materials in construction mode")

	# Production through the real gate accumulates to 30, then the goal upgrades.
	_gate_hits(chamber, 2)
	t.eq(development.material_balance(0), 20, "F2-C1 AI banked 20 materials")
	var snapshot20 = _main.battle_snapshot()
	var wait_entry: Dictionary = _main._execute_ai_goal(
		0, int(FactionAIState.Goal.UPGRADE_TURRET), snapshot20)
	t.eq(str(wait_entry.get("reason", "")), "accumulating", "F2-C1 AI waits for upgrade materials")
	t.eq(_main.get_turret_upgrade_level(1), 0, "F2-C1 AI does not upgrade before reaching the cost")
	_gate_hits(chamber, 1)
	t.eq(development.material_balance(0), 30, "F2-C1 AI reached 30 upgrade materials")
	var snapshot30 = _main.battle_snapshot()
	var upgrade_entry: Dictionary = _main._execute_ai_goal(
		0, int(FactionAIState.Goal.UPGRADE_TURRET), snapshot30)
	t.eq(int(upgrade_entry.get("action", -1)), int(FactionAIState.Action.UPGRADE_TURRET),
		"F2-C1 AI upgrade action fires when funded")
	t.that(bool(upgrade_entry.get("ok", false)), "F2-C1 AI upgrade succeeds")
	t.eq(int(upgrade_entry.get("cost", 0)), 30, "F2-C1 AI upgrade paid 30 materials")
	# Equal-level tie prefers the auxiliary (same rule as the shared helper).
	var upgraded_aux = runtime.combat_turrets.get(aux_id)
	t.that(upgraded_aux != null and int(upgraded_aux.upgrade_level) == 1, "F2-C1 AI upgrades the auxiliary first on a tie")
	t.eq(int(runtime.turrets[0].upgrade_level), 0, "F2-C1 AI tie leaves the primary at Lv.1")
	t.eq(development.material_balance(0), 0, "F2-C1 AI upgrade deducted the produced materials")

	# The new goal/action round-trips through ai_state validation.
	state.goal[0] = int(FactionAIState.Goal.UPGRADE_TURRET)
	state.last_failed_action[0] = int(FactionAIState.Action.UPGRADE_TURRET)
	t.that(bool(FactionAIState.validate_state(state.export_state(), 900).get("ok", false)),
		"F2-C1 ai_state validates the upgrade goal and action")
	var restored_state := FactionAIState.new()
	t.that(restored_state.import_state(state.export_state(), 900),
		"F2-C1 ai_state imports the upgrade goal and action")
	t.eq(int(restored_state.goal[0]), int(FactionAIState.Goal.UPGRADE_TURRET),
		"F2-C1 ai_state keeps the upgrade goal")
