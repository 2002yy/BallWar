extends "res://scripts/tests/FieldOrdersTestRunner.gd"

const Joint = preload("res://scripts/JointOffensive.gd")


func _run() -> void:
	_t = TestAssert.new()
	_geometry()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		await _crossfire()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_betrayal()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_outsider()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_ai_warning()
	await _dispose_main()
	_t.report("JointOffensiveTest")
	quit(0 if _t.failures.is_empty() else 1)


func _geometry() -> void:
	var d := DiplomacyState.new(8)
	d.activate_alliance(0, 2, 0, 900, 7)
	var old := d.export_state()
	old.erase("joint")
	_t.that(d.import_state(old, 8) and d.joint[2] == Joint.fresh(), "old campaigns start at zero")
	Joint.hit(d, 0, 7, 3, 0, Vector2.RIGHT, 4, 30)
	_t.eq(Joint.hit(d, 0, 7, 3, 1, Vector2.LEFT, 4, 30), 4, "a single army cannot flank itself")
	_t.eq(Joint.hit(d, 2, 7, 4, 2, Vector2.UP, 4, 30), 4, "another turret")
	_t.eq(Joint.hit(d, 2, 7, 3, 3, Vector2.LEFT, 4, 30), 4, "parallel shots")
	_t.eq(Joint.hit(d, 2, 7, 3, 92, Vector2.UP, 4, 30), 4, "pair expired")
	d.support[5] = 0
	_t.eq(Joint.hit(d, 5, 7, 3, 182, Vector2.RIGHT, 4, 30), 5, "helper at the inclusive limit")
	_t.eq(Joint.hit(d, 4, 7, 3, 185, Vector2.DOWN, 4, 30), 4, "nonmember gains nothing")
	_t.eq(Joint.hit(d, 0, 7, 3, 302, Vector2.LEFT, 4, 30), 4, "breach expired")
	var bad := d.export_state()
	bad.joint[0].carry = 4
	_t.that(not DiplomacyState.validate_state(bad, 8).ok, "invalid carry")
	_t.that(not d.validate_against_match(80, []).ok, "no future hit")
	d.break_alliance(0, 950, true, 180)
	_t.that(d.joint[5] == Joint.fresh() and d.goodwill[5][0] < 0, "helper remembers betrayal, clears breach")


func _shell(f: int, dir: Vector2, amount: int) -> void:
	var b := Bullet.new()
	var gun: Turret = _main.runtime.turrets[7]
	b.diplomacy = _main.runtime.diplomacy
	b.faction_id = f
	b.direction = dir
	b.target_turrets = {_main.runtime.turret_roster.id_of(gun): gun}
	b.position = gun.global_position
	b.remaining_fire = amount
	_t.that(b._try_hit_enemy_turret(), "real projectile consumed")
	b.free()


func _crossfire() -> void:
	_t.that(_main.propose_alliance(0, 2, 1, 2, 7).accepted, "campaign")
	var before: int = _main.runtime.turrets[7].health
	_shell(0, Vector2.RIGHT, 3)
	_shell(2, Vector2.UP, 3)
	_t.eq(_main.runtime.turrets[7].health, before - 6, "three points banked")
	await _roundtrip()
	var d: DiplomacyState = _main.runtime.diplomacy
	_t.eq(d.joint[2].carry, 3, "partial bonus preserved")
	var current: int = _main.runtime.turrets[7].health
	_shell(0, Vector2.RIGHT, 1)
	_t.eq(_main.runtime.turrets[7].health, current - 2, "fourth point from partner")
	_t.eq(d.joint[2].breaks, 1, "no repeated breach during window")
	_shell(2, Vector2.UP, before)
	var report: Dictionary = _panel().joint_banner.receipt
	_t.that(report.get("joint_kill", false) and report.killer == 2, "joint victory")
	_t.eq(report.get("damage", -1), before, "overkill ignored")
	_t.that(d.goal(0) < 0 and d.joint[0] == Joint.fresh(), "settled once")
	await _roundtrip()


func _betrayal() -> void:
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	_t.that(_main.propose_alliance(0, 2, 1, 2, 7).accepted, "treaty")
	var w = _panel().field_orders
	_click_gun(2)
	_t.that(w.raid.visible and w.raid.disabled and not Orders.strike(_main, 0, 2, 1), "mutual lock")
	_main.match_tick += 1810
	_t.that(not Joint.weighs_betrayal(_main, 2, 0, false, true, true) and d.joint[2].risk >= 0, "first warning")
	_main.match_tick += 179
	_t.that(not Joint.weighs_betrayal(_main, 2, 0, false, true, true), "no instant betrayal")
	_t.that(not Joint.weighs_betrayal(_main, 2, 0, false, false, true) and d.joint[2].risk < 0, "recovery clears warning")
	Joint.weighs_betrayal(_main, 2, 0, false, true, true)
	_main.match_tick += 180
	_t.that(Joint.weighs_betrayal(_main, 2, 0, false, true, true), "sustained threat")
	_t.that(not Orders.strike(_main, 2, 0, 2), "AI cannot borrow player controls")
	var ammo: int = rt.fire_system.inventory[0]
	rt.fire_system.inventory[0] = 0
	_t.that(not Orders.strike(_main, 0, 2, 1) and d.has_ally(0), "empty gun")
	rt.fire_system.inventory[0] = ammo
	w.refresh()
	w.raid.pressed.emit()
	_t.that(w.armed and d.has_ally(0), "preview is private")
	_t.that(d.preparing_gun == rt.turrets[0].get_instance_id(), "holds only the primary")
	rt.turrets[0]._tick_inventory_fire(0.75)
	_t.eq(rt.fire_system.inventory[0], ammo, "automatic fire cannot drain preview")
	w.close()
	_t.that(not w.armed and d.has_ally(0) and d.preparing_gun == 0, "cancel")
	_click_gun(2)
	w.raid.pressed.emit()
	w.raid.button_down.emit()
	w.raid.pressed.emit()
	_t.that(d.has_ally(0), "short tap ignored")
	w.raid.button_down.emit()
	w.hold_start -= 700
	w.raid.pressed.emit()
	_t.that(not d.has_ally(0) and d.goodwill[2][0] < 0 and d.betrayal_count[0] == 1, "betrayal recorded")
	_main._tick_diplomacy()
	_t.that(d.orders.get(0, {}).get("sector", false) and d.sector.enemy == 2, "retarget former ally")
	_t.eq(d.preparing_gun, 0, "release on raid")
	_t.eq(rt.fire_system.inventory[0], ammo, "no free ammo")
	_t.that(not Orders.strike(_main, 0, 2, 1), "cannot duplicate")


func _ai_warning() -> void:
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	d.activate_alliance(0, 2, _main.match_tick, 900, 7)
	var sides := []
	for f in 8:
		sides.append({"territory_cells": 600 if f == 0 else 300, "health_total": 150, "health_max_total": 180})
	var snapshot := BattleSnapshot.create(_main.match_tick, 60, false, sides)
	rt.development.reserve.set_initial_balance(2, 24)
	rt.fire_system.inventory[0] = 0
	_main._maybe_ai_diplomacy(2, snapshot)
	_t.that(d.supplied[2] and rt.fire_system.inventory[0] == 8, "AI proactively supplies a dry gun")
	_main.match_tick += 1800
	_main._maybe_ai_diplomacy(2, snapshot)
	_t.that(d.joint[2].risk == _main.match_tick and d.has_ally(0), "actual AI warning")
	_t.that(Orders.aid_reason(_main, 0, 2).contains("动摇"), "wavering AI stops aid")
	_click_gun(2)
	var w = _panel().field_orders
	_t.that(w.warning.text.contains("扩张"), "visible motive")
	w.raid.pressed.emit()
	_t.that(d.preparing_side == 0, "preview during warning")
	_main.match_tick += 180
	_main._maybe_ai_diplomacy(2, snapshot)
	_t.that(not d.has_ally(0) and d.betrayal_count[2] == 1 and d.preparing_gun == 0, "AI can strike first")


func _outsider() -> void:
	_main.propose_alliance(0, 2, 1, 2, 7)
	_shell(0, Vector2.UP, 2)
	_shell(2, Vector2.LEFT, 4)
	_shell(4, Vector2.DOWN, _main.runtime.turrets[7].health)
	var report: Dictionary = _panel().joint_banner.receipt
	_t.that(not report.get("joint_kill", true) and report.killer < 0, "third-party kill never credited")
