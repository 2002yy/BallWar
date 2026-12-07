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
	await _test_save_roundtrip(t)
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


func _start(t: TestAssert) -> bool:
	_main = _make_main()
	get_root().add_child(_main)
	await _flush()
	var ok: bool = _main.start_reserve_lab(40)
	t.that(ok, "G4B reserve lab starts")
	await _flush(1)
	return ok


func _restart(t: TestAssert) -> bool:
	if _main != null and is_instance_valid(_main):
		Fixtures.cleanup_node(_main)
		_main = null
	return await _start(t)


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
	var combo: Dictionary = base.duplicate(true)
	combo["entity_mode"] = "facility_multi"
	t.that(SaveGameCodec.validate_reserve_state(combo).get("ok", true) == false, "G4B reserve mode rejects facility entities")
