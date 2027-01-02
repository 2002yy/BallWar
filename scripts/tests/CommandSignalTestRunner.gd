extends "res://scripts/tests/FieldOrdersTestRunner.gd"


func _run() -> void:
	_t = TestAssert.new()
	if await _boot(MapRules.BRIDGEHEADS, "command", 5):
		await _policy()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_signals()
		_feedback()
	if await _boot(MapRules.HEXAGON_6, "spectate"):
		_t.that(not _panel().command_signals.visible, "no player alerts in spectate")
	await _dispose_main()
	_t.report("CommandSignalTest")
	quit(0 if _t.failures.is_empty() else 1)


func _policy() -> void:
	var w = _panel().field_orders
	var rt = _main.runtime
	var before: int = rt.fire_system.inventory[5]
	_click_gun(5)
	_t.that(w.policy.is_visible_in_tree() and w.mode == Menu.Mode.OWN, "own gun has policy")
	w.policy.pressed.emit()
	_t.that(rt.fire_system.inventory[5] == before and rt.fire_system.available(5) == 0, "only withhold")
	_t.that(_main.is_faction_stockpiling(5) and not _main.is_faction_stockpiling(0), "player slot")
	_t.that(w.mode == Menu.Mode.CLOSED and _panel().command_signals.release_fire.is_visible_in_tree(), "one-click resume")
	await _roundtrip()
	_panel()._refresh()
	var s = _panel().command_signals
	_t.that(s.release_fire.is_visible_in_tree() and _main.is_faction_stockpiling(5), "policy survives restore")
	before = _main.runtime.fire_system.inventory[5]
	s.release_fire.pressed.emit()
	s.release_fire.pressed.emit()
	_t.that(not _main.is_faction_stockpiling(5) and _main.runtime.fire_system.inventory[5] == before, "resume idempotent")
	_click_gun(1)
	_panel().field_orders.policy.pressed.emit()
	_t.that(not _main.is_faction_stockpiling(5), "enemy cannot toggle fire")
	_panel().field_orders.close()


func _signals() -> void:
	var p = _panel()
	var s = p.command_signals
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	var t: int = _main.match_tick
	d.activate_alliance(1, 3, t, 900, 0)
	d.support[4] = 1
	p._refresh()
	_t.that(s.alert.is_visible_in_tree() and s.sources == [1, 3, 4], "attackers include helper")
	for rect in _main._chamber_screen_rects():
		_t.that(not s.alert.get_rect().intersects(rect), "alert clears chamber")
	s.alert.button_down.emit()
	d.activate_alliance(0, 2, t, 900, 7)
	d.joint[2].risk = t
	d.joint[2].runaway = 1
	s.alert.pressed.emit()
	_t.that(s.report.get("kind", "") == "risk" and s.report.hint.contains("扩张"), "motive takes priority")
	_t.that(p.field_orders.mode == Menu.Mode.CLOSED, "stale click discarded")
	s.alert.button_down.emit()
	s.alert.pressed.emit()
	_t.that(p.field_orders.focus_id == 2 and not p.field_orders.armed and d.are_allies(0, 2), "inspect only")
	p.field_orders.close()
	d.joint[2].risk = -1
	p._refresh()
	_t.that(s.report.get("kind", "") == "siege", "risk can subside")
	d.break_alliance(1, t, false, 0)
	rt.fire_system.inventory[2] = 0
	rt.development.reserve.set_initial_balance(0, 16)
	p._refresh()
	_t.that(s.report.is_empty(), "short chamber gap ignored")
	_main.match_tick += 60
	d.holding[2] = 1
	p._refresh()
	_t.that(s.report.is_empty(), "automatic wait is not a request")
	d.holding.clear()
	rt.fire_system.set_reserve_target(2, 256)
	p._refresh()
	_t.that(s.report.is_empty(), "manual reserve excluded")
	rt.fire_system.set_reserve_target(2, 0)
	p._refresh()
	_t.that(s.report.get("kind", "") == "aid" and s.report.id == 2, "affordable aid")
	s.alert.button_down.emit()
	s.alert.pressed.emit()
	_t.that(p.field_orders.supply.is_visible_in_tree() and rt.development.reserve.balance(0) == 16, "no implicit cost")
	p.field_orders.supply.pressed.emit()
	p.field_orders.close()
	p._refresh()
	_t.that(d.supplied[0] and rt.development.reserve.balance(0) == 8 and rt.fire_system.inventory[2] == 8, "paid aid")
	rt.fire_system.inventory[2] = 0
	p._refresh()
	_t.that(s.report.is_empty(), "one aid per pact")


func _feedback() -> void:
	var b = _panel().joint_banner
	var d: DiplomacyState = _main.runtime.diplomacy
	var t: int = _main.match_tick
	var id: int = _main.runtime.turret_roster.id_of(_main.runtime.turrets[7])
	d.joint[2].damage = 10
	b._sample_hits(d, 0, t)
	_t.that(b.impacts.is_empty(), "skip historical damage")
	DiplomacyState.Joint.hit(d, 0, 7, id, t, Vector2.RIGHT, 4, 100)
	b._sample_hits(d, 0, t)
	DiplomacyState.Joint.hit(d, 2, 7, id, t, Vector2.UP, 4, 100)
	b._sample_hits(d, 0, t)
	_t.that(b.impacts.has(id) and b.impacts[id].amount == 9 and b.impacts[id].breach, "real crossfire bonus")
	_t.that(b.impacts.has(id) and b.impacts[id].actors.size() == 2, "shared hit")
	_main.match_tick = t + 45
	DiplomacyState.Joint.hit(d, 0, 7, id, t + 45, Vector2.RIGHT, 4, 100)
	b._sample_hits(d, 0, t + 45)
	b._sample_hits(d, 0, t + 55)
	_t.that(b.impacts.has(id) and b.impacts[id].amount == 14, "follow-up contributes to the same volley")
	b._sample_hits(d, 0, t + 99)
	_t.that(b.impacts.is_empty(), "quiet after impact")
