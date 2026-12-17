extends SceneTree

# M1-6A T2 economy strategy controlled comparison on classic_plains 40x40.
# Faction 0 follows a scripted human protocol; factions 1-3 run normal AI.
# Strategies (EXP_STRATEGY):
#   A_production  : PRODUCTION for the whole run (no investment)
#   B_reserve_ball: RESERVE until first control ball (80) bought, then PRODUCTION
#   C_build_aux   : CONSTRUCTION until auxiliary built (50 materials), then PRODUCTION
#   D_upgrade     : CONSTRUCTION until primary upgraded Lv1->Lv2 (30 materials), then PRODUCTION
# Run:
#   BALLWAR_HEADLESS_FAST=1 EXP_STRATEGY=A_production EXP_SEED=20505 EXP_OUT=<json> \
#     <godot> --headless --audio-driver Dummy --fixed-fps 60 --path . \
#     -s res://tools/experiments/m16a_economy_strategy.gd

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const GRID: int = 40
const SLOT: int = 5
const FACTION_COUNT: int = 4
const TARGET_TICKS: int = 18000 # 300 s
const SNAP_TICKS: Array = [3600, 7200, 10800, 18000]

var _main: Node2D = null
var _strategy: String = "A_production"
var _seed: int = 20505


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
			"id": int(entity_id),
			"hp": maxi(0, int(t.health)),
			"max_hp": int(t.max_health),
			"level": int(t.upgrade_level),
			"alive": not bool(t.is_destroyed),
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
	var inventory_peak: Dictionary = {}
	var empty_ratio: Dictionary = {}
	var balls: Dictionary = {}
	var modes: Dictionary = {}
	var reserve: Dictionary = {}
	var materials: Dictionary = {}
	var aux: Dictionary = {}
	for f in range(FACTION_COUNT):
		balls[str(f)] = rt.chambers[f].balls.size()
		modes[str(f)] = int(rt.development.mode(f))
		reserve[str(f)] = int(rt.development.reserve_balance(f))
		materials[str(f)] = int(rt.development.material_balance(f))
		aux[str(f)] = int(rt.development.auxiliary_id(f))
		inventory[str(f)] = int(fs.inventory[f])
		accepted[str(f)] = int(fs.accepted_total[f])
		drawn[str(f)] = int(fs.drawn_total[f])
		regular_emitted[str(f)] = int(fs.regular_emitted_total[f])
		regular_entities[str(f)] = int(fs.regular_entities_total[f])
		flood_emitted[str(f)] = int(fs.flood_emitted_total[f])
		inventory_peak[str(f)] = int(fs.inventory_peak[f])
		empty_ratio[str(f)] = snappedf(1.0 - float(fs.inventory_positive_ticks[f]) / float(maxi(1, tick_index)), 0.001)
	return {
		"second": int(tick_index / 60),
		"tick": int(_main.match_tick),
		"territory": territory,
		"balls": balls,
		"modes": modes,
		"reserve": reserve,
		"materials": materials,
		"aux_ids": aux,
		"inventory": inventory,
		"accepted_total": accepted,
		"drawn_total": drawn,
		"regular_emitted": regular_emitted,
		"regular_entities": regular_entities,
		"flood_emitted": flood_emitted,
		"inventory_peak": inventory_peak,
		"inventory_empty_ratio": empty_ratio,
		"turrets": _turret_rows(),
	}


func _check_protocol(protocol: Dictionary) -> void:
	var rt = _main.runtime
	if int(rt.ai_state.controller_kind[0]) != int(FactionAIState.Controller.HUMAN):
		return
	var tick_now: int = int(_main.match_tick)
	var human: int = int(FactionAIState.Controller.HUMAN)
	if not bool(protocol.get("started", false)):
		protocol["started"] = true
		if _strategy == "B_reserve_ball":
			_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE), human)
		elif _strategy == "C_build_aux" or _strategy == "D_upgrade":
			_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION), human)
	if _strategy == "A_production":
		return
	if bool(protocol.get("invested", false)):
		return
	var done: bool = false
	if _strategy == "B_reserve_ball":
		var price: int = int(rt.development.add_ball_price)
		if int(rt.development.reserve_balance(0)) >= price and int(rt.chambers[0].balls.size()) < GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
			if _main._buy_add_ball(0, human):
				done = true
				protocol["invest_second"] = snappedf(float(tick_now) / 60.0, 0.01)
				protocol["invest_cost"] = price
				protocol["balls_after"] = int(rt.chambers[0].balls.size())
	elif _strategy == "C_build_aux":
		if int(rt.development.material_balance(0)) >= ConstructionState.COST:
			var query: Dictionary = _main.query_buildable_site(0)
			if bool(query.get("ok", false)):
				var cell: Vector2i = query.get("cell", Vector2i(-1, -1))
				if _main._try_build_auxiliary(0, cell, human):
					done = true
					protocol["invest_second"] = snappedf(float(tick_now) / 60.0, 0.01)
					protocol["invest_cost"] = ConstructionState.COST
					protocol["aux_id"] = int(rt.development.auxiliary_id(0))
					protocol["build_cell"] = [cell.x, cell.y]
	elif _strategy == "D_upgrade":
		var lv: int = _main.get_turret_upgrade_level(1)
		var cost: int = GameConfig.get_turret_upgrade_cost(lv)
		if lv < GameConfig.TURRET_UPGRADE_MAX_LEVEL and cost > 0 and int(rt.development.material_balance(0)) >= cost:
			var res: Dictionary = _main.upgrade_turret(1, 0, human)
			if bool(res.get("ok", false)):
				done = true
				protocol["invest_second"] = snappedf(float(tick_now) / 60.0, 0.01)
				protocol["invest_cost"] = cost
				protocol["upgrade_level"] = int(res.get("level", lv + 1))
	if done:
		protocol["invested"] = true
		_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION), human)
		protocol["returned_to_production_second"] = snappedf(float(tick_now) / 60.0, 0.01)


func _run() -> void:
	_strategy = OS.get_environment("EXP_STRATEGY").strip_edges()
	if _strategy == "":
		_strategy = "A_production"
	if not _strategy in ["A_production", "B_reserve_ball", "C_build_aux", "D_upgrade"]:
		print("[M16AEconomy] ERROR unknown strategy %s" % _strategy)
		quit(2)
		return
	var seed_env: String = OS.get_environment("EXP_SEED").strip_edges()
	if seed_env != "":
		_seed = int(seed_env)
	paused = false
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "M16AEconomyMain"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = _seed
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var started: bool = _main.start_formal_match(_config(), true)
	if not started:
		print("[M16AEconomy] ERROR start failed")
		await _dispose()
		quit(2)
		return
	var early_fire_env: String = OS.get_environment("EXP_INITIAL_FIRE").strip_edges()
	var early_fire: int = int(early_fire_env) if early_fire_env != "" else 0
	if early_fire > 0:
		for _f in range(FACTION_COUNT):
			_main.runtime.fire_system.grant_initial_inventory(_f, early_fire)
	var initial_fire: Array = []
	for f in range(FACTION_COUNT):
		initial_fire.append(int(_main.runtime.fire_system.inventory[f]))
	_main.enable_war_review()
	_main._war_review_summary(0)
	var protocol: Dictionary = {
		"strategy": _strategy, "started": false, "invested": false,
	}
	if early_fire > 0:
		protocol["initial_fire_granted"] = early_fire
	var snapshots: Array = []
	var snap_errors: Array = []
	var next_snap: int = 0
	var start_usec: int = Time.get_ticks_usec()
	var last_tick: int = -1
	var end_reason: String = "target_seconds"
	while int(_main.match_tick) < TARGET_TICKS:
		if _main.is_game_over:
			end_reason = "game_over"
			break
		await physics_frame
		var tick_now: int = int(_main.match_tick)
		if tick_now == last_tick:
			continue
		last_tick = tick_now
		_check_protocol(protocol)
		while next_snap < SNAP_TICKS.size() and tick_now >= int(SNAP_TICKS[next_snap]):
			snapshots.append(_snapshot(tick_now))
			next_snap += 1
	if snapshots.is_empty() or int((snapshots[snapshots.size() - 1] as Dictionary).get("tick", -1)) < int(_main.match_tick):
		snapshots.append(_snapshot(int(_main.match_tick)))
	var wall_seconds: float = float(Time.get_ticks_usec() - start_usec) / 1000000.0
	var rt = _main.runtime
	var field = rt.battlefield
	var fs = rt.fire_system
	var events: Array = []
	if rt.war_review != null:
		for rec in rt.war_review.records:
			var kind: String = str(rec.get("kind", ""))
			if kind in ["buy_ball", "buy_blast", "build", "turret_upgrade", "diplomacy", "local_gravity", "fire_flood", "elimination", "end"]:
				events.append({
					"tick": int(rec.get("tick", 0)), "second": int(rec.get("second", 0)),
					"kind": kind, "faction": int(rec.get("faction", -1)),
					"detail": str(rec.get("detail", "")),
				})
	var per_faction: Array = []
	for f in range(FACTION_COUNT):
		per_faction.append({
			"faction": f,
			"territory": int(field.count_cells_by_team().get(f, 0)),
			"balls": rt.chambers[f].balls.size(),
			"aux_id": int(rt.development.auxiliary_id(f)),
			"reserve": int(rt.development.reserve_balance(f)),
			"materials": int(rt.development.material_balance(f)),
			"accepted_total": int(fs.accepted_total[f]),
			"regular_emitted": int(fs.regular_emitted_total[f]),
			"flood_emitted": int(fs.flood_emitted_total[f]),
			"inventory": int(fs.inventory[f]),
			"live_turrets": int(rt.turret_roster.live_ids(f).size()) if rt.turret_roster != null else 0,
		})
	var out: Dictionary = {
		"ok": true,
		"map_id": MapRules.CLASSIC_PLAINS,
		"grid": GRID,
		"seed": _seed,
		"strategy": _strategy,
		"human_faction": 0,
		"initial_fire": initial_fire,
		"ticks": int(_main.match_tick),
		"sim_seconds": snappedf(float(_main.match_tick) / 60.0, 0.01),
		"end_reason": end_reason,
		"game_over": bool(_main.is_game_over),
		"wall_seconds": snappedf(wall_seconds, 0.01),
		"protocol": protocol,
		"snapshots": snapshots,
		"factions_end": per_faction,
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
	print("[M16AEconomy] %s seed=%d end=%s sec=%.1f wall=%.1f protocol=%s" % [
		_strategy, _seed, end_reason, float(out["sim_seconds"]), wall_seconds, JSON.stringify(protocol)
	])
	quit(0)
