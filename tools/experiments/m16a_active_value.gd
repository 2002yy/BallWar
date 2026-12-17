extends SceneTree

# M1-6A T4 active-operation value: paired baseline/active arms on classic_plains
# 40x40, fixed seed, faction 0 scripted human, factions 1-3 normal AI.
# Cases (EXP_CASE):
#   F_fire_timing : both start +512 fire. baseline continuous fire; active
#                   stockpiles (target 512), floods at 30 s, then continuous.
#   G_local_gravity: both start reserve 60 + 384 fire. baseline no cast; active
#                   casts at the first tick >= 3 s whose best own-fire cluster
#                   has >= 16 logical fire, using the same legal entry as AI.
#   D_diplomacy   : baseline no proposal; active proposes to the best AI target
#                   that evaluates accept=true, first opportunity from 5 s.
#   C_build_aux   : both start with 50 materials. baseline keeps materials;
#                   active builds auxiliary at the default legal near site and
#                   returns to production.
#   L_flood       : both start +1024 fire. baseline continuous regular fire;
#                   active casts flood once at 10 s (remaining is still fired).
# Run:
#   BALLWAR_HEADLESS_FAST=1 EXP_CASE=F_fire_timing EXP_ARM=active EXP_SEED=20505 \
#     EXP_OUT=<json> <godot> --headless --audio-driver Dummy --fixed-fps 60 --path . \
#     -s res://tools/experiments/m16a_active_value.gd

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const GRID: int = 40
const SLOT: int = 5
const FACTION_COUNT: int = 4

var _main: Node2D = null
var _case: String = "F_fire_timing"
var _arm: String = "baseline"
var _seed: int = 20505
var _seconds: float = 180.0


func _initialize() -> void:
	call_deferred("_run")


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"command", 0, [1, 2, 2, 2], [0, 1, 2, 3], _seed, GRID,
		"elimination", 15, 0, 2, SLOT, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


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


func _own_active_bullets() -> int:
	var pool = _main.runtime.bullet_pool
	if pool == null:
		return 0
	var n: int = 0
	for b in pool.active_bullets:
		if b != null and is_instance_valid(b) and bool(b.is_active) and int(b.faction_id) == 0:
			n += 1
	return n


func _turret_rows() -> Dictionary:
	var out: Dictionary = {}
	for f in range(FACTION_COUNT):
		out[str(f)] = []
	var ids: Array = _main.runtime.combat_turrets.keys()
	ids.sort()
	for entity_id in ids:
		var t = _main.runtime.combat_turrets[entity_id]
		if t == null or not is_instance_valid(t):
			continue
		var f: int = int(t.faction_id)
		if f < 0 or f >= FACTION_COUNT:
			continue
		(out[str(f)] as Array).append({
			"id": int(entity_id), "hp": maxi(0, int(t.health)), "max_hp": int(t.max_health),
			"level": int(t.upgrade_level), "alive": not bool(t.is_destroyed),
		})
	return out


func _snapshot(tick_index: int) -> Dictionary:
	var rt = _main.runtime
	var field = rt.battlefield
	var fs = rt.fire_system
	var territory: Dictionary = field.count_cells_by_team()
	var inventory: Dictionary = {}
	var accepted: Dictionary = {}
	var drawn: Dictionary = {}
	var regular_emitted: Dictionary = {}
	var regular_entities: Dictionary = {}
	var flood_emitted: Dictionary = {}
	var balls: Dictionary = {}
	var aux: Dictionary = {}
	var reserve: Dictionary = {}
	var materials: Dictionary = {}
	for f in range(FACTION_COUNT):
		inventory[str(f)] = int(fs.inventory[f])
		accepted[str(f)] = int(fs.accepted_total[f])
		drawn[str(f)] = int(fs.drawn_total[f])
		regular_emitted[str(f)] = int(fs.regular_emitted_total[f])
		regular_entities[str(f)] = int(fs.regular_entities_total[f])
		flood_emitted[str(f)] = int(fs.flood_emitted_total[f])
		balls[str(f)] = rt.chambers[f].balls.size()
		aux[str(f)] = int(rt.development.auxiliary_id(f))
		reserve[str(f)] = int(rt.development.reserve_balance(f))
		materials[str(f)] = int(rt.development.material_balance(f))
	var ally: Array = []
	for f in range(FACTION_COUNT):
		ally.append(int(rt.diplomacy.ally[f]))
	var gravity_active: Array = []
	if rt.local_gravity != null:
		for f in range(FACTION_COUNT):
			if rt.local_gravity.field_for_faction(f) != null:
				gravity_active.append(f)
	return {
		"second": snappedf(float(tick_index) / 60.0, 0.01),
		"tick": int(_main.match_tick),
		"territory": territory,
		"turrets": _turret_rows(),
		"live_turrets": {
			"0": int(rt.turret_roster.live_ids(0).size()) if rt.turret_roster != null else 0,
		},
		"inventory": inventory, "accepted_total": accepted, "drawn_total": drawn,
		"regular_emitted": regular_emitted, "regular_entities": regular_entities,
		"flood_emitted": flood_emitted,
		"balls": balls, "aux_ids": aux, "reserve": reserve, "materials": materials,
		"ally": ally, "gravity_active": gravity_active,
		"active_bullets": int(rt.bullet_pool.get_active_count()) if rt.bullet_pool != null else 0,
		"own_active_bullets": _own_active_bullets(),
		"reserve_target": int(fs.reserve_target[0]),
	}


func _best_gravity_candidate() -> Dictionary:
	var rt = _main.runtime
	var pool = rt.bullet_pool
	var field = rt.battlefield
	if pool == null or field == null:
		return {"value": 0, "center": Vector2.ZERO}
	var cell_size: float = float(field.cell_size)
	var map_size: float = float(field.grid_size) * cell_size
	var radius: float = cell_size * GameConfig.LOCAL_GRAVITY_RADIUS_CELLS
	var own_t = rt.turrets.get(0)
	if own_t == null or not is_instance_valid(own_t) or bool(own_t.is_destroyed):
		return {"value": 0, "center": Vector2.ZERO}
	var own_local: Vector2 = field.to_local(own_t.global_position)
	# strongest non-self alive faction
	var best_enemy: int = -1
	var best_cells: int = -1
	var counts: Dictionary = field.count_cells_by_team()
	for other in range(1, FACTION_COUNT):
		var c: int = int(counts.get(other, 0))
		if c > best_cells and rt.turret_roster != null and not rt.turret_roster.live_ids(other).is_empty():
			best_cells = c
			best_enemy = other
	var candidates: Array = []
	if best_enemy >= 0:
		var enemy_t = rt.turrets.get(best_enemy)
		if enemy_t != null and is_instance_valid(enemy_t):
			var enemy_local: Vector2 = field.to_local(enemy_t.global_position)
			for fraction in [0.35, 0.45, 0.55, 0.65]:
				candidates.append(own_local.lerp(enemy_local, fraction))
	for bullet in pool.active_bullets:
		if bullet == null or not is_instance_valid(bullet) or not bool(bullet.is_active):
			continue
		if int(bullet.faction_id) != 0 or bool(bullet.is_flood) or bool(bullet.gravity_immune):
			continue
		var lp: Vector2 = field.to_local(bullet.global_position)
		candidates.append(lp)
		candidates.append(lp + Vector2(radius * 0.35, 0.0))
		candidates.append(lp - Vector2(radius * 0.35, 0.0))
		candidates.append(lp + Vector2(0.0, radius * 0.35))
		candidates.append(lp - Vector2(0.0, radius * 0.35))
	var state = rt.local_gravity
	var best_value: int = 0
	var best_center: Vector2 = Vector2.ZERO
	var seen: Dictionary = {}
	for raw in candidates:
		var cand: Vector2 = raw
		cand = Vector2(clampf(cand.x, 0.0, map_size), clampf(cand.y, 0.0, map_size))
		var key: String = "%.4f,%.4f" % [cand.x, cand.y]
		if seen.has(key):
			continue
		seen[key] = true
		if not field.contains_local_point(cand, 0.0):
			continue
		if state.create_field(0, cand, map_size, cell_size) == null:
			continue
		var val: int = _main._local_gravity_affected_fire(0, cand, radius)
		if val > best_value:
			best_value = val
			best_center = cand
	return {"value": best_value, "center": best_center, "radius_fire": radius}


func _run() -> void:
	_case = OS.get_environment("EXP_CASE").strip_edges()
	_arm = OS.get_environment("EXP_ARM").strip_edges()
	if _case == "":
		_case = "F_fire_timing"
	if _arm == "":
		_arm = "baseline"
	if not _case in ["F_fire_timing", "G_local_gravity", "D_diplomacy", "C_build_aux", "L_flood"]:
		print("[M16AActive] ERROR unknown case %s" % _case)
		quit(2)
		return
	if not _arm in ["baseline", "active"]:
		print("[M16AActive] ERROR unknown arm %s" % _arm)
		quit(2)
		return
	var seed_env: String = OS.get_environment("EXP_SEED").strip_edges()
	if seed_env != "":
		_seed = int(seed_env)
	var sec_env: String = OS.get_environment("EXP_SECONDS").strip_edges()
	if sec_env != "":
		_seconds = float(sec_env)
	else:
		_seconds = 180.0 if _case in ["F_fire_timing", "D_diplomacy", "C_build_aux"] else (90.0 if _case == "G_local_gravity" else 120.0)
	paused = false
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "M16AActiveMain"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = _seed
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	if not _main.start_formal_match(_config(), true):
		print("[M16AActive] ERROR start failed")
		await _dispose()
		quit(2)
		return
	var rt = _main.runtime
	var fs = rt.fire_system
	# Identical controlled initial state for both arms of a case.
	var grants: Dictionary = {"fire": 0, "reserve": 0, "materials": 0}
	if _case == "F_fire_timing":
		grants = {"fire": 512, "reserve": 0, "materials": 0}
	elif _case == "G_local_gravity":
		grants = {"fire": 384, "reserve": 60, "materials": 0}
	elif _case == "C_build_aux":
		grants = {"fire": 0, "reserve": 0, "materials": 50}
	elif _case == "L_flood":
		grants = {"fire": 1024, "reserve": 0, "materials": 0}
	if int(grants["fire"]) > 0:
		fs.grant_initial_inventory(0, int(grants["fire"]))
	if int(grants["reserve"]) > 0:
		rt.development.reserve.set_initial_balance(0, int(grants["reserve"]))
	if int(grants["materials"]) > 0:
		rt.development.construction.set_initial_balance(0, int(grants["materials"]))
	var initial_inventory: int = int(fs.inventory[0])
	var human: int = int(FactionAIState.Controller.HUMAN)
	var action_info: Dictionary = {"case": _case, "arm": _arm, "done": false}
	var action_events: Array = []
	var snapshots: Array = []
	var max_ticks: int = int(round(_seconds * 60.0))
	var start_usec: int = Time.get_ticks_usec()
	var last_tick: int = -1
	var end_reason: String = "target_seconds"
	var upgrade_block_log: Array = []
	var last_snap_5s: int = -1
	if _arm == "active" and _case == "F_fire_timing":
		_main.set_fire_reserve_target(0, human, GameConfig.FIRE_RESERVE_TARGET_DEFAULT)
		action_info["stockpile_target"] = GameConfig.FIRE_RESERVE_TARGET_DEFAULT
	# snapshot initial controlled state before the first tick.
	snapshots.append(_snapshot(0))
	while int(_main.match_tick) < max_ticks:
		if _main.is_game_over:
			end_reason = "game_over"
			break
		await physics_frame
		var tick_now: int = int(_main.match_tick)
		if tick_now == last_tick:
			continue
		last_tick = tick_now
		if _arm == "active" and not bool(action_info.get("done", false)):
			if _case == "C_build_aux":
				if tick_now >= 6:
					_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), human)
					var query: Dictionary = _main.query_buildable_site(0)
					if bool(query.get("ok", false)):
						var cell: Vector2i = query.get("cell", Vector2i(-1, -1))
						var built: bool = _main._try_build_auxiliary(0, cell, human)
						var back: bool = _main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION), human)
						action_info["done"] = built
						action_info["tick"] = tick_now
						action_info["second"] = snappedf(float(tick_now) / 60.0, 0.01)
						action_info["cell"] = [cell.x, cell.y]
						action_info["ok"] = built
						action_info["returned_to_production"] = back
						if built:
							action_info["aux_id"] = int(rt.development.auxiliary_id(0))
					else:
						_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION), human)
						action_info["error"] = "no site"
			elif _case == "F_fire_timing":
				if tick_now >= 1800:
					var cast: Dictionary = _main._request_fire_flood(0, human)
					action_info["done"] = true
					action_info["tick"] = tick_now
					action_info["second"] = snappedf(float(tick_now) / 60.0, 0.01)
					action_info["ok"] = bool(cast.get("ok", false))
					action_info["amount"] = int(cast.get("amount", 0))
					action_info["reason"] = str(cast.get("reason", ""))
					action_info["inventory_before"] = int(fs.inventory[0])
					# After reserving the fan, release the stockpile floor so the
					# remaining fire keeps firing (still respecting the flood reserve).
					_main.set_fire_reserve_target(0, human, 0)
					action_info["returned_to_continuous"] = _main.get_faction_reserve_target(0) == 0
			elif _case == "L_flood":
				if tick_now >= 600:
					var cast: Dictionary = _main._request_fire_flood(0, human)
					action_info["done"] = true
					action_info["tick"] = tick_now
					action_info["second"] = snappedf(float(tick_now) / 60.0, 0.01)
					action_info["ok"] = bool(cast.get("ok", false))
					action_info["amount"] = int(cast.get("amount", 0))
					action_info["reason"] = str(cast.get("reason", ""))
					action_info["inventory_before"] = int(fs.inventory[0])
			elif _case == "G_local_gravity":
				if tick_now >= 180:
					var best: Dictionary = _best_gravity_candidate()
					if int(best.get("value", 0)) >= 16:
						var before_territory: Dictionary = rt.battlefield.count_cells_by_team()
						var res: Dictionary = _main.activate_local_gravity(0, best["center"], human)
						action_info["done"] = true
						action_info["tick"] = tick_now
						action_info["second"] = snappedf(float(tick_now) / 60.0, 0.01)
						action_info["ok"] = bool(res.get("ok", false))
						action_info["reason"] = str(res.get("reason", ""))
						action_info["affected_fire_candidate"] = int(best.get("value", 0))
						action_info["center_local"] = [snappedf((best["center"] as Vector2).x, 0.1), snappedf((best["center"] as Vector2).y, 0.1)]
						action_info["end_tick"] = int(res.get("end_tick", -1))
						action_info["cost"] = int(res.get("cost", 0))
						action_info["territory_at_cast"] = before_territory
						action_info["hp_at_cast"] = _turret_rows()
			elif _case == "D_diplomacy":
				if tick_now >= 300 and tick_now % 30 == 0:
					var best_target: int = -1
					var best_score: float = -999.0
					var best_eval: Dictionary = {}
					var best_terms: Dictionary = {}
					var best_rejected: Array = []
					for other in range(1, FACTION_COUNT):
						if rt.turret_roster == null or rt.turret_roster.live_ids(other).is_empty():
							continue
						if _main.get_diplomacy_state().has_ally(other):
							continue
						var terms: Dictionary = _main.get_diplomacy_proposal_terms(0, other)
						if not bool(terms.get("ok", false)):
							continue
						var ev: Dictionary = _main._diplomacy_ai_evaluation(0, other, int(terms.get("count", 0)))
						if bool(ev.get("accept", false)) and float(ev.get("score", -999.0)) > best_score:
							best_score = float(ev.get("score", -999.0))
							best_target = other
							best_eval = ev
							best_terms = terms
					if best_target >= 0:
						var res: Dictionary = _main.propose_alliance(0, best_target, human)
						action_info["done"] = true
						action_info["tick"] = tick_now
						action_info["second"] = snappedf(float(tick_now) / 60.0, 0.01)
						action_info["ok"] = bool(res.get("ok", false))
						action_info["accepted"] = bool(res.get("accepted", false))
						action_info["target"] = best_target
						action_info["cells"] = int(res.get("cells", 0))
						action_info["reason"] = str(res.get("reason", ""))
						action_info["terms_cells"] = int(best_terms.get("count", 0))
						action_info["ai_eval"] = best_eval
						action_info["result"] = res
		# snapshots every 5 s plus at 1 s after action trigger
		if tick_now % 300 == 0 and tick_now != last_snap_5s:
			last_snap_5s = tick_now
			snapshots.append(_snapshot(tick_now))
		if bool(action_info.get("done", false)) and not bool(action_info.get("post_snapshot_done", false)) and _case == "G_local_gravity":
			var trigger_tick: int = int(action_info.get("tick", -1))
			if trigger_tick >= 0 and tick_now >= trigger_tick + 300:
				action_info["post_5s_snapshot"] = _snapshot(tick_now)
				action_info["post_snapshot_done"] = true
	snapshots.append(_snapshot(int(_main.match_tick)))
	var wall_seconds: float = float(Time.get_ticks_usec() - start_usec) / 1000000.0
	var events: Array = []
	if rt.war_review != null:
		for rec in rt.war_review.records:
			var kind: String = str(rec.get("kind", ""))
			if kind in ["buy_ball", "buy_blast", "build", "turret_upgrade", "diplomacy", "local_gravity", "fire_flood", "elimination", "end", "turret_destroyed"]:
				events.append({
					"tick": int(rec.get("tick", 0)), "second": int(rec.get("second", 0)),
					"kind": kind, "faction": int(rec.get("faction", -1)),
					"detail": str(rec.get("detail", "")),
				})
	var out: Dictionary = {
		"ok": true,
		"case": _case,
		"arm": _arm,
		"seed": _seed,
		"map_id": MapRules.CLASSIC_PLAINS,
		"grid": GRID,
		"grants": grants,
		"initial_inventory_faction0": initial_inventory,
		"target_seconds": _seconds,
		"ticks": int(_main.match_tick),
		"sim_seconds": snappedf(float(_main.match_tick) / 60.0, 0.01),
		"end_reason": end_reason,
		"game_over": bool(_main.is_game_over),
		"wall_seconds": snappedf(wall_seconds, 0.01),
		"action": action_info,
		"snapshots": snapshots,
		"events": events,
	}
	await _dispose()
	var text: String = JSON.stringify(out)
	var out_path: String = OS.get_environment("EXP_OUT")
	if out_path != "":
		var f: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(text)
			f.close()
	print("[M16AActive] %s %s seed=%d sec=%.1f wall=%.1f action=%s" % [
		_case, _arm, _seed, float(out["sim_seconds"]), wall_seconds, JSON.stringify(action_info)
	])
	quit(0)
