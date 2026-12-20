extends "res://scripts/tests/FieldOrdersTestRunner.gd"

const Rules = preload("res://scripts/TreatyTerms.gd")


func _run() -> void:
	_t = TestAssert.new()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		await _mutual_aid()
	if await _boot(MapRules.HEXAGON_6, "command", 3):
		await _extension()
	if await _boot(MapRules.OCTAGON_8, "command"):
		_constraints()
	if await _boot(MapRules.HEXAGON_6, "spectate"):
		_ai_pair()
	if await _boot(MapRules.CLASSIC_PLAINS, "command"):
		var d: DiplomacyState = _main.runtime.diplomacy
		d.activate_alliance(0, 2, 0, 0)
		_t.that(not Rules.agree(_main, 0, 2, "peace", Orders.HUMAN, 0), "classic unchanged")
	await _dispose_main()
	_t.report("TreatyTermsTest")
	quit(0 if _t.failures.is_empty() else 1)


func _mutual_aid() -> void:
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	var start: int = _main.match_tick
	d.activate_alliance(0, 2, start, 900, 1)
	var w = _panel().field_orders
	_click_gun(2)
	_t.that(w.discuss.is_visible_in_tree(), "direct negotiation")
	w.discuss.pressed.emit()
	_t.that(w.negotiating and not w.raid.visible and w.treaty_buttons.peace.disabled, "peace respects lock")
	w.treaty_buttons.mutual.pressed.emit()
	_t.that(not d.terms[0].mutual and w.intent == "mutual", "preview only")
	_t.that(not Rules.agree(_main, 2, 0, "mutual", Orders.AI, start), "AI cannot enrol player")
	_t.that(not Rules.agree(_main, 0, 2, "mutual", Orders.AI, start), "actor checked")
	_t.that(not Rules.agree(_main, 0, 2, "mutual", Orders.HUMAN, start - 1), "stale offer refused")
	w.treaty_buttons.mutual.pressed.emit()
	_t.that(d.terms[0].mutual and d.terms[2].mutual and not d.supplied[0], "both agree without spending")
	w.close()
	await _roundtrip()
	rt = _main.runtime
	d = rt.diplomacy
	_t.that(d.terms[0].mutual and d.terms[2].mutual, "mutual pact survives save")
	var fs = rt.fire_system
	var bank = rt.development.reserve
	while fs.draw(2):
		pass
	bank.set_initial_balance(0, 7)
	_main._tick_diplomacy()
	_t.that(not d.supplied[0] and bank.balance(0) == 7, "no debt")
	bank.set_initial_balance(0, 16)
	fs.set_reserve_target(2, 256)
	_main._tick_diplomacy()
	_t.that(not d.supplied[0], "respect manual hold")
	fs.set_reserve_target(2, 0)
	_main.match_tick = start + 280
	_main._tick_diplomacy()
	_t.that(not d.supplied[0] and d.holding.has(2), "respect campaign hold")
	_main.match_tick = start + 372
	_main._tick_diplomacy()
	_t.that(d.supplied[0] and bank.balance(0) == 8 and fs.inventory[2] == 8, "real paid delivery")
	_t.that(fs.conservation_gap(2) == 0 and d.terms[0].aid == 1 and d.goodwill[2][0] == 1, "ledger and credit")
	while fs.draw(2):
		pass
	while fs.draw(0):
		pass
	bank.set_initial_balance(2, 8)
	_main._tick_diplomacy()
	_t.that(bank.balance(0) == 8 and fs.inventory[2] == 0, "one payment only")
	_t.that(d.supplied[2] and bank.balance(2) == 0 and fs.inventory[0] == 8, "reciprocal payment")
	_t.that(not Rules.Campaign.send_aid(_main, 0, 2, Orders.HUMAN), "manual quota shared")
	d.on_faction_eliminated(1)
	_t.that(not d.terms[0].mutual and not d.terms[2].mutual and d.terms[2].aid == 1, "cleanup keeps history")


# Advance decision boundaries without combat while retaining every save sample.
func _advance_clock(to_tick: int) -> void:
	while _main.match_tick < to_tick:
		_main.match_tick += 1
		_main.game_elapsed_time = _main.match_tick / 60.0
		if _main.match_tick % BattleTelemetry.SAMPLE_INTERVAL_TICKS == 0:
			_main._observe_battle_tick()


func _extension() -> void:
	var d: DiplomacyState = _main.runtime.diplomacy
	var start: int = _main.match_tick
	d.activate_alliance(3, 1, start, 900, 0)
	_advance_clock(start + 2699)
	_main._tick_diplomacy()
	_t.that(not Rules.agree(_main, 3, 1, "renew", Orders.HUMAN, start), "too early")
	_advance_clock(start + 2700)
	_t.that(not Rules.agree(_main, 3, 1, "renew", Orders.HUMAN, start), "AI wants proof")
	_main.runtime.development.reserve.set_initial_balance(3, 16)
	_t.that(Rules.Campaign.send_aid(_main, 3, 1, Orders.HUMAN), "real contribution")
	Rules.ai_review(_main, 1)
	_t.that(d.terms[3].renewed == -1, "cannot auto-renew player")
	var p = _panel()
	p._refresh()
	var s = p.command_signals
	_t.that(s.report.get("kind") == "renew", "willing partner")
	_t.that(s.alert.is_visible_in_tree(), "narrow alert visible")
	for rect in _main._chamber_screen_rects():
		_t.that(not s.alert.get_rect().intersects(rect), "six-seat clearance")
	s.alert.button_down.emit()
	s.alert.pressed.emit()
	var w = p.field_orders
	_t.that(w.negotiating and w.focus_id == 1, "alert opens terms")
	w.treaty_buttons.renew.pressed.emit()
	_t.that(d.remaining(3, _main.match_tick) == 900, "no extension on preview")
	w.treaty_buttons.renew.pressed.emit()
	_t.that(d.remaining(3, _main.match_tick) == 2700 and d.remaining(1, _main.match_tick) == 2700, "symmetric clock")
	_t.that(d.alliance_started_tick[3] == start and d.supplied[3], "preserve start and supply")
	_t.that(not d.can_betray(3, start + 3299) and d.can_betray(1, start + 3300), "mutual guarantee")
	_t.that(not Rules.agree(_main, 3, 1, "peace", Orders.HUMAN, start), "cannot skip guarantee")
	w.close()
	_invalid_saves(d, start)
	await _roundtrip()
	d = _main.runtime.diplomacy
	_t.that(d.terms[3].renewals == 1 and d.supplied[3], "saved extension")
	_advance_clock(start + 3600)
	_main._tick_diplomacy()
	_t.that(d.has_ally(3) and d.remaining(3, _main.match_tick) == 1800, "survives former expiry")
	_advance_clock(start + 4600)
	_t.that(not Rules.agree(_main, 3, 1, "renew", Orders.HUMAN, start), "no repeated extension")
	var trust: int = d.goodwill[1][3]
	_t.that(Rules.agree(_main, 3, 1, "peace", Orders.HUMAN, start), "peace signed")
	_t.that(not d.has_ally(3) and d.terms[1].renewed == -1 and d.terms[3].peace == 1, "release and retain record")
	_t.that(d.betrayal_count[3] == 0 and d.goodwill[1][3] == trust, "no blame")
	_t.that(d.proposal_blocked(1, 3, _main.match_tick) and d.proposal_blocked(3, 1, _main.match_tick), "symmetric cooldown")
	await _roundtrip()
	d = _main.runtime.diplomacy
	_t.that(d.terms[3].peace == 1 and d.terms[1].renewals == 1 and not d.has_ally(3), "peace survives save")


func _invalid_saves(d: DiplomacyState, start: int) -> void:
	var block := d.export_state()
	var legacy := block.duplicate(true)
	legacy.erase("terms")
	var copy := DiplomacyState.new(6)
	_t.that(copy.import_state(legacy) and copy.terms[3] == Rules.fresh(), "older saves")
	_t.that(not d.compatible_terms(MapRules.CLASSIC_PLAINS), "map mismatch")
	for value in [null, {}, [], 42]:
		var bad := block.duplicate(true)
		bad.terms = value
		_t.that(not copy.import_state(bad), "bad layout")
	for field in ["aid", "peace", "renewals", "mutual", "renewed"]:
		var bad := block.duplicate(true)
		bad.terms[1][field] = "1"
		_t.that(not copy.import_state(bad), "strict " + field)
	block.terms[1].renewed += 1
	_t.that(not copy.import_state(block), "asymmetric extension")
	block.terms[3].renewed += 1
	_t.that(copy.import_state(block) and not copy.validate_against_match(start + 2700, [true,true,true,true,true,true]).ok, "future extension")


func _constraints() -> void:
	var d: DiplomacyState = _main.runtime.diplomacy
	var start: int = _main.match_tick
	d.activate_alliance(0, 1, start, 900, 2)
	d.support[4] = 1
	_main.match_tick += 2800
	d.joint[0].damage = 1
	_t.that(not Rules.agree(_main, 0, 1, "renew", Orders.HUMAN, start), "cannot extend a helper")
	_t.that(not Rules.agree(_main, 0, 1, "peace", Orders.HUMAN, start), "cannot dismiss a helper")
	_t.that(Rules.agree(_main, 0, 1, "mutual", Orders.HUMAN, start), "bilateral pledge")
	_main.runtime.development.reserve.set_initial_balance(0, 8)
	_t.that(not Rules.Campaign.send_aid(_main, 0, 4, Orders.HUMAN), "pledged aid not diverted")
	d.on_faction_eliminated(4)
	d.joint[1].risk = _main.match_tick
	_t.that(not Rules.agree(_main, 0, 1, "renew", Orders.HUMAN, start), "wavering partner declines")
	d.break_alliance(1, _main.match_tick, true, 1200)
	_t.that(not d.terms[0].mutual and d.betrayal_count[1] == 1, "betrayal clears promise and retains blame")
	_t.that(d.activate_alliance(0, 3, _main.match_tick, 900), "new truce")
	_t.that(not Rules.agree(_main, 0, 3, "peace", Orders.HUMAN, _main.match_tick), "truce protects receiver")
	_main.match_tick += 900
	_t.that(Rules.agree(_main, 0, 3, "peace", Orders.HUMAN, start + 2800), "end indefinite truce")


func _ai_pair() -> void:
	var d: DiplomacyState = _main.runtime.diplomacy
	var start: int = _main.match_tick
	d.activate_alliance(1, 2, start, 900, 0)
	_main.match_tick = start + 2700
	d.joint[2].damage = 4
	Rules.ai_review(_main, 1)
	_t.that(d.terms[1].renewed < 0, "both must accept")
	d.joint[1].damage = 1
	Rules.ai_review(_main, 1)
	_t.that(d.remaining(1, _main.match_tick) == 2700, "AI pair renews")
	_main.match_tick = start + 5400
	_main._tick_diplomacy()
	_t.that(not d.has_ally(1) and not d.has_ally(2) and d.terms[2].renewals == 1, "natural expiry")
