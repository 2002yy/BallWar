extends SceneTree

# G4-B2/B3/B4: reserve economy natural-match probe.
#
# One policy per process:
#   A immediate attack: reserve gates closed, no purchases; records gate hits
#   B production: gates open, buy one add-ball at 50, then close the gate
#   C burst: gates open, buy one lucky blast at 100, then close the gate
#
# Income model comes from G4B_INCOME (multiplier|pending). Price preset comes
# from G4B_PRESET (standard|half).
#
# Records per faction: first affordable time, first purchase time, block
# reasons, purchases, ball/shot/territory curves, gate-hit windows, multiplier
# opportunity cost, lock time, and whether purchased balls move and hit a gate.
# Blasts keep +10 s / +30 s retention.
#
# Usage:
#   G4B_POLICY=A|B|C G4B_INCOME=multiplier|pending G4B_PRESET=standard|half \
#   G4B_SEED=20001 G4B_SECONDS=300 \
#   godot --headless --fixed-fps 60 --path . \
#   --script res://tools/tests/reserve_natural.gd

const MainScene = preload("res://scripts/Main.gd")
const GRID: int = 40

var _main = null
var _policy: String = "A"
var _preset_name: String = "standard"
var _income_name: String = "multiplier"
var _income_model: int = int(ReserveEconomy.IncomeModel.MULTIPLIER)
var _ticks: int = 0
var _balance_samples: Array = []
var _ball_samples: Array = []
var _shot_samples: Array = []
var _territory_samples: Array = []
var _blasts: Array = []
var _add_events: Array = []
var _gate_events: Array = []
var _multiplier_hits: Array = [[], [], [], []]
var _launch_hits: Array = [[], [], [], []]
var _reserve_hits: Array = [[], [], [], []]
var _locked_ticks: Array = [0, 0, 0, 0]
var _reserve_off_t: Array = [-1.0, -1.0, -1.0, -1.0]
var _purchased_ball_ids: Dictionary = {}
var _add_ball_purchases: int = 0
var _blast_purchases: int = 0
var _first_affordable_add: Array = [-1.0, -1.0, -1.0, -1.0]
var _first_add: Array = [-1.0, -1.0, -1.0, -1.0]
var _first_affordable_blast: Array = [-1.0, -1.0, -1.0, -1.0]
var _first_blast: Array = [-1.0, -1.0, -1.0, -1.0]
var _add_block_counts: Array = [{}, {}, {}, {}]
var _blast_block_counts: Array = [{}, {}, {}, {}]
var _purchases_by_faction: Array = [
	{"add": 0, "blast": 0}, {"add": 0, "blast": 0},
	{"add": 0, "blast": 0}, {"add": 0, "blast": 0},
]


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_policy = _env_string("G4B_POLICY", "A").strip_edges().to_upper()
	if not _policy in ["A", "B", "C"]:
		printerr("[G4B] G4B_POLICY must be A|B|C")
		quit(2)
		return
	_preset_name = _env_string("G4B_PRESET", "half").strip_edges().to_lower()
	if not _preset_name in ["standard", "half"]:
		printerr("[G4B] G4B_PRESET must be standard|half")
		quit(2)
		return
	_income_name = _env_string("G4B_INCOME", "multiplier").strip_edges().to_lower()
	if not _income_name in ["multiplier", "pending"]:
		printerr("[G4B] G4B_INCOME must be multiplier|pending")
		quit(2)
		return
	_income_model = int(ReserveEconomy.IncomeModel.PENDING_DIVERT if _income_name == "pending" else ReserveEconomy.IncomeModel.MULTIPLIER)
	var preset: int = ReserveEconomy.PricePreset.HALF_PRICE if _preset_name == "half" else ReserveEconomy.PricePreset.STANDARD
	var seed_value: int = _env_int("G4B_SEED", 20001)
	var seconds: float = _env_float("G4B_SECONDS", 300.0)
	GameConfig.reset_runtime_defaults()
	GameConfig.set_quality_by_name(GameConfig.QUALITY_MEDIUM)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)

	_main = MainScene.new()
	_main.name = "G4BReserveProbe"
	_main.match_seed = seed_value
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_time_limit_minutes = maxi(5, int(ceil(seconds / 60.0)))
	_main.selected_save_slot = 7
	get_root().add_child(_main)
	await process_frame
	await process_frame

	if not _main.start_reserve_lab(GRID, preset, _income_model):
		printerr("[G4B] reserve lab failed to start")
		quit(3)
		return
	for faction_id in range(4):
		var chamber = _main.runtime.chambers.get(faction_id)
		if chamber != null and is_instance_valid(chamber):
			chamber.gate_hit.connect(_on_gate_hit)
	if _policy in ["B", "C"]:
		for faction_id in range(4):
			_main._toggle_reserve_gate(faction_id)

	var economy = _main.runtime.reserve_economy
	var add_cost: int = economy.add_ball_cost()
	var blast_cost: int = economy.lucky_blast_cost()
	var initial_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var initial_health: Dictionary = _health_snapshot()
	var initial_serial: int = int(_main.runtime.bullet_pool.next_spawn_serial)
	var total_ticks: int = int(round(seconds * 60.0))
	while _ticks < total_ticks:
		await physics_frame
		if _main == null or not is_instance_valid(_main):
			break
		_ticks += 1
		for faction_id in range(4):
			var chamber = _main.runtime.chambers.get(faction_id)
			if chamber != null and is_instance_valid(chamber) and chamber.is_locked:
				_locked_ticks[faction_id] += 1
		if _ticks % 6 == 0:
			_script_purchases(add_cost, blast_cost)
		if _ticks % 60 == 0:
			_sample()
		_track_purchased_balls()
		_update_blast_retention()
		if bool(_main.is_game_over):
			break

	_finalize_blast_retention()
	var end_counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	var result: Dictionary = {
		"policy": _policy,
		"preset": _preset_name,
		"income_model": _income_name,
		"reserve_reward": ReserveEconomy.MULTIPLIER_REWARD,
		"add_cost": add_cost,
		"blast_cost": blast_cost,
		"seed": seed_value,
		"requested_seconds": seconds,
		"ticks": _ticks,
		"elapsed_seconds": snappedf(float(_main.game_elapsed_time), 0.01),
		"ended_early": bool(_main.is_game_over),
		"diverted_total": int(_main.reserve_diverted_total),
		"queued_total": int(_main.reserve_queued_total),
		"spawned": maxi(0, int(_main.runtime.bullet_pool.next_spawn_serial) - initial_serial),
		"add_ball_purchases": _add_ball_purchases,
		"blast_purchases": _blast_purchases,
		"purchases_by_faction": _purchases_by_faction,
		"balances_end": _balance_array(economy),
		"gate_states": _main.runtime.reserve_gates.duplicate(),
		"territory_end": _counts_array(end_counts),
		"territory_delta": _delta_array(initial_counts, end_counts),
		"health_end": _counts_array(_health_snapshot()),
		"health_delta": _delta_array(initial_health, _health_snapshot()),
		"live_counts": _live_counts(),
		"per_faction": _per_faction_report(),
		"add_events": _add_events,
		"gate_events": _gate_events,
		"balances_curve": _balance_samples,
		"ball_curve": _ball_samples,
		"shot_curve": _shot_samples,
		"territory_curve": _territory_samples,
		"blasts": _blasts,
	}
	print("[G4B] " + JSON.stringify(result))
	quit(0)


func _script_purchases(add_cost: int, blast_cost: int) -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime.reserve_economy == null:
		return
	var economy = _main.runtime.reserve_economy
	var now: float = float(_main.game_elapsed_time)
	if _policy == "B":
		for faction_id in range(4):
			if float(_first_add[faction_id]) >= 0.0:
				continue
			var balance: int = economy.balance(faction_id)
			if balance >= add_cost and float(_first_affordable_add[faction_id]) < 0.0:
				_first_affordable_add[faction_id] = now
			var block: String = _main._reserve_add_ball_block(faction_id)
			if balance >= add_cost and block != "":
				_add_block_counts[faction_id][block] = int(_add_block_counts[faction_id].get(block, 0)) + 1
			var chamber = _main.runtime.chambers.get(faction_id)
			var balls_before: int = chamber.balls.size() if chamber != null and is_instance_valid(chamber) else -1
			var pending_before: int = int(chamber.pending_count) if chamber != null and is_instance_valid(chamber) else -1
			var was_locked: bool = bool(chamber.is_locked) if chamber != null and is_instance_valid(chamber) else false
			if _main._buy_add_ball(faction_id):
				_add_ball_purchases += 1
				_purchases_by_faction[faction_id]["add"] = int(_purchases_by_faction[faction_id]["add"]) + 1
				if float(_first_add[faction_id]) < 0.0:
					_first_add[faction_id] = now
				var event: Dictionary = {
					"faction": faction_id,
					"t": snappedf(now, 0.01),
					"cost": add_cost,
					"balance_before": balance,
					"balls_before": balls_before,
					"balls_after": balls_before + 1,
					"pending_before": pending_before,
					"locked": was_locked,
					"ball_id": 0,
					"start": [],
					"moved": false,
					"first_move_t": -1.0,
					"unlocked_seen": not was_locked,
					"first_gate_kind": "",
					"first_gate_t": -1.0,
					"first_gate_award": 0,
				}
				var new_ball = chamber.balls[chamber.balls.size() - 1] if chamber != null and is_instance_valid(chamber) else null
				if new_ball != null and is_instance_valid(new_ball):
					event["ball_id"] = int(new_ball.get_instance_id())
					event["start"] = [snappedf(new_ball.position.x, 0.01), snappedf(new_ball.position.y, 0.01)]
					_purchased_ball_ids[int(new_ball.get_instance_id())] = event
				_add_events.append(event)
				# G4-B4 policy: buy one item, then stop sacrificing multiplier.
				_reserve_off_t[faction_id] = now
				_main._toggle_reserve_gate(faction_id)
	elif _policy == "C":
		var field = _main.runtime.battlefield
		for faction_id in range(4):
			if float(_first_blast[faction_id]) >= 0.0:
				continue
			var balance: int = economy.balance(faction_id)
			if balance >= blast_cost and float(_first_affordable_blast[faction_id]) < 0.0:
				_first_affordable_blast[faction_id] = now
			var block: String = _main._reserve_blast_block(faction_id)
			if balance >= blast_cost and block != "":
				_blast_block_counts[faction_id][block] = int(_blast_block_counts[faction_id].get(block, 0)) + 1
			var before: Array = field.owners.duplicate(true) if balance >= blast_cost else []
			var changed: int = _main._buy_lucky_blast(faction_id)
			if changed > 0:
				_blast_purchases += 1
				_purchases_by_faction[faction_id]["blast"] = int(_purchases_by_faction[faction_id]["blast"]) + 1
				if float(_first_blast[faction_id]) < 0.0:
					_first_blast[faction_id] = now
				var cells: Array = []
				for x in range(field.grid_size):
					for y in range(field.grid_size):
						if int(field.owners[x][y]) == faction_id and int(before[x][y]) != faction_id:
							cells.append(Vector2i(x, y))
				_blasts.append({
					"faction": faction_id,
					"t": snappedf(now, 0.01),
					"changed": changed,
					"cells": cells,
					"retained_10": -1,
					"retained_30": -1,
				})
				# G4-B4 policy: buy one blast, then stop sacrificing multiplier.
				_reserve_off_t[faction_id] = now
				_main._toggle_reserve_gate(faction_id)


func _on_gate_hit(faction_id: int, gate_kind: String, pending_before: int, award: int, ball_id: int) -> void:
	var now: float = snappedf(float(_main.game_elapsed_time), 0.01)
	var foregone: int = 0
	if gate_kind == "reserve" and _income_model == int(ReserveEconomy.IncomeModel.MULTIPLIER):
		var multiplier: int = GameConfig.get_gate_multiplier()
		var max_pending: int = GameConfig.get_max_pending_count()
		foregone = mini(pending_before * multiplier, max_pending) - pending_before
	var event: Dictionary = {
		"faction": faction_id,
		"t": now,
		"kind": gate_kind,
		"pending_before": pending_before,
		"award": award,
		"foregone": foregone,
		"ball_id": ball_id,
	}
	_gate_events.append(event)
	if gate_kind in ["multiplier", "multiplier_fallback"]:
		_multiplier_hits[faction_id].append(now)
	elif gate_kind == "launch":
		_launch_hits[faction_id].append(now)
	elif gate_kind.begins_with("reserve"):
		_reserve_hits[faction_id].append(now)
	if _purchased_ball_ids.has(ball_id):
		var purchase: Dictionary = _purchased_ball_ids[ball_id]
		if str(purchase.get("first_gate_kind", "")) == "":
			purchase["first_gate_kind"] = gate_kind
			purchase["first_gate_t"] = now
			purchase["first_gate_award"] = award


func _track_purchased_balls() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	for event in _add_events:
		if bool(event.get("moved", false)):
			continue
		var ball = instance_from_id(int(event.get("ball_id", 0)))
		if ball == null or not is_instance_valid(ball):
			continue
		var start: Array = event.get("start", [])
		if start.size() != 2:
			continue
		var start_pos: Vector2 = Vector2(float(start[0]), float(start[1]))
		if ball.position.distance_to(start_pos) > 0.5:
			event["moved"] = true
			event["first_move_t"] = snappedf(float(_main.game_elapsed_time), 0.01)
	for faction_id in range(4):
		var chamber = _main.runtime.chambers.get(faction_id)
		if chamber == null or not is_instance_valid(chamber):
			continue
		for event in _add_events:
			if int(event.get("faction", -1)) != faction_id:
				continue
			if not bool(event.get("locked", false)):
				continue
			if not bool(event.get("unlocked_seen", false)) and not chamber.is_locked:
				event["unlocked_seen"] = true


func _update_blast_retention() -> void:
	if _main == null or not is_instance_valid(_main):
		return
	var now: float = float(_main.game_elapsed_time)
	var field = _main.runtime.battlefield
	for blast in _blasts:
		if int(blast["retained_10"]) < 0 and now >= float(blast["t"]) + 10.0:
			blast["retained_10"] = _retained_cells(field, blast)
		if int(blast["retained_30"]) < 0 and now >= float(blast["t"]) + 30.0:
			blast["retained_30"] = _retained_cells(field, blast)


func _finalize_blast_retention() -> void:
	# Do not invent a +10/+30 sample that the match never reached; leave -1 so
	# the report can state the actual horizon.
	pass


func _retained_cells(field, blast: Dictionary) -> int:
	var faction_id: int = int(blast["faction"])
	var count: int = 0
	for cell in blast["cells"]:
		if field.is_inside(cell) and int(field.owners[cell.x][cell.y]) == faction_id:
			count += 1
	return count


func _sample() -> void:
	if _main == null or not is_instance_valid(_main) or _main.runtime.reserve_economy == null:
		return
	var economy = _main.runtime.reserve_economy
	var now: float = snappedf(float(_main.game_elapsed_time), 0.01)
	_balance_samples.append([now, _balance_array(economy)])
	var balls: Array = []
	var shots: Array = []
	for faction_id in range(4):
		var chamber = _main.runtime.chambers.get(faction_id)
		balls.append(int(chamber.balls.size()) if chamber != null and is_instance_valid(chamber) else 0)
		var turret = _main.runtime.turrets.get(faction_id)
		shots.append(int(turret.shots_fired_total) if turret != null and is_instance_valid(turret) else 0)
	_ball_samples.append([now, balls])
	_shot_samples.append([now, shots])
	var counts: Dictionary = _main.runtime.battlefield.count_cells_by_team()
	_territory_samples.append([now, _counts_array(counts)])


func _per_faction_report() -> Array:
	var out: Array = []
	if _main == null or not is_instance_valid(_main) or _main.runtime.reserve_economy == null:
		return out
	var economy = _main.runtime.reserve_economy
	for faction_id in range(4):
		var chamber = _main.runtime.chambers.get(faction_id)
		var turret = _main.runtime.turrets.get(faction_id)
		var purchased: Array = []
		var moved: int = 0
		var unlocked: int = 0
		for event in _add_events:
			if int(event.get("faction", -1)) != faction_id:
				continue
			purchased.append({
				"t": event.get("t", -1.0),
				"locked": event.get("locked", false),
				"moved": event.get("moved", false),
				"first_move_t": event.get("first_move_t", -1.0),
				"unlocked_seen": event.get("unlocked_seen", false),
				"first_gate_kind": event.get("first_gate_kind", ""),
				"first_gate_t": event.get("first_gate_t", -1.0),
				"first_gate_award": event.get("first_gate_award", 0),
			})
			if bool(event.get("moved", false)):
				moved += 1
			if bool(event.get("unlocked_seen", false)):
				unlocked += 1
		var multiplier_times: Array = _multiplier_hits[faction_id]
		var launch_times: Array = _launch_hits[faction_id]
		var reserve_times: Array = _reserve_hits[faction_id]
		var reserve_award_total: int = 0
		var foregone_total: int = 0
		for gate_event in _gate_events:
			if int(gate_event.get("faction", -1)) != faction_id:
				continue
			if str(gate_event.get("kind", "")) == "reserve":
				reserve_award_total += int(gate_event.get("award", 0))
				foregone_total += int(gate_event.get("foregone", 0))
		out.append({
			"faction": faction_id,
			"first_affordable_add_t": _first_affordable_add[faction_id],
			"first_add_t": _first_add[faction_id],
			"add_purchases": int(_purchases_by_faction[faction_id]["add"]),
			"add_block_counts": _add_block_counts[faction_id].duplicate(),
			"first_affordable_blast_t": _first_affordable_blast[faction_id],
			"first_blast_t": _first_blast[faction_id],
			"blast_purchases": int(_purchases_by_faction[faction_id]["blast"]),
			"blast_block_counts": _blast_block_counts[faction_id].duplicate(),
			"balance_end": economy.balance(faction_id),
			"balls_end": chamber.balls.size() if chamber != null and is_instance_valid(chamber) else -1,
			"locked_end": bool(chamber.is_locked) if chamber != null and is_instance_valid(chamber) else false,
			"damaged_end": bool(chamber.is_damaged) if chamber != null and is_instance_valid(chamber) else false,
			"shots_total": int(turret.shots_fired_total) if turret != null and is_instance_valid(turret) else -1,
			"locked_seconds": snappedf(float(_locked_ticks[faction_id]) / 60.0, 0.01),
			"reserve_off_t": _reserve_off_t[faction_id],
			"multiplier_hits_total": multiplier_times.size(),
			"launch_hits_total": launch_times.size(),
			"reserve_hits_total": reserve_times.size(),
			"multiplier_hits_60": _count_before(multiplier_times, 60.0),
			"multiplier_hits_120": _count_before(multiplier_times, 120.0),
			"multiplier_hits_150": _count_before(multiplier_times, 150.0),
			"launch_hits_60": _count_before(launch_times, 60.0),
			"launch_hits_120": _count_before(launch_times, 120.0),
			"launch_hits_150": _count_before(launch_times, 150.0),
			"reserve_hits_60": _count_before(reserve_times, 60.0),
			"reserve_hits_120": _count_before(reserve_times, 120.0),
			"reserve_hits_150": _count_before(reserve_times, 150.0),
			"first_five_multiplier_t": float(multiplier_times[4]) if multiplier_times.size() >= 5 else -1.0,
			"reserve_award_total": reserve_award_total,
			"foregone_pending_total": foregone_total,
			"multiplier_hit_times": multiplier_times,
			"launch_hit_times": launch_times,
			"reserve_hit_times": reserve_times,
			"purchased_balls": purchased,
			"purchased_balls_moved": moved,
			"purchased_balls_unlocked_seen": unlocked,
		})
	return out


func _count_before(times: Array, limit: float) -> int:
	var count: int = 0
	for value in times:
		if float(value) <= limit:
			count += 1
	return count


func _balance_array(economy) -> Array:
	if economy == null:
		return [0, 0, 0, 0]
	return [economy.balance(0), economy.balance(1), economy.balance(2), economy.balance(3)]


func _counts_array(counts: Dictionary) -> Array:
	return [int(counts.get(0, 0)), int(counts.get(1, 0)), int(counts.get(2, 0)), int(counts.get(3, 0))]


func _delta_array(before: Dictionary, after: Dictionary) -> Array:
	var out: Array = []
	for faction_id in range(4):
		out.append(int(after.get(faction_id, 0)) - int(before.get(faction_id, 0)))
	return out


func _health_snapshot() -> Dictionary:
	var out: Dictionary = {0: 0, 1: 0, 2: 0, 3: 0}
	if _main == null or not is_instance_valid(_main) or _main.runtime == null:
		return out
	for faction_id in _main.runtime.turrets.keys():
		var turret = _main.runtime.turrets[faction_id]
		if turret == null or not is_instance_valid(turret):
			continue
		out[int(faction_id)] = int(out.get(int(faction_id), 0)) + maxi(0, int(turret.health))
	return out


func _live_counts() -> Array:
	var out: Array = [0, 0, 0, 0]
	if _main == null or not is_instance_valid(_main) or _main.runtime == null or _main.runtime.turret_roster == null:
		return out
	for faction_id in range(4):
		out[faction_id] = _main.runtime.turret_roster.live_ids(faction_id).size()
	return out


func _env_string(key: String, fallback: String) -> String:
	var value: String = OS.get_environment(key).strip_edges()
	return value if not value.is_empty() else fallback


func _env_int(key: String, fallback: int) -> int:
	var value: String = OS.get_environment(key).strip_edges()
	return int(value) if value.is_valid_int() else fallback


func _env_float(key: String, fallback: float) -> float:
	var value: String = OS.get_environment(key).strip_edges()
	return float(value) if value.is_valid_float() else fallback
