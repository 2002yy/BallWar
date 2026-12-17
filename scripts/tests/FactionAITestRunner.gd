extends SceneTree

# G5-A2: shared utility planner, four goals, controller ownership, decision
# timing, failure backoff and the persisted ai_state contract.
#
# Planner tests use synthetic snapshots so edge cases are exact. Integration
# tests use a real Main so the decision tick, transactions and save/restore are
# exercised where they live.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[FactionAITest] planner, control ownership, decision timing, persistence")
	_test_planner_goals(t)
	_test_planner_hold_and_emergency(t)
	_test_personalities(t)
	_test_profile_scores(t)
	_test_m16b_profile3_planner(t)
	_test_m16b_flood_decision(t)
	_test_state_validation(t)
	_test_blast_recovery_rules(t)
	_test_alternating_backoff(t)
	await _test_accumulate_and_buy(t)
	await _test_exclusions(t)
	await _test_defense_build_at_full_health(t)
	await _test_blast_recovery_execution(t)
	await _test_failure_backoff(t)
	await _test_control_ownership(t)
	await _test_control_entry_points(t)
	await _test_panel_status(t)
	await _test_backoff_execution(t)
	await _test_save_contract(t)
	await _test_shared_snapshot(t)
	await _test_pause_and_terminal(t)
	await _test_decision_step_boundary(t)
	await _test_save_restore(t)
	await _test_performance(t)
	await _dispose_async(_main)
	_main = null
	await _flush(2)
	await create_timer(0.25).timeout
	await process_frame
	t.report("FactionAITest")
	quit(0 if t.failures.is_empty() else 1)


# --- helpers --------------------------------------------------------------

func _dispose(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.12).timeout
	_dispose(node)


func _make_main(grid_size: int = 20) -> Node2D:
	GameConfig.reset_runtime_defaults()
	var main: Node2D = MainScene.new()
	main.name = "FactionAI_Main"
	main.selected_grid_size = grid_size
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


func _start_dev(t: TestAssert, grid_size: int = 20) -> bool:
	paused = false
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND
	await _dispose_async(_main)
	_main = null
	await _flush(1)
	_main = _make_main(grid_size)
	get_root().add_child(_main)
	await _flush()
	var ok: bool = _main.start_development_lab(grid_size)
	t.that(ok, "G5A2 development match starts (%d)" % grid_size)
	await _flush(1)
	return ok


func _set_ai(faction: int, personality: int) -> void:
	_main.set_faction_controller(faction, int(FactionAIState.Controller.AI))
	_main.set_faction_personality(faction, personality)


func _import(mode: int, reserve: int, materials: int) -> bool:
	var ok: bool = _main.runtime.development.import_state({
		"modes": [mode, 0, 0, 0],
		"reserve_balances": [reserve, 0, 0, 0],
		"material_balances": [materials, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	})
	if not ok:
		return false
	for faction in range(4):
		_main._apply_development_derived(faction)
	return true


func _wait_ai_round(timeout_frames: int = 400) -> Dictionary:
	var previous: int = int(_main.last_ai_round.get("tick", -1))
	var guard: int = 0
	while guard < timeout_frames:
		guard += 1
		if int(_main.last_ai_round.get("tick", -1)) > previous:
			return _main.last_ai_round
		await process_frame
	return {}


func _round_entry(round_data: Dictionary, faction: int) -> Dictionary:
	var factions: Dictionary = round_data.get("factions", {})
	return factions.get(faction, {})


# --- synthetic snapshot helpers ------------------------------------------

func _faction_state(overrides: Dictionary = {}) -> Dictionary:
	var state: Dictionary = {
		"faction_id": 0,
		"alive": true,
		"live_turrets": 1,
		"primary_id": 1,
		"primary_health": 560,
		"primary_max_health": 560,
		"health_total": 560,
		"health_max_total": 560,
		"aux_id": 0,
		"aux_health": 0,
		"aux_max_health": 0,
		"next_turret_id": 1,
		"territory_cells": 120,
		"territory_ratio": 0.075,
		"territory_delta": 0,
		"territory_delta_ok": true,
		"territory_delta_full": false,
		"control_balls": 0,
		"max_control_balls": 8,
		"pending": 1,
		"locked_remaining": 0,
		"is_locked": false,
		"jammed": false,
		"chamber_damaged": false,
		"mode": 0,
		"reserve": 0,
		"materials": 0,
		"add_ball_price": 80,
		"lucky_blast_price": 70,
		"shots_total": 0,
		"shots_delta": 0,
		"shots_delta_ok": true,
		"shots_delta_full": false,
		"buildable": 0,
	}
	for key in overrides.keys():
		state[key] = overrides[key]
	return state


func _snapshot(own: Dictionary = {}, history_points: int = 2) -> BattleSnapshot:
	var factions: Array = []
	for faction in range(4):
		var state: Dictionary = _faction_state(own if faction == 0 else {})
		state["faction_id"] = faction
		state["primary_id"] = faction + 1
		state["next_turret_id"] = faction + 1
		factions.append(state)
	return BattleSnapshot.create(120, 40, false, factions, {
		"points": history_points,
		"window_ticks": 60 * (history_points - 1),
		"full": history_points >= 31,
	})


func _state_for(personality: int, goal: int = 0, started: int = 0, profile: int = FactionAIState.PROFILE_VERSION) -> FactionAIState:
	var state := FactionAIState.new()
	state.begin_match(profile)
	state.controller_kind[0] = int(FactionAIState.Controller.AI)
	state.personality[0] = personality
	state.goal[0] = goal
	state.goal_started_tick[0] = started
	return state


# --- planner --------------------------------------------------------------

func _test_planner_goals(t: TestAssert) -> void:
	var snapshot: BattleSnapshot = _snapshot()
	var state: FactionAIState = _state_for(int(FactionAIState.Personality.ECONOMY))
	var plan: Dictionary = FactionAIPlanner.decide(snapshot, state, 0, 120)
	t.eq(int(plan.get("goal", -1)), int(FactionAIState.Goal.INVEST_BALL), "G5A2 economy picks ball investment when safe")
	t.gt(float(plan.get("score", 0.0)), 0.0, "G5A2 chosen goal has a positive score")
	t.that((plan.get("scores", {}) as Dictionary).has(int(FactionAIState.Goal.INVEST_BALL)), "G5A2 ball goal is reachable")

	var full: BattleSnapshot = _snapshot({"control_balls": 8})
	var full_plan: Dictionary = FactionAIPlanner.decide(full, state, 0, 120)
	t.that(not (full_plan.get("scores", {}) as Dictionary).has(int(FactionAIState.Goal.INVEST_BALL)), "G5A2 full ball rack excludes investment")
	t.neq(int(full_plan.get("goal", -1)), int(FactionAIState.Goal.INVEST_BALL), "G5A2 full ball rack does not choose investment")

	var built: BattleSnapshot = _snapshot({"aux_id": 5})
	var built_plan: Dictionary = FactionAIPlanner.decide(built, state, 0, 120)
	t.that(not (built_plan.get("scores", {}) as Dictionary).has(int(FactionAIState.Goal.BUILD_AUXILIARY)), "G5A2 built auxiliary excludes building")

	var dead: BattleSnapshot = _snapshot({"alive": false})
	var dead_plan: Dictionary = FactionAIPlanner.decide(dead, state, 0, 120)
	t.eq(str(dead_plan.get("reason", "")), "eliminated", "G5A2 eliminated faction plans nothing")

	var blind: BattleSnapshot = _snapshot({}, 0)
	var blind_plan: Dictionary = FactionAIPlanner.decide(blind, state, 0, 120)
	t.eq(str(blind_plan.get("reason", "")), "no_reachable_goal", "G5A2 missing history blocks decisions instead of faking calm")

	var ball_now: float = float(FactionAIPlanner.score_goal(snapshot, state, 0, int(FactionAIState.Goal.INVEST_BALL), 120).get("score", 0.0))
	var ball_later: BattleSnapshot = _snapshot({"control_balls": 6})
	var ball_later_score: float = float(FactionAIPlanner.score_goal(ball_later, state, 0, int(FactionAIState.Goal.INVEST_BALL), 120).get("score", 0.0))
	t.gt(ball_now, ball_later_score, "G5A2 ball investment has diminishing marginal value")
	t.eq(FactionAIPlanner.weights_for(int(FactionAIState.Personality.ECONOMY))[int(FactionAIState.Goal.PRODUCE)], 0.9, "G5A2 profile weights are the declared constants")


func _test_planner_hold_and_emergency(t: TestAssert) -> void:
	var economy: int = int(FactionAIState.Personality.ECONOMY)
	var snapshot: BattleSnapshot = _snapshot({"health_total": 336, "health_max_total": 560})
	# Frozen profile-2 hold/emergency semantics (old saves and comparisons).
	var holding: FactionAIState = _state_for(economy, int(FactionAIState.Goal.BUILD_AUXILIARY), 0, int(FactionAIState.PROFILE_M16A))
	holding.last_decision_tick[0] = 120
	var early: Dictionary = FactionAIPlanner.decide(snapshot, holding, 0, 120)
	t.eq(int(early.get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY), "G5A2 goal holds before the minimum hold time")
	t.that(not bool(early.get("switched", true)), "G5A2 held goal reports no switch")
	var later: Dictionary = FactionAIPlanner.decide(snapshot, holding, 0, 360)
	t.eq(int(later.get("goal", -1)), int(FactionAIState.Goal.INVEST_BALL), "G5A2 goal switches after the hold time")

	var threatened: BattleSnapshot = _snapshot({"health_total": 112, "health_max_total": 560})
	var investing: FactionAIState = _state_for(economy, int(FactionAIState.Goal.INVEST_BALL), 100, int(FactionAIState.PROFILE_M16A))
	investing.last_decision_tick[0] = 100
	var emergency: Dictionary = FactionAIPlanner.decide(threatened, investing, 0, 120)
	t.eq(int(emergency.get("goal", -1)), int(FactionAIState.Goal.PRODUCE), "G5A2 emergency abort returns to production")
	t.that(bool(emergency.get("switched", false)), "G5A2 emergency switch bypasses the hold time")


func _test_profile_scores(t: TestAssert) -> void:
	# Frozen profile 1 reference point: full health, one ball, zero resources,
	# equal territory, no pressure, usable history.
	var snapshot: BattleSnapshot = _snapshot({"control_balls": 1, "territory_cells": 120}, 2)
	for profile in [int(FactionAIState.PROFILE_LEGACY), int(FactionAIState.PROFILE_M16A), int(FactionAIState.PROFILE_VERSION)]:
		for personality in range(4):
			var state: FactionAIState = _state_for(personality, 0, 0, profile)
			var scores: Dictionary = {}
			for goal in range(4):
				var entry: Dictionary = FactionAIPlanner.score_goal(snapshot, state, 0, goal, 120)
				var value: float = float(entry.get("score", 0.0)) if bool(entry.get("ok", false)) else 0.0
				scores[FactionAIPlanner.goal_name(goal)] = snappedf(value, 0.001)
				t.that(value >= 0.0 and is_finite(value), "G5A2 profile score is finite and non-negative")
			print("[Profile] profile=%d personality=%d scores=%s" % [profile, personality, JSON.stringify(scores, "", true, true)])

	# The approved profile-2 correction: at full health, with one turret and no
	# materials, defense now prefers building (2.5 * 0.75 * 0.75 = 1.406) over
	# producing (1.0). Profile 1 keeps its frozen 0.956 < 1.0 ordering.
	var defense1: FactionAIState = _state_for(int(FactionAIState.Personality.DEFENSE), 0, 0, int(FactionAIState.PROFILE_LEGACY))
	var defense2: FactionAIState = _state_for(int(FactionAIState.Personality.DEFENSE), 0, 0, int(FactionAIState.PROFILE_M16A))
	var build1: float = float(FactionAIPlanner.score_goal(snapshot, defense1, 0, int(FactionAIState.Goal.BUILD_AUXILIARY), 120).get("score", 0.0))
	var build2: float = float(FactionAIPlanner.score_goal(snapshot, defense2, 0, int(FactionAIState.Goal.BUILD_AUXILIARY), 120).get("score", 0.0))
	var produce: float = float(FactionAIPlanner.score_goal(snapshot, defense2, 0, int(FactionAIState.Goal.PRODUCE), 120).get("score", 0.0))
	t.that(absf(build1 - 0.956) < 0.001, "G5A4 profile 1 defense build score is frozen")
	t.that(absf(build2 - 1.406) < 0.001, "G5A4 profile 2 defense build score is 1.406")
	t.gt(build2, produce, "G5A4 profile 2 defense builds before it is damaged")
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.DEFENSE), 2)[int(FactionAIState.Goal.BUILD_AUXILIARY)]), 2.5, "G5A4 profile 2 defense build weight is 2.5")
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.ASSAULT), 2)[int(FactionAIState.Goal.PRODUCE)]), 1.5, "G5A4 profile 2 leaves assault unchanged")
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.ECONOMY), 2)[int(FactionAIState.Goal.INVEST_BALL)]), 1.6, "G5A4 profile 2 leaves economy unchanged")
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.BLAST), 2)[int(FactionAIState.Goal.USE_BLAST)]), 1.7, "G5A4 profile 2 leaves blast weight unchanged")
	# Profile 3 (M1-6B): personality weights remain distinct, but build/upgrade
	# are no longer structurally excluded for non-DEFENSE personalities.
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.DEFENSE), 3)[int(FactionAIState.Goal.BUILD_AUXILIARY)]), 2.5, "M1-6B profile 3 keeps defense build weight 2.5")
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.ASSAULT), 3)[int(FactionAIState.Goal.BUILD_AUXILIARY)]), 1.45, "M1-6B profile 3 assault build weight")
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.ECONOMY), 3)[int(FactionAIState.Goal.BUILD_AUXILIARY)]), 1.25, "M1-6B profile 3 economy build weight")
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.BLAST), 3)[int(FactionAIState.Goal.BUILD_AUXILIARY)]), 1.30, "M1-6B profile 3 blast build weight")
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.DEFENSE), 3)[int(FactionAIState.Goal.UPGRADE_TURRET)]), 1.15, "M1-6B profile 3 defense upgrade weight")
	t.eq(float(FactionAIPlanner.weights_for(int(FactionAIState.Personality.ASSAULT), 2)[int(FactionAIState.Goal.BUILD_AUXILIARY)]), 0.8, "M1-6B profile 2 assault build weight stays frozen")


func _test_m16b_profile3_planner(t: TestAssert) -> void:
	var assault3: FactionAIState = _state_for(int(FactionAIState.Personality.ASSAULT), 0, 0, 3)
	var assault2: FactionAIState = _state_for(int(FactionAIState.Personality.ASSAULT), 0, 0, 2)
	# 1) Long empty inventory: upgrade is reachable (no aux prerequisite) but
	# must not win just because materials are affordable.
	var empty_inv: BattleSnapshot = _snapshot({
		"fire_mode": true, "fire_inventory": 0, "shots_delta": 0, "shots_delta_ok": true,
		"shots_delta_full": true, "upgrade_level_min": 0, "upgrade_cost": 30,
		"materials": 30, "aux_id": 0, "live_turrets": 1, "control_balls": 0,
		"mode": int(DevelopmentState.Mode.PRODUCTION),
	})
	var upgrade_empty: Dictionary = FactionAIPlanner.score_goal(
		empty_inv, assault3, 0, int(FactionAIState.Goal.UPGRADE_TURRET), 120)
	t.that(bool(upgrade_empty.get("ok", false)), "M1-6B p3 upgrade is reachable for primary before auxiliary")
	t.neq(str(upgrade_empty.get("reason", "")), "need_auxiliary", "M1-6B p3 removes need_auxiliary from upgrade evaluation")
	var produce_empty: Dictionary = FactionAIPlanner.score_goal(
		empty_inv, assault3, 0, int(FactionAIState.Goal.PRODUCE), 120)
	t.that(float(upgrade_empty.get("score", 0.0)) < float(produce_empty.get("score", 0.0)),
		"M1-6B p3 empty-inventory upgrade score stays below production")
	var plan_empty: Dictionary = FactionAIPlanner.decide(empty_inv, assault3, 0, 120)
	t.neq(int(plan_empty.get("goal", -1)), int(FactionAIState.Goal.UPGRADE_TURRET),
		"M1-6B p3 does not upgrade merely because 30 materials are affordable")

	# Old profile 2 keeps the frozen need_auxiliary rule on the same snapshot.
	var old_upgrade: Dictionary = FactionAIPlanner.score_goal(
		empty_inv, assault2, 0, int(FactionAIState.Goal.UPGRADE_TURRET), 120)
	t.that(not bool(old_upgrade.get("ok", true)), "M1-6B profile 2 still blocks upgrade without auxiliary")
	t.eq(str(old_upgrade.get("reason", "")), "need_auxiliary", "M1-6B profile 2 need_auxiliary reason preserved")

	# 2) Sufficient inventory + saturated firing: primary upgrades before aux.
	var full_inv: BattleSnapshot = _snapshot({
		"fire_mode": true, "fire_inventory": 1600, "shots_delta": 900, "shots_delta_ok": true,
		"shots_delta_full": true, "upgrade_level_min": 0, "upgrade_cost": 30,
		"materials": 30, "aux_id": 0, "live_turrets": 1, "control_balls": 0,
		"mode": int(DevelopmentState.Mode.PRODUCTION),
	})
	var plan_full: Dictionary = FactionAIPlanner.decide(full_inv, assault3, 0, 120)
	t.eq(int(plan_full.get("goal", -1)), int(FactionAIState.Goal.UPGRADE_TURRET),
		"M1-6B p3 stockpiled inventory + saturated firing picks primary upgrade before aux")
	t.that(bool(((plan_full.get("evaluations", {}) as Dictionary).get(int(FactionAIState.Goal.UPGRADE_TURRET), {}) as Dictionary).get("ok", false)),
		"M1-6B p3 primary upgrade evaluation is ok without an auxiliary")

	# 3) Lone threatened turret -> structural survival build for ASSAULT.
	var threatened: BattleSnapshot = _snapshot({
		"health_total": 224, "health_max_total": 560, "live_turrets": 1, "aux_id": 0,
		"territory_delta": -40, "territory_delta_ok": true,
		"fire_mode": true, "fire_inventory": 0, "shots_delta": 0, "shots_delta_ok": true,
		"upgrade_level_min": 0, "upgrade_cost": 30, "materials": 0,
	})
	var plan_threat: Dictionary = FactionAIPlanner.decide(threatened, assault3, 0, 120)
	t.eq(int(plan_threat.get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY),
		"M1-6B p3 lone threatened assault AI prioritizes survival building")
	t.that(bool(plan_threat.get("survival_override", false)), "M1-6B p3 survival override explains threatened build")
	var plan_old_threat: Dictionary = FactionAIPlanner.decide(threatened, assault2, 0, 120)
	t.neq(int(plan_old_threat.get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY),
		"M1-6B profile 2 assault still does not force survival building")

	# 4) Calm healthy single turret does not make every AI build immediately.
	var calm: BattleSnapshot = _snapshot({
		"health_total": 560, "health_max_total": 560, "live_turrets": 1, "aux_id": 0,
		"territory_cells": 120, "territory_delta": 0, "territory_delta_ok": true,
		"fire_mode": true, "fire_inventory": 0, "shots_delta": 0, "shots_delta_ok": true,
		"upgrade_level_min": 0, "upgrade_cost": 30, "materials": 0,
	})
	var plan_calm: Dictionary = FactionAIPlanner.decide(calm, assault3, 0, 120)
	t.neq(int(plan_calm.get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY),
		"M1-6B p3 calm healthy assault AI does not blindly build")
	# Leading territory raises single-turret build value.
	var leading: BattleSnapshot = _snapshot({
		"health_total": 560, "health_max_total": 560, "live_turrets": 1, "aux_id": 0,
		"territory_cells": 600, "territory_delta": 0, "territory_delta_ok": true,
		"fire_mode": true, "fire_inventory": 0, "shots_delta": 0, "shots_delta_ok": true,
		"upgrade_level_min": 0, "upgrade_cost": 30, "materials": 0,
	})
	var build_calm: float = float(FactionAIPlanner.score_goal(calm, assault3, 0, int(FactionAIState.Goal.BUILD_AUXILIARY), 120).get("score", 0.0))
	var build_lead: float = float(FactionAIPlanner.score_goal(leading, assault3, 0, int(FactionAIState.Goal.BUILD_AUXILIARY), 120).get("score", 0.0))
	t.gt(build_lead, build_calm, "M1-6B p3 leading single-turret faction values survival build more")

	# 5) Primary destroyed, auxiliary alive: auxiliary remains a valid upgrade.
	var aux_only: BattleSnapshot = _snapshot({
		"fire_mode": true, "fire_inventory": 1600, "shots_delta": 900, "shots_delta_ok": true,
		"shots_delta_full": true, "upgrade_level_min": 0, "upgrade_cost": 30,
		"materials": 30, "aux_id": 5, "live_turrets": 1, "primary_health": 0,
		"aux_health": 90, "aux_max_health": 90, "health_total": 90, "health_max_total": 90,
	})
	var plan_aux: Dictionary = FactionAIPlanner.decide(aux_only, assault3, 0, 120)
	t.eq(int(plan_aux.get("goal", -1)), int(FactionAIState.Goal.UPGRADE_TURRET),
		"M1-6B p3 primary destroyed / aux alive still evaluates upgrade")

	# 6) Accumulation commitment: do not bounce out of RESERVE/CONSTRUCTION and
	# back just because PRODUCE briefly scores higher after the hold window.
	var reserve_snap: BattleSnapshot = _snapshot({
		"health_total": 560, "health_max_total": 560, "live_turrets": 1, "aux_id": 0,
		"territory_cells": 120, "territory_delta": 0, "territory_delta_ok": true,
		"mode": int(DevelopmentState.Mode.RESERVE), "reserve": 0,
		"fire_mode": true, "fire_inventory": 0, "shots_delta": 0, "shots_delta_ok": true,
		"upgrade_level_min": 0, "upgrade_cost": 30, "materials": 0,
	})
	var blast_state: FactionAIState = _state_for(int(FactionAIState.Personality.BLAST), int(FactionAIState.Goal.USE_BLAST), 0, 3)
	blast_state.last_decision_tick[0] = 120
	var blast_plan: Dictionary = FactionAIPlanner.decide(reserve_snap, blast_state, 0, 600)
	t.eq(int(blast_plan.get("goal", -1)), int(FactionAIState.Goal.USE_BLAST),
		"M1-6B p3 commitment keeps reserve accumulation goal instead of oscillating to PRODUCE")
	t.that(str(blast_plan.get("reason", "")).contains("commitment=accumulation"), "M1-6B p3 commitment is visible in plan reason")
	var build_snap: BattleSnapshot = _snapshot({
		"health_total": 560, "health_max_total": 560, "live_turrets": 1, "aux_id": 0,
		"territory_cells": 120, "territory_delta": 0, "territory_delta_ok": true,
		"mode": int(DevelopmentState.Mode.CONSTRUCTION), "materials": 0,
		"fire_mode": true, "fire_inventory": 0, "shots_delta": 0, "shots_delta_ok": true,
		"upgrade_level_min": 0, "upgrade_cost": 30,
	})
	var build_state: FactionAIState = _state_for(int(FactionAIState.Personality.ASSAULT), int(FactionAIState.Goal.BUILD_AUXILIARY), 0, 3)
	build_state.last_decision_tick[0] = 120
	var build_plan: Dictionary = FactionAIPlanner.decide(build_snap, build_state, 0, 600)
	t.eq(int(build_plan.get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY),
		"M1-6B p3 commitment keeps construction goal while accumulating materials")
	# Emergency may still abort the accumulation immediately.
	var emergency_snap: BattleSnapshot = _snapshot({
		"health_total": 112, "health_max_total": 560, "live_turrets": 1, "aux_id": 0,
		"territory_cells": 120, "territory_delta": 0, "territory_delta_ok": true,
		"mode": int(DevelopmentState.Mode.RESERVE), "reserve": 0,
		"fire_mode": true, "fire_inventory": 0, "shots_delta": 0, "shots_delta_ok": true,
		"upgrade_level_min": 0, "upgrade_cost": 30, "materials": 0,
	})
	var emergency_plan: Dictionary = FactionAIPlanner.decide(emergency_snap, blast_state, 0, 600)
	t.neq(int(emergency_plan.get("goal", -1)), int(FactionAIState.Goal.USE_BLAST),
		"M1-6B p3 emergency still aborts reserve accumulation")
	# Emergency-entry hysteresis: after aborting to PRODUCE, do not re-enter
	# BLAST under the same emergency condition just 5 seconds later.
	var bounce_snap: BattleSnapshot = _snapshot({
		"health_total": 560, "health_max_total": 560, "live_turrets": 1, "aux_id": 5,
		"territory_cells": 40, "territory_delta": 0, "territory_delta_ok": true,
		"chamber_damaged": true, "mode": int(DevelopmentState.Mode.PRODUCTION),
		"reserve": 0, "fire_mode": true, "fire_inventory": 0, "shots_delta": 0,
		"shots_delta_ok": true, "upgrade_level_min": 0, "upgrade_cost": 30, "materials": 0,
	})
	var produce_state: FactionAIState = _state_for(int(FactionAIState.Personality.BLAST), int(FactionAIState.Goal.PRODUCE), 0, 3)
	produce_state.last_decision_tick[0] = 120
	var bounce_plan: Dictionary = FactionAIPlanner.decide(bounce_snap, produce_state, 0, 600)
	t.eq(int(bounce_plan.get("goal", -1)), int(FactionAIState.Goal.PRODUCE),
		"M1-6B p3 emergency entry hysteresis blocks bounce back into investment")
	t.that(str(bounce_plan.get("reason", "")).contains("emergency_entry_blocked"), "M1-6B p3 emergency block visible in reason")


func _test_m16b_flood_decision(t: TestAssert) -> void:
	var cap: int = GameConfig.get_faction_fire_inventory_cap()
	var normal_snap: BattleSnapshot = _snapshot({
		"health_total": 560, "health_max_total": 560, "territory_delta": 0,
		"territory_delta_ok": true, "chamber_damaged": false,
	})
	var none: Dictionary = FactionAIPlanner.flood_decision(normal_snap, 0, 512, 1400, cap, 0.0)
	t.that(not bool(none.get("ok", true)), "M1-6B flood waits when fan has no non-allied value")
	t.eq(str(none.get("reason", "")), "no_target", "M1-6B flood no-target reason")
	var early: Dictionary = FactionAIPlanner.flood_decision(normal_snap, 0, 120, 400, cap, 0.8)
	t.that(not bool(early.get("ok", true)), "M1-6B flood does not release premature low inventory without threat")
	t.eq(str(early.get("reason", "")), "wait", "M1-6B flood low-inventory reason")
	var old_threshold_bad_dir: Dictionary = FactionAIPlanner.flood_decision(normal_snap, 0, 307, 1024, cap, 0.1)
	t.that(not bool(old_threshold_bad_dir.get("ok", true)), "M1-6B flood waits at old 1024 threshold when direction value is weak")
	var normal: Dictionary = FactionAIPlanner.flood_decision(normal_snap, 0, 307, 1024, cap, 0.5)
	t.that(bool(normal.get("ok", false)), "M1-6B flood releases normal ratio with good fan")
	t.eq(str(normal.get("reason", "")), "normal_value", "M1-6B flood normal-value reason")
	var high: Dictionary = FactionAIPlanner.flood_decision(normal_snap, 0, 430, 1434, cap, 0.2)
	t.that(bool(high.get("ok", false)), "M1-6B flood releases high inventory with moderate fan")
	t.eq(str(high.get("reason", "")), "stockpile_value", "M1-6B flood stockpile-value reason")
	var overflow: Dictionary = FactionAIPlanner.flood_decision(normal_snap, 0, 512, 1890, cap, 0.05)
	t.that(bool(overflow.get("ok", false)), "M1-6B flood overflow guard fires before stockpile waste")
	t.eq(str(overflow.get("reason", "")), "overflow_guard", "M1-6B flood overflow reason")
	var overflow_ally: Dictionary = FactionAIPlanner.flood_decision(normal_snap, 0, 512, 2000, cap, 0.0)
	t.that(not bool(overflow_ally.get("ok", true)), "M1-6B high inventory still does not dump into ally-only fan")
	var threatened_snap: BattleSnapshot = _snapshot({
		"health_total": 280, "health_max_total": 560, "territory_delta": -40,
		"territory_delta_ok": true, "chamber_damaged": false,
	})
	var emergency: Dictionary = FactionAIPlanner.flood_decision(threatened_snap, 0, 92, 307, cap, 0.1)
	t.that(bool(emergency.get("ok", false)), "M1-6B emergency releases below old 1024 threshold")
	t.eq(str(emergency.get("reason", "")), "emergency_threatened", "M1-6B threatened emergency reason")
	var severe_snap: BattleSnapshot = _snapshot({
		"health_total": 112, "health_max_total": 560, "territory_delta": 0,
		"territory_delta_ok": true, "chamber_damaged": false,
	})
	var severe: Dictionary = FactionAIPlanner.flood_decision(severe_snap, 0, 43, 144, cap, 0.1)
	t.that(bool(severe.get("ok", false)), "M1-6B severe emergency allows lower stock ratio")
	t.eq(str(severe.get("reason", "")), "emergency_severe", "M1-6B severe emergency reason")
	var tiny: Dictionary = FactionAIPlanner.flood_decision(severe_snap, 0, 20, 67, cap, 1.0)
	t.that(not bool(tiny.get("ok", true)), "M1-6B flood refuses too-small planned amount")
	t.eq(str(tiny.get("reason", "")), "too_small", "M1-6B flood too-small reason")


func _test_personalities(t: TestAssert) -> void:
	var shared: BattleSnapshot = _snapshot({
		"health_total": 336,
		"health_max_total": 560,
		"territory_cells": 60,
	})
	var expected: Dictionary = {
		int(FactionAIState.Personality.ASSAULT): int(FactionAIState.Goal.PRODUCE),
		int(FactionAIState.Personality.ECONOMY): int(FactionAIState.Goal.INVEST_BALL),
		int(FactionAIState.Personality.BLAST): int(FactionAIState.Goal.USE_BLAST),
		int(FactionAIState.Personality.DEFENSE): int(FactionAIState.Goal.BUILD_AUXILIARY),
	}
	for personality in expected.keys():
		# Historical personality baseline uses frozen profile 2; profile 3's
		# single-turret survival priority is covered by the M1-6B tests.
		var state: FactionAIState = _state_for(personality, 0, 0, int(FactionAIState.PROFILE_M16A))
		var plan: Dictionary = FactionAIPlanner.decide(shared, state, 0, 120)
		t.eq(int(plan.get("goal", -1)), int(expected[personality]), "G5A2 personality %d has a distinct first choice" % personality)


# --- persisted state ------------------------------------------------------

func _test_state_validation(t: TestAssert) -> void:
	var state := FactionAIState.new()
	state.begin_match()
	state.controller_kind[1] = int(FactionAIState.Controller.HUMAN)
	state.personality[2] = int(FactionAIState.Personality.DEFENSE)
	state.goal[3] = int(FactionAIState.Goal.BUILD_AUXILIARY)
	state.goal_started_tick[3] = 120
	state.last_decision_tick[3] = 180
	state.last_failed_action[3] = int(FactionAIState.Action.BUILD_AUXILIARY)
	state.retry_after_tick[3] = 780
	var exported: Dictionary = state.export_state()
	t.that(bool(FactionAIState.validate_state(exported, 900).get("ok", false)), "G5A2 ai_state validates")
	var restored := FactionAIState.new()
	t.that(restored.import_state(exported, 900), "G5A2 ai_state imports")
	t.eq(_json(restored.export_state()), _json(exported), "G5A2 ai_state round-trips")

	var bad_controller: Dictionary = exported.duplicate(true)
	bad_controller["controller_kind"][0] = 9
	t.that(not bool(FactionAIState.validate_state(bad_controller).get("ok", true)), "G5A2 bad controller is rejected")
	var bad_persona: Dictionary = exported.duplicate(true)
	bad_persona["personality"][0] = 9
	t.that(not bool(FactionAIState.validate_state(bad_persona).get("ok", true)), "G5A2 bad personality is rejected")
	var bad_goal: Dictionary = exported.duplicate(true)
	bad_goal["goal"][0] = 9
	t.that(not bool(FactionAIState.validate_state(bad_goal).get("ok", true)), "G5A2 bad goal is rejected")
	var bad_tick: Dictionary = exported.duplicate(true)
	bad_tick["last_decision_tick"][0] = 121
	t.that(not bool(FactionAIState.validate_state(bad_tick).get("ok", true)), "G5A2 off-boundary decision tick is rejected")
	var ahead: Dictionary = exported.duplicate(true)
	ahead["last_decision_tick"][0] = 600
	t.that(not bool(FactionAIState.validate_state(ahead, 300).get("ok", true)), "G5A2 decision ahead of the match is rejected")
	var bad_start: Dictionary = exported.duplicate(true)
	bad_start["goal_started_tick"][3] = 1000
	t.that(not bool(FactionAIState.validate_state(bad_start, 900).get("ok", true)), "G5A2 goal start ahead of the match is rejected")
	# A controller switch sets a newer goal start without a decision; this is a
	# valid state and must survive save/restore.
	var switched_state: Dictionary = exported.duplicate(true)
	switched_state["goal_started_tick"][0] = 240
	switched_state["last_decision_tick"][0] = 180
	t.that(bool(FactionAIState.validate_state(switched_state, 300).get("ok", false)), "G5A2 controller switch may precede the next decision")
	var bad_profile: Dictionary = exported.duplicate(true)
	bad_profile["profile_version"] = 9
	t.that(not bool(FactionAIState.validate_state(bad_profile).get("ok", true)), "G5A2 unknown profile version is rejected")
	# Profile 2 owns the persisted blast recovery; missing or out-of-bound values
	# are rejected instead of being silently invented or clamped.
	var missing_recovery: Dictionary = exported.duplicate(true)
	missing_recovery.erase("blast_recovery_until_tick")
	t.that(not bool(FactionAIState.validate_state(missing_recovery).get("ok", true)), "G5A4 profile 2 rejects a missing blast recovery")
	var far_recovery: Dictionary = exported.duplicate(true)
	far_recovery["blast_recovery_until_tick"][0] = 5000
	t.that(not bool(FactionAIState.validate_state(far_recovery, 900).get("ok", true)), "G5A4 profile 2 rejects an out-of-bound blast recovery")
	var legacy_profile: Dictionary = exported.duplicate(true)
	legacy_profile["profile_version"] = int(FactionAIState.PROFILE_LEGACY)
	legacy_profile.erase("blast_recovery_until_tick")
	t.that(bool(FactionAIState.validate_state(legacy_profile, 900).get("ok", false)), "G5A4 profile 1 without a recovery field still validates")
	var legacy_fake: Dictionary = exported.duplicate(true)
	legacy_fake["profile_version"] = int(FactionAIState.PROFILE_LEGACY)
	legacy_fake["blast_recovery_until_tick"] = [600, 0, 0, 0]
	t.that(not bool(FactionAIState.validate_state(legacy_fake, 900).get("ok", true)), "G5A4 profile 1 cannot carry a blast recovery")
	var legacy_zero: Dictionary = exported.duplicate(true)
	legacy_zero["profile_version"] = int(FactionAIState.PROFILE_LEGACY)
	legacy_zero["blast_recovery_until_tick"] = [0, 0, 0, 0]
	t.that(bool(FactionAIState.validate_state(legacy_zero, 900).get("ok", false)), "G5A4 profile 1 accepts an explicit zero recovery")
	var legacy_null: Dictionary = exported.duplicate(true)
	legacy_null["profile_version"] = int(FactionAIState.PROFILE_LEGACY)
	legacy_null["blast_recovery_until_tick"] = null
	t.that(not bool(FactionAIState.validate_state(legacy_null, 900).get("ok", true)), "G5A4 profile 1 rejects an explicit null recovery")
	var legacy_wrong: Dictionary = exported.duplicate(true)
	legacy_wrong["profile_version"] = int(FactionAIState.PROFILE_LEGACY)
	legacy_wrong["blast_recovery_until_tick"] = "0"
	t.that(not bool(FactionAIState.validate_state(legacy_wrong, 900).get("ok", true)), "G5A4 profile 1 rejects a wrong recovery type")
	var profile2_null: Dictionary = exported.duplicate(true)
	profile2_null["blast_recovery_until_tick"] = null
	t.that(not bool(FactionAIState.validate_state(profile2_null, 900).get("ok", true)), "G5A4 profile 2 rejects an explicit null recovery")
	var null_import = FactionAIState.new()
	t.that(not null_import.import_state(legacy_null, 900), "G5A4 explicit null recovery cannot import")
	t.eq(int(null_import.blast_recovery_until_tick[0]), 0, "G5A4 failed import leaves the recovery at zero")
	var profile2_zero: Dictionary = exported.duplicate(true)
	profile2_zero["blast_recovery_until_tick"] = [0, 0, 0, 0]
	t.that(bool(FactionAIState.validate_state(profile2_zero, 900).get("ok", false)), "G5A4 profile 2 accepts a zero recovery")
	var profile2_valid: Dictionary = exported.duplicate(true)
	profile2_valid["blast_recovery_until_tick"] = [600, 0, 0, 0]
	t.that(bool(FactionAIState.validate_state(profile2_valid, 900).get("ok", false)), "G5A4 profile 2 accepts an active recovery")

	# Old saves without ai_state restore as SCRIPT, never AI.
	var legacy := FactionAIState.new()
	legacy.begin_match()
	t.that(not legacy.is_ai(0), "G5A2 default controller is SCRIPT")
	t.that(legacy.is_script(0), "G5A2 SCRIPT is the historical default")


# --- integration ----------------------------------------------------------

func _test_blast_recovery_rules(t: TestAssert) -> void:
	var snapshot: BattleSnapshot = _snapshot({"territory_cells": 40})
	var state: FactionAIState = _state_for(int(FactionAIState.Personality.BLAST), int(FactionAIState.Goal.USE_BLAST), 120)
	state.note_decision(0, 120)
	state.note_blast_recovery(0, 600)
	var blocked: Dictionary = FactionAIPlanner.score_goal(snapshot, state, 0, int(FactionAIState.Goal.USE_BLAST), 300)
	t.that(not bool(blocked.get("ok", true)), "G5A4 recovery excludes the blast goal")
	t.eq(str(blocked.get("reason", "")), "blast_recovery", "G5A4 recovery reports its own reason")
	var plan: Dictionary = FactionAIPlanner.decide(snapshot, state, 0, 300)
	t.neq(int(plan.get("goal", -1)), int(FactionAIState.Goal.USE_BLAST), "G5A4 recovery switches away from blast")
	var after: Dictionary = FactionAIPlanner.score_goal(snapshot, state, 0, int(FactionAIState.Goal.USE_BLAST), 700)
	t.that(bool(after.get("ok", false)), "G5A4 recovery expires after its persisted tick")

	var legacy: FactionAIState = _state_for(int(FactionAIState.Personality.BLAST), int(FactionAIState.Goal.USE_BLAST), 120, int(FactionAIState.PROFILE_LEGACY))
	legacy.blast_recovery_until_tick[0] = 600
	var legacy_score: Dictionary = FactionAIPlanner.score_goal(snapshot, legacy, 0, int(FactionAIState.Goal.USE_BLAST), 300)
	t.that(bool(legacy_score.get("ok", false)), "G5A4 profile 1 ignores a blast recovery field")
	legacy.note_blast_recovery(0, 900)
	t.eq(int(legacy.blast_recovery_until_tick[0]), 0, "G5A4 profile 1 never writes a blast recovery")

	var exported: Dictionary = state.export_state()
	t.eq(int(exported["blast_recovery_until_tick"][0]), 600, "G5A4 blast recovery is exported")
	var restored := FactionAIState.new()
	t.that(restored.import_state(exported, 900), "G5A4 blast recovery imports")
	t.eq(int(restored.blast_recovery_until_tick[0]), 600, "G5A4 blast recovery round-trips")


func _test_alternating_backoff(t: TestAssert) -> void:
	var state := FactionAIState.new()
	state.begin_match(int(FactionAIState.PROFILE_VERSION))
	state.note_failure(0, int(FactionAIState.Action.SWITCH_RESERVE), 700, 100)
	# A different action fails later with a later retry. It must not steal the
	# active slot and silently release the switch backoff at tick 300.
	state.note_failure(0, int(FactionAIState.Action.BUY_BALL), 800, 200)
	t.eq(int(state.last_failed_action[0]), int(FactionAIState.Action.SWITCH_RESERVE), "G5A4 alternate failure keeps the active slot")
	t.eq(int(state.retry_after_tick[0]), 700, "G5A4 alternate failure cannot shorten the active retry")
	t.that(state.failure_blocks(0, int(FactionAIState.Action.SWITCH_RESERVE), 300), "G5A4 switch backoff survives an alternate failure")
	# The same action may extend its own retry.
	state.note_failure(0, int(FactionAIState.Action.SWITCH_RESERVE), 900, 300)
	t.eq(int(state.retry_after_tick[0]), 900, "G5A4 same-action failure extends its retry")
	# Once expired, another action can take the slot.
	state.note_failure(0, int(FactionAIState.Action.BUY_BALL), 1500, 1000)
	t.eq(int(state.last_failed_action[0]), int(FactionAIState.Action.BUY_BALL), "G5A4 expired slot accepts a different action")
	t.eq(int(state.retry_after_tick[0]), 1500, "G5A4 expired slot stores the new retry")


func _test_accumulate_and_buy(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 0, 0), "G5A2 accumulate fixture imports")
	_set_ai(0, int(FactionAIState.Personality.ECONOMY))
	var round_data: Dictionary = await _wait_ai_round()
	t.that(not round_data.is_empty(), "G5A2 AI completed a decision round")
	var entry: Dictionary = _round_entry(round_data, 0)
	t.eq(int(entry.get("goal", -1)), int(FactionAIState.Goal.INVEST_BALL), "G5A2 economy goal is ball investment")
	t.eq(int(entry.get("action", -1)), int(FactionAIState.Action.NONE), "G5A2 no purchase while accumulating")
	t.eq(_main.runtime.chambers[0].balls.size(), 1, "G5A2 accumulating did not add a ball")

	# Reaching the real price buys exactly once and charges the real price.
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 80, 0), "G5A2 funded fixture imports")
	var funded: Dictionary = await _wait_ai_round()
	var funded_entry: Dictionary = _round_entry(funded, 0)
	t.eq(int(funded_entry.get("action", -1)), int(FactionAIState.Action.BUY_BALL), "G5A2 funded AI buys a ball")
	t.eq(_main.runtime.chambers[0].balls.size(), 2, "G5A2 purchase adds one ball")
	t.that(_main.runtime.development.reserve_balance(0) < 80, "G5A2 purchase charges 80")
	t.eq(int(funded_entry.get("goal", -1)), int(FactionAIState.Goal.INVEST_BALL), "G5A2 goal stays on investment after buying")

	# A historical 50/100 save must use 50, not a hardcoded 80.
	t.that(_main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.RESERVE), 0, 0, 0],
		"reserve_balances": [50, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 50,
		"lucky_blast_price": 100,
	}), "G5A2 historical price fixture imports")
	_main._apply_development_derived(0)
	var cheap: Dictionary = await _wait_ai_round()
	t.eq(int(_round_entry(cheap, 0).get("action", -1)), int(FactionAIState.Action.BUY_BALL), "G5A2 buys at the historical 50 price")
	t.that(_main.runtime.development.reserve_balance(0) < 50, "G5A2 historical price charges 50")


func _test_exclusions(t: TestAssert) -> void:
	await _start_dev(t)
	var chamber: ControlChamber = _main.runtime.chambers[0]
	while chamber.balls.size() < GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
		t.that(chamber.add_control_ball_for_purchase(), "G5A2 fills the ball rack")
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 100, 0), "G5A2 full-rack fixture imports")
	_set_ai(0, int(FactionAIState.Personality.ECONOMY))
	var round_data: Dictionary = await _wait_ai_round()
	var entry: Dictionary = _round_entry(round_data, 0)
	t.neq(int(entry.get("goal", -1)), int(FactionAIState.Goal.INVEST_BALL), "G5A2 full rack never selects investment")
	t.neq(int(entry.get("action", -1)), int(FactionAIState.Action.BUY_BALL), "G5A2 full rack never buys")
	t.eq(chamber.balls.size(), 8, "G5A2 full rack stays at eight")

	# Diminishing value, not a hidden ban: at six balls the same economy AI
	# prefers production even with enough reserve for one more ball.
	_main.set_faction_controller(0, int(FactionAIState.Controller.SCRIPT))
	chamber.balls.pop_back()
	chamber.balls.pop_back()
	t.eq(chamber.balls.size(), 6, "G5A2 six-ball fixture is set")
	_set_ai(0, int(FactionAIState.Personality.ECONOMY))
	var six_round: Dictionary = await _wait_ai_round()
	t.neq(int(_round_entry(six_round, 0).get("goal", -1)), int(FactionAIState.Goal.INVEST_BALL), "G5A2 six balls makes further investment unattractive")
	t.eq(chamber.balls.size(), 6, "G5A2 six-ball rack does not buy again")

	# Build once directly, then ensure no repeat build decision.
	_main.set_faction_controller(0, int(FactionAIState.Controller.SCRIPT))
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G5A2 build fixture enters construction")
	t.that(_main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [50, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	}), "G5A2 build fixture imports materials")
	_main._apply_development_derived(0)
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(_main._try_build_auxiliary(0, cell), "G5A2 build fixture builds once")
	_set_ai(0, int(FactionAIState.Personality.DEFENSE))
	var built_round: Dictionary = await _wait_ai_round()
	t.neq(int(_round_entry(built_round, 0).get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY), "G5A2 built faction stops choosing building")
	t.eq(_main.runtime.combat_turrets.size(), 5, "G5A2 no second auxiliary appears")


func _test_defense_build_at_full_health(t: TestAssert) -> void:
	await _start_dev(t)
	_set_ai(0, int(FactionAIState.Personality.DEFENSE))
	t.eq(int(_main.runtime.ai_state.profile_version), int(FactionAIState.PROFILE_VERSION), "G5A4 AI lab starts on profile 2")
	var first: Dictionary = await _wait_ai_round()
	var first_entry: Dictionary = _round_entry(first, 0)
	t.eq(int(first_entry.get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY), "G5A4 full-health defense chooses building")
	t.eq(int(_main.runtime.development.mode(0)), int(DevelopmentState.Mode.CONSTRUCTION), "G5A4 full-health defense enters construction")
	t.eq(int(_main.runtime.turrets[0].health), int(_main.runtime.turrets[0].max_health), "G5A4 defense is undamaged before building")
	t.that(_import(int(DevelopmentState.Mode.CONSTRUCTION), 0, 50), "G5A4 defense fixture imports materials")
	var second: Dictionary = await _wait_ai_round()
	var second_entry: Dictionary = _round_entry(second, 0)
	t.eq(int(second_entry.get("action", -1)), int(FactionAIState.Action.BUILD_AUXILIARY), "G5A4 defense builds with materials")
	t.that(bool(second_entry.get("ok", false)), "G5A4 defense build succeeds")
	t.eq(_main.runtime.combat_turrets.size(), 5, "G5A4 defense auxiliary exists")
	t.eq(int(_main.runtime.development.mode(0)), int(DevelopmentState.Mode.PRODUCTION), "G5A4 build returns defense to production")
	var third: Dictionary = await _wait_ai_round()
	t.neq(int(_round_entry(third, 0).get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY), "G5A4 built defense re-evaluates its goal")


func _test_blast_recovery_execution(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 200, 0), "G5A4 blast fixture imports reserve")
	_set_ai(0, int(FactionAIState.Personality.BLAST))
	# Start the faction on the blast goal so the executor takes the purchase path;
	# the planner still owns the next decision and must honour the recovery.
	_main.runtime.ai_state.goal[0] = int(FactionAIState.Goal.USE_BLAST)
	_main.runtime.ai_state.goal_started_tick[0] = _main.match_tick
	_main.runtime.ai_state.last_decision_tick[0] = _main.match_tick
	var first: Dictionary = await _wait_ai_round()
	var first_entry: Dictionary = _round_entry(first, 0)
	t.eq(int(first_entry.get("action", -1)), int(FactionAIState.Action.BUY_BLAST), "G5A4 blast buys on the blast goal")
	t.gt(int(first_entry.get("changed_cells", 0)), 0, "G5A4 blast changes territory")
	var recovery: int = int(_main.runtime.ai_state.blast_recovery_until_tick[0])
	t.gt(recovery, int(first.get("tick", 0)) + 1700, "G5A4 successful blast opens a 30-second recovery")
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 200, 0), "G5A4 blast fixture refills reserve")
	var second: Dictionary = await _wait_ai_round()
	var second_entry: Dictionary = _round_entry(second, 0)
	t.neq(int(second_entry.get("goal", -1)), int(FactionAIState.Goal.USE_BLAST), "G5A4 recovery keeps the blast goal out")
	t.neq(int(second_entry.get("action", -1)), int(FactionAIState.Action.BUY_BLAST), "G5A4 recovery blocks a second immediate blast")
	t.gte(int(_main.runtime.development.reserve_balance(0)), 200, "G5A4 recovery did not charge a second blast")


func _test_failure_backoff(t: TestAssert) -> void:
	await _start_dev(t)
	# No own cells -> the site scan legitimately returns no candidate.
	var field: Battlefield = _main.runtime.battlefield
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			field.owners[x][y] = 1
	field.rebuild_owner_counts()
	_set_ai(0, int(FactionAIState.Personality.DEFENSE))
	var setup_ok: bool = _main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [50, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	})
	t.that(setup_ok, "G5A2 backoff fixture imports materials")
	_main._apply_development_derived(0)
	# A damaged primary makes a defensive build the best goal.
	var primary: Turret = _main.runtime.turrets[0]
	primary.take_damage(int(primary.max_health * 0.7))
	var round_data: Dictionary = await _wait_ai_round()
	var entry: Dictionary = _round_entry(round_data, 0)
	t.eq(int(entry.get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY), "G5A2 defense chooses building")
	t.that(not bool(entry.get("ok", true)), "G5A2 no-site build fails")
	t.eq(int(_main.runtime.ai_state.last_failed_action[0]), int(FactionAIState.Action.BUILD_AUXILIARY), "G5A2 failure is recorded")
	t.gt(int(_main.runtime.ai_state.retry_after_tick[0]), int(round_data.get("tick", 0)), "G5A2 failure sets a retry tick")
	var retry_tick: int = int(_main.runtime.ai_state.retry_after_tick[0])
	var follow_up: Dictionary = await _wait_ai_round()
	t.neq(int(_round_entry(follow_up, 0).get("goal", -1)), int(FactionAIState.Goal.BUILD_AUXILIARY), "G5A2 backoff excludes building")
	t.eq(int(_main.runtime.ai_state.retry_after_tick[0]), retry_tick, "G5A2 backoff is bounded, not extended every round")


func _test_control_ownership(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 80, 0), "G5A2 ownership fixture imports")
	t.that(_main.set_faction_controller(0, int(FactionAIState.Controller.AI)), "G5A2 controller becomes AI")
	t.that(not _main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), int(FactionAIState.Controller.HUMAN)), "G5A2 human input cannot steer an AI faction")
	t.that(not _main._buy_add_ball(0, int(FactionAIState.Controller.SCRIPT)), "G5A2 script input cannot steer an AI faction")
	t.that(_main._buy_add_ball(0, int(FactionAIState.Controller.AI)), "G5A2 AI input can act on its own faction")
	t.eq(_main.runtime.chambers[0].balls.size(), 2, "G5A2 AI purchase applied")

	_main.runtime.ai_state.goal[0] = int(FactionAIState.Goal.BUILD_AUXILIARY)
	t.that(_main.set_faction_controller(0, int(FactionAIState.Controller.HUMAN)), "G5A2 controller becomes human")
	t.eq(int(_main.runtime.ai_state.goal[0]), int(FactionAIState.Goal.PRODUCE), "G5A2 control switch cancels the plan")
	t.that(not _main._buy_add_ball(0, int(FactionAIState.Controller.AI)), "G5A2 AI cannot act on a human faction")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE), int(FactionAIState.Controller.HUMAN)), "G5A2 human input can act on its faction")

	# SCRIPT keeps the historical manual path but still rejects AI.
	t.that(_main.set_faction_controller(0, int(FactionAIState.Controller.SCRIPT)), "G5A2 controller returns to SCRIPT")
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 80, 0), "G5A2 script fixture refills the reserve")
	t.that(_main._buy_add_ball(0, int(FactionAIState.Controller.SCRIPT)), "G5A2 script path can still buy")
	t.that(not _main._buy_add_ball(0, int(FactionAIState.Controller.AI)), "G5A2 AI cannot seize a scripted faction")
	var switch_export: Dictionary = _main.runtime.ai_state.export_state()
	t.that(bool(FactionAIState.validate_state(switch_export, _main.match_tick).get("ok", false)), "G5A2 post-switch state still validates")


func _test_control_entry_points(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [50, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	}), "G5A2 entry fixture imports construction")
	_main._apply_development_derived(0)
	t.that(_main._try_build_auxiliary(0, _main._find_default_construction_cell(0)), "G5A2 entry fixture builds an auxiliary")
	var before_switch: int = int(_main.runtime.selected_next_turret.get(0, 0))
	t.that(_main.set_faction_controller(0, int(FactionAIState.Controller.AI)), "G5A2 entry fixture sets AI")
	_main._switch_next_turret(0, int(FactionAIState.Controller.HUMAN))
	t.eq(int(_main.runtime.selected_next_turret.get(0, 0)), before_switch, "G5A2 human HUD cannot switch an AI faction's next turret")
	_main._switch_next_turret(0, int(FactionAIState.Controller.AI))
	t.neq(int(_main.runtime.selected_next_turret.get(0, 0)), before_switch, "G5A2 AI can switch its own next turret")

	t.that(_main.runtime.development.import_state({
		"modes": [0, int(DevelopmentState.Mode.CONSTRUCTION), 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [0, 50, 0, 0],
		"auxiliary_ids": [5, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	}), "G5A2 entry fixture imports a second builder")
	for faction in range(4):
		_main._apply_development_derived(faction)
	t.that(_main.set_faction_controller(1, int(FactionAIState.Controller.AI)), "G5A2 second builder is AI")
	_main._begin_construction_placement(1, int(FactionAIState.Controller.HUMAN))
	t.eq(_main._construction_faction, -1, "G5A2 human HUD cannot open an AI construction preview")
	t.that(_main.set_faction_controller(1, int(FactionAIState.Controller.HUMAN)), "G5A2 second builder becomes human")
	_main._begin_construction_placement(1, int(FactionAIState.Controller.HUMAN))
	t.eq(_main._construction_faction, 1, "G5A2 human can open its own preview")
	t.that(_main.set_faction_controller(1, int(FactionAIState.Controller.AI)), "G5A2 second builder returns to AI")
	t.eq(_main._construction_faction, -1, "G5A2 control switch cancels the preview")

	t.that(_main.runtime.development.import_state({
		"modes": [0, int(DevelopmentState.Mode.RESERVE), 0, 0],
		"reserve_balances": [0, 80, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [5, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	}), "G5A2 HUD fixture imports a funded reserve")
	for faction in range(4):
		_main._apply_development_derived(faction)
	var balls_before: int = _main.runtime.chambers[1].balls.size()
	_main._add_ball_to_chamber(1)
	t.eq(_main.runtime.chambers[1].balls.size(), balls_before, "G5A2 HUD add-ball cannot buy for an AI faction")


func _test_panel_status(t: TestAssert) -> void:
	await _start_dev(t)
	_set_ai(0, int(FactionAIState.Personality.ECONOMY))
	var round_data: Dictionary = await _wait_ai_round()
	t.that(not round_data.is_empty(), "G5A2 panel fixture decided")
	await create_timer(0.35).timeout
	var panel = _main.game_layer.get_node_or_null("DevelopmentLabPanel")
	t.that(panel != null, "G5A2 development panel exists")
	if panel == null:
		return
	var labels: Array = panel._info_labels
	t.eq(labels.size(), 4, "G5A2 panel shows four factions")
	t.that(str(labels[0].text).find("AI·") >= 0, "G5A2 panel shows the AI goal")
	t.that(str(labels[1].text).find("手动") >= 0, "G5A2 panel marks script factions as manual")
	var mode_button = panel._mode_buttons[0][1]
	t.that(bool(mode_button.disabled), "G5A2 AI mode buttons are disabled")
	var ball_button = panel._ball_buttons[0]
	t.that(bool(ball_button.disabled), "G5A2 AI purchase buttons are disabled")


func _test_backoff_execution(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 80, 0), "G5A2 backoff fixture imports")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION), int(FactionAIState.Controller.SCRIPT)), "G5A2 backoff fixture returns to production")
	_set_ai(0, int(FactionAIState.Personality.ECONOMY))
	_main.runtime.ai_state.note_failure(
		0, int(FactionAIState.Action.SWITCH_RESERVE), _main.match_tick + FactionAIPlanner.FAILURE_BACKOFF_TICKS, _main.match_tick
	)
	var retry_tick: int = int(_main.runtime.ai_state.retry_after_tick[0])
	var round_data: Dictionary = await _wait_ai_round()
	var entry: Dictionary = _round_entry(round_data, 0)
	t.neq(int(entry.get("goal", -1)), int(FactionAIState.Goal.INVEST_BALL), "G5A2 switch backoff excludes investment")
	t.eq(int(_main.runtime.development.mode(0)), int(DevelopmentState.Mode.PRODUCTION), "G5A2 switch backoff blocks the mode change")
	t.eq(_main.runtime.chambers[0].balls.size(), 1, "G5A2 switch backoff blocks the purchase")

	# A shorter failure must not erase the active longer backoff.
	_main.runtime.ai_state.note_failure(
		0, int(FactionAIState.Action.BUY_BALL), _main.match_tick + 300, _main.match_tick
	)
	t.eq(int(_main.runtime.ai_state.last_failed_action[0]), int(FactionAIState.Action.SWITCH_RESERVE), "G5A2 shorter failure does not replace the active lock")
	t.eq(int(_main.runtime.ai_state.retry_after_tick[0]), retry_tick, "G5A2 shorter failure does not shorten the retry tick")


func _test_save_contract(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 0, 0), "G5A2 contract fixture imports")
	_set_ai(0, int(FactionAIState.Personality.ECONOMY))
	var round_data: Dictionary = await _wait_ai_round()
	t.that(not round_data.is_empty(), "G5A2 contract fixture decided")
	t.that(bool(_main._save_game_progress().get("ok", false)), "G5A2 contract fixture saves")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(7))
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	t.that(bool(SaveGameCodec.validate_ai_state_block(payload).get("ok", false)), "G5A2 AI contract accepts a development save")

	var no_dev: Dictionary = payload.duplicate(true)
	no_dev["economy_mode"] = "classic"
	no_dev.erase("development_state")
	t.that(not bool(SaveGameCodec.validate_ai_state_block(no_dev).get("ok", true)), "G5A2 active AI requires the development economy")
	var no_tel: Dictionary = payload.duplicate(true)
	no_tel.erase("battle_telemetry")
	no_tel.erase("match_tick")
	t.that(not bool(SaveGameCodec.validate_ai_state_block(no_tel).get("ok", true)), "G5A2 active AI requires observation state")
	var no_samples: Dictionary = payload.duplicate(true)
	no_samples["battle_telemetry"]["samples"] = []
	no_samples["battle_telemetry"]["last_sampled_tick"] = -1
	no_samples["battle_telemetry"]["history_floor_tick"] = int(no_samples["match_tick"])
	t.that(not bool(SaveGameCodec.validate_ai_state_block(no_samples).get("ok", true)), "G5A2 a decided AI requires observed history")
	var far_retry: Dictionary = payload.duplicate(true)
	far_retry["ai_state"]["retry_after_tick"][0] = int(far_retry["match_tick"]) + FactionAIPlanner.FAILURE_BACKOFF_TICKS + 1
	t.that(not bool(SaveGameCodec.validate_ai_state_block(far_retry).get("ok", true)), "G5A2 rejects a retry beyond the backoff bound")
	var legacy: Dictionary = payload.duplicate(true)
	legacy.erase("ai_state")
	t.that(bool(SaveGameCodec.validate_ai_state_block(legacy).get("ok", false)), "G5A2 legacy saves without ai_state still validate")


func _test_decision_step_boundary(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 0, 0), "G5A2 step fixture imports")
	_set_ai(0, int(FactionAIState.Personality.ECONOMY))
	var target: int = ((_main.match_tick / FactionAIPlanner.DECISION_INTERVAL_TICKS) + 1) * FactionAIPlanner.DECISION_INTERVAL_TICKS
	var guard: int = 0
	while _main.match_tick < target - 1 and guard < 200:
		guard += 1
		await process_frame
	paused = true
	var stepper := MatchClock.new(self)
	var stepped: int = 0
	while _main.match_tick < target and stepped < 120:
		var before: int = _main.match_tick
		stepper.request_step()
		var inner: int = 0
		while inner < 80 and (_main.match_tick < before + 1 or not paused):
			inner += 1
			await process_frame
		if inner >= 80:
			break
		stepped += 1
	t.eq(_main.match_tick, target, "G5A2 single step reaches the decision boundary")
	t.eq(int(_main.last_ai_round.get("tick", -1)), -1, "G5A2 a paused boundary does not decide")
	t.eq(int(_main.runtime.ai_state.last_decision_tick[0]), -1, "G5A2 a paused boundary records nothing")

	# The next single step runs at match_tick == target before advancing to
	# target + 1: the decision is not lost, and it is not repeated later.
	var before_decision: int = _main.match_tick
	stepper.request_step()
	var inner2: int = 0
	while inner2 < 80 and (_main.match_tick < before_decision + 1 or not paused):
		inner2 += 1
		await process_frame
	t.eq(_main.match_tick, target + 1, "G5A2 the boundary decision frame advances one tick")
	t.eq(int(_main.last_ai_round.get("tick", -1)), target, "G5A2 the boundary decision runs exactly once")
	t.eq(int(_main.runtime.ai_state.last_decision_tick[0]), target, "G5A2 the boundary decision is recorded at the boundary")

	var before_extra: int = _main.match_tick
	stepper.request_step()
	var inner3: int = 0
	while inner3 < 80 and (_main.match_tick < before_extra + 1 or not paused):
		inner3 += 1
		await process_frame
	t.eq(_main.match_tick, target + 2, "G5A2 the next step advances one tick")
	t.eq(int(_main.last_ai_round.get("tick", -1)), target, "G5A2 no duplicate round inside the same second")
	stepper.cancel_step()
	paused = false
	await _flush(2)


func _test_shared_snapshot(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 0, 0), "G5A2 shared fixture imports")
	for faction in range(4):
		_set_ai(faction, int(FactionAIState.Personality.ECONOMY))
	var round_data: Dictionary = await _wait_ai_round()
	t.that(not round_data.is_empty(), "G5A2 four-faction round completed")
	t.eq(int(round_data.get("snapshot_tick", -1)), int(round_data.get("tick", -2)), "G5A2 all planners read the same snapshot tick")
	var factions: Dictionary = round_data.get("factions", {})
	t.eq(factions.size(), 4, "G5A2 all four AI factions planned")
	for faction in range(4):
		t.eq(int(_main.runtime.ai_state.last_decision_tick[faction]), int(round_data.get("tick", -1)), "G5A2 faction %d recorded the round" % faction)
	var next_round: Dictionary = await _wait_ai_round()
	t.gt(int(next_round.get("tick", -1)), int(round_data.get("tick", -1)), "G5A2 rounds advance one boundary at a time")


func _test_pause_and_terminal(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 0, 0), "G5A2 pause fixture imports")
	_set_ai(0, int(FactionAIState.Personality.ECONOMY))
	var round_data: Dictionary = await _wait_ai_round()
	t.that(not round_data.is_empty(), "G5A2 pause fixture completed a round")
	var decision_tick: int = int(_main.runtime.ai_state.last_decision_tick[0])
	paused = true
	for i in range(90):
		await process_frame
	paused = false
	t.eq(int(_main.runtime.ai_state.last_decision_tick[0]), decision_tick, "G5A2 pause prevents new decisions")
	_main.is_game_over = true
	var terminal_tick: int = int(_main.runtime.ai_state.last_decision_tick[0])
	for i in range(90):
		await process_frame
	t.eq(int(_main.runtime.ai_state.last_decision_tick[0]), terminal_tick, "G5A2 terminal state prevents new decisions")
	_main.is_game_over = false


func _test_save_restore(t: TestAssert) -> void:
	await _start_dev(t)
	t.that(_import(int(DevelopmentState.Mode.RESERVE), 80, 0), "G5A2 restore fixture imports")
	_set_ai(0, int(FactionAIState.Personality.ECONOMY))
	_set_ai(3, int(FactionAIState.Personality.DEFENSE))
	var round_data: Dictionary = await _wait_ai_round()
	t.that(not round_data.is_empty(), "G5A2 restore fixture completed a round")
	var decision_tick: int = int(_main.runtime.ai_state.last_decision_tick[0])
	var goal: int = int(_main.runtime.ai_state.goal[0])
	var ball_count: int = _main.runtime.chambers[0].balls.size()
	t.that(bool(_main._save_game_progress().get("ok", false)), "G5A2 AI save succeeds")
	var save_path: String = _main._get_save_path(7)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	t.that(payload.has("ai_state"), "G5A2 payload carries ai_state")
	t.that(not SaveGameCodec.validate_save_data(payload).has("_invalid_reason"), "G5A2 AI payload validates")
	var bad_profile: Dictionary = payload.duplicate(true)
	bad_profile["ai_state"]["profile_version"] = 9
	t.that(SaveGameCodec.validate_save_data(bad_profile).has("_invalid_reason"), "G5A2 payload rejects an unknown profile")
	var bad_controller: Dictionary = payload.duplicate(true)
	bad_controller["ai_state"]["controller_kind"][0] = 7
	t.that(SaveGameCodec.validate_save_data(bad_controller).has("_invalid_reason"), "G5A2 payload rejects a bad controller")

	await _dispose_async(_main)
	_main = null
	await _flush(1)
	_main = _make_main(20)
	get_root().add_child(_main)
	await _flush()
	_main._continue_saved_game()
	var guard: int = 0
	while guard < 900:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await _flush(2)

	t.that(_main.runtime.ai_state != null, "G5A2 restore created ai_state")
	t.eq(int(_main.runtime.ai_state.controller_kind[0]), int(FactionAIState.Controller.AI), "G5A2 restore keeps the controller")
	t.eq(int(_main.runtime.ai_state.personality[0]), int(FactionAIState.Personality.ECONOMY), "G5A2 restore keeps the personality")
	t.eq(int(_main.runtime.ai_state.goal[0]), goal, "G5A2 restore keeps the goal")
	t.eq(int(_main.runtime.ai_state.last_decision_tick[0]), decision_tick, "G5A2 restore keeps the decision tick")

	# The restored match may run for a while before the next boundary; it must not
	# repeat the decision already recorded at the cut.
	var restored_balls: int = _main.runtime.chambers[0].balls.size()
	t.eq(restored_balls, ball_count, "G5A2 restore does not replay the purchase")
	var before_tick: int = int(_main.runtime.ai_state.last_decision_tick[0])
	var guard2: int = 0
	while _main.match_tick < decision_tick + 30 and guard2 < 200:
		guard2 += 1
		await process_frame
	t.eq(int(_main.runtime.ai_state.last_decision_tick[0]), before_tick, "G5A2 no decision before the next boundary")
	var next_round: Dictionary = await _wait_ai_round()
	t.that(not next_round.is_empty(), "G5A2 decisions resume after restore")
	t.eq(int(next_round.get("tick", -1)) % 60, 0, "G5A2 resumed decisions stay on the boundary")


func _test_performance(t: TestAssert) -> void:
	await _start_dev(t, 40)
	# Fill a real 30-second window before measuring.
	var clock := MatchClock.new(self)
	clock.set_speed(20)
	var guard: int = 0
	while _main.runtime.telemetry.last_sampled_tick < 1860 and guard < 2000:
		guard += 1
		await process_frame
	clock.set_speed(1)
	await _flush(2)
	t.that(bool(_main.runtime.telemetry.window_description().get("full", false)), "G5A2 performance fixture has a full window")
	# Build one auxiliary so the snapshot is a multi-entity state.
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G5A2 performance fixture enters construction")
	t.that(_main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [50, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	}), "G5A2 performance fixture imports materials")
	_main._apply_development_derived(0)
	t.that(_main._try_build_auxiliary(0, _main._find_default_construction_cell(0)), "G5A2 performance fixture builds an auxiliary")
	for faction in range(4):
		_set_ai(faction, faction)
	var snapshot: BattleSnapshot = _main.battle_snapshot()
	var plan_times: Array = []
	for i in range(200):
		var started: int = Time.get_ticks_usec()
		for faction in range(4):
			FactionAIPlanner.decide(snapshot, _main.runtime.ai_state, faction, snapshot.tick)
		plan_times.append(Time.get_ticks_usec() - started)
	var plan_summary: Dictionary = _perf_summary(plan_times)
	print("[Perf] plan4 mean=%.3fms p95=%.3fms max=%.3fms" % [
		float(plan_summary["mean_us"]) / 1000.0, float(plan_summary["p95_us"]) / 1000.0, float(plan_summary["max_us"]) / 1000.0
	])

	var submit_times: Array = []
	for i in range(100):
		var started: int = Time.get_ticks_usec()
		_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE), int(FactionAIState.Controller.AI))
		_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION), int(FactionAIState.Controller.AI))
		submit_times.append(Time.get_ticks_usec() - started)
	var submit_summary: Dictionary = _perf_summary(submit_times)
	print("[Perf] mode_switch mean=%.3fms p95=%.3fms max=%.3fms" % [
		float(submit_summary["mean_us"]) / 1000.0, float(submit_summary["p95_us"]) / 1000.0, float(submit_summary["max_us"]) / 1000.0
	])

	# Measure the site scan on a faction that is still eligible to build.
	_main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.PRODUCTION), int(DevelopmentState.Mode.CONSTRUCTION), 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [0, 50, 0, 0],
		"auxiliary_ids": [5, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	})
	for faction in range(4):
		_main._apply_development_derived(faction)
	var query_times: Array = []
	for i in range(100):
		var started: int = Time.get_ticks_usec()
		_main.query_buildable_site(1)
		query_times.append(Time.get_ticks_usec() - started)
	var query_summary: Dictionary = _perf_summary(query_times)
	print("[Perf] site_query mean=%.3fms p95=%.3fms max=%.3fms" % [
		float(query_summary["mean_us"]) / 1000.0, float(query_summary["p95_us"]) / 1000.0, float(query_summary["max_us"]) / 1000.0
	])
	t.that(float(plan_summary["mean_us"]) < 1000.0, "G5A2 four-faction planning stays under the 1ms budget")


func _perf_summary(values: Array) -> Dictionary:
	var sorted_values: Array = values.duplicate()
	sorted_values.sort()
	var total: int = 0
	for value in sorted_values:
		total += int(value)
	var p95_index: int = clampi(int(ceil(float(sorted_values.size()) * 0.95)) - 1, 0, sorted_values.size() - 1)
	return {
		"mean_us": float(total) / float(sorted_values.size()),
		"p95_us": float(sorted_values[p95_index]),
		"max_us": float(sorted_values[sorted_values.size() - 1]),
	}


func _json(value) -> String:
	return JSON.stringify(value, "", true, true)
