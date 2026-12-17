extends SceneTree

# M1-6B T3: symmetric initial fire experiment (0/32/64) on classic_plains or
# octagon_8, all-AI spectate, fixed-step headless. Initial fire is granted as
# silent starting inventory to every faction before the first tick (not
# production, not test injection), using the existing FireSystem initial
# inventory helper. No global economy/map default is changed.
# Env: EXP_MAP_ID, EXP_SEED, EXP_FIRE, EXP_SECONDS(default 120), EXP_OUT.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const GRID: int = 40
const SLOT: int = 5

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


func _snapshot(tick_index: int) -> Dictionary:
	var rt = _main.runtime
	var field = rt.battlefield
	var fs = rt.fire_system
	var fc: int = int(rt.faction_count)
	var territory: Dictionary = field.count_cells_by_team()
	var balls: Dictionary = {}
	var reserve: Dictionary = {}
	var materials: Dictionary = {}
	var aux: Dictionary = {}
	var inventory: Dictionary = {}
	var accepted: Dictionary = {}
	var regular_emitted: Dictionary = {}
	var flood_emitted: Dictionary = {}
	var live: Dictionary = {}
	var levels: Dictionary = {}
	var hp: Dictionary = {}
	for f in range(fc):
		balls[str(f)] = rt.chambers[f].balls.size()
		reserve[str(f)] = int(rt.development.reserve_balance(f))
		materials[str(f)] = int(rt.development.material_balance(f))
		aux[str(f)] = int(rt.development.auxiliary_id(f))
		inventory[str(f)] = int(fs.inventory[f])
		accepted[str(f)] = int(fs.accepted_total[f])
		regular_emitted[str(f)] = int(fs.regular_emitted_total[f])
		flood_emitted[str(f)] = int(fs.flood_emitted_total[f])
		var ids: Array = rt.turret_roster.live_ids(f) if rt.turret_roster != null else []
		live[str(f)] = ids.size()
		levels[str(f)] = []
		var total_hp: int = 0
		for eid in ids:
			var t = rt.turret_roster.entity(int(eid))
			if t == null or not is_instance_valid(t):
				continue
			total_hp += maxi(0, int(t.health))
			(levels[str(f)] as Array).append(int(t.upgrade_level))
		(levels[str(f)] as Array).sort()
		hp[str(f)] = total_hp
	var ally: Array = []
	for f in range(fc):
		ally.append(int(rt.diplomacy.ally[f]))
	return {
		"second": snappedf(float(tick_index) / 60.0, 0.01),
		"tick": int(tick_index),
		"territory": territory,
		"balls": balls, "reserve": reserve, "materials": materials, "aux": aux,
		"inventory": inventory, "accepted": accepted,
		"regular_emitted": regular_emitted, "flood_emitted": flood_emitted,
		"live": live, "levels": levels, "hp": hp, "ally": ally,
	}


func _run() -> void:
	var map_id: String = OS.get_environment("EXP_MAP_ID").strip_edges()
	if map_id == "":
		map_id = MapRules.CLASSIC_PLAINS
	var seed_value: int = int(OS.get_environment("EXP_SEED")) if OS.get_environment("EXP_SEED") != "" else 20505
	var initial_fire: int = int(OS.get_environment("EXP_FIRE")) if OS.get_environment("EXP_FIRE") != "" else 0
	var max_seconds: int = int(OS.get_environment("EXP_SECONDS")) if OS.get_environment("EXP_SECONDS") != "" else 120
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
	_main.name = "M16BEarlyFireExperiment"
	_main.selected_grid_size = grid
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = seed_value
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var config: Dictionary = FormalMatchConfigScript.make(
		"spectate", -1, controllers, personalities, seed_value, grid,
		"elimination", 15, 0, int(FactionAIState.PROFILE_VERSION), SLOT, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)
	if not _main.start_formal_match(config, true):
		print("[M16BEarlyFire] ERROR start failed")
		await _dispose()
		quit(2)
		return
	var rt = _main.runtime
	var field = rt.battlefield
	var fs = rt.fire_system
	var granted: Array = []
	for f in range(fc):
		if initial_fire > 0:
			fs.grant_initial_inventory(f, initial_fire)
		granted.append(int(fs.inventory[f]))
	var initial_fire_after_grant: Array = granted.duplicate()
	var initial_counts: Dictionary = field.count_cells_by_team()
	var initial_total: int = 0
	for f in range(fc):
		initial_total += int(initial_counts.get(f, 0))
	var firsts: Dictionary = {
		"first_any_territory_change_second": null,
		"first_any_change_faction": null,
		"first_any_change5_second": null,
		"first_any_change5_faction": null,
		"first_faction_change_second": {},
		"first_faction_change5_second": {},
		"first_any_shot_second": null,
		"first_elimination_second": null,
	}
	for f in range(fc):
		(firsts["first_faction_change5_second"] as Dictionary)[str(f)] = null
	var initial_own: int = int(initial_counts.get(0, 0))
	var snapshots: Array = []
	var next_snap_seconds: Array = [30, 60, 120]
	var next_snap_index: int = 0
	var start_usec: int = Time.get_ticks_usec()
	var max_ticks: int = max_seconds * 60
	var last_tick: int = -1
	var first_shot_seen: bool = false
	var first_elim_seen: bool = false
	var initial_live: int = fc
	var min_territory: Dictionary = {}
	var max_territory: Dictionary = {}
	for f in range(fc):
		min_territory[str(f)] = int(initial_counts.get(f, 0))
		max_territory[str(f)] = int(initial_counts.get(f, 0))
	while int(_main.match_tick) < max_ticks and not _main.is_game_over:
		await physics_frame
		var tick_now: int = int(_main.match_tick)
		if tick_now == last_tick:
			continue
		last_tick = tick_now
		var sec: float = float(tick_now) / 60.0
		if not first_shot_seen:
			var total_entities: int = 0
			for f in range(fc):
				total_entities += int(fs.regular_entities_total[f])
			if total_entities > 0:
				first_shot_seen = true
				firsts["first_any_shot_second"] = snappedf(sec, 0.01)
		if tick_now % 6 == 0:
			var counts: Dictionary = field.count_cells_by_team()
			for f in range(fc):
				var now_cells: int = int(counts.get(f, 0))
				min_territory[str(f)] = mini(int(min_territory[str(f)]), now_cells)
				max_territory[str(f)] = maxi(int(max_territory[str(f)]), now_cells)
				var delta: int = now_cells - int(initial_counts.get(f, 0))
				if delta != 0 and not (firsts["first_faction_change_second"] as Dictionary).has(str(f)):
					(firsts["first_faction_change_second"] as Dictionary)[str(f)] = snappedf(sec, 0.01)
				if absi(delta) >= 5 and (firsts["first_faction_change5_second"] as Dictionary)[str(f)] == null:
					(firsts["first_faction_change5_second"] as Dictionary)[str(f)] = snappedf(sec, 0.01)
			if firsts["first_any_territory_change_second"] == null:
				for f in range(fc):
					if int(counts.get(f, 0)) != int(initial_counts.get(f, 0)):
						firsts["first_any_territory_change_second"] = snappedf(sec, 0.01)
						firsts["first_any_change_faction"] = f
						break
			if firsts["first_any_change5_second"] == null:
				for f in range(fc):
					if absi(int(counts.get(f, 0)) - int(initial_counts.get(f, 0))) >= 5:
						firsts["first_any_change5_second"] = snappedf(sec, 0.01)
						firsts["first_any_change5_faction"] = f
						break
		var alive_count: int = 0
		if rt.turret_roster != null:
			for f in range(fc):
				if not rt.turret_roster.live_ids(f).is_empty():
					alive_count += 1
		if alive_count < initial_live and not first_elim_seen:
			first_elim_seen = true
			firsts["first_elimination_second"] = snappedf(sec, 0.01)
		while next_snap_index < next_snap_seconds.size() and tick_now >= int(next_snap_seconds[next_snap_index]) * 60:
			snapshots.append(_snapshot(int(next_snap_seconds[next_snap_index]) * 60))
			next_snap_index += 1
	snapshots.append(_snapshot(int(_main.match_tick)))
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
	# Per-faction first economic/military action seconds.
	var first_action: Dictionary = {}
	for f in range(fc):
		first_action[str(f)] = {}
	for e in events:
		var f: int = int(e.get("faction", -1))
		if f < 0 or f >= fc:
			continue
		var k: String = str(e.get("kind", ""))
		var bucket: String = "diplomacy"
		if k in ["buy_ball", "buy_blast", "build", "turret_upgrade", "local_gravity", "fire_flood"]:
			bucket = k
		elif k in ["elimination", "end"]:
			continue
		if not (first_action[str(f)] as Dictionary).has(bucket):
			(first_action[str(f)] as Dictionary)[bucket] = int(e.get("second", 0))
	var end_counts: Dictionary = field.count_cells_by_team()
	var conservation_errors: Array = []
	for f in range(fc):
		if int(fs.conservation_gap(f)) != 0:
			conservation_errors.append("f%d gap=%d" % [f, int(fs.conservation_gap(f))])
	var out: Dictionary = {
		"ok": true,
		"map_id": map_id,
		"grid": grid,
		"seed": seed_value,
		"initial_fire": initial_fire,
		"initial_inventory_after_grant": initial_fire_after_grant,
		"ai_profile": int(rt.ai_state.profile_version),
		"aggregation_weight": int(fs.aggregation_weight),
		"initial_territory": initial_counts,
		"initial_total": initial_total,
		"faction_count": fc,
		"ticks": int(_main.match_tick),
		"sim_seconds": snappedf(float(_main.match_tick) / 60.0, 0.01),
		"wall_seconds": snappedf(wall_seconds, 0.01),
		"game_over": bool(_main.is_game_over),
		"firsts": firsts,
		"snapshots": snapshots,
		"events": events,
		"first_action_by_faction": first_action,
		"territory_min": min_territory,
		"territory_max": max_territory,
		"territory_end": end_counts,
		"conservation_errors": conservation_errors,
	}
	await _dispose()
	var text: String = JSON.stringify(out)
	var out_path: String = OS.get_environment("EXP_OUT")
	if out_path != "":
		var f: FileAccess = FileAccess.open(out_path, FileAccess.WRITE)
		if f != null:
			f.store_string(text)
			f.close()
	print("[M16BEarlyFire] map=%s fire=%d seed=%d sim=%.1f wall=%.1f first5=%s end=%s" % [
		map_id, initial_fire, seed_value, float(out["sim_seconds"]), wall_seconds,
		str(firsts.get("first_any_change5_second", null)), str(end_counts)
	])
	quit(0 if conservation_errors.is_empty() else 1)
