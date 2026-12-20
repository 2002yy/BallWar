extends "res://scripts/tests/FieldOrdersTestRunner.gd"


func _run() -> void:
	_t = TestAssert.new()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		await _campaign_fire()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_cooperation()
	if await _boot(MapRules.HEXAGON_6, "command"):
		_limits()
	await _dispose_main()
	_t.report("SiegeTest")
	quit(0 if _t.failures.is_empty() else 1)


func _campaign_fire() -> void:
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	var start := int(_main.match_tick)
	_t.that(d.activate_alliance(0, 2, start, 900, 1), "real primary pair")
	while _main.match_tick < start + 40:
		await physics_frame
	_t.eq(d.orders[0].siege_start, -1, "opening salvo captures normally")
	while _main.match_tick < start + 300:
		await physics_frame
	var gun: Turret = rt.turrets[0]
	_t.eq(d.holding.get(0), gun.get_instance_id(), "only the primary waits")
	rt.fire_system.add(0, 4)
	var before: int = rt.fire_system.inventory[0]
	gun._physics_process(0.0)
	_t.eq(rt.fire_system.inventory[0], before, "hold does not draw or invent fire")
	while _main.match_tick < start + 380:
		await physics_frame
	_t.that(not d.holding.has(0) and d.orders[0].siege_start == start, "second lock releases")
	var serial := -1
	for b in rt.bullet_pool.active_bullets:
		if b.faction_id == 0 and b.siege_start == start:
			serial = b.spawn_serial
	_t.that(serial >= 0, "inventory fired a real siege projectile")
	_t.eq(rt.fire_system.conservation_gap(0), 0, "fire conserved")
	await _roundtrip()
	rt = _main.runtime
	var found := false
	for b in rt.bullet_pool.active_bullets:
		if b.spawn_serial == serial:
			found = b.siege_start == start
	_t.that(found, "in-flight projectile restored with campaign identity")
	var disk := {"bullets": [{"siege_start": start}], "match_tick": start + 400, "map_id": MapRules.BRIDGEHEADS}
	for bad in [-1, "1", start + 300]:
		disk.bullets[0].siege_start = bad
		_t.that(not SaveGameCodec.validate_bullet_fire_fields(disk).ok, "bad start rejected")
	disk.bullets[0] = {"siege_start": start, "is_flood": true}
	_t.that(not SaveGameCodec.validate_bullet_fire_fields(disk).ok, "no flood bypass")


func _cooperation() -> void:
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	var w = _panel().field_orders
	var reserve: ReserveEconomy = rt.development.reserve
	d.activate_alliance(0, 4, _main.match_tick, 900, 1)
	var sides := []
	for f in 8:
		sides.append({"territory_cells": 300, "health_total": 150, "health_max_total": 180})
	var snapshot := BattleSnapshot.create(_main.match_tick, 60, false, sides)
	d.joint[4].damage = 36
	_main.match_tick += 1900
	_main._maybe_ai_diplomacy(4, snapshot)
	_main.match_tick += 600
	_main._maybe_ai_diplomacy(4, snapshot)
	_t.that(d.ally[4] == 0 and d.joint[4].risk < 0, "uneven contributions alone never prompt betrayal")
	reserve.set_initial_balance(0, 7)
	_click_gun(4)
	_t.that(w.supply.visible and w.supply.disabled, "no credit for sending aid")
	reserve.set_initial_balance(0, 16)
	w.refresh()
	var before: int = rt.fire_system.inventory[4]
	_t.that(not w.supply.disabled, "send aid directly from allied gun")
	w.supply.pressed.emit()
	_t.that(w.supply.disabled and d.supplied[0] and d.goodwill[4][0] > 0, "counts against treaty allowance and builds trust")
	w.supply.pressed.emit()
	_t.that(reserve.balance(0) == 8 and rt.fire_system.inventory[4] == before + 8, "no double-spend")
	_t.eq(rt.fire_system.conservation_gap(4), 0, "aid conserved")
	w.raid.pressed.emit()
	_t.that(w.armed and not w.supply.visible and not w.request.visible, "aid controls hidden during raid")


func _limits() -> void:
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	var start: int = _main.match_tick
	d.activate_alliance(0, 2, start, 900, 1)
	_main.match_tick = start + 300
	d.sector = {"side": 0, "enemy": 3, "start": _main.match_tick, "x": 10, "y": 10}
	_main._tick_diplomacy()
	_t.that(d.orders[0].sector and not d.holding.has(0) and d.holding.has(2), "manual sector interrupts saving")
	_main.match_tick = start + DiplomacyState.CAMPAIGN_TICKS - 30
	_main._tick_diplomacy()
	_t.that(d.holding.is_empty(), "no wait for nonexistent last volley")
	var board = rt.battlefield
	var gun = rt.turrets[1]
	var cell: Vector2i = board.world_to_cell(gun.global_position)
	var b := Bullet.new()
	b.setup(0, gun.global_position, Vector2.DOWN, board)
	b.activate()
	b.fire_weight = 4
	b.remaining_fire = 4
	b.diplomacy = d
	b.siege_start = start
	b.step_tick(0.001)
	_t.that(board.owner_at(cell) == 1 and b.remaining_fire == 4, "bypass leaves hostile land intact")
	b.global_position = board.to_global(Vector2(board.grid_size * board.cell_size * 0.5, 0.1))
	b.direction = Vector2.UP
	b.step_tick(MatchClock.STEP_SECONDS)
	_t.eq(b.siege_start, -1, "rebound ends siege")
	b.siege_start = start
	d.break_alliance(0, _main.match_tick, false, 0)
	d.activate_alliance(0, 3, _main.match_tick, 900, 1)
	b.global_position = gun.global_position
	b.last_cell = Vector2i(-1, -1)
	var fire := b.remaining_fire
	b.step_tick(0.001)
	_t.that(b.siege_start == -1 and b.remaining_fire == fire - 1, "replacement treaty restores ordinary capture")
	b.siege_start = start
	b.setup(3, Vector2.ZERO, Vector2.RIGHT, board)
	_t.eq(b.siege_start, -1, "pool reuse clears siege")
	b.free()
