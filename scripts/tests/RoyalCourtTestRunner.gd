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
	_courier()
	await _strategy()
	await _bargains()
	await _invitations()
	await _shared_attack()
	await _breach()
	await _relay()
	await _breakthrough()
	await _training()
	await _career()
	await _evolutions()
	await _cards()
	await _trials()
	await _cabinet_layouts()
	await _envoys()
	for solo in [false, true]:
		var ok := await _boot(MapRules.ROYAL_COURT, "command", 2)
		_t.that(ok, "royal court opens")
		if ok:
			await _battle(solo)
	await _dispose_main()
	_t.report("RoyalCourtTest")
	quit(0 if _t.failures.is_empty() else 1)


func _courier() -> void:
	const Companion = preload("res://scripts/ui/CourtCompanion.gd")
	const Mood = preload("res://scripts/ui/CourtCourier.gd").Mood
	var helper := Companion.new()
	helper._me = 2
	helper.add_child(helper.bird)
	helper.add_child(helper.line)
	var env := Court.Envoys.new()
	env.pact_broken.connect(helper._broken)
	env.reply(1, 4, 15, false)
	helper.observe(env, [-1, -1, -1], 19)
	_t.eq(helper._ends, -1, "continuing a pact does not replay a letter")
	helper.observe(env, [1, -1, -1], 21)
	_t.eq(helper._ends, -1, "a single gate is not a warning")
	helper.observe(env, [1, 1, -1], 22)
	_t.eq(helper.bird.mood, Mood.SCOUT, "two visible gates justify scrutiny")
	_t.that("两门" in helper.line.text and not "野心家" in helper.line.text, "do not reveal a hidden role")
	var expiry := helper._ends
	helper.observe(env, [1, 1, -1], 60)
	_t.eq(helper._ends, expiry, "no repeated warning on a held gate")
	env.credit(2, 2)
	helper.observe(env, [1, 1, -1], 65)
	_t.eq(helper.bird.mood, Mood.SCOUT, "one cannon is not a joint hit")
	env.credit(2, 1)
	helper.observe(env, [1, 1, -1], 70)
	_t.eq(helper.bird.mood, Mood.CHEER, "actual joint contribution earns a cheer")
	var court := {"times": [0, 75, 0, 0, 0, 0, 0], "targets": [-1, 2, -1, -1, -1, -1, -1], "DURATION": 240}
	env.hit(court, 2, 1, 2, 76)
	_t.eq(helper.bird.mood, Mood.ANGRY, "partner firing on us interrupts the cheer")
	_t.that("！\n炮口" in helper._stacked and not "\n" in helper._compact, "break the warning between phrases only in the side lane")
	_t.eq(env.private_trust[1], 1, "betrayed player pays no trust penalty")
	env.reply(1, 4, 1100, false)
	env.break_pact(2, 2, 1110)
	_t.eq(helper.bird.mood, Mood.SWEAT, "own breach is not blamed on the ally")
	_t.eq(env.private_trust[1], -1, "our own breach loses trust once")
	env.break_pact(2, 2, 1111)
	_t.eq(env.private_trust[1], -1, "broken letters cannot be broken twice")
	helper.free()


func _bargains() -> void:
	if not await _boot(MapRules.ROYAL_COURT, "command"):
		_t.that(false, "bargaining fixture")
		return
	for me in [0, 1]:
		var cfg := _config(MapRules.ROYAL_COURT, "command", me)
		cfg.seed = 101 # claimant 3, rebel 1
		cfg.court_ai = Court.STRATEGIC
		_t.that(_main.start_formal_match(cfg), "start negotiations")
		await process_frame
		var rt = _main.runtime
		var c = rt.contest
		var broker: int = c.roles.find(Court.CLAIMANT)
		var foe: int = 1 - me
		var f = _panel().field_orders
		_t.eq(c.roles[1], Court.REBEL, "rebel sender")
		_t.that(not c.invite(_main, broker, foe), "cannot bypass price")
		_t.that(c.bargain(_main, broker, broker).is_empty(), "no self target")
		if me == 0:
			var field = rt.battlefield
			var a: Vector2i = MapRules.COURT_GATES[0].position
			for i in 9:
				field.claim_cell(a + Vector2i(i%3,i/3), me)
			c.measure(field, rt.turret_roster.live_factions())
			var q: Dictionary = c.bargain(_main, broker, foe)
			_t.that(q.gate == 0 and q.cells.size() == 5, "offer controlled gate")
			var before: Dictionary = field.owner_counts.duplicate()
			f.inspect_gun(broker)
			f.whisper.pressed.emit()
			f._review_letter(foe)
			for frame in 5:
				await process_frame
			_t.that(f.send.is_visible_in_tree() and f.send.text.contains("甲门") and f.counter_letter.visible, "confirm gate and counter visible")
			var pos: Vector2 = f.counter_letter.get_global_rect().get_center()
			f.counter_letter.pressed.emit()
			for frame in 5:
				await process_frame
			_t.that(f.counter_letter.get_global_rect().has_point(pos), "counter remains under pointer")
			_t.that(f.send.disabled and f.terms_shown.aid == 12, "counter costs 12 reserve")
			_check_aid_label(f, 12)
			f.close()
			_t.that(field.owner_counts == before and c.diplomacy.pact.is_empty(), "cancel costs nothing")
			field.claim_cell(a, foe)
			_t.that(not c.accept_bargain(_main, q), "stale gate denied")
			for i in 9:
				field.claim_cell(MapRules.COURT_GATES[1].position + Vector2i(i%3,i/3), broker)
			c.measure(field, rt.turret_roster.live_factions())
			q = c.bargain(_main, broker, foe)
			_t.that(q.risk and q.alternative < 0, "second gate warning, no cash without trust")
			c.diplomacy.private_trust[broker] = 1
			_t.that(c.bargain(_main, broker, foe, true).aid == 12, "trust unlocks alternative")
			_t.that(not c.accept_bargain(_main, q), "requote after terms change")
			q = c.bargain(_main, broker, foe)
			before = field.owner_counts.duplicate()
			_t.that(c.accept_bargain(_main, q), "paid protection")
			_t.that(c.owners.count(broker) == 2 and field.owner_at(a) == foe, "five real cells, third party untouched")
			_t.eq(field.owner_counts[me], before[me] - 5, "exactly five")
			_t.that(not c.accept_bargain(_main, q), "no double payment")
		else:
			var q: Dictionary = c.bargain(_main, broker, foe)
			_t.eq(q.aid, 8, "aid buys a siege")
			_t.that(not c.accept_bargain(_main, q), "insufficient reserve")
			rt.development.reserve.set_initial_balance(me, 12)
			var altered := q.duplicate(true)
			altered.aid = 0
			_t.that(not c.accept_bargain(_main, altered), "no edited price")
			c.diplomacy.private_trust[broker] = -1
			_t.that(c.bargain(_main, broker, foe).has("reason"), "broken trust")
			c.diplomacy.private_trust[broker] = 1
			_t.eq(c.bargain(_main, broker, foe).aid, 4, "earned discount")
			f.inspect_gun(broker)
			f.whisper.pressed.emit()
			f._review_letter(foe)
			_check_aid_label(f, 4)
			f.close()
			c.diplomacy.private_trust[broker] = 0
			var keep = rt.turret_roster.entity(1)
			keep.health = 60
			_t.that(not c.accept_bargain(_main, q), "will not throw away sole win")
			keep.health = keep.max_health
			var stock: int = rt.fire_system.inventory[broker]
			f.inspect_gun(broker)
			f.whisper.pressed.emit()
			f._review_letter(foe)
			_check_aid_label(f, 8)
			f.send.pressed.emit()
			_t.eq(rt.development.reserve_balance(me), 4, "aid charged")
			_t.eq(rt.fire_system.inventory[broker], stock + 8, "aid delivered")
			_t.eq(c.targets[broker], 0, "aid starts siege before new ammunition is spent")
			_t.that(not c.accept_bargain(_main, q), "no repeated aid")
		_t.eq(c._choose(rt, broker, _main.match_tick), foe, "partner keeps paid promise")
		_t.that(c.conflicts(broker, foe, 5), "no new treaty with private target")
		_t.that(c.conflicts(broker, 5, 6), "no conflicting new campaign while committed")
		_t.that(not c.conflicts(broker, me, foe), "a matching public alliance remains possible")
		_t.that(c.diplomacy.letter(5, me, _main.match_tick).is_empty(), "pact private")
		await _roundtrip()
		rt = _main.runtime
		c = rt.contest
		_t.eq(c.diplomacy.pact.get("foe", -1), foe, "agreement persisted")
		_t.that(not c.conflicts(broker, me, foe), "matching objective after reload")
		if me == 0:
			_t.eq(c.owners.count(broker), 2, "gate persisted")
		else:
			_t.eq(rt.development.reserve_balance(me), 4, "load never pays again")


func _check_aid_label(field, amount: int) -> void:
	var line: String = field.warning.text.get_slice("\n", 0)
	_t.eq(line, "你付%d储备，对方得%d火力" % [amount, amount], "aid explains both balances")
	var label: Label = field.warning
	var width := label.get_theme_font("font").get_string_size(line, HORIZONTAL_ALIGNMENT_LEFT, -1, label.get_theme_font_size("font_size")).x
	_t.that(width <= 190, "aid fits the 1120px letter inset")


func _invitations() -> void:
	if not await _boot(MapRules.ROYAL_COURT, "command"):
		_t.that(false, "invitations fixture")
		return
	var start := Court.Offers.START
	for me in [0, 3]:
		var cfg := _config(MapRules.ROYAL_COURT, "command", me)
		cfg.seed = 101
		cfg.court_ai = Court.STRATEGIC
		_t.that(_main.start_formal_match(cfg), "start bidding")
		await process_frame
		var rt = _main.runtime
		var c = rt.contest
		var mail = c.offers
		rt.development.reserve.set_initial_balance(0, 12)
		rt.development.reserve.set_initial_balance(1, 4)
		if me == 0:
			for i in 9:
				rt.battlefield.claim_cell(MapRules.COURT_GATES[0].position + Vector2i(i%3, i/3), 0)
			c.measure(rt.battlefield, rt.turret_roster.live_factions())
		_main.match_tick = start - 1
		c._commit(4, 0, start - 30)
		mail.update(c, _main)
		_t.that(mail.bids.is_empty(), "opening protected")
		_main.match_tick = start
		mail.update(c, _main)
		var f = _panel().field_orders
		f.read_offer(0)
		if _main._court_dock_active():
			var terms: Dictionary = f.terms_shown.duplicate(true)
			_main._toggle_settings_panel()
			_t.that(not f.card.is_visible_in_tree(), "settings covers the whole offer including actions")
			f.read_offer(1)
			_main._toggle_settings_panel()
			_t.that(f.card.is_visible_in_tree(), "valid offer returns on settings close")
			_t.eq(f.terms_shown, terms, "no switching hidden terms")
		if me == 0:
			_t.eq(mail.bids, [[3, 4, Court.Offers.ASK]], "broker asks to intercept siege")
			_t.eq(f.terms_shown.get("gate"), 0, "asks for gate")
			f.counter_letter.pressed.emit()
			f.send.pressed.emit()
			_t.eq(rt.development.reserve_balance(0), 0, "counter costs twelve")
			_t.eq(c.owners[0], 0, "keep the gate")
			_t.eq(c.targets[3], 4, "broker defends king")
			continue
		_t.eq(mail.bids, [[0, 4, 8], [1, 0, 4]], "rivals bid for the same player")
		var saved: Dictionary = c.save()
		_t.that(Court.valid_court(saved, start, me, false, -1, Court.STRATEGIC), "valid incoming bids")
		_t.that(not Court.valid_court(saved, start, me), "no bids on standard")
		_t.that(not Court.Offers.valid(saved.offers, start + Court.Offers.LIFE, me), "expired bid")
		saved.offers.bids[0][2] = 12
		_t.that(not Court.Offers.valid(saved.offers, start, me), "invalid subsidy")
		var old: Dictionary = f.terms_shown
		_t.that(not f.share_letter.visible and not mail.accept(c, _main, old, true), "no split for defence")
		f.decline_letter.pressed.emit()
		_t.eq(mail.bids, [[1, 0, 4]], "decline only one side")
		_t.that(not mail.accept(c, _main, old), "shifted bid cannot be silently substituted")
		var q: Dictionary = mail.quote(c, _main, 0)
		_main.match_tick += Court.Offers.LIFE
		_t.that(not mail.accept(c, _main, q), "cannot settle expired offer")
		_main.match_tick = start
		c.times[me] = start - 1
		_t.that(not mail.accept(c, _main, q), "no payment during cooldown")
		c.times[me] = -Court.RESET
		var ammo: int = rt.fire_system.inventory[me]
		rt.fire_system.inventory[me] = rt.fire_system.inventory_cap()
		_t.that(not mail.accept(c, _main, q), "no payment into a full magazine")
		rt.fire_system.inventory[me] = ammo
		rt.development.reserve.set_initial_balance(1, 3)
		_t.that(not mail.accept(c, _main, q), "sender went broke")
		rt.development.reserve.set_initial_balance(1, 4)
		c.command(_main, 4)
		_t.that(not mail.accept(c, _main, q), "do not replace a pending order")
		c.command(_main, 4)
		var before: int = rt.fire_system.inventory[me]
		_t.that(mail.accept(c, _main, q) and not mail.accept(c, _main, q), "one payment only")
		_t.eq(rt.fire_system.inventory[me], before + 4, "real ammunition delivered")
		_t.eq(rt.development.reserve_balance(1), 0, "real reserve spent")
		_t.eq(c.pending, 0, "queue castle volley")
		_t.that(Court.valid_court(c.save(), start, me, false, -1, Court.STRATEGIC), "funded order saves")
		_t.eq(c.volley.launch, start + Court.Volley.AIM, "rally has two seconds of warning")
		var rally: Dictionary = c.save()
		var restored = Court.new(cfg, rally)
		_t.eq(restored.volley.launch, c.volley.launch, "restore absolute deadline")
		restored.free()
		rally.rally += Court.RESET
		_t.that(not Court.valid_court(rally, start, me, false, -1, Court.STRATEGIC), "reject indefinite hold")
		rally = c.save()
		rally.pending = 4
		_t.that(not Court.valid_court(rally, start, me, false, -1, Court.STRATEGIC), "no substituted target")
		c.volley.prepare(c, _main)
		_t.eq(rt.diplomacy.holding.size(), 2, "both guns hold fire")
		_t.eq(rt.fire_system.inventory[me], before + 4, "holding does not spend ammunition")
		_t.that(c.command(_main, 0), "cancel paid order")
		_t.eq(c.volley.launch, -1, "cancel releases rally")
		_t.eq(c.diplomacy.private_trust[1], -2, "double dealing remembered")
		_t.eq(c.diplomacy.pact.status, Court.Envoys.BROKEN, "broken promise")
		# A fresh engagement must not hold either cannon past the grace period.
		var d = rt.diplomacy
		d.orders.clear()
		d.holding.clear()
		c.diplomacy.reply(1, 0, start, false)
		c.command(_main, 0)
		rt.fire_system.inventory[1] = 0
		rt.fire_system.emit_accum[1] = 0
		_main.match_tick = c.volley.launch
		c.volley.prepare(c, _main)
		_t.eq(d.holding.size(), 2, "allow a short reload")
		d.orders.clear()
		d.holding.clear()
		_main.match_tick += Court.Volley.GRACE
		c.volley.prepare(c, _main)
		_t.that(c.volley.launch < 0 and d.holding.is_empty(), "empty gun cannot block partner indefinitely")
		_t.eq(c.volley.paired, -1, "deadline alone never counts as a volley")
		_t.eq(c.volley.release_shortage, GameConfig.faction_name(1) + "缺弹", "identify the unarmed partner at release")
		c.aim(_main)
		var direction := Vector2.from_angle(d.orders[1].angle)
		c.volley.observe(c, rt.turrets[1], -direction)
		_t.that(c.volley.shots.is_empty(), "off-axis fire is not a joint attack")
		c.volley.observe(c, rt.turrets[1], direction)
		c.volley.observe(c, rt.turrets[me], Vector2.from_angle(d.orders[me].angle))
		_t.eq(c.volley.paired, _main.match_tick, "two on-axis shots within the window")
		c.volley.confirm_hits(c.diplomacy.pact, _main.match_tick)
		_t.eq(c.volley.confirmed, -1, "launch does not imply damage")
		rt.turrets[0].receive_projectile_hit(1, 1, _main.match_tick)
		_t.eq(c.volley.confirmed, -1, "single impact does not imply both hit")
		c._commit(me, 0, _main.match_tick)
		rt.turrets[0].receive_projectile_hit(me, 2, _main.match_tick)
		_t.eq(c.volley.confirmed, _main.match_tick, "both hits confirmed by impact events")
		var env = c.diplomacy
		_t.eq(env.losses, [2, 1], "private damage split follows real impacts")
		_t.eq(env.hit_point, rt.battlefield.to_local(rt.turrets[0].global_position), "ring stays on the actual impact")
		_t.eq([env.streak, env.streak_loss], [2, 3], "combo uses actual damage from both guns")
		env.record_loss(me, me, _main.match_tick + 121, 1)
		_t.eq([env.streak, env.streak_loss], [1, 1], "stale hit never extends a combo")
		_t.that(env.receipt(start + Court.Envoys.TERM).contains("密约结束"), "expired contract retains receipt")
		_t.eq(Court.Envoys.new(env.save()).contribution(), "双方命中", "reload never invents totals")
		var shell := Bullet.new()
		shell.capture_feedback = c.volley._mark.bind(_main, _main.match_tick, c.volley.signature)
		shell.capture_feedback.call(Vector2i(11, 11), me)
		shell.capture_feedback.call(Vector2i(11, 11), me)
		_t.eq(c.volley.captures.size(), 1, "count distinct cells, not repeat captures")
		shell.deactivate()
		_t.that(not shell.capture_feedback.is_valid(), "pool cannot pass feedback to an unrelated shell")
		shell.free()
		env.reply(1, 0, _main.match_tick, false)
		_t.eq(env.losses, [0, 0], "fresh pact clears previous receipt")
		c.pending = Court.NONE
		c.times[me] = -Court.RESET
		var fs = rt.fire_system
		fs.inventory[me] = 0
		fs.emit_accum[me] = 0
		var ch = rt.chambers[me]
		ch.settle_reserve_fire(1)
		_t.that(not c.load_one(_main), "no quick load without an order")
		_t.that(c.command(_main, 0), "order another attack")
		fs.inventory[1] = 1
		ch.apply_pending_bonus(3)
		_t.that(not c.load_one(_main), "save pending during long preparation")
		_main.match_tick = c.volley.launch - 1
		_t.that(not c.load_one(_main), "normal submission wins through the last preparation tick")
		_main.match_tick = c.volley.launch
		fs.inventory[1] = 0
		_t.that(not c.load_one(_main), "wait while both guns lack ammo")
		fs.inventory[1] = 1
		ch.settle_reserve_fire(1)
		_t.that(not c.load_one(_main), "cannot spend the chamber floor")
		ch.apply_pending_bonus(3)
		fs.set_stockpile(me, true)
		_t.that(not c.load_one(_main), "respect stockpile")
		fs.set_stockpile(me, false)
		_t.that(c.load_one(_main), "chamber can save a dry salvo")
		_t.eq(ch.pending_count, 3, "spend one pending")
		_t.eq(fs.inventory[me], 1, "receive exactly one shot")
		_t.that(ch.is_submit_blocked() and not c.load_one(_main), "normal cooldown, no double spend")


func _shared_attack() -> void:
	var cfg := _config(MapRules.ROYAL_COURT, "command", 3)
	cfg.seed = 101
	cfg.court_ai = Court.STRATEGIC
	_t.that(_main.start_formal_match(cfg), "split fire fixture")
	await process_frame
	var rt = _main.runtime
	var c = rt.contest
	var fs = rt.fire_system
	var now := Court.Offers.START
	_main.match_tick = now
	c._commit(4, 0, now - 30)
	c._commit(1, 4, now - 60)
	rt.development.reserve.set_initial_balance(0, 12)
	rt.development.reserve.set_initial_balance(1, 4)
	fs.inventory[1] = 0
	c.offers.update(c, _main)
	var f = _panel().field_orders
	f.read_offer(1)
	var q: Dictionary = f.terms_shown
	_t.that(f.share_letter.visible and not f.share_letter.disabled, "split offered for paid siege")
	fs.inventory[1] = fs.inventory_cap() - 1
	_t.that(not c.offers.accept(c, _main, q, true), "no overflow on partner")
	_t.eq(rt.development.reserve_balance(1), 4, "rejection spends nothing")
	fs.inventory[1] = 0
	fs.inventory[3] = fs.inventory_cap() - 2
	f.refresh()
	_t.that(f.send.disabled and not f.share_letter.disabled, "two slots allow split only")
	f.share_letter.pressed.emit()
	_t.that(not c.offers.accept(c, _main, q, true), "a letter cannot be spent twice")
	_t.eq(rt.development.reserve_balance(1), 0, "one payment covers both magazines")
	_t.eq(fs.inventory[1], 2, "two rounds for partner")
	_t.eq(fs.inventory[3], fs.inventory_cap(), "two rounds for player")
	var saved: Dictionary = c.save()
	_t.that(Court.valid_court(saved, now, 3, false, -1, Court.STRATEGIC), "split order saves")
	saved.envoys.pact.shared = 4
	_t.that(not Court.valid_court(saved, now, 3, false, -1, Court.STRATEGIC), "split must match payment")
	c.volley.prepare(c, _main)
	_t.that(rt.diplomacy.holding.has(1), "partner saves share for long rally")
	rt.diplomacy.holding.clear()
	fs.add(1, fs.aggregation_weight)
	c.volley.prepare(c, _main)
	_t.that(not rt.diplomacy.holding.has(1), "surplus still available for defence")
	c._commit(3, 0, now)
	_t.that(not c.diplomacy.pact.has("shared"), "order releases both shares")


func _relay() -> void:
	if not await _boot(MapRules.ROYAL_COURT, "command", 0):
		_t.that(false, "relay fixture")
		return
	var cfg := _config(MapRules.ROYAL_COURT, "command", 0)
	cfg.court_ai = Court.STRATEGIC
	cfg.seed = 1797220813965
	_t.that(_main.start_formal_match(cfg), "start field volley")
	await process_frame
	var rt = _main.runtime
	var c = rt.contest
	var tick: int = _main.match_tick
	c.diplomacy.reply(5, 4, tick, false)
	c.siege.sync(c, _main)
	var hp: int = rt.turrets[4].health
	var ids := []
	for side in [0, 5]:
		var start: Vector2 = rt.turrets[side].global_position
		var shell = rt.bullet_pool.spawn_bullet(side, start, start.direction_to(rt.turrets[4].global_position), rt.battlefield, rt.combat_turrets)
		ids.append(shell.spawn_serial)
		c.siege.fire(side, shell.spawn_serial, tick)
		if side == 0:
			_t.that(not c.siege.pierces(0, ids[0], tick), "solo fire consumes land")
	_t.that(c.siege.pierces(5, ids[1], tick), "partner gets direct flight only on real pair")
	_t.that(not c.siege.pierces(0, ids[1], tick), "cannot borrow partner serial")
	_t.that(not c.siege.can_relay(0, tick), "no relay without first hit")
	await _roundtrip()
	rt = _main.runtime
	c = rt.contest
	_t.eq(c.siege.state.get("rounds"), ids, "field shots survive save and restore")
	for i in 160:
		await physics_frame
		if c.siege.state.get("hit", -1) >= 0:
			break
	_t.eq(rt.turrets[4].health, hp - 1, "partner reaches turret, keep shell hits wall")
	_t.eq(c.diplomacy.losses, [0, 1], "do not count the blocked shot")
	_t.that(not Court.Siege.valid_links(c.siege.state, {"next_spawn_serial": ids.max() + 1,
		"fortress": {"wall_health": []}, "bullets": [{"spawn_serial": ids[1], "faction_id": 5}]}, 0, 5),
		"already credited projectile cannot be restored alive")
	_t.that(c.siege.can_relay(0, _main.match_tick), "opposite gun may follow")
	_t.that(not c.siege.can_relay(5, _main.match_tick), "first hitter cannot follow itself")
	_t.that(not c.siege.can_relay(0, c.siege.state.hit + Court.Siege.PURSUIT), "relay deadline exclusive")
	var start: Vector2 = rt.turrets[0].global_position
	var round_ = rt.bullet_pool.spawn_bullet(0, start, start.direction_to(rt.turrets[4].global_position), rt.battlefield, rt.combat_turrets)
	c.siege.fire(0, round_.spawn_serial, _main.match_tick)
	var serial: int = round_.spawn_serial
	_t.that(not c.siege.can_relay(0, _main.match_tick), "one pursuit shot")
	var bad: Dictionary = c.save()
	bad.envoys.pact.proof = 0
	_t.that(not Court.valid_court(bad, _main.match_tick, 0, false, -1, Court.STRATEGIC), "no relay from an unconfirmed first shot")
	bad = c.save()
	bad.siege.follow.reverse()
	_t.that(not Court.valid_court(bad, _main.match_tick, 0, false, -1, Court.STRATEGIC), "reject swapped relay")
	await _roundtrip()
	c = _main.runtime.contest
	_t.that(c.siege.pierces(0, serial, _main.match_tick), "live relay restored")
	c.siege.deflect(serial)
	_t.that(not c.siege.pierces(0, serial, _main.match_tick), "rebound loses bypass")
	_t.that(not c.siege.can_relay(0, _main.match_tick), "deflection cannot replenish the link")


func _breakthrough() -> void:
	if not await _boot(MapRules.ROYAL_COURT, "command", 0):
		_t.that(false, "breakthrough fixture")
		return
	var rt = _main.runtime
	var c = rt.contest
	var field = rt.battlefield
	var gate: Vector2i = MapRules.COURT_GATES[0].position
	_t.that(not c.direct_rush(_main, gate), "no rush on the gate")
	var before: Dictionary = field.owner_counts.duplicate()
	var walls: Array = field.fortress.export_wall_health()
	_t.that(c.release_land(rt, 4).is_empty() and c.release_land(rt, 0).is_empty(), "live gun and king immune")
	rt.turrets[4].receive_projectile_hit(0, 999, _main.match_tick)
	_t.eq(field.neutral_count, 75 + before[4], "vacant tiles immediately available")
	_t.eq(field.owner_counts[4], 0, "no ghost empire")
	_t.eq(field.owner_counts[0], before[0], "no land granted to the killer")
	_t.that(c.release_land(rt, 4).is_empty(), "no duplicate payout")
	_t.eq(field.fortress.export_wall_health(), walls, "no free breach")
	var victim: Vector2i = field.world_to_cell(rt.turrets[4].global_position)
	_t.that(c.open_ground(field, victim) and not c.clear_line(rt, victim), "fallen gun lies beyond keep walls")
	_t.that(c.direct_rush(_main, victim) and c.rush.is_empty(), "obstructed click never locks the gun")
	for id in field.fortress.active_wall_ids():
		if field.fortress.is_wall_breakable(id):
			field.fortress.damage_wall(id, 999)
	var spots := []
	for x in field.grid_size:
		for y in field.grid_size:
			var cell := Vector2i(x, y)
			if not c.open_ground(field, cell):
				continue
			if not spots.is_empty() and not c.clear_line(rt, cell):
				continue
			if not spots.is_empty() and cell.distance_to(spots[0]) < 6:
				continue
			var clear := true
			for dx in range(-2, 3):
				for dy in range(-2, 3):
					if not c.open_ground(field, cell + Vector2i(dx, dy)):
						clear = false
			if clear:
				spots.append(cell)
				break
		if spots.size() == 2:
			break
	_t.eq(spots.size(), 2, "two open patches")
	if spots.size() != 2:
		return
	var lead := 0
	var last := 0
	for side in rt.turret_roster.live_factions():
		if before[side] > before[lead]:
			lead = side
		if before[side] < before[last]:
			last = side
	var free: int = field.neutral_count
	_t.eq(field.apply_bullet(spots[0], lead), "HIT_NEUTRAL_CELL", "original cost is one capture")
	_t.eq(field.owner_counts[lead] - before[lead], 5, "leader one ring")
	_t.eq(field.neutral_count, free - 5, "one debit per tile")
	c.pending = Court.FIRST_GATE
	_t.that(c.direct_rush(_main, spots[1]) and c.rush.is_empty() and c.pending == Court.FIRST_GATE, "cannot steal a queued focus")
	c.pending = Court.NONE
	_t.that(c.direct_rush(_main, spots[1]), "empty magazine can aim at vacant land")
	var saved: Dictionary = c.rush.duplicate()
	var fake: Dictionary = c.save()
	_t.that(Court.valid_court(fake, _main.match_tick, 0), "rush serializes")
	_t.that(not Court.valid_court(fake, saved.start + Court.RUSH, 0), "expired order rejected")
	fake.rush.x = 0
	fake.rush.y = 0
	_t.that(not Court.valid_court(fake, _main.match_tick, 0), "cannot aim outside the polygon")
	fake.rush.x = gate.x
	fake.rush.y = gate.y
	_t.that(not Court.valid_court(fake, _main.match_tick, 0), "reject forged gate order")
	await _roundtrip()
	rt = _main.runtime
	c = rt.contest
	field = rt.battlefield
	_t.eq(c.rush, saved, "rush target and original start restored")
	_t.eq(field.neutral_count, free - 5, "no repeated rout after reload")
	_t.that(rt.diplomacy.orders.get(0, {}).get("rush", false), "real primary aims")
	_t.eq(field.apply_bullet(spots[1], last), "HIT_NEUTRAL_CELL", "trailing faction connects")
	_t.eq(field.owner_counts[last] - before[last], 13, "underdog gets second ring")
	_t.eq(field.neutral_count, free - 18, "no duplicate tiles in overlapping paths")
	_t.eq(field.apply_bullet(gate, last), "HIT_NEUTRAL_CELL", "ordinary gate hit")
	_t.eq(field.neutral_count, free - 19, "gate remains one cell")
	_t.that(not c.direct_rush(_main, gate - Vector2i.ONE), "gate buffer remains protected")
	await physics_frame
	await physics_frame
	_t.that(c.rush.is_empty(), "stop aiming at claimed land")
	var counts: Dictionary = field.owner_counts.duplicate()
	_t.that(field.rebuild_owner_counts() and counts == field.owner_counts and field.neutral_count == free - 19, "recount agrees")
	var late := Vector2i(-1,-1)
	for x in field.grid_size:
		for y in field.grid_size:
			if c.open_ground(field, Vector2i(x, y)) and c.clear_line(rt, Vector2i(x, y)):
				late = Vector2i(x, y)
				break
		if late.x >= 0:
			break
	field.apply_bullet(late, 4)
	_t.eq(field.owner_counts[4], 1, "last projectile cannot chain for a dead gun")
	c.verdict(rt)
	_t.that(field.is_neutral_cell(late) and field.owner_counts[4] == 0, "stray shot cannot restore a dead empire")
	_t.that(c.direct_rush(_main, late) and not c.rush.is_empty(), "re-aim at open ground")
	_t.that(c.direct_rush(_main, late) and c.rush.is_empty(), "click again to resume scanning")
	c.direct_rush(_main, late)
	c.rush.start = _main.match_tick - Court.RUSH
	c._aim_rush(_main)
	_t.that(c.rush.is_empty(), "hard deadline with or without ammo")
	var old: int = field.owner_counts[3]
	rt.diplomacy.talks.append({"foe": 3, "a": 0, "b": 1})
	rt.turrets[3].take_damage(999)
	_t.eq(field.owner_counts[3], old, "hold land for allies at the table")
	rt.diplomacy.talks.clear()
	c.verdict(rt)
	_t.eq(field.owner_counts[3], 0, "open remainder once talks end")


func _breach() -> void:
	if not await _boot(MapRules.ROYAL_COURT, "command", 2):
		_t.that(false, "siege fixture")
		return
	var cfg := _config(MapRules.ROYAL_COURT, "command", 2)
	cfg.court_ai = Court.STRATEGIC
	_t.that(_main.start_formal_match(cfg), "start siege")
	await process_frame
	var rt = _main.runtime
	var c = rt.contest
	var field = rt.battlefield
	var terrain = field.fortress
	var pool = rt.turrets[1].bullet_container
	var d = rt.diplomacy
	var siege = c.siege
	var cues := []
	var collect := func(kind, side, id): cues.append([kind, side, id])
	_main.presentation_events.siege.connect(collect)
	var now: int = _main.match_tick
	c.diplomacy.reply(1, 0, now, false)
	siege.sync(c, _main)
	var wall: int = siege.focus
	_t.that(wall > 0 and terrain.is_wall_breakable(wall), "two accessible rays")
	var aim: Vector2 = field.to_global(terrain.wall_rect(wall).get_center())
	var keep = rt.turret_roster.entity(1)
	var hp: int = keep.health
	var shells := []
	for side in [1, 2]:
		var start: Vector2 = rt.turrets[side].global_position
		var round_ = pool.spawn_bullet(side, start, start.direction_to(aim), field, rt.combat_turrets)
		shells.append(round_)
		siege.fire(side, round_.spawn_serial, now)
		if side == 1:
			_t.that(not siege.pierces(1, round_.spawn_serial, now), "solo shots still pay territory cost")
	_t.that(not siege.pierces(2, shells[0].spawn_serial, now), "serial belongs to shooter")
	var saved: Dictionary = c.save()
	_t.that(Court.valid_court(saved, now, 2, false, -1, Court.STRATEGIC), "in-flight siege persists")
	var bad: Dictionary = saved.duplicate(true)
	bad.siege.rounds[1] = bad.siege.rounds[0]
	_t.that(not Court.valid_court(bad, now, 2, false, -1, Court.STRATEGIC), "duplicate shells rejected")
	bad = saved.duplicate(true)
	bad.siege.paired = now + 1
	_t.that(not Court.valid_court(bad, now, 2, false, -1, Court.STRATEGIC), "future pairing rejected")
	_t.that(not siege.pierces(1, shells[0].spawn_serial, now + Court.Siege.FLIGHT + 1), "flight expires")
	_t.that(not Court.Siege.valid_links(saved.siege, {"next_spawn_serial": 1, "fortress": {"wall_health": terrain.export_wall_health()}, "bullets": []}, 2, 1), "cannot charge future shells")
	var counts: Dictionary = field.owner_counts.duplicate()
	for step in Court.Siege.FLIGHT:
		d.combat_tick = now + step
		for shell in shells:
			if shell.is_active:
				shell.step_tick(MatchClock.STEP_SECONDS)
		if siege.remaining(d.combat_tick) > 0:
			break
	_t.eq(field.owner_counts, counts, "flight skips land without capturing it")
	_t.eq(siege.state.gap, wall, "actual contact at selected door")
	_t.eq(terrain.wall_hp(wall), 0, "two one-point shells plus one crossfire point")
	_t.eq(siege.bonus_at, d.combat_tick, "second impact triggers breach")
	_t.eq(keep.health, hp, "both opening shells spent on wall")
	_t.eq(c.diplomacy.breach, "我方破墙", "wall opener gets credit distinct from core damage")
	_t.eq(c.diplomacy.losses, [0, 0], "a breach alone never deals core damage")
	_t.eq(siege.remaining(d.combat_tick), 300, "five seconds of pursuit")
	var start: Vector2 = rt.turrets[1].global_position
	var follow = pool.spawn_bullet(1, start, start.direction_to(keep.global_position), field, rt.combat_turrets)
	siege.fire(1, follow.spawn_serial, d.combat_tick)
	_t.that(siege.pierces(1, follow.spawn_serial, d.combat_tick), "fresh pursuit serial")
	siege.fire(1, follow.spawn_serial + 1, d.combat_tick)
	_t.that(not siege.pierces(1, follow.spawn_serial + 1, d.combat_tick), "one follow-up per side")
	for step in Court.Siege.FLIGHT:
		if not follow.is_active:
			break
		d.combat_tick += 1
		follow.step_tick(MatchClock.STEP_SECONDS)
	_t.eq(keep.health, hp - 1, "third live projectile traverses real opening")
	_t.eq(siege.core_loss, 1, "actual damage, not nominal fire")
	_t.eq(c.diplomacy.losses, [0, 1], "late pursuit counted once")
	_t.that(c.diplomacy.receipt(now + Court.Envoys.TERM).contains("我方破墙"), "retain the opener in the private recap")
	_t.eq(siege.core_side, 1, "credit the gun that hit the keep")
	_t.eq(c.diplomacy.pact.proof, 2, "tracked partner impact counts without an active focus")
	_t.eq(cues, [[&"stone", 1, wall], [&"breach", 2, wall], [&"keep", 1, 0]], "real impacts drive distinct cues in order")
	siege.core_hit(1, follow.spawn_serial, d.combat_tick, 0)
	_t.eq(cues.size(), 3, "no cue for absorbed damage")
	_main.presentation_events.siege.disconnect(collect)
	siege.fire(2, 900, siege.state.opened + Court.Siege.PURSUIT)
	_t.eq(siege.state.follow[0], 0, "no bonus at deadline")
	siege.core_hit(2, 900, d.combat_tick, 5)
	_t.eq(siege.core_sides.size(), 1, "unrelated fire earns no joint credit")
	siege.fire(2, 901, siege.state.opened + Court.Siege.PURSUIT - 1)
	siege.core_hit(2, 901, siege.state.opened + Court.Siege.PURSUIT, 2)
	_t.eq(siege.core_total, 3, "sum actual loss across the two attackers")
	_t.eq(siege.core_sides.size(), 2, "two tracked hits earn joint credit")
	_t.eq(c.diplomacy.pact.proof, 3, "letter reflects both contributors")
	_t.eq(c.diplomacy.private_trust[1], 1, "one trust reward")
	c.diplomacy.credit(2, 2)
	_t.eq(c.diplomacy.private_trust[1], 1, "no duplicate reward from focus and projectile")
	siege.deflect(siege.state.follow[1])
	_t.eq(siege.state.follow[1], -1, "reflection disarms and does not refund")
	c.diplomacy.pact.status = Court.Envoys.BROKEN
	siege.sync(c, _main)
	_t.that(d.court_siege == null and siege.state.is_empty(), "broken pact clears siege")
	_t.that(siege.core_sides.is_empty() and siege.core_total == 0, "no carryover into next siege")


func _strategy() -> void:
	var cfg := _config(MapRules.ROYAL_COURT, "command", 2)
	for bad in [-1, true, 3, "2"]:
		cfg.court_ai = bad
		_t.that(not FormalMatchConfigScript.validate(cfg).ok, "reject invalid court difficulty")
	cfg.court_ai = Court.INTRO
	_t.that(FormalMatchConfigScript.validate(cfg).ok, "intro allowed")
	if not await _boot(MapRules.ROYAL_COURT, "command", 2):
		_t.that(false, "strategy fixture")
		return
	_t.eq(_main.runtime.contest.ai_level, Court.STANDARD, "legacy defaults to standard")
	_t.that(_main.start_formal_match(cfg), "intro opens")
	_t.eq(_main.runtime.contest.order_interval(), Court.RESET * 2, "more time to read the board")
	cfg.court_ai = Court.STRATEGIC
	_t.that(_main.start_formal_match(cfg), "strategic opens")
	await process_frame
	await _roundtrip()
	var rt = _main.runtime
	var c = rt.contest
	_t.eq(c.ai_level, Court.STRATEGIC, "difficulty restored")
	_t.eq(c.order_interval(), Court.RESET, "no faster commands")
	c.roles = [Court.LORD, Court.REBEL, Court.GUARD, Court.REBEL, Court.CLAIMANT, Court.GUARD, Court.REBEL]
	var tick := Court.RESET
	c._commit(1, 0, tick)
	c._commit(2, 1, tick)
	_t.eq(c._choose(rt, 5, tick), 1, "public siege triggers rescue")
	_t.eq(c._choose(rt, 3, tick), 2, "cover the siege by targeting the pursuer")
	c.sieges[1] = 2
	_t.that(c.conflicts(3, 2, 1), "decline a dogpile on a repeated public besieger")
	c.targets[1] = 3
	_t.that(not c.conflicts(3, 2, 1), "self defence overrides presumed ally")
	c.targets[1] = 0
	c.owners = [1, 1, -1]
	_t.that(not c.conflicts(3, 2, 1), "two gates break presumed loyalty")
	c.owners = [-1, -1, -1]
	_t.that(c.campaign_priority(4, 0, 1, tick) > 0, "claimant can court the king")
	c.roles[1] = Court.GUARD
	_t.that(c.conflicts(3, 2, 1), "an impostor can also gain protection")
	_t.eq(c._choose(rt, 5, tick), 1, "no secret-role oracle")
	c._commit(4, 1, tick)
	c.owners = [4, -1, -1]
	c.progress[2] = [0, 0, 0, 0, 4, 0, 0]
	_t.eq(c._choose(rt, 4, tick), 9, "take nearly held second gate")
	rt.turrets[0].health = 30
	_t.eq(c._choose(rt, 4, tick), 1, "must keep city alive until ready")
	_t.eq(c._choose(rt, 3, tick), 0, "finish weak city instead of chasing")
	c.owners[2] = 4
	_t.eq(c._choose(rt, 4, tick), 0, "turn on city with both gates")
	_t.that(c.campaign_priority(4, 1, 0, tick) > 0, "now court the besiegers")
	_t.that(c._choose(rt, 3, tick) in [7, 9], "contest potential stolen win")
	rt.turrets[0].health = rt.turrets[0].max_health
	c.owners = [-1, -1, -1]
	c.roles = [Court.LORD, Court.REBEL, Court.GUARD, Court.REBEL, Court.CLAIMANT, Court.GUARD, Court.REBEL]
	c.targets.fill(-1)
	c.times.fill(-Court.RESET)
	c.sieges.fill(0)
	c._commit(1, 0, tick)
	c._commit(2, 1, tick)
	c._commit(6, 2, tick)
	_t.eq(c.public_read(6, tick), "替红方解围", "explain covering fire by public actions")
	_t.eq(c._choose(rt, 3, tick), 0, "another gun already covers this lane")
	_t.that(not c.covers_siege(1, tick), "one order alone can be a feint")
	_t.that(c.diplomacy.announce(1, 0, tick), "public siege test")
	c.diplomacy.hit(c, 2, 1, 0, tick)
	_t.that(c.covers_siege(1, tick), "one witnessed siege earns provisional protection")
	_t.that(not c.covers_siege(1, tick + Court.Envoys.TERM), "one hit is not permanent proof")
	c._commit(3, 0, tick)
	_t.eq(c._strategic_target(rt, 5, tick), 3, "guard takes the uncovered lane")
	_t.that(c.diplomacy.announce(2, 1, tick), "request help with a covered attacker")
	_t.eq(c._choose(rt, 5, tick), 3, "unproven accusation does not displace a better target")
	c.diplomacy.hit(c, 2, 2, 1, tick)
	_t.eq(c._choose(rt, 5, tick), 1, "witnessed hit redirects the guard to the requested attacker")
	_t.eq(c.diplomacy.last_speaker, 2, "confirmed response attributed to the caller")
	rt.turrets[0].health = 20
	_t.eq(c._choose(rt, 5, tick), 3, "critical keep overrides persuasion")
	c.sieges[1] = 2
	c._commit(1, 3, tick)
	_t.that(not c.covers_siege(1, tick), "cover ends upon turning against a besieger")
	_t.eq(c.public_read(1, tick), "拦截攻城方", "current gun takes precedence over old evidence")
	c.owners[0] = 4
	c._commit(4, Court.FIRST_GATE + 1, tick)
	c.diplomacy.announce(4, Court.Envoys.PROTECT, tick)
	_t.eq(c.public_read(4, tick), "护驾却抢门", "pledge and current objective can disagree")
	c.roles[4] = Court.GUARD
	_t.eq(c.public_read(4, tick), "护驾却抢门", "an identical action never discloses hidden roles")
	c.owners[1] = 4
	_t.eq(c.public_read(4, tick), "手握两门", "two gates outrank a claim")


func _training() -> void:
	const Campaign = preload("res://scripts/AllianceCampaign.gd")
	var cfg := _config(MapRules.ROYAL_COURT, "command", 2)
	var chosen := {"points": [1, 0, 0, 1, 0], "style": 0}
	cfg.training = chosen
	_t.that(not FormalMatchConfigScript.validate(cfg).ok, "no training without opening")
	cfg.opening_volley = true
	for invalid in [[2, 0, 0, 1, 0], [0, 0, -1, 0, 0], [1], [false, 0, 0, 0, 0]]:
		cfg.training = {"points": invalid, "style": 0}
		_t.that(not FormalMatchConfigScript.validate(cfg).ok, "reject invalid allocation")
	cfg.training = chosen
	if not await _boot(MapRules.ROYAL_COURT, "command", 2) or not _main.start_formal_match(cfg):
		_t.that(false, "training starts")
		return
	var rt = _main.runtime
	var c = rt.contest
	_t.eq(rt.fire_system.inventory[2], 7, "first rank only adds one")
	_t.eq(rt.fire_system.inventory[1], 6, "no opponent bonus")
	_t.eq(rt.fire_system.conservation_gap(2), 0, "opening accounted")
	_t.eq(c.gate_duration(), 660, "skirmisher extends gate window")
	_t.eq(c.player_duration(2), 600, "turret window unchanged")
	await process_frame
	var hud = _panel().get_node("Objective")
	hud._process(0)
	_t.that(hud.tactic.visible and not hud.tactic.get_global_rect().intersects(hud.clues.get_global_rect()), "style control clear")
	_t.that(c.command(_main, 7), "order gate")
	hud.tactic.pressed.emit()
	_t.eq(c.style, 1, "switch to retake")
	_t.eq(c.pending, 7, "style keeps queued order")
	var bad: Dictionary = c.save()
	bad.phase[2] = 5
	_t.that(not Court.valid_court(bad, _main.match_tick, 2, true), "reject invalid cycle")
	bad = c.save()
	bad.style = 42
	_t.that(not Court.valid_court(bad, _main.match_tick, 2, true), "reject invalid style")
	_t.that(not Court.valid_court(c.save(), _main.match_tick, 2), "legacy config cannot carry trained state")
	c.phase[2] = 3
	await _roundtrip()
	rt = _main.runtime
	c = rt.contest
	_t.eq(c.pending, 7, "restore gate")
	_t.eq(c.phase[2], 3, "restore firing pattern")
	_t.eq(c.style, 1, "restore changed style")
	_t.eq(rt.fire_system.inventory[2], 7, "restore never grants twice")
	_t.eq(rt.formal_config.training, chosen, "battle style leaves deployment alone")
	_t.eq(c.gate_duration(), 660, "recover skill")
	cfg.training = {"points": [2, 0, 0, 0, 0], "style": 1}
	_t.that(_main.start_formal_match(cfg), "assault specialist")
	rt = _main.runtime
	_t.eq(rt.fire_system.inventory[2], 7, "second rank cannot stack first volley")
	_main.match_tick = Court.Build.BONUS_TICK
	rt.contest.aim(_main)
	_t.eq(rt.fire_system.inventory[2], 9, "later resupply")
	_t.eq(rt.fire_system.conservation_gap(2), 0, "resupply accounted")
	cfg.training = {"points": [0, 1, 1, 0, 0], "style": 0}
	_t.that(_main.start_formal_match(cfg), "economic hybrid")
	rt = _main.runtime
	_t.eq(rt.development.reserve_balance(2), 6, "reserve")
	_t.eq(rt.development.material_balance(2), 5, "materials")
	cfg.training = {"points": [0, 0, 1, 0, 1], "style": 0}
	_t.that(_main.start_formal_match(cfg), "supply hybrid")
	rt = _main.runtime
	rt.diplomacy.activate_alliance(2, 1, _main.match_tick, GameConfig.DIPLOMACY_PROTECTION_TICKS, 4)
	rt.contest._mastery_checked = true # Unit tests must not award profile progress.
	_t.eq(Campaign.aid_cost(rt, 1), 8, "ally pays normal cost")
	_t.that(Campaign.send_aid(_main, 2, 1, int(FactionAIState.Controller.HUMAN)), "six reserve can supply")
	_t.eq(rt.development.reserve_balance(2), 0, "exact debit")
	_t.eq(rt.fire_system.inventory[1], 14, "ally gets full eight")
	_t.that(not Campaign.send_aid(_main, 2, 1, int(FactionAIState.Controller.HUMAN)), "quota intact")
	await _dispose_main()


func _career() -> void:
	const Build = Court.Build
	var data := ConfigFile.new()
	_t.eq(Build.progress(data).budget, 1, "new commander")
	data.set_value("court", "mastered", true)
	_t.eq(Build.progress(data).budget, 2, "preserve veteran point")
	data.set_value("court", "merit", "260")
	_t.eq(Build.progress(data).merit, 0, "reject non-numeric merit")
	Build.award(data, "10", false, false)
	_t.eq(Build.progress(data).merit, 20, "defeat gives completion credit")
	Build.award(data, "10", true, true)
	_t.eq(Build.progress(data).merit, 20, "same save cannot change reward")
	Build.award(data, "11", true, true)
	_t.eq(Build.progress(data).budget, 3, "win and holding gate both count")
	for i in 8:
		Build.award(data, str(i), i % 2 == 0, i % 2 == 1)
		_t.eq(Build.progress(data).merit, 90 + i * 30, "independent credit and cap")
	_t.eq(Build.progress(data).budget, 5, "maximum deployment")
	for case in [["0", [13, 22, 32, 39, 54]], ["0123", [9, 15, 22, 28, 39]], ["3", [7, 11, 16, 22, 30]]]:
		var profile := ConfigFile.new()
		var at := []
		for j in 100:
			var outcome := int(case[0][j % case[0].length()])
			Build.award(profile, str(j), outcome >= 2, outcome % 2 == 1)
			var k := at.size()
			var price: int = Build.PRICES[k]
			if Build.research(profile, k, price).is_empty():
				at.append(j + 1)
				_t.that(not Build.research(profile, k, price).is_empty(), "no duplicate purchase")
				if at.size() == 5:
					break
		_t.eq(at, case[1], "replicate campaign path " + case[0])
		_t.eq(Build.progress(profile).funds, 0, "all costs paid with capped funds")
	var old := ConfigFile.new()
	old.set_value("court", "merit", 260)
	_t.eq(Build.progress(old).funds, 30, "legacy profile earns first research")
	_t.that(not Build.research(old, 0, 29).is_empty(), "stale quote cannot spend")
	_t.that(Build.research(old, 0, 30).is_empty(), "first school unlocked")
	_t.eq(Build.progress(old).funds, 0, "debit survives reload")
	_t.that(not Build.research(old, 1, 45).is_empty(), "reject missing funds or level")
	_t.that(not Build.can_equip({"points": [2,3,0,0,0], "style": 0}, Build.progress(old)), "locked primary")
	_t.that(Build.can_equip({"points": [3,2,0,0,0], "style": 0}, Build.progress(old)), "learned primary")
	_t.that(not Build.valid({"points": [4,1,0,0,0], "style": 0}), "reject tier four")
	var cfg := _config(MapRules.ROYAL_COURT, "command", 2)
	cfg.opening_volley = true
	cfg.training = {"points": [2, 1, 2, 0, 0], "style": 1}
	for key in [true, 2, "", "-3", "bad]", "1".repeat(49)]:
		cfg.career_id = key
		_t.that(not FormalMatchConfigScript.validate(cfg).ok, "reject invalid run key")
	cfg.career_id = Build.new_run()
	_t.that(not Build.valid({"points": [2, 2, 2, 0, 0], "style": 1}), "reject six points")
	var tree := preload("res://scripts/ui/CourtTraining.gd").new()
	tree.setup()
	tree.edit({"points": [0, 1, 0, 0, 0], "style": 1}, 3, 60)
	tree._choose(0, 2)
	_t.eq(tree.draft.points, [2, 1, 0, 0, 0], "second tier preserves other choices")
	tree._choose(2, 1)
	_t.eq(Build.spent(tree.draft), 3, "no overspending")
	tree._choose(0, 2)
	tree._choose(2, 1)
	_t.eq(tree.draft.points, [1, 1, 1, 0, 0], "refund one and reassign")
	var preview := {"points": [1,0,0,1,0], "style": 1}
	var quote_profile := {"level": 7, "funds": 30, "learned": [], "budget": 5}
	tree.edit(preview, 5, 500, quote_profile)
	tree._toggle_academy()
	tree._study()
	_t.that(tree.quoted and tree.study.text.contains("30"), "price visible before spending")
	_t.that(tree.stats.funds == 30 and tree.stats.learned.is_empty(), "quote is free")
	tree._choose(2, 1)
	_t.that(not tree.quoted and tree.draft == preview, "changing school clears quote and preserves draft")
	tree._study()
	tree._back()
	_t.that(not tree.quoted and not tree.studying and tree.stats.funds == 30, "back cancels quote")
	tree.edit(preview, 5, 500, Build.progress(old))
	tree._toggle_academy()
	_t.that(not tree.study.disabled and tree.study.text.contains("装配"), "learned school can be equipped with no funds")
	tree._study()
	_t.that(not tree.studying and tree.draft.points[0] == 3 and preview.points[0] == 1, "equipping changes only the draft")
	_t.that(tree.has_changes() and tree.confirm.text.contains("免费") and tree.cancel.text.contains("放弃"), "free equip needs explicit apply")
	var applied := tree.draft.duplicate(true)
	tree.edit(applied, 5, 500, tree.stats)
	_t.that(not tree.has_changes() and tree.confirm.text == "返回部署" and tree.deployment_label().contains("已带入"), "reopening the deployment is clean")
	tree.styles[0].pressed.emit()
	_t.that(tree.has_changes(), "style alone can change deployment")
	tree.styles[1].pressed.emit()
	_t.that(not tree.has_changes(), "reverting style clears draft warning")
	tree.load_preset(applied, 2, false)
	_t.that(tree.has_changes(), "card alone can change deployment")
	tree.load_preset(applied, -1, false)
	_t.that(not tree.has_changes(), "restoring original card clears draft warning")
	tree.load_preset(preview, -1, true)
	_t.that(tree.has_changes() and tree.deployment_label().contains("降阶"), "loading a reduced preset keeps the original deployment as baseline")
	tree._toggle_academy()
	_t.eq(tree.cancel.text, "返回", "leaving the academy keeps the draft")
	tree._back()
	_t.that(tree.has_changes() and tree.cancel.text.contains("放弃"), "draft warning restored after preview")
	tree.reset.pressed.emit()
	_t.that(tree.has_changes() and not tree.deployment_label().contains("降阶"), "manual changes do not claim to be the reduced preset")
	tree.free()
	if not await _boot(MapRules.ROYAL_COURT, "command", 2) or not _main.start_formal_match(cfg):
		_t.that(false, "career starts")
		return
	var rt = _main.runtime
	_t.eq(rt.fire_system.inventory[2], 7, "career opening volley")
	_t.eq(rt.development.reserve_balance(2), 12, "career reserve")
	_t.eq(rt.development.material_balance(2), 5, "career materials")
	_t.eq(rt.fire_system.inventory[1], 6, "no grant to other factions")
	await _roundtrip()
	_t.eq(_main.runtime.formal_config.career_id, cfg.career_id, "resume same reward key")
	_t.eq(_main.runtime.formal_config.training, cfg.training, "preserve deployed build")
	_t.that(_main.restart_formal_match(), "new battle starts")
	_t.that(_main.runtime.formal_config.career_id != cfg.career_id, "rematch is distinct")
	const Campaign = preload("res://scripts/AllianceCampaign.gd")
	var effects := []
	for primary in 5:
		for partner in 5:
			if primary == partner:
				continue
			var points := [0, 0, 0, 0, 0]
			points[primary] = 3
			points[partner] = 2
			cfg.training = {"points": points, "style": 0}
			_t.that(not Build.combo(cfg.training).is_empty(), "named combination")
			_t.that(_main.start_formal_match(cfg), "deploy " + Build.title(cfg.training))
			rt = _main.runtime
			var stock: int = rt.development.reserve_balance(2)
			var wall: int = rt.development.material_balance(2)
			var gate: int = rt.contest.gate_duration()
			var cost: int = Campaign.aid_cost(rt, 2)
			_t.eq(stock, 18 if primary == 2 else (15 if partner == 2 else 0), "economic opener")
			_t.eq(wall, 15 if primary == 1 else (13 if partner == 1 else 0), "construction opener")
			_t.eq(gate, 780 if 3 in [primary, partner] else 600, "focus length")
			_t.eq(cost, 2 if primary == 4 else (3 if partner == 4 else 8), "aid cost")
			_t.eq(Campaign.aid_cost(rt, 1), 8, "no opponent discount")
			_main.match_tick = Build.BONUS_TICK
			rt.contest.aim(_main)
			var ammo: int = rt.fire_system.inventory[2]
			_t.eq(ammo, 11 if primary == 0 else (10 if partner == 0 else 6), "ranked supply")
			_t.eq(rt.fire_system.conservation_gap(2), 0, "career conservation")
			var effect := [ammo, stock, wall, gate, cost]
			_t.that(effect not in effects, "swapping schools changes the battle")
			effects.append(effect)
	_t.eq(effects.size(), 20, "all ordered pairs")
	# The bonus probes above advanced match_tick alone. Save a real deployment
	# whose simulation and elapsed time still agree.
	_t.that(_main.start_formal_match(cfg), "start a fresh pair for save/load")
	await _roundtrip()
	_t.eq(_main.runtime.formal_config.training, cfg.training, "preserve third tier")
	_t.eq(Campaign.aid_cost(_main.runtime, 2), 2, "restore primary")
	_t.eq(_main.runtime.contest.gate_duration(), 780, "restore secondary")
	await _dispose_main()


func _evolutions() -> void:
	const Academy = preload("res://scripts/ui/CourtAcademy.gd")
	const Campaign = preload("res://scripts/AllianceCampaign.gd")
	var cfg := _config(MapRules.ROYAL_COURT, "command", 2)
	cfg.opening_volley = true
	cfg.career_id = Court.Build.new_run()
	if not await _boot(MapRules.ROYAL_COURT, "command", 2):
		_t.that(false, "evolution fixture starts")
		return
	for route in 5:
		var plan := Academy.advice(route, {"budget":5, "learned":[route]})
		plan.evolved = true
		cfg.training = plan
		_t.eq(FormalMatchConfigScript.validate(cfg).ok, route < 3, "only selected pairs have an evolution")
		if route >= 3:
			continue
		_t.that(_main.start_formal_match(cfg), "opt-in deployment")
		var rt = _main.runtime
		var bundle = rt.contest.evolution
		var stats := Academy.values(plan)
		_t.eq(rt.fire_system.inventory[2], stats[0], "opening matches preview")
		_t.eq(rt.fire_system.inventory[1], 6, "no evolution on opponents")
		_t.eq(rt.development.material_balance(2), stats[2], "material preview")
		_t.eq(rt.development.reserve_balance(2), stats[3], "reserve preview")
		_t.eq(Campaign.aid_cost(rt, 2), stats[5], "first aid preview")
		var bad: Dictionary = rt.contest.save()
		bad.evolution.tax = 3
		_t.that(not Court.valid_court(bad, 0, 2, true, -1, Court.STANDARD, plan), "reject forged debt")
		_t.that(not Court.valid_court(rt.contest.save(), 0, 2, true), "no orphan evolution")
		rt.turrets[2].take_damage(1)
		bundle.settle(rt, [2], _main.match_tick)
		var materials: int = stats[2] + [4,5,8][route]
		_t.eq(rt.development.material_balance(2), materials, "simultaneous first damage and gate")
		_t.eq(rt.fire_system.inventory[2], stats[0]+(2 if route == 0 else 0), "gate fire")
		await _roundtrip()
		rt = _main.runtime
		bundle = rt.contest.evolution
		_t.eq(bundle.settle(rt, [2], _main.match_tick), "", "loaded triggers spent")
		_t.eq(rt.development.material_balance(2), materials, "no duplicate materials")
		if route == 0:
			var at: int = bundle.state.gate
			_t.eq(bundle.withhold(10, at), 0, "no retroactive tax")
			_t.eq(bundle.withhold(10, at+1800), 2, "last eligible tick")
			_t.eq(bundle.withhold(10, at+1800), 0, "debt paid")
			bundle.state.tax = 0
			_t.eq(bundle.withhold(10, at+1801), 0, "expired")
		if route == 1:
			_t.that(rt.diplomacy.activate_alliance(2,1,_main.match_tick,3600,4), "eligible ally")
			rt.development.reserve.set_initial_balance(2,4)
			_t.that(not Campaign.send_aid(_main,2,1,1), "first aid needs five")
			_t.eq(Campaign.aid_cost(rt,2), 5, "failure keeps surcharge")
			_t.eq(rt.development.reserve_balance(2), 4, "failure does not spend")
			rt.development.reserve.set_initial_balance(2,5)
			_t.that(Campaign.send_aid(_main,2,1,1), "first aid succeeds")
			_t.eq(rt.development.reserve_balance(2), 0, "surcharge billed once")
			_t.eq(Campaign.aid_cost(rt,2), 3, "later alliances pay normal fee")
		var before: int = rt.development.reserve_balance(2)
		for tick in [3600,3600,7200,7200]:
			bundle.settle(rt, [2], tick)
		_t.eq(rt.development.reserve_balance(2)-before, [4,10,6][route], "timed receipts occur once")
		_t.eq(rt.fire_system.conservation_gap(2), 0, "evolution fire is accounted")
	await _dispose_main()


func _cards() -> void:
	const Cards = Court.Cards
	var seeds := {}
	for n in 128:
		var hand := Cards.deal(n)
		_t.eq(hand, Cards.deal(n), "repeatable cards")
		_t.eq(hand.size(), 3, "three offers")
		var schools := []
		for id in hand:
			_t.that(id / 2 not in schools, "distinct schools")
			schools.append(id / 2)
			seeds[id] = n
	_t.eq(seeds.size(), 10, "all cards reachable")
	var draft := preload("res://scripts/ui/CourtDraft.gd").new()
	root.add_child(draft)
	draft.setup()
	draft.edit(731, -1)
	for trial in [false, true]:
		draft._switch(trial)
		_t.that(draft.confirm.get_theme_stylebox("normal") is StyleBoxFlat, "skip is secondary")
		draft.choices[1].pressed.emit()
		_t.eq(draft.pick, draft.hand[1], "select without leaving the draft")
		_t.that(draft.visible and draft.confirm.text.contains(Cards.CARDS[draft.pick][0]), "confirm names selected card")
		draft.choices[2].pressed.emit()
		_t.eq(draft.pick, draft.hand[2], "change before confirming")
		draft.choices[2].pressed.emit()
		_t.that(draft.pick == -1 and draft.confirm.text == "不带锦囊" and not draft.confirm.disabled, "skip remains available")
	draft.queue_free()
	if not await _boot(MapRules.ROYAL_COURT, "command", 2):
		_t.that(false, "court boot")
		return
	var cfg := _config(MapRules.ROYAL_COURT, "command", 2)
	cfg.opening_volley = true
	cfg.seed = 1
	cfg.stratagem = Cards.CARAVAN
	_t.that(not FormalMatchConfigScript.validate(cfg).ok, "cannot attach card without training")
	cfg.training = {"points": [0, 0, 0, 0, 0], "style": 0}
	for bad in [-1, 10, true, 5.0, Cards.LAST_CELL]:
		cfg.stratagem = bad
		_t.that(not FormalMatchConfigScript.validate(cfg).ok, "reject invalid or undealt card")
	for id in seeds.size():
		cfg.seed = seeds[id]
		cfg.stratagem = id
		if not _main.start_formal_match(cfg):
			_t.that(false, "card starts %s" % id)
			continue
		var rt = _main.runtime
		var c = rt.contest
		c._mastery_checked = true
		c.verdict(rt)
		c.settle_training(_main, false)
		_t.that(not c.spent, "card waits %s" % id)
		if id == Cards.CARAVAN:
			await _roundtrip()
			rt = _main.runtime
			c = rt.contest
			c._mastery_checked = true
			_t.that(not c.spent and c.card == id, "unused card survives save")
		var field = rt.battlefield
		var gun = rt.turrets[2]
		var gate: Rect2i = MapRules.COURT_GATES[0]
		var fs = rt.fire_system
		var fire := 0
		match id:
			Cards.LAST_CELL, Cards.TOLL, Cards.COMEBACK:
				for i in (4 if id == Cards.LAST_CELL else 5):
					field.claim_cell(gate.position + Vector2i(i % 3, i / 3), 1 if id == Cards.COMEBACK else 2)
				c.verdict(rt)
				if id == Cards.COMEBACK:
					fire = 4
			Cards.BATTERY:
				c.pending = 1
				c.settle_training(_main, false)
				_t.that(not c.spent, "no fire for cancelled orders")
				c.pending = c.NONE
				c._commit(2, 1, 0)
				fire = 3
			Cards.STONE:
				gun.health = gun.max_health / 2
			Cards.AMBUSH:
				c._commit(1, 2, 0)
				fire = 4
			Cards.CARAVAN:
				_main.match_tick = 24 * MatchClock.TICKS_PER_SECOND - 1
				c.settle_training(_main, false)
				_t.that(not c.spent, "no early income")
				_main.match_tick += 1
			Cards.CROSSING:
				c._commit(2, c.FIRST_GATE, 0)
				rt.diplomacy.activate_alliance(2, 1, 0, GameConfig.DIPLOMACY_PROTECTION_TICKS, 4)
				for i in 9:
					field.claim_cell(gate.position + Vector2i(i % 3, i / 3), 1)
				c.verdict(rt)
				c.settle_training(_main, false)
				_t.that(not c.spent and c.progress[0][1] == 9, "never steal allied cells")
				field.claim_cell(gate.position, 3)
				c.verdict(rt)
			Cards.RELAY:
				rt.diplomacy.activate_alliance(2, 1, 0, GameConfig.DIPLOMACY_PROTECTION_TICKS, 4)
				var before: int = fs.inventory[1]
				fs.inventory[1] = fs.inventory_cap() - 1
				c.settle_training(_main, false)
				_t.that(not c.spent and fs.inventory[2] == 6, "no partial delivery")
				fs.inventory[1] = before
				fire = 2
			Cards.CONVOY:
				rt.diplomacy.supplied[2] = true
				fire = 5
		for repeat in 2:
			c.settle_training(_main, false)
		_t.that(c.spent, "triggered %s" % id)
		_t.eq(fs.inventory[2], 6 + fire, "single grant %s" % id)
		_t.eq(fs.inventory[1], 8 if id == Cards.RELAY else 6, "ally share")
		_t.eq(fs.conservation_gap(2), 0, "fire conservation")
		if id == Cards.STONE:
			_t.eq(gun.health, gun.max_health / 2 + ceili(gun.max_health * 0.15), "one repair")
		if id in [Cards.CROSSING, Cards.LAST_CELL]:
			_t.eq(c.progress[0][2], 1 if id == Cards.CROSSING else 5, "one cell")
		if id in [Cards.TOLL, Cards.CARAVAN]:
			_t.eq(rt.development.reserve_balance(2), 10 if id == Cards.TOLL else 6, "one reserve grant")
		if id == Cards.LAST_CELL:
			var state: Dictionary = c.save()
			_t.that(not Court.valid_court(state, 0, 2, true), "legacy save cannot inject card")
			state.spent = 1
			_t.that(not Court.valid_court(state, 0, 2, true, id), "strict use flag")
			state.erase("spent")
			_t.that(not Court.valid_court(state, 0, 2, true, id), "use flag required")
			await _roundtrip()
			_t.that(_main.runtime.contest.spent and _main.runtime.contest.card == id, "disk preserves spent card")
	await _dispose_main()


func _trials() -> void:
	const Cards = Court.Cards
	if not await _boot(MapRules.ROYAL_COURT, "command", 2):
		_t.that(false, "trial boot")
		return
	var cfg := _config(MapRules.ROYAL_COURT, "command", 2)
	cfg.opening_volley = true
	cfg.training = {"points": [0, 0, 1, 0, 1], "style": 0}
	cfg.trial_cards = true
	_t.that(not FormalMatchConfigScript.validate(cfg).ok, "no trial flag without a choice")
	cfg.stratagem = Cards.deal(cfg.seed)[0]
	_t.that(not FormalMatchConfigScript.validate(cfg).ok, "no ordinary card in trial slot")
	cfg.stratagem = Cards.COUNTER
	_t.that(_main.start_formal_match(cfg), "counter starts")
	var rt = _main.runtime
	var c = rt.contest
	c._mastery_checked = true
	var start: Vector2i = MapRules.COURT_GATES[0].position
	while _main.match_tick < Cards.HOLD + 2:
		await physics_frame
	var loss: int = _main.match_tick
	c.windows.fill(0)
	for i in 5:
		rt.battlefield.claim_cell(start + Vector2i(i % 3, i / 3), 2)
	for i in range(5, 9):
		rt.battlefield.claim_cell(start + Vector2i(i % 3, i / 3), 1)
	c.verdict(rt)
	Cards.activate(c.card, c, rt, 0)
	rt.battlefield.claim_cell(start, 1)
	c.verdict(rt)
	Cards.activate(c.card, c, rt, Cards.HOLD - 1)
	_t.eq(c.windows[0], 0, "brief ownership does not arm")
	rt.battlefield.claim_cell(start, 2)
	c.verdict(rt)
	Cards.activate(c.card, c, rt, loss - Cards.HOLD)
	rt.battlefield.claim_cell(start, 1)
	c.verdict(rt)
	c.settle_training(_main, false)
	_t.eq(c.retake_left(0, loss), 20, "full retake window")
	var bad: Dictionary = c.save()
	bad.windows[0] = -loss - 2
	_t.that(not Court.valid_court(bad, loss, 2, true, Cards.COUNTER), "future loss invalid")
	await _roundtrip()
	rt = _main.runtime
	c = rt.contest
	c._mastery_checked = true
	_t.eq(c.windows[0], -loss - 1, "restore does not restart window")
	c.pending = c.FIRST_GATE
	c.settle_training(_main, false)
	_t.that(not c.spent, "pending fire cannot retake")
	c.pending = c.NONE
	var expired = Court.new(cfg, c.save())
	expired.verdict(rt)
	expired._commit(2, c.FIRST_GATE, loss + Cards.RETAKE + 1)
	_t.that(not Cards.activate(expired.card, expired, rt, loss + Cards.RETAKE + 1), "late shot cannot retake")
	expired.free()
	_t.eq(c.retake_left(0, loss + Cards.RETAKE - 1), 1, "last second visible")
	await physics_frame
	await physics_frame
	c._commit(2, c.FIRST_GATE, _main.match_tick)
	c.settle_training(_main, false)
	_t.that(c.spent and c.gained == 2 and c.progress[0][2] == 6, "first shot retakes")
	await _roundtrip()
	_t.eq(_main.runtime.contest.gained, 2, "spent counter restored")
	cfg.stratagem = Cards.BOND
	_t.that(_main.start_formal_match(cfg), "bond starts")
	rt = _main.runtime
	c = rt.contest
	c._mastery_checked = true
	var d = rt.diplomacy
	d.activate_alliance(2, 1, 0, GameConfig.DIPLOMACY_PROTECTION_TICKS, 4)
	d.supplied[2] = true
	_main.match_tick = Cards.LOYALTY - 1
	c.settle_training(_main, false)
	_t.that(not c.spent, "no early payment")
	d.break_alliance(2, _main.match_tick, true, 0)
	d.activate_alliance(2, 3, _main.match_tick, GameConfig.DIPLOMACY_PROTECTION_TICKS, 4)
	_main.match_tick += 1
	c.settle_training(_main, false)
	_t.that(not c.spent and not d.supplied[2], "a new ally resets progress")
	_main.match_tick += Cards.LOYALTY
	d.joint[2].damage = 1
	c.settle_training(_main, false)
	_t.that(not c.spent, "one sided action is insufficient")
	d.joint[3].damage = 1
	c.settle_training(_main, false)
	c.settle_training(_main, false)
	_t.that(c.spent and rt.fire_system.inventory[2] == 9 and rt.fire_system.inventory[3] == 9, "both paid once")
	_t.eq(rt.fire_system.inventory[1], 6, "former ally unpaid")
	cfg.stratagem = Cards.LURE
	_t.that(_main.start_formal_match(cfg), "lure starts")
	rt = _main.runtime
	c = rt.contest
	_t.that(c.declare(_main, Court.Envoys.PROTECT) and not c.spent, "guarding is not an accusation")
	_t.that(_main.start_formal_match(cfg), "new declaration scenario")
	rt = _main.runtime
	c = rt.contest
	var declared: int = _main.match_tick
	_t.that(c.declare(_main, 5) and c.spent, "first accusation spends the card")
	_t.eq(c.diplomacy.suggested(c, rt, 0, _main.match_tick), 5, "a neutral listener can be persuaded")
	await _roundtrip()
	rt = _main.runtime
	c = rt.contest
	_t.eq(c.lure_at, declared, "declaration clock restored")
	c._commit(2, 4, _main.match_tick)
	for i in 2:
		rt.turrets[4].receive_projectile_hit(2, 1, _main.match_tick)
	_t.eq(c.diplomacy.words[2].trust, -1, "off-target focus loses trust only once")
	_t.eq(c.diplomacy.evidence(2), "转火失信", "public evidence")
	_t.that(not c.luring(2, _main.match_tick), "no persuasion after exposure")
	_t.that(not Court.Envoys.valid(c.diplomacy.save(), _main.match_tick, 2), "ordinary play rejects forged evidence")
	await _roundtrip()
	_t.eq(_main.runtime.contest.diplomacy.words[2].proof, -2, "evidence persists")
	await _dispose_main()


func _court_bounds(field, center: Vector2) -> Rect2:
	# Include the stepped boundary after the player's seat rotation.
	var xf: Transform2D = field.get_global_transform_with_canvas()
	var bounds := Rect2(center, Vector2.ZERO)
	for x in 72:
		for y in 72:
			if field.is_effective_cell(Vector2i(x, y)):
				bounds = bounds.merge(xf * Rect2(Vector2(x, y) * field.cell_size, Vector2.ONE * field.cell_size))
	return bounds


func _check_coach(hud) -> void:
	var c = hud.c
	var br = hud.briefing
	var me := 2
	var tick := 30
	var original = c.roles.duplicate()
	var before = c.owners.duplicate()
	var old_target: int = c.targets[1]
	var old_time: int = c.times[1]
	c.roles[me] = Court.GUARD
	c.targets[1] = 0
	c.times[1] = tick
	var public_hint: Array = br._next_move(c, me, tick)
	_t.that(public_hint[0].contains(GameConfig.faction_name(1)), "guard can spot an active siege")
	c.roles[1] = Court.CLAIMANT
	_t.eq(br._next_move(c, me, tick), public_hint, "changing a hidden role cannot change the advice")
	c.roles[me] = Court.LORD
	_t.eq(br._next_move(c, me, tick + Court.DURATION)[0], "先看谁在攻城", "expired siege no longer identifies a target")
	c.roles[me] = Court.REBEL
	var diplomacy = _main.runtime.diplomacy
	_main.runtime.diplomacy = null
	_t.eq(br._next_move(c, me, tick), [], "defer advice while diplomacy is restoring")
	_main.runtime.diplomacy = diplomacy
	_t.eq(br._next_move(c, me, tick)[0], "点中央王城", "rebel opening")
	var orders = _panel().field_orders
	orders.inspect_gun(0)
	hud._process(0)
	_t.that(orders.can_order_keep() and orders.court_fire.text.contains("我方集火王城"), "keep order names the actor and target")
	_t.that(not br.highlights_keep() and orders.title.text.contains("王城"), "open intel replaces the map hint")
	var tap := InputEventMouseButton.new()
	tap.button_index = MOUSE_BUTTON_LEFT
	tap.pressed = true
	var room: Rect2 = _main.runtime.current_layout.court_cabinets[me]
	tap.position = room.get_center()
	_t.that(orders.handle(tap) and orders.can_order_keep(), "cabinet click keeps order available without issuing it")
	_t.eq(c.pending, Court.NONE, "no accidental order")
	c.pending = 0
	orders.refresh()
	_t.that(not orders.can_order_keep() and orders.court_fire.text == "撤销待发集火", "pending order can only be revoked here")
	c.pending = Court.NONE
	tap.button_index = MOUSE_BUTTON_RIGHT
	_t.that(orders.handle(tap) and orders.dock_hint().is_empty(), "right click still dismisses intel")
	hud._process(0)
	c.owners[0] = 1
	c.owners[1] = 1
	_t.eq(br._next_move(c, me, tick)[0], "先抢对方一座门", "rebel denies a possible theft")
	c.roles[me] = Court.CLAIMANT
	c.owners[0] = me
	_t.eq(br._next_move(c, me, tick)[0], "再夺一座门楼", "one gate is not a win")
	c.owners[1] = me
	_t.eq(br._next_move(c, me, tick)[0], "守住两座门楼", "defend both gates")
	c.roles.assign(original)
	c.owners.assign(before)
	c.targets[1] = old_target
	c.times[1] = old_time


func _cabinet_layouts() -> void:
	for me in 7:
		if not await _boot(MapRules.ROYAL_COURT, "command", me):
			_t.that(false, "cabinet layout opens")
			return
		var rt = _main.runtime
		var hud = _panel().get_node("Objective")
		if not rt.battlefield.court_art_enabled():
			rt.battlefield.toggle_court_art()
			hud._process(0)
		var own = rt.chambers[me]
		for seat in rt.chambers:
			_t.eq(rt.chambers[seat]._other_seat, seat != me, "only other cabinets are subdued")
		if me == 2:
			_check_coach(hud)
		for size in [Vector2(1120, 720), Vector2(1152, 720), Vector2(1200, 720), Vector2(1240, 720), Vector2(1280, 720), Vector2(1365, 768), Vector2(1366, 720), Vector2(1440, 810), Vector2(1120, 840)]:
			_main._apply_view_size(size)
			hud._process(0)
			var rects: Dictionary = rt.current_layout.get("court_cabinets", {})
			_t.eq(rects.size(), 7, "court dock survives live resize")
			if rects.size() != 7:
				continue
			var board: Rect2 = _main._board_screen_rect()
			var notice: Rect2 = _main._court_notice_rect()
			var panel: Rect2 = _main._player_side_panel_rect(size)
			var front = hud.front
			_t.eq(front.visible, not panel.has_area(), "shortcuts only occupy a vacant console")
			var scores = _main._hud_ref("ui_canvas")
			var frame: Rect2 = _main._court_frame(_main._board_transform())
			var bounds := _court_bounds(rt.battlefield, frame.get_center())
			_t.that(bounds.position.y >= scores.top_panel.get_rect().end.y + 4 and bounds.end.y <= size.y - 43, "court clears both bars at %s seat %d: %s" % [size, me, bounds])
			if size == Vector2(1200, 720):
				_t.that(frame.size.x >= 625, "compact court fills the area above the taller footer")
			if size == Vector2(1280, 720):
				_t.that(frame.size.x >= 625 and front.visible, "16:9 fills the space between the inset bars")
				_t.that(is_equal_approx(hud.briefing.size.x, 182.0), "inset identity column stays one size smaller")
			if front.visible:
				_t.eq(hud.briefing.position.y, front.position.y, "both side panels share a top edge")
				_t.eq(front.size.x, 182.0, "gate and diplomacy cards stay narrow")
				if size == Vector2(1365, 768):
					var column: Rect2 = rt.current_layout.court_column
					_t.eq(column.size.x, front.size.x, "equal side widths at 1600x900")
					_t.that(column.position.x >= 60 and absf(column.position.x - (size.x - front.get_rect().end.x)) <= 1, "balanced outer margins")
					_t.eq(hud.briefing.position, column.position, "identity follows the moved column")
					_t.eq(_panel()._top_left_buttons.position.x, column.position.x, "events align with identity")
					_t.eq(scores.exit_button.get_rect().end.x, front.get_rect().end.x, "exit aligns with roster")
					_t.eq(_panel()._quick_bar.position.x, column.position.x, "stock aligns with identity")
					await process_frame
					var sections: Array = _panel()._court_dock._sections
					_t.eq(sections.size(), 3, "resources, message and orders have separate plates")
					for i in 2:
						_t.that(sections[i].get_rect().end.x + 14 <= sections[i+1].position.x, "footer groups have a clear gap")
					var courier = hud.companion
					courier._say(_main.match_tick, courier.Courier.Mood.SCOUT, "冰方占了两门，盯紧点！", 2)
					courier.update(hud, false, 0)
					var message: Label = _panel()._court_dock._message
					_t.that(courier.visible and message.self_modulate.a == 0, "courier replaces status without overlap")
					courier.clear_display()
					_t.eq(message.self_modulate.a, 1.0, "message restored after courier")
					_t.that(column.encloses(hud.help.get_rect()) and (not hud.tactic.visible or column.encloses(hud.tactic.get_rect())), "help and tactics stay inside the column")
				var bar := Rect2(_panel()._quick_bar.get_rect())
				_t.that(scores.top_panel.position.y >= 10 and bar.end.y <= size.y - 10, "outer breathing room above and below")
				_t.eq(bar.size.y, 56.0, "room for command bar padding")
				_t.that(front.get_rect().end.y <= bar.position.y - 14, "clear space below shortcuts")
				_t.that(hud.briefing.get_rect().end.y <= bar.position.y - 14, "clear space below own cabinet")
				_t.that(bar.position.x >= 14 and bar.end.x <= size.x - 14, "quick bar stays inside both edges")
				_t.that(rt.current_layout.court_column.position.x >= 14 and front.get_rect().end.x <= size.x - 14, "side panels inset")
				_t.that(bounds.end.y <= bar.position.y - 6 and bounds.position.y >= scores.top_panel.get_rect().end.y + 6, "live map clears both inset bars at %s seat %d" % [size, me])
			var inset: Rect2 = rt.current_layout.court_column.grow(-10)
			_t.that(inset.encloses(hud.clues.get_rect()), "buttons clear the outer edge")
			_t.that(inset.encloses(rects[me]) and rects[me].position.y >= hud.help.get_rect().end.y + 12, "room around local cabinet")
			if size == Vector2(1280, 720) and me == 2:
				var key := InputEventKey.new()
				key.keycode = KEY_F6
				key.pressed = true
				var original: Rect2 = hud.clues.get_rect()
				_main.select_court_surface(5)
				_t.eq(hud.glass_mode, 4, "paired uses titanium in battle")
				for surface in [0, 1, 2, 3, 4]:
					hud._unhandled_key_input(key)
					_t.eq(hud.glass_mode, surface, "cycle court surface")
					_t.eq(scores._score_glass.mode, surface, "score material in sync")
					_t.eq(_main.board_chassis.court_glass.mode, surface, "cabinet material in sync")
					_t.eq(front._roster_bg.mode, surface, "roster material in sync")
					_t.eq(hud.get_parent().field_orders._surface, surface, "diplomacy surface in sync")
					_t.eq(hud.clues.get_rect(), original, "no movement on style change")
					_t.eq(_main.board_chassis.court_glass.mouse_filter, Control.MOUSE_FILTER_IGNORE, "glass passes clicks")
			_t.eq(scores.top_bar_state_labels[me].visible, not front.visible, "one live source of opponent orders")
			if panel.has_area():
				_panel().select_faction((me + 1) % 7)
				_t.that(not _panel()._command_panel.visible, "details hide the wide console")
				_t.eq(_panel()._faction_popup.position, panel.position, "details borrow the wide console")
				_t.that(panel.encloses(_panel()._faction_popup.get_rect()), "details %s fit in console %s" % [_panel()._faction_popup.get_rect(), panel])
				_panel().close_faction_popup()
				_t.that(_panel()._command_panel.visible, "closing details returns the console")
			if front.visible:
				_check_score_strip(scores, me)
				_t.eq(front.factions.size(), 6, "exactly six other sides")
				_t.that(not front.factions.has(me), "own gun stays in the left column")
				_t.that(Rect2(Vector2.ZERO, size).encloses(front.get_rect()), "front fits on screen")
				_t.that(not front.get_rect().intersects(_panel()._quick_bar.get_rect()), "front clears bottom bar")
				for b in front.gates + front.factions.values():
					_t.that(front.get_global_rect().encloses(b.get_global_rect()), "shortcut inside right column")
			var right: float = panel.position.x if panel.has_area() else size.x - 230
			var left_count := 0
			for f in rects:
				var r: Rect2 = rects[f]
				_t.that(not bounds.grow(2).intersects(r), "court clears cabinet %d at %s seat %d: %s" % [f, size, me, bounds])
				_t.that(not front.visible or not front.get_rect().intersects(r), "front clears chambers")
				var ch = rt.chambers[f]
				var xf: Transform2D = ch.get_global_transform_with_canvas()
				_t.that(r.is_equal_approx(Rect2(xf.origin, ch.chamber_size * xf.get_scale())), "hit and effect geometry matches drawn cabinet")
				_t.that(r.end.x <= right and not r.intersects(notice), "clear of details and siege notice at %s, edge %.1f limit %.1f" % [size, r.end.x, right])
				_t.that(not r.intersects(hud.clues.get_rect()), "cabinet clears clues")
				_t.eq(r.intersects(hud.briefing.get_rect()), f == me, "only local cabinet inside column")
				for other in rects:
					if other > f:
						_t.that(not r.intersects(rects[other]), "distinct cabinet slots")
				if f == me:
					_t.that(ch == own and is_equal_approx(r.size.y, 227) and hud.briefing.get_rect().encloses(r), "reduced local cabinet inside column")
				else:
					left_count += int(r.get_center().x < board.get_center().x)
					if size == Vector2(1365, 768):
						var gap: float = r.position.x - hud.briefing.get_rect().end.x if r.get_center().x < board.get_center().x else front.position.x - r.end.x
						_t.that(gap >= 20 and gap < 21, "equal inner gaps at 1600x900")
					var baseline: float = _main._board_layout.chamber_size.x * _main._board_transform().get_scale().x
					_t.that(is_equal_approx(r.size.x, baseline * 1.2), "each remote cabinet enlarged by 20 percent")
			_t.eq(left_count, 3, "three cabinets per side")
			_t.that(not notice.intersects(panel), "campaign message beside console")
		await _check_front(hud, me)
		var signals = _panel().command_signals
		var foe: int = (me + 1) % 7
		rt.diplomacy.activate_alliance(foe, (me + 2) % 7, _main.match_tick, 900, me)
		_main.set_fire_policy(me, int(FactionAIState.Controller.HUMAN), true)
		signals.refresh()
		_t.that(signals.alert.is_visible_in_tree() and signals.release_fire.is_visible_in_tree(), "siege and fire controls still available")
		_t.that(not signals.release_fire.get_rect().intersects(hud.clues.get_rect()), "resume fire clears notebook")
		for r in _main._chamber_screen_rects():
			_t.that(not r.intersects(signals.alert.get_rect()) and not r.intersects(signals.release_fire.get_rect()), "signals clear both rails")
		if me == 2:
			_check_feedback(hud, own, me)
		rt.battlefield.toggle_court_art()
		hud._process(0)
		_t.that(not rt.current_layout.has("court_cabinets"), "original layout restored")
		_t.that(not hud.front.visible, "original layout hides shortcuts")
		_t.that(_main._hud_ref("ui_canvas").top_bar_state_labels[me].visible, "F7 restores status rows")
		_t.that(not _main.audio_manager.court_mix, "F7 restores the original sound mix")
		for f in rt.chambers:
			_t.eq(rt.chambers[f].position, _main._board_layout.chamber_positions[f], "original slot restored")
			_t.eq(rt.chambers[f].scale, Vector2.ONE * _main.chamber_scale, "original scale restored")


func _check_score_strip(scores, me: int) -> void:
	_t.eq(scores.top_panel.size.y, 58.0, "compact scores leave room above the court")
	_t.that(scores.settings_button.get_rect().position.x >= scores.top_panel.get_rect().end.x and scores.exit_button.get_rect().end.x <= _main._view_size.x, "header actions clear standings and screen edge")
	_t.that(not scores.top_panel.get_rect().intersects(_panel()._top_left_buttons.get_rect()), "scores clear event controls")
	_t.eq(scores.top_bar_name_labels[me].text, "我方", "own seat stays identifiable without an order row")
	var previous: Rect2 = scores.timer_label.get_global_rect()
	for f in 7:
		var card: Panel = scores.top_bar_segments[f]
		var area := card.get_global_rect()
		_t.that(scores.top_panel.get_rect().encloses(area) and area.position.x >= previous.end.x, "independent score click regions")
		_t.that(card.mouse_filter == Control.MOUSE_FILTER_STOP and not scores.top_bar_state_labels[f].visible, "card still accepts inspection")
		_t.eq(card.get_node("CardBg").visible, f == me or f == _main.runtime.observed_faction, "own and observed cards keep their highlights")
		previous = area


func _check_front(hud, me: int) -> void:
	var panel = _panel()
	var front = hud.front
	var rival := (me + 1) % 7
	var c = hud.c
	var scores = _main._hud_ref("ui_canvas")
	var old_counts: Dictionary = _main.current_score_counts.duplicate()
	_main._on_scores_changed({me: 12, rival: 12})
	_t.eq(scores.leader_label.text, "领土并列第 1", "exact ties share rank")
	_main._on_scores_changed({me: 12, rival: 13})
	_main._update_battle_meta()
	_t.eq(scores.leader_label.text, "领土第 2", "unrounded territory rank survives clock updates")
	var previous_observer: int = _main.runtime.observed_faction
	_main.set_observed_faction(rival)
	_t.that(scores.top_bar_segments[rival].get_node("CardBg").visible and scores.top_bar_name_labels[me].text == "我方", "observation does not move the player")
	_main.set_observed_faction(previous_observer)
	scores.update_court_strip({me: 12, rival: 13}, me, {rival: true}, previous_observer)
	_t.eq(scores.leader_label.text, "领土第 1", "eliminated territory cannot outrank a survivor")
	_t.eq(scores.top_bar_labels[rival].text, "出局", "elimination is distinct from no territory")
	_main._on_scores_changed(old_counts)
	panel._on_expand_pressed()
	hud._process(0)
	_t.that(not front.visible, "details replace shortcuts")
	panel._on_expand_pressed()
	hud._process(0)
	_t.that(front.visible, "shortcuts return on collapse")
	# During cold restore the formal panel is constructed before diplomacy.
	var restored_diplomacy = _main.runtime.diplomacy
	_main.runtime.diplomacy = null
	front.refresh(true)
	_t.that(not front.visible, "defer shortcuts until the treaty state is available")
	_main.runtime.diplomacy = restored_diplomacy
	front.refresh(true)
	_t.that(front.visible, "restore shortcuts after diplomacy loads")
	panel.select_faction(me)
	hud._process(0)
	_t.that(panel._popup_title.text.contains(_main.commander_name(me)), "detail shows commander name")
	_t.that(panel._popup_body.text.contains(c.roles[me]), "score details reveal the player's own role")
	panel.select_faction(rival)
	_t.that(panel._popup_body.text.contains("君主" if rival == 0 else "身份未明"), "living opponents retain private roles")
	_t.that(panel._faction_popup.position.x >= _main._court_notice_rect().position.x, "score details replace roster beside the arena")
	_t.that(panel._faction_popup.get_rect().end.x <= _main._view_size.x, "score details fit the right column")
	_t.that(not hud.gatehouses[0].is_visible_in_tree() and hud.gatehouses[0].mouse_filter == Control.MOUSE_FILTER_IGNORE, "roof yields to the faction popup")
	_t.that(not hud.markers[0].visible and hud.markers[0].mouse_filter == Control.MOUSE_FILTER_IGNORE, "gate cannot cover or receive a popup click")
	panel.close_faction_popup()
	hud._process(0)
	_t.that(hud.markers[0].visible and front.visible, "dismissal restores gate shortcuts")
	front.factions[rival].pressed.emit()
	hud._process(0)
	_t.that(panel.field_orders.card.visible and panel.field_orders.focus_id == rival and not front.visible, "inspect from roster")
	_t.eq(c.targets[me], -1, "inspecting is not a focus order")
	panel.field_orders.close()
	hud._process(0)
	front.gates[1].pressed.emit()
	hud._process(0)
	_t.eq(c.pending, Court.FIRST_GATE + 1, "right column queues the requested gate")
	_t.eq(c.targets[me], -1, "queued order stays private")
	hud.markers[1].pressed.emit()
	_t.eq(c.pending, Court.NONE, "cancel from battlefield")
	front.gates[1].pressed.emit()
	_main.runtime.fire_system.add(me, 4)
	for step in 60:
		await physics_frame
		if c.pending == Court.NONE:
			break
	hud._process(0)
	_t.that(hud.gatehouses[0].disabled, "roof shares gate command cooldown")
	_t.that(front.gates[0].disabled and hud.markers[0].disabled, "both gate shortcuts share cooldown")
	front.gates[0].pressed.emit()
	_t.eq(c.targets[me], Court.FIRST_GATE + 1, "cooldown cannot be bypassed")
	panel.joint_banner.victory({"joint": false})
	hud._process(0)
	_t.that(not front.gates[0].visible and front.visible, "joint receipt replaces only gate controls")
	panel.joint_banner.receipt.clear()
	hud._process(0)
	_t.that(front.gates[0].visible, "gate controls return after receipt")


func _check_feedback(hud, own, me: int) -> void:
	var rt = _main.runtime
	var audio = _main.audio_manager
	var br = hud.briefing
	var then: Rect2 = br.get_rect()
	hud.clues.button_pressed = true
	hud._process(0)
	_t.that(hud.book.visible and br.visible and not then.intersects(hud.book.get_rect()), "notebook leaves the identity column in place")
	_t.that(hud.book.ledger.visible and hud.book.facts[1][0].text == "未明", "living opponents stay hidden")
	_t.that(hud.shade.visible and hud.shade.size == _main._view_size and hud.shade.mouse_filter == Control.MOUSE_FILTER_STOP, "notebook shields the battlefield")
	hud.book.tabs[1].pressed.emit()
	hud._process(0)
	_t.that(hud.book.guide.visible and hud.book.mission.text.contains(hud.c.roles[me]), "role-specific tutorial")
	_t.that(hud.book.courier.is_visible_in_tree() and "阿啾" in hud.book.live_tip.text, "courier advises inside the guide")
	_t.that(hud.book.lesson.size() == 3 and hud.book.guide.get_theme_constant("separation") >= 16, "guide keeps three spaced steps")
	_t.that(hud.shade.get_rect().encloses(hud.book.get_rect()), "guide contained on screen")
	_t.that(not hud.markers[0].visible, "gate command cannot intercept the notebook")
	hud.book.tabs[0].pressed.emit()
	_t.that(not hud.book.courier.is_visible_in_tree(), "courier stays off the intel page")
	hud._process(0)
	hud.book.factions[1].pressed.emit()
	_t.that(not hud.book.visible and _panel().field_orders.focus_id == 1, "clue row opens the same gun")
	_t.that(not hud.shade.visible and hud.letters[0].get_parent() == hud, "inspection restores normal letter input")
	_panel().field_orders.close()
	hud._process(0)
	hud.clues.button_pressed = false
	_panel().field_orders.inspect_gun(0)
	hud._process(0)
	_t.that(_panel().field_orders.card.visible and br.visible and br.get_rect() == then, "inspecting a rival preserves role and mission")
	_panel().field_orders.close()
	audio.set_enabled(true)
	audio.apply_volumes(1, 1, 0)
	var before: int = audio.play_counts().peg
	rt.chambers[1].peg_contact.emit(1, Vector2.ZERO)
	_t.eq(audio.play_counts().peg, before, "remote peg stays silent")
	own.peg_contact.emit(me, Vector2.ZERO)
	_t.eq(audio.play_counts().peg, before + 1, "local peg plays")
	audio._last_play_ms.peg = Time.get_ticks_msec() - 200
	own.peg_contact.emit(me, Vector2.ZERO)
	_t.eq(audio._peg_step, 1, "successive taps step up")
	own.peg_contact.emit(me, Vector2.ZERO)
	_t.eq(audio.play_counts().peg, before + 2, "dense contacts coalesce")
	audio.apply_volumes(1, 0, 0)
	audio._last_play_ms.peg = -1000
	own.peg_contact.emit(me, Vector2.ZERO)
	_t.eq(audio.play_counts().peg, before + 2, "muted contacts do not start a voice")
	audio.apply_volumes(1, 1, 0)
	own._on_left_gate(own.balls[0])
	_t.that(br._receipt.contains("×") and br._receipt.ends_with(str(own.pending_count)), "multiplier reports the actual result")
	var shot: int = br._shot_at
	var loads: int = audio.play_counts().load
	var fs = rt.fire_system
	fs.add(me, fs.inventory_cap() - fs.inventory[me] - 1)
	var pending: int = own.pending_count
	own._on_right_gate(own.balls[0])
	_t.eq(br._deposited, 1, "only accepted fire appears in the receipt")
	_t.eq(own.pending_count, pending - 1, "overflow remains in the chamber")
	_t.eq(audio.play_counts().load, loads + 1, "one load sound")
	_t.eq(br._shot_at, shot, "deposit while holding never implies a shot")
	own.submit_cd_left = 0
	audio._last_play_ms.load = -1000
	br._receipt_until = -1
	own._on_right_gate(own.balls[0])
	_t.eq(br._receipt_until, -1, "full inventory cannot produce a new receipt")
	_t.eq(audio.play_counts().load, loads + 1, "rejected load stays silent")
	_t.eq(audio.play_counts().cannon, 0, "no phantom gun sound")
	audio.set_enabled(false)


func _envoys() -> void:
	var ok := await _boot(MapRules.ROYAL_COURT, "command", 2)
	_t.that(ok, "court diplomacy starts")
	if not ok:
		return
	var rt = _main.runtime
	var c = rt.contest
	var f = _panel().field_orders
	var tick: int = _main.match_tick
	var old: Dictionary = c.save()
	old.erase("envoys")
	_t.that(Court.valid_court(old, tick, 2), "legacy court remains loadable")
	var legacy := Court.new(rt.formal_config, old)
	_t.that(legacy.diplomacy.pact.is_empty(), "legacy has no letter")
	legacy.free()
	var hud = _panel().get_node("Objective")
	f.inspect_gun(1)
	hud._process(0)
	_t.that(not hud.clues.visible and f.denounce.visible, "clue button cannot intercept a left-side declaration")
	f.inspect_gun(0)
	_t.that(f.protect.visible and f.denounce.visible and f.whisper.visible, "king card offers all actions")
	f.protect.pressed.emit()
	hud._process(0)
	_t.that(hud.clues.visible, "clue button returns after declaration")
	_t.eq(c.diplomacy.words[2].target, Court.Envoys.PROTECT, "public oath")
	_t.that(not c.declare(_main, 4), "no immediate rewrite")
	_t.eq(c.targets[2], -1, "speech leaves aim untouched")
	_t.that(not c.invite(_main, 2, 3) and not c.invite(_main, 3, 3), "three distinct parties")
	var before: Dictionary = rt.battlefield.owner_counts.duplicate()
	var words: Array = c.diplomacy.words.duplicate(true)
	var outsider: int = c._choose(rt, 5, tick)
	_t.that(c.invite(_main, 3, 4), "send")
	_t.that(not c.invite(_main, 1, 5), "single letter")
	_t.eq(c.diplomacy.words, words, "no public announcement of private terms")
	_t.eq(c._choose(rt, 5, tick), outsider, "outsider cannot react")
	for viewer in 7:
		var seen: Dictionary = c.diplomacy.letter(viewer, 2, tick)
		_t.eq(not seen.is_empty(), viewer in [2, 3], "only correspondents read private terms")
	_t.eq(c._choose(rt, 3, tick), 4, "partner chooses common target")
	_t.that(not rt.diplomacy.are_allies(2, 3) and before == rt.battlefield.owner_counts, "no treaty or land transfer")
	_t.that(c.diplomacy.letter(2, 2, tick + Court.Envoys.TERM).is_empty(), "expiry at exact tick")
	var bad: Dictionary = c.save()
	bad.envoys.pact.partner = 2
	_t.that(not Court.valid_court(bad, tick, 2), "reject self pact")
	bad = c.save()
	bad.envoys.words[0].at = tick + 5
	_t.that(not Court.valid_court(bad, tick, 2), "reject future oath")
	await _roundtrip()
	rt = _main.runtime
	c = rt.contest
	_t.eq(c.diplomacy.pact.foe, 4, "private target restored")
	_t.eq(c.diplomacy.words[2].target, Court.Envoys.PROTECT, "oath restored")
	var now: int = _main.match_tick
	rt.turrets[0].receive_projectile_hit(2, 1, now)
	_t.eq(c.diplomacy.words[2].proof, 0, "stray shot not treated as deliberate")
	c._commit(4, 0, now)
	_t.that(c.command(_main, 4), "attack a known assailant")
	rt.turrets[4].receive_projectile_hit(2, 1, now)
	_t.eq(c.diplomacy.words[2].trust, 0, "pending order earns no credit for a stray hit")
	rt.fire_system.add(2, 3)
	for step in 60:
		await physics_frame
		if c.pending == Court.NONE:
			break
	now = _main.match_tick
	_t.eq(c.targets[2], 4, "fired at declared target")
	for i in 2:
		rt.turrets[4].receive_projectile_hit(2, 1, now)
	_t.eq(c.diplomacy.words[2].trust, 1, "one public credit per promise")
	_t.eq(c.diplomacy.private_trust[3], 1, "partner remembers help")
	_t.eq(c.diplomacy.private_trust[5], 0, "third party has no private credit")
	c._commit(2, 0, now)
	rt.turrets[0].receive_projectile_hit(2, 1, now)
	_t.eq(c.diplomacy.words[2].proof, -1, "deliberate reversal")
	_t.eq(c.diplomacy.words[2].trust, -1, "broken oath outweighs earlier credit")
	c._commit(2, 3, now)
	rt.turrets[3].receive_projectile_hit(2, 1, now)
	_t.eq(c.diplomacy.pact.status, Court.Envoys.BROKEN, "partner hit breaks secret deal")
	_t.eq(c.diplomacy.private_trust[3], -1, "betrayal remembered")
	var later: int = now + Court.Envoys.TERM
	c.diplomacy.offer(c, 2, 3, 4, later)
	_t.eq(c.diplomacy.pact.status, Court.Envoys.DECLINED, "distrust changes reply")
	_t.that(c.diplomacy.announce(2, 6, later), "new declaration after expiry")
	_t.eq(c.diplomacy.suggested(c, rt, 0, later), -1, "discredited accusation ignored")
	c._commit(2, 6, later)
	c.diplomacy.hit(c, 2, 2, 6, later)
	_t.eq(c.diplomacy.words[2].proof, 1, "punitive strike verified")
	c.diplomacy.words[2].trust = 1
	_t.eq(c.diplomacy.suggested(c, rt, 0, later), 6, "trusted call changes AI target")
	_t.eq(c.diplomacy.suggested(c, rt, 0, later + Court.RESET), -1, "independent turn")
	for gun in [1, 3]:
		c._commit(gun, 6, later)
	_t.eq(c.diplomacy.suggested(c, rt, 0, later), -1, "no fourth follower")
	c._commit(3, 2, later)
	c.diplomacy.offer(c, 2, 3, 6, later)
	_t.eq(c.diplomacy.pact.status, Court.Envoys.DECLINED, "partner will not agree during an attack on sender")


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


func _check_console(hud, study: bool) -> void:
	var panel = _panel()
	var rt = _main.runtime
	_t.eq(_main.board_chassis._layout.has("court_frame"), study, "coast follows court view")
	for i in 3:
		var roof: Button = hud.gatehouses[i]
		_t.eq(roof.visible, study, "gatehouse follows F7")
		if study:
			var field: Battlefield = rt.battlefield
			var xf := field.get_global_transform_with_canvas()
			var p := xf * (Rect2(MapRules.COURT_GATES[i]).get_center() * field.cell_size)
			var width := field.cell_size * xf.x.length()
			var box := roof.get_global_rect()
			_t.that(absf(box.get_center().x - p.x) < 0.5, "roof stays aligned to gate")
			_t.that(box.end.y <= p.y - 3 * width / sqrt(2.0) + 0.1, "roof never covers capture cells")
			for corner in hud.CourtArt.CORNERS:
				var tower: Rect2 = hud.CourtArt.tower_bounds(xf * (corner * field.cell_size), width)
				_t.that(not hud.markers[i].get_global_rect().intersects(tower), "gate name avoids corner tower")
	_t.eq(hud.briefing.visible, study, "role briefing uses the trial skin")
	_t.eq(hud.brief.visible, not study, "one role readout only")
	_t.eq(hud.clues.icon != null, study, "clue icon follows comparison")
	_t.eq(panel._direction_buttons[0].icon != null, study, "direction icons follow comparison")
	_t.eq(panel._quick_direction_buttons[2].icon != null, study, "quick bar follows comparison")
	_t.eq(panel._court_dock.visible, study, "court resources follow F7")
	_t.eq(panel._quick_resources.visible, not study, "one inventory at a time")
	_t.eq(panel._quick_event_label.visible, not study, "one message at a time")
	if study:
		for i in panel._court_dock.KEYS.size():
			var key: String = panel._court_dock.KEYS[i]
			_t.eq(panel._court_dock._counts[i].text, panel._resource_labels[key].text, "quick inventory mirrors " + key)
	_t.eq(is_instance_valid(panel._court_preview) and panel._court_preview.visible, study, "battery preview follows comparison")
	if study:
		_t.eq(hud.briefing._state[0], rt.contest.roles[rt.human_faction], "private emblem is the player's own role")
		_t.eq(hud.briefing.mouse_filter, Control.MOUSE_FILTER_IGNORE, "readout never intercepts commands")
	for chamber in rt.chambers.values():
		_t.eq(chamber.court_font != null, study, "cabinet font restored on switching")
	var gun = rt.turrets[rt.human_faction]
	_t.eq(gun.presentation_snapshot().court, study, "console and board share one gun snapshot")


func _compare_art() -> void:
	var rt = _main.runtime
	var field: Battlefield = rt.battlefield
	var hud = _panel().get_node("Objective")
	var initial := field.court_art_enabled()
	var before: Dictionary = rt.contest.save().duplicate(true)
	var cells := field.owners.duplicate(true)
	var hp: Array = field.fortress.export_wall_health()
	var image := field.cell_image.get_data()
	hud._process(0)
	var gate_ticks: Array = hud._taken_at.duplicate()
	_t.eq(hud._capture_pulse(2), 0.0, "neutral gate remains quiet")
	var effects: bool = _main.battle_fx_enabled and not Battlefield.ArtStyleScript.low_effect()
	_t.eq(hud._capture_pulse(0) > 0.0, effects, "ownership cues respect battle effects")
	_t.that(hud._taken_at[0] >= 0, "freshly held gate records the capture")
	var detail := not Battlefield.ArtStyleScript.low_effect()
	var key := InputEventKey.new()
	key.keycode = KEY_F7
	key.pressed = true
	hud._unhandled_key_input(key)
	hud._process(0)
	_check_console(hud, not initial)
	_t.eq(field.court_art_enabled(), not initial, "F7 compares court art")
	field._sync_court_ground()
	_t.eq(field.material != null, detail and not initial, "only the full court study shades territory")
	_t.that(field.cell_image.get_data() != image, "palette changes with the pieces")
	key.echo = true
	hud._unhandled_key_input(key)
	_t.eq(field.court_art_enabled(), not initial, "ignore key repeat")
	key.echo = false
	hud._unhandled_key_input(key)
	hud._process(0)
	_check_console(hud, initial)
	_t.eq(field.court_art_enabled(), initial, "second press restores presentation")
	field._sync_court_ground()
	_t.eq(field.material != null, detail and initial, "F7 restores ground lighting")
	if detail and initial and field.material != null:
		_t.eq(field.material.get_shader_parameter("landscape"), field.HIGHLAND, "court restores terrain after F7")
		_t.eq(field.material.get_shader_parameter("masonry"), hud.CourtArt.CITADEL, "plaza uses citadel atlas")
	_t.eq(field.texture_filter, CanvasItem.TEXTURE_FILTER_NEAREST, "ownership stays cell accurate")
	_t.eq(field._court_plate != null and field._court_plate.visible, not detail and initial, "only reduced court uses static terrain")
	if not detail and initial and field._court_plate != null:
		var uv: PackedVector2Array = field._court_plate.uv
		_t.eq(uv.size(), 6, "hexagon terrain uses explicit UV coordinates")
		if uv.size() == 6:
			_t.that(uv[0].distance_to(uv[3]) > field.HIGHLAND.get_width() * 0.95, "polygon UV spans source pixels")
	for region in [hud.CourtArt.GUN, hud.CourtArt.GATE, hud.CourtArt.TOWER, hud.CourtArt.BASE]:
		_t.that(Rect2(Vector2.ZERO, hud.CourtArt.CITADEL.get_size()).encloses(region), "citadel region inside texture")
	_t.eq(hud._taken_at, gate_ticks, "comparison cannot replay capture cues")
	hud._taken_at[0] = _main.match_tick - MatchClock.TICKS_PER_SECOND
	_t.eq(hud._capture_pulse(0), 0.0, "cue expires after the capture")
	hud._taken_at[0] = gate_ticks[0]
	_t.that(field.cell_image.get_data() == image, "same pixels after switching back")
	_t.that(field.owners == cells and field.fortress.export_wall_health() == hp, "cells and walls unchanged")
	_t.that(rt.contest.save() == before, "orders, clues and secret roles unchanged")
	var other := Battlefield.new()
	other.court_study = true
	other.map_id = MapRules.THRONE
	_t.that(not other.court_art_enabled(), "shared fortress layout does not opt in throne")
	other._sync_court_ground()
	_t.that(other.material == null, "throne uses its own unshaded terrain")
	other.free()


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
	_t.that(c.command(_main, 0) and c.sieges[me] == 0, "pending attack is not public siege evidence")
	_t.that(c.command(_main, 7) and c.pending == 7, "retarget to gate")
	for step in 4:
		await physics_frame
	_t.eq(c.owners.count(heir), 2, "holds two")
	var hud = _panel().get_node("Objective")
	hud._process(0)
	_t.that(hud.gate_alert.visible, "dual control warning")
	var notice: String = hud.gate_alert.text
	if heir != me:
		c.roles[heir] = Court.GUARD
		hud._process(0)
		_t.eq(hud.gate_alert.text, notice, "identical warning for a bluff")
		c.roles[heir] = Court.CLAIMANT
	field.claim_cell(MapRules.COURT_GATES[0].position, 0)
	c.measure(field, rt.turret_roster.live_factions())
	hud._process(0)
	_t.that(not hud.gate_alert.visible, "losing one gate clears warning")
	field.claim_cell(MapRules.COURT_GATES[0].position, heir)
	c.measure(field, rt.turret_roster.live_factions())
	_compare_art()
	var bad: Dictionary = c.save()
	bad.pending = me
	_t.that(not Court.valid_court(bad, _main.match_tick, me), "reject queued self attack")
	bad = c.save()
	bad.times[me] = _main.match_tick + 1
	_t.that(not Court.valid_court(bad, _main.match_tick, me), "future command rejected")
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
		_t.that(c.pending == 7 and c.targets[me] == -1, "pending gate restored privately")
		_t.eq(c.owners.count(heir), 2, "ownership derived from field")
		var state: Dictionary = rt.development.export_state()
		state.material_balances[0] = 50
		state.modes[0] = int(DevelopmentState.Mode.CONSTRUCTION)
		rt.development.import_state(state)
		_main._apply_development_derived(0)
		var cell: Vector2i = _main._find_default_construction_cell(0)
		_t.that(_main._try_build_auxiliary(0, cell, int(rt.ai_state.controller_kind[0])), "king builds auxiliary")
		rt.turrets[0].receive_projectile_hit(heir, 999, _main.match_tick)
		_t.that(not rt.turrets[0].is_destroyed and rt.turret_roster.entity(1).is_destroyed, "auxiliary takes over but cannot save the keep")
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
	if rt.battlefield.court_art_enabled():
		_t.that(_main._hud_ref("opening_banner").has_node("CourtLetter"), "courier returns for the verdict")
	var summary := preload("res://scripts/WarReviewSummary.gd").build(rt.war_review.records)
	_t.eq(summary.end.winners.size(), 1 if solo else 3, "team verdict in review")
	_t.that((heir if solo else 0) in summary.end.winners, "correct winner")
	_t.that(summary.end.teams.contains("禁卫"), "reveal")
	if solo:
		_t.that(summary.end.fallen and summary.end.sub_text.contains(GameConfig.faction_name(heir) + "最后一击"), "last projectile is credited even with auxiliary")
		_t.that(_main.open_war_review(), "terminal review opens")
		var replay = _main._war_review_page.find_child("Rematch", true, false)
		_t.that(is_instance_valid(replay), "rematch available after verdict")
		_main.close_war_review()
