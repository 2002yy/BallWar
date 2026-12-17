extends SceneTree

# M1-6B T0/T1 natural-game AI comparison: profile 2 (frozen threshold/aux
# prerequisite) vs profile 3 (bottleneck-aware upgrade/build + battlefield-value
# flood), same map/seed/settings, fixed-step headless.
# Env: EXP_MAP_ID, EXP_SEED, EXP_PROFILE(2|3), EXP_SECONDS, EXP_OUT.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const ACTION_NAMES: Dictionary = {
	0: "NONE", 1: "SWITCH_PRODUCTION", 2: "SWITCH_RESERVE", 3: "SWITCH_CONSTRUCTION",
	4: "BUY_BALL", 5: "BUY_BLAST", 6: "BUILD_AUXILIARY", 7: "UPGRADE_TURRET",
}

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


func _run() -> void:
	var map_id: String = OS.get_environment("EXP_MAP_ID").strip_edges()
	if map_id == "":
		map_id = MapRules.CLASSIC_PLAINS
	var seed_value: int = int(OS.get_environment("EXP_SEED")) if OS.get_environment("EXP_SEED") != "" else 20505
	var profile: int = int(OS.get_environment("EXP_PROFILE")) if OS.get_environment("EXP_PROFILE") != "" else int(FactionAIState.PROFILE_VERSION)
	var max_seconds: int = int(OS.get_environment("EXP_SECONDS")) if OS.get_environment("EXP_SECONDS") != "" else 420
	var fc: int = MapRules.faction_count(map_id)
	var grid: int = MapRules.default_grid_size(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for f in range(fc):
		controllers.append(int(FactionAIState.Controller.AI))
		personalities.append(f % 4)
	paused = false
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "M16BAIStrategyExperiment"
	_main.selected_grid_size = grid
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = seed_value
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var config: Dictionary = FormalMatchConfigScript.make(
		"spectate", -1, controllers, personalities, seed_value, grid,
		"elimination", 15, 0, profile, 5, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)
	if not _main.start_formal_match(config, true):
		print("[M16BAI] ERROR start failed")
		await _dispose()
		quit(2)
		return
	var rt = _main.runtime
	var field = rt.battlefield
	var fs = rt.fire_system
	_main.enable_war_review()
	_main._war_review_summary(0)
	var goal_rounds: Array = []
	var action_rounds: Array = []
	var switch_rounds: Array = []
	var failure_reasons: Array = []
	var flood_decision_reasons: Array = []
	for f in range(fc):
		goal_rounds.append({})
		action_rounds.append({})
		switch_rounds.append(0)
		failure_reasons.append({})
		flood_decision_reasons.append({})
	var paid_actions: Array = []
	var flood_casts: Array = []
	var last_ai_round_tick: int = -1
	var last_tick: int = -1
	var max_ticks: int = max_seconds * 60
	var start_usec: int = Time.get_ticks_usec()
	var ally_seen_casts: Array = []
	var territory_samples: Array = []
	var next_sample_tick: int = 1800
	while int(_main.match_tick) < max_ticks and not _main.is_game_over:
		await physics_frame
		var tick_now: int = int(_main.match_tick)
		if tick_now == last_tick:
			continue
		last_tick = tick_now
		var rnd: Dictionary = _main.last_ai_round
		if not rnd.is_empty():
			var rtick: int = int(rnd.get("tick", -1))
			if rtick != last_ai_round_tick:
				last_ai_round_tick = rtick
				var fr = rnd.get("factions", {})
				for f in range(fc):
					if not fr.has(f):
						continue
					var e: Dictionary = fr[f]
					var goal: int = int(e.get("goal", 0))
					var gname: String = FactionAIPlanner.goal_name(goal)
					goal_rounds[f][gname] = int(goal_rounds[f].get(gname, 0)) + 1
					var action: int = int(e.get("action", 0))
					var aname: String = str(ACTION_NAMES.get(action, "?"))
					action_rounds[f][aname] = int(action_rounds[f].get(aname, 0)) + 1
					if aname.begins_with("SWITCH_"):
						switch_rounds[f] = int(switch_rounds[f]) + 1
					if action != 0 and not bool(e.get("ok", false)):
						var rk: String = "%s:%s" % [aname, str(e.get("detail", ""))]
						failure_reasons[f][rk] = int(failure_reasons[f].get(rk, 0)) + 1
					if bool(e.get("ok", false)) and action in [4, 5, 6, 7]:
						paid_actions.append({
							"second": snappedf(float(rtick) / 60.0, 0.01), "tick": rtick, "faction": f,
							"action": aname, "cost": int(e.get("cost", 0)), "detail": str(e.get("detail", "")),
							"goal": gname,
						})
					var flood_info = e.get("flood", {})
					if flood_info is Dictionary and bool(flood_info.get("evaluated", false)):
						var reason_f: String = str(flood_info.get("reason", ""))
						flood_decision_reasons[f][reason_f] = int(flood_decision_reasons[f].get(reason_f, 0)) + 1
						if bool(flood_info.get("cast", false)):
							flood_casts.append({
								"second": snappedf(float(rtick) / 60.0, 0.01), "tick": rtick, "faction": f,
								"reason": reason_f, "amount": int(flood_info.get("cast_amount", 0)),
								"ratio": snappedf(float(flood_info.get("ratio", 0.0)), 0.001),
								"direction": snappedf(float(flood_info.get("direction_value", 0.0)), 0.001),
								"pressure": snappedf(float(flood_info.get("pressure", 0.0)), 0.001),
								"health_ratio": snappedf(float(flood_info.get("health_ratio", 0.0)), 0.001),
								"ally": int(rt.diplomacy.ally_of(f)),
							})
		if tick_now >= next_sample_tick:
			var counts: Dictionary = field.count_cells_by_team()
			territory_samples.append({
				"second": int(next_sample_tick / 60),
				"territory": {
					"0": int(counts.get(0, 0)), "1": int(counts.get(1, 0)), "2": int(counts.get(2, 0)),
					"3": int(counts.get(3, 0)), "4": int(counts.get(4, 0)), "5": int(counts.get(5, 0)),
					"6": int(counts.get(6, 0)), "7": int(counts.get(7, 0)),
				},
			})
			next_sample_tick += 1800
	var wall_seconds: float = float(Time.get_ticks_usec() - start_usec) / 1000000.0
	var events: Array = []
	if rt.war_review != null:
		for rec in rt.war_review.records:
			var kind: String = str(rec.get("kind", ""))
			if kind in ["buy_ball", "buy_blast", "build", "turret_upgrade", "diplomacy", "local_gravity", "fire_flood", "elimination", "end"]:
				events.append({
					"second": int(rec.get("second", 0)), "tick": int(rec.get("tick", 0)),
					"kind": kind, "faction": int(rec.get("faction", -1)), "detail": str(rec.get("detail", "")),
				})
	var per_faction: Array = []
	for f in range(fc):
		var live_ids: Array = rt.turret_roster.live_ids(f) if rt.turret_roster != null else []
		var levels: Array = []
		for eid in live_ids:
			var t = rt.turret_roster.entity(int(eid))
			if t != null and is_instance_valid(t):
				levels.append(int(t.upgrade_level))
		levels.sort()
		per_faction.append({
			"faction": f,
			"display": MapRules.faction_display_name(map_id, f),
			"territory": int(field.count_cells_by_team().get(f, 0)),
			"live_turrets": live_ids.size(),
			"aux_id": int(rt.development.auxiliary_id(f)),
			"levels": levels,
			"balls": rt.chambers[f].balls.size(),
			"reserve": int(rt.development.reserve_balance(f)),
			"materials": int(rt.development.material_balance(f)),
			"accepted": int(fs.accepted_total[f]),
			"regular_emitted": int(fs.regular_emitted_total[f]),
			"flood_emitted": int(fs.flood_emitted_total[f]),
			"flood_casts": int(fs.flood_casts[f]),
			"inventory_end": int(fs.inventory[f]),
			"inventory_peak": int(fs.inventory_peak[f]),
			"inventory_empty_ratio": snappedf(1.0 - float(fs.inventory_positive_ticks[f]) / float(maxi(1, int(_main.match_tick))), 0.001),
			"conservation_gap": int(fs.conservation_gap(f)),
		})
	var winner_node = _main._hud_ref("winner_label", null)
	var out: Dictionary = {
		"ok": true,
		"map_id": map_id, "grid": grid, "seed": seed_value, "profile": profile,
		"faction_count": fc,
		"ticks": int(_main.match_tick),
		"sim_seconds": snappedf(float(_main.match_tick) / 60.0, 0.01),
		"wall_seconds": snappedf(wall_seconds, 0.01),
		"game_over": bool(_main.is_game_over),
		"winner_text": str(winner_node.text) if winner_node != null else "",
		"territory_end": field.count_cells_by_team(),
		"goal_rounds": goal_rounds,
		"action_rounds": action_rounds,
		"switch_rounds": switch_rounds,
		"failure_reasons": failure_reasons,
		"flood_decision_reasons": flood_decision_reasons,
		"paid_actions": paid_actions,
		"flood_casts": flood_casts,
		"territory_samples": territory_samples,
		"events": events,
		"factions_end": per_faction,
	}
	await _dispose()
	var text: String = JSON.stringify(out)
	var out_path: String = OS.get_environment("EXP_OUT")
	if out_path != "":
		var f: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(text)
			f.close()
	print("[M16BAI] map=%s seed=%d profile=%d sim=%.1f wall=%.1f over=%s end=%s" % [
		map_id, seed_value, profile, float(out["sim_seconds"]), wall_seconds,
		str(out["game_over"]), str(out["territory_end"])
	])
	quit(0)
