extends "res://scripts/Contest.gd"

const Envoys = preload("res://scripts/CourtDiplomacy.gd")
const Offers = preload("res://scripts/CourtOffers.gd")
const Volley = preload("res://scripts/CourtVolley.gd")
const Siege = preload("res://scripts/CourtSiege.gd")
var siege := Siege.new()
var volley := Volley.new()
var offers
const Build = preload("res://scripts/CourtBuild.gd")
const Evolution = preload("res://scripts/CourtEvolution.gd")
var evolution: Evolution
const Cards = preload("res://scripts/CourtCards.gd")
var card := -1
var spent := false
var windows := [0, 0, 0]
var gained := 0
var lure_at := -1
var responder := -1
var _receipt := []
var trained := false
var style := 0
var phase := [0, 0, 0, 0, 0, 0, 0]
var gate_extra := 0
var _mastery_checked := false
const MODE := "court"
const LORD := "君主"
const GUARD := "禁卫"
const REBEL := "叛军"
const CLAIMANT := "野心家"
const GATES := ["甲门", "乙门", "丙门"]
const FIRST_GATE := 7
const DURATION := 10 * MatchClock.TICKS_PER_SECOND
const RESET := 16 * MatchClock.TICKS_PER_SECOND
const RUSH := 4 * MatchClock.TICKS_PER_SECOND
var rush := {}
const INTRO := 0
const STANDARD := 1
const STRATEGIC := 2
var ai_level := STANDARD

var diplomacy
var roles := [LORD]
var owners := [-1, -1, -1]
var progress := [[], [], []]
var targets := [-1, -1, -1, -1, -1, -1, -1]
var times := [-RESET, -RESET, -RESET, -RESET, -RESET, -RESET, -RESET]
var sieges := [0, 0, 0, 0, 0, 0, 0]


func _init(config: Dictionary, state := {}) -> void:
	super(config, state)
	rush = state.get("rush", {}).duplicate()
	ai_level = config.get("court_ai", STANDARD)
	offers = Offers.new(state.get("offers", {}))
	volley.launch = state.get("rally", -1)
	siege.state = state.get("siege", {}).duplicate(true)
	if not siege.state.is_empty():
		volley.signature = siege.state.stamp
		volley.paired = siege.state.paired
	trained = config.has("training")
	if trained:
		var route := Build.active(config.training)
		if route >= 0:
			evolution = Evolution.new(route, state.get("evolution", {}))
		card = config.get("stratagem", -1)
		spent = state.get("spent", false)
		if card == Cards.COUNTER:
			windows = state.get("windows", windows).duplicate()
			gained = state.get("gained", 0)
		elif card == Cards.LURE:
			lure_at = state.get("lure_at", -1)
			responder = state.get("responder", -1)
		style = state.get("style", config.training.style)
		phase = state.get("phase", phase).duplicate()
		gate_extra = (Build.rank(config, Build.SKIRMISH) + Build.bonus(config, Build.SKIRMISH)) * MatchClock.TICKS_PER_SECOND
	diplomacy = Envoys.new(state.get("envoys", {}))
	siege.feedback.connect(_siege_feedback)
	siege.keep_landed.connect(_keep_landed)
	var rng := RandomNumberGenerator.new()
	rng.seed = int(config.seed) ^ 0x723AF181
	var deck := [GUARD, GUARD, REBEL, REBEL, REBEL, CLAIMANT]
	while not deck.is_empty():
		roles.append(deck.pop_at(rng.randi_range(0, deck.size() - 1)))
	if not state.is_empty():
		targets = state.targets.duplicate()
		times = state.times.duplicate()
		sieges = state.sieges.duplicate()


func _siege_feedback(kind: StringName, side: int, wall: int) -> void:
	if kind != &"breach" or siege.state.get("gap") != wall:
		return
	var p: Dictionary = diplomacy.pact
	if p.get("foe") == 0 and p.status == Envoys.AGREED and p.at == siege.state.stamp and p.partner == siege.ally:
		diplomacy.breach = ("我方" if side == siege.me else GameConfig.faction_name(side)) + "破墙"


# A tracked pursuit shell can land after the gun's focus ends. It still
# fulfils this specific pact, but is not evidence for a new public pledge.
func _keep_landed(side: int, tick: int) -> void:
	var p: Dictionary = diplomacy.pact
	if p.get("foe") != siege.objective or p.status != Envoys.AGREED or diplomacy.remaining(tick) == 0:
		return
	if p.at != siege.state.stamp or p.partner != siege.ally:
		return
	# During focus, Turret.projectile_landed has already credited this impact.
	if not _attacking(side, p.foe, tick):
		diplomacy.record_loss(siege.me, side, tick, siege.core_loss)
	diplomacy.credit(siege.me, side)
	volley.confirm_hits(p, tick)


func save() -> Dictionary:
	var data := _with_pending({"targets": targets.duplicate(), "times": times.duplicate(), "sieges": sieges.duplicate(),
		"envoys": diplomacy.save()})
	if not offers.bids.is_empty():
		data.offers = {"at": offers.at, "bids": offers.bids.duplicate(true)}
	if not rush.is_empty():
		data.rush = rush.duplicate()
	if not siege.state.is_empty() and diplomacy.pact.get("status") == Envoys.AGREED and diplomacy.pact.at == siege.state.stamp:
		data.siege = siege.state.duplicate(true)
	if volley.launch >= 0 and pending != NONE and diplomacy.pact.get("status") == Envoys.AGREED:
		data.rally = volley.launch
	if trained:
		data.style = style
		if evolution != null:
			data.evolution = evolution.state.duplicate()
		data.phase = phase.duplicate()
		if card >= 0:
			data.spent = spent
		if card == Cards.COUNTER:
			data.windows = windows.duplicate()
			data.gained = gained
		elif card == Cards.LURE:
			data.lure_at = lure_at
			data.responder = responder
	return data


static func valid_court(state, tick: int, human := -1, trained_match := false, card_id := -1, ai := STANDARD, plan := {}) -> bool:
	var extra := int(card_id >= 0) + 2 * int(card_id in [Cards.COUNTER, Cards.LURE])
	var route := Build.active(plan)
	if route >= 0:
		if not trained_match or not state is Dictionary or not Evolution.valid(state.get("evolution"), route, tick):
			return false
		extra += 1
	elif state is Dictionary and state.has("evolution"):
		return false
	if state is Dictionary and state.has("siege"):
		extra += 1
	if state is Dictionary and state.has("rush"):
		extra += 1
		var r = state.rush
		if not r is Dictionary or r.size() != 3 or not r.get("x") is int or not r.get("y") is int \
				or not r.get("start") is int or r.start < 0 or r.start > tick or tick - r.start >= RUSH \
				or r.x < 0 or r.x >= 72 or r.y < 0 or r.y >= 72 or gate_at(Vector2i(r.x, r.y), 1) >= 0 \
				or not MapDefinition.polygon_contains(MapRules.shape_id(MapRules.ROYAL_COURT), MapDefinition.normalized_cell_center(Vector2i(r.x, r.y), 72)):
			return false
	if not state is Dictionary or state.size() != 3 + int(state.has("envoys")) + int(state.has("pending")) + int(state.has("offers")) + int(state.has("rally")) + 2 * int(trained_match) + extra or tick < 0:
		return false
	if state.has("offers") and (ai != STRATEGIC or not Offers.valid(state.offers, tick, human)):
		return false
	if card_id >= 0 and (not trained_match or not state.get("spent") is bool):
		return false
	if card_id == Cards.COUNTER:
		if not state.get("windows") is Array or state.windows.size() != 3 or not state.get("gained") is int \
				or state.gained not in [0, 1, 2] or state.spent != (state.gained > 0):
			return false
		for mark in state.windows:
			if not mark is int or mark < -tick - 1 or mark > tick + 1 or (state.spent and mark != 0):
				return false
	if card_id == Cards.LURE:
		if not state.get("lure_at") is int or state.lure_at < -1 or state.lure_at > tick or state.spent != (state.lure_at >= 0) \
				or not state.get("responder") is int or state.responder < -1 or state.responder >= 7 or state.responder == human \
				or (not state.spent and state.responder >= 0) or not state.has("envoys") or human < 0 or human >= 7:
			return false
	if trained_match:
		if not state.get("style") is int or state.style not in [0, 1] or not state.get("phase") is Array or state.phase.size() != 7:
			return false
		for n in state.phase:
			if not n is int or n < 0 or n >= 5:
				return false
	if state.has("envoys") and not Envoys.valid(state.envoys, tick, human, state.lure_at if card_id == Cards.LURE else -1):
		return false
	if state.has("envoys") and state.envoys.pact.has("funded") and ai != STRATEGIC:
		return false
	if state.has("siege") and (ai != STRATEGIC or not state.has("envoys") or not Siege.valid(state.siege, state.envoys.pact, tick, human)):
		return false
	if state.has("rally"):
		if ai != STRATEGIC or not state.rally is int or not state.has("pending") or not state.has("envoys") or state.has("offers"):
			return false
		var p: Dictionary = state.envoys.pact
		if p.get("status") != Envoys.AGREED or p.foe != state.pending or state.rally < p.at + Volley.AIM \
				or state.rally > tick + RESET or tick >= state.rally + Volley.GRACE or tick >= p.at + Envoys.TERM \
				or state.rally >= p.at + Envoys.TERM - Volley.SECOND:
			return false
	if card_id == Cards.LURE and state.spent:
		var call: Dictionary = state.envoys.words[human]
		if call.at < state.lure_at or (call.at == state.lure_at and call.target in [Envoys.PROTECT, state.responder]):
			return false
	for key in ["targets", "times", "sieges"]:
		if not state.get(key) is Array or state[key].size() != 7:
			return false
		for n in state[key]:
			if not n is int:
				return false
	if state.has("pending"):
		if not state.pending is int or state.pending < 0 or state.pending >= 10 or human < 0 or human >= 7 \
				or state.pending == human or tick - state.times[human] < RESET:
			return false
	for f in 7:
		var t: int = state.targets[f]
		var start: int = state.times[f]
		var hits: int = state.sieges[f]
		if t < -1 or t >= 10 or t == f or start > tick or hits < 0 or (f == 0 and hits > 0):
			return false
		if t == -1:
			if start != -RESET or hits != 0:
				return false
		elif start < 0 or (t == 0 and hits == 0) or hits > start / RESET + int(t == 0):
			return false
	return true


static func gate_at(cell: Vector2i, pad := 0) -> int:
	for i in 3:
		if MapRules.COURT_GATES[i].grow(pad).has_point(cell):
			return i
	return -1


# Allied border negotiations retain the victim's land until the bids settle.
# Checking the counters also covers old saves and the last shells in flight.
func release_land(rt, side: int, source = null) -> Array:
	var field = rt.battlefield
	if side <= 0 or field.owner_counts[side] == 0 or not rt.turret_roster.live_ids(side).is_empty():
		return []
	for talk in rt.diplomacy.talks:
		if talk.foe == side:
			return []
	var cells := []
	for x in field.grid_size:
		for y in field.grid_size:
			if field.owners[x][y] == side:
				cells.append(Vector2i(x, y))
	if field.neutralize_region(cells) != cells.size():
		return []
	# A settlement or a restored old save may release land later than the kill.
	# A single stray shell must not replay the explosion.
	if (source != null or cells.size() > 1) and is_instance_valid(battle) \
			and battle.battle_fx_enabled and is_instance_valid(battle.battle_fx):
		battle.battle_fx.rout(source if source != null else rt.turrets[side], cells)
	return cells


func open_ground(field, cell: Vector2i) -> bool:
	return field.is_neutral_cell(cell) and gate_at(cell, 1) < 0 \
		and (field.fortress == null or cell not in field.fortress.blocked_cells())


# Only a projectile's direct claim starts a wave. The original five-by-five
# gate clearings never conduct it. No extra ammo, hits, or siege credit.
func spread(cell: Vector2i, side: int) -> void:
	if not is_instance_valid(battle) or battle.runtime.contest != self or gate_at(cell, 1) >= 0:
		return
	var rt = battle.runtime
	var field = rt.battlefield
	var live: Array = rt.turret_roster.live_factions()
	if side not in live or live.size() == 7:
		return
	var blocked: Array = field.fortress.blocked_cells() if field.fortress != null else []
	if cell in blocked:
		return
	# Compare holdings immediately before this impact, excluding neutral land.
	var behind := below_average(field, live, side, 1)
	var front := [cell]
	var gained := []
	for layer in (2 if behind else 1):
		var next := []
		for point in front:
			for step in [Vector2i.LEFT, Vector2i.RIGHT, Vector2i.UP, Vector2i.DOWN]:
				var n: Vector2i = point + step
				if field.is_neutral_cell(n) and gate_at(n, 1) < 0 and n not in blocked:
					field.claim_cell(n, side)
					next.append(n)
					gained.append(n)
		front = next
	if not gained.is_empty() and battle.battle_fx_enabled and is_instance_valid(battle.battle_fx):
		battle.battle_fx.breakthrough(cell, side, gained)


func below_average(field, live: Array, side: int, just_claimed := 0) -> bool:
	var total := 0
	for f in live:
		total += field.owner_counts[f]
	return (field.owner_counts[side] - just_claimed) * live.size() < total - just_claimed


func focusing(rt, f: int, tick: int) -> bool:
	# The HUD also paints while save restoration is still rebuilding treaties.
	return rt.diplomacy != null and tick - times[f] < player_duration(f) and _possible(rt, f, targets[f])


func clear_line(rt, cell: Vector2i) -> bool:
	var field = rt.battlefield
	var origin: Vector2 = field.to_local(rt.turrets[rt.human_faction].global_position)
	var destination: Vector2 = (Vector2(cell) + Vector2.ONE * 0.5) * field.cell_size
	return field.fortress == null or field.fortress.first_contact(origin, destination - origin).get("wall_id") == 0


func direct_rush(main, cell: Vector2i) -> bool:
	var rt = main.runtime
	var me: int = rt.human_faction
	if not _can_speak(main) or rt.turrets[me].is_destroyed \
			or not open_ground(rt.battlefield, cell) or rt.turret_roster.live_factions().size() == 7:
		return false
	var order: Dictionary = rt.diplomacy.orders.get(me, {})
	if not rush.is_empty() and cell == Vector2i(rush.x, rush.y):
		rush.clear()
		return true
	if pending != NONE or focusing(rt, me, main.match_tick) \
			or (not order.is_empty() and not order.get("rush", false) and not order.get("focus", false)):
		main._show_center_banner("主炮执行命令中", "集火或合围结束后可抢地", Color("#ffda8b"), true)
		return true
	if not clear_line(rt, cell):
		main._show_center_banner("城墙挡住了炮线", "换个方向抢地，或先破墙", Color("#ffda8b"), true)
		return true
	rush = {"x": cell.x, "y": cell.y, "start": main.match_tick}
	return true


func _aim_rush(main) -> void:
	if rush.is_empty():
		return
	var rt = main.runtime
	var me: int = rt.human_faction
	var cell := Vector2i(rush.x, rush.y)
	var gun = rt.turrets[me]
	if main.match_tick - rush.start >= RUSH or gun.is_destroyed or pending != NONE \
			or not open_ground(rt.battlefield, cell) or not clear_line(rt, cell) or rt.diplomacy.orders.has(me) \
			or focusing(rt, me, main.match_tick) or rt.turret_roster.live_factions().size() == 7:
		rush.clear()
		return
	var point: Vector2 = rt.battlefield.to_global((Vector2(cell) + Vector2.ONE * 0.5) * rt.battlefield.cell_size)
	rt.diplomacy.orders[me] = {"gun": gun.get_instance_id(), "angle": gun.global_position.angle_to_point(point),
		"weight": 1.0, "sector": true, "rush": true}


func measure(field, live: Array) -> void:
	for i in 3:
		var cells: Rect2i = MapRules.COURT_GATES[i]
		var row: Array = progress[i]
		row.resize(7)
		row.fill(0)
		owners[i] = -1
		for x in range(cells.position.x, cells.end.x):
			for y in range(cells.position.y, cells.end.y):
				var f: int = field.owner_at(Vector2i(x,y))
				if f in live:
					row[f] += 1
					if row[f] >= 5:
						owners[i] = f


func mission(f: int) -> String:
	match roles[f]:
		LORD: return "消灭三支叛军"
		GUARD: return "保君主，灭叛军"
		REBEL: return "击破王城主炮"
		_: return "破城时占两门"


func role(f: int) -> String:
	return roles[f] + "  ·  " + mission(f)


func visible_role(f: int, me: int, alive: bool) -> String:
	return roles[f] if f == 0 or f == me or not alive else "未明"


func reveal() -> String:
	var groups := []
	for team in [LORD, GUARD, REBEL, CLAIMANT]:
		var names := []
		for f in 7:
			if roles[f] == team:
				names.append(GameConfig.faction_name(f))
		groups.append(team + " " + "、".join(names))
	return "%s   %s\n%s   %s" % groups


func decide(fallen: bool, live: Array) -> Dictionary:
	var winners := []
	var summary := ""
	if fallen:
		var heir := roles.find(CLAIMANT)
		if heir in live and owners.count(heir) >= 2:
			winners = [heir]
			summary = "王城陷落 · 野心家据门独胜"
		else:
			for f in 7:
				if roles[f] == REBEL:
					winners.append(f)
			summary = "王城陷落 · 叛军获胜"
	else:
		for f in live:
			if roles[f] == REBEL:
				return {"ended": false}
		for f in 7:
			if roles[f] in [LORD, GUARD]:
				winners.append(f)
		summary = "叛军覆灭 · 王廷获胜"
	return {"ended": true, "winner": winners[0], "winners": winners, "draw": false, "sub_text": summary}


func verdict(rt) -> Dictionary:
	var live: Array = rt.turret_roster.live_factions()
	if live.size() < 7:
		for side in range(1, 7):
			if side not in live and rt.battlefield.owner_counts[side] > 0:
				release_land(rt, side)
	measure(rt.battlefield, live)
	# The faction representative switches to a surviving auxiliary on death.
	# Only the original keep decides a siege, as in CourtBriefing.
	return decide(rt.turret_roster.entity(1).is_destroyed, live)


func protects(f: int) -> bool:
	return roles[f] in [LORD, GUARD] or (roles[f] == CLAIMANT and owners.count(f) < 2)


# Public orders are evidence, not an identity check. A one-off order needs
# a witnessed hit. Two orders can still be a bluff. Reassess a new target.
func covers_siege(side: int, tick: int) -> bool:
	if side <= 0 or side >= FIRST_GATE or owners.count(side) >= 2:
		return false
	var row: Dictionary = diplomacy.words[side]
	var witnessed: bool = row.target == 0 and row.proof == 1 and diplomacy.speaking(side, tick)
	if sieges[side] < 2 and not witnessed:
		return false
	return not _intercepting(side, tick)


func _intercepting(side: int, tick: int) -> bool:
	var target: int = targets[side]
	return target > 0 and target < FIRST_GATE and _attacking(side, target, tick) and _attacking(target, 0, tick)


func public_read(side: int, tick: int) -> String:
	if side == 0:
		return "守住王城"
	if owners.count(side) >= 2:
		return "手握两门"
	var row: Dictionary = diplomacy.words[side]
	if row.proof < 0:
		return diplomacy.evidence(side)
	if diplomacy.speaking(side, tick) and row.target == Envoys.PROTECT:
		if _attacking(side, 0, tick):
			return "护驾却攻城"
		if targets[side] >= FIRST_GATE and tick - times[side] < DURATION:
			return "护驾却抢门"
	if _intercepting(side, tick):
		return "拦截攻城方"
	if _attacking(side, 0, tick):
		return "正在攻城"
	if target_is_cover(side, tick):
		return "替%s解围" % GameConfig.faction_name(targets[targets[side]])
	if sieges[side] >= 2:
		return "多次攻城"
	if row.proof == 1:
		return "曾经践言"
	return "继续观察"


func target_is_cover(side: int, tick: int) -> bool:
	var target: int = targets[side]
	return target > 0 and target < FIRST_GATE and _attacking(side, target, tick) and _intercepting(target, tick)


func _supported(rt, f: int, target: int, tick: int) -> bool:
	for gun in 7:
		if gun != f and not rt.turrets[gun].is_destroyed and _attacking(gun, target, tick):
			return true
	return false


func conflicts(f: int, partner: int, foe: int) -> bool:
	# A signatory won't accept a new alliance with the promised target,
	# or a campaign against the sender while their letter is in force.
	if ai_level == STRATEGIC and is_instance_valid(battle) and not diplomacy.pact.is_empty() and diplomacy.pact.partner == f:
		var me: int = battle.runtime.human_faction
		var mail: Dictionary = diplomacy.letter(f, me, battle.match_tick)
		if not mail.is_empty() and mail.status == Envoys.AGREED:
			if partner == mail.foe or (foe >= 0 and foe != mail.foe):
				return true
			if partner == me and foe == mail.foe:
				return false
	# Evidence, not faction membership. Even a pretender can earn this truce.
	if ai_level == STRATEGIC and roles[f] == REBEL and foe > 0 and foe < FIRST_GATE:
		var tick: int = battle.match_tick if is_instance_valid(battle) else times[foe]
		if covers_siege(foe, tick) and targets[foe] != f:
			return true
	return (foe == 0 and protects(f)) or (partner == 0 and not protects(f))


func clue(f: int) -> String:
	return target_label(targets[f])


func target_label(t: int) -> String:
	if t < 0:
		return "尚无集火令"
	if t == 0:
		return "攻王城"
	return "夺" + GATES[t - FIRST_GATE] if t >= FIRST_GATE else "攻" + GameConfig.faction_name(t)


func ready(main, f: int) -> bool:
	return not main.is_game_over and not main.is_simulation_frozen() and not main._restore_barrier_active \
		and main._construction_faction < 0 and main._local_gravity_target_faction < 0 \
		and not main.runtime.turrets[f].is_destroyed and main.match_tick - times[f] >= RESET


func can_load_one(main) -> bool:
	var rt = main.runtime
	var me: int = rt.human_faction
	var p: Dictionary = diplomacy.pact
	if ai_level != STRATEGIC or volley.launch < 0 or p.get("status") != Envoys.AGREED or pending != p.foe \
			or main.match_tick < volley.launch or not volley.armed(rt, p.partner) \
			or diplomacy.remaining(main.match_tick) <= 0 or main.first_siege != null or rt.contest != self \
			or not _can_speak(main) or not _possible(rt, me, p.foe) or not _possible(rt, p.partner, p.foe):
		return false
	var ch = rt.chambers[me]
	var fs = rt.fire_system
	# One pending unit is the permanent floor, never a free refill. Respect
	# the chamber's real cooldown and a player's deliberate stockpile.
	return ch.pending_count >= 2 and not ch.is_locked and not ch.is_damaged and ch.jammed_time_left <= 0 \
		and not ch.is_submit_blocked() and ch.release_ball == null and not fs.is_stockpiling(me) \
		and fs.inventory[me] == 0 and not volley.armed(rt, me) and rt.turrets[me].can_accept_shots()


func load_one(main) -> bool:
	if not can_load_one(main):
		return false
	var me: int = main.runtime.human_faction
	return main._on_chamber_release_requested(me, 1, main.runtime.chambers[me])


func _possible(rt, f: int, t: int) -> bool:
	return t >= 0 and t < 10 and t != f and (t >= FIRST_GATE or \
		(not rt.turret_roster.live_ids(t).is_empty() and not rt.diplomacy.are_allies(f, t)))


func _can_focus(main, f: int, target: int) -> bool:
	return _possible(main.runtime, f, target)


func command(main, target: int) -> bool:
	var f: int = main.runtime.human_faction
	if not ready(main, f) or not main._actor_allowed(f, int(FactionAIState.Controller.HUMAN)) \
			or not _possible(main.runtime, f, target):
		return false
	if ai_level == STRATEGIC and pending != NONE:
		var mail: Dictionary = diplomacy.letter(f, f, main.match_tick)
		if not mail.is_empty() and mail.status == Envoys.AGREED and mail.foe == pending and mail.get("funded", 0) > 0:
			diplomacy.break_pact(f, f, main.match_tick)
			main._show_center_banner("撤令失信", "与" + GameConfig.faction_name(mail.partner) + "的密约破裂", Color("#ff967d"), true)
	pending = NONE if pending == target else target
	volley.launch = -1
	if pending != NONE:
		volley.schedule(self, main)
	return true


func _can_speak(main) -> bool:
	var me: int = main.runtime.human_faction
	return not main.is_game_over and not main.is_simulation_frozen() and not main._restore_barrier_active \
		and main._construction_faction < 0 and main._local_gravity_target_faction < 0 \
		and main._diplomacy_faction_alive(me) and main._actor_allowed(me, int(FactionAIState.Controller.HUMAN))


func declare(main, target: int) -> bool:
	var me: int = main.runtime.human_faction
	if not _can_speak(main) or (target != Envoys.PROTECT and not _possible(main.runtime, me, target)):
		return false
	if not diplomacy.announce(me, target, main.match_tick):
		return false
	if card == Cards.LURE and not spent and target != Envoys.PROTECT:
		spent = true
		lure_at = main.match_tick
		main._show_center_banner("借刀 · " + diplomacy.statement(me), "32 秒内集火打中别家会失信", Color("#ffce93"), true)
	return true


func luring(me: int, tick: int) -> bool:
	return card == Cards.LURE and lure_at >= 0 and responder < 0 and diplomacy.words[me].at == lure_at \
		and diplomacy.words[me].proof >= 0 and diplomacy.speaking(me, tick)


func retake_left(gate: int, tick: int) -> int:
	if card != Cards.COUNTER or spent or windows[gate] >= 0:
		return 0
	return maxi(0, ceili((Cards.RETAKE - windows[gate] - 1 - tick) / 60.0))


func card_hint(rt, tick: int) -> String:
	var me: int = rt.human_faction
	if card == Cards.LURE and spent:
		if diplomacy.words[me].at == lure_at and diplomacy.words[me].proof == -2:
			return "转火失信"
		if responder >= 0:
			return GameConfig.faction_name(responder) + "响应"
		return "等待响应" if luring(me, tick) else "无人响应"
	if spent:
		return "夺回 %d 格" % gained if card == Cards.COUNTER else Cards.CARDS[card][2]
	if card == Cards.COUNTER:
		for gate in 3:
			var left := retake_left(gate, tick)
			if left > 0:
				return "反攻%s %d秒" % [GATES[gate], left]
		for mark in windows:
			if mark > 0 and tick + 1 - mark >= Cards.HOLD:
				return "失门可反攻"
	if card == Cards.BOND and rt.diplomacy != null:
		var d = rt.diplomacy
		var ally: int = d.ally_of(me)
		if ally >= 0:
			var left := maxi(0, ceili((Cards.LOYALTY - tick + d.alliance_started_tick[me]) / 60.0))
			if not Cards.cooperating(d, me, ally):
				return "需驰援或合击"
			return "守约还需 %d秒" % left if left else "等待弹仓空位"
	return Cards.HINTS[card]


func secret_choices(main, partner: int) -> Array[int]:
	var out: Array[int] = []
	var rt = main.runtime
	var me: int = rt.human_faction
	if not _can_speak(main) or partner == me or not main._diplomacy_faction_alive(partner) \
			or not rt.ai_state.is_ai(partner) or diplomacy.remaining(main.match_tick) > 0:
		return out
	for foe in 7:
		if _possible(rt, me, foe) and _possible(rt, partner, foe):
			out.append(foe)
	return out


func invite(main, partner: int, foe: int) -> bool:
	if ai_level == STRATEGIC or foe not in secret_choices(main, partner):
		return false
	diplomacy.offer(self, main.runtime.human_faction, partner, foe, main.match_tick)
	return true


# A quote is transient. Only the normal correspondence and the changes to
# land / inventories survive a save. Never infer the sender's hidden role.
func bargain(main, partner: int, foe: int, counter := false) -> Dictionary:
	if ai_level != STRATEGIC or partner < 0 or partner >= 7 or foe not in secret_choices(main, partner):
		return {}
	var rt = main.runtime
	var me: int = rt.human_faction
	var no: String = diplomacy.objection(self, me, partner, main.match_tick)
	var goal: int = rt.diplomacy.goal(partner)
	if goal == me or rt.diplomacy.goal(me) == partner:
		no = "双方正在合围对方，等合围结束再谈。"
	elif goal >= 0 and goal != foe:
		no = "已有合围约定，只能一起打" + GameConfig.faction_name(goal) + "。"
	var broker: bool = roles[partner] == CLAIMANT
	var keep = rt.turret_roster.entity(1)
	if broker and foe == 0 and owners.count(partner) < 2:
		if keep.health * 3 <= keep.max_health:
			no = "城快破了，我还要争门。"
	elif conflicts(partner, me, foe):
		no = "这笔买卖对我不利，换个目标。"
	if not no.is_empty():
		return {"reason": no}
	var q := {"partner": partner, "foe": foe, "gate": -1, "cells": [], "aid": 0, "risk": false, "counter": false, "alternative": -1}
	var trader: bool = rt.ai_state.personality[partner] == FactionAIState.Personality.ECONOMY
	var trust: int = diplomacy.words[me].trust + diplomacy.private_trust[partner]
	if not broker and (not trader or trust > 0 or goal == foe):
		return q
	if me == 0 and me in owners:
		# A prospective second gate is only negotiable with a proven friend.
		if owners.count(partner) == 0 or trust > 0:
			q.alternative = owners.find(me)
			if counter:
				q.counter = true
				q.aid = 12
				return q
		# Five of the player's own squares suffice. Never take a third party's land.
		q.gate = owners.find(me)
		q.risk = owners.count(partner) == 1
		var rect: Rect2i = MapRules.COURT_GATES[q.gate]
		for x in range(rect.position.x, rect.end.x):
			for y in range(rect.position.y, rect.end.y):
				var cell := Vector2i(x, y)
				if rt.battlefield.owner_at(cell) == me:
					q.cells.append(cell)
				if q.cells.size() == 5:
					return q
		return {}
	q.aid = 4 if trust > 0 or goal == foe else 8
	return q


func bargain_block(rt, q: Dictionary) -> String:
	if q.is_empty() or q.has("reason"):
		return q.get("reason", "局势已变，请重新询价。")
	if q.aid > 0:
		if rt.development.reserve_balance(rt.human_faction) < q.aid:
			return "储备不足，切到「储备」再来谈。"
		if rt.fire_system.inventory[q.partner] + q.aid > rt.fire_system.inventory_cap():
			return "对方弹仓已满，稍后再谈。"
	return ""


func accept_bargain(main, shown: Dictionary) -> bool:
	if not shown.has("partner") or not shown.has("foe"):
		return false
	var q := bargain(main, shown.partner, shown.foe, shown.get("counter", false))
	var rt = main.runtime
	if q != shown or not bargain_block(rt, q).is_empty():
		return false
	var me: int = rt.human_faction
	if q.gate >= 0:
		if rt.battlefield.transfer_cells(q.cells, me, q.partner) != 5:
			return false
		measure(rt.battlefield, rt.turret_roster.live_factions())
	elif q.aid > 0:
		if not rt.development.spend_reserve(me, q.aid):
			return false
		rt.fire_system.add(q.partner, q.aid)
	diplomacy.reply(q.partner, q.foe, main.match_tick, false)
	offers.bids.clear()
	# If ready, redirect the very salvo just funded. A cooling gun still
	# has to wait for its regular order window, even after a payment.
	if ready(main, q.partner):
		_commit(q.partner, q.foe, main.match_tick)
	if q.aid > 0 and is_instance_valid(main.battle_fx):
		main.battle_fx.aid_transfer(me, q.partner)
	return true


func _commit(f: int, target: int, tick: int) -> void:
	if diplomacy.pact.has("funded") and is_instance_valid(battle) and f == battle.runtime.human_faction:
		diplomacy.pact.erase("funded")
		diplomacy.pact.erase("shared")
	targets[f] = target
	times[f] = tick
	if target == 0:
		sieges[f] += 1


# Never inspect another seat's role. Use the same evidence a player sees.
func _attacking(side: int, target: int, tick: int) -> bool:
	return targets[side] == target and tick >= times[side] and tick - times[side] < DURATION


# Only affects the AI's opening offer, never an existing treaty or its price.
func campaign_priority(f: int, partner: int, foe: int, tick: int) -> float:
	if ai_level != STRATEGIC:
		return 0.0
	if protects(f):
		if _attacking(partner, 0, tick):
			return -0.6
		if _attacking(foe, 0, tick):
			return 0.65 if partner == 0 else 0.45
		return 0.0
	if foe == 0:
		return 0.7 if _attacking(partner, 0, tick) else 0.25
	return 0.0


func _rescue_target(rt, f: int, tick: int) -> int:
	var best := -1
	var score := 0
	for side in range(1, 7):
		if not _possible(rt, f, side):
			continue
		var volley: bool = _attacking(side, 0, tick) or rt.diplomacy.goal(side) == 0
		if not volley and sieges[side] == 0:
			continue
		var pressure := 10 * int(volley) + mini(3, sieges[side])
		pressure += 4 * int(_attacking(0, side, tick))
		pressure += 2 * int(rt.turrets[side].health * 3 <= rt.turrets[side].max_health)
		# Prefer an unopposed attacker over piling onto a covered lane.
		# A lone threat still gets intercepted, even if it is already marked.
		if volley and _supported(rt, f, side, tick):
			pressure -= 5
		if pressure > score:
			best = side
			score = pressure
	return best


func _strategic_target(rt, f: int, tick: int, appeal := -1) -> int:
	var keep = rt.turret_roster.entity(1)
	var urgent: bool = keep.health * 3 <= keep.max_health
	if roles[f] in [LORD, GUARD]:
		if appeal > 0 and _attacking(appeal, 0, tick) and not urgent:
			return appeal
		return _rescue_target(rt, f, tick)
	if roles[f] == CLAIMANT:
		# Withhold the killing blow until the two-gate victory is feasible.
		if owners.count(f) >= 2:
			return 0 if _possible(rt, f, 0) else -1
		var attacker := _rescue_target(rt, f, tick)
		if attacker >= 0 and (urgent or (owners.count(f) == 0 and targets[f] < 0)):
			return attacker
		var gate := -1
		var best := -1
		for i in 3:
			if owners[i] == f:
				continue
			var cells := int(progress[i][f]) if progress[i].size() == 7 else 0
			var score := 3 * cells + int(i == (f - 1) / 2) + int(owners[i] < 0)
			if score > best:
				best = score
				gate = FIRST_GATE + i
		return gate
	# Deny a possible theft before joining the siege. A second public
	# attacker creates a chance to silence their pursuer instead.
	for gate in 3:
		var holder: int = owners[gate]
		if holder > 0 and holder != f and owners.count(holder) >= 2:
			return FIRST_GATE + gate
	if not _possible(rt, f, 0):
		return -1
	if not urgent:
		if appeal > 0 and _intercepting(appeal, tick):
			return appeal
		for ally in range(1, 7):
			if ally == f or not _attacking(ally, 0, tick) or rt.turrets[ally].is_destroyed:
				continue
			for side in range(1, 7):
				if _attacking(side, ally, tick) and _possible(rt, f, side) and not conflicts(f, ally, side):
					if not _supported(rt, f, side, tick):
						return side
	return 0


func order_interval() -> int:
	return RESET * 2 if ai_level == INTRO else RESET


func _choose(rt, f: int, tick: int) -> int:
	var advice: int = diplomacy.suggested(self, rt, f, tick)
	if ai_level == STRATEGIC:
		var mail: Dictionary = diplomacy.letter(f, rt.human_faction, tick)
		if advice >= 0 and not mail.is_empty() and mail.status == Envoys.AGREED and mail.foe == advice:
			return advice
		# A proven speaker or an explicit feint can break a tactical tie.
		var speaker: int = diplomacy.last_speaker
		var appeal := -1
		if speaker >= 0:
			var row: Dictionary = diplomacy.words[speaker]
			# Defensive commanders answer an unproven call to protect the
			# keep. Others want evidence before abandoning a better target.
			var alarm: bool = row.target == Envoys.PROTECT and rt.ai_state.personality[f] == FactionAIState.Personality.DEFENSE
			if row.trust > 0 or row.proof == 1 or alarm or (speaker == rt.human_faction and luring(speaker, tick)):
				appeal = advice
		var plan := _strategic_target(rt, f, tick, appeal)
		if plan >= 0:
			if plan != advice:
				diplomacy.last_speaker = -1
			return plan
	if advice >= 0:
		return advice
	var danger := -1
	var score := 0
	for id in range(1, 7):
		if not _possible(rt, f, id):
			continue
		var threat: int = mini(3, sieges[id]) * 2 + 3 * int(targets[id] == 0) + int(targets[id] == f)
		if threat > 0:
			if f != 0 and posmod(id - f, 6) in [1, 5]:
				threat += 5
			if rt.turrets[id].health < 90:
				threat += 3
		if threat > score:
			score = threat
			danger = id
	var lap := tick / RESET
	var nearest := maxi(0, f - 1) / 2
	if protects(f):
		if danger >= 0 and (roles[f] != CLAIMANT or (targets[danger] == 0 and lap % 4 == 1)):
			return danger
		if f == 0:
			return -1
	elif _possible(rt, f, 0):
		for owner in owners:
			if owner >= 0 and owners.count(owner) >= 2 and _possible(rt, f, owner):
				return owner
		# Return fire when publicly challenged. A rebel can look like a defender.
		if roles[f] == REBEL and lap % 3 != 0:
			for id in range(1, 7):
				if targets[id] == f and _possible(rt, f, id):
					return id
		if roles[f] == CLAIMANT or lap > 1 or f % 2 == 1:
			return 0
	var step := 1 if f % 2 == 0 else -1
	for i in [nearest, posmod(nearest + step, 3), posmod(nearest - step, 3)]:
		if owners[i] != f:
			return FIRST_GATE + i
	return -1


func bind_guns(rt) -> void:
	for f in 7:
		var gun = rt.turrets[f]
		if not gun.shot.is_connected(_record_round):
			gun.shot.connect(_record_round)


func _record_round(gun, _origin, heading, _weight, _wave) -> void:
	var f: int = gun.faction_id
	if trained:
		phase[f] = (phase[f] + 1) % 5
	if ai_level == STRATEGIC:
		volley.observe(self, gun, heading)


func settle_training(main, ended: bool) -> void:
	# A roulette can start on the same tick as a loyalty reward. Hold the
	# receipt only. The reward and its spent flag still settle immediately.
	if not _receipt.is_empty() and not ended and main.match_tick > _receipt[0] \
			and (main.runtime.event_controller == null or not main.runtime.event_controller.is_presenting_event):
		main._show_center_banner(_receipt[1], _receipt[2], Color("#9be6d6"), true)
		_receipt.clear()
	var receipt := ""
	if not ended and evolution != null:
		receipt = evolution.settle(main.runtime, owners, main.match_tick)
	var triggered := not ended and card >= 0 and not spent and Cards.activate(card, self, main.runtime, main.match_tick)
	if triggered:
		spent = true
	var mastered := check_mastery(main)
	if triggered:
		var info: Array = Cards.CARDS[card]
		var bonus := "  ·  专长点 +1" if mastered else ""
		var detail := card_hint(main.runtime, main.match_tick) + bonus
		if card in Cards.TRIAL:
			_receipt = [main.match_tick, "锦囊 · " + info[0], detail]
		else:
			main._show_center_banner("锦囊 · " + info[0], detail, Color("#9be6d6"), true)
	elif mastered:
		main._show_center_banner("专长点 +1", "下次部署可专精或混搭", Color("#94e8d6"), true)
	if not receipt.is_empty():
		if _receipt.is_empty():
			_receipt = [main.match_tick, Build.EVOLUTIONS[evolution.route], receipt]
		else:
			_receipt[2] += "  ·  " + receipt


func check_mastery(main) -> bool:
	if _mastery_checked:
		return false
	var me: int = main.runtime.human_faction
	if me not in owners and not main.runtime.diplomacy.supplied[me]:
		return false
	_mastery_checked = true
	return Build.unlock()


func gate_duration() -> int:
	return DURATION + gate_extra


func player_duration(f: int) -> int:
	return gate_duration() if targets[f] >= FIRST_GATE else DURATION


func aim(main) -> void:
	var rt = main.runtime
	var d = rt.diplomacy
	if trained and main.match_tick == Build.BONUS_TICK and Build.rank(rt.formal_config, Build.ASSAULT) >= 2 \
			and main._diplomacy_faction_alive(rt.human_faction):
		var received: int = rt.fire_system.add(rt.human_faction, Build.resupply(rt.formal_config))
		if received > 0:
			main._show_center_banner("强攻 · 补给抵达", "火力 +%d" % received, Color("#94e8d6"), true)
	diplomacy.maintain(main)
	if ai_level == STRATEGIC:
		offers.update(self, main)
		siege.sync(self, main)
	_check_pending(main)
	if ai_level == STRATEGIC:
		volley.prepare(self, main)
	_aim_rush(main)
	for f in 7:
		var gun = rt.turrets[f]
		if gun.is_destroyed or d.orders.has(f):
			continue
		var tick: int = main.match_tick
		if rt.ai_state.is_ai(f) and tick - times[f] >= order_interval() and tick >= 600 + (f * 137 + int(rt.formal_config.seed) % 300) % 600:
			var choice := _choose(rt, f, tick)
			if choice >= 0:
				_commit(f, choice, tick)
				var me: int = rt.human_faction
				if luring(me, tick) and diplomacy.last_speaker == me:
					responder = f
					_receipt = [tick, "借刀 · " + GameConfig.faction_name(f) + "响应", diplomacy.statement(me)]
				# Only speak about public decisions. An envoy's reply stays private.
				var feint: bool = ai_level == STRATEGIC and roles[f] == CLAIMANT and owners.count(f) == 1 and choice >= FIRST_GATE
				if diplomacy.letter(f, rt.human_faction, tick).is_empty() and (feint or (tick / RESET + f) % 3 == 0):
					if choice >= FIRST_GATE or (ai_level != STRATEGIC and choice == 0 and (tick / RESET + f) % 2 == 0):
						diplomacy.announce(f, Envoys.PROTECT, tick)
					else:
						diplomacy.announce(f, choice, tick)
		var age: int = tick - times[f]
		var t: int = targets[f]
		if f == rt.human_faction and pending != NONE:
			t = pending
			age = 0
		var duration := gate_duration() if f == rt.human_faction and t >= FIRST_GATE else DURATION
		if age < 0 or age >= duration or not _possible(rt, f, t):
			continue
		var field = rt.battlefield
		var point: Vector2
		if t >= FIRST_GATE:
			var rect: Rect2i = MapRules.COURT_GATES[t - FIRST_GATE]
			if trained:
				var tactic := style if f == rt.human_faction else 0
				point = Build.gate_point(field, gun.global_position, f, rect, tactic, phase[f])
			else:
				var offset := Vector2(sin(age / 27.0), cos(age / 39.0)) * 1.1
				point = field.to_global((Rect2(rect).get_center() + offset) * field.cell_size)
		else:
			var enemy = rt.turrets[t]
			if enemy.is_destroyed:
				enemy = rt.turret_roster.next_live_turret(t)
			point = enemy.global_position
			if d.court_siege != null:
				point = siege.aim_point(rt, f, t, point)
		var aligned: bool = volley.released >= 0 and tick - volley.released < 10 and diplomacy.pact.get("partner") == f
		d.orders[f] = {"gun": gun.get_instance_id(), "angle": gun.global_position.angle_to_point(point),
			"weight": 1.0 if f == rt.human_faction or aligned else minf(1.0, age / 10.0), "sector": true, "focus": true,
			"queued_target": pending if f == rt.human_faction else NONE}
