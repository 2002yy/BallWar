extends RefCounted
class_name FactionAIPlanner

# G5-A2: one shared utility planner for all factions.
#
# The planner is pure: it reads a BattleSnapshot plus the persisted AI state and
# returns a goal. It never touches the world, RNG or engine time. Personality
# only changes weights; nothing here grants extra resources, health or damage.
#
# Score = W (personality) * V (situation) * F (reachability / cost).
# Reachable but unaffordable goals keep a nonzero score because "accumulate and
# wait" is a valid stage of that goal. Permanently impossible goals score 0.

const PROFILE_LEGACY: int = 1
const PROFILE_M16A: int = 2
const PROFILE_VERSION: int = 3
const DECISION_INTERVAL_TICKS: int = 60
const MIN_GOAL_HOLD_TICKS: int = 300
const SWITCH_THRESHOLD: float = 1.15
const FAILURE_BACKOFF_TICKS: int = 600
const BLAST_RECOVERY_TICKS: int = 1800
const MAX_CONTROL_BALLS: int = 8
const BALL_DECAY: float = 0.13
const BALANCE_CAPACITY: int = 400
const BUILD_COST: int = 50
# Profile 3 flood value heuristic (lightweight, no trajectory prediction).
const FLOOD_NORMAL_INVENTORY_RATIO: float = 0.50
const FLOOD_HIGH_INVENTORY_RATIO: float = 0.65
const FLOOD_OVERFLOW_INVENTORY_RATIO: float = 0.90
const FLOOD_THREATENED_INVENTORY_RATIO: float = 0.125
const FLOOD_SEVERE_INVENTORY_RATIO: float = 0.0625
const FLOOD_MIN_PLANNED_AMOUNT: int = 32
const FLOOD_NORMAL_DIRECTION_MIN: float = 0.30
const FLOOD_HIGH_DIRECTION_MIN: float = 0.15

const _WEIGHTS: Dictionary = {
	int(FactionAIState.Personality.ASSAULT): {
		int(FactionAIState.Goal.PRODUCE): 1.5,
		int(FactionAIState.Goal.INVEST_BALL): 0.9,
		int(FactionAIState.Goal.USE_BLAST): 0.8,
		int(FactionAIState.Goal.BUILD_AUXILIARY): 0.8,
		int(FactionAIState.Goal.UPGRADE_TURRET): 1.0,
	},
	int(FactionAIState.Personality.ECONOMY): {
		int(FactionAIState.Goal.PRODUCE): 0.9,
		int(FactionAIState.Goal.INVEST_BALL): 1.6,
		int(FactionAIState.Goal.USE_BLAST): 0.8,
		int(FactionAIState.Goal.BUILD_AUXILIARY): 0.8,
		int(FactionAIState.Goal.UPGRADE_TURRET): 0.9,
	},
	int(FactionAIState.Personality.BLAST): {
		int(FactionAIState.Goal.PRODUCE): 0.9,
		int(FactionAIState.Goal.INVEST_BALL): 0.8,
		int(FactionAIState.Goal.USE_BLAST): 1.7,
		int(FactionAIState.Goal.BUILD_AUXILIARY): 0.8,
		int(FactionAIState.Goal.UPGRADE_TURRET): 0.8,
	},
	int(FactionAIState.Personality.DEFENSE): {
		int(FactionAIState.Goal.PRODUCE): 1.0,
		int(FactionAIState.Goal.INVEST_BALL): 0.8,
		int(FactionAIState.Goal.USE_BLAST): 0.9,
		int(FactionAIState.Goal.BUILD_AUXILIARY): 1.7,
		int(FactionAIState.Goal.UPGRADE_TURRET): 1.0,
	},
}

const _GOAL_ORDER: Array[int] = [
	int(FactionAIState.Goal.PRODUCE),
	int(FactionAIState.Goal.INVEST_BALL),
	int(FactionAIState.Goal.USE_BLAST),
	int(FactionAIState.Goal.BUILD_AUXILIARY),
	int(FactionAIState.Goal.UPGRADE_TURRET),
]

# Profile 2 changes exactly one weight: defense values early military redundancy
# enough to build before it is already losing. No other personality, price,
# pressure formula or game rule changes.
const _PROFILE_2_OVERRIDES: Dictionary = {
	int(FactionAIState.Personality.DEFENSE): {
		int(FactionAIState.Goal.BUILD_AUXILIARY): 2.5,
	},
}

# Profile 3 (M1-6B) keeps every personality distinct, but no personality may
# structurally ignore basic survival building or the upgrade path. DEFENSE
# keeps its 2.5 build weight from profile 2.
const _PROFILE_3_OVERRIDES: Dictionary = {
	int(FactionAIState.Personality.ASSAULT): {
		int(FactionAIState.Goal.BUILD_AUXILIARY): 1.45,
		int(FactionAIState.Goal.UPGRADE_TURRET): 1.25,
	},
	int(FactionAIState.Personality.ECONOMY): {
		int(FactionAIState.Goal.BUILD_AUXILIARY): 1.25,
		int(FactionAIState.Goal.UPGRADE_TURRET): 1.15,
	},
	int(FactionAIState.Personality.BLAST): {
		int(FactionAIState.Goal.BUILD_AUXILIARY): 1.30,
		int(FactionAIState.Goal.UPGRADE_TURRET): 1.10,
	},
	int(FactionAIState.Personality.DEFENSE): {
		int(FactionAIState.Goal.UPGRADE_TURRET): 1.15,
	},
}


static func weights_for(personality: int, profile: int = PROFILE_VERSION) -> Dictionary:
	var out: Dictionary = (_WEIGHTS.get(personality, _WEIGHTS[int(FactionAIState.Personality.ASSAULT)]) as Dictionary).duplicate()
	if profile >= 2 and _PROFILE_2_OVERRIDES.has(personality):
		var overrides: Dictionary = _PROFILE_2_OVERRIDES[personality]
		for goal in overrides.keys():
			out[goal] = overrides[goal]
	if profile >= 3 and _PROFILE_3_OVERRIDES.has(personality):
		var overrides3: Dictionary = _PROFILE_3_OVERRIDES[personality]
		for goal in overrides3.keys():
			out[goal] = overrides3[goal]
	return out


static func goal_name(goal: int) -> String:
	match goal:
		int(FactionAIState.Goal.PRODUCE):
			return "PRODUCE"
		int(FactionAIState.Goal.INVEST_BALL):
			return "INVEST_BALL"
		int(FactionAIState.Goal.USE_BLAST):
			return "USE_BLAST"
		int(FactionAIState.Goal.BUILD_AUXILIARY):
			return "BUILD_AUXILIARY"
		int(FactionAIState.Goal.UPGRADE_TURRET):
			return "UPGRADE_TURRET"
	return "UNKNOWN"


# Situation pressure: how much territory was lost in the observed window. When
# the window is unknown (young match or legacy restore) use a neutral value
# instead of pretending "no data" means "no threat".
static func _pressure(snapshot: BattleSnapshot, faction: int) -> float:
	var data: Dictionary = snapshot.faction(faction)
	if not bool(data.get("territory_delta_ok", false)):
		return 0.25
	var delta: int = int(data.get("territory_delta", 0))
	return clampf(float(-delta) / 80.0, 0.0, 1.0)


static func _health_ratio(data: Dictionary) -> float:
	var maximum: int = int(data.get("health_max_total", 0))
	if maximum <= 0:
		return 0.0
	return clampf(float(data.get("health_total", 0)) / float(maximum), 0.0, 1.0)


# Ball value decays with every ball already owned. This is the visible, rule-
# neutral brake on repeated investment; the player can still buy up to 8.
static func _ball_value(balls: int) -> float:
	return clampf(1.0 - BALL_DECAY * float(balls), 0.15, 1.0)


static func _enemy_territory_max(snapshot: BattleSnapshot, faction: int) -> int:
	var best: int = 0
	var data := snapshot.faction(faction)
	var allies: Array = data.get("allies", [data.get("ally_id", -1)])
	for other in range(snapshot.faction_count()):
		if other == faction or other in allies:
			continue
		best = maxi(best, int(snapshot.faction(other).get("territory_cells", 0)))
	return best


static func score_goal(
	snapshot: BattleSnapshot,
	state: FactionAIState,
	faction: int,
	goal: int,
	current_tick: int
) -> Dictionary:
	var data: Dictionary = snapshot.faction(faction)
	var alive: bool = bool(data.get("alive", false))
	if not alive:
		return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "eliminated"}
	if snapshot.history_points == 0:
		return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "no_history"}

	var personality: int = int(state.personality[faction])
	var profile: int = int(state.profile_version)
	var weight: float = float(weights_for(personality, profile).get(goal, 1.0))
	var pressure: float = _pressure(snapshot, faction)
	var health_ratio: float = _health_ratio(data)
	var balls: int = int(data.get("control_balls", 0))
	var max_balls: int = int(data.get("max_control_balls", MAX_CONTROL_BALLS))
	var reserve: int = int(data.get("reserve", 0))
	var materials: int = int(data.get("materials", 0))
	var add_price: int = int(data.get("add_ball_price", 0))
	var blast_price: int = int(data.get("lucky_blast_price", 0))
	var aux_id: int = int(data.get("aux_id", 0))
	var live_turrets: int = int(data.get("live_turrets", 0))

	var value: float = 0.0
	var factor: float = 1.0
	var reason: String = ""

	match goal:
		int(FactionAIState.Goal.PRODUCE):
			value = 1.0 + 0.8 * pressure
		int(FactionAIState.Goal.INVEST_BALL):
			if balls >= max_balls:
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "balls_full"}
			if add_price <= 0 or add_price > BALANCE_CAPACITY:
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "price_invalid"}
			if int(data.get("mode", -1)) != int(DevelopmentState.Mode.RESERVE) \
				and state.failure_blocks(faction, int(FactionAIState.Action.SWITCH_RESERVE), current_tick):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "switch_backoff"}
			if state.failure_blocks(faction, int(FactionAIState.Action.BUY_BALL), current_tick):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "retry_backoff"}
			value = _ball_value(balls) * clampf(1.0 - 0.5 * pressure, 0.1, 1.0)
			factor = 0.75 + 0.25 * clampf(float(reserve) / float(add_price), 0.0, 1.0)
			reason = "balls=%d" % balls
		int(FactionAIState.Goal.USE_BLAST):
			if profile >= 2 and state.blast_recovery_active(faction, current_tick):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "blast_recovery"}
			if blast_price <= 0 or blast_price > BALANCE_CAPACITY:
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "price_invalid"}
			if int(data.get("mode", -1)) != int(DevelopmentState.Mode.RESERVE) \
				and state.failure_blocks(faction, int(FactionAIState.Action.SWITCH_RESERVE), current_tick):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "switch_backoff"}
			if state.failure_blocks(faction, int(FactionAIState.Action.BUY_BLAST), current_tick):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "retry_backoff"}
			if _enemy_territory_max(snapshot, faction) <= 0:
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "no_target"}
			var enemy_max: int = _enemy_territory_max(snapshot, faction)
			var own: int = int(data.get("territory_cells", 0))
			var lead: float = clampf(float(enemy_max - own) / float(maxi(1, snapshot.total_cells) / 10), 0.0, 1.0)
			value = clampf(0.55 + 0.55 * lead + 0.35 * pressure, 0.2, 1.6)
			factor = 0.75 + 0.25 * clampf(float(reserve) / float(blast_price), 0.0, 1.0)
		int(FactionAIState.Goal.BUILD_AUXILIARY):
			if aux_id != 0:
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "already_built"}
			if int(data.get("mode", -1)) != int(DevelopmentState.Mode.CONSTRUCTION) \
				and state.failure_blocks(faction, int(FactionAIState.Action.SWITCH_CONSTRUCTION), current_tick):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "switch_backoff"}
			if state.failure_blocks(faction, int(FactionAIState.Action.BUILD_AUXILIARY), current_tick):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "retry_backoff"}
			if profile >= 3:
				# Survival value: a lone turret is one hit from elimination, so
				# a second entity matters under damage, territory pressure, or
				# when protecting a territorial lead. No free resources or
				# special map rule is involved; the price and site rules stay
				# unchanged.
				var own_share: float = float(int(data.get("territory_cells", 0))) / float(maxi(1, snapshot.total_cells))
				var average_share: float = 1.0 / float(maxi(1, snapshot.faction_count()))
				var leading: bool = own_share > average_share * 1.15
				var delta_ok: bool = bool(data.get("territory_delta_ok", false))
				var losing_ground: bool = delta_ok and int(data.get("territory_delta", 0)) <= -20
				var lone_damaged: bool = live_turrets == 1 and (
					health_ratio < 0.72 or pressure >= 0.30 or losing_ground
					or bool(data.get("chamber_damaged", false))
				)
				value = 0.45 + 0.7 * (1.0 - health_ratio)
				if live_turrets == 1:
					value += 0.30
				if lone_damaged:
					value += 0.45
				if live_turrets == 1 and leading:
					value += 0.25
				value += 0.30 * pressure
				value = clampf(value, 0.3, 1.85)
			else:
				value = clampf(0.5 + 0.7 * (1.0 - health_ratio) + (0.25 if live_turrets == 1 else 0.0), 0.3, 1.5)
			factor = 0.75 + 0.25 * clampf(float(materials) / float(BUILD_COST), 0.0, 1.0)
		int(FactionAIState.Goal.UPGRADE_TURRET):
			# F2-C1 / M1-6B: any live, non-maxed turret can be upgraded. Profile 1
			# and 2 keep the historical auxiliary prerequisite for old saves; new
			# profile 3 evaluates actual throughput/inventory pressure instead.
			if not bool(data.get("fire_mode", false)):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "no_fire_mode"}
			if profile < 3 and aux_id == 0:
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "need_auxiliary"}
			var min_level: int = int(data.get("upgrade_level_min", -1))
			if min_level < 0 or min_level >= GameConfig.TURRET_UPGRADE_MAX_LEVEL:
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "maxed"}
			var upgrade_cost: int = int(data.get("upgrade_cost", 0))
			if upgrade_cost <= 0:
				upgrade_cost = GameConfig.get_turret_upgrade_cost(min_level)
			if upgrade_cost <= 0:
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "maxed"}
			if state.failure_blocks(faction, int(FactionAIState.Action.UPGRADE_TURRET), current_tick):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "retry_backoff"}
			if int(data.get("mode", -1)) != int(DevelopmentState.Mode.CONSTRUCTION) \
				and state.failure_blocks(faction, int(FactionAIState.Action.SWITCH_CONSTRUCTION), current_tick):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "switch_backoff"}
			var fire_inv: int = maxi(0, int(data.get("fire_inventory", 0)))
			var inv_ratio: float = clampf(float(fire_inv) / float(maxi(1, GameConfig.get_faction_fire_inventory_cap())), 0.0, 1.0)
			var recent_saturation: float = 0.0
			if profile >= 3:
				# Bottleneck from recent actual firing (logical fire per second)
				# compared with the base single-turret cadence per live turret.
				# A faction producing almost nothing never upgrades merely
				# because it can afford the material cost.
				if bool(data.get("shots_delta_ok", false)):
					var recent_rate: float = float(int(data.get("shots_delta", 0))) / 30.0
					var base_capacity: float = 30.0 * float(maxi(1, live_turrets))
					recent_saturation = clampf((recent_rate / base_capacity - 0.5) / 0.5, 0.0, 1.0)
				var buffer_pressure: float = clampf((inv_ratio - 0.25) / 0.50, 0.0, 1.0)
				var load: float = maxf(recent_saturation, buffer_pressure)
				var turret_bonus: float = 0.12 if live_turrets >= 2 else 0.0
				value = clampf(0.22 + 1.0 * load + turret_bonus + 0.20 * pressure, 0.20, 1.65)
				reason = "lvl=%d mats=%d/%d inv=%d recent=%.2f load=%.2f" % [min_level, materials, upgrade_cost, fire_inv, recent_saturation, load]
			else:
				var ball_ratio: float = float(balls) / float(maxi(1, max_balls))
				var production_hot: float = clampf((ball_ratio - 0.5) * 2.0, 0.0, 1.0)
				var load_old: float = maxf(production_hot, inv_ratio)
				var turret_bonus_old: float = 0.15 if live_turrets >= 2 else 0.0
				value = clampf(0.4 + 0.6 * load_old + turret_bonus_old + 0.35 * pressure, 0.25, 1.6)
				reason = "lvl=%d mats=%d/%d inv=%d" % [min_level, materials, upgrade_cost, fire_inv]
			factor = 0.75 + 0.25 * clampf(float(materials) / float(upgrade_cost), 0.0, 1.0)
		_:
			return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "unknown_goal"}

	return {
		"ok": true,
		"score": weight * value * factor,
		"value": value,
		"factor": factor,
		"reason": reason,
	}


static func _emergency(current_goal: int, snapshot: BattleSnapshot, faction: int) -> bool:
	if current_goal == int(FactionAIState.Goal.PRODUCE):
		return false
	var data: Dictionary = snapshot.faction(faction)
	if bool(data.get("chamber_damaged", false)):
		return true
	if _health_ratio(data) < 0.35:
		return true
	if bool(data.get("territory_delta_ok", false)) and int(data.get("territory_delta", 0)) <= -60:
		return true
	return false


# Profile 3 basic survival need: a lone turret without an auxiliary should not
# ignore building when damaged, losing ground, chamber-damaged, or under
# sustained territory pressure. The regular BACKOFF and GOAL hold/priority rules
# still govern execution; this only lets BUILD compete even when PRODUCE's
# pressure-weighted utility is numerically higher for an aggressive personality.
static func _single_turret_survival_needed(snapshot: BattleSnapshot, faction: int) -> bool:
	var data: Dictionary = snapshot.faction(faction)
	if not bool(data.get("alive", false)):
		return false
	if int(data.get("aux_id", 0)) != 0 or int(data.get("live_turrets", 0)) != 1:
		return false
	if _health_ratio(data) < 0.72:
		return true
	if _pressure(snapshot, faction) >= 0.30:
		return true
	if bool(data.get("chamber_damaged", false)):
		return true
	if bool(data.get("territory_delta_ok", false)) and int(data.get("territory_delta", 0)) <= -20:
		return true
	return false


# Profile 3 lightweight Fire Flood value decision. Pure and snapshot-driven;
# `direction_value` is a coarse 0..1 estimate of non-allied territory in the
# current flood fan, computed cheaply by Main from the live board. No
# trajectory prediction or new planning framework is used.
static func flood_decision(
	snapshot: BattleSnapshot,
	faction: int,
	planned_amount: int,
	fire_inventory: int,
	inventory_cap: int,
	direction_value: float
) -> Dictionary:
	if snapshot == null or faction < 0 or faction >= snapshot.faction_count():
		return {"ok": false, "reason": "invalid", "planned_amount": planned_amount, "direction_value": direction_value}
	var data: Dictionary = snapshot.faction(faction)
	if not bool(data.get("alive", false)):
		return {"ok": false, "reason": "eliminated", "planned_amount": planned_amount, "direction_value": direction_value}
	if snapshot.history_points == 0:
		return {"ok": false, "reason": "no_history", "planned_amount": planned_amount, "direction_value": direction_value}
	if planned_amount < FLOOD_MIN_PLANNED_AMOUNT:
		return {"ok": false, "reason": "too_small", "planned_amount": planned_amount, "direction_value": direction_value}
	var cap: int = maxi(1, inventory_cap)
	var ratio: float = clampf(float(fire_inventory) / float(cap), 0.0, 1.0)
	var dir_value: float = clampf(direction_value, 0.0, 1.0)
	var health_ratio: float = _health_ratio(data)
	var pressure: float = _pressure(snapshot, faction)
	var delta_ok: bool = bool(data.get("territory_delta_ok", false))
	var losing_ground: bool = delta_ok and int(data.get("territory_delta", 0)) <= -25
	var chamber_damaged: bool = bool(data.get("chamber_damaged", false))
	var severe: bool = health_ratio < 0.35 or chamber_damaged
	var threatened: bool = health_ratio < 0.65 or pressure >= 0.35 or losing_ground or chamber_damaged
	# Never dump a large fan purely into allied/own/empty space. If the fan has
	# no non-allied value, wait for a better orientation; overflow protection
	# below still fires as soon as the fan has at least some usable value.
	if dir_value <= 0.0:
		return {
			"ok": false, "reason": "no_target", "ratio": ratio, "direction_value": dir_value,
			"planned_amount": planned_amount, "pressure": pressure, "health_ratio": health_ratio,
		}
	if severe and ratio >= FLOOD_SEVERE_INVENTORY_RATIO:
		return {
			"ok": true, "reason": "emergency_severe", "ratio": ratio, "direction_value": dir_value,
			"planned_amount": planned_amount, "pressure": pressure, "health_ratio": health_ratio,
		}
	if threatened and ratio >= FLOOD_THREATENED_INVENTORY_RATIO:
		return {
			"ok": true, "reason": "emergency_threatened", "ratio": ratio, "direction_value": dir_value,
			"planned_amount": planned_amount, "pressure": pressure, "health_ratio": health_ratio,
		}
	if ratio >= FLOOD_OVERFLOW_INVENTORY_RATIO:
		return {
			"ok": true, "reason": "overflow_guard", "ratio": ratio, "direction_value": dir_value,
			"planned_amount": planned_amount, "pressure": pressure, "health_ratio": health_ratio,
		}
	if ratio >= FLOOD_NORMAL_INVENTORY_RATIO and dir_value >= FLOOD_NORMAL_DIRECTION_MIN:
		return {
			"ok": true, "reason": "normal_value", "ratio": ratio, "direction_value": dir_value,
			"planned_amount": planned_amount, "pressure": pressure, "health_ratio": health_ratio,
		}
	if ratio >= FLOOD_HIGH_INVENTORY_RATIO and dir_value >= FLOOD_HIGH_DIRECTION_MIN:
		return {
			"ok": true, "reason": "stockpile_value", "ratio": ratio, "direction_value": dir_value,
			"planned_amount": planned_amount, "pressure": pressure, "health_ratio": health_ratio,
		}
	return {
		"ok": false, "reason": "wait", "ratio": ratio, "direction_value": dir_value,
		"planned_amount": planned_amount, "pressure": pressure, "health_ratio": health_ratio,
	}


static func decide(
	snapshot: BattleSnapshot,
	state: FactionAIState,
	faction: int,
	current_tick: int
) -> Dictionary:
	var data: Dictionary = snapshot.faction(faction)
	if not bool(data.get("alive", false)):
		return {
			"faction_id": faction,
			"goal": int(FactionAIState.Goal.PRODUCE),
			"score": 0.0,
			"best_goal": int(FactionAIState.Goal.PRODUCE),
			"best_score": 0.0,
			"current_goal": int(state.goal[faction]),
			"switched": false,
			"reason": "eliminated",
			"scores": {},
			"evaluations": {},
		}

	var scores: Dictionary = {}
	var evaluations: Dictionary = {}
	var best_goal: int = int(FactionAIState.Goal.PRODUCE)
	var best_score: float = -1.0
	for goal in _GOAL_ORDER:
		var entry: Dictionary = score_goal(snapshot, state, faction, goal, current_tick)
		evaluations[goal] = entry
		if not bool(entry.get("ok", false)):
			continue
		scores[goal] = entry
		if float(entry.get("score", 0.0)) > best_score:
			best_score = float(entry.get("score", 0.0))
			best_goal = goal

	if scores.is_empty():
		return {
			"faction_id": faction,
			"goal": int(FactionAIState.Goal.PRODUCE),
			"score": 0.0,
			"best_goal": int(FactionAIState.Goal.PRODUCE),
			"best_score": 0.0,
			"current_goal": int(state.goal[faction]),
			"switched": false,
			"reason": "no_reachable_goal",
			"scores": scores,
			"evaluations": evaluations,
		}

	var current_goal: int = int(state.goal[faction])
	var hold_elapsed: int = current_tick - int(state.goal_started_tick[faction])
	var last_decision: int = int(state.last_decision_tick[faction])
	# A goal that was never chosen by a decision (default PRODUCE, or set by a
	# controller switch) must not be protected by the 5-second hold; otherwise
	# every AI would be stuck on production for its first five seconds.
	var had_decision: bool = last_decision >= 0 and last_decision >= int(state.goal_started_tick[faction])
	var chosen: int = current_goal
	var switched: bool = false
	var emergency_used: bool = false
	if not scores.has(current_goal):
		chosen = best_goal
		switched = chosen != current_goal
	elif not had_decision:
		if best_goal != current_goal:
			chosen = best_goal
			switched = true
	else:
		var current_score: float = float(scores[current_goal].get("score", 0.0))
		var emergency: bool = _emergency(current_goal, snapshot, faction)
		if emergency:
			# Stop accumulating and fall back to a defensive goal immediately,
			# even if the utility model still ranks the current investment high.
			chosen = best_goal if best_goal == int(FactionAIState.Goal.BUILD_AUXILIARY) else int(FactionAIState.Goal.PRODUCE)
			switched = chosen != current_goal
			emergency_used = true
		elif best_goal != current_goal:
			var allowed: bool = hold_elapsed >= MIN_GOAL_HOLD_TICKS \
				and best_score > current_score * SWITCH_THRESHOLD
			if allowed:
				chosen = best_goal
				switched = true

	# Profile 3 emergency-entry hysteresis: if an investment goal was just
	# aborted by emergency pressure back to PRODUCE, do not re-enter that
	# investment while the emergency condition persists (prevents 5-second
	# RESERVE/PRODUCTION or CONSTRUCTION/PRODUCTION bouncing). Building a
	# missing auxiliary remains allowed as an emergency survival response.
	var emergency_entry_blocked: bool = false
	if int(state.profile_version) >= 3 and current_goal == int(FactionAIState.Goal.PRODUCE) \
		and chosen != current_goal and chosen != int(FactionAIState.Goal.BUILD_AUXILIARY) \
		and _emergency(chosen, snapshot, faction):
		chosen = current_goal
		switched = false
		emergency_entry_blocked = true

	# Profile 3 commitment: once the AI has actually entered an accumulation
	# mode for a reachable goal, do not bounce back to PRODUCE on a short-term
	# utility fluctuation; finish building/upgrading or keep accumulating toward
	# the purchase unless emergency/failure/unreachable/backoff says otherwise.
	var commitment_hold: bool = false
	if int(state.profile_version) >= 3 and not emergency_used and scores.has(current_goal) \
		and chosen != current_goal and chosen == int(FactionAIState.Goal.PRODUCE):
		var mode_now: int = int(data.get("mode", -1))
		# INVEST_BALL intentionally re-evaluates after every purchase (ball value
		# decays), so only USE_BLAST and the two CONSTRUCTION goals hold their
		# in-progress mode; a completed blast enters recovery and releases it.
		var reserve_goal: bool = current_goal == int(FactionAIState.Goal.USE_BLAST) \
			and mode_now == int(DevelopmentState.Mode.RESERVE)
		var construction_goal: bool = current_goal in [int(FactionAIState.Goal.BUILD_AUXILIARY), int(FactionAIState.Goal.UPGRADE_TURRET)] \
			and mode_now == int(DevelopmentState.Mode.CONSTRUCTION)
		if reserve_goal or construction_goal:
			chosen = current_goal
			switched = false
			commitment_hold = true

	var survival_override: bool = false
	if int(state.profile_version) >= 3 \
		and chosen != int(FactionAIState.Goal.BUILD_AUXILIARY) \
		and scores.has(int(FactionAIState.Goal.BUILD_AUXILIARY)) \
		and _single_turret_survival_needed(snapshot, faction):
		chosen = int(FactionAIState.Goal.BUILD_AUXILIARY)
		switched = chosen != current_goal
		survival_override = true
		commitment_hold = false
		best_goal = chosen
		best_score = float(scores[chosen].get("score", 0.0))

	var chosen_score: float = float(scores.get(chosen, {}).get("score", 0.0))
	var reason: String = "%s %.3f best=%s %.3f hold=%d" % [
		goal_name(chosen), chosen_score, goal_name(best_goal), best_score, hold_elapsed,
	]
	if emergency_entry_blocked:
		reason += " emergency_entry_blocked"
	if commitment_hold:
		reason += " commitment=accumulation"
	if survival_override:
		reason += " survival=single_turret_build"
	return {
		"faction_id": faction,
		"goal": chosen,
		"score": chosen_score,
		"best_goal": best_goal,
		"best_score": best_score,
		"current_goal": current_goal,
		"switched": switched,
		"emergency": emergency_used,
		"survival_override": survival_override,
		"reason": reason,
		"scores": scores,
		"evaluations": evaluations,
	}
