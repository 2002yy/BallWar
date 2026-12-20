extends "res://scripts/tests/AllianceCampaignTestRunner.gd"

const Court = preload("res://scripts/RoyalCourt.gd")


func _config(map_id: String, mode: String, human: int = 0) -> Dictionary:
	var cfg := super._config(map_id, mode, human)
	cfg.scenario = Court.MODE
	return cfg


func _run() -> void:
	_t = TestAssert.new()
	_t.that(not FormalMatchConfigScript.validate(_config(MapRules.CENTRAL_CITADEL, "command")).ok, "no hidden game on old map")
	_t.that(not FormalMatchConfigScript.validate(_config(MapRules.ROYAL_COURT, "spectate")).ok, "command only")
	_deal()
	for solo in [false, true]:
		var ok := await _boot(MapRules.ROYAL_COURT, "command", 2)
		_t.that(ok, "royal court opens")
		if ok:
			await _battle(solo)
	await _dispose_main()
	_t.report("RoyalCourtTest")
	quit(0 if _t.failures.is_empty() else 1)


func _deal() -> void:
	var seats := {}
	for seed_id in 48:
		var court := Court.new({"scenario": Court.MODE, "seed": seed_id})
		_t.that(court.roles[0] == Court.LORD and court.roles.count(Court.GUARD) == 2 \
			and court.roles.count(Court.REBEL) == 3 and court.roles.count(Court.CLAIMANT) == 1, "deal")
		var heir: int = court.roles.find(Court.CLAIMANT)
		seats[heir] = true
		for f in range(1, 7):
			_t.eq(court.visible_role(f, 0, true), "未明", "hidden before defeat")
			_t.eq(court.visible_role(f, f, true), court.roles[f], "own role")
			_t.eq(court.visible_role(f, 0, false), court.roles[f], "flip on defeat")
		_t.that(not court.save().has("roles"), "no serialized deck")
		_t.that(court.conflicts(heir, 1, 0), "protects city before two gates")
		court.owners = [heir, heir, -1]
		_t.that(not court.conflicts(heir, 1, 0), "can press attack after two gates")
		_t.eq(court.decide(true, []).winners.size(), 3, "dead claimant cannot win")
		_t.eq(court.decide(true, [heir]).winners, [heir], "fall before rebel elimination")
		_t.eq(court.decide(false, [0, heir]).winners.size(), 3, "fallen guards included")
		court.owners = [heir, 0, -1]
		_t.that(court.roles.find(Court.REBEL) in court.decide(true, [heir]).winners, "dead rebels win with one gate")
		court.free()
	_t.eq(seats.size(), 6, "all outer seats can be claimant")


func _battle(solo: bool) -> void:
	var rt = _main.runtime
	var c = rt.contest
	var field = rt.battlefield
	var me := 2
	var heir: int = c.roles.find(Court.CLAIMANT)
	var deck: Array = c.roles.duplicate()
	_t.eq(field.neutral_count, 75, "three neutral buffer zones")
	_t.eq(field.fortress.wall_count(), 16, "one ring")
	_t.that(_main.get_diplomacy_proposal_terms(2, 1, 1, 0).ok, "seven-seat siege offer")
	var guard_id: int = c.roles.find(Court.GUARD)
	var rebel_id: int = c.roles.find(Court.REBEL)
	c._commit(rebel_id, 0, _main.match_tick)
	_t.eq(c._choose(rt, guard_id, Court.RESET), rebel_id, "guard answers public siege")
	c.roles[rebel_id] = Court.GUARD
	_t.eq(c._choose(rt, guard_id, Court.RESET), rebel_id, "a bluff looks identical")
	c.roles[rebel_id] = Court.REBEL
	c.times[rebel_id] = -Court.RESET
	c.sieges[rebel_id] = 0
	c.targets[rebel_id] = -1
	_t.that(not c.command(_main, me), "no self order")
	for f in range(1, 7):
		_t.eq(rt.turrets[f].health, rt.turrets[0].health, "equal health")
		var start: Vector2 = field.to_local(rt.turrets[f].global_position)
		var end := Vector2.ONE * 36 * float(field.cell_size)
		var gate: int = field.fortress.first_contact(start, end - start).get("wall_id", -1)
		_t.that(field.fortress.is_wall_breakable(gate), "breakable gate on each attack lane")
		var adjacent: Vector2 = field.to_local(rt.turrets[1 + f % 6].global_position)
		_t.eq(field.fortress.first_contact(start, adjacent - start).wall_id, 0, "outer route")
	for i in 3:
		var rect: Rect2i = MapRules.COURT_GATES[i]
		_t.eq(Court.gate_at(rect.position), i, "clickable gate")
		for n in 5:
			field.claim_cell(rect.position + Vector2i(n % 3, n / 3), heir)
			c.measure(field, rt.turret_roster.live_factions())
			_t.eq(c.owners[i], heir if n == 4 else -1, "strict majority")
		field.claim_cell(rect.position, 0)
		c.measure(field, rt.turret_roster.live_factions())
		_t.eq(c.owners[i], -1, "one cell breaks control")
		if i < 2:
			field.claim_cell(rect.position, heir)
	_t.that(c.command(_main, 7), "gate command")
	_t.that(not c.command(_main, 0), "shared cooldown")
	for step in 4:
		await physics_frame
	_t.eq(c.owners.count(heir), 2, "holds two")
	var bad: Dictionary = c.save()
	bad.times[me] = _main.match_tick + 1
	_t.that(not Court.valid_court(bad, _main.match_tick), "future command rejected")
	if solo:
		var offer: Dictionary = _main.propose_alliance(1, me, 2, 1, 6)
		_t.that(offer.get("pending", false), "proposal to human")
		await _roundtrip()
		_t.eq(_main.get_diplomacy_pending_terms(1, me).get("objective", -1), 6, "seventh target restored")
		_t.that(_main.respond_alliance(1, me, true, 1).get("accepted", false), "accept siege")
		await _roundtrip()
		_t.eq(_main.runtime.diplomacy.goal(me), 6, "seven-seat treaty restored")
		_t.that(not _main.runtime.diplomacy.compatible_terms(MapRules.CENTRAL_CITADEL), "no siege in old citadel")
		rt = _main.runtime
		c = rt.contest
		_t.eq(c.roles, deck, "deal restored")
		_t.eq(c.targets[me], 7, "command restored")
		_t.eq(c.owners.count(heir), 2, "ownership derived from field")
		rt.turrets[0].take_damage(999)
	else:
		var guard: int = c.roles.find(Court.GUARD)
		rt.turrets[guard].take_damage(999)
		await physics_frame
		await physics_frame
		_t.that(not _main.is_game_over, "fallen guard observes")
		for f in 7:
			if c.roles[f] == Court.REBEL:
				rt.turrets[f].take_damage(999)
	await physics_frame
	await physics_frame
	_t.that(_main.is_game_over, "terminal frame")
	var summary := preload("res://scripts/WarReviewSummary.gd").build(rt.war_review.records)
	_t.eq(summary.end.winners.size(), 1 if solo else 3, "team verdict in review")
	_t.that((heir if solo else 0) in summary.end.winners, "correct winner")
	_t.that(summary.end.teams.contains("禁卫"), "reveal")
