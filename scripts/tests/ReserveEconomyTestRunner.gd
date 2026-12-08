extends SceneTree

# G4-B1: reserve gate transaction, paid items and reserve-state persistence.
# Integration level: real Main/Battlefield/ControlChamber/ReserveEconomy.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const Fixtures = preload("res://scripts/tests/TestFixtures.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[ReserveEconomyTest] reserve gate, purchases and persistence")
	_test_account(t)
	await _test_gate_transaction(t)
	await _test_purchases(t)
	await _test_locked_purchase_save(t)
	await _test_multiplier_model(t)
	await _test_save_roundtrip(t)
	await _test_negative_blast_state(t)
	_test_rejections(t)
	if _main != null and is_instance_valid(_main):
		_main.queue_free()
		await process_frame
	t.report("ReserveEconomyTest")
	quit(0 if t.failures.is_empty() else 1)


func _make_main() -> Node2D:
	GameConfig.reset_runtime_defaults()
	var main: Node2D = MainScene.new()
	main.name = "ReserveEconomy_Main"
	main.selected_grid_size = 40
	main.selected_palette_name = "经典"
	main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 5
	main.selected_save_slot = 7
	main.match_seed = 20001
	return main


func _flush(frames: int = 3) -> void:
	for i in range(frames):
		await process_frame


func _flush_physics(frames: int = 3) -> void:
	for i in range(frames):
		await physics_frame


func _start(t: TestAssert, preset: int = ReserveEconomy.PricePreset.STANDARD,
		income_model: int = ReserveEconomy.IncomeModel.PENDING_DIVERT) -> bool:
	_main = _make_main()
	get_root().add_child(_main)
	await _flush()
	var ok: bool = _main.start_reserve_lab(40, preset, income_model)
	t.that(ok, "G4B reserve lab starts")
	await _flush(1)
	return ok


func _restart(t: TestAssert, preset: int = ReserveEconomy.PricePreset.STANDARD,
		income_model: int = ReserveEconomy.IncomeModel.PENDING_DIVERT) -> bool:
	if _main != null and is_instance_valid(_main):
		Fixtures.cleanup_node(_main)
		_main = null
	return await _start(t, preset, income_model)


func _test_account(t: TestAssert) -> void:
	var economy := ReserveEconomy.new(123)
	var plan: Dictionary = economy.plan_divert(200, 0)
	t.eq(int(plan.get("diverted", -1)), 50, "G4B 200 pending diverts 50 at 25%")
	t.eq(int(plan.get("queued", -1)), 150, "G4B remainder is 150")
	economy.commit_divert(0, 400)
	plan = economy.plan_divert(200, 0)
	t.eq(int(plan.get("diverted", -1)), 0, "G4B full reserve diverts nothing")
	t.eq(int(plan.get("queued", -1)), 200, "G4B full reserve fires everything")
	economy.import_state({"preset": 0, "balances": [380, 0, 0, 0], "blast_state": "42"})
	plan = economy.plan_divert(200, 0)
	t.eq(int(plan.get("diverted", -1)), 20, "G4B capacity caps the diversion at 20")
	t.eq(int(plan.get("queued", -1)), 180, "G4B capacity leaves 180 to fire")
	t.eq(int(economy.export_state().get("blast_state", "")), 42, "G4B blast state roundtrips as a number")
	t.eq(int(economy.plan_divert(3, 0).get("diverted", -1)), 0, "G4B fewer than four points diverts nothing")

	# Signed 64-bit blast state: negatives are legal, malformed/overflow are not.
	var negative_state: String = "-1234567890123456789"
	t.that(economy.import_state({"preset": 0, "balances": [1, 2, 3, 4], "blast_state": negative_state}), "G4B negative blast state imports")
	t.eq(str(economy.export_state().get("blast_state", "")), negative_state, "G4B negative blast state roundtrips")
	var saved_state: Dictionary = economy.export_state()
	t.that(not economy.import_state({"preset": 0, "balances": [9, 9, 9, 9], "blast_state": "9223372036854775808"}), "G4B positive overflow is rejected")
	t.that(not economy.import_state({"preset": 0, "balances": [9, 9, 9, 9], "blast_state": "-9223372036854775809"}), "G4B negative overflow is rejected")
	t.that(not economy.import_state({"preset": 0, "balances": [9, 9, 9, 9], "blast_state": "+1"}), "G4B plus sign is rejected")
	t.that(not economy.import_state({"preset": 0, "balances": [9, 9, 9, 9], "blast_state": " 1"}), "G4B whitespace is rejected")
	t.that(not economy.import_state({"preset": 0, "balances": [9, 9, 9, 9], "blast_state": "1.0"}), "G4B float text is rejected")
	t.that(not economy.import_state({"preset": 0, "balances": [9, 9, 9, 9], "blast_state": 123}), "G4B numeric JSON blast state is rejected")
	t.that(not economy.import_state({"preset": 0, "balances": [9, 9, 9, 9], "blast_state": 1.5}), "G4B float JSON blast state is rejected")
	t.eq(economy.export_state(), saved_state, "G4B failed imports keep the previous state")
	t.that(economy.import_state({"preset": 0, "balances": [0, 0, 0, 0], "blast_state": "9223372036854775807"}), "G4B int64 max imports")
	t.eq(str(economy.export_state().get("blast_state", "")), "9223372036854775807", "G4B int64 max roundtrips")
	t.that(economy.import_state({"preset": 0, "balances": [0, 0, 0, 0], "blast_state": "-9223372036854775808"}), "G4B int64 min imports")
	t.eq(str(economy.export_state().get("blast_state", "")), "-9223372036854775808", "G4B int64 min roundtrips")


func _test_gate_transaction(t: TestAssert) -> void:
	await _start(t)
	var economy = _main.runtime.reserve_economy
	t.that(economy != null, "G4B economy instance exists")
	t.eq(_main.runtime.reserve_gates, [false, false, false, false], "G4B gates start closed")
	t.that(_main.game_layer.get_node_or_null("ReserveLabPanel") != null, "G4B debug panel exists")
	var chamber: ControlChamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	t.that(chamber.reserve_release.is_valid(), "G4B chamber has a reserve release callback")

	economy.import_state({"preset": 0, "balances": [380, 0, 0, 0], "blast_state": "7"})
	chamber.pending_count = 200
	chamber.chamber_state.pending_count = 200
	var before_owner: Dictionary = _main.runtime.battlefield.owner_counts.duplicate()
	var turret: Turret = _main.runtime.turrets[GameConfig.Faction.BLUE]
	var result = chamber.reserve_release.call(200)
	t.that(result is Dictionary and bool((result as Dictionary).get("ok", false)), "G4B reserve transaction accepts 200")
	t.eq(int((result as Dictionary).get("diverted", -1)), 20, "G4B transaction diverts 20")
	t.eq(int((result as Dictionary).get("queued", -1)), 180, "G4B transaction queues 180")
	t.eq(economy.balance(0), 400, "G4B balance reaches the cap")
	t.eq(int(turret.burst_remaining), 180, "G4B queued fire reaches the turret")
	t.eq(chamber.pending_count, 1, "G4B next-round base is one, not leftover fire")
	t.that(chamber.is_locked, "G4B reserve release locks the chamber")
	t.that(_main.runtime.battlefield.owner_counts == before_owner, "G4B reserve transaction does not touch territory")
	var conserved: int = int((result as Dictionary).get("diverted", 0)) + int((result as Dictionary).get("queued", 0))
	t.eq(conserved, 200, "G4B P = D + Q")

	# Full reserve still fires everything.
	await _restart(t)
	economy = _main.runtime.reserve_economy
	chamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	economy.import_state({"preset": 0, "balances": [400, 0, 0, 0], "blast_state": "7"})
	chamber.pending_count = 200
	result = chamber.reserve_release.call(200)
	t.that(bool((result as Dictionary).get("ok", false)), "G4B full reserve accepts the release")
	t.eq(int((result as Dictionary).get("diverted", -1)), 0, "G4B full reserve diverts nothing")
	t.eq(int((result as Dictionary).get("queued", -1)), 200, "G4B full reserve queues all 200")

	# Locked, jammed and dead-faction transactions are refused without mutation.
	chamber.set_locked(true)
	var balance_before: int = economy.balance(0)
	result = chamber.reserve_release.call(100)
	t.that(not bool((result as Dictionary).get("ok", true)), "G4B locked chamber refuses the transaction")
	t.eq(economy.balance(0), balance_before, "G4B refused transaction leaves the balance")
	chamber.set_locked(false)
	chamber.apply_jammed(1.0)
	result = chamber.reserve_release.call(100)
	t.that(not bool((result as Dictionary).get("ok", true)), "G4B jammed chamber refuses the transaction")
	chamber.chamber_state.jammed_time_left = 0.0
	chamber.jammed_time_left = 0.0
	var primary: Turret = _main.runtime.turrets[GameConfig.Faction.BLUE]
	primary.take_damage(primary.health)
	result = chamber.reserve_release.call(100)
	t.that(not bool((result as Dictionary).get("ok", true)), "G4B dead faction refuses the transaction")

	# A turret that already owns a burst must reject the queued remainder. The
	# contract check is the real acceptance, not just the route's return value.
	await _restart(t)
	economy = _main.runtime.reserve_economy
	chamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	economy.import_state({"preset": 0, "balances": [100, 0, 0, 0], "blast_state": "7"})
	chamber.pending_count = 100
	chamber.chamber_state.pending_count = 100
	var busy_turret: Turret = _main.runtime.turrets[GameConfig.Faction.BLUE]
	t.that(busy_turret.fire_burst(10), "G4B busy-target fixture queues a first burst")
	# The real busy contract is "turret busy, chamber free": silence the lock
	# shadow so the transaction reaches the acceptance check.
	chamber.is_locked = false
	chamber.chamber_state.is_locked = false
	chamber.locked_remaining = 0
	chamber.chamber_state.locked_remaining = 0
	chamber.pending_count = 100
	chamber.chamber_state.pending_count = 100
	result = chamber.reserve_release.call(100)
	t.that(not bool((result as Dictionary).get("ok", true)), "G4B busy target refuses the reserve transaction")
	t.eq(economy.balance(0), 100, "G4B busy-target refusal keeps the balance")
	t.eq(chamber.pending_count, 100, "G4B busy-target refusal keeps pending")
	t.eq(int(busy_turret.burst_remaining), 10, "G4B busy-target refusal does not touch the active burst")
	t.that(not chamber.is_locked, "G4B busy-target refusal does not lock the chamber")


func _test_purchases(t: TestAssert) -> void:
	await _restart(t)
	var economy = _main.runtime.reserve_economy
	var chamber: ControlChamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	var turrets: Dictionary = _main.runtime.turrets.duplicate(true)
	var before_balls: int = chamber.balls.size()

	# Add ball: needs 100, one new ball.
	economy.import_state({"preset": 0, "balances": [100, 0, 0, 0], "blast_state": "9"})
	t.that(_main._buy_add_ball(0), "G4B paid add-ball succeeds at 100")
	t.eq(economy.balance(0), 0, "G4B add-ball deducts 100")
	t.eq(chamber.balls.size(), before_balls + 1, "G4B add-ball creates one control ball")

	economy.import_state({"preset": 0, "balances": [99, 0, 0, 0], "blast_state": "9"})
	t.that(not _main._buy_add_ball(0), "G4B add-ball refuses at 99")
	t.eq(economy.balance(0), 99, "G4B failed add-ball refunds nothing")

	# Full chamber refuses and never converts to pending.
	while chamber.balls.size() < GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
		chamber.add_control_ball()
	var pending_before: int = chamber.pending_count
	economy.import_state({"preset": 0, "balances": [400, 0, 0, 0], "blast_state": "9"})
	t.that(not _main._buy_add_ball(0), "G4B add-ball refuses a full chamber")
	t.eq(economy.balance(0), 400, "G4B full-chamber refusal keeps the balance")
	t.eq(chamber.pending_count, pending_before, "G4B full chamber does not convert the purchase to pending")

	# Locked purchase: balance is spent, a real ball is created, the current
	# burst and pending are untouched, and the ball stays frozen until unlock.
	await _restart(t)
	economy = _main.runtime.reserve_economy
	chamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	economy.import_state({"preset": 0, "balances": [100, 0, 0, 0], "blast_state": "9"})
	chamber.pending_count = 50
	chamber.chamber_state.pending_count = 50
	var locked_balls_before: int = chamber.balls.size()
	chamber.start_locked(50)
	t.that(_main._buy_add_ball(0), "G4B add-ball succeeds while the chamber is locked")
	t.eq(economy.balance(0), 0, "G4B locked add-ball deducts the cost")
	t.eq(chamber.balls.size(), locked_balls_before + 1, "G4B locked add-ball creates one ball")
	t.eq(chamber.pending_count, 50, "G4B locked add-ball does not change pending")
	t.eq(chamber.locked_remaining, 50, "G4B locked add-ball does not extend the running burst")
	var purchased_ball = chamber.balls[chamber.balls.size() - 1]
	var frozen_position: Vector2 = purchased_ball.position
	await _flush_physics(4)
	t.eq(purchased_ball.position, frozen_position, "G4B purchased ball stays frozen while locked")
	chamber.set_locked(false)
	var unlocked_position: Vector2 = purchased_ball.position
	await _flush_physics(6)
	t.that(purchased_ball.position.distance_to(unlocked_position) > 0.5, "G4B purchased ball moves after unlock")
	t.eq(chamber.pending_count, 1, "G4B unlock restarts from the base pending, not the purchase")

	# Jam refuses the purchase and does not touch the balance.
	await _restart(t)
	economy = _main.runtime.reserve_economy
	chamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	economy.import_state({"preset": 0, "balances": [100, 0, 0, 0], "blast_state": "9"})
	chamber.apply_jammed(1.0)
	t.that(not _main._buy_add_ball(0), "G4B jammed chamber refuses the add-ball purchase")
	t.eq(economy.balance(0), 100, "G4B jammed refusal keeps the balance")
	chamber.chamber_state.jammed_time_left = 0.0
	chamber.jammed_time_left = 0.0

	# HALF_PRICE preset: 50 / 100.
	await _restart(t, ReserveEconomy.PricePreset.HALF_PRICE)
	economy = _main.runtime.reserve_economy
	chamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	t.eq(economy.add_ball_cost(), 50, "G4B half-price add-ball costs 50")
	t.eq(economy.lucky_blast_cost(), 100, "G4B half-price lucky blast costs 100")
	economy.import_state({"preset": 1, "balances": [49, 0, 0, 0], "blast_state": "9"})
	t.that(not _main._buy_add_ball(0), "G4B half-price add-ball refuses at 49")
	economy.import_state({"preset": 1, "balances": [50, 0, 0, 0], "blast_state": "9"})
	t.that(_main._buy_add_ball(0), "G4B half-price add-ball succeeds at 50")
	t.eq(economy.balance(0), 0, "G4B half-price add-ball deducts 50")

	# Lucky blast: 200, territory only, no turret damage.
	await _restart(t)
	economy = _main.runtime.reserve_economy
	turrets = _main.runtime.turrets.duplicate(true)
	chamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	var health_before: Dictionary = {}
	for faction_id in turrets:
		health_before[int(faction_id)] = int(turrets[faction_id].health)
	economy.import_state({"preset": 0, "balances": [200, 0, 0, 0], "blast_state": "11"})
	var changed: int = _main._buy_lucky_blast(0)
	t.gt(changed, 0, "G4B lucky blast changes territory")
	t.eq(economy.balance(0), 0, "G4B lucky blast deducts 200")
	var health_after: Dictionary = {}
	for faction_id in turrets:
		health_after[int(faction_id)] = int(turrets[faction_id].health)
	t.eq(health_after, health_before, "G4B lucky blast does not damage turrets")
	t.eq(_main.runtime.battlefield.owner_counts.get(0, 0), 400 + changed, "G4B lucky blast counts only changed cells")

	# Locked chamber may still buy a blast.
	chamber.set_locked(true)
	economy.import_state({"preset": 0, "balances": [200, 0, 0, 0], "blast_state": "13"})
	t.gt(_main._buy_lucky_blast(0), 0, "G4B lucky blast is allowed while the chamber is locked")
	chamber.set_locked(false)

	# No candidates refunds and restores the RNG state.
	for x in range(_main.runtime.battlefield.grid_size):
		for y in range(_main.runtime.battlefield.grid_size):
			_main.runtime.battlefield.owners[x][y] = 0
	_main.runtime.battlefield.rebuild_owner_counts()
	economy.import_state({"preset": 0, "balances": [200, 0, 0, 0], "blast_state": "17"})
	var state_before: String = str(economy.export_state().get("blast_state", ""))
	t.eq(_main._buy_lucky_blast(0), 0, "G4B lucky blast with no candidates fails")
	t.eq(economy.balance(0), 200, "G4B failed blast refunds 200")
	t.eq(str(economy.export_state().get("blast_state", "")), state_before, "G4B failed blast restores the RNG state")


func _test_locked_purchase_save(t: TestAssert) -> void:
	await _restart(t)
	var economy = _main.runtime.reserve_economy
	var chamber: ControlChamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	var turret: Turret = _main.runtime.turrets[GameConfig.Faction.BLUE]
	chamber.pending_count = 40
	chamber.chamber_state.pending_count = 40
	t.that(_main._on_chamber_release_requested(0, 40, chamber), "G4B locked-save fixture starts a real burst")
	t.that(chamber.is_locked, "G4B locked-save fixture locks the chamber")
	economy.import_state({"preset": 0, "balances": [100, 0, 0, 0], "blast_state": "21"})
	t.that(_main._buy_add_ball(0), "G4B locked-save fixture buys a ball while locked")
	var expected_balls: int = chamber.balls.size()
	var expected_burst: int = int(turret.burst_remaining)
	t.eq(economy.balance(0), 0, "G4B locked-save balance is spent")
	t.eq(expected_burst, 40, "G4B locked-save burst is still queued")
	var save_path: String = _main._get_save_path(7)
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "G4B locked purchase saves")
	Fixtures.cleanup_node(_main)
	_main = null
	await _flush()

	var second: Node2D = _make_main()
	second.selected_save_slot = 7
	get_root().add_child(second)
	await _flush()
	second._continue_saved_game()
	var guard: int = 0
	while guard < 600:
		guard += 1
		if second.runtime != null and second.runtime.battlefield != null and not second.is_simulation_frozen() and second.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await _flush(2)
	var restored_chamber: ControlChamber = second.runtime.chambers[GameConfig.Faction.BLUE]
	var restored_turret: Turret = second.runtime.turrets[GameConfig.Faction.BLUE]
	t.eq(second.runtime.reserve_economy.balance(0), 0, "G4B locked purchase balance survives restore")
	t.eq(restored_chamber.balls.size(), expected_balls, "G4B locked purchase ball survives restore")
	t.that(restored_chamber.is_locked, "G4B locked state survives restore")
	t.gt(int(restored_turret.burst_remaining), 0, "G4B running burst survives restore")
	t.that(int(restored_turret.burst_remaining) <= expected_burst, "G4B restored burst did not grow")
	var unlock_guard: int = 0
	while unlock_guard < 2400 and restored_chamber.is_locked:
		unlock_guard += 1
		await physics_frame
	t.that(not restored_chamber.is_locked, "G4B restored chamber unlocks when the burst ends")
	var restored_ball = restored_chamber.balls[restored_chamber.balls.size() - 1]
	var start_position: Vector2 = restored_ball.position
	await _flush_physics(6)
	t.that(restored_ball.position.distance_to(start_position) > 0.5, "G4B restored purchased ball resumes moving")
	var balance_before: int = second.runtime.reserve_economy.balance(0)
	restored_chamber.pending_count = 40
	restored_chamber.chamber_state.pending_count = 40
	var next_result = restored_chamber.reserve_release.call(40)
	t.that(next_result is Dictionary and bool((next_result as Dictionary).get("ok", false)), "G4B restored chamber converts again")
	t.eq(second.runtime.reserve_economy.balance(0), balance_before + 10, "G4B restored production credits the reserve")
	Fixtures.cleanup_node(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_negative_blast_state(t: TestAssert) -> void:
	await _restart(t)
	var economy = _main.runtime.reserve_economy
	economy.import_state({"preset": 0, "balances": [400, 0, 0, 0], "blast_state": "1"})
	var state_text: String = "1"
	for _index in range(40):
		economy._balances[0] = 400
		if _main._buy_lucky_blast(0) <= 0:
			break
		state_text = str(economy.export_state().get("blast_state", ""))
		if int(state_text) < 0:
			break
	t.that(int(state_text) < 0, "G4B an actual blast draw reaches a negative RNG state")
	t.that(economy.import_state({"preset": 0, "balances": [200, 0, 0, 0], "blast_state": state_text}), "G4B save fixture uses the negative state")

	var save_path: String = _main._get_save_path(7)
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "G4B negative-state save succeeds")
	var field = _main.runtime.battlefield
	var changed_a: int = _main._buy_lucky_blast(0)
	var state_a: String = str(economy.export_state().get("blast_state", ""))
	var owners_a: Array = field.owners.duplicate(true)
	t.gt(changed_a, 0, "G4B negative-state continuation draws a blast")
	Fixtures.cleanup_node(_main)
	_main = null
	await _flush()

	var second: Node2D = _make_main()
	second.selected_save_slot = 7
	get_root().add_child(second)
	await _flush()
	second._continue_saved_game()
	var guard: int = 0
	while guard < 600:
		guard += 1
		if second.runtime != null and second.runtime.battlefield != null and not second.is_simulation_frozen() and second.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await _flush(2)
	var restored_economy = second.runtime.reserve_economy
	t.eq(restored_economy.balance(0), 200, "G4B negative-state balance survives restore")
	t.eq(str(restored_economy.export_state().get("blast_state", "")), state_text, "G4B negative blast state survives restore")
	var changed_b: int = second._buy_lucky_blast(0)
	var state_b: String = str(restored_economy.export_state().get("blast_state", ""))
	var owners_b: Array = second.runtime.battlefield.owners.duplicate(true)
	t.eq(changed_b, changed_a, "G4B restored negative state claims the same cell count")
	t.eq(state_b, state_a, "G4B restored negative state advances identically")
	t.eq(owners_b, owners_a, "G4B restored negative state claims the same cells")
	Fixtures.cleanup_node(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_multiplier_model(t: TestAssert) -> void:
	await _restart(t, ReserveEconomy.PricePreset.HALF_PRICE, ReserveEconomy.IncomeModel.MULTIPLIER)
	var economy = _main.runtime.reserve_economy
	t.eq(economy.income_model(), int(ReserveEconomy.IncomeModel.MULTIPLIER), "G4B4 multiplier income model starts")
	t.eq(economy.add_ball_cost(), 50, "G4B4 half-price add-ball is 50")
	var chamber: ControlChamber = _main.runtime.chambers[GameConfig.Faction.BLUE]
	var ball = chamber.balls[0]
	var kinds: Array = []
	chamber.gate_hit.connect(func(_faction, kind, _pending, _award, _ball_id): kinds.append(kind))

	# Reserve off: normal multiplier.
	chamber.set_reserve_enabled(false)
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(ball)
	t.eq(chamber.pending_count, 16, "G4B4 reserve off doubles pending")
	t.eq(economy.balance(0), 0, "G4B4 reserve off earns no reserve")
	t.eq(str(kinds.back()), "multiplier", "G4B4 reserve off reports a multiplier hit")

	# Reserve on: fixed reward replaces the multiplier, pending untouched.
	chamber.set_reserve_enabled(true)
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(ball)
	t.eq(chamber.pending_count, 8, "G4B4 reserve hit keeps pending")
	t.eq(economy.balance(0), 10, "G4B4 reserve hit awards 10")
	t.eq(str(kinds.back()), "reserve", "G4B4 reserve hit reports exactly one reserve result")
	t.that(not chamber.is_locked, "G4B4 reserve hit does not lock the chamber")
	t.eq(economy.balance(0), 10, "G4B4 reserve hit does not also apply a multiplier reward")

	# Capacity edge: 390 -> 400, then full falls back to the multiplier.
	economy.import_state({"preset": 1, "income_model": 1, "balances": [390, 0, 0, 0], "blast_state": "1"})
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(ball)
	t.eq(economy.balance(0), 400, "G4B4 reserve fills to capacity")
	t.eq(chamber.pending_count, 8, "G4B4 capacity-filling hit keeps pending")
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(ball)
	t.eq(economy.balance(0), 400, "G4B4 full reserve keeps the balance")
	t.eq(chamber.pending_count, 16, "G4B4 full reserve falls back to the multiplier")
	t.eq(str(kinds.back()), "multiplier_fallback", "G4B4 full reserve reports a fallback")

	# Jam and barrier must not create reserve income.
	economy.import_state({"preset": 1, "income_model": 1, "balances": [0, 0, 0, 0], "blast_state": "1"})
	chamber.apply_jammed(1.0)
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(ball)
	t.eq(economy.balance(0), 0, "G4B4 jammed chamber earns no reserve")
	t.eq(chamber.pending_count, 16, "G4B4 jammed chamber still uses the normal multiplier")
	chamber.chamber_state.jammed_time_left = 0.0
	chamber.jammed_time_left = 0.0
	_main._restore_barrier_active = true
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(ball)
	t.eq(economy.balance(0), 0, "G4B4 restore barrier earns no reserve")
	_main._restore_barrier_active = false

	# New-model save/restore keeps the income model and the left-gate rule.
	economy.import_state({"preset": 1, "income_model": 1, "balances": [120, 0, 0, 0], "blast_state": "5"})
	_main.runtime.reserve_gates[0] = true
	chamber.set_reserve_enabled(true)
	var save_path: String = _main._get_save_path(7)
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "G4B4 multiplier-model save succeeds")
	Fixtures.cleanup_node(_main)
	_main = null
	await _flush()
	var second: Node2D = _make_main()
	second.selected_save_slot = 7
	get_root().add_child(second)
	await _flush()
	second._continue_saved_game()
	var guard: int = 0
	while guard < 600:
		guard += 1
		if second.runtime != null and second.runtime.battlefield != null and not second.is_simulation_frozen() and second.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await _flush(2)
	var restored_economy = second.runtime.reserve_economy
	var restored_chamber: ControlChamber = second.runtime.chambers[GameConfig.Faction.BLUE]
	t.eq(restored_economy.income_model(), int(ReserveEconomy.IncomeModel.MULTIPLIER), "G4B4 income model survives restore")
	t.eq(restored_economy.balance(0), 120, "G4B4 balance survives restore")
	t.that(restored_chamber.reserve_enabled, "G4B4 gate state survives restore")
	t.eq(restored_chamber.reserve_income_mode, int(ReserveEconomy.IncomeModel.MULTIPLIER), "G4B4 chamber model survives restore")
	restored_chamber.pending_count = 8
	restored_chamber.chamber_state.pending_count = 8
	restored_chamber._on_left_gate(restored_chamber.balls[0])
	t.eq(restored_economy.balance(0), 130, "G4B4 restored left gate still earns reserve")
	t.eq(restored_chamber.pending_count, 8, "G4B4 restored reserve hit still keeps pending")
	Fixtures.cleanup_node(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_save_roundtrip(t: TestAssert) -> void:
	await _restart(t)
	var economy = _main.runtime.reserve_economy
	economy.import_state({"preset": 0, "balances": [300, 120, 0, 0], "blast_state": "123456789"})
	_main.runtime.reserve_gates = [true, false, true, false]
	for faction_id in range(4):
		_main.runtime.chambers[faction_id].set_reserve_enabled(bool(_main.runtime.reserve_gates[faction_id]))
	_main._buy_lucky_blast(0)
	var before_state: Dictionary = economy.export_state()
	var save_path: String = _main._get_save_path(7)
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "G4B reserve save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	t.eq(str(payload.get("economy_mode", "")), "reserve", "G4B payload marks reserve mode")
	var block: Dictionary = payload.get("reserve_state", {})
	var block_balances: Array = block.get("balances", [])
	t.eq(int(block.get("preset", -1)), 0, "G4B payload keeps the price preset")
	t.eq(int(block_balances[0]) if block_balances.size() > 0 else -1, economy.balance(0), "G4B payload keeps balances")
	t.eq(block.get("gates", []), [true, false, true, false], "G4B payload keeps gates")
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "G4B payload validates")

	Fixtures.cleanup_node(_main)
	_main = null
	await _flush()
	var second: Node2D = _make_main()
	second.selected_save_slot = 7
	get_root().add_child(second)
	await _flush()
	second._continue_saved_game()
	var guard: int = 0
	while guard < 600:
		guard += 1
		if second.runtime != null and second.runtime.battlefield != null and not second.is_simulation_frozen() and second.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await _flush(2)
	t.that(bool(second.runtime.reserve_lab), "G4B reserve mode is restored")
	t.that(second.runtime.reserve_economy != null, "G4B economy is restored")
	if second.runtime.reserve_economy != null:
		var after_state: Dictionary = second.runtime.reserve_economy.export_state()
		t.eq(int(after_state.get("preset", -1)), int(before_state.get("preset", -2)), "G4B preset survives restore")
		t.eq(after_state.get("balances", []), before_state.get("balances", []), "G4B balances survive restore")
		t.eq(str(after_state.get("blast_state", "")), str(before_state.get("blast_state", "")), "G4B blast RNG state survives restore")
	t.eq(second.runtime.reserve_gates, [true, false, true, false], "G4B gates survive restore")
	for faction_id in range(4):
		var chamber = second.runtime.chambers[faction_id]
		t.eq(bool(chamber.reserve_enabled), bool(second.runtime.reserve_gates[faction_id]), "G4B restored gate reaches the chamber")
	# Restore must not replay a purchase or conversion.
	await _flush(2)
	t.eq(second.runtime.reserve_economy.balance(0), int((before_state.get("balances", [0]) as Array)[0]), "G4B restore does not replay purchases")
	Fixtures.cleanup_node(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_rejections(t: TestAssert) -> void:
	var base: Dictionary = {
		"entity_mode": "classic",
		"economy_mode": "reserve",
		"reserve_state": {"preset": 0, "balances": [0, 0, 0, 0], "gates": [false, false, false, false], "blast_state": "1"},
	}
	var missing: Dictionary = base.duplicate(true)
	missing.erase("reserve_state")
	t.that(SaveGameCodec.validate_reserve_state(missing).get("ok", true) == false, "G4B reserve mode without state is rejected")
	var orphan: Dictionary = base.duplicate(true)
	orphan.erase("economy_mode")
	t.that(SaveGameCodec.validate_reserve_state(orphan).get("ok", true) == false, "G4B state without mode is rejected")
	var bad_balance: Dictionary = base.duplicate(true)
	bad_balance["reserve_state"]["balances"][0] = 401
	t.that(SaveGameCodec.validate_reserve_state(bad_balance).get("ok", true) == false, "G4B balance over capacity is rejected")
	var bad_gate: Dictionary = base.duplicate(true)
	bad_gate["reserve_state"]["gates"][0] = 1
	t.that(SaveGameCodec.validate_reserve_state(bad_gate).get("ok", true) == false, "G4B non-bool gate is rejected")
	var bad_preset: Dictionary = base.duplicate(true)
	bad_preset["reserve_state"]["preset"] = 2
	t.that(SaveGameCodec.validate_reserve_state(bad_preset).get("ok", true) == false, "G4B unknown preset is rejected")
	var bad_state: Dictionary = base.duplicate(true)
	bad_state["reserve_state"]["blast_state"] = "not-a-state"
	t.that(SaveGameCodec.validate_reserve_state(bad_state).get("ok", true) == false, "G4B malformed blast state is rejected")
	var negative_state: Dictionary = base.duplicate(true)
	negative_state["reserve_state"]["blast_state"] = "-1234567890123456789"
	t.that(bool(SaveGameCodec.validate_reserve_state(negative_state).get("ok", false)), "G4B negative blast state is accepted")
	var overflow_state: Dictionary = base.duplicate(true)
	overflow_state["reserve_state"]["blast_state"] = "9223372036854775808"
	t.that(SaveGameCodec.validate_reserve_state(overflow_state).get("ok", true) == false, "G4B overflow blast state is rejected")
	var bad_income: Dictionary = base.duplicate(true)
	bad_income["reserve_state"]["income_model"] = 2
	t.that(SaveGameCodec.validate_reserve_state(bad_income).get("ok", true) == false, "G4B unknown income model is rejected")
	var numeric_state: Dictionary = base.duplicate(true)
	numeric_state["reserve_state"]["blast_state"] = 123
	t.that(SaveGameCodec.validate_reserve_state(numeric_state).get("ok", true) == false, "G4B numeric blast state is rejected")
	var combo: Dictionary = base.duplicate(true)
	combo["entity_mode"] = "facility_multi"
	t.that(SaveGameCodec.validate_reserve_state(combo).get("ok", true) == false, "G4B reserve mode rejects facility entities")
