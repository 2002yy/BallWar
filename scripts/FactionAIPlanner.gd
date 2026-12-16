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

const PROFILE_VERSION: int = 2
const PROFILE_LEGACY: int = 1
const DECISION_INTERVAL_TICKS: int = 60
const MIN_GOAL_HOLD_TICKS: int = 300
const SWITCH_THRESHOLD: float = 1.15
const FAILURE_BACKOFF_TICKS: int = 600
const BLAST_RECOVERY_TICKS: int = 1800
const MAX_CONTROL_BALLS: int = 8
const BALL_DECAY: float = 0.13
const BALANCE_CAPACITY: int = 400
const BUILD_COST: int = 50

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


static func weights_for(personality: int, profile: int = PROFILE_VERSION) -> Dictionary:
	var out: Dictionary = (_WEIGHTS.get(personality, _WEIGHTS[int(FactionAIState.Personality.ASSAULT)]) as Dictionary).duplicate()
	if profile >= 2 and _PROFILE_2_OVERRIDES.has(personality):
		var overrides: Dictionary = _PROFILE_2_OVERRIDES[personality]
		for goal in overrides.keys():
			out[goal] = overrides[goal]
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
	var ally: int = int(snapshot.faction(faction).get("ally_id", -1))
	for other in range(snapshot.faction_count()):
		if other == faction or other == ally:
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
			value = clampf(0.5 + 0.7 * (1.0 - health_ratio) + (0.25 if live_turrets == 1 else 0.0), 0.3, 1.5)
			factor = 0.75 + 0.25 * clampf(float(materials) / float(BUILD_COST), 0.0, 1.0)
		int(FactionAIState.Goal.UPGRADE_TURRET):
			# F2-C1 investment intent: only in the new fire economy and only after
			# the auxiliary is built (building keeps priority; no materials are
			# spent on upgrades while saving up for a build). Affordability alone
			# never drives the goal: inventory pressure or hot production does.
			if not bool(data.get("fire_mode", false)):
				return {"ok": false, "score": 0.0, "value": 0.0, "factor": 0.0, "reason": "no_fire_mode"}
			if aux_id == 0:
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
			var ball_ratio: float = float(balls) / float(maxi(1, max_balls))
			var production_hot: float = clampf((ball_ratio - 0.5) * 2.0, 0.0, 1.0)
			var load: float = maxf(production_hot, inv_ratio)
			var turret_bonus: float = 0.15 if live_turrets >= 2 else 0.0
			value = clampf(0.4 + 0.6 * load + turret_bonus + 0.35 * pressure, 0.25, 1.6)
			factor = 0.75 + 0.25 * clampf(float(materials) / float(upgrade_cost), 0.0, 1.0)
			reason = "lvl=%d mats=%d/%d inv=%d" % [min_level, materials, upgrade_cost, fire_inv]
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

	var chosen_score: float = float(scores.get(chosen, {}).get("score", 0.0))
	var reason: String = "%s %.3f best=%s %.3f hold=%d" % [
		goal_name(chosen), chosen_score, goal_name(best_goal), best_score, hold_elapsed,
	]
	return {
		"faction_id": faction,
		"goal": chosen,
		"score": chosen_score,
		"best_goal": best_goal,
		"best_score": best_score,
		"current_goal": current_goal,
		"switched": switched,
		"emergency": emergency_used,
		"reason": reason,
		"scores": scores,
		"evaluations": evaluations,
	}
