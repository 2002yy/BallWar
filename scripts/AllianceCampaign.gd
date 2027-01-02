extends RefCounted

# Six/eight-seat diplomacy. One partner, one explicit common adversary.
# A campaign redirects existing gun time. Actual crossfire is resolved by JointOffensive on impact.
const FIRST_TICK := 1500
const REVIEW_INTERVAL := GameConfig.DIPLOMACY_AI_PROPOSAL_FAIL_COOLDOWN_TICKS
const REPEAT_BLOCK := 1200
const ALIGN := 12
const SAVE_FIRE := 120


static func enabled(rt) -> bool:
	return rt.map_id in [MapRules.HEXAGON_6, MapRules.THRONE, MapRules.ROYAL_COURT, MapRules.OCTAGON_8, MapRules.BRIDGEHEADS]


static func price(base: int, tier: int, available: int) -> int:
	var amount := [maxi(1, (base + 1) / 2), base, base * 2]
	return mini(available, amount[tier])


# A marginal offer may be worthwhile against an expansionist neighbor.
# A leader trying to enlist a second gun against a weak rival pays a premium.
static func evaluate(result: Dictionary, snap, state, a: int, b: int, foe: int) -> Dictionary:
	var own := maxi(1, int(snap.faction(b).territory_cells))
	var theirs := maxi(1, int(snap.faction(a).territory_cells))
	var threat := int(snap.faction(foe).territory_cells)
	var ratio := float(threat) / maxi(own, theirs)
	var adjustment := clampf((ratio - 1.0) * 1.1, -0.36, 0.24)
	if state.has_ally(foe):
		adjustment += 0.12
	if threat >= own:
		adjustment += 0.08
	var score := float(result.score) + adjustment + int(state.goodwill[b][a]) * 0.16
	var accept := score >= GameConfig.DIPLOMACY_AI_ACCEPT_THRESHOLD
	var why := "愿意牵制强敌" if adjustment >= 0.1 else "开价合适"
	if accept and state.goodwill[b][a] > 0:
		why = "记得你上次的援助"
	if not accept:
		if state.goodwill[b][a] < 0:
			why = "对方还记得你曾背叛它"
		elif state.betrayal_count[a] > 0:
			why = "对方介意你的背盟记录"
		elif adjustment < -0.05:
			why = "目标偏弱，换个强敌或加价"
		else:
			why = "补偿偏低，可提高让地"
	return {"score": score, "accept": accept, "reason": why}


static func try_offer(main, f: int, snap) -> void:
	var rt = main.runtime
	var state = rt.diplomacy
	var tick: int = main.match_tick
	# Stagger bargaining so early AI pairs cannot exhaust the board in one tick.
	if tick < FIRST_TICK + f * 180 or state.ai_proposal_cooling(f, tick) or state.has_pending_for(f):
		return
	state.set_ai_proposal_cooldown(f, tick + REVIEW_INTERVAL)
	var own := int(snap.faction(f).territory_cells)
	var best := -INF
	var candidate := {}
	for b in rt.faction_count:
		var terms: Dictionary = main.get_diplomacy_proposal_terms(f, b)
		if not terms.ok:
			continue
		var foe := -1
		var danger := -1
		for id in rt.faction_count:
			if id in [f, b] or not main._diplomacy_faction_alive(id):
				continue
			if rt.contest != null and rt.contest.conflicts(f, b, id):
				continue
			var power := int(snap.faction(id).territory_cells)
			if rt.contest != null and rt.contest.mode == "court":
				power += roundi(own * rt.contest.campaign_priority(f, b, id, tick))
			if rt.contest != null and (rt.contest.king == id or (rt.contest.mode == "capitals" and id == 3 - rt.contest.patron[f])):
				power += own
			# Counter an attack on either potential signatory. Prefer a new
			# front to joining a pile-on unless the leader is far ahead.
			if state.goal(id) in [f, b]:
				power += own / 3
			elif state.has_ally(id):
				power += own / 12
			power -= state.objective.count(id) * own / 6
			# An exposed, damaged battery is a more attainable objective.
			var target = rt.turrets[id]
			if is_instance_valid(target) and not target.is_destroyed:
				var lost := 1.0 - float(target.health) / maxi(1, target.max_health)
				power += roundi(own * lost * 0.65)
			if power > danger:
				danger = power
				foe = id
		if foe < 0 or danger < own * 1.045:
			continue
		# Bid from our own exposure and the price of peace, without
		# consulting the receiver's willingness to accept.
		var tier := 1
		if state.goal(foe) == f or state.betrayal_count[f] > 0:
			tier = 2
		elif danger < own * 1.12 and state.proposal_block_until[f][b] == 0:
			tier = 0
		var count := price(int(terms["count"]), tier, mini(terms.eligible.size(), own - 1))
		var score := float(danger - count * 2) / maxi(1, own) + minf(0.10, terms.eligible.size() * 0.004)
		# Two guns approaching from the same direction cut the same lane.
		# Prefer a second angle on the target while valuing border peace.
		var focus: Vector2 = rt.turrets[foe].global_position
		var our_ray := focus.direction_to(rt.turrets[f].global_position)
		var other_ray := focus.direction_to(rt.turrets[b].global_position)
		score += 0.14 * (1.0 - our_ray.dot(other_ray))
		score += 0.16 * state.goodwill[f][b] - 0.2 * state.betrayal_count[b]
		if score > best:
			best = score
			candidate = {"partner": b, "tier": tier, "foe": foe}
	if not candidate.is_empty():
		main.propose_alliance(f, candidate.partner, int(FactionAIState.Controller.AI), candidate.tier, candidate.foe)


# A counter replaces the original offer. Preserve the promised cells and
# validate all of them at settlement, including those lost while negotiating.
static func counter(main, a: int, b: int, entry: Dictionary) -> Array:
	var foe := int(entry.get("objective", -1))
	if foe < 0 or not enabled(main.runtime) or not main.runtime.ai_state.is_ai(a):
		return []
	var counts: Dictionary = main.runtime.battlefield.owner_counts
	var own := int(counts.get(a, 0))
	var border: Array = main._diplomacy_border_cells(a, b)
	var standard := DiplomacyState.compensation_cell_count(own, int(counts.get(b, 0)), border.size())
	var demand := ceili(entry.cells.size() * 1.5)
	var attacked: bool = main.runtime.diplomacy.goal(foe) == a
	var desperate := attacked or int(counts.get(foe, 0)) > own * 1.08
	if demand > standard * (2 if desperate else 1) or demand >= own or demand > border.size():
		return []
	var cells: Array = entry.cells.duplicate()
	for cell in border:
		if not cells.has(cell):
			cells.append(cell)
			if cells.size() == demand:
				return cells
	return []


const AID := 8


# A signatory can recruit a willing AI. An independent player can volunteer
# for an AI pair. Never enrol a human on an AI's decision.
static func can_join(main, sponsor: int, helper: int) -> bool:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	if not enabled(rt) or not d._valid_faction(sponsor) or not d._valid_faction(helper):
		return false
	var foe := d.objective[sponsor]
	var partner := d.ally[sponsor]
	if foe < 0 or helper == foe or d.helper(sponsor) >= 0 or d.has_ally(helper) or d.has_pending_for(helper):
		return false
	if rt.contest != null and rt.ai_state.is_ai(helper) and rt.contest.conflicts(helper, sponsor, foe):
		return false
	if d.remaining(sponsor, main.match_tick) < 600 or not main._diplomacy_faction_alive(helper):
		return false
	for side in [sponsor, partner]:
		if d.proposal_blocked(side, helper, main.match_tick) or d.proposal_blocked(helper, side, main.match_tick):
			return false
		if d.goodwill[helper][side] < 0 or d.goodwill[side][helper] < 0:
			return false
	var counts: Dictionary = rt.battlefield.owner_counts
	var threatened := d.goal(foe) in [sponsor, partner, helper]
	var leader := int(counts.get(foe, 0))
	var peak := 0
	for id in rt.faction_count:
		if main._diplomacy_faction_alive(id):
			peak = maxi(peak, int(counts.get(id, 0)))
	return threatened or (leader == peak and leader >= maxi(1, int(counts.get(helper, 0))) * 1.15)


static func relief_options(main, f: int) -> Array[Dictionary]:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	if d.support[f] >= 0 or d.has_pending_for(f):
		return []
	var recruit := d.has_ally(f)
	var result: Array[Dictionary] = []
	for other in d.faction_count:
		var a := f if recruit else other
		var h := other if recruit else f
		if not rt.ai_state.is_ai(other) or not can_join(main, a, h):
			continue
		if not recruit and (a > d.ally[a] or not rt.ai_state.is_ai(d.ally[a])):
			continue
		var priority := float(rt.battlefield.owner_counts.get(other, 0)) + 100 * int(d.goodwill[f][other])
		if d.goal(d.goal(a)) == h:
			priority += 1000
		result.append({"sponsor": a, "helper": h, "foe": d.goal(a), "priority": priority})
	result.sort_custom(func(a, b): return a.priority > b.priority)
	return result


static func join(main, f: int, a: int, h: int, foe: int, actor: int) -> bool:
	var rt = main.runtime
	if not rt.formal_mode or main.is_game_over or main.is_simulation_frozen() or main._restore_barrier_active:
		return false
	if f not in [a, h] or not main._actor_allowed(f, actor) or not can_join(main, a, h):
		return false
	var d: DiplomacyState = rt.diplomacy
	if d.goal(a) != foe:
		return false
	if f == a and not rt.ai_state.is_ai(h):
		return false
	if f == h and (not rt.ai_state.is_ai(a) or not rt.ai_state.is_ai(d.ally[a])):
		return false
	if f != rt.human_faction and d.ally[a] == rt.human_faction:
		return false
	d.support[h] = a
	for side in [a, d.ally[a]]:
		d.remember(side, h, 1)
	main._war_review_record("diplomacy", h, "relief", a,
		{"phase": "relief", "partner": a, "other": d.ally[a], "objective": foe})
	main._on_scores_changed(main.current_score_counts)
	main._confirm_player_action(f, actor, "联军")
	return true


static func aid_cost(rt, f: int) -> int:
	const Build = preload("res://scripts/CourtBuild.gd")
	if rt.human_faction != f:
		return AID
	var fee := AID - Build.aid_discount(rt.formal_config)
	if Build.active(rt.formal_config.get("training", {})) == Build.FORTRESS:
		fee += rt.contest.evolution.aid_fee()
	return fee


static func send_aid(main, f: int, target: int, actor: int) -> bool:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	if not rt.formal_mode or not enabled(rt) or main.is_game_over or main.is_simulation_frozen() or main._restore_barrier_active:
		return false
	if not d.are_allies(f, target) or d.supplied[f] or not main._actor_allowed(f, actor):
		return false
	if d.terms[f].mutual and d.ally[f] != target:
		return false
	var fs = rt.fire_system
	if fs.inventory[target] + AID > fs.inventory_cap() or not rt.development.reserve.spend(f, aid_cost(rt, f)):
		return false
	# Synchronous debit and credit. FireSystem.add accounts for accepted fire.
	fs.add(target, AID)
	if f == rt.human_faction and rt.formal_config.get("training", {}).get("evolved", false) and rt.contest.evolution.aid_fee() > 0:
		rt.contest.evolution.state.aid = true
	d.supplied[f] = true
	d.terms[f].aid = mini(d.terms[f].aid + 1, DiplomacyState.MAX_TICK)
	d.remember(target, f, 1)
	d.joint_changed.emit()
	if is_instance_valid(main.battle_fx):
		main.battle_fx.aid_transfer(f, target)
	main._war_review_record("diplomacy", f, "aid", target, {"phase": "aid", "partner": target, "fire": AID})
	main._confirm_player_action(f, actor, "驰援")
	return true


static func coordinate(main, f: int) -> void:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	var actor := int(FactionAIState.Controller.AI)
	# Let the first exchange play out before an AI recruits a third party.
	if d.objective[f] >= 0 and d.ally[f] != rt.human_faction and d.helper(f) < 0 \
			and main.match_tick - d.alliance_started_tick[f] >= DiplomacyState.SALVO_PERIOD:
		var options := relief_options(main, f)
		if not options.is_empty():
			var pick := options[0]
			join(main, f, f, pick.helper, pick.foe, actor)
	if not d.terms[f].mutual and not d.supplied[f] and d.joint[f].risk < 0 and rt.development.reserve.balance(f) >= AID * 2:
		for other in d.group(f):
			var dry: bool = d.goal(f) >= 0 and rt.fire_system.inventory[other] == 0 and d.goodwill[f][other] >= 0
			if other != f and (dry or d.objective.has(other)) and rt.fire_system.inventory[other] < AID:
				send_aid(main, f, other, actor)
				break


# A conditional reward from the two signatories, never inherited enemy
# land. Quote both borders before transferring so the first payment cannot
# create a new contact and trigger a second payment.
static func settle_relief(main, side: int, defeated: int) -> void:
	var d: DiplomacyState = main.runtime.diplomacy
	var h := d.helper(side)
	if h < 0 or d.goal(side) != defeated or d.remaining(side, main.match_tick) <= 0:
		return
	var field = main.runtime.battlefield
	var grants := {}
	for payer in [side, d.ally[side]]:
		var border: Array = main._diplomacy_border_cells(payer, h)
		var cap := mini(2, int(field.owner_counts.get(payer, 0)) - 1)
		if cap > 0 and not border.is_empty():
			grants[payer] = border.slice(0, cap)
	for payer in grants:
		var amount: int = field.transfer_cells(grants[payer], payer, h)
		if amount > 0:
			main._war_review_record("diplomacy", payer, "reward", h,
				{"phase": "reward", "partner": h, "cells": amount, "objective": defeated})


static func update(main) -> void:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	d.orders.clear()
	d.holding.clear()
	var tick: int = main.match_tick
	for f in d.faction_count:
		var foe := d.goal(f)
		if foe < 0:
			continue
		var ally := d.ally_of(f)
		if d.remaining(f, tick) == 0:
			if d.support[f] >= 0:
				continue
			d.break_alliance(f, tick, false, 0)
			d.set_proposal_block(f, ally, tick + REPEAT_BLOCK)
			d.set_proposal_block(ally, f, tick + REPEAT_BLOCK)
			main._war_review_record("diplomacy", f, "campaign_end", ally,
				{"phase": "campaign_end", "partner": ally, "objective": foe})
			main._on_scores_changed(main.current_score_counts)
			continue

		var gun = rt.turrets.get(f)
		var enemy = rt.turrets.get(foe)
		if not is_instance_valid(gun) or not is_instance_valid(enemy) or gun.is_destroyed or enemy.is_destroyed:
			continue
		var start := d.alliance_started_tick[d.host(f)]
		var elapsed := tick - start
		var phase := elapsed % DiplomacyState.SALVO_PERIOD
		# Withhold the primary's draw, leaving real inventory available for
		# other guns and manual orders. Never save for a volley past expiry.
		var until_lock := posmod(ALIGN - phase, DiplomacyState.SALVO_PERIOD)
		if until_lock > 0 and until_lock <= SAVE_FIRE + ALIGN and elapsed + until_lock >= DiplomacyState.SALVO_PERIOD \
				and d.remaining(f, tick) > until_lock:
			d.holding[f] = gun.get_instance_id()
		if phase >= DiplomacyState.SALVO_TICKS:
			continue
		var heading: float = gun.global_position.angle_to_point(enemy.global_position)
		var weight := clampf(float(mini(phase, DiplomacyState.SALVO_TICKS - phase)) / ALIGN, 0.0, 1.0)
		# First salvo opens a lane. Once the joint guns have ranged in, trade
		# capture for a direct shot only during the fully aligned part.
		var siege := elapsed >= DiplomacyState.SALVO_PERIOD and weight >= 1.0
		var spread := 0.075
		if siege:
			var distance: float = gun.global_position.distance_to(enemy.global_position)
			spread = minf(spread, GameConfig.TURRET_HIT_RADIUS * 0.60 / maxf(1.0, distance))
		d.orders[f] = {"gun": gun.get_instance_id(), "angle": heading + spread * sin(TAU * phase / DiplomacyState.SALVO_TICKS),
			"weight": weight, "siege_start": start if siege else -1}
	# Evaluate after rebuilding all hold flags so seat order cannot affect aid.
	for f in d.faction_count:
		if d.terms[f].mutual:
			DiplomacyState.Terms.deliver(main, f)
