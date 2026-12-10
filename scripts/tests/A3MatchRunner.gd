extends SceneTree

# G5-A3 experiment harness: one 40x40 development match, fixed or AI control,
# sampled for behaviour and performance. Not part of the shipping game.
#
# Fixed mode reproduces the G4-E2 baseline scripts:
#   P  = always production
#   R1 = reserve once, buy one ball, return to production
#   R2 = reserve once, buy one lucky blast, return to production
#   D  = construction once, build one auxiliary, return to production
#
# AI mode runs the current profile-1 planner for all four factions.
# Rotation maps logical slots onto the real four corners so each strategy or
# personality visits every position across the four paired configurations.

const MainScene = preload("res://scripts/Main.gd")
const GRID_SIZE: int = 40
const SLOT_STRATEGIES: Array[String] = ["P", "R1", "R2", "D"]
const SLOT_PERSONALITIES: Array[int] = [0, 1, 2, 3]
const ROTATION_INDEX: Dictionary = {
	0: [0, 1, 2, 3],
	90: [1, 3, 0, 2],
	180: [3, 2, 1, 0],
	270: [2, 0, 3, 1],
}

var _main = null
var _mode: String = "ai"
var _seed: int = 20001
var _rotation: int = 0
var _seconds: int = 900
var _speed: int = 5
var _label: String = "a3"
var _faction_for_slot: Array = []
var _slot_for_faction: Array = [-1, -1, -1, -1]

var _mode_seconds: Array = []
var _goal_seconds: Array = []
var _totals: Array = []
var _samples: Array = []
var _events: Array = []
var _fixed_done: Array = [false, false, false, false]
var _last_sample_second: int = -1
var _last_round_tick: int = -1
var _last_site_us: int = -1
var _last_blast_us: int = -1

var _frame_us: Array = []
var _physics_us: Array = []
var _plan_us: Array = []
var _commit_us: Array = []
var _site_us: Array = []
var _blast_us: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_mode = _env_string("A3_MODE", "ai").strip_edges().to_lower()
	_seed = _env_int("A3_SEED", 20001)
	_rotation = _env_int("A3_ROTATION", 0)
	_seconds = clampi(_env_int("A3_SECONDS", 900), 10, 900)
	_speed = clampi(_env_int("A3_SPEED", 5), 1, 20)
	_label = _env_string("A3_LABEL", "a3")
	_build_slot_map()

	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "A3_Main"
	_main.selected_grid_size = GRID_SIZE
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = 15
	_main.selected_save_slot = 1
	_main.match_seed = _seed
	GameConfig.set_palette_by_name("经典")
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	get_root().add_child(_main)
	await process_frame

	var started: bool
	if _mode == "ai":
		var personas: Array = [0, 0, 0, 0]
		for slot in range(4):
			personas[int(_faction_for_slot[slot])] = SLOT_PERSONALITIES[slot]
		started = _main.start_ai_lab(GRID_SIZE, [2, 2, 2, 2], personas)
	else:
		started = _main.start_development_lab(GRID_SIZE)
	if not started:
		printerr("[A3] match failed to start")
		quit(2)
		return
	_init_totals()
	_apply_speed()
	var speed_started: int = Time.get_ticks_usec()
	var last_iteration: int = speed_started
	var max_ticks: int = _seconds * 60

	while _main != null and _main.match_tick < max_ticks and not _main.is_game_over:
		await physics_frame
		var now: int = Time.get_ticks_usec()
		_frame_us.append(now - last_iteration)
		last_iteration = now
		_physics_us.append(int(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000000.0))
		var tick: int = int(_main.match_tick)
		if tick > 0 and tick % 60 == 0 and int(tick / 60) != _last_sample_second:
			if _mode == "fixed":
				_run_fixed(tick)
			_capture_second(int(tick / 60))
		_capture_round()
		_capture_costs()

	_finish()


func _env_int(name: String, fallback: int) -> int:
	var text: String = OS.get_environment(name).strip_edges()
	if text.is_valid_int():
		return int(text)
	return fallback


func _env_string(name: String, fallback: String) -> String:
	var text: String = OS.get_environment(name)
	return text if text != "" else fallback


func _build_slot_map() -> void:
	var order: Array = LayoutCoordinator.corner_faction_order()
	var indices: Array = ROTATION_INDEX.get(_rotation, ROTATION_INDEX[0])
	_faction_for_slot.clear()
	for slot in range(4):
		var faction: int = int(order[int(indices[slot])])
		_faction_for_slot.append(faction)
		_slot_for_faction[faction] = slot


func _init_totals() -> void:
	_mode_seconds.clear()
	_goal_seconds.clear()
	_totals.clear()
	for faction in range(4):
		_mode_seconds.append([0, 0, 0])
		_goal_seconds.append([0, 0, 0, 0])
		var slot: int = int(_slot_for_faction[faction])
		var role: String = SLOT_STRATEGIES[slot] if _mode == "fixed" else ["ASSAULT", "ECONOMY", "BLAST", "DEFENSE"][SLOT_PERSONALITIES[slot]]
		_totals.append({
			"slot": slot,
			"role": role,
			"controller": 0 if _mode == "fixed" else 2,
			"decisions": 0,
			"switches": 0,
			"emergency": 0,
			"failures": 0,
			"accumulating": 0,
			"ball_buys": 0,
			"blast_buys": 0,
			"builds": 0,
			"max_balls": 0,
			"max_reserve": 0,
			"max_materials": 0,
			"first_buy_second": -1,
			"first_build_second": -1,
			"eliminated_second": -1,
			"final_territory": 0,
			"final_shots": 0,
		})


func _apply_speed() -> void:
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * _speed
	Engine.time_scale = float(_speed)
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, _speed * 3)


func _run_fixed(tick: int) -> void:
	var development: DevelopmentState = _main.runtime.development
	if development == null:
		return
	for slot in range(4):
		var faction: int = int(_faction_for_slot[slot])
		var strategy: String = SLOT_STRATEGIES[slot]
		if strategy == "P" or bool(_fixed_done[faction]):
			continue
		var chamber = _main.runtime.chambers.get(faction)
		if chamber == null or not is_instance_valid(chamber) or bool(chamber.is_damaged):
			continue
		var mode: int = int(development.mode(faction))
		if strategy == "R1" or strategy == "R2":
			if mode != int(DevelopmentState.Mode.RESERVE):
				if _main.set_development_mode(faction, int(DevelopmentState.Mode.RESERVE), 0):
					_add_event(tick, faction, "mode", "reserve")
				continue
			var price: int = int(development.add_ball_price) if strategy == "R1" else int(development.lucky_blast_price)
			if development.reserve_balance(faction) < price:
				continue
			if strategy == "R1":
				if _main._buy_add_ball(faction, 0):
					_totals[faction]["ball_buys"] += 1
					_mark_first_buy(faction, int(tick / 60))
					_add_event(tick, faction, "buy", "ball")
					_fixed_done[faction] = true
					_main.set_development_mode(faction, int(DevelopmentState.Mode.PRODUCTION), 0)
			else:
				if _main._buy_lucky_blast(faction, 0) > 0:
					_totals[faction]["blast_buys"] += 1
					_mark_first_buy(faction, int(tick / 60))
					_add_event(tick, faction, "buy", "blast")
					_fixed_done[faction] = true
					_main.set_development_mode(faction, int(DevelopmentState.Mode.PRODUCTION), 0)
		elif strategy == "D":
			if mode != int(DevelopmentState.Mode.CONSTRUCTION):
				if _main.set_development_mode(faction, int(DevelopmentState.Mode.CONSTRUCTION), 0):
					_add_event(tick, faction, "mode", "construction")
				continue
			if development.material_balance(faction) < ConstructionState.COST:
				continue
			var query: Dictionary = _main.query_buildable_site(faction)
			if not bool(query.get("ok", false)):
				continue
			var cell: Vector2i = query.get("cell", Vector2i(-1, -1))
			if _main._try_build_auxiliary(faction, cell, 0):
				_totals[faction]["builds"] += 1
				if int(_totals[faction]["first_build_second"]) < 0:
					_totals[faction]["first_build_second"] = int(tick / 60)
				_add_event(tick, faction, "build", "auxiliary")
				_fixed_done[faction] = true


func _capture_second(second: int) -> void:
	_last_sample_second = second
	var snapshot: BattleSnapshot = _main.battle_snapshot()
	var development: DevelopmentState = _main.runtime.development
	for faction in range(4):
		var data: Dictionary = snapshot.faction(faction)
		var mode: int = int(data.get("mode", 0))
		var goal: int = -1
		if _main.runtime.ai_state != null and _main.runtime.ai_state.is_ai(faction):
			goal = int(_main.runtime.ai_state.goal[faction])
		_mode_seconds[faction][clampi(mode, 0, 2)] += 1
		if goal >= 0:
			_goal_seconds[faction][clampi(goal, 0, 3)] += 1
		var totals: Dictionary = _totals[faction]
		totals["max_balls"] = maxi(int(totals["max_balls"]), int(data.get("control_balls", 0)))
		totals["max_reserve"] = maxi(int(totals["max_reserve"]), int(data.get("reserve", 0)))
		totals["max_materials"] = maxi(int(totals["max_materials"]), int(data.get("materials", 0)))
		if int(data.get("aux_id", 0)) > 0 and int(totals["first_build_second"]) < 0:
			totals["first_build_second"] = second
		if not bool(data.get("alive", false)) and int(totals["eliminated_second"]) < 0:
			totals["eliminated_second"] = second
		totals["final_territory"] = int(data.get("territory_cells", 0))
		totals["final_shots"] = int(data.get("shots_total", 0))
		_samples.append({
			"second": second,
			"faction": faction,
			"territory": int(data.get("territory_cells", 0)),
			"shots": int(data.get("shots_total", 0)),
			"health": int(data.get("health_total", 0)),
			"live": int(data.get("live_turrets", 0)),
			"mode": mode,
			"goal": goal,
			"reserve": int(data.get("reserve", 0)),
			"materials": int(data.get("materials", 0)),
			"balls": int(data.get("control_balls", 0)),
			"aux": int(data.get("aux_id", 0)),
		})


func _capture_round() -> void:
	if _main == null or _main.last_ai_round.is_empty():
		return
	var round: Dictionary = _main.last_ai_round
	var tick: int = int(round.get("tick", -1))
	if tick < 0 or tick == _last_round_tick:
		return
	_last_round_tick = tick
	if int(_main.last_ai_plan_us) > 0:
		_plan_us.append(int(_main.last_ai_plan_us))
	if int(_main.last_ai_commit_us) > 0:
		_commit_us.append(int(_main.last_ai_commit_us))
	var factions: Dictionary = round.get("factions", {})
	for faction in range(4):
		var entry: Dictionary = factions.get(faction, {})
		if entry.is_empty():
			continue
		var totals: Dictionary = _totals[faction]
		totals["decisions"] += 1
		if bool(entry.get("switched", false)):
			totals["switches"] += 1
			_add_event(tick, faction, "switch", "goal=%s" % str(entry.get("goal_name", "")))
		if bool(entry.get("emergency", false)):
			totals["emergency"] += 1
			_add_event(tick, faction, "emergency", "goal=%s" % str(entry.get("goal_name", "")))
		var detail: String = str(entry.get("detail", ""))
		if not bool(entry.get("ok", true)) and int(entry.get("action", 0)) != 0 and detail != "accumulating":
			totals["failures"] += 1
			_add_event(tick, faction, "failure", detail)
		if detail == "accumulating":
			totals["accumulating"] += 1
		var action: int = int(entry.get("action", 0))
		if action == int(FactionAIState.Action.BUY_BALL):
			totals["ball_buys"] += 1
			_mark_first_buy(faction, int(tick / 60))
			_add_event(tick, faction, "buy", "ball")
		elif action == int(FactionAIState.Action.BUY_BLAST):
			totals["blast_buys"] += 1
			_mark_first_buy(faction, int(tick / 60))
			_add_event(tick, faction, "buy", "blast")
		elif action == int(FactionAIState.Action.BUILD_AUXILIARY):
			totals["builds"] += 1
			if int(totals["first_build_second"]) < 0:
				totals["first_build_second"] = int(tick / 60)
			_add_event(tick, faction, "build", "auxiliary")


func _mark_first_buy(faction: int, second: int) -> void:
	if int(_totals[faction]["first_buy_second"]) < 0:
		_totals[faction]["first_buy_second"] = second


func _capture_costs() -> void:
	if _main == null:
		return
	if int(_main.last_site_query_us) > 0 and int(_main.last_site_query_us) != _last_site_us:
		_last_site_us = int(_main.last_site_query_us)
		_site_us.append(_last_site_us)
	if int(_main.last_blast_query_us) > 0 and int(_main.last_blast_query_us) != _last_blast_us:
		_last_blast_us = int(_main.last_blast_query_us)
		_blast_us.append(_last_blast_us)


func _add_event(tick: int, faction: int, kind: String, detail: String) -> void:
	_events.append({"tick": tick, "second": int(tick / 60), "faction": faction, "kind": kind, "detail": detail})


func _finish() -> void:
	var snapshot: BattleSnapshot = _main.battle_snapshot()
	var end_second: int = int(_main.match_tick / 60)
	if end_second != _last_sample_second:
		_capture_second(end_second)
	var winner_text: String = ""
	var winner_label = _main._hud_ref("winner_label")
	if winner_label != null and is_instance_valid(winner_label):
		winner_text = str(winner_label.text)
	var factions: Dictionary = {}
	for faction in range(4):
		var totals: Dictionary = _totals[faction]
		totals["final_territory"] = int(snapshot.faction(faction).get("territory_cells", totals["final_territory"]))
		totals["final_shots"] = int(snapshot.faction(faction).get("shots_total", totals["final_shots"]))
		totals["mode_seconds"] = _mode_seconds[faction].duplicate()
		totals["goal_seconds"] = _goal_seconds[faction].duplicate()
		factions[str(faction)] = totals
	var result: Dictionary = {
		"config": {
			"label": _label,
			"mode": _mode,
			"seed": _seed,
			"rotation": _rotation,
			"seconds": _seconds,
			"speed": _speed,
			"grid": GRID_SIZE,
			"faction_for_slot": _faction_for_slot.duplicate(),
		},
		"end": {
			"reason": "elimination" if _main.is_game_over else "timeout",
			"tick": int(_main.match_tick),
			"second": end_second,
			"winner_text": winner_text,
		},
		"factions": factions,
		"samples": _samples,
		"events": _events,
		"perf": {
			"iteration": _summary(_frame_us),
			"physics": _summary(_physics_us),
			"plan": _summary(_plan_us),
			"commit": _summary(_commit_us),
			"site": _summary(_site_us),
			"blast": _summary(_blast_us),
		},
	}
	var file: FileAccess = FileAccess.open("user://a3_result.json", FileAccess.WRITE)
	if file == null:
		printerr("[A3] cannot write result")
		quit(3)
		return
	file.store_string(JSON.stringify(result, "", true, true))
	file.close()
	print("[A3] END label=%s mode=%s seed=%d rotation=%d reason=%s tick=%d winner=%s" % [
		_label, _mode, _seed, _rotation, str(result["end"]["reason"]), int(_main.match_tick), winner_text
	])
	quit(0)


func _summary(values: Array) -> Dictionary:
	if values.is_empty():
		return {"count": 0, "mean_us": 0.0, "p95_us": 0.0, "max_us": 0.0}
	var sorted_values: Array = values.duplicate()
	sorted_values.sort()
	var total: int = 0
	for value in sorted_values:
		total += int(value)
	var p95_index: int = clampi(int(ceil(float(sorted_values.size()) * 0.95)) - 1, 0, sorted_values.size() - 1)
	return {
		"count": sorted_values.size(),
		"mean_us": float(total) / float(sorted_values.size()),
		"p95_us": float(sorted_values[p95_index]),
		"max_us": float(sorted_values[sorted_values.size() - 1]),
	}
