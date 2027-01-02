extends "res://scripts/tests/JointOffensiveTestRunner.gd"

const Rules = preload("res://scripts/Aftermath.gd")
const Armor = preload("res://scripts/render/TurretRenderer.gd")


func _run() -> void:
	_t = TestAssert.new()
	_quotes()
	await _menu_drill()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		await _run_talk()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_timeout()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_interrupted()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_raid_focus()
	await _dispose_main()
	_t.report("AftermathTest")
	quit(0 if _t.failures.is_empty() else 1)


func _menu_drill() -> void:
	_main = MainScript.new()
	_main.selected_save_slot = SLOT
	get_root().add_child(_main)
	await process_frame
	_main.audio_manager.set_enabled(false)
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))
	_main._show_formal_setup()
	await process_frame
	var setup = _main._formal_setup_panel
	setup._set_mode(1)
	setup._choose_tile(setup._map_ids.find(MapRules.BRIDGEHEADS))
	_t.that(setup._drill.visible, "drill available on bridgeheads")
	setup._drill.pressed.emit()
	_t.eq(_main.runtime.human_faction, 0, "drill commander")
	_t.eq(_main.runtime.diplomacy.goal(0), 1, "drill gives the enemy objective")
	for step in 450:
		await physics_frame
		if not _main.runtime.diplomacy.talks.is_empty():
			break
	var d: DiplomacyState = _main.runtime.diplomacy
	_t.that(d.talks.size() == 1, "regular live fire reaches the negotiation")
	if not d.talks.is_empty():
		var ui = _panel().settlement
		ui.refresh()
		ui.actions[Rules.GIVE].button_down.emit()
		ui.actions[Rules.GIVE].pressed.emit()
		_t.that(d.talks.is_empty() and d.goodwill[2][0] == 1, "concession improves future relations")
	await _dispose_main()


func _quotes() -> void:
	_t.eq(Armor.damage_stage(121.0 / 180), 0, "intact")
	_t.eq(Armor.damage_stage(120.0 / 180), 1, "plate torn at two thirds")
	_t.eq(Armor.damage_stage(60.0 / 180), 2, "exposed at one third")
	var cells := []
	for i in 12:
		cells.append(Vector2i(i, 0))
	for rival in 3:
		for choice in 3:
			var offer := Rules.quote({"second": rival}, choice, [cells, cells])
			var both: Array = offer.cells[0] + offer.cells[1]
			_t.eq(both.size(), 0 if choice == 2 and rival == 2 else 12, "cap or deadlock")
			for cell in offer.cells[0]:
				_t.that(cell not in offer.cells[1], "one claimant per cell")
	var legacy := DiplomacyState.new(8).export_state()
	legacy.erase("talks")
	_t.that(DiplomacyState.new(8).import_state(legacy, 8), "V08-1 save")
	var row := {"a": 0, "b": 2, "foe": 1, "start": 10, "first": 0, "second": 0}
	var flags := [true, false, true, true, true, true, true, true]
	_t.that(Rules.valid([row], 8, 609, flags), "last negotiation tick")
	_t.that(not Rules.valid([row], 8, 610, flags), "expired save")
	_t.that(not Rules.valid([row], 8, 9, flags), "future save")
	_t.that(not Rules.valid([row, row], 8), "duplicate settlement")
	flags[1] = true
	_t.that(not Rules.valid([row], 8, 101, flags), "no inheritance from living rival")
	row.first = 3
	_t.that(not Rules.valid([row], 8), "bad bid")


func _finish_drill() -> void:
	_main._start_flank_drill()
	var rt = _main.runtime
	_t.eq(rt.turrets[1].health, 12, "enemy damaged in drill")
	for f in [0, 2]:
		var shell := Bullet.new()
		shell.faction_id = f
		shell.diplomacy = rt.diplomacy
		shell.target_turrets = {rt.turret_roster.id_of(rt.turrets[1]): rt.turrets[1]}
		shell.position = rt.turrets[1].global_position
		shell.direction = Vector2.UP if f == 0 else Vector2.RIGHT
		shell.remaining_fire = 6
		_t.that(shell._try_hit_enemy_turret(), "live turret consumes projectile")
		shell.free()
	_t.eq(rt.diplomacy.talks.size(), 1, "one negotiation")
	_t.that(not rt.diplomacy.has_ally(0), "war continues during talks")


func _run_talk() -> void:
	_finish_drill()
	var old: Array = _main.runtime.diplomacy.talks.duplicate(true)
	await _roundtrip()
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	_t.eq(d.talks, old, "deadline and both bids restored")
	var ui = _panel().settlement
	ui.refresh()
	_t.that(ui.visible, "talks visible after restore")
	var field = rt.battlefield
	var proposal: Dictionary = ui.proposals[Rules.PRESS]
	var block: Vector2i = proposal.deal.cells[0][0]
	_t.eq(field.transfer_cells([block], 1, 4), 1, "third party captures the border")
	_t.that(not Rules.choose(_main, 0, Rules.PRESS, proposal), "stale preview refused")
	_t.eq(field.owner_at(block), 4, "no third party land taken")
	_t.that(not Rules.choose(_main, 2, Rules.PRESS, proposal), "cannot act as partner")
	ui.refresh()
	var before: Dictionary = field.owner_counts.duplicate()
	var current: Dictionary = ui.proposals[Rules.PRESS]
	ui.actions[2].button_down.emit()
	ui.refresh()
	ui.actions[2].pressed.emit()
	_t.that(not ui.visible and d.talks.is_empty(), "panel settled exactly once")
	_t.eq(field.owner_counts[0] - before[0], current.deal.cells[0].size(), "own payment")
	_t.eq(field.owner_counts[2] - before[2], current.deal.cells[1].size(), "partner payment")
	_t.that(d.goodwill[2][0] < 0, "pressing damages trust")
	_t.that(not Rules.choose(_main, 0, Rules.PRESS, current), "no duplicate payout")
	await _roundtrip()
	_t.that(_main.runtime.diplomacy.talks.is_empty(), "cannot repeat after reload")


func _timeout() -> void:
	_finish_drill()
	var d: DiplomacyState = _main.runtime.diplomacy
	var field = _main.runtime.battlefield
	var before: int = field.owner_counts[1]
	_main.match_tick = d.talks[0].start + Rules.WINDOW - 1
	_main._tick_diplomacy()
	_t.eq(field.owner_counts[1], before, "never early")
	_main.match_tick += 1
	_main._tick_diplomacy()
	_t.that(d.talks.is_empty() and field.owner_counts[1] == before - 12, "default division at deadline")


func _interrupted() -> void:
	_finish_drill()
	var rt = _main.runtime
	var before: int = rt.battlefield.owner_counts[1]
	rt.turrets[2].take_damage(rt.turrets[2].health)
	_t.that(rt.diplomacy.talks.is_empty() and rt.battlefield.owner_counts[1] == before, "signatory lost before agreement")


func _raid_focus() -> void:
	var d: DiplomacyState = _main.runtime.diplomacy
	d.activate_alliance(0, 2, _main.match_tick, 900, 7)
	_main.match_tick += 1000
	_click_gun(2)
	var w = _panel().field_orders
	w.raid.pressed.emit()
	w.raid.button_down.emit()
	_t.that(w.armed and d.preparing_side == 0, "gun waiting")
	w.notification(MainLoop.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_t.that(not w.armed and d.preparing_side == -1 and d.has_ally(0), "focus loss cancels hold")
