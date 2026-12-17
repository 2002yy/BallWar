extends SceneTree

# M1-6A T3 diagnostic: replay central_citadel seed 20505 (the 91.8% peak /
# comeback game) with full 5-second state snapshots, AI decision aggregation,
# territory flow between key checkpoints and central turret HP changes.
# Run:
#   BALLWAR_HEADLESS_FAST=1 EXP_OUT=<json> <godot> --headless --audio-driver Dummy \
#     --fixed-fps 60 --path . -s res://tools/experiments/m16a_central_trace.gd

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

const MAP_ID: String = MapRules.CENTRAL_CITADEL
const GRID: int = 60
const SLOT: int = 5
const SEED_VALUE: int = 20505
const MAX_SECONDS: int = 620
const FACTION_COUNT: int = 7
const CONTROLLERS: Array = [2, 2, 2, 2, 2, 2, 2]
const PERSONALITIES: Array = [0, 1, 2, 3, 0, 1, 2]
const SNAP_STEP_TICKS: int = 300
const KEY_SECONDS: Array = [240, 270, 285, 300, 330, 360, 390, 420, 450, 480, 510, 540, 560, 566]

const ACTION_NAMES: Dictionary = {
	0: "NONE", 1: "SWITCH_PRODUCTION", 2: "SWITCH_RESERVE", 3: "SWITCH_CONSTRUCTION",
	4: "BUY_BALL", 5: "BUY_BLAST", 6: "BUILD_AUXILIARY", 7: "UPGRADE_TURRET",
}

var _main: Node2D = null
var _initial_fire: Dictionary = {}


func _initialize() -> void:
	call_deferred("_run")


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, CONTROLLERS, PERSONALITIES, SEED_VALUE, GRID,
		"elimination", 15, 0, 2, SLOT, true,
		MAP_ID, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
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


func _start() -> bool:
	paused = false
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "M16ACentralTraceMirror"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "blue"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = SLOT
	_main.match_seed = SEED_VALUE
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	var ok: bool = _main.start_formal_match(_config(), true)
	_initial_fire = {}
	if ok and _main.runtime.fire_system != null:
		for f in range(FACTION_COUNT):
			_initial_fire[str(f)] = int(_main.runtime.fire_system.inventory[f])
	await process_frame
	return ok


func _owners_copy(field) -> Array:
	var out: Array = []
	for x in range(field.grid_size):
		out.append((field.owners[x] as Array).duplicate())
	return out


func _turret_rows() -> Dictionary:
	var out: Dictionary = {}
	for f in range(FACTION_COUNT):
		out[str(f)] = []
	var roster = _main.runtime.turret_roster
	if roster == null:
		return out
	var ids: Array = _main.runtime.combat_turrets.keys()
	ids.sort()
	for entity_id in ids:
		var t = _main.runtime.combat_turrets[entity_id]
		if t == null or not is_instance_valid(t):
			continue
		var f: int = int(t.faction_id)
		if f < 0 or f >= FACTION_COUNT:
			continue
		var local_pos: Vector2 = _main.runtime.battlefield.to_local(t.global_position)
		(out[str(f)] as Array).append({
			"id": int(entity_id),
			"hp": maxi(0, int(t.health)),
			"max_hp": int(t.max_health),
			"level": int(t.upgrade_level),
			"alive": not bool(t.is_destroyed),
			"pos": [snappedf(local_pos.x, 0.01), snappedf(local_pos.y, 0.01)],
		})
	return out


func _snapshot(tick_index: int) -> Dictionary:
	var rt = _main.runtime
	var field = rt.battlefield
	var fs = rt.fire_system
	var territory: Dictionary = field.count_cells_by_team()
	var balls: Dictionary = {}
	var modes: Dictionary = {}
	var reserve: Dictionary = {}
	var materials: Dictionary = {}
	var pending: Dictionary = {}
	var submit_cd: Dictionary = {}
	var inventory: Dictionary = {}
	var accepted: Dictionary = {}
	var drawn: Dictionary = {}
	var regular_emitted: Dictionary = {}
	var flood_emitted: Dictionary = {}
	var regular_entities: Dictionary = {}
	var flood_entities: Dictionary = {}
	var flood_casts: Dictionary = {}
	var empty_ratio: Dictionary = {}
	for f in range(FACTION_COUNT):
		balls[str(f)] = rt.chambers[f].balls.size()
		modes[str(f)] = int(rt.development.mode(f))
		reserve[str(f)] = int(rt.development.reserve_balance(f))
		materials[str(f)] = int(rt.development.material_balance(f))
		pending[str(f)] = int(rt.chambers[f].pending_count)
		submit_cd[str(f)] = snappedf(float(rt.chambers[f].get_submit_cd_left()), 0.001)
		inventory[str(f)] = int(fs.inventory[f])
		accepted[str(f)] = int(fs.accepted_total[f])
		drawn[str(f)] = int(fs.drawn_total[f])
		regular_emitted[str(f)] = int(fs.regular_emitted_total[f])
		flood_emitted[str(f)] = int(fs.flood_emitted_total[f])
		regular_entities[str(f)] = int(fs.regular_entities_total[f])
		flood_entities[str(f)] = int(fs.flood_entities_total[f])
		flood_casts[str(f)] = int(fs.flood_casts[f])
		empty_ratio[str(f)] = snappedf(1.0 - float(fs.inventory_positive_ticks[f]) / float(maxi(1, tick_index)), 0.001)
	var ally: Array = []
	for f in range(FACTION_COUNT):
		ally.append(int(rt.diplomacy.ally[f]))
	var gravity: Array = []
	if rt.local_gravity != null:
		for f in range(FACTION_COUNT):
			var gf = rt.local_gravity.field_for_faction(f)
			if gf != null:
				gravity.append({
					"faction": f,
					"center": [snappedf(gf.center.x, 0.1), snappedf(gf.center.y, 0.1)],
					"outer_radius": snappedf(gf.outer_radius, 0.1),
					"end_tick": int(gf.end_tick),
				})
	return {
		"second": int(tick_index / 60),
		"tick": int(_main.match_tick),
		"territory": territory,
		"balls": balls,
		"modes": modes,
		"reserve": reserve,
		"materials": materials,
		"chamber_pending": pending,
		"chamber_submit_cd": submit_cd,
		"inventory": inventory,
		"accepted_total": accepted,
		"drawn_total": drawn,
		"regular_emitted": regular_emitted,
		"flood_emitted": flood_emitted,
		"regular_entities": regular_entities,
		"flood_entities": flood_entities,
		"flood_casts": flood_casts,
		"inventory_empty_ratio": empty_ratio,
		"turrets": _turret_rows(),
		"ally": ally,
		"gravity": gravity,
	}


func _goal_name(goal: int) -> String:
	return FactionAIPlanner.goal_name(goal)


func _run() -> void:
	if not await _start():
		print("[M16ATrace] ERROR start failed")
		quit(2)
		return
	var rt = _main.runtime
	var field = rt.battlefield
	var initial_fire_top: Dictionary = _initial_fire.duplicate()
	_main.enable_war_review()
	_main._war_review_summary(0)
	var max_ticks: int = MAX_SECONDS * 60
	var snapshots: Array = []
	var decision_samples: Array = []
	var paid_actions: Array = []
	var goal_rounds: Array = []
	var action_rounds: Array = []
	var failure_reasons: Array = []
	var upgrade_block: Array = []
	var switch_counts: Array = []
	var emergency_counts: Array = []
	var goal_transitions: Array = []
	var last_goal: Array = [-1, -1, -1, -1, -1, -1, -1]
	for f in range(FACTION_COUNT):
		goal_rounds.append({"PRODUCE": 0, "INVEST_BALL": 0, "USE_BLAST": 0, "BUILD_AUXILIARY": 0, "UPGRADE_TURRET": 0})
		action_rounds.append({"NONE": 0, "SWITCH_PRODUCTION": 0, "SWITCH_RESERVE": 0, "SWITCH_CONSTRUCTION": 0, "BUY_BALL": 0, "BUY_BLAST": 0, "BUILD_AUXILIARY": 0, "UPGRADE_TURRET": 0})
		failure_reasons.append({})
		upgrade_block.append({"need_auxiliary_eval_rounds": 0, "aux_present_rounds": 0, "chosen_or_evaluated_ok": 0})
		switch_counts.append(0)
		emergency_counts.append(0)
	var last_ai_round_tick: int = -1
	var last_snap_tick: int = -1
	var last_key_index: int = 0
	var prev_key_owners: Array = []
	var transitions: Array = []
	var central_hp_events: Array = []
	var last_hp_by_entity: Dictionary = {}
	var start_usec: int = Time.get_ticks_usec()
	var last_tick_seen: int = -1
	while not _main.is_game_over and int(_main.match_tick) < max_ticks:
		await physics_frame
		var now_tick: int = int(_main.match_tick)
		if now_tick == last_tick_seen:
			continue
		last_tick_seen = now_tick
		# 1) capture the latest AI decision round once per round tick.
		var round: Dictionary = _main.last_ai_round
		if not round.is_empty():
			var rtick: int = int(round.get("tick", -1))
			if rtick != last_ai_round_tick:
				last_ai_round_tick = rtick
				var factions_round = round.get("factions", {})
				for f in range(FACTION_COUNT):
					if not factions_round.has(f):
						continue
					var entry: Dictionary = factions_round[f]
					var goal: int = int(entry.get("goal", 0))
					var action: int = int(entry.get("action", 0))
					var ok_action: bool = bool(entry.get("ok", false))
					var gname: String = _goal_name(goal)
					goal_rounds[f][gname] = int(goal_rounds[f][gname]) + 1
					var aname: String = str(ACTION_NAMES.get(action, "?"))
					action_rounds[f][aname] = int(action_rounds[f][aname]) + 1
					if bool(entry.get("emergency", false)):
						emergency_counts[f] = int(emergency_counts[f]) + 1
					if goal != last_goal[f]:
						last_goal[f] = goal
						goals_transition(f, rtick, gname, entry, goal_transitions, switch_counts)
					if action != 0:
						var detail: String = str(entry.get("detail", ""))
						var reason_key: String = "%s:%s" % [aname, detail]
						if not ok_action:
							failure_reasons[f][reason_key] = int(failure_reasons[f].get(reason_key, 0)) + 1
						if ok_action and action in [4, 5, 6, 7]:
							paid_actions.append({
								"second": int(rtick / 60), "tick": rtick, "faction": f,
								"action": aname, "cost": int(entry.get("cost", 0)),
								"detail": detail, "goal": gname,
							})
					var evals = entry.get("evaluations", {})
					if evals is Dictionary and evals.has(4):
						var up_entry: Dictionary = evals[4]
						if str(up_entry.get("reason", "")) == "need_auxiliary":
							upgrade_block[f]["need_auxiliary_eval_rounds"] = int(upgrade_block[f]["need_auxiliary_eval_rounds"]) + 1
						elif bool(up_entry.get("ok", false)):
							upgrade_block[f]["chosen_or_evaluated_ok"] = int(upgrade_block[f]["chosen_or_evaluated_ok"]) + 1
					if int(rt.development.auxiliary_id(f)) != 0:
						upgrade_block[f]["aux_present_rounds"] = int(upgrade_block[f]["aux_present_rounds"]) + 1
				if rtick % 300 == 0:
					var sample: Dictionary = {"second": int(rtick / 60), "tick": rtick, "factions": {}}
					for f in range(FACTION_COUNT):
						if not factions_round.has(f):
							continue
						var e: Dictionary = factions_round[f]
						var eval_up: Dictionary = {}
						var evs = e.get("evaluations", {})
						if evs is Dictionary:
							eval_up = evs.get(4, {})
						(sample["factions"] as Dictionary)[str(f)] = {
							"controller": int(rt.ai_state.controller_kind[f]),
							"goal": int(e.get("goal", 0)),
							"goal_name": str(e.get("goal_name", "")),
							"best_goal": int(e.get("best_goal", 0)),
							"score": snappedf(float(e.get("score", 0.0)), 0.001),
							"best_score": snappedf(float(e.get("best_score", 0.0)), 0.001),
							"switched": bool(e.get("switched", false)),
							"emergency": bool(e.get("emergency", false)),
							"reason": str(e.get("reason", "")),
							"action": str(ACTION_NAMES.get(int(e.get("action", 0)), "?")),
							"ok": bool(e.get("ok", false)),
							"detail": str(e.get("detail", "")),
							"upgrade_eval_reason": str(eval_up.get("reason", "")),
						}
					decision_samples.append(sample)
		# 2) periodic state snapshots.
		if now_tick % SNAP_STEP_TICKS == 0 and now_tick != last_snap_tick:
			last_snap_tick = now_tick
			var snap: Dictionary = _snapshot(now_tick)
			if now_tick == 0:
				var fs = rt.fire_system
				snap["initial_inventory"] = {}
				for f in range(FACTION_COUNT):
					(snap["initial_inventory"] as Dictionary)[str(f)] = int(fs.inventory[f])
			snapshots.append(snap)
		# 3) key checkpoint territory net-flow matrices.
		var sec_now: int = int(now_tick / 60)
		if last_key_index < KEY_SECONDS.size() and sec_now >= int(KEY_SECONDS[last_key_index]):
			var cur_owners: Array = _owners_copy(field)
			if not prev_key_owners.is_empty():
				var flow: Dictionary = {}
				var lost: Dictionary = {}
				var gained: Dictionary = {}
				for f in range(FACTION_COUNT):
					lost[str(f)] = 0
					gained[str(f)] = 0
				for x in range(GRID):
					for y in range(GRID):
						var before: int = int(prev_key_owners[x][y])
						var after: int = int(cur_owners[x][y])
						if before == after or before < 0 or before >= FACTION_COUNT or after < 0 or after >= FACTION_COUNT:
							continue
						var k: String = "%d>%d" % [before, after]
						flow[k] = int(flow.get(k, 0)) + 1
						lost[str(before)] = int(lost[str(before)]) + 1
						gained[str(after)] = int(gained[str(after)]) + 1
				transitions.append({
					"from_second": int(KEY_SECONDS[last_key_index - 1]),
					"to_second": int(KEY_SECONDS[last_key_index]),
					"net_lost": lost, "net_gained": gained, "owner_transitions": flow,
				})
			prev_key_owners = cur_owners
			last_key_index += 1
		# 4) central turret HP changes (primary entity 1).
		var central_t = rt.combat_turrets.get(1)
		if central_t != null and is_instance_valid(central_t):
			var hp: int = maxi(0, int(central_t.health)) if not bool(central_t.is_destroyed) else 0
			if not last_hp_by_entity.has(1):
				last_hp_by_entity[1] = hp
				central_hp_events.append({"second": snappedf(float(now_tick) / 60.0, 0.01), "tick": now_tick, "hp": hp})
			elif int(last_hp_by_entity[1]) != hp:
				last_hp_by_entity[1] = hp
				central_hp_events.append({"second": snappedf(float(now_tick) / 60.0, 0.01), "tick": now_tick, "hp": hp})
	# final snapshot at exact end.
	snapshots.append(_snapshot(int(_main.match_tick)))
	var wall_seconds: float = float(Time.get_ticks_usec() - start_usec) / 1000000.0
	var events: Array = []
	if rt.war_review != null:
		for rec in rt.war_review.records:
			var kind: String = str(rec.get("kind", ""))
			events.append({
				"tick": int(rec.get("tick", 0)), "second": int(rec.get("second", 0)),
				"kind": kind, "faction": int(rec.get("faction", -1)),
				"detail": str(rec.get("detail", "")),
			})
	var out: Dictionary = {
		"ok": true,
		"seed": SEED_VALUE,
		"map_id": MAP_ID,
		"ticks": int(_main.match_tick),
		"sim_seconds": snappedf(float(_main.match_tick) / 60.0, 0.01),
		"wall_seconds": snappedf(wall_seconds, 0.01),
		"game_over": bool(_main.is_game_over),
		"initial_inventory_top": initial_fire_top,
		"territory_end": field.count_cells_by_team(),
		"snapshots": snapshots,
		"transitions": transitions,
		"decision_samples": decision_samples,
		"goal_rounds": goal_rounds,
		"action_rounds": action_rounds,
		"failure_reasons": failure_reasons,
		"upgrade_block": upgrade_block,
		"switch_counts": switch_counts,
		"emergency_counts": emergency_counts,
		"goal_transitions": goal_transitions,
		"paid_actions": paid_actions,
		"central_hp_events": central_hp_events,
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
	print("[M16ATrace] done seconds=%.1f wall=%.1f snapshots=%d" % [float(out["sim_seconds"]), wall_seconds, snapshots.size()])
	quit(0)


func goals_transition(f: int, rtick: int, gname: String, entry: Dictionary, goal_transitions: Array, switch_counts: Array) -> void:
	if rtick <= 0:
		return
	goals_transition_append(f, rtick, gname, entry, goal_transitions)

func goals_transition_append(f: int, rtick: int, gname: String, entry: Dictionary, goal_transitions: Array) -> void:
	if rtick <= 0:
		return
	var arr: Array = []
	for item in goal_transitions:
		if int(item.get("faction", -1)) == f:
			arr = item.get("transitions", [])
			item["transitions"] = arr
			arr.append({"second": int(rtick / 60), "goal": gname, "reason": str(entry.get("reason", "")), "emergency": bool(entry.get("emergency", false))})
			return
	goal_transitions.append({"faction": f, "transitions": [{"second": int(rtick / 60), "goal": gname, "reason": str(entry.get("reason", "")), "emergency": bool(entry.get("emergency", false))}]})
