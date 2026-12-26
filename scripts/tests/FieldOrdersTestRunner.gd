extends "res://scripts/tests/AllianceCampaignTestRunner.gd"

const Orders = preload("res://scripts/FieldOrders.gd")
const Menu = preload("res://scripts/ui/FieldDiplomacy.gd")


func _run() -> void:
	_t = TestAssert.new()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_upgrade()
		await _aid()
	if await _boot(MapRules.BRIDGEHEADS, "command", 5):
		await _assault(5, 6)
	if await _boot(MapRules.CLASSIC_PLAINS, "command"):
		_classic()
	if await _boot(MapRules.HEXAGON_6, "spectate"):
		_t.that(not Orders.allowed(_main, 0), "spectate cannot issue orders")
		var cfg := _config(MapRules.HEXAGON_6, "command")
		cfg.opening_volley = true
		_t.that(_main.start_formal_match(cfg), "deploy with opening fire")
		var cell := _border(0, 1)
		_t.that(Orders.direct(_main, 0, 1, cell), "can order a border attack before the first round")
		for step in 60:
			await physics_frame
		var rt = _main.runtime
		_t.eq(rt.fire_system.drawn_total[0], 0, "no premature fire")
		_t.eq(rt.diplomacy.sector.start, _main.match_tick, "no attack time lost during countdown")
		for step in 75:
			await physics_frame
		_t.that(rt.fire_system.drawn_total[0] > 0 and rt.diplomacy.orders[0].get("sector", false), "opening rounds follow border order")
	await _dispose_main()
	_t.report("FieldOrdersTest")
	quit(0 if _t.failures.is_empty() else 1)


func _click_at(pos: Vector2) -> void:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = pos
	_main._unhandled_input(ev)


func _click_gun(f: int) -> void:
	_click_at(_main.runtime.turrets[f].get_global_transform_with_canvas().origin)


func _upgrade() -> void:
	var w = _panel().field_orders
	var dev: DevelopmentState = _main.runtime.development
	_click_gun(0)
	_t.that(w.mode == Menu.Mode.OWN and w.upgrade.disabled and w.gather.visible, "short on materials")
	w.upgrade.pressed.emit()
	_t.eq(_main.runtime.turrets[0].upgrade_level, 0, "no credit")
	w.gather.pressed.emit()
	_t.eq(dev.mode(0), int(DevelopmentState.Mode.CONSTRUCTION), "switch collection from card")
	dev.construction.set_initial_balance(0, 100)
	w.refresh()
	_t.that(not w.upgrade.disabled and not w.gather.visible, "upgrade enabled")
	var hidden := []
	w.upgrade.visibility_changed.connect(func(): hidden.append(not w.upgrade.visible))
	w.refresh()
	_t.that(hidden.is_empty(), "refresh cannot hide a pressed upgrade button")
	w.upgrade.pressed.emit()
	w.upgrade.pressed.emit()
	_t.eq(dev.material_balance(0), 70, "one 30 material debit despite double click")
	_t.eq(_main.runtime.turrets[0].upgrade_level, 1, "clicked primary upgraded")
	_click_gun(0)
	w.upgrade.pressed.emit()
	_t.eq(dev.material_balance(0), 10, "second upgrade costs 60")
	_t.eq(_main.runtime.turrets[0].upgrade_level, 2, "maximum level")
	_t.that(w.upgrade.disabled and w.upgrade.text.contains("满级"), "cap shown")
	_click_gun(1)
	w.upgrade.pressed.emit()
	_t.eq(_main.runtime.turrets[1].upgrade_level, 0, "cannot upgrade enemy")
	w.close()
	dev.construction.set_initial_balance(0, 80)
	var cell: Vector2i = _main._find_default_construction_cell(0)
	_t.that(_main._try_build_auxiliary(0, cell, Orders.HUMAN), "build actual auxiliary")
	var aux = _main.runtime.combat_turrets.get(dev.auxiliary_id(0))
	if is_instance_valid(aux):
		_click_at(aux.get_global_transform_with_canvas().origin)
		_t.that(w.selected_gun == aux and w.title.text.contains("副炮"), "hit the exact auxiliary")
		w.upgrade.pressed.emit()
		_t.eq(aux.upgrade_level, 1, "auxiliary independently upgraded")
		_t.eq(_main.runtime.turrets[0].upgrade_level, 2, "main gun unchanged")
		w.close()


func _aid() -> void:
	var rt = _main.runtime
	var w = _panel().field_orders
	var reserve: ReserveEconomy = rt.development.reserve
	_t.that(not Orders.request_aid(_main, 0, 2), "no demand from a rival")
	_t.that(_main.propose_alliance(0, 2, 1, 2, 7).accepted, "signed")
	reserve.set_initial_balance(2, 15)
	_click_gun(2)
	_t.that(w.request.visible and w.request.disabled, "donor retains 8 reserve")
	w.request.pressed.emit()
	_t.eq(reserve.balance(2), 15, "no overdraft")
	reserve.set_initial_balance(2, 16)
	w.refresh()
	_t.that(not w.request.disabled, "eligible donor")
	_t.that(not Orders.request_aid(_main, 2, 0), "cannot pose as another commander")
	var before: int = rt.fire_system.inventory[0]
	w.request.pressed.emit()
	_t.eq(rt.fire_system.inventory[0], before + 8, "received actual fire")
	_t.eq(reserve.balance(2), 8, "AI paid its reserve")
	_t.eq(rt.fire_system.conservation_gap(0), 0, "ledger balanced")
	_t.that(rt.diplomacy.supplied[2] and w.request.disabled, "uses shared treaty allowance")
	reserve.set_initial_balance(2, 16)
	_t.that(not Orders.request_aid(_main, 0, 2), "second request rejected")
	var cell := _border(0, 1)
	_t.that(Orders.direct(_main, 0, 1, cell), "front during alliance")
	_main._tick_diplomacy()
	_t.that(not rt.diplomacy.orders[0].get("sector", false), "synchronized alliance salvo takes priority")
	await _roundtrip()
	_t.that(not Orders.request_aid(_main, 0, 2), "aid still spent after resume")
	_main.match_tick += 125
	_main._tick_diplomacy()
	_t.that(_main.runtime.diplomacy.orders[0].get("sector", false), "field order during gap")


func _border(me: int, enemy: int) -> Vector2i:
	var field = _main.runtime.battlefield
	var w = _panel().field_orders
	for x in field.grid_size:
		for y in field.grid_size:
			var cell := Vector2i(x, y)
			if Orders.on_border(field, cell, me, enemy) and w._hit(w._screen_cell(cell)) < 0:
				return cell
	_t.that(false, "missing test frontier")
	return Vector2i(-1, -1)


func _assault(me: int, enemy: int) -> void:
	var w = _panel().field_orders
	var cell := _border(me, enemy)
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	var point: Vector2 = w._screen_cell(cell)
	_t.eq(_main._construction_cell_at(point), cell, "rotated arena inverse")
	_t.that(not Orders.direct(_main, me, enemy, Vector2i(-1, -1)), "outside map")
	_t.that(not Orders.direct(_main, enemy, me, cell), "wrong actor")
	_click_at(point)
	_t.that(w.mode == Menu.Mode.FRONT and w.attack.visible and w.focus_id == enemy, "open front via map")
	_t.eq(w.target_cell, cell, "same cell")
	_t.that(d.sector.is_empty() and not w.card.get_global_rect().has_point(point), "preview only, target visible")
	w.close()
	_t.that(d.sector.is_empty(), "no command when dismissed")
	_click_at(point)
	var before: int = rt.fire_system.inventory[me]
	w.attack.pressed.emit()
	_t.that(not d.sector.is_empty() and w.mode == Menu.Mode.CLOSED, "command submitted")
	if d.sector.is_empty():
		return
	_t.eq(rt.fire_system.inventory[me], before, "no free shots or upfront debit")
	_t.that(not Orders.direct(_main, me, enemy, cell), "cooldown")
	var start: int = d.sector.start
	var stub := {"formal_state": {"play_mode": "command", "human_faction": me}, "grid_size": 60,
		"match_tick": start, "diplomacy": d.export_state(), "factions": []}
	for id in 8:
		stub.factions.append({"faction_id": id, "turret_destroyed": false})
	_t.that(SaveGameCodec.validate_diplomacy_block(stub).ok, "valid order preflight")
	stub.formal_state.human_faction = 1
	_t.that(not SaveGameCodec.validate_diplomacy_block(stub).ok, "reject wrong commander before restore")
	stub.formal_state.human_faction = me
	stub.diplomacy.sector.x = 60
	_t.that(not SaveGameCodec.validate_diplomacy_block(stub).ok, "reject off-grid before restore")
	await _roundtrip()
	rt = _main.runtime
	d = rt.diplomacy
	_t.eq(d.sector.get("start"), start, "order timer preserved")
	_main._tick_diplomacy()
	_t.that(d.orders.get(me, {}).get("sector", false), "resumed order reconstructed")
	_t.that(not Orders.direct(_main, me, enemy, cell), "reload cannot bypass cooldown")
	_main.match_tick = start + 45
	_main._tick_diplomacy()
	var gun = rt.turrets[me]
	var expected: float = gun.global_position.angle_to_point(rt.battlefield.to_global((Vector2(cell) + Vector2.ONE * 0.5) * rt.battlefield.cell_size))
	_t.eq(d.orders[me].gun, gun.get_instance_id(), "primary only")
	_t.that(absf(angle_difference(expected, d.orders[me].angle)) < 0.001, "aim uses world coordinates")
	gun._physics_process(1.0/60.0)
	_t.that(absf(angle_difference(expected, gun.rotation)) < 0.001, "actual barrel turns")
	var legacy := d.export_state()
	legacy.erase("sector")
	_t.that(DiplomacyState.new(8).import_state(legacy, 8), "older saves supported")
	for bad in [{"side": -1}, {"side": 8}, {"enemy": me}, {"x": -3}, {"start": "1"}, {"ended": 5}]:
		var data := d.export_state()
		data.sector.merge(bad, true)
		_t.that(not DiplomacyState.validate_state(data).ok, "reject invalid command " + str(bad))
	_main.match_tick = start + Orders.DURATION
	_main._tick_diplomacy()
	_t.that(not d.orders.has(me) and not d.sector.is_empty(), "aim stops before cooldown expires")
	_main.match_tick = start + Orders.INTERVAL
	_main._tick_diplomacy()
	_t.that(d.sector.is_empty(), "cooldown ended")


func _classic() -> void:
	var rt = _main.runtime
	var cell := _border(0, 1)
	rt.fire_system.add(0, 10)
	_click_at(_panel().field_orders._screen_cell(cell))
	_t.eq(rt.battlefield.transfer_cells([cell], 1, 0), 1, "front moves")
	_t.that(Orders.contested(rt.battlefield, cell, 0, 1), "one cell of movement preserves the intended direction")
	_t.eq(rt.battlefield.transfer_cells([cell], 0, 3), 1, "unrelated third party takes the area")
	_panel().field_orders.attack.pressed.emit()
	_t.that(rt.diplomacy.sector.is_empty(), "never retarget a third party")
	var old := _border(0, 1)
	var strip := []
	for dx in range(-3, 4):
		for dy in range(-3, 4):
			var at := old + Vector2i(dx, dy)
			if rt.battlefield.owner_at(at) == 1:
				strip.append(at)
	rt.battlefield.transfer_cells(strip, 1, 0)
	_t.that(not Orders.contested(rt.battlefield, old, 0, 1), "front no longer nearby")
	cell = _border(0, 1)
	_click_at(_panel().field_orders._screen_cell(cell))
	_t.eq(_panel().field_orders.target_cell, cell, "reselect moved front in one click")
	_t.that(Orders.direct(_main, 0, 1, cell), "four way map")
	_main._tick_diplomacy()
	_t.that(rt.diplomacy.orders.has(0), "four way aim active")
	_t.that(rt.diplomacy.activate_alliance(0, 1, _main.match_tick, 900, -1), "new truce")
	_main._tick_diplomacy()
	_t.that(not rt.diplomacy.orders.has(0) and rt.diplomacy.sector.ended, "alliance cancels hostile aim")
