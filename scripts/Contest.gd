extends Node

var battle


func _physics_process(_delta: float) -> void:
	if is_instance_valid(battle) and battle.runtime.contest == self:
		battle._settle_contest()


# Only the six-seat command route uses these rules. The public capitals are
# opposite primary guns. Hidden loyalties never enter BattleSnapshot or offers.
const THRONE := "throne"
const CAPITALS := "capitals"
const HOLD := 30 * MatchClock.TICKS_PER_SECOND
const BURST := 6 * MatchClock.TICKS_PER_SECOND
const CYCLE := 20 * MatchClock.TICKS_PER_SECOND
const KEEP := Rect2i(28, 28, 16, 16)
const COURT := Rect2i(34, 34, 4, 4)

var mode: String
var patron := [0, -1, -1, 3, -1, -1]
var king := -1
var held := 0
var tiles := [0, 0, 0, 0, 0, 0]
var flank := -1
var called := -CYCLE
var settled := -1


# Seat number must not permanently determine who has the economic opening.
# Use an independent stream, even when the scenario also deals hidden roles.
static func personalities(match_seed: int) -> Array:
	var rng := RandomNumberGenerator.new()
	rng.seed = match_seed ^ 0x15516D7
	var pool := [0, 1, 2, 3, 0, 1]
	var out := []
	while not pool.is_empty():
		out.append(pool.pop_at(rng.randi_range(0, pool.size() - 1)))
	return out


func _init(config: Dictionary, state := {}) -> void:
	process_physics_priority = 100
	mode = config.scenario
	if mode == CAPITALS:
		var rng := RandomNumberGenerator.new()
		rng.seed = int(config.seed) ^ 0x36AC94DF
		var deck := [0, 0, 3, 3]
		for f in [1, 2, 4, 5]:
			patron[f] = deck.pop_at(rng.randi_range(0, deck.size() - 1))
	king = state.get("king", -1)
	held = state.get("held", 0)
	called = state.get("called", -CYCLE)
	flank = state.get("flank", -1)


func save() -> Dictionary:
	return {"king": king, "held": held, "called": called, "flank": flank}


static func valid(config: Dictionary, state, tick: int) -> bool:
	if not config.has("scenario"):
		return state == null
	if not state is Dictionary or tick < 0:
		return false
	for key in ["king", "held", "called", "flank"]:
		if not state.get(key) is int:
			return false
	if state.flank != -1 and (config.scenario != THRONE or state.called < 0 or state.flank < 0 or state.flank >= 6 \
			or posmod(state.flank - int(config.human_faction), 6) not in [1, 5]):
		return false
	return state.king >= -1 and state.king < 6 and state.held >= 0 and state.held <= mini(tick, HOLD) \
		and (state.king == -1) == (state.held == 0) and (config.scenario == THRONE or state.king == -1) \
		and (state.called == -CYCLE or (state.called >= 0 and state.called <= tick))


func role(f: int) -> String:
	if mode == THRONE:
		return "破门夺取中央 9 格，守住 30 秒"
	var home: int = patron[f]
	return ("你是首都" if home == f else "密令 · 保卫" + GameConfig.faction_name(home)) + "，击破" + GameConfig.faction_name(3 - home) + "主炮"


func reveal() -> String:
	var teams := [[], []]
	for f in 6:
		teams[0 if patron[f] == 0 else 1].append(GameConfig.faction_name(f))
	return "  对  ".join(["、".join(teams[0]), "、".join(teams[1])])


func conflicts(f: int, partner: int, foe: int) -> bool:
	return mode == CAPITALS and (foe == patron[f] or partner == 3 - patron[f])


func can_flank(main, f: int, target: int) -> bool:
	return mode == THRONE and posmod(target - f, 6) in [1, 5] and main._diplomacy_faction_alive(target) \
		and not main.runtime.diplomacy.are_allies(f, target)


func call_focus(main, target := -1) -> void:
	var f: int = main.runtime.human_faction
	if main.is_game_over or main.is_simulation_frozen() or main._restore_barrier_active \
			or not main._diplomacy_faction_alive(f) or not main._actor_allowed(f, int(FactionAIState.Controller.HUMAN)) \
			or main.match_tick - called < CYCLE:
		return
	if target != -1 and not can_flank(main, f, target):
		return
	flank = target
	called = main.match_tick


# Both humans and bots have the same short aiming window. No extra shots,
# damage or immunity. Existing joint volleys and explicit border orders win.
func aim(main) -> void:
	var rt = main.runtime
	var d = rt.diplomacy
	for f in 6:
		if d.orders.has(f) or not main._diplomacy_faction_alive(f):
			continue
		var gun = rt.turrets[f]
		if gun.is_destroyed:
			continue
		var age: int = main.match_tick - called
		var side := flank
		if rt.ai_state.is_ai(f):
			# Take a flank first. Stagger attacks; avoid a compulsory opening rush.
			age = main.match_tick - 720 - ((f * 487 + int(rt.formal_config.seed) % 600) % 1200)
			if age < 0:
				continue
			side = -1
			if mode == THRONE and king == -1 and (f + age / CYCLE) % 3 == 0:
				var neighbor := (f + 1) % 6
				if can_flank(main, f, neighbor):
					side = neighbor
			age %= CYCLE
		elif f != rt.human_faction:
			continue
		if age < 0 or age >= BURST:
			continue
		var point: Vector2
		if mode == CAPITALS:
			var enemy: int = 3 - patron[f]
			if d.are_allies(f, enemy) or rt.turrets[enemy].is_destroyed:
				continue
			point = rt.turrets[enemy].global_position
		elif side >= 0:
			if not can_flank(main, f, side):
				continue
			point = rt.turrets[side].global_position
		else:
			var field = rt.battlefield
			point = field.to_global(Vector2.ONE * field.grid_size * field.cell_size * 0.5)
		var angle: float = gun.global_position.angle_to_point(point)
		var spread := 0.045
		if side >= 0:
			spread = minf(spread, GameConfig.TURRET_HIT_RADIUS * 0.55 / maxf(1.0, gun.global_position.distance_to(point)))
		d.orders[f] = {"gun": gun.get_instance_id(), "angle": angle + spread * sin(TAU * age / 100.0),
			"weight": minf(1.0, age / 10.0), "sector": true, "focus": true}


func count_tiles(field) -> void:
	tiles.fill(0)
	for x in range(COURT.position.x, COURT.end.x):
		for y in range(COURT.position.y, COURT.end.y):
			var side: int = field.owner_at(Vector2i(x, y))
			if side >= 0 and side < 6:
				tiles[side] += 1


func advance(live: Array) -> void:
	# Majority captures. Losing all but three squares breaks the defence;
	# a rival majority can also seize the crown immediately.
	var next := king
	if king >= 0 and (king not in live or tiles[king] < 4):
		next = -1
	for f in live:
		if tiles[f] >= 9:
			next = f
	if king != next:
		held = 0
		king = next
	if king >= 0:
		held = mini(HOLD, held + 1)


func verdict(rt) -> Dictionary:
	if mode == CAPITALS:
		var east: bool = rt.turrets[0].is_destroyed
		var west: bool = rt.turrets[3].is_destroyed
		if not east and not west:
			return {"ended": false}
		return {"ended": true, "draw": east and west, "winner": -1 if east and west else (3 if east else 0),
			"sub_text": "双都同陷" if east and west else "敌都陷落"}
	if held == HOLD:
		return {"ended": true, "draw": false, "winner": king, "sub_text": "守住王座 30 秒"}
	return WinConditionEvaluator.evaluate_basic_alive_factions(rt.turret_roster.live_factions())
