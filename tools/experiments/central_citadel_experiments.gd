extends SceneTree

# M1-5 T2 central citadel (7-faction free-for-all) experiments.
# Run fixed-step headless:
#   BALLWAR_HEADLESS_FAST=1 <godot> --headless --audio-driver Dummy --fixed-fps 60 \
#     --path . -s res://tools/experiments/central_citadel_experiments.gd
# Env: EXP_OUT=<json path>; EXP_SKIP_NATURAL=1; EXP_NATURAL_SECONDS=<n>.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const MAP_ID: String = MapRules.CENTRAL_CITADEL
const GRID: int = 60
const SLOT: int = 5
const BASE_SEED: int = 20505
const NATURAL_SEEDS: Array[int] = [20505, 20515, 20525]
const NATURAL_MAX_SECONDS: int = 900
const FACTION_COUNT: int = 7
const CONTROLLERS_AI: Array = [2, 2, 2, 2, 2, 2, 2]
const PERSONALITIES: Array = [0, 1, 2, 3, 0, 1, 2]
const CONTROLLERS_HUMAN: Array = [1, 1, 1, 1, 1, 1, 1]

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _dispose() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	var audio = _main.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.03).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	await process_frame


func _config(play_mode: String, human_faction: int, controllers: Array, personalities: Array, seed_value: int = BASE_SEED) -> Dictionary:
	return FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, personalities, seed_value, GRID,
		"elimination", 15, 0, 2, SLOT, true,
		MAP_ID, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _start(play_mode: String, human_faction: int, controllers: Array, personalities: Array, seed_value: int = BASE_SEED, pause_after: bool = false) -> bool:
	await _dispose()
	paused = false
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "CentralCitadelExperimentMain"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = seed_value
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var ok: bool = _main.start_formal_match(_config(play_mode, human_faction, controllers, personalities, seed_value), true)
	if ok and pause_after:
		paused = true
	await process_frame
	return ok


func _copy_owners(field) -> Array:
	var out: Array = []
	for x in range(field.grid_size):
		out.append((field.owners[x] as Array).duplicate())
	return out


func _zero_all_inventories() -> void:
	var fs = _main.runtime.fire_system
	for f in range(FACTION_COUNT):
		fs.inventory[f] = 0
		fs.epoch_base_inventory[f] = 0
		fs.inventory_peak[f] = 0
		fs.accepted_total[f] = 0
		fs.drawn_total[f] = 0
		fs.flood_emitted_total[f] = 0
		fs.regular_emitted_total[f] = 0
		fs.regular_entities_total[f] = 0
		fs.flood_entities_total[f] = 0
		fs.inventory_positive_ticks[f] = 0


func _terrain_snapshot(field) -> Dictionary:
	var terrain = field.fortress
	if terrain == null:
		return {"present": false}
	return {
		"present": true,
		"wall_count": int(terrain.wall_count()),
		"wall_health": terrain.export_wall_health(),
		"blocked_cells": int(terrain.blocked_cells().size()),
		"reflections": int(terrain.total_reflections),
		"absorbed": int(terrain.total_absorbed),
	}


# --- A: central defense -----------------------------------------------------

func _defense_volley(direction_index: int, has_walls: bool, weight: int = 4, max_steps: int = 180) -> Dictionary:
	var ok: bool = await _start("lab", 0, CONTROLLERS_HUMAN, PERSONALITIES, BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var field = rt.battlefield
	var terrain = field.fortress
	if not has_walls:
		field.detach_fortress()
		terrain = null
	var cs: float = float(field.cell_size)
	var center := Vector2(30.0, 30.0) * cs
	var base_angle: float = deg_to_rad(float(direction_index) * 60.0)
	var attacker: int = direction_index + 1
	var before_owners: Array = _copy_owners(field)
	var central_hp_before: int = int(rt.turrets[0].health)
	var bullets: Array = []
	# 12 lanes spread across the attacker's 60-degree front at radius 14.5 cells
	# (outside the central scaled region; inside the outer nation's territory).
	for i in range(12):
		var offset_deg: float = -22.0 + float(i) * 4.0
		var a: float = base_angle + deg_to_rad(offset_deg)
		var start: Vector2 = center + Vector2(cos(a), sin(a)) * (14.5 * cs)
		var dir: Vector2 = (center - start).normalized()
		var bullet = rt.bullet_pool.spawn_bullet(attacker, field.to_global(start), dir, field, rt.combat_turrets, weight)
		if bullet != null:
			bullet.spawn_frame = -1
			bullet.speed = 240.0
			bullets.append(bullet)
	for _i in range(max_steps):
		var alive: int = 0
		for b in bullets:
			if b != null and is_instance_valid(b) and b.is_active:
				b.step_tick(1.0 / 60.0)
				if b.is_active:
					alive += 1
		if alive == 0:
			break
	for b in bullets:
		if b != null and is_instance_valid(b):
			b.is_active = false
	var central_lost: int = 0
	var attacker_gained: int = 0
	var lost_from: Dictionary = {}
	for f in range(FACTION_COUNT):
		lost_from[str(f)] = 0
	for x in range(GRID):
		for y in range(GRID):
			var b0: int = int(before_owners[x][y])
			var now: int = int(field.owners[x][y])
			if b0 != now and b0 >= 0 and b0 < FACTION_COUNT:
				lost_from[str(b0)] = int(lost_from[str(b0)]) + 1
				if b0 == 0:
					central_lost += 1
				if now == attacker:
					attacker_gained += 1
	return {
		"ok": true,
		"direction": direction_index,
		"attacker": attacker,
		"has_walls": has_walls,
		"weight": weight,
		"central_lost": central_lost,
		"attacker_gained": attacker_gained,
		"lost_from": lost_from,
		"central_turret_damage": maxi(0, central_hp_before - int(rt.turrets[0].health)),
		"wall_reflections": int(terrain.total_reflections) if terrain != null else 0,
		"wall_absorbed": int(terrain.total_absorbed) if terrain != null else 0,
	}


func _near_central_turret(has_walls: bool) -> Dictionary:
	var ok: bool = await _start("lab", 0, CONTROLLERS_HUMAN, PERSONALITIES, BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var field = rt.battlefield
	if not has_walls:
		field.detach_fortress()
	var cs: float = float(field.cell_size)
	var center := Vector2(30.0, 30.0) * cs
	var hp_before: int = int(rt.turrets[0].health)
	var bullets: Array = []
	# Four close-in weight-4 shells from just inside the wall ring (simulating an
	# attacker that has established a position next to the central turret).
	for i in range(4):
		var a: float = deg_to_rad(float(i) * 90.0 + 15.0)
		var start: Vector2 = center + Vector2(cos(a), sin(a)) * (3.5 * cs)
		var dir: Vector2 = (center - start).normalized()
		var bullet = rt.bullet_pool.spawn_bullet(2, field.to_global(start), dir, field, rt.combat_turrets, 4)
		if bullet != null:
			bullet.spawn_frame = -1
			bullet.speed = 200.0
			bullets.append(bullet)
	for _i in range(60):
		for b in bullets:
			if b != null and is_instance_valid(b) and b.is_active:
				b.step_tick(1.0 / 60.0)
		if int(rt.turrets[0].health) < hp_before:
			break
	for b in bullets:
		if b != null and is_instance_valid(b):
			b.is_active = false
	return {
		"ok": true,
		"has_walls": has_walls,
		"central_turret_hp_before": hp_before,
		"central_turret_hp_after": int(rt.turrets[0].health),
		"central_turret_damage": maxi(0, hp_before - int(rt.turrets[0].health)),
	}


func _central_own_fan(has_walls: bool) -> Dictionary:
	var ok: bool = await _start("lab", 0, CONTROLLERS_HUMAN, PERSONALITIES, BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var field = rt.battlefield
	var terrain = field.fortress
	if not has_walls:
		field.detach_fortress()
		terrain = null
	var cs: float = float(field.cell_size)
	var center := Vector2(30.0, 30.0) * cs
	var total: int = 72
	var blocked: int = 0
	var directions_blocked: Array = []
	for i in range(total):
		var a: float = deg_to_rad(float(i) * 5.0)
		var dir: Vector2 = Vector2(cos(a), sin(a))
		var hit: bool = false
		if terrain != null:
			var contact: Dictionary = terrain.first_contact(center, dir * (22.0 * cs))
			if bool(contact.get("ok", false)) and int(contact.get("wall_id", 0)) > 0:
				hit = true
		if hit:
			blocked += 1
			directions_blocked.append(float(i) * 5.0)
	return {
		"ok": true,
		"has_walls": has_walls,
		"rays_total": total,
		"rays_blocked": blocked,
		"blocked_degrees": directions_blocked,
		"open_rays": total - blocked,
	}


func _run_central_defense() -> Dictionary:
	var directions: Array = []
	for d in range(6):
		var walls: Dictionary = await _defense_volley(d, true)
		var no_walls: Dictionary = await _defense_volley(d, false)
		directions.append({"direction": d, "walls": walls, "no_walls": no_walls})
	# Sum across six directions.
	var sum_central_lost_walls: int = 0
	var sum_central_lost_no_walls: int = 0
	var sum_turret_damage_walls: int = 0
	var sum_turret_damage_no_walls: int = 0
	var sum_reflections: int = 0
	for entry in directions:
		sum_central_lost_walls += int((entry["walls"] as Dictionary).get("central_lost", 0))
		sum_central_lost_no_walls += int((entry["no_walls"] as Dictionary).get("central_lost", 0))
		sum_turret_damage_walls += int((entry["walls"] as Dictionary).get("central_turret_damage", 0))
		sum_turret_damage_no_walls += int((entry["no_walls"] as Dictionary).get("central_turret_damage", 0))
		sum_reflections += int((entry["walls"] as Dictionary).get("wall_reflections", 0))
	return {
		"directions": directions,
		"summary": {
			"central_lost_walls": sum_central_lost_walls,
			"central_lost_no_walls": sum_central_lost_no_walls,
			"central_lost_reduction_percent": (100.0 * float(sum_central_lost_no_walls - sum_central_lost_walls) / float(maxi(1, sum_central_lost_no_walls))),
			"central_turret_damage_walls": sum_turret_damage_walls,
			"central_turret_damage_no_walls": sum_turret_damage_no_walls,
			"wall_reflections": sum_reflections,
		},
		"near_turret": {
			"walls": await _near_central_turret(true),
			"no_walls": await _near_central_turret(false),
		},
		"own_fan": {
			"walls": await _central_own_fan(true),
			"no_walls": await _central_own_fan(false),
		},
	}


# --- B: ring scan -----------------------------------------------------------

func _ring_scan_run(scan_ticks: int = 1200) -> Dictionary:
	var ok: bool = await _start("lab", 0, CONTROLLERS_HUMAN, PERSONALITIES, BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var fs = rt.fire_system
	_zero_all_inventories()
	var initial_rotation: float = float(rt.turrets[0].rotation)
	var initial_phase: float = float(rt.turrets[0].sweep_phase)
	var central_ring: bool = bool(rt.turrets[0].ring_scan)
	var outer_ring: bool = bool(rt.turrets[1].ring_scan)
	fs.grant_initial_inventory(0, 900)
	var seen_bullets: Dictionary = {}
	var shot_bins: Array[int] = [0, 0, 0, 0, 0, 0]
	var rotation_bins: Array[int] = [0, 0, 0, 0, 0, 0]
	var shot_angles: Array = []
	var rot_start: float = float(rt.turrets[0].rotation)
	var rot_end: float = rot_start
	var outer_min: float = 999.0
	var outer_max: float = -999.0
	var outer_center: float = float(rt.turrets[1].center_angle)
	paused = false
	for _i in range(scan_ticks):
		await physics_frame
		var turret0 = rt.turrets[0]
		var rot: float = float(turret0.rotation)
		rot_end = rot
		var rot_deg: float = fposmod(rad_to_deg(rot), 360.0)
		rotation_bins[int(floor(fposmod(rot_deg + 30.0, 360.0) / 60.0)) % 6] += 1
		var outer_rot: float = float(rt.turrets[1].rotation)
		var outer_rel: float = angle_difference(outer_center, outer_rot)
		outer_min = minf(outer_min, outer_rel)
		outer_max = maxf(outer_max, outer_rel)
		for b in rt.bullet_pool.get_active_bullets():
			if b == null or not is_instance_valid(b) or not b.is_active:
				continue
			if int(b.faction_id) != 0:
				continue
			var bid: int = int(b.get("spawn_serial")) if b.get("spawn_serial") != null else 0
			if bid <= 0:
				bid = -b.get_instance_id()
			if seen_bullets.has(bid):
				continue
			seen_bullets[bid] = true
			var dir_raw = b.get("direction")
			var dir: Vector2 = dir_raw if dir_raw is Vector2 else Vector2.RIGHT
			var deg: float = fposmod(rad_to_deg(dir.angle()), 360.0)
			shot_angles.append(deg)
			shot_bins[int(floor(fposmod(deg + 30.0, 360.0) / 60.0)) % 6] += 1
	var elapsed: float = float(scan_ticks) / 60.0
	var expected_delta: float = elapsed * float(rt.turrets[0].ring_scan_speed)
	var measured_delta: float = rot_end - rot_start
	return {
		"ok": true,
		"ticks": scan_ticks,
		"elapsed_seconds": elapsed,
		"initial_rotation": initial_rotation,
		"initial_phase": initial_phase,
		"central_ring": central_ring,
		"outer_ring": outer_ring,
		"angular_speed_configured": float(rt.turrets[0].ring_scan_speed),
		"measured_delta_rotation": measured_delta,
		"expected_delta_rotation": expected_delta,
		"period_seconds_configured": TAU / float(rt.turrets[0].ring_scan_speed),
		"rotation_sector_ticks": rotation_bins,
		"shot_sector_counts": shot_bins,
		"shots_total": shot_angles.size(),
		"shot_angles": shot_angles,
		"outer_sweep_relative_min": outer_min,
		"outer_sweep_relative_max": outer_max,
		"inventory_end": int(fs.inventory[0]),
		"drawn": int(fs.drawn_total[0]),
	}


func _run_ring_scan() -> Dictionary:
	var first: Dictionary = await _ring_scan_run(1200)
	# Same-seed fresh match must reproduce the initial ring phase deterministically.
	var ok2: bool = await _start("lab", 0, CONTROLLERS_HUMAN, PERSONALITIES, BASE_SEED, true)
	var repeat_initial: Dictionary = {}
	if ok2:
		repeat_initial = {
			"initial_rotation": float(_main.runtime.turrets[0].rotation),
			"initial_phase": float(_main.runtime.turrets[0].sweep_phase),
		}
	var first_rotation: float = float(first.get("initial_rotation", 0.0))
	var first_phase: float = float(first.get("initial_phase", 0.0))
	var phase_match: bool = absf(float(repeat_initial.get("initial_rotation", 999.0)) - first_rotation) <= 0.0001 \
		and absf(float(repeat_initial.get("initial_phase", 999.0)) - first_phase) <= 0.0001
	return {"run": first, "same_seed_initial": repeat_initial, "same_seed_phase_match": phase_match}


# --- C: central economy -----------------------------------------------------

func _central_mode(balls: int, mode: int, ticks: int, zero_others: bool = true) -> Dictionary:
	var ok: bool = await _start("lab", 0, CONTROLLERS_HUMAN, PERSONALITIES, BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var fs = rt.fire_system
	if zero_others:
		_zero_all_inventories()
		for f in range(1, FACTION_COUNT):
			rt.chambers[f].set_initial_control_ball_count(1)
	rt.chambers[0].set_initial_control_ball_count(balls)
	paused = false
	if mode != int(DevelopmentState.Mode.PRODUCTION):
		_main.set_development_mode(0, mode, int(FactionAIState.Controller.HUMAN))
	var hits: Dictionary = {"launch": 0, "multiplier": 0, "reserve": 0, "materials": 0}
	rt.chambers[0].gate_hit.connect(func(_f, kind, _p, _v, _b): hits[kind] = int(hits.get(kind, 0)) + 1)
	for _i in range(ticks):
		await physics_frame
	return {
		"ok": true,
		"balls": rt.chambers[0].balls.size(),
		"mode": mode,
		"sim_seconds": float(_main.match_tick) / 60.0,
		"gate_hits": hits,
		"accepted_logical_fire": int(fs.accepted_total[0]),
		"drawn_logical_fire": int(fs.drawn_total[0]),
		"inventory_end": int(fs.inventory[0]),
		"inventory_peak": int(fs.inventory_peak[0]),
		"inventory_positive_seconds": float(fs.inventory_positive_ticks[0]) / 60.0,
		"pending_end": int(rt.chambers[0].pending_count),
		"reserve_end": int(rt.development.reserve_balance(0)),
		"materials_end": int(rt.development.material_balance(0)),
	}


func _run_all_seven_production(ticks: int = 7200) -> Dictionary:
	var ok: bool = await _start("lab", 0, CONTROLLERS_HUMAN, PERSONALITIES, BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var fs = rt.fire_system
	_zero_all_inventories()
	paused = false
	for _i in range(ticks):
		await physics_frame
	var accepted: Array = []
	var reserve: Array = []
	var materials: Array = []
	var outer_sum: int = 0
	for f in range(FACTION_COUNT):
		accepted.append(int(fs.accepted_total[f]))
		reserve.append(int(rt.development.reserve_balance(f)))
		materials.append(int(rt.development.material_balance(f)))
		if f > 0:
			outer_sum += int(fs.accepted_total[f])
	var ball_counts: Array = []
	for f in range(FACTION_COUNT):
		ball_counts.append(rt.chambers[f].balls.size())
	return {
		"ok": true,
		"sim_seconds": float(_main.match_tick) / 60.0,
		"balls": ball_counts,
		"accepted_by_faction": accepted,
		"central_accepted": int(accepted[0]),
		"outer_sum_accepted": outer_sum,
		"outer_max_accepted": int(accepted.slice(1).max()) if accepted.size() > 1 else 0,
		"central_vs_outer_max_ratio": float(accepted[0]) / float(maxi(1, int(accepted.slice(1).max()))) if accepted.size() > 1 else 0.0,
		"central_vs_outer_sum_ratio": float(accepted[0]) / float(maxi(1, outer_sum)),
	}


func _run_central_economy() -> Dictionary:
	var out: Dictionary = {}
	var modes: Array = [
		["production", int(DevelopmentState.Mode.PRODUCTION), 10800],
		["reserve", int(DevelopmentState.Mode.RESERVE), 7200],
		["construction", int(DevelopmentState.Mode.CONSTRUCTION), 7200],
	]
	for spec in modes:
		var mode_name: String = str(spec[0])
		var mode_value: int = int(spec[1])
		var ticks: int = int(spec[2])
		var mode_out: Dictionary = {}
		for balls in [1, 2, 3, 4]:
			mode_out["%d_balls" % balls] = await _central_mode(balls, mode_value, ticks)
		out[mode_name] = mode_out
	out["all_seven_default_production_120s"] = await _run_all_seven_production(7200)
	return out


# --- D: diplomacy / adjacency ----------------------------------------------

func _run_diplomacy_adjacency() -> Dictionary:
	var ok: bool = await _start("spectate", -1, CONTROLLERS_AI, PERSONALITIES, BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var field = rt.battlefield
	var owners: Array = _copy_owners(field)
	var edges: Dictionary = MapDefinition.region_adjacency_edges(owners, GRID, FACTION_COUNT)
	var neighbours: Dictionary = {}
	for f in range(FACTION_COUNT):
		neighbours[str(f)] = []
	for key in edges.keys():
		var parts: PackedStringArray = str(key).split("-")
		var a: int = int(parts[0])
		var b: int = int(parts[1])
		(neighbours[str(a)] as Array).append(b)
		(neighbours[str(b)] as Array).append(a)
	var terms: Dictionary = {}
	var reachable_pairs: int = 0
	for p in range(FACTION_COUNT):
		for t in range(FACTION_COUNT):
			if p == t:
				continue
			var result: Dictionary = _main.get_diplomacy_proposal_terms(p, t)
			terms["%d>%d" % [p, t]] = {
				"ok": bool(result.get("ok", false)),
				"reason": str(result.get("reason", "")),
				"count": int(result.get("count", 0)),
				"eligible": (result.get("eligible", []) as Array).size(),
			}
			if bool(result.get("ok", false)):
				reachable_pairs += 1
	return {
		"ok": true,
		"edges": edges,
		"neighbours": neighbours,
		"central_neighbours": neighbours.get("0", []),
		"outer_neighbour_pairs": {
			"1-2": int(edges.get("1-2", 0)),
			"2-3": int(edges.get("2-3", 0)),
			"3-4": int(edges.get("3-4", 0)),
			"4-5": int(edges.get("4-5", 0)),
			"5-6": int(edges.get("5-6", 0)),
			"1-6": int(edges.get("1-6", 0)),
		},
		"directed_total_pairs": FACTION_COUNT * (FACTION_COUNT - 1),
		"reachable_directed_pairs": reachable_pairs,
		"terms": terms,
	}


# --- E: natural 7-faction games --------------------------------------------

func _snapshot(tick_index: int) -> Dictionary:
	var rt = _main.runtime
	var field = rt.battlefield
	var fs = rt.fire_system
	var territory: Dictionary = field.count_cells_by_team()
	var balls: Dictionary = {}
	var aux: Dictionary = {}
	var modes: Dictionary = {}
	var reserve: Dictionary = {}
	var materials: Dictionary = {}
	var inventory: Dictionary = {}
	var produced: Dictionary = {}
	var drawn: Dictionary = {}
	var turrets_live: Dictionary = {}
	var levels: Dictionary = {}
	for f in range(FACTION_COUNT):
		balls[str(f)] = rt.chambers[f].balls.size()
		aux[str(f)] = int(rt.development.auxiliary_id(f))
		modes[str(f)] = int(rt.development.mode(f))
		reserve[str(f)] = rt.development.reserve_balance(f)
		materials[str(f)] = rt.development.material_balance(f)
		inventory[str(f)] = int(fs.inventory[f])
		produced[str(f)] = int(fs.accepted_total[f])
		drawn[str(f)] = int(fs.drawn_total[f])
		turrets_live[str(f)] = 0 if rt.turret_roster == null else rt.turret_roster.live_ids(f).size()
		levels[str(f)] = []
	for t in rt.combat_turrets.values():
		if t == null or not is_instance_valid(t):
			continue
		var fid: int = int(t.faction_id)
		if fid >= 0 and fid < FACTION_COUNT:
			(levels[str(fid)] as Array).append(int(t.upgrade_level))
	for f in range(FACTION_COUNT):
		(levels[str(f)] as Array).sort()
	var ally: Array = []
	for f in range(FACTION_COUNT):
		ally.append(int(rt.diplomacy.ally[f]))
	var terrain = field.fortress
	return {
		"second": int(tick_index / 60),
		"tick": int(_main.match_tick),
		"territory": territory,
		"balls": balls,
		"aux": aux,
		"modes": modes,
		"reserve": reserve,
		"materials": materials,
		"inventory": inventory,
		"produced": produced,
		"drawn": drawn,
		"turrets_live": turrets_live,
		"levels": levels,
		"ally": ally,
		"walls": terrain.export_wall_health() if terrain != null else [],
		"reflections": int(terrain.total_reflections) if terrain != null else 0,
		"central_owner_alive": int(territory.get(0, 0)) > 0 and int(turrets_live["0"]) > 0,
	}


func _run_natural(seed_value: int, max_seconds: int) -> Dictionary:
	var ok: bool = await _start("spectate", -1, CONTROLLERS_AI, PERSONALITIES, seed_value)
	if not ok:
		return {"ok": false, "seed": seed_value}
	var rt = _main.runtime
	var field = rt.battlefield
	var fs = rt.fire_system
	var initial_owners: Array = _copy_owners(field)
	_main.enable_war_review()
	_main._war_review_summary(0)
	var snapshots: Array = []
	var max_ticks: int = max_seconds * 60
	var start_usec: int = Time.get_ticks_usec()
	var next_snapshot_tick: int = 1800
	var central_eliminated_tick: int = -1
	var central_territory_min: int = int(field.count_cells_by_team().get(0, 0))
	var central_territory_max: int = central_territory_min
	for _i in range(max_ticks):
		if _main.is_game_over:
			break
		await physics_frame
		var central_live: int = 0 if rt.turret_roster == null else rt.turret_roster.live_ids(0).size()
		if central_eliminated_tick < 0 and central_live == 0:
			central_eliminated_tick = int(_main.match_tick)
		var central_cells: int = int(rt.battlefield.count_cells_by_team().get(0, 0))
		central_territory_min = mini(central_territory_min, central_cells)
		central_territory_max = maxi(central_territory_max, central_cells)
		if int(_main.match_tick) >= next_snapshot_tick:
			snapshots.append(_snapshot(next_snapshot_tick))
			next_snapshot_tick += 1800
	var wall_seconds: float = float(Time.get_ticks_usec() - start_usec) / 1000000.0
	snapshots.append(_snapshot(int(_main.match_tick)))
	var per_faction: Array = []
	for f in range(FACTION_COUNT):
		per_faction.append({
			"faction": f,
			"display": MapRules.faction_display_name(MAP_ID, f),
			"produced": int(fs.accepted_total[f]),
			"drawn": int(fs.drawn_total[f]),
			"flood_fired": int(fs.flood_emitted_total[f]),
			"flood_casts": int(fs.flood_casts[f]),
			"regular_entities": int(fs.regular_entities_total[f]),
			"flood_entities": int(fs.flood_entities_total[f]),
			"inventory_end": int(fs.inventory[f]),
			"inventory_peak": int(fs.inventory_peak[f]),
			"inventory_positive_seconds": float(fs.inventory_positive_ticks[f]) / 60.0,
			"inventory_empty_ratio": 1.0 - float(fs.inventory_positive_ticks[f]) / float(maxi(1, int(_main.match_tick))),
			"territory": int(field.count_cells_by_team().get(f, 0)),
			"balls_end": int(rt.chambers[f].balls.size()),
			"aux_id": int(rt.development.auxiliary_id(f)),
			"reserve_end": int(rt.development.reserve_balance(f)),
			"materials_end": int(rt.development.material_balance(f)),
			"live_turrets": 0 if rt.turret_roster == null else int(rt.turret_roster.live_ids(f).size()),
			"conservation_gap": int(fs.conservation_gap(f)),
		})
	var events: Array = []
	if rt.war_review != null:
		for rec in rt.war_review.records:
			var kind: String = str(rec.get("kind", ""))
			if kind in ["buy_ball", "buy_blast", "build", "turret_upgrade", "diplomacy", "local_gravity", "fire_flood", "elimination", "end"]:
				events.append({
					"tick": int(rec.get("tick", 0)),
					"second": int(rec.get("second", 0)),
					"kind": kind,
					"faction": int(rec.get("faction", -1)),
					"detail": str(rec.get("detail", "")),
				})
	var winner_label = _main._hud_ref("winner_label", null)
	var flow: Dictionary = {}
	for x in range(GRID):
		for y in range(GRID):
			var before: int = int(initial_owners[x][y])
			var now: int = int(field.owners[x][y])
			if before == now:
				continue
			var key: String = "%d>%d" % [before, now]
			flow[key] = int(flow.get(key, 0)) + 1
	return {
		"ok": true,
		"seed": seed_value,
		"ticks": int(_main.match_tick),
		"sim_seconds": float(_main.match_tick) / 60.0,
		"wall_seconds": wall_seconds,
		"game_over": bool(_main.is_game_over),
		"end_reason": "game_over" if bool(_main.is_game_over) else "timeout",
		"winner_text": str(winner_label.text) if winner_label != null else "",
		"central_eliminated_tick": central_eliminated_tick,
		"central_survival_seconds": (float(central_eliminated_tick) / 60.0) if central_eliminated_tick >= 0 else float(_main.match_tick) / 60.0,
		"central_territory_min": central_territory_min,
		"central_territory_max": central_territory_max,
		"territory": field.count_cells_by_team(),
		"territory_flow": flow,
		"factions": per_faction,
		"walls_end": field.fortress.export_wall_health() if field.fortress != null else [],
		"wall_reflections": int(field.fortress.total_reflections) if field.fortress != null else 0,
		"wall_absorbed": int(field.fortress.total_absorbed) if field.fortress != null else 0,
		"snapshots": snapshots,
		"events": events,
	}


func _run() -> void:
	var out: Dictionary = {
		"map_id": MAP_ID,
		"grid": GRID,
		"base_seed": BASE_SEED,
		"natural_seeds": NATURAL_SEEDS,
	}
	if OS.get_environment("EXP_NATURAL_ONLY") != "1":
		out["central_defense"] = await _run_central_defense()
		out["ring_scan"] = await _run_ring_scan()
		out["central_economy"] = await _run_central_economy()
		out["diplomacy_adjacency"] = await _run_diplomacy_adjacency()
	if OS.get_environment("EXP_SKIP_NATURAL") != "1":
		var natural: Array = []
		var seconds_env: String = OS.get_environment("EXP_NATURAL_SECONDS").strip_edges()
		var max_seconds: int = NATURAL_MAX_SECONDS
		if seconds_env != "":
			max_seconds = maxi(60, int(seconds_env))
		for seed_value in NATURAL_SEEDS:
			natural.append(await _run_natural(int(seed_value), max_seconds))
		out["natural_games"] = natural
	await _dispose()
	var text: String = JSON.stringify(out)
	var out_path: String = OS.get_environment("EXP_OUT")
	if out_path != "":
		var f: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(text)
			f.close()
	print("[CentralCitadelExperiment] " + text)
	quit(0)
