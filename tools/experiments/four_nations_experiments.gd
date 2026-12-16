extends SceneTree

# M1-4 T2 four nations advantage and geopolitics experiments.
# Run fixed-step headless:
#   BALLWAR_HEADLESS_FAST=1 <godot> --headless --audio-driver Dummy --fixed-fps 60 \
#     --path . -s res://tools/experiments/four_nations_experiments.gd
# Optional EXP_OUT=<path> writes the full JSON; EXP_SKIP_NATURAL=1 skips 3-seed games;
# EXP_NATURAL_SECONDS=<n> caps natural match duration (default 900s).
# Output: one [FourNationsExperiment] {json} line plus optional EXP_OUT file.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const MAP_ID: String = MapRules.FOUR_NATIONS
const GRID: int = 40
const SLOT: int = 5
const BASE_SEED: int = 20303
const NATURAL_SEEDS: Array[int] = [20303, 20311, 20323]
const NATURAL_MAX_SECONDS: int = 900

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
	_main.name = "FourNationsExperimentMain"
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


func _change_matrix(field, initial_owners: Array) -> Dictionary:
	var flow: Dictionary = {}
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			var before: int = int(initial_owners[x][y])
			var now: int = int(field.owners[x][y])
			if before == now:
				continue
			var key: String = "%d>%d" % [before, now]
			flow[key] = int(flow.get(key, 0)) + 1
	return flow


func _turret_state(runtime) -> Dictionary:
	var out: Dictionary = {}
	for f in range(runtime.faction_count):
		var total_hp: int = 0
		var max_hp: int = 0
		var lives: int = 0
		var levels: Array = []
		for t in runtime.combat_turrets.values():
			if t == null or not is_instance_valid(t) or int(t.faction_id) != f:
				continue
			total_hp += int(t.health)
			max_hp += int(t.max_health)
			if not bool(t.is_destroyed):
				lives += 1
			levels.append(int(t.upgrade_level))
		levels.sort()
		out[str(f)] = {"hp": total_hp, "max_hp": max_hp, "live": lives, "levels": levels}
	return out


func _snapshot(tick_index: int) -> Dictionary:
	var rt = _main.runtime
	var field = rt.battlefield
	var fs = rt.fire_system
	var balls: Dictionary = {}
	var aux: Dictionary = {}
	var modes: Dictionary = {}
	var reserve: Dictionary = {}
	var materials: Dictionary = {}
	var inventory: Dictionary = {}
	var produced: Dictionary = {}
	var drawn: Dictionary = {}
	for f in range(4):
		balls[str(f)] = rt.chambers[f].balls.size()
		aux[str(f)] = int(rt.development.auxiliary_id(f))
		modes[str(f)] = int(rt.development.mode(f))
		reserve[str(f)] = rt.development.reserve_balance(f)
		materials[str(f)] = rt.development.material_balance(f)
		inventory[str(f)] = int(fs.inventory[f])
		produced[str(f)] = int(fs.accepted_total[f])
		drawn[str(f)] = int(fs.drawn_total[f])
	var ally: Array = []
	for f in range(4):
		ally.append(int(rt.diplomacy.ally[f]))
	var terrain = field.fortress
	return {
		"second": int(tick_index / 60),
		"tick": int(_main.match_tick),
		"territory": field.count_cells_by_team(),
		"balls": balls,
		"aux": aux,
		"modes": modes,
		"reserve": reserve,
		"materials": materials,
		"inventory": inventory,
		"produced": produced,
		"drawn": drawn,
		"turrets": _turret_state(rt),
		"ally": ally,
		"walls": terrain.export_wall_health() if terrain != null else [],
		"reflections": int(terrain.total_reflections) if terrain != null else 0,
		"absorbed": int(terrain.total_absorbed) if terrain != null else 0,
	}


func _run_natural(seed_value: int, max_seconds: int) -> Dictionary:
	var ok: bool = await _start("spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], seed_value)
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
	var first_capture_by_pair: Dictionary = {}
	for i in range(max_ticks):
		if _main.is_game_over:
			break
		await physics_frame
		if int(_main.match_tick) >= next_snapshot_tick:
			snapshots.append(_snapshot(next_snapshot_tick))
			next_snapshot_tick += 1800
	var wall_seconds: float = float(Time.get_ticks_usec() - start_usec) / 1000000.0
	snapshots.append(_snapshot(int(_main.match_tick)))
	var per_faction: Array = []
	for f in range(4):
		var modes_switches: int = 0
		per_faction.append({
			"faction": f,
			"archetype": str(MapRules.faction_display_name(MAP_ID, f)),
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
	return {
		"ok": true,
		"seed": seed_value,
		"ticks": int(_main.match_tick),
		"sim_seconds": float(_main.match_tick) / 60.0,
		"wall_seconds": wall_seconds,
		"game_over": bool(_main.is_game_over),
		"end_reason": "game_over" if bool(_main.is_game_over) else "timeout",
		"winner_text": str(winner_label.text) if winner_label != null else "",
		"territory": field.count_cells_by_team(),
		"territory_flow": _change_matrix(field, initial_owners),
		"factions": per_faction,
		"turrets_end": _turret_state(rt),
		"walls_end": field.fortress.export_wall_health() if field.fortress != null else [],
		"wall_reflections": int(field.fortress.total_reflections) if field.fortress != null else 0,
		"wall_absorbed": int(field.fortress.total_absorbed) if field.fortress != null else 0,
		"snapshots": snapshots,
		"events": events,
	}


func _volley_fresh(has_walls: bool, faction: int, starts: Array, target: Vector2, weight: int, speed: float = 240.0, max_steps: int = 180) -> Dictionary:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3], BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var field = rt.battlefield
	var terrain = field.fortress
	if not has_walls:
		field.detach_fortress()
		terrain = null
	var before_owners: Array = _copy_owners(field)
	var before_hp: Dictionary = {}
	for f in range(4):
		before_hp[str(f)] = int(rt.turrets[f].health)
	# Controlled volley: bullets step manually so no turret/chamber/AI process
	# contributes stray projectiles to the comparison.
	var bullets: Array = []
	for raw in starts:
		var start: Vector2 = raw
		var dir: Vector2 = (target - start).normalized()
		var bullet = rt.bullet_pool.spawn_bullet(faction, field.to_global(start), dir, field, rt.combat_turrets, weight)
		if bullet != null:
			bullet.spawn_frame = -1
			bullet.speed = speed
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
	var lost: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	var gained: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	for x in range(40):
		for y in range(40):
			var b0: int = int(before_owners[x][y])
			var now: int = int(field.owners[x][y])
			if before_owners[x][y] != field.owners[x][y] and b0 >= 0 and b0 < 4:
				lost[b0] = int(lost[b0]) + 1
				gained[now] = int(gained.get(now, 0)) + 1
	var damage: Dictionary = {}
	for f in range(4):
		damage[str(f)] = maxi(0, int(before_hp[str(f)]) - int(rt.turrets[f].health))
	return {
		"ok": true,
		"has_walls": has_walls,
		"attacker": faction,
		"weight": weight,
		"fortress_lost": int(lost[0]),
		"attacker_gained": int(gained.get(faction, 0)),
		"lost_by_faction": lost,
		"gained_by_faction": gained,
		"turret_damage_by_faction": damage,
		"fortress_turret_damage": int(damage["0"]),
		"wall_reflections": int(terrain.total_reflections) if terrain != null else 0,
		"wall_absorbed": int(terrain.total_absorbed) if terrain != null else 0,
	}


func _near_turret_volley(has_walls: bool) -> Dictionary:
	# Close-in controlled shots (simulating an auxiliary built on captured ground
	# within reach of the fortress turret) prove the turret itself can be hit.
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3], BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var field = rt.battlefield
	if not has_walls:
		field.detach_fortress()
	var target := Vector2(71.5, 71.5)
	var hp_before: int = int(rt.turrets[0].health)
	var bullets: Array = []
	for i in range(4):
		var start := Vector2(95.0 + float(i) * 4.0, 88.0 + float(i) * 2.0)
		var dir: Vector2 = (target - start).normalized()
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
		"turret_hp_before": hp_before,
		"turret_hp_after": int(rt.turrets[0].health),
		"turret_damage": maxi(0, hp_before - int(rt.turrets[0].health)),
	}


func _own_fan(has_walls: bool) -> Dictionary:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3], BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	var field = rt.battlefield
	var terrain = field.fortress
	if not has_walls:
		field.detach_fortress()
		terrain = null
	var turret = rt.turrets[0]
	var start: Vector2 = field.to_local(turret.global_position)
	var center := Vector2(260.0, 260.0)
	var base_dir: Vector2 = (center - start).normalized()
	var center_dist: float = start.distance_to(center)
	var blocked: int = 0
	var central_clear: bool = false
	var ray_angles: Array = []
	for i in range(21):
		var angle: float = deg_to_rad(float(i - 10) * 5.0)
		var dir: Vector2 = base_dir.rotated(angle)
		var muzzle: Vector2 = start + dir * 35.0
		var hit_before_center: bool = false
		if terrain != null:
			var contact: Dictionary = terrain.first_contact(muzzle, dir * (center_dist - 35.0))
			if bool(contact.get("ok", false)) and int(contact.get("wall_id", 0)) > 0:
				hit_before_center = true
		if hit_before_center:
			blocked += 1
		if absf(float(i - 10)) <= 2 and not hit_before_center:
			central_clear = true
		ray_angles.append({"deg": float(i - 10) * 5.0, "blocked": hit_before_center})
		var bullet = rt.bullet_pool.spawn_bullet(0, field.to_global(muzzle), dir, field, {}, 1)
		if bullet == null:
			continue
		bullet.spawn_frame = -1
		bullet.speed = 240.0
		for _step in range(90):
			if not bullet.is_active:
				break
			bullet.step_tick(1.0 / 60.0)
		if bullet != null and is_instance_valid(bullet):
			bullet.is_active = false
	var reached: int = 0
	for i in range(21):
		var angle2: float = deg_to_rad(float(i - 10) * 5.0)
		var dir2: Vector2 = base_dir.rotated(angle2)
		var muzzle2: Vector2 = start + dir2 * 35.0
		var probe = rt.bullet_pool.spawn_bullet(0, field.to_global(muzzle2), dir2, field, {}, 1)
		if probe == null:
			continue
		probe.spawn_frame = -1
		probe.speed = 240.0
		var max_travel: float = 0.0
		for _step2 in range(90):
			if not probe.is_active:
				break
			probe.step_tick(1.0 / 60.0)
			if probe != null and is_instance_valid(probe):
				max_travel = maxf(max_travel, field.to_local(probe.global_position).distance_to(start))
		if max_travel >= center_dist * 0.75:
			reached += 1
		if probe != null and is_instance_valid(probe):
			probe.is_active = false
	return {
		"ok": true,
		"has_walls": has_walls,
		"rays_total": 21,
		"rays_blocked_before_center": blocked,
		"central_lane_clear": central_clear,
		"sim_reached_75pct_center": reached,
		"ray_angles": ray_angles,
		"wall_reflections": int(terrain.total_reflections) if terrain != null else 0,
	}


func _settle_bullets(max_ticks: int = 300) -> void:
	var rt = _main.runtime
	for _i in range(max_ticks):
		var alive: int = 0
		for b in rt.bullet_pool.get_active_bullets():
			if b != null and is_instance_valid(b) and b.is_active:
				alive += 1
		if alive == 0:
			break
		await physics_frame


func _run_fortress_defense() -> Dictionary:
	var target := Vector2(71.5, 71.5)
	var east: Array = []
	for i in range(12):
		east.append(Vector2(300.0, 45.0 + float(i) * 8.0))
	var south: Array = []
	for i in range(12):
		south.append(Vector2(50.0 + float(i) * 6.0, 300.0))
	var gap: Array = []
	for i in range(12):
		gap.append(Vector2(250.0, 165.0 + float(i) * 3.0))
	var out: Dictionary = {}
	out["east"] = {
		"walls": await _volley_fresh(true, 1, east, target, 4),
		"no_walls": await _volley_fresh(false, 1, east, target, 4),
	}
	out["south"] = {
		"walls": await _volley_fresh(true, 3, south, target, 4),
		"no_walls": await _volley_fresh(false, 3, south, target, 4),
	}
	out["southeast_gap_route"] = {
		"walls": await _volley_fresh(true, 1, gap, target, 4),
		"no_walls": await _volley_fresh(false, 1, gap, target, 4),
	}
	out["near_turret"] = {
		"walls": await _near_turret_volley(true),
		"no_walls": await _near_turret_volley(false),
	}
	out["own_fire_fan"] = {
		"walls": await _own_fan(true),
		"no_walls": await _own_fan(false),
	}
	return out


func _industry_mode(one_ball: bool, mode: int, ticks: int) -> Dictionary:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3], BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	if one_ball:
		rt.chambers[1].set_initial_control_ball_count(1)
	paused = false
	if mode != int(DevelopmentState.Mode.PRODUCTION):
		_main.set_development_mode(1, mode, int(FactionAIState.Controller.HUMAN))
	var hits: Dictionary = {"launch": 0, "multiplier": 0, "reserve": 0, "materials": 0, "left": 0, "right": 0, "multiplier_fallback": 0}
	rt.chambers[1].gate_hit.connect(func(_f, kind, _p, _v, _b): hits[kind] = int(hits.get(kind, 0)) + 1)
	var fs = rt.fire_system
	for _i in range(ticks):
		await physics_frame
	return {
		"ok": true,
		"balls": rt.chambers[1].balls.size(),
		"mode": mode,
		"ticks": int(_main.match_tick),
		"sim_seconds": float(_main.match_tick) / 60.0,
		"gate_hits": hits,
		"accepted_logical_fire": int(fs.accepted_total[1]),
		"drawn_logical_fire": int(fs.drawn_total[1]),
		"inventory_end": int(fs.inventory[1]),
		"inventory_peak": int(fs.inventory_peak[1]),
		"inventory_positive_seconds": float(fs.inventory_positive_ticks[1]) / 60.0,
		"pending_end": int(rt.chambers[1].pending_count),
		"reserve_end": int(rt.development.reserve_balance(1)),
		"materials_end": int(rt.development.material_balance(1)),
	}


func _run_industry_development() -> Dictionary:
	var out: Dictionary = {}
	out["production_180s"] = {
		"one_ball": await _industry_mode(true, int(DevelopmentState.Mode.PRODUCTION), 10800),
		"two_balls": await _industry_mode(false, int(DevelopmentState.Mode.PRODUCTION), 10800),
	}
	out["reserve_60s"] = {
		"one_ball": await _industry_mode(true, int(DevelopmentState.Mode.RESERVE), 3600),
		"two_balls": await _industry_mode(false, int(DevelopmentState.Mode.RESERVE), 3600),
	}
	out["construction_60s"] = {
		"one_ball": await _industry_mode(true, int(DevelopmentState.Mode.CONSTRUCTION), 3600),
		"two_balls": await _industry_mode(false, int(DevelopmentState.Mode.CONSTRUCTION), 3600),
	}
	return out


func _military_fixture(level: int, stock: int, ticks: int) -> Dictionary:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3], BASE_SEED, true)
	if not ok:
		return {"ok": false}
	var rt = _main.runtime
	rt.turrets[3].upgrade_level = level
	# Normalize the controlled starting fire stock: the map default (200) is
	# replaced by the requested stock as pure initial state for this fixture.
	var fs = rt.fire_system
	var current: int = int(fs.inventory[3])
	if stock >= current:
		fs.grant_initial_inventory(3, stock - current)
	else:
		fs.inventory[3] = stock
		fs.epoch_base_inventory[3] = stock
		fs.inventory_peak[3] = stock
	var before: Dictionary = rt.battlefield.count_cells_by_team().duplicate()
	var enemy_hp_before: int = 0
	for f in [0, 1, 2]:
		enemy_hp_before += int(rt.turrets[f].health)
	var min_inv: int = 999999
	paused = false
	for _i in range(ticks):
		await physics_frame
		min_inv = mini(min_inv, int(fs.inventory[3]))
	var after: Dictionary = rt.battlefield.count_cells_by_team()
	var enemy_hp_after: int = 0
	for f in [0, 1, 2]:
		enemy_hp_after += int(rt.turrets[f].health)
	var ticks_run: int = maxi(1, int(_main.match_tick))
	return {
		"ok": true,
		"level_internal": level,
		"stock": stock,
		"ticks": int(_main.match_tick),
		"sim_seconds": float(ticks_run) / 60.0,
		"drawn": int(fs.drawn_total[3]),
		"accepted": int(fs.accepted_total[3]),
		"entities": int(fs.regular_entities_total[3]),
		"throughput_per_second": float(fs.drawn_total[3]) / (float(ticks_run) / 60.0),
		"inventory_end": int(fs.inventory[3]),
		"min_inventory": min_inv,
		"inventory_peak": int(fs.inventory_peak[3]),
		"inventory_positive_seconds": float(fs.inventory_positive_ticks[3]) / 60.0,
		"inventory_empty_ratio": 1.0 - float(fs.inventory_positive_ticks[3]) / float(ticks_run),
		"territory_gain": int(after.get(3, 0)) - int(before.get(3, 0)),
		"territory": after,
		"enemy_turret_damage": maxi(0, enemy_hp_before - enemy_hp_after),
		"conservation_gap": int(fs.conservation_gap(3)),
	}


func _run_military_throughput() -> Dictionary:
	var out: Dictionary = {}
	out["sufficient_inventory_1200_10s"] = {
		"level1": await _military_fixture(0, 1200, 600),
		"level2": await _military_fixture(1, 1200, 600),
	}
	out["natural_stock0_60s"] = {
		"level1": await _military_fixture(0, 0, 3600),
		"level2": await _military_fixture(1, 0, 3600),
	}
	out["stock0_vs_200_5s"] = {
		"level1_stock0": await _military_fixture(0, 0, 300),
		"level1_stock200": await _military_fixture(0, 200, 300),
		"level2_stock0": await _military_fixture(1, 0, 300),
		"level2_stock200": await _military_fixture(1, 200, 300),
	}
	out["stock0_vs_200_20s"] = {
		"level1_stock0": await _military_fixture(0, 0, 1200),
		"level1_stock200": await _military_fixture(0, 200, 1200),
		"level2_stock0": await _military_fixture(1, 0, 1200),
		"level2_stock200": await _military_fixture(1, 200, 1200),
	}
	return out


func _run_expansion_analysis() -> Dictionary:
	var check: Dictionary = MapRules.validate_initial_conditions(MAP_ID, GRID)
	var counts: Array = check.get("counts", [336, 380, 504, 380])
	var fill: Dictionary = MapDefinition.fill_region_owners(MapRules.initial_territory_regions(MAP_ID), GRID, 4)
	var owners: Array = fill.get("owners", [])
	var edges: Dictionary = MapDefinition.region_adjacency_edges(owners, GRID, 4)
	var shares: Dictionary = {}
	for f in range(4):
		shares[str(f)] = float(counts[f]) / 1600.0
	# Diplomacy proposal terms on the untouched initial state.
	var ok: bool = await _start("spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], BASE_SEED, true)
	var proposal_terms: Dictionary = {}
	if ok:
		for proposer in range(4):
			for target in range(4):
				if proposer == target:
					continue
				var terms: Dictionary = _main.get_diplomacy_proposal_terms(proposer, target)
				proposal_terms["%d>%d" % [proposer, target]] = {
					"ok": bool(terms.get("ok", false)),
					"reason": str(terms.get("reason", "")),
					"count": int(terms.get("count", 0)),
					"eligible": (terms.get("eligible", []) as Array).size(),
				}
	# Controlled equalized economy (all 1 ball, all level 1) across modes: no
	# territory input exists, so report actual per-faction output by chamber RNG.
	var equal_economy: Dictionary = {}
	for mode in [int(DevelopmentState.Mode.PRODUCTION), int(DevelopmentState.Mode.RESERVE), int(DevelopmentState.Mode.CONSTRUCTION)]:
		var mode_ok: bool = await _start("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3], BASE_SEED, true)
		if not mode_ok:
			continue
		var rt = _main.runtime
		for f in range(4):
			rt.chambers[f].set_initial_control_ball_count(1)
			rt.turrets[f].upgrade_level = 0
			rt.fire_system.inventory[f] = 0
			rt.fire_system.epoch_base_inventory[f] = 0
		paused = false
		for f in range(4):
			if mode != int(DevelopmentState.Mode.PRODUCTION):
				_main.set_development_mode(f, mode, int(FactionAIState.Controller.HUMAN))
		var fs = rt.fire_system
		for _i in range(3600):
			await physics_frame
		var per_faction: Dictionary = {}
		for f in range(4):
			per_faction[str(f)] = {
				"territory": int(counts[f]),
				"accepted": int(fs.accepted_total[f]),
				"drawn": int(fs.drawn_total[f]),
				"reserve": int(rt.development.reserve_balance(f)),
				"materials": int(rt.development.material_balance(f)),
			}
		equal_economy[str(mode)] = per_faction
	var victory_progress: Dictionary = {}
	for f in range(4):
		var occ: Dictionary = WinConditionEvaluator.evaluate_occupation({f: int(counts[f])}, 1600, 75, 4)
		victory_progress[str(f)] = {
			"cells": int(counts[f]),
			"share": shares[str(f)],
			"occupation_target_percent": 75,
			"initial_occupation_win": bool(occ.get("ended", false)),
		}
	return {
		"territory": counts,
		"shares": shares,
		"adjacency_edges": edges,
		"diplomacy_initial_terms": proposal_terms,
		"equalized_one_ball_economy_60s": equal_economy,
		"victory_progress": victory_progress,
	}


func _run_geopolitics() -> Dictionary:
	var out: Dictionary = {}
	var b_fill: Dictionary = MapDefinition.fill_region_owners(MapRules.initial_territory_regions(MAP_ID), GRID, 4)
	var b_edges: Dictionary = MapDefinition.region_adjacency_edges(b_fill.get("owners", []), GRID, 4)
	var a_fill: Dictionary = MapDefinition.fill_region_owners(MapDefinition.four_nations_alt_a_regions(), GRID, 4)
	var a_edges: Dictionary = MapDefinition.region_adjacency_edges(a_fill.get("owners", []), GRID, 4)
	out["scheme_a"] = {"edges": a_edges, "neighbour_pairs": a_edges.size(), "directed_diplomacy_pairs": a_edges.size() * 2, "regions": MapDefinition.four_nations_alt_a_regions()}
	out["scheme_b"] = {"edges": b_edges, "neighbour_pairs": b_edges.size(), "directed_diplomacy_pairs": b_edges.size() * 2, "regions": MapRules.initial_territory_regions(MAP_ID)}
	# Neighbour lists from each scheme.
	for scheme in ["scheme_a", "scheme_b"]:
		var e: Dictionary = out[scheme]["edges"]
		var neigh: Dictionary = {"0": [], "1": [], "2": [], "3": []}
		for key in e.keys():
			var parts: PackedStringArray = str(key).split("-")
			var a: int = int(parts[0])
			var b: int = int(parts[1])
			neigh[str(a)].append(b)
			neigh[str(b)].append(a)
		out[scheme]["neighbours"] = neigh
	return out


func _run() -> void:
	var out: Dictionary = {"map_id": MAP_ID, "grid": GRID, "base_seed": BASE_SEED, "natural_seeds": NATURAL_SEEDS}
	out["fortress_defense"] = await _run_fortress_defense()
	out["industry_development"] = await _run_industry_development()
	out["military_throughput"] = await _run_military_throughput()
	out["expansion_analysis"] = await _run_expansion_analysis()
	out["geopolitics"] = await _run_geopolitics()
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
	print("[FourNationsExperiment] " + text)
	quit(0)
