extends RefCounted

# Six/eight-seat diplomacy. One partner, one explicit common adversary.
# A campaign redirects existing gun time. It grants neither shots nor damage.
const FIRST_TICK := 1500
const REVIEW_INTERVAL := GameConfig.DIPLOMACY_AI_PROPOSAL_FAIL_COOLDOWN_TICKS
const REPEAT_BLOCK := 1200


static func enabled(rt) -> bool:
	return rt.map_id in [MapRules.HEXAGON_6, MapRules.OCTAGON_8]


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
	var score := float(result.score) + adjustment
	var accept := score >= GameConfig.DIPLOMACY_AI_ACCEPT_THRESHOLD
	var why := "愿意牵制强敌" if adjustment >= 0.1 else "开价合适"
	if not accept:
		if state.betrayal_count[a] > 0:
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
			var power := int(snap.faction(id).territory_cells)
			# Counter an attack on either potential signatory. Prefer a new
			# front to joining a pile-on unless the leader is far ahead.
			if state.objective[id] in [f, b]:
				power += own / 3
			elif state.has_ally(id):
				power += own / 12
			power -= state.objective.count(id) * own / 6
			if power > danger:
				danger = power
				foe = id
		if foe < 0 or danger < own * 1.045:
			continue
		# Bid from our own exposure and the price of peace, without
		# consulting the receiver's willingness to accept.
		var tier := 1
		if state.objective[foe] == f or state.betrayal_count[f] > 0:
			tier = 2
		elif danger < own * 1.12 and state.proposal_block_until[f][b] == 0:
			tier = 0
		var count := price(int(terms["count"]), tier, mini(terms.eligible.size(), own - 1))
		var score := float(danger - count * 2) / maxi(1, own) + minf(0.2, terms.eligible.size() * 0.005)
		score -= 0.2 * state.betrayal_count[b]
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
	var attacked: bool = main.runtime.diplomacy.objective[foe] == a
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


static func update(main) -> void:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	d.orders.clear()
	var tick: int = main.match_tick
	for f in d.faction_count:
		var foe := d.objective[f]
		if foe < 0:
			continue
		var ally := d.ally_of(f)
		if d.remaining(f, tick) == 0:
			d.break_alliance(f, tick, false, 0)
			d.set_proposal_block(f, ally, tick + REPEAT_BLOCK)
			d.set_proposal_block(ally, f, tick + REPEAT_BLOCK)
			main._war_review_record("diplomacy", f, "campaign_end", ally,
				{"phase": "campaign_end", "partner": ally, "objective": foe})
			main._on_scores_changed(main.current_score_counts)
			continue
		var phase := (tick - d.alliance_started_tick[f]) % DiplomacyState.SALVO_PERIOD
		if phase >= DiplomacyState.SALVO_TICKS:
			continue
		var gun = rt.turrets.get(f)
		var enemy = rt.turrets.get(foe)
		if not is_instance_valid(gun) or not is_instance_valid(enemy) or gun.is_destroyed or enemy.is_destroyed:
			continue
		var heading: float = gun.global_position.angle_to_point(enemy.global_position)
		var weight := clampf(mini(phase, DiplomacyState.SALVO_TICKS - phase) / 12.0, 0.0, 1.0)
		d.orders[f] = {"gun": gun.get_instance_id(), "angle": heading + 0.075 * sin(TAU * phase / DiplomacyState.SALVO_TICKS), "weight": weight}
