extends "res://scripts/tests/AllianceCampaignTestRunner.gd"

const Rules = preload("res://scripts/Contest.gd")
var variant := ""


func _config(map_id: String, mode: String, human: int = 0) -> Dictionary:
	var cfg := super._config(map_id, mode, human)
	if variant != "":
		cfg.scenario = variant
	return cfg


func _run() -> void:
	_t = TestAssert.new()
	_deal()
	variant = Rules.THRONE
	await _opening()
	_t.that(not FormalMatchConfigScript.validate(_config(MapRules.HEXAGON_6, "command")).ok, "no throne on open map")
	_t.that(not FormalMatchConfigScript.validate(_config(MapRules.THRONE, "spectate")).ok, "no observer scenario")
	var ready := await _boot(MapRules.THRONE, "command")
	_t.that(ready, "throne starts")
	if ready:
		await _throne()
	variant = Rules.CAPITALS
	for draw in [false, true]:
		ready = await _boot(MapRules.HEXAGON_6, "command", 2)
		_t.that(ready, "capitals start")
		if ready:
			await _capitals(draw)
	variant = ""
	_t.that(not FormalMatchConfigScript.validate(_config(MapRules.THRONE, "command")).ok, "scenario map requires objective")
	if await _boot(MapRules.HEXAGON_6, "command"):
		_t.that(_main.runtime.contest == null and not _panel().has_node("Objective"), "classic remains independent")
	await _dispose_main()
	_t.report("ContestTest")
	quit(0 if _t.failures.is_empty() else 1)


func _opening() -> void:
	var cfg := _config(MapRules.THRONE, "command")
	_t.that(not FormalMatchConfigScript.validate(cfg).config.has("opening_volley"), "old games keep original economy")
	cfg.opening_volley = 99
	_t.that(not FormalMatchConfigScript.validate(cfg).ok, "cannot choose a fire amount")
	cfg.opening_volley = true
	for bad in ["甲乙丙丁戊", "A\nB", "", 7, "[b]"]:
		cfg.callsign = bad
		_t.that(not FormalMatchConfigScript.validate(cfg).ok, "invalid callsign")
	for map_id in [MapRules.CLASSIC_PLAINS, MapRules.BRIDGEHEADS, MapRules.OCTAGON_8, MapRules.CENTRAL_CITADEL, MapRules.FOUR_NATIONS]:
		_t.that(not FormalMatchConfigScript.can_preload(map_id, "command"), "keep existing opening " + map_id)
	_t.that(not FormalMatchConfigScript.can_preload(MapRules.HEXAGON_6, "lab"), "lab unchanged")
	_t.that(FormalMatchConfigScript.can_preload(MapRules.HEXAGON_6, "spectate"), "same spectate opening")
	if not await _boot(MapRules.THRONE, "command"):
		_t.that(false, "boot opening scenario")
		return
	cfg.callsign = "赤霄北辰"
	_t.that(_main.start_formal_match(cfg), "loaded scenario starts")
	var fs = _main.runtime.fire_system
	for f in 6:
		_t.eq(fs.inventory[f], FormalMatchConfigScript.OPENING_FIRE, "equal fire for every seat")
		_t.eq(fs.accepted_total[f], 0, "no production credit")
		_t.eq(fs.conservation_gap(f), 0, "balanced fire ledger")
		_t.eq(fs.available(f), 0, "time to aim")
	_t.eq(_main.commander_name(1), "长风", "no duplicate short names")
	_main.runtime.contest.call_focus(_main)
	_main.set_fire_policy(0, int(FactionAIState.Controller.HUMAN), true)
	await _roundtrip()
	fs = _main.runtime.fire_system
	_t.eq(_main.commander_name(0), cfg.callsign, "restore full name")
	_t.eq(_main.runtime.chambers[0].name_label.text, "赤霄", "compact name restored")
	_t.eq(fs.opening_ticks_left, FormalMatchConfigScript.OPENING_TICKS - _main.match_tick, "resume clock")
	_t.eq(fs.inventory[0], FormalMatchConfigScript.OPENING_FIRE, "no duplicate grant")
	for step in 140:
		await physics_frame
	_t.eq(fs.inventory[0], FormalMatchConfigScript.OPENING_FIRE, "stockpile holds initial rounds")
	_t.eq(_main.runtime.contest.pending, -1, "queued aim survives stockpile")
	_t.that(fs.drawn_total[1] > 0, "AI fires after countdown")
	_main.set_fire_policy(0, int(FactionAIState.Controller.HUMAN), false)
	for step in 25:
		await physics_frame
	_t.that(_main.runtime.contest.called >= FormalMatchConfigScript.OPENING_TICKS and fs.drawn_total[0] > 0, "release and focus")
	var spent: int = fs.inventory[0]
	await _roundtrip()
	_t.eq(_main.runtime.fire_system.opening_ticks_left, 0, "no second countdown")
	_t.eq(_main.runtime.fire_system.inventory[0], spent, "no reloading spent rounds")


func _deal() -> void:
	var decks := {}
	var economy := {}
	for n in 48:
		var config := {"scenario": Rules.CAPITALS, "seed": n}
		var types := Rules.personalities(n)
		_t.eq(types, Rules.personalities(n), "reproducible AI")
		for seat in 6:
			if types[seat] == 1:
				economy[seat] = true
		var c := Rules.new(config)
		var copy := Rules.new(config)
		_t.that(c.patron[0] == 0 and c.patron[3] == 3 and c.patron.count(0) == 3 and c.patron.count(3) == 3, "two hidden allies each")
		_t.eq(c.patron, copy.patron, "stable deal")
		decks[str(c.patron)] = true
		_t.that(not c.save().has("patron"), "no roster in state")
		for f in 6:
			_t.that(c.conflicts(f, -1, c.patron[f]), "AI protects assigned capital")
		copy.free()
		c.free()
	_t.eq(economy.size(), 6, "economy opening can reach every seat")
	_t.eq(decks.size(), 6, "all six deals reachable")


func _throne() -> void:
	var field = _main.runtime.battlefield
	var c = _main.runtime.contest
	_t.eq(field.grid_size, 72, "expanded")
	_t.eq(field.cell_size, int(LayoutCoordinator.get_cell_size(72)), "board geometry agrees")
	_t.eq(field.neutral_count, 784, "buffer")
	_t.eq(_main._apply_lucky_blast(Vector2i(36,36), 3, 0), 0, "cannot luck into a crown")
	_t.that(Vector2i(36,36) not in _main._lucky_blast_candidates(0), "inner keep excluded from random targets")
	var walls = field.fortress
	_t.eq(walls.wall_count(), 32, "two layers")
	var doors := 0
	for i in range(1, 33):
		if walls.is_wall_breakable(i):
			doors += 1
	_t.eq(doors, 12, "one door per seat on both layers")
	for f in 6:
		var start: Vector2 = field.to_local(_main.runtime.turrets[f].global_position)
		var end := Vector2.ONE * 36 * float(field.cell_size)
		var copy := FortressTerrain.new(72, field.cell_size, false, [], MapRules.wall_specs(MapRules.THRONE, 72), MapRules.HEXAGON_6)
		for layer in 2:
			var hit := copy.first_contact(start, end - start)
			var gate := int(hit.get("wall_id", -1))
			_t.that(copy.is_wall_breakable(gate), "seat %d blocked by gate %d" % [f, layer])
			copy.damage_wall(gate, 3)
		_t.that(copy.first_contact(start, end - start).get("wall_id", -1) == 0, "open lane after two gates")
		var adjacent: Vector2 = field.to_local(_main.runtime.turrets[(f + 1) % 6].global_position)
		_t.that(walls.first_contact(start, adjacent - start).get("wall_id", -1) == 0, "unimpeded flank")
	walls.damage_wall(3, 1)
	var live := [0,1,2,3,4,5]
	c.tiles = [8,8,0,0,0,0]
	c.advance(live)
	_t.eq(c.king, -1, "ties cannot take throne")
	c.tiles = [9,7,0,0,0,0]
	c.advance(live)
	c.advance(live)
	c.tiles = [7,9,0,0,0,0]
	c.advance(live)
	_t.that(c.king == 1 and c.held == 1, "new majority resets clock")
	c.tiles = [7,3,6,0,0,0]
	c.advance(live)
	_t.that(c.king == -1 and c.held == 0, "loss interrupts")
	for x in range(34, 38):
		for y in range(34, 38):
			field.claim_cell(Vector2i(x,y), 0)
	c.call_focus(_main, 2)
	_t.eq(c.called, -Rules.CYCLE, "non-neighbor rejected")
	c.call_focus(_main, 1)
	_panel().get_node("Objective").order.pressed.emit()
	_t.eq(c.pending, -1, "retarget before firing")
	c.call_focus(_main)
	_t.eq(c.pending, Rules.NONE, "repeat to cancel")
	c.call_focus(_main, 1)
	var invalid: Dictionary = c.save()
	invalid.pending = 2
	_t.that(not Rules.valid(_main.runtime.formal_config, invalid, _main.match_tick), "invalid queued flank")
	await _roundtrip()
	c = _main.runtime.contest
	_t.that(c.pending == 1 and c.called == -Rules.CYCLE, "supply wait restored without cooldown")
	var d = _main.runtime.diplomacy
	var gun = _main.runtime.turrets[0]
	d.orders[0] = {"gun": gun.get_instance_id(), "angle": 0.0, "weight": 1.0, "sector": true}
	c.aim(_main)
	c._on_focus_shot(gun, Vector2.ZERO, Vector2.RIGHT, 1, -1)
	_t.that(c.pending == 1 and not d.orders[0].has("focus"), "border shot cannot consume queued focus")
	d.orders.clear()
	var fired := []
	_main.runtime.turrets[0].shot.connect(func(_gun, _pos, _dir, _weight, _wave): fired.append(_main.match_tick))
	_main.runtime.fire_system.add(0, 4)
	for step in 60:
		await physics_frame
		if not fired.is_empty():
			break
	_t.that(not fired.is_empty() and c.called == fired[0] and c.pending == Rules.NONE, "first shot starts burst")
	_t.eq(c.flank, 1, "flank shares cooldown with centre")
	var called: int = c.called
	for i in 8:
		await physics_frame
	c.call_focus(_main)
	_t.that(c.held > 0 and c.king == 0 and c.called == called and called >= 0, "step and cooldown")
	var before: int = c.held
	var bad: Dictionary = c.save()
	bad.held = 99999
	_t.that(not Rules.valid(_main.runtime.formal_config, bad, _main.match_tick), "reject impossible timer")
	await _roundtrip()
	c = _main.runtime.contest
	_t.that(c != null, "restored contest")
	if c == null:
		return
	_t.that(c.held >= before and c.called == called and c.flank == 1, "clock and order restored")
	_t.eq(_main.runtime.battlefield.fortress.wall_hp(3), 2, "gate damage restored")
	c.held = Rules.HOLD - 1
	await physics_frame
	await physics_frame
	_t.that(_main.is_game_over and c.held == Rules.HOLD, "thirty seconds wins without elimination")


func _capitals(draw: bool) -> void:
	var c = _main.runtime.contest
	var deck: Array = c.patron.duplicate()
	var home: int = deck[2]
	var foe := 3 - home
	_t.that(not _main._diplomacy_ai_evaluation(2, home, 10, home).accept, "reject attack on home")
	if not draw:
		await _roundtrip()
		c = _main.runtime.contest
		_t.eq(c.patron, deck, "restored identities")
	else:
		c.call_focus(_main)
		_main.runtime.diplomacy.activate_alliance(2, foe, _main.match_tick, 900)
		c.aim(_main)
		_t.that(c.pending == Rules.NONE and c.called == -Rules.CYCLE, "new ally cancels queued attack for free")
	_main.runtime.turrets[2].take_damage(999)
	_t.that(not _main.is_game_over, "lost supporter keeps watching")
	var rt = _main.runtime
	var state: Dictionary = rt.development.export_state()
	state.material_balances[foe] = 50
	state.modes[foe] = int(DevelopmentState.Mode.CONSTRUCTION)
	rt.development.import_state(state)
	_main._apply_development_derived(foe)
	var cell: Vector2i = _main._find_default_construction_cell(foe)
	_t.that(_main._try_build_auxiliary(foe, cell, int(rt.ai_state.controller_kind[foe])), "capital builds auxiliary")
	rt.turrets[foe].take_damage(999)
	_t.that(not rt.turrets[foe].is_destroyed and rt.turret_roster.entity(foe + 1).is_destroyed, "capital lost with live representative")
	_t.that(not _main.is_game_over, "wait for all hits")
	if draw:
		_main.runtime.turrets[home].take_damage(999)
	await physics_frame
	await physics_frame
	_t.that(_main.is_game_over, "capital determines team result")
	var summary := preload("res://scripts/WarReviewSummary.gd").build(_main.runtime.war_review.records)
	_t.eq(summary.end.winners.size(), 0 if draw else 3, "war review team")
	if not draw:
		_t.that(2 in summary.end.winners, "eliminated supporter credited")
	_t.eq(_main._hud_ref("winner_label").text, "双都同陷 · 平局" if draw else "我方胜利", "dead support shares victory or draw")
