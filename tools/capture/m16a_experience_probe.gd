extends SceneTree

# M1-6A T1 real-window experience probe (normal game speed, 1280x720).
# Four representative maps run in sequence as human faction 0 with a scripted
# "curious player" policy:
#   0-30 s : stay PRODUCTION, observe opening; at 30 s switch to RESERVE and cast
#            a flood if castable (central citadel's starting fire).
#   >=60 s : attempt one real-panel diplomacy proposal to the first legal target.
#   first reserve >= 80: press real add-ball button, then return to PRODUCTION.
#   first reserve >= 60 while gravity unused and ball already bought: use gravity
#            through panel button + board click.
# Records 0/30/60/120 s snapshots + screenshots, first territory/fire/action
# events, enabled/blocked UI states and real-panel action results.
# Run:
#   CAPTURE_OUT=<dir> <godot_console> --path . --resolution 1280x720 \
#     --script res://tools/capture/m16a_experience_probe.gd

const MAIN_SCENE = preload("res://scenes/Main.tscn")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const SEED: int = 20505
const CHECKPOINTS: Array = [0, 30, 60, 120]
const RUN_SECONDS: int = 120
const MAPS: Array = ["classic_plains", "octagon_8", "four_nations", "central_citadel"]

var _main = null
var _out_dir: String = ""
var _failures: int = 0
# Optional M1-6B early-fire experiment overrides; defaults preserve the M1-6A
# four-map linear experience probe exactly.
var _maps: Array = MAPS.duplicate()
var _seed: int = SEED
var _initial_fire: int = 0
var _shot_prefix: String = "m6a"
var _json_name: String = "m16a_experience.json"


func _initialize() -> void:
	call_deferred("_run")


func _config(map_id: String) -> Dictionary:
	var fc: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for f in range(fc):
		controllers.append(1 if f == 0 else 2)
		personalities.append(f % 4)
	return FormalMatchConfigScript.make(
		"command", 0, controllers, personalities, _seed, MapRules.default_grid_size(map_id),
		"elimination", 15, 0, int(FactionAIState.PROFILE_VERSION), 5, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _dispose_main() -> void:
	if _main == null or not is_instance_valid(_main):
		_main = null
		return
	if _main.get("audio_manager") != null and is_instance_valid(_main.audio_manager):
		_main.audio_manager.stop_all()
	paused = false
	await create_timer(0.05).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
	await process_frame


func _shot(file_name: String) -> void:
	for _i in range(2):
		await process_frame
	await RenderingServer.frame_post_draw
	var image: Image = get_root().get_texture().get_image()
	var err: int = image.save_png("%s/%s.png" % [_out_dir, file_name])
	if err != OK:
		_failures += 1
		print("[M16AExperience] shot FAIL %s err=%d" % [file_name, err])
	else:
		print("[M16AExperience] shot ok %s" % file_name)


func _territory() -> Dictionary:
	if _main == null or _main.runtime == null or _main.runtime.battlefield == null:
		return {}
	return _main.runtime.battlefield.count_cells_by_team()


func _sum_counts(arr: Array, n: int) -> int:
	var total: int = 0
	for i in range(mini(n, arr.size())):
		total += int(arr[i])
	return total


func _first_available(rt, fs) -> Dictionary:
	# Conditions that a player could act on (even if the current mode blocks it).
	var out: Dictionary = {}
	out["buy_ball_reserve_ready"] = int(rt.development.reserve_balance(0)) >= int(rt.development.add_ball_price)
	out["build_materials_ready"] = int(rt.development.material_balance(0)) >= ConstructionState.COST
	out["upgrade_materials_ready"] = int(rt.development.material_balance(0)) >= GameConfig.get_turret_upgrade_cost(0) and _main.get_turret_upgrade_level(1) < GameConfig.TURRET_UPGRADE_MAX_LEVEL
	out["gravity_reserve_ready"] = int(rt.development.reserve_balance(0)) >= GameConfig.LOCAL_GRAVITY_RESERVE_COST
	out["flood_fire_ready"] = fs != null and int(fs.castable(0)) > 0
	return out


func _ui_state(rt, fs, panel) -> Dictionary:
	var fc: int = int(rt.faction_count)
	var target_terms: Dictionary = {}
	for t in range(fc):
		if t == 0:
			continue
		var terms: Dictionary = _main.get_diplomacy_proposal_terms(0, t)
		if bool(terms.get("ok", false)):
			target_terms[str(t)] = int(terms.get("count", 0))
	if panel != null:
		panel._refresh()
	var buttons_disabled: Dictionary = {}
	if panel != null:
		var mb = panel.get("_mode_buttons")
		if mb is Array and mb.size() > 0:
			var row: Array = mb[0]
			buttons_disabled["mode_production"] = bool(row[0].disabled)
			buttons_disabled["mode_reserve"] = bool(row[1].disabled)
			buttons_disabled["mode_construction"] = bool(row[2].disabled)
		var bb = panel.get("_ball_buttons")
		if bb is Array and bb.size() > 0:
			buttons_disabled["ball"] = bool(bb[0].disabled)
		var bld = panel.get("_build_buttons")
		if bld is Array and bld.size() > 0:
			buttons_disabled["build"] = bool(bld[0].disabled)
		var up = panel.get("_upgrade_primary_buttons")
		if up is Array and up.size() > 0:
			buttons_disabled["upgrade_primary"] = bool(up[0].disabled)
		var gr = panel.get("_gravity_buttons")
		if gr is Array and gr.size() > 0:
			buttons_disabled["gravity"] = bool(gr[0].disabled)
		var fl = panel.get("_flood_buttons")
		if fl is Array and fl.size() > 0:
			buttons_disabled["flood"] = bool(fl[0].disabled)
		var pol = panel.get("_policy_buttons")
		if pol is Array and pol.size() > 0:
			buttons_disabled["policy"] = bool(pol[0].disabled)
		if panel.get("_diplomacy_propose_btn") != null:
			var has_any: bool = false
			for k in target_terms.keys():
				has_any = true
			buttons_disabled["diplomacy_propose"] = (not has_any) or bool(panel._diplomacy_propose_btn.disabled)
	return {
		"blocks": {
			"buy_ball": _main._reserve_add_ball_block(0),
			"build": _main._construction_build_block(0),
			"gravity": _main.get_local_gravity_activation_block(0),
			"flood": str(fs.can_cast_flood(0).get("reason", "")) if fs != null else "no_fire",
			"diplomacy_targets": target_terms,
		},
		"buttons_disabled": buttons_disabled,
	}


func _snapshot(rt, fs, panel, tick_index: int) -> Dictionary:
	var field = rt.battlefield
	var counts: Dictionary = field.count_cells_by_team()
	var inventory: Dictionary = {}
	var accepted: Dictionary = {}
	var regular_emitted: Dictionary = {}
	var flood_emitted: Dictionary = {}
	var balls: Dictionary = {}
	var reserve: Dictionary = {}
	var materials: Dictionary = {}
	var modes: Dictionary = {}
	var aux: Dictionary = {}
	var empty_ratio: Dictionary = {}
	var turrets: Dictionary = {}
	for f in range(int(rt.faction_count)):
		inventory[str(f)] = int(fs.inventory[f]) if fs != null else 0
		accepted[str(f)] = int(fs.accepted_total[f]) if fs != null else 0
		regular_emitted[str(f)] = int(fs.regular_emitted_total[f]) if fs != null else 0
		flood_emitted[str(f)] = int(fs.flood_emitted_total[f]) if fs != null else 0
		balls[str(f)] = rt.chambers[f].balls.size()
		reserve[str(f)] = int(rt.development.reserve_balance(f))
		materials[str(f)] = int(rt.development.material_balance(f))
		modes[str(f)] = int(rt.development.mode(f))
		aux[str(f)] = int(rt.development.auxiliary_id(f))
		empty_ratio[str(f)] = snappedf(1.0 - float(fs.inventory_positive_ticks[f]) / float(maxi(1, tick_index)), 0.001) if fs != null else 0.0
		turrets[str(f)] = []
	var ids: Array = rt.combat_turrets.keys()
	ids.sort()
	for eid in ids:
		var t = rt.combat_turrets[eid]
		if t == null or not is_instance_valid(t):
			continue
		var fid: int = int(t.faction_id)
		if fid < 0 or fid >= int(rt.faction_count):
			continue
		(turrets[str(fid)] as Array).append({
			"id": int(eid), "hp": maxi(0, int(t.health)), "max_hp": int(t.max_health),
			"level": int(t.upgrade_level), "alive": not bool(t.is_destroyed),
		})
	var ally: Array = []
	for f in range(int(rt.faction_count)):
		ally.append(int(rt.diplomacy.ally[f]))
	return {
		"second": snappedf(float(tick_index) / 60.0, 0.01),
		"tick": int(tick_index),
		"territory": counts,
		"balls": balls, "reserve": reserve, "materials": materials, "modes": modes,
		"aux_ids": aux, "inventory": inventory, "accepted_total": accepted,
		"regular_emitted": regular_emitted, "flood_emitted": flood_emitted,
		"inventory_empty_ratio": empty_ratio,
		"turrets": turrets, "ally": ally,
		"active_bullets": int(rt.bullet_pool.get_active_count()) if rt.bullet_pool != null else 0,
		"ui": _ui_state(rt, fs, panel),
	}


func _run_map(map_id: String, results: Array) -> void:
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var started: bool = _main.start_formal_match(_config(map_id), false)
	if not started:
		_failures += 1
		print("[M16AExperience] ERROR start failed map=%s" % map_id)
		return
	var rt = _main.runtime
	var fs = rt.fire_system
	if _initial_fire > 0 and fs != null:
		for _f in range(int(rt.faction_count)):
			fs.grant_initial_inventory(_f, _initial_fire)
	var field = rt.battlefield
	var fc: int = int(rt.faction_count)
	var panel = _main.game_layer.get_node_or_null("FormalMatchPanel")
	for _i in range(4):
		await process_frame
	var initial_counts: Dictionary = field.count_cells_by_team()
	var initial_territory_all: int = 0
	for f in range(fc):
		initial_territory_all += int(initial_counts.get(f, 0))
	var initial_own: int = int(initial_counts.get(0, 0))
	var initial_fire: Array = []
	for f in range(fc):
		initial_fire.append(int(fs.inventory[f]) if fs != null else 0)
	var record: Dictionary = {
		"map_id": map_id,
		"faction_count": fc,
		"grid": int(field.grid_size),
		"total_effective_cells": int(field.total_cells()),
		"initial_territory": initial_counts,
		"initial_own_territory": initial_own,
		"initial_fire": initial_fire,
		"initial_fire_granted": _initial_fire,
		"seed": _seed,
		"snapshots": [],
		"firsts": {},
		"actions": [],
		"events": [],
		"ui_notes": [],
	}
	var init_snap: Dictionary = _snapshot(rt, fs, panel, 0)
	record["snapshots"].append(init_snap)
	await process_frame
	await _shot("%s_%s_00s" % [_shot_prefix, map_id])
	var flags: Dictionary = {
		"global_territory_change": false,
		"own_territory_change": false,
		"own_gain_5": false,
		"own_loss_5": false,
		"any_gun_fired": false,
		"own_gun_fired": false,
		"own_fire_accepted": false,
		"own_inventory_positive": false,
		"first_available": {},
		"checkpoint_done": {},
		"mode_reserve_switched": false,
		"diplomacy_attempted": false,
		"flood_attempted": false,
		"ball_bought": false,
		"gravity_used": false,
		"gravity_targeting": false,
		"gravity_target_center": Vector2.ZERO,
	}
	var initial_first_avail: Dictionary = _first_available(rt, fs)
	for k in initial_first_avail.keys():
		if bool(initial_first_avail[k]):
			(flags["first_available"] as Dictionary)[k] = 0.0
	flags["checkpoint_done"][0] = true
	var start_wall: int = Time.get_ticks_usec()
	var max_ticks: int = RUN_SECONDS * 60
	var last_tick: int = -1
	var last_territory_sample: int = -1
	var own_min: int = initial_own
	var own_max: int = initial_own
	var checkpoint_idx: int = 1 # 0 already captured
	while int(_main.match_tick) < max_ticks and not _main.is_game_over:
		await physics_frame
		var tick_now: int = int(_main.match_tick)
		if tick_now == last_tick:
			continue
		last_tick = tick_now
		var sec: float = float(tick_now) / 60.0
		# first availability conditions (sampled every 6 ticks = 0.1 s).
		if tick_now % 6 == 0:
			var avail: Dictionary = _first_available(rt, fs)
			for k in avail.keys():
				if bool(avail[k]) and not (flags["first_available"] as Dictionary).has(k):
					(flags["first_available"] as Dictionary)[k] = snappedf(sec, 0.01)
		# territory tracking every 6 ticks.
		if tick_now % 6 == 0 and tick_now != last_territory_sample:
			last_territory_sample = tick_now
			var counts: Dictionary = field.count_cells_by_team()
			var own: int = int(counts.get(0, 0))
			own_min = mini(own_min, own)
			own_max = maxi(own_max, own)
			if not bool(flags["global_territory_change"]):
				for f in range(fc):
					if int(counts.get(f, 0)) != int(initial_counts.get(f, 0)):
						flags["global_territory_change"] = true
						(record["firsts"] as Dictionary)["global_territory_change_second"] = snappedf(sec, 0.01)
						(record["firsts"] as Dictionary)["global_territory_change_faction"] = f
						break
			if not bool(flags["own_territory_change"]) and own != initial_own:
				flags["own_territory_change"] = true
				(record["firsts"] as Dictionary)["own_territory_change_second"] = snappedf(sec, 0.01)
				(record["firsts"] as Dictionary)["own_territory_change_delta"] = own - initial_own
			if not bool(flags["own_gain_5"]) and own >= initial_own + 5:
				flags["own_gain_5"] = true
				(record["firsts"] as Dictionary)["own_gain_5_second"] = snappedf(sec, 0.01)
			if not bool(flags["own_loss_5"]) and own <= initial_own - 5:
				flags["own_loss_5"] = true
				(record["firsts"] as Dictionary)["own_loss_5_second"] = snappedf(sec, 0.01)
		# first firings / fire production.
		if fs != null:
			if not bool(flags["any_gun_fired"]) and _sum_counts(fs.regular_entities_total, fc) > 0:
				flags["any_gun_fired"] = true
				(record["firsts"] as Dictionary)["any_gun_fired_second"] = snappedf(sec, 0.01)
			if not bool(flags["own_gun_fired"]) and int(fs.regular_entities_total[0]) > 0:
				flags["own_gun_fired"] = true
				(record["firsts"] as Dictionary)["own_gun_fired_second"] = snappedf(sec, 0.01)
			if not bool(flags["own_fire_accepted"]) and int(fs.accepted_total[0]) > 0:
				flags["own_fire_accepted"] = true
				(record["firsts"] as Dictionary)["own_fire_accepted_second"] = snappedf(sec, 0.01)
			if not bool(flags["own_inventory_positive"]) and int(fs.inventory[0]) > 0:
				flags["own_inventory_positive"] = true
				(record["firsts"] as Dictionary)["own_inventory_positive_second"] = snappedf(sec, 0.01)
		# checkpoint due -> snapshot before actions.
		var due_index: int = -1
		if checkpoint_idx < CHECKPOINTS.size() and tick_now >= int(CHECKPOINTS[checkpoint_idx]) * 60:
			due_index = checkpoint_idx
			checkpoint_idx += 1
		var pre_snap: Dictionary = {}
		if due_index >= 0:
			pre_snap = _snapshot(rt, fs, panel, tick_now)
			record["snapshots"].append(pre_snap)
			flags["checkpoint_done"][int(CHECKPOINTS[due_index])] = true
		# ---- scripted real-panel player actions ----
		# 1) at 30 s switch to RESERVE and cast a flood if immediately castable.
		if sec >= 30.0 and not bool(flags["mode_reserve_switched"]):
			flags["mode_reserve_switched"] = true
			panel._refresh()
			var mb = panel.get("_mode_buttons")
			var before_mode: int = int(rt.development.mode(0))
			if mb is Array and mb.size() > 0:
				((mb as Array)[0] as Array)[1].emit_signal("pressed")
			var after_mode: int = int(rt.development.mode(0))
			(record["actions"] as Array).append({
				"second": snappedf(sec, 0.01), "action": "switch_mode_reserve",
				"before": before_mode, "after": after_mode, "ok": after_mode == int(DevelopmentState.Mode.RESERVE),
			})
		if sec >= 30.0 and not bool(flags["flood_attempted"]):
			var cast_check: Dictionary = fs.can_cast_flood(0) if fs != null else {"ok": false, "reason": "no_fire"}
			if bool(cast_check.get("ok", false)):
				flags["flood_attempted"] = true
				panel._refresh()
				var fl = panel.get("_flood_buttons")
				var inv_before: int = int(fs.inventory[0])
				if fl is Array and fl.size() > 0:
					(fl as Array)[0].emit_signal("pressed")
				(record["actions"] as Array).append({
					"second": snappedf(sec, 0.01), "action": "cast_flood",
					"inventory_before": inv_before, "inventory_after": int(fs.inventory[0]),
					"flood_active": bool(fs.flood_active[0]), "ok": bool(fs.flood_active[0]),
				})
		# 2) at/after 60 s: one real-panel diplomacy proposal to the first legal target.
		if sec >= 60.0 and not bool(flags["diplomacy_attempted"]):
			flags["diplomacy_attempted"] = true
			panel._refresh()
			var target: int = -1
			var terms: Dictionary = {}
			for t in range(1, fc):
				var tt: Dictionary = _main.get_diplomacy_proposal_terms(0, t)
				if bool(tt.get("ok", false)):
					target = t
					terms = tt
					break
			if target >= 0 and panel.get("_diplomacy_target") != null:
				var opt: OptionButton = panel._diplomacy_target
				var idx: int = opt.get_item_index(target)
				if idx >= 0:
					opt.select(idx)
				panel._refresh()
				if panel.get("_diplomacy_propose_btn") != null:
					panel._diplomacy_propose_btn.emit_signal("pressed")
				var summary: Dictionary = _main.get_diplomacy_summary(0)
				(record["actions"] as Array).append({
					"second": snappedf(sec, 0.01), "action": "diplomacy_propose",
					"target": target, "terms_cells": int(terms.get("count", 0)),
					"ally_after": int(summary.get("ally", -1)),
					"pending_out_after": int(summary.get("pending_out", -1)),
					"pending_in_after": int(summary.get("pending_in", -1)),
				})
			else:
				(record["actions"] as Array).append({
					"second": snappedf(sec, 0.01), "action": "diplomacy_propose",
					"target": -1, "ok": false, "reason": "no legal target/button",
				})
		# 3) first time reserve >= 80: press real add-ball button, then PRODUCTION.
		if not bool(flags["ball_bought"]) and int(rt.development.reserve_balance(0)) >= int(rt.development.add_ball_price):
			var mode_now: int = int(rt.development.mode(0))
			if mode_now == int(DevelopmentState.Mode.RESERVE):
				panel._refresh()
				var balls_before: int = rt.chambers[0].balls.size()
				var bb = panel.get("_ball_buttons")
				if bb is Array and bb.size() > 0:
					(bb as Array)[0].emit_signal("pressed")
				var balls_after: int = rt.chambers[0].balls.size()
				if balls_after > balls_before:
					flags["ball_bought"] = true
					(record["actions"] as Array).append({
						"second": snappedf(sec, 0.01), "action": "buy_control_ball",
						"balls_before": balls_before, "balls_after": balls_after,
						"cost": int(rt.development.add_ball_price),
						"reserve_after": int(rt.development.reserve_balance(0)),
						"ok": true,
					})
					panel._refresh()
					var mb2 = panel.get("_mode_buttons")
					if mb2 is Array and mb2.size() > 0:
						((mb2 as Array)[0] as Array)[0].emit_signal("pressed")
					(record["actions"] as Array).append({
						"second": snappedf(sec, 0.01), "action": "return_to_production",
						"ok": int(rt.development.mode(0)) == int(DevelopmentState.Mode.PRODUCTION),
					})
		# 4) after first ball bought, if gravity still unused and reserve >= 60:
		# press real gravity button and click a board point toward the map center.
		if bool(flags["ball_bought"]) and not bool(flags["gravity_used"]):
			if not bool(flags["gravity_targeting"]):
				if _main.get_local_gravity_activation_block(0) == "":
					panel._refresh()
					var gr = panel.get("_gravity_buttons")
					if gr is Array and gr.size() > 0:
						(gr as Array)[0].emit_signal("pressed")
					if int(_main._local_gravity_target_faction) == 0:
						flags["gravity_targeting"] = true
						var map_size: float = float(field.grid_size) * float(field.cell_size)
						flags["gravity_target_center"] = Vector2(map_size * 0.5, map_size * 0.55)
			else:
				var center_local: Vector2 = flags["gravity_target_center"]
				var viewport_pos: Vector2 = field.get_global_transform_with_canvas() * center_local
				var motion := InputEventMouseMotion.new()
				motion.device = 0
				motion.position = viewport_pos
				_main._unhandled_input(motion)
				var click := InputEventMouseButton.new()
				click.device = 0
				click.button_index = MOUSE_BUTTON_LEFT
				click.pressed = true
				click.position = viewport_pos
				_main._unhandled_input(click)
				var active: bool = rt.local_gravity != null and rt.local_gravity.has_active_field(0)
				flags["gravity_used"] = active
				flags["gravity_targeting"] = false
				(record["actions"] as Array).append({
					"second": snappedf(sec, 0.01), "action": "local_gravity",
					"ok": active, "center_local": [snappedf(center_local.x, 0.1), snappedf(center_local.y, 0.1)],
				})
		# checkpoint screenshot (after actions of that tick).
		if due_index >= 0:
			var csec: int = int(CHECKPOINTS[due_index])
			await process_frame
			await _shot("%s_%s_%ds" % [_shot_prefix, map_id, csec])
			# take an after-action snapshot for comparison.
			record["snapshots"].append(_snapshot(rt, fs, panel, int(_main.match_tick)))
	# end loop
	var end_snap: Dictionary = _snapshot(rt, fs, panel, int(_main.match_tick))
	record["end_snapshot"] = end_snap
	record["sim_seconds"] = snappedf(float(_main.match_tick) / 60.0, 0.01)
	record["wall_seconds"] = snappedf(float(Time.get_ticks_usec() - start_wall) / 1000000.0, 0.01)
	record["game_over"] = bool(_main.is_game_over)
	record["own_min"] = own_min
	record["own_max"] = own_max
	record["firsts_merged"] = flags["first_available"]
	record["firsts"]["first_available"] = flags["first_available"]
	if rt.war_review != null:
		for rec in rt.war_review.records:
			record["events"].append({
				"tick": int(rec.get("tick", 0)), "second": int(rec.get("second", 0)),
				"kind": str(rec.get("kind", "")), "faction": int(rec.get("faction", -1)),
				"detail": str(rec.get("detail", "")),
			})
	print("[M16AExperience] map=%s fc=%d sim=%.1f wall=%.1f own_init=%d min=%d max=%d end=%d actions=%s first_own_change=%s" % [
		map_id, fc, float(record["sim_seconds"]), float(record["wall_seconds"]), initial_own, own_min, own_max,
		int((_territory() as Dictionary).get(0, 0)), JSON.stringify(record["actions"]), str(record["firsts"].get("own_territory_change_second", null)),
	])
	results.append(record)


func _run() -> void:
	_out_dir = OS.get_environment("CAPTURE_OUT")
	if _out_dir == "":
		_out_dir = ProjectSettings.globalize_path("user://m16a_experience")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	_main = MAIN_SCENE.instantiate()
	_main.name = "M16AExperienceProbe"
	get_root().add_child(_main)
	for _i in range(8):
		await process_frame
	_main.selected_palette_name = str(GameConfig.get_palette_names()[0])
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	var maps_env: String = OS.get_environment("CAPTURE_MAPS").strip_edges()
	if maps_env != "":
		_maps = []
		for part in maps_env.split(",", false):
			_maps.append(part.strip_edges())
	_seed = int(OS.get_environment("CAPTURE_SEED")) if OS.get_environment("CAPTURE_SEED").strip_edges() != "" else SEED
	_initial_fire = int(OS.get_environment("CAPTURE_INITIAL_FIRE")) if OS.get_environment("CAPTURE_INITIAL_FIRE").strip_edges() != "" else 0
	if OS.get_environment("CAPTURE_PREFIX").strip_edges() != "":
		_shot_prefix = OS.get_environment("CAPTURE_PREFIX").strip_edges()
	if OS.get_environment("CAPTURE_JSON_NAME").strip_edges() != "":
		_json_name = OS.get_environment("CAPTURE_JSON_NAME").strip_edges()
	_main.match_seed = _seed
	var results: Array = []
	var wall_start: int = Time.get_ticks_usec()
	for map_id in _maps:
		await _run_map(str(map_id), results)
	var out: Dictionary = {
		"ok": _failures == 0,
		"seed": _seed,
		"initial_fire_granted": _initial_fire,
		"resolution": "1280x720",
		"maps": results,
		"wall_seconds_total": snappedf(float(Time.get_ticks_usec() - wall_start) / 1000000.0, 0.01),
	}
	var f: FileAccess = FileAccess.open("%s/%s" % [_out_dir, _json_name], FileAccess.WRITE)
	if f != null:
		f.store_string(JSON.stringify(out))
		f.close()
	print("[M16AExperience] done failures=%d total_wall=%.1f" % [_failures, float(out["wall_seconds_total"])])
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	await _dispose_main()
	quit(0 if _failures == 0 else 1)
