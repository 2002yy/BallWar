extends SceneTree

# Unified headless verification runner (F2 infrastructure).
#
# Runs a real formal match through the same Main/Turret/Bullet/FireSystem code
# as the windowed game, headlessly and fixed-step (`--headless --fixed-fps 60`),
# so a match runs several times faster than real time. It does NOT maintain a
# simplified simulator. Only presentation-only _process work is skipped when
# BALLWAR_HEADLESS_FAST=1 (see Main._process).
#
# Environment:
#   BALLWAR_HEADLESS_SCENARIO=<path>  optional scenario JSON (see below)
#   BALLWAR_HEADLESS_SEED=<int>       overrides scenario seed
#   BALLWAR_HEADLESS_SECONDS=<float>  overrides scenario duration
#   BALLWAR_HEADLESS_INVARIANTS=1     per-tick invariant checks (diagnostic)
#   BALLWAR_HEADLESS_FAST=1           skip presentation-only _process work
#
# Scenario JSON (all keys optional):
#   {"seed": 1798343750367, "seconds": 600, "rule": "standard",
#    "play_mode": "spectate", "human_faction": 0, "invariants": false,
#    "actions": [
#      {"tick": 3600, "type": "add_inventory", "faction": 0, "amount": 800},
#      {"tick": 3660, "type": "flood", "faction": 0},
#      {"tick": 4200, "type": "cancel_flood", "faction": 0},
#      {"tick": 4800, "type": "kill_faction", "faction": 3},
#      {"tick": 5400, "type": "save"},
#      {"tick": 5460, "type": "load"}
#    ]}
#
# Output: one `[HeadlessRunner] {json}` line with metrics, validation results
# and a final state digest for determinism comparison.

const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _load_scenario() -> Dictionary:
	var scenario: Dictionary = {}
	var path: String = OS.get_environment("BALLWAR_HEADLESS_SCENARIO")
	if path != "":
		if not FileAccess.file_exists(path):
			return {"_error": "scenario file not found: %s" % path}
		var text: String = FileAccess.get_file_as_string(path)
		if text.strip_edges() == "":
			return {"_error": "scenario file is empty or unreadable: %s" % path}
		var parsed = JSON.parse_string(text)
		if not (parsed is Dictionary):
			return {"_error": "scenario JSON is invalid or not an object: %s" % path}
		scenario = parsed
	var seed_env: String = OS.get_environment("BALLWAR_HEADLESS_SEED")
	if seed_env != "":
		scenario["seed"] = int(seed_env)
	var seconds_env: String = OS.get_environment("BALLWAR_HEADLESS_SECONDS")
	if seconds_env != "":
		scenario["seconds"] = float(seconds_env)
	if OS.get_environment("BALLWAR_HEADLESS_INVARIANTS") == "1":
		scenario["invariants"] = true
	return scenario


func _config(scenario: Dictionary) -> Dictionary:
	var play_mode: String = str(scenario.get("play_mode", "spectate"))
	var human_faction: int = int(scenario.get("human_faction", -1))
	var map_id: String = str(scenario.get("map_id", MapRules.CLASSIC_PLAINS))
	var faction_count: int = MapRules.faction_count(map_id)
	var controllers: Array = []
	var personalities: Array = []
	for faction in range(faction_count):
		controllers.append(2)
		personalities.append(faction % 4)
	if play_mode == "command" and human_faction >= 0 and human_faction < faction_count:
		controllers[human_faction] = 1
	var rule: String = str(scenario.get("rule", "standard"))
	var event_id: String = str(scenario.get("event_id", ""))
	var event_version: int = int(scenario.get("event_version", 0))
	var preview_tick: int = int(scenario.get("event_preview_tick", 0))
	var apply_tick: int = int(scenario.get("event_apply_tick", 0))
	var event_width: int = int(scenario.get("event_width", 0))
	if rule != FormalMatchConfigScript.RULE_DYNAMIC:
		rule = FormalMatchConfigScript.RULE_STANDARD
		event_id = ""
		event_version = 0
		preview_tick = 0
		apply_tick = 0
		event_width = 0
	var aggregation_weight: int = int(scenario.get("aggregation", GameConfig.FIRE_AGGREGATION_WEIGHT_DEFAULT))
	var config: Dictionary = FormalMatchConfigScript.make(
		play_mode, human_faction, controllers, personalities,
		int(scenario.get("seed", 1798343750367)), int(scenario.get("grid", MapRules.default_grid_size(map_id))),
		"elimination", 15, 0, 2, 5, true,
		map_id, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		rule, event_id, event_version, preview_tick, apply_tick, event_width
	)
	config["fire_aggregation_weight"] = aggregation_weight
	return config


func _scenario_error(message: String) -> void:
	print("[HeadlessRunner] " + JSON.stringify({"ok": false, "error": message}))
	quit(2)


func _run() -> void:
	var scenario: Dictionary = _load_scenario()
	if scenario.has("_error"):
		_scenario_error(str(scenario.get("_error", "scenario error")))
		return
	var seed_value: int = int(scenario.get("seed", 1798343750367))
	var max_seconds: float = float(scenario.get("seconds", 600.0))
	var check_invariants: bool = bool(scenario.get("invariants", false))
	var raw_actions = scenario.get("actions", [])
	if not (raw_actions is Array):
		_scenario_error("scenario actions must be an array")
		return
	var actions: Array = []
	for entry in raw_actions:
		if not (entry is Dictionary):
			_scenario_error("scenario action is not an object")
			return
		if not entry.has("tick") or not entry.has("type"):
			_scenario_error("scenario action needs tick and type")
			return
		var action_type: String = str(entry.get("type", ""))
		if not action_type in ["add_inventory", "add_materials", "add_reserve", "flood", "cancel_flood", "set_stockpile", "upgrade_turret", "activate_local_gravity", "kill_faction", "save", "load", "snapshot"]:
			_scenario_error("unknown scenario action type: %s" % action_type)
			return
		if int(entry.get("tick", -1)) < 0:
			_scenario_error("scenario action tick must be >= 0")
			return
		actions.append(entry)
	actions.sort_custom(func(a, b): return int(a.get("tick", 0)) < int(b.get("tick", 0)))

	_main = MainScene.new()
	_main.name = "HeadlessRunner"
	var scenario_map_id: String = str(scenario.get("map_id", MapRules.CLASSIC_PLAINS))
	_main.selected_grid_size = int(scenario.get("grid", MapRules.default_grid_size(scenario_map_id)))
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = seed_value
	get_root().add_child(_main)
	await process_frame
	var started: bool = _main.start_formal_match(_config(scenario), bool(scenario.get("experimental", false)))
	if not started:
		_scenario_error("formal match failed to start")
		return
	# Fire report baseline: map-defined starting inventory is present immediately
	# after start_formal_match, before any physics tick. Capture it before the
	# await below so a turret that fires on the first tick is not mistaken for a
	# smaller initial grant.
	var initial_inventory: Array = []
	if _main.runtime.fire_system != null:
		for faction in range(int(_main.runtime.fire_system.faction_count)):
			initial_inventory.append(int(_main.runtime.fire_system.inventory[faction]))
	await process_frame

	var wall_start: int = Time.get_ticks_usec()
	var max_ticks: int = int(max_seconds * MatchClock.TICKS_PER_SECOND)
	var tick_times_usec: Array = []
	var active_sum: float = 0.0
	var active_samples: int = 0
	var invariant_failures: Array = []
	var invariant_checks: int = 0
	var action_log: Array = []
	var action_index: int = 0
	var errors: Array = []

	while not _main.is_game_over and int(_main.match_tick) < max_ticks:
		var tick_start: int = Time.get_ticks_usec()
		await physics_frame
		tick_times_usec.append(Time.get_ticks_usec() - tick_start)
		if _main.is_simulation_frozen():
			continue
		var pool = _main.runtime.bullet_pool
		if pool != null:
			active_sum += float(pool.get_active_count())
			active_samples += 1
		# Tick-scheduled scenario actions, in order. Each runs once when the
		# match reaches its tick (or after a restore brings the tick back).
		while action_index < actions.size() and int(actions[action_index].get("tick", 0)) <= int(_main.match_tick):
			var action: Dictionary = actions[action_index]
			action_index += 1
			var result: Dictionary = await _run_action(action)
			action_log.append(result)
			if not bool(result.get("ok", false)):
				errors.append(str(result.get("error", "action failed")))
		if check_invariants:
			var found: Array = _check_invariants()
			invariant_checks += 1
			if not found.is_empty():
				for message in found:
					if invariant_failures.size() < 20:
						invariant_failures.append("tick %d: %s" % [int(_main.match_tick), str(message)])
	wall_seconds = float(Time.get_ticks_usec() - wall_start) / 1000000.0
	# Every planned action must have run; an early game over or a tick limit that
	# ends the match before a planned flood/save/load is a failure, not success.
	while action_index < actions.size():
		var pending_action: Dictionary = actions[action_index]
		action_index += 1
		var skipped: Dictionary = {
			"tick": int(pending_action.get("tick", 0)),
			"type": str(pending_action.get("type", "")),
			"ok": false,
			"error": "action not reached",
		}
		action_log.append(skipped)
		errors.append("action not reached: tick %d type %s" % [int(pending_action.get("tick", 0)), str(pending_action.get("type", ""))])

	var fs = _main.runtime.fire_system
	var pool = _main.runtime.bullet_pool
	var per_faction: Array = []
	var report_fc: int = int(fs.faction_count) if fs != null else int(_main.runtime.faction_count)
	var injected_totals: Array = []
	for _f in range(report_fc):
		injected_totals.append(0)
	for entry in action_log:
		if str(entry.get("type", "")) != "add_inventory":
			continue
		var ef: int = int(entry.get("faction", -1))
		if ef >= 0 and ef < report_fc and bool(entry.get("ok", false)):
			injected_totals[ef] = int(injected_totals[ef]) + int(entry.get("accepted", 0))
	for faction in range(report_fc):
		var accepted_total: int = int(fs.accepted_total[faction]) if fs != null else 0
		var injected: int = int(injected_totals[faction]) if faction < injected_totals.size() else 0
		var natural: int = accepted_total - injected
		var initial: int = int(initial_inventory[faction]) if faction < initial_inventory.size() else 0
		var drawn: int = int(fs.drawn_total[faction]) if fs != null else 0
		var regular_emitted: int = int(fs.regular_emitted_total[faction]) if fs != null else 0
		var flood: int = int(fs.flood_emitted_total[faction]) if fs != null else 0
		var inventory: int = int(fs.inventory[faction]) if fs != null else 0
		var pending_emission: int = int(fs.emit_accum[faction]) if fs != null else 0
		# Epoch-aware balance: on a fresh match epoch_base_inventory equals the
		# map-granted initial inventory, so this is initial + natural + injected =
		# regular fired + flood fired + pending shell assembly + remaining. After
		# save/restore the runtime counters restart from the restored inventory
		# baseline, so the same identity holds for the post-restore epoch.
		var balance_gap: int = 0
		if fs != null:
			balance_gap = int(fs.epoch_base_inventory[faction]) \
				+ (accepted_total - int(fs.epoch_base_accepted[faction])) \
				- (regular_emitted - int(fs.epoch_base_regular_emitted[faction])) \
				- (flood - int(fs.epoch_base_flood[faction])) \
				- (pending_emission - int(fs.epoch_base_emit_accum[faction])) \
				- inventory
		per_faction.append({
			"faction": faction,
			# `produced` is kept as the historical accepted_total alias (includes
			# test-injected fire). Use natural_produced for natural chamber output.
			"produced": accepted_total,
			"accepted_total": accepted_total,
			"initial_inventory": initial,
			"injected_fire": injected,
			"natural_produced": natural,
			"regular_drawn": drawn,
			"regular_fired": regular_emitted,
			"regular_emitted": regular_emitted,
			"pending_regular_emission": pending_emission,
			"flood_fired": flood,
			"remaining_inventory": inventory,
			"reserved_for_flood": fs.reserved(faction) if fs != null else 0,
			# Epoch-aware zero check (see above). For a fresh match this is
			# initial + natural + injected = regular fired + flood fired
			#   + pending shell assembly + remaining inventory.
			"fire_balance_gap": balance_gap,
			"flood_casts": int(fs.flood_casts[faction]) if fs != null else 0,
			# F3 aggregation diagnostics: logical fire emitted in shells vs
			# physical entities, plus the fixed gear and held fire budget.
			"regular_entities": int(fs.regular_entities_total[faction]) if fs != null else 0,
			"flood_entities": int(fs.flood_entities_total[faction]) if fs != null else 0,
			"emit_accum": pending_emission,
			"inventory_peak": int(fs.inventory_peak[faction]) if fs != null else 0,
			"inventory_positive_seconds": float(fs.inventory_positive_ticks[faction]) / float(MatchClock.TICKS_PER_SECOND) if fs != null else 0.0,
			"conservation_gap": fs.conservation_gap(faction) if fs != null else 0,
			"epoch_index": int(fs.epoch_index) if fs != null else 0,
		})
	var counts: Dictionary = _main.runtime.battlefield.count_cells_by_team() if _main.runtime.battlefield != null else {}
	var active_end: int = int(pool.get_active_count()) if pool != null else 0
	var out: Dictionary = {
		"ok": errors.is_empty() and invariant_failures.is_empty(),
		"scenario": str(scenario.get("name", "")),
		"seed": seed_value,
		"aggregation_weight": int(fs.aggregation_weight) if fs != null else 1,
		"ticks": int(_main.match_tick),
		"sim_seconds": float(_main.match_tick) / float(MatchClock.TICKS_PER_SECOND),
		"wall_seconds": wall_seconds,
		"sim_speed_x": (float(_main.match_tick) / float(MatchClock.TICKS_PER_SECOND)) / maxf(0.001, wall_seconds),
		"game_over": bool(_main.is_game_over),
		"fire_system": fs != null,
		"factions": per_faction,
		"territory": counts,
		"peak_active_bullets": int(pool.peak_active_count) if pool != null else 0,
		"avg_active_bullets": active_sum / float(maxi(1, active_samples)),
		"tick_usec_avg": _average(tick_times_usec),
		"tick_usec_p95": _percentile(tick_times_usec, 95.0),
		"fortress": _fortress_metrics(),
		"tick_usec_max": _maximum(tick_times_usec),
		"tick_samples": tick_times_usec.size(),
		"actions": action_log,
		"invariants": {
			"enabled": check_invariants,
			"checks": invariant_checks,
			"failures": invariant_failures,
		},
		"errors": errors,
		# Lightweight summary digest only: it covers tick, game over, territory,
		# fire totals, active bullet count/spawn serial and live turret state. It
		# does NOT cover bullet positions/directions, control balls or full RNG
		# state; full determinism verification uses MatchBaselineRunner traces.
		"state_digest_light": _digest(),
	}
	print("[HeadlessRunner] " + JSON.stringify(out))
	await _dispose()
	quit(0 if bool(out.get("ok", false)) else 1)


var wall_seconds: float = 0.0
var _last_save_snapshot: Dictionary = {}


func _fortress_metrics() -> Dictionary:
	if _main == null or _main.runtime == null or _main.runtime.battlefield == null:
		return {"present": false}
	var terrain = _main.runtime.battlefield.fortress
	if terrain == null or not bool(terrain.is_valid_layout()):
		return {"present": false}
	var breakable_total: int = 0
	var breakable_destroyed: int = 0
	var health: Array = terrain.export_wall_health()
	for wall_id in range(1, int(terrain.wall_count()) + 1):
		if bool(terrain.is_wall_breakable(wall_id)):
			breakable_total += 1
			if int(terrain.wall_hp(wall_id)) <= 0:
				breakable_destroyed += 1
	return {
		"present": true,
		"wall_count": int(terrain.wall_count()),
		"wall_health": health,
		"breakable_total": breakable_total,
		"breakable_destroyed": breakable_destroyed,
		"blocked_cells": int(terrain.blocked_cells().size()),
		"wall_reflections": int(terrain.total_reflections),
		"wall_absorbed": int(terrain.total_absorbed),
	}


func _average(values: Array) -> float:
	if values.is_empty():
		return 0.0
	var total: float = 0.0
	for v in values:
		total += float(v)
	return total / float(values.size())


func _maximum(values: Array) -> int:
	var best: int = 0
	for v in values:
		best = maxi(best, int(v))
	return best


# Nearest-rank percentile over tick samples (deterministic, no RNG).
func _percentile(values: Array, percentile: float) -> int:
	if values.is_empty():
		return 0
	var sorted: Array = values.duplicate()
	sorted.sort()
	var rank: int = int(ceil(clampf(percentile, 0.0, 100.0) / 100.0 * float(sorted.size()))) - 1
	return int(sorted[clampi(rank, 0, sorted.size() - 1)])


func _run_action(action: Dictionary) -> Dictionary:
	var kind: String = str(action.get("type", ""))
	var faction: int = int(action.get("faction", 0))
	var tick: int = int(_main.match_tick)
	var result: Dictionary = {"tick": tick, "type": kind, "faction": faction, "ok": true}
	var fs = _main.runtime.fire_system
	match kind:
		"add_inventory":
			if fs == null:
				return {"tick": tick, "type": kind, "ok": false, "error": "no fire system"}
			var accepted: int = fs.add(faction, int(action.get("amount", 0)))
			result["accepted"] = accepted
		"flood":
			if fs == null:
				return {"tick": tick, "type": kind, "ok": false, "error": "no fire system"}
			var actor: int = int(_main.runtime.ai_state.controller_kind[faction])
			var flood_result: Dictionary = _main._request_fire_flood(faction, actor)
			result["ok"] = bool(flood_result.get("ok", false))
			result["amount"] = int(flood_result.get("amount", 0))
			result["reason"] = str(flood_result.get("reason", ""))
		"cancel_flood":
			if fs == null:
				return {"tick": tick, "type": kind, "ok": false, "error": "no fire system"}
			result["unspent"] = fs.cancel_flood(faction)
		"add_materials":
			if _main.runtime.development == null or _main.runtime.development.construction == null:
				return {"tick": tick, "type": kind, "ok": false, "error": "no construction account"}
			var construction = _main.runtime.development.construction
			var target_materials: int = int(action.get("amount", 0))
			var credited: int = 0
			var mat_guard: int = 0
			while int(construction.balance(faction)) < target_materials and mat_guard < 200:
				mat_guard += 1
				var got: int = int(construction.claim_multiplier_materials(faction))
				if got <= 0:
					break
				credited += got
			result["credited"] = credited
			result["balance"] = int(construction.balance(faction))
		"add_reserve":
			var reserve_economy = _main._active_reserve_economy()
			if reserve_economy == null:
				return {"tick": tick, "type": kind, "ok": false, "error": "no reserve account"}
			var target_reserve: int = mini(ReserveEconomy.CAPACITY, int(action.get("amount", 0)))
			var reserve_now: int = int(reserve_economy.balance(faction))
			var reserve_add: int = maxi(0, target_reserve - reserve_now)
			if reserve_add > 0 and not reserve_economy.commit_divert(faction, reserve_add):
				return {"tick": tick, "type": kind, "ok": false, "error": "reserve add failed"}
			result["credited"] = reserve_add
			result["balance"] = int(reserve_economy.balance(faction))
		"activate_local_gravity":
			var lg_actor: int = int(_main.runtime.ai_state.controller_kind[faction])
			var center := Vector2(float(action.get("x", 0.0)), float(action.get("y", 0.0)))
			var lg_result: Dictionary = _main.activate_local_gravity(faction, center, lg_actor)
			result["ok"] = bool(lg_result.get("ok", false))
			result["reason"] = str(lg_result.get("reason", ""))
			result["end_tick"] = int(lg_result.get("end_tick", -1))
			result["cooldown_until"] = int(lg_result.get("cooldown_until", -1))
			result["cost"] = int(lg_result.get("cost", 0))
			result["radius"] = float(lg_result.get("radius", 0.0))
		"upgrade_turret":
			if _main.runtime.development == null:
				return {"tick": tick, "type": kind, "ok": false, "error": "no economy"}
			var entity_id: int = 0
			if str(action.get("target", "primary")) == "aux":
				entity_id = int(_main.runtime.development.auxiliary_id(faction))
			else:
				var rep = _main.runtime.turrets.get(faction)
				if rep != null and is_instance_valid(rep) and _main.runtime.turret_roster != null:
					entity_id = int(_main.runtime.turret_roster.id_of(rep))
			var upgrade_actor: int = int(_main.runtime.ai_state.controller_kind[faction])
			var upgrade_result: Dictionary = _main.upgrade_turret(entity_id, faction, upgrade_actor)
			result["ok"] = bool(upgrade_result.get("ok", false))
			result["entity_id"] = entity_id
			result["cost"] = int(upgrade_result.get("cost", 0))
			result["level"] = int(upgrade_result.get("level", 0))
			result["reason"] = str(upgrade_result.get("reason", ""))
		"set_stockpile":
			if fs == null:
				return {"tick": tick, "type": kind, "ok": false, "error": "no fire system"}
			var policy_actor: int = int(_main.runtime.ai_state.controller_kind[faction])
			if action.has("target"):
				result["target"] = int(action.get("target", 0))
				result["ok"] = _main.set_fire_reserve_target(faction, policy_actor, int(action.get("target", 0)))
			else:
				var enabled: bool = bool(action.get("enabled", true))
				result["ok"] = _main.set_fire_policy(faction, policy_actor, enabled)
				result["enabled"] = enabled
			result["reserve_target"] = _main.get_faction_reserve_target(faction)
		"kill_faction":
			var killed: int = 0
			for entity_id in _main.runtime.turret_roster.live_ids(faction):
				var turret = _main.runtime.turret_roster.entity(entity_id)
				if turret != null and is_instance_valid(turret):
					turret.take_damage(99999)
					killed += 1
			result["killed"] = killed
		"save":
			var save_result: Dictionary = _main._save_game_progress()
			result["ok"] = bool(save_result.get("ok", false))
			if bool(result["ok"]):
				var save_path: String = _main._get_save_path(_main.selected_save_slot)
				var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
				var saved_data: Dictionary = read_result.get("data", {}) if read_result.get("data", null) is Dictionary else {}
				var payload_tick: int = int(saved_data.get("match_tick", -1))
				result["payload_tick"] = payload_tick
				result["payload_ok"] = bool(read_result.get("ok", false))
				_last_save_snapshot = {
					"tick": tick,
					"inventory": fs.inventory.duplicate() if fs != null else [],
					"flood_active": fs.flood_active.duplicate() if fs != null else [],
					"flood_shots_left": fs.flood_shots_left.duplicate() if fs != null else [],
					"flood_cast_total": fs.flood_cast_total.duplicate() if fs != null else [],
					"aggregation_weight": int(fs.aggregation_weight) if fs != null else 1,
					"emit_accum": fs.emit_accum.duplicate() if fs != null else [],
					"flood_emit_budget": fs.flood_emit_budget.duplicate() if fs != null else [],
					"local_gravity": _main.runtime.local_gravity.export_state() if _main.runtime.local_gravity != null else {},
				}
				if not bool(result["payload_ok"]):
					result["ok"] = false
					result["error"] = "saved payload unreadable"
		"load":
			if _last_save_snapshot.is_empty():
				return {"tick": tick, "type": kind, "ok": false, "error": "load without a successful save"}
			_main._continue_saved_game()
			var guard: int = 0
			while guard < 2400:
				guard += 1
				if _main.runtime != null and _main.runtime.battlefield != null \
					and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
					break
				await process_frame
			result["ok"] = guard < 2400
			if bool(result["ok"]):
				var saved_tick: int = int(_last_save_snapshot.get("tick", -1))
				var restored_tick: int = int(_main.match_tick)
				result["saved_tick"] = saved_tick
				result["restored_tick"] = restored_tick
				var rfs = _main.runtime.fire_system
				var inventory_delta: int = 0
				var state_ok: bool = true
				if rfs != null and _last_save_snapshot.get("inventory", []).size() == int(rfs.faction_count):
					for f in range(int(rfs.faction_count)):
						var saved_inv: int = int(_last_save_snapshot["inventory"][f])
						inventory_delta = maxi(inventory_delta, absi(int(rfs.inventory[f]) - saved_inv))
						if bool(_last_save_snapshot["flood_active"][f]) != bool(rfs.flood_active[f]) \
							and int(_last_save_snapshot["flood_shots_left"][f]) > 0:
							# A cast may only be finished if it was already nearly done; otherwise
							# the restored state does not match the save.
							state_ok = false
						if _last_save_snapshot.get("emit_accum", []).size() == int(rfs.faction_count) \
							and int(_last_save_snapshot["emit_accum"][f]) != int(rfs.emit_accum[f]):
							state_ok = false
						if _last_save_snapshot.get("flood_emit_budget", []).size() == int(rfs.faction_count) \
							and int(_last_save_snapshot["flood_emit_budget"][f]) != int(rfs.flood_emit_budget[f]):
							state_ok = false
				if rfs == null or int(_last_save_snapshot.get("aggregation_weight", 1)) != int(rfs.aggregation_weight):
					state_ok = false
				if _main.runtime.local_gravity != null:
					var saved_lg = _last_save_snapshot.get("local_gravity", {})
					if saved_lg is Dictionary and str(saved_lg) != str(_main.runtime.local_gravity.export_state()):
						state_ok = false
				result["inventory_delta"] = inventory_delta
				result["state_matches_save"] = state_ok
				# Allow a couple of simulation ticks between barrier release and this
				# check, but the load must roll the match back to (or near) the saved tick.
				if restored_tick < saved_tick - 5 or restored_tick > saved_tick + 5 or inventory_delta > 12 or not state_ok:
					result["ok"] = false
					result["error"] = "restored state does not match the saved state (tick %d vs %d, inv delta %d)" % [restored_tick, saved_tick, inventory_delta]
		"snapshot":
			result["territory"] = _main.runtime.battlefield.count_cells_by_team() if _main.runtime.battlefield != null else {}
			var health: Dictionary = {}
			var live: Dictionary = {}
			var roster = _main.runtime.turret_roster
			for f in range(int(_main.runtime.faction_count)):
				var hp: int = 0
				var count_alive: int = 0
				for entity_id in (roster.live_ids(f) if roster != null else []):
					var turret = roster.entity(entity_id)
					if turret != null and is_instance_valid(turret) and not bool(turret.is_destroyed):
						hp += maxi(0, int(turret.health))
						count_alive += 1
				health[str(f)] = hp
				live[str(f)] = count_alive
			result["turret_health"] = health
			result["live_turrets"] = live
			result["active_bullets"] = int(_main.runtime.bullet_pool.get_active_count()) if _main.runtime.bullet_pool != null else 0
			result["inventory"] = fs.inventory.duplicate() if fs != null else []
			result["flood_active"] = fs.flood_active.duplicate() if fs != null else []
			var lg_export = _main.runtime.local_gravity.export_state() if _main.runtime.local_gravity != null else {}
			result["local_gravity"] = lg_export
			var reserve_econ = _main._active_reserve_economy()
			var reserve_out: Array = []
			if reserve_econ != null:
				for rf in range(int(_main.runtime.faction_count)):
					reserve_out.append(int(reserve_econ.balance(rf)))
			result["reserve_balances"] = reserve_out
		_:
			result["ok"] = false
			result["error"] = "unknown action %s" % kind
	return result


# Diagnostic invariant checks. Full scan is opt-in (scenario "invariants": true)
# and is not meant for high-frequency fast-forward runs. Conservation is checked
# on LOGICAL fire (accepted - drawn - flood emitted - inventory), which stays
# valid when F3 aggregation makes one bullet carry several fire points.
func _check_invariants() -> Array:
	var failures: Array = []
	if _main.runtime == null or _main.runtime.battlefield == null:
		return failures
	var fs = _main.runtime.fire_system
	var pool = _main.runtime.bullet_pool
	if fs != null:
		var cap: int = fs.inventory_cap()
		for faction in range(int(fs.faction_count)):
			var inventory: int = int(fs.inventory[faction])
			if inventory < 0 or inventory > cap:
				failures.append("inventory out of range f=%d v=%d" % [faction, inventory])
			if fs.reserved(faction) > inventory:
				failures.append("reserved exceeds inventory f=%d r=%d i=%d" % [faction, fs.reserved(faction), inventory])
			if not fs.flood_active[faction] and int(fs.flood_shots_left[faction]) != 0:
				failures.append("inactive cast keeps reserved shots f=%d" % faction)
			if fs.flood_active[faction] and int(fs.flood_shots_left[faction]) > int(fs.flood_cast_total[faction]):
				failures.append("cast reserve grew f=%d" % faction)
			var accum: int = int(fs.emit_accum[faction])
			if accum < 0 or accum > GameConfig.FIRE_AGGREGATION_WEIGHT_MAX:
				failures.append("emit_accum out of range f=%d v=%d" % [faction, accum])
			if accum > int(fs.aggregation_weight):
				failures.append("emit_accum exceeds gear f=%d acc=%d gear=%d" % [faction, accum, int(fs.aggregation_weight)])
			if int(fs.aggregation_weight) <= 1 and accum != 0:
				failures.append("W=1 keeps no accumulator f=%d v=%d" % [faction, accum])
			var gap: int = fs.conservation_gap(faction)
			if gap != 0:
				failures.append("fire not conserved f=%d gap=%d" % [faction, gap])
			var emission_gap: int = fs.emission_gap(faction)
			if emission_gap != 0:
				failures.append("regular emission not conserved f=%d gap=%d" % [faction, emission_gap])
	if pool != null:
		var limit: int = GameConfig.get_max_active_bullets()
		if pool.get_active_count() > limit:
			failures.append("active bullets %d > cap %d" % [pool.get_active_count(), limit])
		if int(pool.peak_active_count) > limit:
			failures.append("peak active bullets %d > cap %d" % [int(pool.peak_active_count), limit])
		# F3 bullet residual fire: every live shell carries 1 <= remaining <= weight.
		for bullet in pool.get_active_bullets():
			if bullet == null or not is_instance_valid(bullet) or not bullet.is_active:
				continue
			var bw: int = int(bullet.fire_weight)
			var br: int = int(bullet.remaining_fire)
			if not GameConfig.FIRE_BULLET_WEIGHTS.has(bw):
				failures.append("bullet fire_weight invalid %d" % bw)
			if br < 1 or br > bw:
				failures.append("bullet remaining_fire invalid %d/%d" % [br, bw])
	var counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var area: int = int(_main.runtime.battlefield.total_cells())
	var total: int = 0
	for key in counts.keys():
		var cells: int = int(counts[key])
		if cells < 0:
			failures.append("negative territory %s" % str(key))
		total += cells
	if total > area:
		failures.append("territory total %d > map area %d" % [total, area])
	var roster = _main.runtime.turret_roster
	if roster != null:
		var live_factions: Array = roster.live_factions()
		if not bool(_main.is_game_over) and int(_main.match_tick) > 5 and live_factions.size() < 2:
			failures.append("running war has fewer than two live factions: %s" % str(live_factions))
		for faction in range(int(_main.runtime.faction_count)):
			var is_live: bool = faction in live_factions
			var representative = _main.runtime.turrets.get(faction)
			if is_live and (representative == null or not is_instance_valid(representative) or bool(representative.is_destroyed)):
				failures.append("live faction has no representative f=%d" % faction)
	if _main.runtime.local_gravity != null:
		var lg = _main.runtime.local_gravity
		var lg_tick: int = int(_main.match_tick)
		for faction in range(int(lg.faction_count)):
			var field = lg.fields[faction]
			if field != null:
				if int(field.faction_id) != faction:
					failures.append("local gravity field owner mismatch f=%d" % faction)
				if int(field.start_tick) > lg_tick:
					failures.append("local gravity starts in future f=%d" % faction)
				if int(field.end_tick) < lg_tick:
					failures.append("expired local gravity field retained f=%d" % faction)
				if int(lg.cooldown_until[faction]) != int(field.end_tick) + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS:
					failures.append("local gravity active field cooldown mismatch f=%d" % faction)
			if int(lg.cooldown_until[faction]) < 0 or int(lg.cooldown_until[faction]) > lg_tick + GameConfig.LOCAL_GRAVITY_DURATION_TICKS + GameConfig.LOCAL_GRAVITY_COOLDOWN_TICKS:
				failures.append("local gravity cooldown out of range f=%d" % faction)
	return failures


func _digest() -> String:
	var parts: Array = []
	parts.append("tick=%d" % int(_main.match_tick))
	parts.append("over=%s" % str(bool(_main.is_game_over)))
	if _main.runtime.battlefield != null:
		parts.append("counts=%s" % str(_main.runtime.battlefield.count_cells_by_team()))
		var owners: Array = _main.runtime.battlefield.owners
		if owners is Array:
			parts.append("owners=%s" % str(owners))
	if _main.runtime.fire_system != null:
		parts.append("inv=%s" % str(_main.runtime.fire_system.inventory))
		parts.append("produced=%s" % str(_main.runtime.fire_system.accepted_total))
		parts.append("drawn=%s" % str(_main.runtime.fire_system.drawn_total))
		parts.append("flood=%s" % str(_main.runtime.fire_system.flood_emitted_total))
		parts.append("agg=%d" % int(_main.runtime.fire_system.aggregation_weight))
		parts.append("emit=%s" % str(_main.runtime.fire_system.emit_accum))
	if _main.runtime.bullet_pool != null:
		parts.append("active=%d" % int(_main.runtime.bullet_pool.get_active_count()))
		parts.append("serial=%d" % int(_main.runtime.bullet_pool.next_spawn_serial))
	if _main.runtime.local_gravity != null:
		parts.append("lg=%s" % JSON.stringify(_main.runtime.local_gravity.export_state(), "", true))
	var lg_reserve = _main._active_reserve_economy()
	if lg_reserve != null:
		parts.append("reserve=%d,%d,%d,%d" % [
			int(lg_reserve.balance(0)), int(lg_reserve.balance(1)),
			int(lg_reserve.balance(2)), int(lg_reserve.balance(3)),
		])
	var roster = _main.runtime.turret_roster
	if roster != null:
		for key in _main.runtime.combat_turrets.keys():
			var turret = _main.runtime.combat_turrets[key]
			if turret != null and is_instance_valid(turret):
				parts.append("t%d=%d,%d,%s,%s" % [int(key), int(round(turret.global_position.x)), int(round(turret.global_position.y)), str(int(turret.health)), str(bool(turret.is_destroyed))])
	return ("|".join(parts)).sha256_text()


func _dispose() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	var audio = _main.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.12).timeout
	if _main.get_parent() != null:
		_main.get_parent().remove_child(_main)
	_main.free()
	_main = null
