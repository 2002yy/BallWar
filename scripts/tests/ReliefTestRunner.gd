extends "res://scripts/tests/AllianceCampaignTestRunner.gd"

const Relief = preload("res://scripts/AllianceCampaign.gd")


func _run() -> void:
	_t = TestAssert.new()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_map()
		await _reinforce()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_volunteer()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_reward()
	_termination()
	await _dispose_main()
	_t.report("ReliefTest")
	quit(0 if _t.failures.is_empty() else 1)


func _map() -> void:
	var rt = _main.runtime
	var field = rt.battlefield
	var old := MapDefinition.partition_cells(MapDefinition.SHAPE_OCTAGON_8, 60, 8)
	var part := MapDefinition.bridgeheads(60)
	_t.eq(part.owners, field.owners, "actual board uses preview ownership")
	_t.eq(part.counts, old.counts, "each player keeps their original area")
	_t.eq(part.mask, old.mask, "same excluded cells")
	for f in 8:
		var contacts := []
		for other in 8:
			if _main.get_diplomacy_proposal_terms(f, other).ok:
				contacts.append(other)
		_t.that(contacts.has((f + 2) % 8) and contacts.has((f + 6) % 8), "both far flanks available")
		_t.eq(contacts.size(), 5, "five eligible neighbors at seat %d" % f)
		_t.eq(MapDefinition._faction_components(part.owners, part.mask, 60, f).size(), 2, "one outpost")
		_t.eq(rt.fire_system.epoch_base_inventory[f], 32, "equal fire")
	_t.that(MapDefinition.spawn_ownership_ok(MapDefinition.SHAPE_OCTAGON_8, 60, 8, part.owners), "own gun still on home soil")


func _reinforce() -> void:
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	var panel = _panel()
	_t.that(_main.propose_alliance(7, 6, 2, 2, 0).accepted, "attack incoming")
	panel._on_tab_pressed("diplomacy")
	var partners: Dictionary = panel._pact_buttons[panel._diplomacy_target]
	_t.that(partners[3].disabled and not partners[2].disabled and partners[7].disabled, "unavailable partners dimmed")
	partners[2].pressed.emit()
	panel._pact_buttons[panel._foe_choice][8].pressed.emit()
	panel._pact_buttons[panel._price_choice][2].pressed.emit()
	_t.that(panel._objective() == 7 and panel._bid() == 2, "direct target and price controls")
	panel._diplomacy_propose_btn.pressed.emit()
	_t.that(d.are_allies(0, 2) and d.goal(0) == 7, "reach across hostile flank")
	_t.that(panel._relief_options.size() > 1, "player has a choice")
	var initial := int(panel._relief_pick.get("helper", -1))
	panel._cycle_relief.emit_signal("pressed")
	var h := int(panel._relief_pick.get("helper", -1))
	_t.that(h >= 0 and h != initial, "cycle willing allies")
	if h < 0:
		return
	_t.that(not Relief.join(_main, 0, 0, h, 7, 2), "AI cannot sign for player")
	_t.that(not Relief.join(_main, 0, 0, h, 3, 1), "reject stale target")
	panel._relief_btn.emit_signal("pressed")
	_t.eq(d.support[h], 0, "player recruits chosen helper")
	_t.that(d.are_allies(0, h) and d.are_allies(h, 2) and d.are_allies(2, h), "mutual immunity")
	_t.that(not d.are_allies(h, 7) and not d.can_betray(h, 9999), "helper committed until close")
	_t.that(not Relief.join(_main, 0, 0, initial, 7, 1), "no fourth member")
	_t.that(not _main.get_diplomacy_proposal_terms(h, initial).ok, "helper cannot double sign")
	_t.that(not Relief.send_aid(_main, 0, h, 1), "no overdraft")
	var reserve: ReserveEconomy = rt.development.reserve
	reserve.set_initial_balance(0, 16)
	_t.that(not Relief.send_aid(_main, 0, 7, 1), "no enemy aid")
	_t.that(not Relief.send_aid(_main, 0, h, 2), "AI cannot spend human funds")
	var before: int = rt.fire_system.inventory[h]
	panel._refresh()
	panel._aid_buttons[h].emit_signal("pressed")
	_t.eq(reserve.balance(0), 8, "one reserve payment")
	_t.eq(rt.fire_system.inventory[h], before + 8, "gun receives fire")
	_t.eq(rt.fire_system.conservation_gap(h), 0, "aid fully accounted")
	_t.eq(d.goodwill[h][0], 1, "recipient remembers donor")
	_t.eq(d.goodwill[2][h], 1, "signatories remember helper")
	var snap_allies: Array = _main.battle_snapshot().faction(h).get("allies", [])
	_t.that(0 in snap_allies and 2 in snap_allies, "AI sees both friendly seats")
	var bad := d.export_state()
	bad.support[initial] = 2
	_t.that(not DiplomacyState.validate_state(bad).ok, "reject duplicate helper on opposite signatory")
	bad = d.export_state()
	bad.goodwill[0][h] = 99
	_t.that(not DiplomacyState.validate_state(bad).ok, "reject invalid goodwill")
	var start := d.alliance_started_tick[0]
	await _roundtrip()
	d = _main.runtime.diplomacy
	_t.eq(_main.runtime.map_id, MapRules.BRIDGEHEADS, "map restored")
	_t.that(d.helper(2) == h and d.goodwill[h][0] == 1, "restored support and memory")
	_t.that(not Relief.send_aid(_main, 0, 2, 1), "cannot repeat grant after continue")
	_main.match_tick = start + 50
	_main._tick_diplomacy()
	_t.that(d.orders.has(0) and d.orders.has(2) and d.orders.has(h) and d.goal(h) == 7, "all three on same phase")
	_main.match_tick = start + 901
	_main._tick_diplomacy()
	_t.that(_main.betray_alliance(0, 1).ok, "signatory leaves")
	_t.that(not d.has_ally(h) and d.goal(h) < 0 and not d.orders.has(h), "no orphan helper")
	_t.that(d.goodwill[h][0] == -1 and d.goodwill[2][0] == -2, "grudge offset by past aid")
	var snap = _main.battle_snapshot()
	var verdict := Relief.evaluate({"score": 0.5}, snap, d, 0, h, 7)
	d.goodwill[h][0] = 0
	var neutral := Relief.evaluate({"score": 0.5}, snap, d, 0, h, 7)
	_t.that(verdict.score < neutral.score, "memory changes same offer")


func _volunteer() -> void:
	var d: DiplomacyState = _main.runtime.diplomacy
	d.activate_alliance(1, 2, 0, 900, 5)
	_t.that(not Relief.can_join(_main, 1, 0), "no mob against equal peaceful rival")
	d.activate_alliance(5, 6, 0, 900, 2)
	_t.that(not Relief.join(_main, 1, 1, 0, 5, 2), "AI cannot conscript player")
	_t.that(Relief.join(_main, 0, 1, 0, 5, 1), "player volunteers against attackers")
	_kill_faction(1)
	_t.that(not d.has_ally(0) and not d.has_ally(2), "host loss dissolves group")


func _reward() -> void:
	var d: DiplomacyState = _main.runtime.diplomacy
	var field = _main.runtime.battlefield
	d.activate_alliance(0, 2, 0, 900, 7)
	d.activate_alliance(7, 6, 0, 900, 0)
	_t.that(Relief.join(_main, 0, 0, 1, 7, 1), "aid promised on victory")
	var before: Dictionary = field.owner_counts.duplicate()
	_kill_faction(7)
	_t.eq(field.owner_counts[0], before[0] - 2, "first signatory pays")
	_t.eq(field.owner_counts[2], before[2] - 2, "second signatory pays")
	_t.eq(field.owner_counts[1], before[1] + 4, "supporter receives four cells")
	_t.eq(field.owner_counts[7], before[7], "defeated land untouched")
	_t.that(not d.has_ally(0) and d.group(1).size() == 1, "victory closes relief")
	Relief.settle_relief(_main, 0, 7)
	_t.eq(field.owner_counts[1], before[1] + 4, "no repeat reward")


func _termination() -> void:
	var d := DiplomacyState.new(8)
	d.activate_alliance(0, 2, 0, 900, 6)
	d.support[1] = 2
	d.add_pending(3, 4, 400, [Vector2i(1, 1)], 1)
	d.on_faction_eliminated(1)
	_t.that(d.pending.is_empty() and d.are_allies(0, 2) and d.helper(2) == -1, "helper loss preserves pair but clears stale proposals")
	var old := d.export_state()
	for key in ["support", "supplied", "goodwill"]:
		old.erase(key)
	_t.that(d.import_state(old, 8) and d.goodwill[0][2] == 0, "V07-6 compatibility")
