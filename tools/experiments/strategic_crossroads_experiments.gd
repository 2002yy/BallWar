extends SceneTree

# M1-3 T2 strategic crossroads comparative experiments.
# Run fixed-step headless:
#   BALLWAR_HEADLESS_FAST=1 <godot> --headless --audio-driver Dummy --fixed-fps 60 \
#     --path . -s res://tools/experiments/strategic_crossroads_experiments.gd
# Output: one [StrategicExperiment] {json} line plus optional EXP_OUT json file.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const MAP_ID: String = MapRules.STRATEGIC_CROSSROADS
const GRID: int = 40
const SEED: int = 20303
const SLOT: int = 5
const NATURAL_TICKS: int = 5400  # 90 simulated seconds
const LOADED_TICKS: int = 3600  # 60 simulated seconds with equal injected fire

var _main: Node2D = null
var _natural_ticks_override: int = 0


func _initialize() -> void:
	call_deferred("_run")


func _dispose() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	var audio = _main.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.05).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	await process_frame


func _config(play_mode: String, human_faction: int, controllers: Array, personalities: Array) -> Dictionary:
	return FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, personalities, SEED, GRID,
		"elimination", 15, 0, 2, SLOT, true,
		MAP_ID, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _start(play_mode: String, human_faction: int, controllers: Array, personalities: Array) -> bool:
	await _dispose()
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "StrategicExperimentMain"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var ok: bool = _main.start_formal_match(_config(play_mode, human_faction, controllers, personalities), true)
	await process_frame
	return ok


func _copy_owners(field) -> Array:
	var out: Array = []
	for x in range(field.grid_size):
		out.append((field.owners[x] as Array).duplicate())
	return out


func _central_owner_counts(field) -> Dictionary:
	var out: Dictionary = {"neutral": 0}
	for f in range(field.faction_count):
		out[str(f)] = 0
	for x in range(16, 24):
		for y in range(16, 24):
			var o: int = int(field.owners[x][y])
			if o == field.neutral_owner_id():
				out["neutral"] += 1
			elif o >= 0 and o < field.faction_count:
				out[str(o)] += 1
	return out


func _turret_health(field, runtime) -> Dictionary:
	var out: Dictionary = {}
	for f in range(runtime.faction_count):
		var total: int = 0
		for turret in runtime.combat_turrets.values():
			if turret != null and is_instance_valid(turret) and int(turret.faction_id) == f:
				total += int(turret.health)
		out[str(f)] = total
	return out


func _terrain_snapshot(field) -> Dictionary:
	var terrain = field.fortress
	if terrain == null:
		return {"present": false}
	return {
		"present": true,
		"wall_health": terrain.export_wall_health(),
		"blocked_cells": terrain.blocked_cells().size(),
		"reflections": int(terrain.total_reflections),
		"absorbed": int(terrain.total_absorbed),
		"breakable_destroyed": _breakable_destroyed(terrain),
	}


func _breakable_destroyed(terrain) -> int:
	var n: int = 0
	for id in range(1, int(terrain.wall_count()) + 1):
		if bool(terrain.is_wall_breakable(id)) and int(terrain.wall_hp(id)) <= 0:
			n += 1
	return n


func _run_natural_variant(variant_name: String, with_load: bool = false) -> Dictionary:
	var ok: bool = await _start("spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3])
	if not ok:
		return {"variant": variant_name, "ok": false}
	var runtime = _main.runtime
	var field = runtime.battlefield
	if variant_name == "no_walls":
		field.detach_fortress()
	elif variant_name == "gates_destroyed":
		var terrain = field.fortress
		for wall_id in [2, 4, 6, 8]:
			terrain.damage_wall(wall_id, FortressTerrain.WALL_HEALTH)
	var initial_owners: Array = _copy_owners(field)
	var initial_wall_hp: Array = []
	if field.fortress != null:
		initial_wall_hp = field.fortress.export_wall_health()
	var first_neutral: Dictionary = {}
	var first_enemy: Dictionary = {}
	var first_gate_destroyed_tick: int = -1 if variant_name != "gates_destroyed" else 0
	var gate_destroyed_ticks: Dictionary = {}
	var snapshots: Array = []
	var start_usec: int = Time.get_ticks_usec()
	var natural_limit: int = LOADED_TICKS if with_load else (_natural_ticks_override if _natural_ticks_override > 0 else NATURAL_TICKS)
	for tick_index in range(1, natural_limit + 1):
		await physics_frame
		var tick: int = int(_main.match_tick)
		if with_load:
			if tick_index == 30:
				for f in range(4):
					runtime.fire_system.add(f, 400)
			if tick_index == 60:
				for f in range(4):
					_main._request_fire_flood(f, int(runtime.ai_state.controller_kind[f]))
		if field.fortress != null and variant_name == "walls_intact":
			for wall_id in [2, 4, 6, 8]:
				if not gate_destroyed_ticks.has(str(wall_id)) and int(field.fortress.wall_hp(wall_id)) <= 0:
					gate_destroyed_ticks[str(wall_id)] = tick
					if first_gate_destroyed_tick < 0:
						first_gate_destroyed_tick = tick
		if first_neutral.is_empty() or first_enemy.is_empty():
			for x in range(field.grid_size):
				for y in range(field.grid_size):
					var now: int = int(field.owners[x][y])
					var before: int = int(initial_owners[x][y])
					if now == before:
						continue
					if before == field.neutral_owner_id():
						if first_neutral.is_empty() and now >= 0 and now < field.faction_count:
							first_neutral = {"tick": tick, "faction": now, "x": x, "y": y}
					elif before >= 0 and before < field.faction_count and now >= 0 and now < field.faction_count and now != before:
						if first_enemy.is_empty():
							first_enemy = {"tick": tick, "from": before, "to": now, "x": x, "y": y}
		if tick_index % 900 == 0:
			snapshots.append({
				"second": tick_index / 60,
				"territory": field.count_cells_by_team(),
				"neutral": int(field.count_neutral_cells()),
				"wall_health": field.fortress.export_wall_health() if field.fortress != null else [],
				"turrets_hp": _turret_health(field, runtime),
			})
	var wall_seconds: float = float(Time.get_ticks_usec() - start_usec) / 1000000.0
	# Final territory deltas.
	var neutral_captured: int = 0
	var enemy_captured_from: Dictionary = {"0": 0, "1": 0, "2": 0, "3": 0}
	var enemy_captured_by: Dictionary = {"0": 0, "1": 0, "2": 0, "3": 0}
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			var now: int = int(field.owners[x][y])
			var before: int = int(initial_owners[x][y])
			if now == before:
				continue
			if before == field.neutral_owner_id() and now >= 0 and now < field.faction_count:
				neutral_captured += 1
			elif before >= 0 and before < field.faction_count and now >= 0 and now < field.faction_count and now != before:
				enemy_captured_from[str(before)] = int(enemy_captured_from[str(before)]) + 1
				enemy_captured_by[str(now)] = int(enemy_captured_by[str(now)]) + 1
	var damage_by_faction: Dictionary = {"0": 0, "1": 0, "2": 0, "3": 0}
	var total_damage: int = 0
	for turret in runtime.combat_turrets.values():
		if turret == null or not is_instance_valid(turret):
			continue
		var fid: int = int(turret.faction_id)
		if fid < 0 or fid >= runtime.faction_count:
			continue
		var dmg: int = maxi(0, int(turret.max_health) - int(turret.health))
		damage_by_faction[str(fid)] = int(damage_by_faction[str(fid)]) + dmg
		total_damage += dmg
	var result: Dictionary = {
		"variant": variant_name,
		"loaded": with_load,
		"ok": true,
		"ticks": int(_main.match_tick),
		"sim_seconds": float(_main.match_tick) / 60.0,
		"wall_seconds": wall_seconds,
		"territory": field.count_cells_by_team(),
		"neutral_remaining": int(field.count_neutral_cells()),
		"central_owners": _central_owner_counts(field),
		"first_neutral_capture": first_neutral,
		"first_enemy_capture": first_enemy,
		"neutral_captured": neutral_captured,
		"enemy_captured_from": enemy_captured_from,
		"enemy_captured_by": enemy_captured_by,
		"enemy_total_captured": int(enemy_captured_by["0"]) + int(enemy_captured_by["1"]) + int(enemy_captured_by["2"]) + int(enemy_captured_by["3"]),
		"turret_health": _turret_health(field, runtime),
		"turret_damage_by_faction": damage_by_faction,
		"turret_damage_total": total_damage,
		"terrain": _terrain_snapshot(field),
		"initial_wall_health": initial_wall_hp,
		"first_gate_destroyed_tick": first_gate_destroyed_tick,
		"gate_destroyed_ticks": gate_destroyed_ticks,
		"snapshots": snapshots,
	}
	return result


func _run_gate_route_controlled() -> Dictionary:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3])
	if not ok:
		return {"ok": false}
	var runtime = _main.runtime
	var field = runtime.battlefield
	var terrain = field.fortress
	var cs: float = float(field.cell_size)
	var out: Dictionary = {"ok": true}
	for mode in ["intact", "destroyed"]:
		if mode == "destroyed":
			terrain.damage_wall(2, FortressTerrain.WALL_HEALTH)
		_main._clear_bullets()
		var wall_rect: Rect2 = terrain.wall_rect(2)
		var start := Vector2(wall_rect.position.x - cs * 0.5, wall_rect.position.y + wall_rect.size.y * 0.5)
		var bullet = runtime.bullet_pool.spawn_bullet(0, field.to_global(start), Vector2.RIGHT, field, {}, 2)
		bullet.spawn_frame = -1
		var max_x: float = start.x
		var wall_hp_before: int = int(terrain.wall_hp(2))
		var trapped: bool = false
		for step in range(120):
			if not bullet.is_active:
				break
			bullet.step_tick(1.0 / 60.0)
			max_x = maxf(max_x, field.to_local(bullet.global_position).x)
			if field.to_local(bullet.global_position).x >= wall_rect.end.x:
				trapped = true
		var captured_cells: Array = []
		# Right-side cells are red initially; count blue ownership after the shot.
		var right_cells_blue: int = 0
		for x in range(int(wall_rect.end.x / cs), min(GRID, int(wall_rect.end.x / cs) + 3)):
			if int(field.owners[x][14]) == 0 or int(field.owners[x][15]) == 0:
				right_cells_blue += 1
				captured_cells.append([x, 14 if int(field.owners[x][14]) == 0 else 15])
		# Gate footprint itself: right column may become blue after crossing.
		for x in range(int(wall_rect.position.x / cs), int(wall_rect.end.x / cs)):
			for y in range(int(wall_rect.position.y / cs), int(wall_rect.end.y / cs)):
				if int(field.owners[x][y]) == 0 and (x >= 20):
					right_cells_blue += 1
					captured_cells.append([x, y])
		out[mode] = {
			"wall_hp_before": wall_hp_before,
			"wall_hp_after": int(terrain.wall_hp(2)),
			"bullet_alive": bool(bullet.is_active),
			"crossed_wall_x": trapped,
			"max_x": max_x,
			"wall_right_x": wall_rect.end.x,
			"blue_claimed_cells": right_cells_blue,
			"claimed_cells": captured_cells,
		}
		# Reset north-wall cell owners for the next mode fixture by restarting
		await _start("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3])
		runtime = _main.runtime
		field = runtime.battlefield
		terrain = field.fortress
	return out


func _grant_reserve(faction: int, amount: int) -> void:
	var economy = _main._active_reserve_economy()
	if economy != null:
		var current: int = int(economy.balance(faction))
		var add: int = mini(ReserveEconomy.CAPACITY - current, maxi(0, amount - current))
		if add > 0:
			economy.commit_divert(faction, add)


func _run_gravity_volley(use_field: bool) -> Dictionary:
	var ok: bool = await _start("lab", 0, [1, 1, 1, 1], [0, 1, 2, 3])
	if not ok:
		return {"ok": false, "use_field": use_field}
	var runtime = _main.runtime
	var field = runtime.battlefield
	var terrain = field.fortress
	var cs: float = float(field.cell_size)
	# Destroy the north gate as the breach; the local gravity lens sits over the
	# opening and bends blue shells toward/past the breach.
	terrain.damage_wall(2, FortressTerrain.WALL_HEALTH)
	if use_field:
		_grant_reserve(0, GameConfig.LOCAL_GRAVITY_RESERVE_COST + 10)
		var center_local := Vector2(20.0 * cs, 15.5 * cs)
		var activated: Dictionary = _main.activate_local_gravity(0, center_local, int(FactionAIState.Controller.HUMAN))
		if not bool(activated.get("ok", false)):
			return {"ok": false, "use_field": use_field, "reason": "gravity_activate_failed:%s" % str(activated.get("reason", ""))}
	var initial_owners: Array = _copy_owners(field)
	_main._clear_bullets()
	# Deterministic fan of blue shells approaching from the north-west side of
	# the wall arm toward the breach. Speed 180 px/s, weight 1, 12 shells.
	var spawned: int = 0
	for i in range(12):
		var y_cell: float = 9.0 + float(i % 4) * 0.9
		var x_cell: float = 14.5 + float(i / 4) * 0.8
		var start := Vector2(x_cell * cs, y_cell * cs)
		var dir := Vector2(1.0, 0.12 + float(i % 3) * 0.04).normalized()
		var bullet = runtime.bullet_pool.spawn_bullet(0, field.to_global(start), dir, field, {}, 1)
		if bullet != null:
			bullet.spawn_frame = -1
			bullet.speed = 180.0
			spawned += 1
	for tick in range(360):
		var alive: int = 0
		for b in runtime.bullet_pool.get_active_bullets():
			if b != null and is_instance_valid(b) and b.is_active:
				alive += 1
		if alive == 0:
			break
		await physics_frame
	var neutral_captured: int = 0
	var enemy_captured: int = 0
	var total_changed: int = 0
	for x in range(GRID):
		for y in range(GRID):
			var now: int = int(field.owners[x][y])
			var before: int = int(initial_owners[x][y])
			if now == before:
				continue
			total_changed += 1
			if before == field.neutral_owner_id() and now == 0:
				neutral_captured += 1
			elif before >= 1 and before <= 3 and now == 0:
				enemy_captured += 1
	var terrain_snap: Dictionary = _terrain_snapshot(field)
	terrain_snap.erase("present")
	return {
		"ok": true,
		"use_field": use_field,
		"spawned": spawned,
		"neutral_captured": neutral_captured,
		"enemy_captured": enemy_captured,
		"total_changed": total_changed,
		"territory": field.count_cells_by_team(),
		"neutral_remaining": int(field.count_neutral_cells()),
		"central_owners": _central_owner_counts(field),
		"terrain": terrain_snap,
	}


func _run() -> void:
	var out: Dictionary = {"map_id": MAP_ID, "grid": GRID, "seed": SEED, "natural_ticks": NATURAL_TICKS}
	var natural_ticks_env: String = OS.get_environment("EXP_NATURAL_TICKS").strip_edges()
	var natural_ticks: int = NATURAL_TICKS
	if natural_ticks_env != "":
		natural_ticks = maxi(60, int(natural_ticks_env))
	out["natural_ticks"] = natural_ticks
	_natural_ticks_override = natural_ticks
	if OS.get_environment("EXP_CONTROLLED_ONLY") != "1":
		var natural: Dictionary = {}
		for variant in ["no_walls", "walls_intact", "gates_destroyed"]:
			natural[variant] = await _run_natural_variant(variant, false)
		out["natural"] = natural
		if OS.get_environment("EXP_SKIP_LOADED") != "1":
			var loaded: Dictionary = {}
			for variant in ["no_walls", "walls_intact", "gates_destroyed"]:
				loaded[variant] = await _run_natural_variant(variant, true)
			out["loaded_same_fire"] = loaded
	out["gate_route_controlled"] = await _run_gate_route_controlled()
	out["gravity_no_field"] = await _run_gravity_volley(false)
	out["gravity_with_field"] = await _run_gravity_volley(true)
	await _dispose()
	var text: String = JSON.stringify(out)
	var out_path: String = OS.get_environment("EXP_OUT")
	if out_path != "":
		var f: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(text)
			f.close()
	print("[StrategicExperiment] " + text)
	quit(0)
