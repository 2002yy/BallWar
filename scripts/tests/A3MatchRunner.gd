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
const CentralCollapseEventScript = preload("res://scripts/CentralCollapseEvent.gd")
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
var _profile: int = 2
var _event: String = "off"
var _seed: int = 20001
var _rotation: int = 0
var _seconds: int = 900
var _speed: int = 5
var _label: String = "a3"
var _shot_dir: String = ""
var _neutral: bool = false
var _collapse: bool = false
var _gravity: bool = false
var _gravity_entered: Dictionary = {}
var _gravity_deflected: Dictionary = {}
var _gravity_turn_by_serial: Dictionary = {}
var _gravity_in_field_time: Dictionary = {}
var _gravity_window_serials: Dictionary = {}
var _gravity_window_start_serials: Dictionary = {}
var _gravity_window_new_serials: Dictionary = {}
var _gravity_window_start_captured: bool = false
var _gravity_total_turn: float = 0.0
var _gravity_peak: int = 0
var _gravity_territory_start: Dictionary = {}
var _gravity_territory_end: Dictionary = {}
var _gravity_turret_health: Dictionary = {}
var _gravity_turret_hits: int = 0
var _gravity_turret_damage: int = 0
var _gravity_outer_ratio: float = 0.30
var _gravity_core_cells: float = 1.0
var _gravity_turn_rate: float = 1.0
var _gravity_falloff: float = 0.25
var _gravity_recycled_start: int = 0
var _gravity_recycled_end: int = 0
var _gravity_expired_start: int = 0
var _gravity_expired_end: int = 0
var _gravity_end_captured: bool = false
var _pre_event_hashes: Array[int] = []
var _state_hash_enabled: bool = false
var _collapse_preview: int = 21000
var _collapse_apply: int = 21600
var _collapse_before: Dictionary = {}
var _collapse_after: Dictionary = {}
var _collapse_applied_tick: int = -1
var _collapse_changed: int = -1
var _collapse_loss: Array[int] = [0, 0, 0, 0]
var _collapse_cells: Dictionary = {}
var _collapse_owner: Dictionary = {}
var _reclaim_by_faction: Array[int] = [0, 0, 0, 0]
var _collapse_samples: Array = []
var _faction_for_slot: Array = []
var _slot_for_faction: Array = [-1, -1, -1, -1]

var _mode_seconds: Array = []
var _goal_seconds: Array = []
var _totals: Array = []
var _samples: Array = []
var _events: Array = []
var _gate_counts: Array = []
var _fixed_done: Array = [false, false, false, false]
var _last_health: Array = [0, 0, 0, 0]
var _last_sample_second: int = -1
var _last_round_tick: int = -1
var _last_site_us: int = -1
var _last_blast_us: int = -1
var _shots: Dictionary = {}
var _build_frame: Dictionary = {}
var _post_build_second: int = -1
var _post_buy_second: int = -1

var _frame_us: Array = []
var _physics_us: Array = []
var _process_us: Array = []
var _plan_us: Array = []
var _commit_us: Array = []
var _site_us: Array = []
var _blast_us: Array = []


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_mode = _env_string("A3_MODE", "ai").strip_edges().to_lower()
	_profile = clampi(_env_int("A3_PROFILE", 2), int(FactionAIState.PROFILE_LEGACY), int(FactionAIState.PROFILE_MAX))
	_event = _env_string("A3_EVENT", "off").strip_edges().to_lower()
	if not ["off", "industrialization"].has(_event):
		printerr("[A3] unsupported event %s" % _event)
		quit(2)
		return
	_seed = _env_int("A3_SEED", 20001)
	_rotation = _env_int("A3_ROTATION", 0)
	_seconds = clampi(_env_int("A3_SECONDS", 900), 10, 900)
	_speed = clampi(_env_int("A3_SPEED", 5), 1, 20)
	_label = _env_string("A3_LABEL", "a3")
	_shot_dir = _env_string("A3_SHOT_DIR", "")
	_neutral = _env_int("A3_NEUTRAL", 0) == 1
	_collapse = _env_int("A3_CENTRAL_COLLAPSE", 0) == 1
	_gravity = _env_int("A3_GRAVITY", 0) == 1
	_gravity_outer_ratio = _env_float("A3_GRAVITY_OUTER", 0.30)
	_gravity_core_cells = _env_float("A3_GRAVITY_CORE", 1.0)
	_gravity_turn_rate = _env_float("A3_GRAVITY_RATE", 1.0)
	_gravity_falloff = _env_float("A3_GRAVITY_FALLOFF", 0.25)
	_state_hash_enabled = _env_int("A3_STATE_HASH", 0) == 1
	_collapse_preview = _env_int("A3_COLLAPSE_PREVIEW", 21000)
	_collapse_apply = _env_int("A3_COLLAPSE_APPLY", 21600)
	if _shot_dir != "":
		DirAccess.make_dir_recursive_absolute(_shot_dir)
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
		started = _main.start_ai_lab(GRID_SIZE, [2, 2, 2, 2], personas, _profile)
	else:
		started = _main.start_development_lab(GRID_SIZE)
	if not started:
		printerr("[A3] match failed to start")
		quit(2)
		return
	_init_totals()
	_apply_speed()
	if _neutral:
		_main.runtime.territory_rule = MapRules.TERRITORY_NEUTRAL_EXPERIMENT
		_main.runtime.map_allows_neutral = true
	if _collapse:
		if not _neutral or not _main.enable_central_collapse_event(_collapse_preview, _collapse_apply):
			printerr("[A3] central collapse enable failed")
			quit(2)
			return
	if _gravity:
		if not _main.enable_gravity_lens_event(
			21000, 21600, 24300, _gravity_turn_rate, _gravity_outer_ratio,
			_gravity_core_cells, _gravity_falloff
		):
			printerr("[A3] gravity lens enable failed")
			quit(2)
			return
		_main.runtime.bullet_pool.set_gravity_diagnostics(true)
	for faction in range(4):
		var chamber = _main.runtime.chambers.get(faction)
		if chamber != null and is_instance_valid(chamber):
			chamber.gate_hit.connect(_on_gate_hit)
	if _event == "industrialization":
		if not _main.enable_industrialization_event(15600, 16200):
			printerr("[A3] event enable failed")
			quit(2)
			return
	var speed_started: int = Time.get_ticks_usec()
	var last_iteration: int = speed_started
	var max_ticks: int = _seconds * 60

	while _main != null and _main.match_tick < max_ticks and not _main.is_game_over:
		await physics_frame
		var now: int = Time.get_ticks_usec()
		_frame_us.append(now - last_iteration)
		last_iteration = now
		_physics_us.append(int(Performance.get_monitor(Performance.TIME_PHYSICS_PROCESS) * 1000000.0))
		_process_us.append(int(Performance.get_monitor(Performance.TIME_PROCESS) * 1000000.0))
		var tick: int = int(_main.match_tick)
		_update_collapse(tick)
		_update_gravity(tick)
		if _state_hash_enabled and tick < 21600:
			_pre_event_hashes.append(_state_hash())
		if tick > 0 and tick % 60 == 0 and int(tick / 60) != _last_sample_second:
			if _mode == "fixed":
				_run_fixed(tick)
			_capture_second(int(tick / 60))
			if _collapse and _collapse_applied_tick >= 0 and (int(tick / 60) % 30 == 0 or int(tick / 60) in [359, 360, 390, 420, 480]):
				_capture_collapse_sample(int(tick / 60))
		_capture_round()
		_capture_costs()
		await _maybe_capture_milestones()

	if _shot_dir != "":
		await _capture_shot("end")
	_finish()


func _env_int(name: String, fallback: int) -> int:
	var text: String = OS.get_environment(name).strip_edges()
	if text.is_valid_int():
		return int(text)
	return fallback


func _env_float(name: String, fallback: float) -> float:
	var text: String = OS.get_environment(name).strip_edges()
	if text.is_valid_float():
		return float(text)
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
	_last_health = [0, 0, 0, 0]
	_gate_counts.clear()
	for faction in range(4):
		_gate_counts.append({})
		_mode_seconds.append([0, 0, 0])
		_goal_seconds.append([0, 0, 0, 0])
		var slot: int = int(_slot_for_faction[faction])
		var role: String = SLOT_STRATEGIES[slot] if _mode == "fixed" else ["ASSAULT", "ECONOMY", "BLAST", "DEFENSE"][SLOT_PERSONALITIES[slot]]
		_totals.append({
			"slot": slot,
			"role": role,
			"controller": 0 if _mode == "fixed" else 2,
			"profile": _profile if _mode == "ai" else 0,
			"decisions": 0,
			"alive_seconds": 0,
			"dead_seconds": 0,
			"switches": 0,
			"emergency": 0,
			"failures": 0,
			"failed_ball_buys": 0,
			"failed_blast_buys": 0,
			"failed_builds": 0,
			"accumulating": 0,
			"ball_buys": 0,
			"blast_buys": 0,
			"builds": 0,
			"ball_spent": 0,
			"blast_spent": 0,
			"build_spent": 0,
			"blast_cells": 0,
			"max_balls": 0,
			"max_reserve": 0,
			"max_materials": 0,
			"max_active_bullets": 0,
			"locked_seconds": 0,
			"first_buy_second": -1,
			"first_build_second": -1,
			"first_damage_second": -1,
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
					_totals[faction]["ball_spent"] += int(development.add_ball_price)
					_mark_first_buy(faction, int(tick / 60))
					_add_event(tick, faction, "buy", "ball")
					_fixed_done[faction] = true
					_main.set_development_mode(faction, int(DevelopmentState.Mode.PRODUCTION), 0)
			else:
				var changed: int = _main._buy_lucky_blast(faction, 0)
				if changed > 0:
					_totals[faction]["blast_buys"] += 1
					_totals[faction]["blast_spent"] += int(development.lucky_blast_price)
					_totals[faction]["blast_cells"] += changed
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
				_totals[faction]["build_spent"] += ConstructionState.COST
				if int(_totals[faction]["first_build_second"]) < 0:
					_totals[faction]["first_build_second"] = int(tick / 60)
				_add_event(tick, faction, "build", "auxiliary")
				_fixed_done[faction] = true


func _capture_second(second: int) -> void:
	_last_sample_second = second
	var snapshot: BattleSnapshot = _main.battle_snapshot()
	for faction in range(4):
		var data: Dictionary = snapshot.faction(faction)
		var alive: bool = bool(data.get("alive", false))
		var mode: int = int(data.get("mode", 0))
		var goal: int = -1
		if _main.runtime.ai_state != null and _main.runtime.ai_state.is_ai(faction):
			goal = int(_main.runtime.ai_state.goal[faction])
		var totals: Dictionary = _totals[faction]
		if alive:
			# Behaviour time is only counted while the faction can still act.
			# Post-elimination time is recorded separately instead of inflating a
			# personality's goal distribution.
			_mode_seconds[faction][clampi(mode, 0, 2)] += 1
			if goal >= 0:
				_goal_seconds[faction][clampi(goal, 0, 3)] += 1
			totals["alive_seconds"] += 1
		else:
			totals["dead_seconds"] += 1
			if int(totals["eliminated_second"]) < 0:
				totals["eliminated_second"] = second
		var primary_health: int = int(data.get("primary_health", data.get("health_total", 0)))
		if alive and int(_last_health[faction]) > 0 and primary_health < int(_last_health[faction]) \
			and int(totals["first_damage_second"]) < 0:
			totals["first_damage_second"] = second
		_last_health[faction] = primary_health
		totals["max_balls"] = maxi(int(totals["max_balls"]), int(data.get("control_balls", 0)))
		totals["max_reserve"] = maxi(int(totals["max_reserve"]), int(data.get("reserve", 0)))
		totals["max_materials"] = maxi(int(totals["max_materials"]), int(data.get("materials", 0)))
		var active_bullets: int = int(_main.runtime.bullet_pool.get_active_count()) if _main.runtime.bullet_pool != null else 0
		totals["max_active_bullets"] = maxi(int(totals["max_active_bullets"]), active_bullets)
		var locked: bool = bool(data.get("is_locked", false))
		if alive and locked:
			totals["locked_seconds"] += 1
		if int(data.get("aux_id", 0)) > 0 and int(totals["first_build_second"]) < 0:
			totals["first_build_second"] = second
		totals["final_territory"] = int(data.get("territory_cells", 0))
		totals["final_shots"] = int(data.get("shots_total", 0))
		_samples.append({
			"second": second,
			"faction": faction,
			"alive": alive,
			"territory": int(data.get("territory_cells", 0)),
			"shots": int(data.get("shots_total", 0)),
			"health": int(data.get("health_total", 0)),
			"primary_health": primary_health,
			"live": int(data.get("live_turrets", 0)),
			"mode": mode,
			"goal": goal,
			"locked": locked,
			"jammed": bool(data.get("jammed", false)),
			"active_bullets": active_bullets,
			"reserve": int(data.get("reserve", 0)),
			"materials": int(data.get("materials", 0)),
			"balls": int(data.get("control_balls", 0)),
			"aux": int(data.get("aux_id", 0)),
		})


func _state_hash() -> int:
	# Mirrors the determinism probe's field set (owners, every turret, chambers
	# and balls, ordered bullets, event controller, RNG streams, spawn serial,
	# economy, active events). It is still not the full engine state: rendering,
	# audio and presentation timers are deliberately excluded.
	var field = _main.runtime.battlefield
	var parts: Array = [field.owners, field.owner_counts, int(field.neutral_count)]
	var is_multi: bool = bool(_main.runtime.multi_turret_lab)
	var turret_source: Dictionary = _main.runtime.combat_turrets if is_multi else _main.runtime.turrets
	var turret_ids: Array = turret_source.keys()
	turret_ids.sort()
	for raw_id in turret_ids:
		var turret = turret_source[raw_id]
		if turret == null or not is_instance_valid(turret):
			parts.append([int(raw_id), "gone"])
			continue
		parts.append([
			int(raw_id), int(turret.faction_id), int(turret.health), bool(turret.is_destroyed),
			float(turret.rotation), float(turret.sweep_phase), int(turret.burst_remaining),
			int(turret.burst_total), float(turret.burst_timer), int(turret.burst_index),
			float(turret.burst_origin_angle), bool(turret.burst_locked),
			turret.global_position,
		])
	var chamber_ids: Array = _main.runtime.chambers.keys()
	chamber_ids.sort()
	for fid in chamber_ids:
		var chamber = _main.runtime.chambers[fid]
		if chamber == null or not is_instance_valid(chamber):
			parts.append([int(fid), "gone"])
			continue
		var ball_parts: Array = []
		for index in range(chamber.balls.size()):
			var ball = chamber.balls[index]
			if not is_instance_valid(ball):
				ball_parts.append([index, "gone"])
				continue
			ball_parts.append([
				index, ball.position, ball.velocity, float(ball.radius),
				float(chamber.get_ball_stay_time(ball)),
				chamber.stuck_states.get(ball.get_instance_id(), {}),
			])
		parts.append([
			int(fid), int(chamber.pending_count), int(chamber.locked_remaining),
			bool(chamber.is_locked), bool(chamber.is_damaged), chamber.balls.size(),
			float(chamber.jammed_time_left), ball_parts,
		])
	var ordered_bullets: Array = []
	if _main.runtime.bullet_pool != null and is_instance_valid(_main.runtime.bullet_pool):
		var pool_obj = _main.runtime.bullet_pool
		if "step_order" in pool_obj:
			for candidate in pool_obj.step_order:
				if candidate != null and is_instance_valid(candidate) and candidate.is_active:
					ordered_bullets.append(candidate)
		else:
			ordered_bullets = pool_obj.get_active_bullets()
		parts.append(int(pool_obj.next_spawn_serial))
	for bullet in ordered_bullets:
		parts.append([
			int(bullet.faction_id), int(bullet.spawn_serial), bullet.global_position,
			bullet.direction, float(bullet.age), float(bullet.speed),
			int(bullet.last_cell.x), int(bullet.last_cell.y), float(bullet.turret_hit_check_timer),
		])
	var controller = _main.runtime.event_controller
	if controller != null and is_instance_valid(controller):
		parts.append([
			bool(controller.event_roulette_enabled), float(controller.next_event_time_left),
			int(controller.last_event_faction), str(controller.last_event_effect),
			int(controller.reroll_count), bool(controller.is_presenting_event),
			float(controller._presentation_time_left), controller._pending_payload,
		])
	if _main.runtime.match_random != null:
		parts.append(_main.runtime.match_random.simulation_states())
	if _main.runtime.development != null:
		parts.append(_main.runtime.development.export_state())
	if _main.runtime.reserve_economy != null:
		parts.append(_main.runtime.reserve_economy.export_state())
	if _main.runtime.phase_event != null:
		parts.append(_main.runtime.phase_event.export_state())
	if _main.runtime.central_collapse != null and _main.runtime.central_collapse.is_triggered():
		parts.append(_main.runtime.central_collapse.export_state())
	if _main.runtime.gravity_field != null and bool(_main.runtime.gravity_field.active):
		parts.append(_main.runtime.gravity_field.export_state())
	return hash(parts)



func _update_gravity(tick: int) -> void:
	if not _gravity or _main == null:
		return
	var field = _main.runtime.gravity_field
	if field == null:
		return
	if tick == 21600:
		_gravity_recycled_start = int(_main.runtime.bullet_pool.recycled_bullets_total)
		_gravity_expired_start = int(_main.runtime.bullet_pool.expired_bullets_total)
		_gravity_territory_start = _json_counts(_main.runtime.battlefield.count_cells_by_team())
		_gravity_turret_health.clear()
		for entity_id in _main.runtime.combat_turrets.keys():
			var turret = _main.runtime.combat_turrets[entity_id]
			if turret != null and is_instance_valid(turret):
				_gravity_turret_health[int(entity_id)] = int(turret.health)
	if tick >= 24300 and not _gravity_end_captured:
		_gravity_end_captured = true
		_gravity_recycled_end = int(_main.runtime.bullet_pool.recycled_bullets_total)
		_gravity_expired_end = int(_main.runtime.bullet_pool.expired_bullets_total)
		_gravity_territory_end = _json_counts(_main.runtime.battlefield.count_cells_by_team())
	if not bool(field.active):
		return
	_gravity_peak = maxi(_gravity_peak, _main.runtime.bullet_pool.get_active_count())
	for entity_id in _main.runtime.combat_turrets.keys():
		var turret = _main.runtime.combat_turrets[entity_id]
		if turret == null or not is_instance_valid(turret):
			continue
		var entity_key: int = int(entity_id)
		var health_now: int = int(turret.health)
		if _gravity_turret_health.has(entity_key):
			var health_before: int = int(_gravity_turret_health[entity_key])
			if health_now < health_before:
				_gravity_turret_hits += 1
				_gravity_turret_damage += health_before - health_now
		_gravity_turret_health[entity_key] = health_now
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet == null or not is_instance_valid(bullet) or not bool(bullet.is_active):
			continue
		var serial: int = int(bullet.spawn_serial)
		# Denominator: every unique bullet that existed at any point inside the
		# live window (already in flight at apply, or spawned during it).
		_gravity_window_serials[serial] = true
		if not _gravity_window_start_captured:
			_gravity_window_start_serials[serial] = true
		elif not _gravity_window_start_serials.has(serial):
			_gravity_window_new_serials[serial] = true
		# Diagnostics are written inside Bullet.step_tick around the exact gravity
		# call, so ordinary wall bounces cannot be counted as gravity turns.
		if bool(bullet.gravity_diag_entered):
			_gravity_entered[serial] = true
			var field_time: float = float(bullet.gravity_diag_in_field_time)
			if field_time > float(_gravity_in_field_time.get(serial, 0.0)):
				_gravity_in_field_time[serial] = field_time
			var turned: float = float(bullet.gravity_diag_turn_total)
			if turned > float(_gravity_turn_by_serial.get(serial, 0.0)):
				_gravity_turn_by_serial[serial] = turned
			if turned > 0.000001:
				_gravity_deflected[serial] = true
	_gravity_window_start_captured = true


func _json_counts(counts: Dictionary) -> Dictionary:
	var out: Dictionary = {}
	for faction in range(4):
		out[str(faction)] = int(counts.get(faction, 0))
	return out


func _gravity_territory_delta() -> Dictionary:
	var out: Dictionary = {}
	for faction in range(4):
		var key := str(faction)
		out[key] = int(_gravity_territory_end.get(key, 0)) - int(_gravity_territory_start.get(key, 0))
	return out


func _gravity_turn_sum() -> float:
	var total: float = 0.0
	for value in _gravity_turn_by_serial.values():
		total += float(value)
	return total


func _gravity_window_counts() -> Dictionary:
	var eligible: int = _gravity_window_serials.size()
	var entered: int = 0
	var deflected: int = 0
	for serial in _gravity_window_serials.keys():
		if _gravity_entered.has(serial):
			entered += 1
		if _gravity_deflected.has(serial):
			deflected += 1
	return {
		"eligible": eligible,
		"entered": entered,
		"deflected": deflected,
		"coverage": (float(entered) / float(eligible)) if eligible > 0 else 0.0,
		"deflection_rate": (float(deflected) / float(entered)) if entered > 0 else 0.0,
	}



func _mean(values: Dictionary) -> float:
	if values.is_empty():
		return 0.0
	var total: float = 0.0
	for value in values.values():
		total += float(value)
	return total / float(values.size())


func _instant_loss() -> Dictionary:
	var out: Dictionary = {}
	for faction in range(4):
		out[str(faction)] = int(_collapse_before.get(faction, 0)) - int(_collapse_after.get(faction, 0))
	return out


func _update_collapse(tick: int) -> void:
	if not _collapse or _main == null:
		return
	var field = _main.runtime.central_collapse
	if field == null:
		return
	if _collapse_before.is_empty() and tick >= _collapse_apply - 1:
		_collapse_before = _main.runtime.battlefield.count_cells_by_team().duplicate()
	if _collapse_after.is_empty() and bool(field.is_triggered()):
		_collapse_after = _main.runtime.battlefield.count_cells_by_team().duplicate()
		_collapse_applied_tick = int(field.applied_tick())
		_collapse_changed = int(field.changed_cells())
		_collapse_loss = field.loss()
		for cell in CentralCollapseEventScript.cross_cells(
			int(_main.runtime.battlefield.grid_size), int(field.width())
		):
			_collapse_cells[cell] = true
			_collapse_owner[cell] = 4
	if _collapse_applied_tick < 0:
		return
	for cell in _collapse_cells.keys():
		var owner: int = int(_main.runtime.battlefield.owner_at(cell))
		if int(_collapse_owner.get(cell, 4)) == 4 and owner >= 0 and owner <= 3:
			_reclaim_by_faction[owner] += 1
		_collapse_owner[cell] = owner


func _capture_collapse_sample(second: int) -> void:
	var counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	_collapse_samples.append({
		"second": second,
		"neutral": int(_main.runtime.battlefield.count_neutral_cells()),
		"reclaim": _reclaim_by_faction.duplicate(),
		"territory": counts.duplicate(),
		"connected": _connected_cells_all(),
	})


func _connected_cells_all() -> Dictionary:
	var out: Dictionary = {}
	for faction in range(4):
		out[str(faction)] = _connected_cells(faction)
	return out


func _connected_cells(faction: int) -> int:
	var field = _main.runtime.battlefield
	if field == null:
		return 0
	var primary = _main.runtime.turrets.get(faction)
	var start := Vector2i(-1, -1)
	if primary != null and is_instance_valid(primary):
		start = field.world_to_cell(primary.global_position)
	if start.x < 0 or field.owner_at(start) != faction:
		start = Vector2i(-1, -1)
		for x in range(field.grid_size):
			for y in range(field.grid_size):
				if int(field.owners[x][y]) == faction:
					start = Vector2i(x, y)
					break
			if start.x >= 0:
				break
	if start.x < 0:
		return 0
	var seen: Dictionary = {start: true}
	var stack: Array[Vector2i] = [start]
	var count: int = 0
	while not stack.is_empty():
		var cell: Vector2i = stack.pop_back()
		count += 1
		for delta in [Vector2i(1, 0), Vector2i(-1, 0), Vector2i(0, 1), Vector2i(0, -1)]:
			var next: Vector2i = cell + delta
			if not field.is_inside(next) or seen.has(next):
				continue
			if int(field.owners[next.x][next.y]) != faction:
				continue
			seen[next] = true
			stack.append(next)
	return count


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
		if str(entry.get("detail", "")) == "eliminated":
			continue
		var totals: Dictionary = _totals[faction]
		totals["decisions"] += 1
		var ok: bool = bool(entry.get("ok", false))
		var action: int = int(entry.get("action", 0))
		var detail: String = str(entry.get("detail", ""))
		var extra: Dictionary = {
			"score": float(entry.get("score", 0.0)),
			"best_goal": int(entry.get("best_goal", -1)),
			"best_score": float(entry.get("best_score", 0.0)),
			"scores": entry.get("scores", {}),
			"evaluations": entry.get("evaluations", {}),
			"cost": int(entry.get("cost", 0)),
			"changed_cells": int(entry.get("changed_cells", 0)),
			"recovery_until": int(entry.get("recovery_until", 0)),
		}
		if bool(entry.get("switched", false)):
			totals["switches"] += 1
			_add_event(tick, faction, "switch", "goal=%s" % str(entry.get("goal_name", "")), extra)
		if bool(entry.get("emergency", false)):
			totals["emergency"] += 1
			_add_event(tick, faction, "emergency", "goal=%s" % str(entry.get("goal_name", "")), extra)
		if not ok and action != 0 and detail != "accumulating":
			totals["failures"] += 1
			if action == int(FactionAIState.Action.BUY_BALL):
				totals["failed_ball_buys"] += 1
			elif action == int(FactionAIState.Action.BUY_BLAST):
				totals["failed_blast_buys"] += 1
			elif action == int(FactionAIState.Action.BUILD_AUXILIARY):
				totals["failed_builds"] += 1
			_add_event(tick, faction, "failure", detail, extra)
		if detail == "accumulating":
			totals["accumulating"] += 1
		if not ok:
			continue
		# Successful actions only. A failed purchase is a failure, never a buy.
		if action == int(FactionAIState.Action.BUY_BALL):
			totals["ball_buys"] += 1
			totals["ball_spent"] += int(entry.get("cost", 0))
			_mark_first_buy(faction, int(tick / 60))
			_add_event(tick, faction, "buy", "ball", extra)
		elif action == int(FactionAIState.Action.BUY_BLAST):
			totals["blast_buys"] += 1
			totals["blast_spent"] += int(entry.get("cost", 0))
			totals["blast_cells"] += int(entry.get("changed_cells", 0))
			_mark_first_buy(faction, int(tick / 60))
			_add_event(tick, faction, "buy", "blast", extra)
		elif action == int(FactionAIState.Action.BUILD_AUXILIARY):
			totals["builds"] += 1
			totals["build_spent"] += int(entry.get("cost", 0))
			if int(totals["first_build_second"]) < 0:
				totals["first_build_second"] = int(tick / 60)
			_build_frame = {
				"tick": tick,
				"second": int(tick / 60),
				"faction": faction,
				"frame_wall_us": int(_frame_us[-1]) if not _frame_us.is_empty() else 0,
				"physics_cpu_us": int(_physics_us[-1]) if not _physics_us.is_empty() else 0,
				"process_cpu_us": int(_process_us[-1]) if not _process_us.is_empty() else 0,
				"site_query_us": int(_main.last_site_query_us),
				"build_action_us": int(_main.last_ai_commit_us),
			}
			_add_event(tick, faction, "build", "auxiliary", extra)


func _mark_first_buy(faction: int, second: int) -> void:
	if int(_totals[faction]["first_buy_second"]) < 0:
		_totals[faction]["first_buy_second"] = second


func _on_gate_hit(faction_id: int, gate_kind: String, _pending_before: int, _award: int, _ball_id: int) -> void:
	if faction_id < 0 or faction_id > 3:
		return
	var counts: Dictionary = _gate_counts[faction_id]
	counts[gate_kind] = int(counts.get(gate_kind, 0)) + 1


func _capture_costs() -> void:
	if _main == null:
		return
	if int(_main.last_site_query_us) > 0 and int(_main.last_site_query_us) != _last_site_us:
		_last_site_us = int(_main.last_site_query_us)
		_site_us.append(_last_site_us)
	if int(_main.last_blast_query_us) > 0 and int(_main.last_blast_query_us) != _last_blast_us:
		_last_blast_us = int(_main.last_blast_query_us)
		_blast_us.append(_last_blast_us)


func _maybe_capture_milestones() -> void:
	if _shot_dir == "":
		return
	if _gravity and int(_main.match_tick) >= 21630 and int(_main.match_tick) <= 21720:
		await _capture_shot("gravity_window")
	if int(_main.match_tick) >= 5 * 60:
		await _capture_shot("early")
	for event in _events:
		var kind: String = str(event.get("kind", ""))
		if kind == "buy":
			await _capture_shot("first_buy")
			if _post_buy_second < 0:
				_post_buy_second = int(event.get("second", 0)) + 2
		elif kind == "build":
			await _capture_shot("first_build")
			if _post_build_second < 0:
				_post_build_second = int(event.get("second", 0)) + 3
		elif kind == "emergency":
			await _capture_shot("emergency")
	if _post_build_second >= 0 and int(_main.match_tick / 60) >= _post_build_second:
		await _capture_shot("post_build")
	if _post_buy_second >= 0 and int(_main.match_tick / 60) >= _post_buy_second:
		await _capture_shot("post_buy")
	if not _shots.has("first_damage"):
		for faction in range(4):
			if int(_totals[faction]["first_damage_second"]) >= 0:
				await _capture_shot("first_damage")
				break
	if not _shots.has("elimination"):
		for faction in range(4):
			if int(_totals[faction]["eliminated_second"]) >= 0:
				await _capture_shot("elimination")
				break


func _capture_shot(name: String) -> void:
	if _shot_dir == "" or DisplayServer.get_name() == "headless" or _shots.has(name):
		return
	_shots[name] = true
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	if image == null:
		return
	var path: String = _shot_dir.path_join("%s_%s.png" % [_label, name])
	var error: Error = image.save_png(path)
	print("[A3] shot %s -> %s rc=%d" % [name, path, int(error)])


func _write_realtime() -> void:
	if _shot_dir == "":
		return
	var report: Dictionary = {
		"label": _label,
		"profile": _profile,
		"seed": _seed,
		"rotation": _rotation,
		"display": DisplayServer.get_name(),
		"fps": Engine.get_frames_per_second(),
		"frames": _summary(_frame_us),
		"physics_cpu": _summary(_physics_us),
		"process_cpu": _summary(_process_us),
		"plan": _summary(_plan_us),
		"commit": _summary(_commit_us),
		"site": _summary(_site_us),
		"build_frame": _build_frame,
		"shots": _shots.keys(),
		"end": {
			"reason": "elimination" if _main != null and _main.is_game_over else "timeout",
			"tick": int(_main.match_tick) if _main != null else -1,
		},
	}
	var file: FileAccess = FileAccess.open(_shot_dir.path_join("realtime_probe.json"), FileAccess.WRITE)
	if file != null:
		file.store_string(JSON.stringify(report, "", true, true))
		file.close()


func _add_event(tick: int, faction: int, kind: String, detail: String, extra: Dictionary = {}) -> void:
	var event: Dictionary = {
		"tick": tick,
		"second": int(tick / 60),
		"faction": faction,
		"kind": kind,
		"detail": detail,
	}
	for key in extra.keys():
		event[key] = extra[key]
	_events.append(event)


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
		totals["gates"] = _gate_counts[faction].duplicate()
		factions[str(faction)] = totals
	var total_shots: int = 0
	for faction in range(4):
		total_shots += int((factions[str(faction)] as Dictionary).get("final_shots", 0))
	if _gravity and _gravity_territory_end.is_empty() and _main.runtime.battlefield != null:
		_gravity_territory_end = _json_counts(_main.runtime.battlefield.count_cells_by_team())
	var result: Dictionary = {
		"config": {
			"label": _label,
			"mode": _mode,
			"profile": _profile if _mode == "ai" else 0,
			"event": _event,
			"seed": _seed,
			"rotation": _rotation,
			"seconds": _seconds,
			"speed": _speed,
			"grid": GRID_SIZE,
			"site_rule": "nearest_to_primary" if _mode == "fixed" else "ai_query",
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
		"phase_event": _main.runtime.phase_event.export_state() if _main.runtime.phase_event != null else {},
		"collapse": {
			"enabled": _collapse,
			"neutral": _neutral,
			"preview": _collapse_preview,
			"apply": _collapse_apply,
			"applied_tick": _collapse_applied_tick,
			"changed": _collapse_changed,
			"exact_loss": _collapse_loss.duplicate(),
			"before": _collapse_before,
			"after": _collapse_after,
			"instant_loss": _instant_loss(),
			"reclaim": _reclaim_by_faction.duplicate(),
			"samples": _collapse_samples,
		} if _collapse else {},
		"gravity": {
			"enabled": _gravity,
			"outer_ratio": _gravity_outer_ratio,
			"core_cells": _gravity_core_cells,
			"turn_rate": _gravity_turn_rate,
			"falloff": _gravity_falloff,
			"whole_match_shots": total_shots,
			"window_seconds": 45.0,
			"window_start_active": _gravity_window_start_serials.size(),
			"window_new_serials": _gravity_window_new_serials.size(),
			"window_eligible": _gravity_window_counts().get("eligible", 0),
			"window_entered": _gravity_window_counts().get("entered", 0),
			"window_deflected": _gravity_window_counts().get("deflected", 0),
			"window_coverage": _gravity_window_counts().get("coverage", 0.0),
			"window_deflection_rate": _gravity_window_counts().get("deflection_rate", 0.0),
			"whole_match_shot_ratio": (
				float(_gravity_window_counts().get("entered", 0)) / float(total_shots)
			) if total_shots > 0 else 0.0,
			"total_turn": _gravity_turn_sum(),
			"mean_in_field_time": _mean(_gravity_in_field_time),
			"peak_active": _gravity_peak,
			"recycled": _gravity_recycled_end - _gravity_recycled_start,
			"expired": _gravity_expired_end - _gravity_expired_start,
			"territory_start": _gravity_territory_start,
			"territory_end": _gravity_territory_end,
			"territory_delta": _gravity_territory_delta(),
			"turret_health_drops": _gravity_turret_hits,
			"turret_damage": _gravity_turret_damage,
		} if _gravity else {},
		"pre_event_hashes": _pre_event_hashes if _state_hash_enabled else [],
		"pre_event_hash_scope": "owners+turrets+chambers+balls+ordered_bullets+event_controller+rng+spawn_serial+economy+events" if _state_hash_enabled else "",
		"build_frame": _build_frame,
		"perf": {
			"iteration": _summary(_frame_us),
			"physics": _summary(_physics_us),
			"process": _summary(_process_us),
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
	_write_realtime()
	print("[A3] END label=%s mode=%s profile=%d seed=%d rotation=%d reason=%s tick=%d winner=%s" % [
		_label, _mode, _profile, _seed, _rotation, str(result["end"]["reason"]), int(_main.match_tick), winner_text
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
