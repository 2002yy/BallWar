extends SceneTree

# G4-D1/D2: one authoritative development direction per faction, derived chamber
# flags, the closed free-add-ball path, combined-mode purchases/build, and the
# development save/restore contract. Integration level: real Main / Battlefield /
# TurretRoster / ControlChamber / Save flow.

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
	print("[DevelopmentTest] combined modes, purchases, build and save contract")
	await _test_modes_and_gate(t)
	await _test_free_and_paid(t)
	await _test_switch_boundaries(t)
	await _test_build(t)
	await _test_bullet_restore_targets(t)
	await _test_add_ball_price(t)
	await _test_lucky_blast_price(t)
	await _test_no_reward_duplication(t)
	await _test_save_restore(t)
	await _dispose_async(_main)
	_main = null
	await _flush(2)
	t.report("DevelopmentTest")
	quit(0 if t.failures.is_empty() else 1)


func _dispose(node) -> void:
	# Free immediately instead of queue_free so the runner exits with no orphan
	# nodes or lingering resources; the suite treats any "ERROR:" line as a
	# failure, and a deferred free can lose the race with quit().
	if node == null or not is_instance_valid(node):
		return
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()


# Audio playbacks are owned by the audio server until they finish. Freeing a
# manager mid-sound leaves a playback object alive at exit, which the suite
# counts as an ERROR line. Stop the pool and let it release before freeing.
func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.12).timeout
	_dispose(node)


func _make_main() -> Node2D:
	GameConfig.reset_runtime_defaults()
	var main: Node2D = MainScene.new()
	main.name = "Development_Main"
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
	await _dispose_async(_main)
	_main = null
	await _flush(1)
	_main = _make_main()
	get_root().add_child(_main)
	await _flush()
	var ok: bool = _main.start_development_lab(40)
	t.that(ok, "G4D development lab starts")
	await _flush(1)
	return ok


func _restart(t: TestAssert) -> bool:
	return await _start(t)


func _import(modes: Array, reserves: Array, materials: Array, aux: Array = [0, 0, 0, 0]) -> bool:
	return _main.runtime.development.import_state({
		"modes": modes,
		"reserve_balances": reserves,
		"material_balances": materials,
		"auxiliary_ids": aux,
		"blast_state": "12345",
		"add_ball_price": 50,
		"lucky_blast_price": 100,
	})


func _sync_all_modes() -> void:
	for faction_id in range(4):
		_main._apply_development_derived(faction_id)


func _test_modes_and_gate(t: TestAssert) -> void:
	await _start(t)
	var development: DevelopmentState = _main.runtime.development
	t.that(development != null, "G4D development state exists")
	t.that(_main.runtime.construction_lab == false, "G4D development is not the construction lab")
	t.that(_main.runtime.reserve_lab == false, "G4D development is not the reserve lab")
	for faction_id in range(4):
		t.eq(development.mode(faction_id), int(DevelopmentState.Mode.PRODUCTION), "G4D default direction is production %d" % faction_id)

	# PRODUCTION: normal multiplier, no economy flags.
	var chamber: ControlChamber = _main.runtime.chambers[0]
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(chamber.pending_count, 16, "G4D production left gate multiplies")
	t.eq(development.reserve_balance(0), 0, "G4D production earns no reserve")
	t.eq(development.material_balance(0), 0, "G4D production earns no materials")

	# RESERVE: fixed +10, pending untouched, chamber flags derived.
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE)), "G4D switch to reserve")
	t.that(chamber.reserve_enabled, "G4D reserve switch derives the reserve flag")
	t.that(not chamber.construction_materials_enabled, "G4D reserve switch clears the materials flag")
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(development.reserve_balance(0), 10, "G4D reserve hit awards 10")
	t.eq(chamber.pending_count, 8, "G4D reserve hit keeps pending")
	t.eq(development.material_balance(0), 0, "G4D reserve hit earns no materials")

	# CONSTRUCTION: fixed +10 materials, pending untouched.
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G4D switch to construction")
	t.that(not chamber.reserve_enabled, "G4D construction switch clears the reserve flag")
	t.that(chamber.construction_materials_enabled, "G4D construction switch derives the materials flag")
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(development.material_balance(0), 10, "G4D construction hit awards 10")
	t.eq(development.reserve_balance(0), 10, "G4D construction hit leaves reserve alone")
	t.eq(chamber.pending_count, 8, "G4D construction hit keeps pending")

	# Full reserve / full materials fall back to the multiplier.
	await _restart(t)
	development = _main.runtime.development
	chamber = _main.runtime.chambers[0]
	t.that(_import(
		[int(DevelopmentState.Mode.RESERVE), 0, 0, 0],
		[400, 0, 0, 0], [0, 0, 0, 0]
	), "G4D full-reserve fixture imports")
	_sync_all_modes()
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(development.reserve_balance(0), 400, "G4D full reserve keeps the balance")
	t.eq(chamber.pending_count, 16, "G4D full reserve falls back to multiplier")

	await _restart(t)
	development = _main.runtime.development
	chamber = _main.runtime.chambers[0]
	t.that(_import(
		[int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		[0, 0, 0, 0], [400, 0, 0, 0]
	), "G4D full-materials fixture imports")
	_sync_all_modes()
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(development.material_balance(0), 400, "G4D full materials keeps the balance")
	t.eq(chamber.pending_count, 16, "G4D full materials falls back to multiplier")

	# The legacy gate toggle is not a second authority in combined mode.
	t.that(not _main._toggle_construction_gate(0), "G4D legacy materials toggle is refused")

	# Jam produces neither economy reward.
	await _restart(t)
	development = _main.runtime.development
	chamber = _main.runtime.chambers[0]
	_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE))
	chamber.apply_jammed(1.0)
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(development.reserve_balance(0), 0, "G4D jammed chamber earns no reserve")
	t.eq(chamber.pending_count, 16, "G4D jammed chamber still uses multiplier")


func _test_free_and_paid(t: TestAssert) -> void:
	await _start(t)
	var development: DevelopmentState = _main.runtime.development
	var chamber: ControlChamber = _main.runtime.chambers[0]
	chamber.chamber_state.is_locked = false
	chamber.is_locked = false
	var balls_before: int = chamber.balls.size()

	# No free add-ball in production / construction.
	for mode_value in [int(DevelopmentState.Mode.PRODUCTION), int(DevelopmentState.Mode.CONSTRUCTION)]:
		t.that(_main.set_development_mode(0, mode_value), "G4D free-add fixture switches %d" % mode_value)
		_main._add_ball_to_chamber(0)
		t.eq(chamber.balls.size(), balls_before, "G4D HUD add-ball is not free in mode %d" % mode_value)
		t.eq(development.reserve_balance(0), 0, "G4D HUD add-ball charges nothing in mode %d" % mode_value)

	# RESERVE: the HUD button is the paid purchase, not a free add.
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE)), "G4D free-add fixture reserve")
	development.reserve.import_state({
		"preset": int(ReserveEconomy.PricePreset.HALF_PRICE),
		"income_model": int(ReserveEconomy.IncomeModel.MULTIPLIER),
		"balances": [80, 0, 0, 0],
		"blast_state": "777",
	})
	_main._add_ball_to_chamber(0)
	t.eq(chamber.balls.size(), balls_before + 1, "G4D HUD add-ball buys in reserve")
	t.eq(development.reserve_balance(0), 0, "G4D HUD add-ball charges 80 in reserve")
	balls_before = chamber.balls.size()

	# Paid add-ball only in RESERVE.
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION)), "G4D paid fixture production")
	t.that(not _main._buy_add_ball(0), "G4D paid add-ball refused in production")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G4D paid fixture construction")
	t.that(not _main._buy_add_ball(0), "G4D paid add-ball refused in construction")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE)), "G4D paid fixture reserve")
	development.reserve.import_state({
		"preset": int(ReserveEconomy.PricePreset.HALF_PRICE),
		"income_model": int(ReserveEconomy.IncomeModel.MULTIPLIER),
		"balances": [80, 0, 0, 0],
		"blast_state": "777",
	})
	balls_before = chamber.balls.size()
	t.that(_main._buy_add_ball(0), "G4D paid add-ball succeeds in reserve")
	t.eq(development.reserve_balance(0), 0, "G4D paid add-ball charges 80")
	t.eq(chamber.balls.size(), balls_before + 1, "G4D paid add-ball adds one ball")

	# Lucky blast only in RESERVE.
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G4D blast fixture construction")
	development.reserve.import_state({
		"preset": int(ReserveEconomy.PricePreset.HALF_PRICE),
		"income_model": int(ReserveEconomy.IncomeModel.MULTIPLIER),
		"balances": [70, 0, 0, 0],
		"blast_state": "777",
	})
	var material_before: int = development.material_balance(0)
	t.eq(_main._buy_lucky_blast(0), 0, "G4D blast refused in construction")
	t.eq(development.reserve_balance(0), 70, "G4D refused blast keeps reserve")
	t.eq(development.material_balance(0), material_before, "G4D refused blast keeps materials")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE)), "G4D blast fixture reserve")
	t.gt(_main._buy_lucky_blast(0), 0, "G4D blast succeeds in reserve")
	t.eq(development.reserve_balance(0), 0, "G4D blast charges 70")


func _test_switch_boundaries(t: TestAssert) -> void:
	await _start(t)
	var development: DevelopmentState = _main.runtime.development
	var chamber: ControlChamber = _main.runtime.chambers[0]
	t.that(_import(
		[int(DevelopmentState.Mode.RESERVE), int(DevelopmentState.Mode.CONSTRUCTION), 0, 0],
		[30, 7, 0, 0], [40, 11, 0, 0]
	), "G4D switch fixture imports two accounts")
	_sync_all_modes()

	# Balances survive mode changes untouched.
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION)), "G4D switch keeps fixture valid")
	t.eq(development.reserve_balance(0), 30, "G4D switch preserves reserve")
	t.eq(development.material_balance(0), 40, "G4D switch preserves materials")
	t.eq(development.reserve_balance(1), 7, "G4D other faction reserve preserved")
	t.eq(development.material_balance(1), 11, "G4D other faction materials preserved")

	# A locked chamber, pending and ball count are untouched by the switch.
	chamber.pending_count = 9
	chamber.chamber_state.pending_count = 9
	chamber.start_locked(9)
	var balls_before: int = chamber.balls.size()
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE)), "G4D switch during a locked burst")
	t.eq(chamber.pending_count, 9, "G4D switch keeps pending")
	t.eq(chamber.locked_remaining, 9, "G4D switch keeps the running burst")
	t.that(chamber.is_locked, "G4D switch keeps the lock")
	t.eq(chamber.balls.size(), balls_before, "G4D switch keeps control balls")
	chamber.set_locked(false)

	# Pause / barrier / terminal / elimination reject a switch.
	var before: int = development.mode(0)
	_main._restore_barrier_active = true
	t.that(not _main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G4D barrier rejects switch")
	t.eq(development.mode(0), before, "G4D barrier leaves the mode")
	_main._restore_barrier_active = false
	paused = true
	t.that(not _main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G4D pause rejects switch")
	t.eq(development.mode(0), before, "G4D pause leaves the mode")
	paused = false
	_main.is_game_over = true
	t.that(not _main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G4D terminal state rejects switch")
	t.eq(development.mode(0), before, "G4D terminal state leaves the mode")
	_main.is_game_over = false
	chamber.set_damaged()
	t.that(not _main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G4D eliminated faction rejects switch")

	# Leaving construction cancels a live placement preview.
	await _restart(t)
	development = _main.runtime.development
	t.that(_import(
		[int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		[0, 0, 0, 0], [50, 0, 0, 0]
	), "G4D preview fixture imports")
	_sync_all_modes()
	_main._begin_construction_placement(0)
	t.gt(_main._construction_faction, -1, "G4D placement preview starts")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION)), "G4D leaves construction")
	t.eq(_main._construction_faction, -1, "G4D leaving construction cancels placement")


func _test_build(t: TestAssert) -> void:
	await _start(t)
	var development: DevelopmentState = _main.runtime.development
	var chamber: ControlChamber = _main.runtime.chambers[0]
	t.that(_import(
		[0, 0, int(DevelopmentState.Mode.CONSTRUCTION), 0],
		[0, 0, 0, 0], [0, 0, 50, 0]
	), "G4D build fixture imports")
	_sync_all_modes()
	var cell: Vector2i = _main._find_default_construction_cell(2)
	t.that(cell.x >= 0 and _main._construction_site_issue(2, cell).is_empty(), "G4D finds a legal build site")
	chamber = _main.runtime.chambers[2]
	chamber.pending_count = 30
	chamber.chamber_state.pending_count = 30
	chamber.start_locked(30)
	t.that(_main._try_build_auxiliary(2, cell), "G4D builds in construction mode")
	t.eq(development.material_balance(2), 0, "G4D build charges 50 materials")
	t.eq(development.auxiliary_id(2), 5, "G4D first auxiliary gets stable ID 5")
	t.eq(development.mode(2), int(DevelopmentState.Mode.PRODUCTION), "G4D successful build returns to production")
	t.that(not chamber.construction_materials_enabled, "G4D successful build closes the materials flag")
	t.eq(chamber.pending_count, 30, "G4D build does not change pending")
	t.eq(chamber.locked_remaining, 30, "G4D build does not change the running burst")
	t.eq(_main.runtime.combat_turrets.size(), 5, "G4D build adds one combat entity")
	t.eq(_main.runtime.turret_roster.next_id(), 6, "G4D next entity id advances")
	var aux: Turret = _main.runtime.combat_turrets[5]
	t.eq(aux.max_health, ceili(float(GameConfig.get_turret_max_health(40)) / 2.0), "G4D auxiliary has half main health")
	chamber.set_locked(false)

	t.that(not _main.set_development_mode(2, int(DevelopmentState.Mode.CONSTRUCTION)), "G4D built faction cannot re-enter construction")
	t.that(_main.set_development_mode(2, int(DevelopmentState.Mode.RESERVE)), "G4D built faction can still use reserve")
	t.that(not _main._try_build_auxiliary(2, cell), "G4D built faction cannot rebuild")
	aux.take_damage(aux.health)
	t.that(not _main.set_development_mode(2, int(DevelopmentState.Mode.CONSTRUCTION)), "G4D destroyed auxiliary still locks construction")
	t.that(_main.set_development_mode(2, int(DevelopmentState.Mode.PRODUCTION)), "G4D built faction returns to production")
	t.that(not _main._try_build_auxiliary(2, cell), "G4D destroyed auxiliary cannot be rebuilt")
	t.eq(development.auxiliary_id(2), 5, "G4D destroyed auxiliary keeps its entity id")

	# A refused build (wrong direction) changes neither balance nor mode.
	await _restart(t)
	development = _main.runtime.development
	t.that(_import(
		[int(DevelopmentState.Mode.PRODUCTION), int(DevelopmentState.Mode.CONSTRUCTION), 0, 0],
		[0, 0, 0, 0], [50, 50, 0, 0]
	), "G4D refused-build fixture imports")
	_sync_all_modes()
	var wrong_cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(not _main._try_build_auxiliary(0, wrong_cell), "G4D build refused outside construction")
	t.eq(development.material_balance(0), 50, "G4D refused build keeps materials")
	t.eq(development.mode(0), int(DevelopmentState.Mode.PRODUCTION), "G4D refused build keeps the mode")
	# Enemy territory is refused without debit.
	var enemy_cell := Vector2i(39, 39)
	if int(_main.runtime.battlefield.owners[enemy_cell.x][enemy_cell.y]) == 1:
		enemy_cell = Vector2i(0, 0)
	t.that(not _main._try_build_auxiliary(1, enemy_cell), "G4D enemy territory is refused")
	t.eq(development.material_balance(1), 50, "G4D failed site keeps the balance")


# Pick a launch point inside the hit radius so the restored bullet resolves its
# hit before the cell-capture step (a bullet entering an enemy cell despawns
# without damaging a turret). The segment must also not cross another turret.
func _clear_launch_point(aux: Turret, turrets: Array) -> Dictionary:
	var field: Battlefield = _main.runtime.battlefield
	var map_size: float = float(field.grid_size * field.cell_size)
	for offset in [Vector2(16.0, 0.0), Vector2(-16.0, 0.0), Vector2(0.0, 16.0), Vector2(0.0, -16.0)]:
		var start: Vector2 = aux.global_position + offset
		var local: Vector2 = field.to_local(start)
		if local.x < 8.0 or local.y < 8.0 or local.x > map_size - 8.0 or local.y > map_size - 8.0:
			continue
		var clear: bool = true
		for turret in turrets:
			if turret == aux or turret == null or not is_instance_valid(turret):
				continue
			var closest: Vector2 = Geometry2D.get_closest_point_to_segment(turret.global_position, start, aux.global_position)
			if closest.distance_to(turret.global_position) <= GameConfig.TURRET_HIT_RADIUS:
				clear = false
				break
		if clear:
			return {"start": start, "dir": (aux.global_position - start).normalized()}
	return {}


func _test_bullet_restore_targets(t: TestAssert) -> void:
	await _start(t)
	var development: DevelopmentState = _main.runtime.development
	t.that(_import(
		[0, 0, int(DevelopmentState.Mode.CONSTRUCTION), 0],
		[0, 0, 0, 0], [0, 0, 50, 0]
	), "G4D bullet-restore fixture imports")
	_sync_all_modes()
	var cell: Vector2i = _main._find_default_construction_cell(2)
	t.that(_main._try_build_auxiliary(2, cell), "G4D bullet-restore fixture builds the auxiliary")
	var aux: Turret = _main.runtime.combat_turrets.get(5)
	t.that(aux != null and is_instance_valid(aux), "G4D bullet-restore fixture has auxiliary 5")
	if aux == null:
		return
	var field: Battlefield = _main.runtime.battlefield
	var launch: Dictionary = _clear_launch_point(aux, _main.runtime.combat_turrets.values())
	t.that(not launch.is_empty(), "G4D bullet-restore fixture finds a clear launch point")
	if launch.is_empty():
		return
	var bullet = _main.runtime.bullet_pool.spawn_bullet(0, launch["start"], launch["dir"], field, _main.runtime.combat_turrets)
	t.that(bullet != null, "G4D bullet-restore fixture spawns an enemy bullet")
	if bullet != null:
		bullet.turret_hit_check_timer = 0.0
	var save_path: String = _main._get_save_path(7)
	t.that(bool(_main._save_game_progress().get("ok", false)), "G4D bullet-restore fixture saves")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	t.gte((payload.get("bullets", []) as Array).size(), 1, "G4D save payload carries the in-flight bullet")

	await _dispose_async(_main)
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

	var restored_aux: Turret = second.runtime.combat_turrets.get(5)
	t.that(restored_aux != null and is_instance_valid(restored_aux), "G4D restored auxiliary 5 exists")
	if restored_aux != null:
		t.eq(int(second.restore_bullets_created), 1, "G4D restore created the in-flight bullet")
		# The bullet may already have hit during the post-barrier catch-up. Either
		# way the only enemy bullet in this match must land on the auxiliary, and
		# a restored bullet carrying the wrong target set would pass through it.
		var ticks: int = 0
		while ticks < 120 and int(restored_aux.health) >= int(restored_aux.max_health):
			await physics_frame
			ticks += 1
		t.eq(int(restored_aux.health), int(restored_aux.max_health) - GameConfig.BULLET_DAMAGE, "G4D restored bullet damages the non-representative auxiliary")
		t.eq(int(second.runtime.bullet_pool.recycled_bullets_total), 1, "G4D restored bullet is recycled by the hit")
		t.eq(int(second.runtime.bullet_pool.get_active_count()), 0, "G4D restored bullet leaves no active copy")

	await _dispose_async(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_add_ball_price(t: TestAssert) -> void:
	await _start(t)
	t.eq(_main.runtime.development.add_ball_price, 80, "G4D new match uses the 80 add-ball baseline")
	t.eq(_main.runtime.development.lucky_blast_price, 70, "G4D new match uses the 70 blast baseline")
	t.eq(_main.runtime.development.reserve.add_ball_cost(), 80, "G4D new match add-ball cost is 80")
	await _dispose_async(_main)
	_main = null
	await _flush(1)
	_main = _make_main()
	get_root().add_child(_main)
	await _flush()
	t.that(_main.start_development_lab(40, 80, 100), "G4D E1 price-80 lab starts")
	var development: DevelopmentState = _main.runtime.development
	t.eq(development.add_ball_price, 80, "G4D E1 add-ball price is stored")
	t.eq(development.lucky_blast_price, 100, "G4D E1 blast price stays 100")
	t.eq(development.reserve.add_ball_cost(), 80, "G4D E1 add-ball cost is 80")
	t.that(not _main.start_development_lab(40, 70, 100), "G4D invalid add-ball price is rejected")
	t.that(not _main.start_development_lab(40, 50, 70), "G4D unapproved 50/70 pair is rejected")

	# G4-D historical: no price fields -> 50/100.
	t.that(development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [50, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
	}), "G4D historical save without price fields imports")
	t.eq(development.add_ball_price, 50, "G4D historical save restores add-ball 50")
	t.eq(development.lucky_blast_price, 100, "G4D historical save restores blast 100")
	t.that(not development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [50, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
		"add_ball_price": null,
	}), "G4D null add-ball price is rejected")
	t.that(not development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [50, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
		"lucky_blast_price": 70,
	}), "G4D blast-only price block is rejected")

	# E1 historical: add-ball only -> add / 100.
	t.that(development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [80, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
		"add_ball_price": 80,
	}), "G4D E1 add-only save imports")
	t.eq(development.add_ball_price, 80, "G4D E1 add-only keeps 80")
	t.eq(development.lucky_blast_price, 100, "G4D E1 add-only defaults blast to 100")
	t.that(not development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [50, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
		"add_ball_price": 50,
		"lucky_blast_price": 70,
	}), "G4D unapproved 50/70 import is rejected")

	# Approved 80/100 pair: buy at 80.
	t.that(development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [80, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
		"add_ball_price": 80,
		"lucky_blast_price": 100,
	}), "G4D 80/100 state imports")
	_sync_all_modes()
	var chamber: ControlChamber = _main.runtime.chambers[0]
	var balls_before: int = chamber.balls.size()
	t.that(_main._buy_add_ball(0), "G4D price-80 add-ball succeeds with 80 reserve")
	t.eq(development.reserve_balance(0), 0, "G4D price-80 add-ball charges 80")
	t.eq(chamber.balls.size(), balls_before + 1, "G4D price-80 add-ball adds one ball")

	var save_path: String = _main._get_save_path(7)
	t.that(bool(_main._save_game_progress().get("ok", false)), "G4D price-80 save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	var block: Dictionary = payload.get("development_state", {})
	t.eq(int(block.get("add_ball_price", -1)), 80, "G4D payload keeps add-ball 80")
	t.eq(int(block.get("lucky_blast_price", -1)), 100, "G4D payload keeps blast 100")
	t.that(not SaveGameCodec.validate_save_data(payload).has("_invalid_reason"), "G4D 80/100 payload validates")
	var bad_add: Dictionary = payload.duplicate(true)
	bad_add["development_state"]["add_ball_price"] = 70
	t.that(SaveGameCodec.validate_save_data(bad_add).has("_invalid_reason"), "G4D invalid add-ball price is rejected by the codec")
	var bad_pair: Dictionary = payload.duplicate(true)
	bad_pair["development_state"]["add_ball_price"] = 50
	bad_pair["development_state"]["lucky_blast_price"] = 70
	t.that(SaveGameCodec.validate_save_data(bad_pair).has("_invalid_reason"), "G4D 50/70 pair is rejected by the codec")
	var blast_only: Dictionary = payload.duplicate(true)
	blast_only["development_state"].erase("add_ball_price")
	t.that(SaveGameCodec.validate_save_data(blast_only).has("_invalid_reason"), "G4D blast-only block is rejected by the codec")
	var missing_both: Dictionary = payload.duplicate(true)
	missing_both["development_state"].erase("add_ball_price")
	missing_both["development_state"].erase("lucky_blast_price")
	t.that(not SaveGameCodec.validate_save_data(missing_both).has("_invalid_reason"), "G4D missing both prices is accepted as 50/100")
	var null_add: Dictionary = payload.duplicate(true)
	null_add["development_state"]["add_ball_price"] = null
	t.that(SaveGameCodec.validate_save_data(null_add).has("_invalid_reason"), "G4D null add-ball price is rejected by the codec")

	await _dispose_async(_main)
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
	var restored: DevelopmentState = second.runtime.development
	t.that(restored != null, "G4D price-80 restore has development state")
	t.eq(restored.add_ball_price, 80, "G4D restore keeps add-ball 80")
	t.eq(restored.lucky_blast_price, 100, "G4D restore keeps blast 100")
	t.eq(restored.reserve.add_ball_cost(), 80, "G4D restore keeps the 80 add-ball cost")
	restored.reserve.import_state({
		"preset": int(ReserveEconomy.PricePreset.HALF_PRICE),
		"income_model": int(ReserveEconomy.IncomeModel.MULTIPLIER),
		"balances": [80, 0, 0, 0],
		"blast_state": "1",
	})
	restored.reserve.set_add_ball_cost_override(restored.add_ball_price)
	t.that(second._buy_add_ball(0), "G4D restored 80 price charges 80")
	t.eq(restored.reserve_balance(0), 0, "G4D restored 80 price leaves zero")

	await _dispose_async(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_lucky_blast_price(t: TestAssert) -> void:
	await _start(t)
	t.eq(_main.runtime.development.lucky_blast_price, 70, "G4D new match blast price is 70")
	t.eq(_main.runtime.development.reserve.lucky_blast_cost(), 70, "G4D new match blast cost is 70")
	await _dispose_async(_main)
	_main = null
	await _flush(1)
	_main = _make_main()
	get_root().add_child(_main)
	await _flush()
	t.that(_main.start_development_lab(40, 80, 70), "G4D E2 price-70 lab starts")
	var development: DevelopmentState = _main.runtime.development
	t.eq(development.add_ball_price, 80, "G4D E2 keeps add-ball 80")
	t.eq(development.lucky_blast_price, 70, "G4D E2 blast price is 70")
	t.eq(development.reserve.lucky_blast_cost(), 70, "G4D E2 blast cost is 70")
	t.that(not _main.start_development_lab(40, 80, 90), "G4D invalid blast price is rejected")
	t.that(not _main.start_development_lab(40, 50, 70), "G4D unapproved 50/70 pair is rejected")

	# E1 add-only import: blast stays 100.
	t.that(development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [70, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
		"add_ball_price": 80,
	}), "G4D E1 add-only state imports with blast 100")
	t.eq(development.lucky_blast_price, 100, "G4D E1 add-only restores blast 100")
	t.eq(development.reserve.lucky_blast_cost(), 100, "G4D E1 add-only costs 100")
	t.that(not development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [70, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
		"add_ball_price": 50,
		"lucky_blast_price": 70,
	}), "G4D unapproved 50/70 blast import is rejected")
	t.that(not development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [70, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
		"lucky_blast_price": 70,
	}), "G4D blast-only blast import is rejected")

	# Approved 80/70: buy at 70.
	t.that(development.import_state({
		"modes": [1, 0, 0, 0],
		"reserve_balances": [70, 0, 0, 0],
		"material_balances": [0, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "1",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	}), "G4D 80/70 state imports")
	_sync_all_modes()
	t.gt(_main._buy_lucky_blast(0), 0, "G4D price-70 blast succeeds with 70 reserve")
	t.eq(development.reserve_balance(0), 0, "G4D price-70 blast charges 70")
	development.reserve.import_state({
		"preset": int(ReserveEconomy.PricePreset.HALF_PRICE),
		"income_model": int(ReserveEconomy.IncomeModel.MULTIPLIER),
		"balances": [69, 0, 0, 0],
		"blast_state": "1",
	})
	t.eq(_main._buy_lucky_blast(0), 0, "G4D 69 reserve refuses a 70 blast")
	t.eq(development.reserve_balance(0), 69, "G4D refused blast keeps 69")

	development.reserve.import_state({
		"preset": int(ReserveEconomy.PricePreset.HALF_PRICE),
		"income_model": int(ReserveEconomy.IncomeModel.MULTIPLIER),
		"balances": [70, 0, 0, 0],
		"blast_state": "1",
	})
	var save_path: String = _main._get_save_path(7)
	t.that(bool(_main._save_game_progress().get("ok", false)), "G4D price-70 save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	var block: Dictionary = payload.get("development_state", {})
	t.eq(int(block.get("lucky_blast_price", -1)), 70, "G4D payload keeps blast 70")
	t.that(not SaveGameCodec.validate_save_data(payload).has("_invalid_reason"), "G4D 80/70 payload validates")
	var bad_blast: Dictionary = payload.duplicate(true)
	bad_blast["development_state"]["lucky_blast_price"] = 90
	t.that(SaveGameCodec.validate_save_data(bad_blast).has("_invalid_reason"), "G4D invalid blast price is rejected by the codec")
	var bad_pair: Dictionary = payload.duplicate(true)
	bad_pair["development_state"]["add_ball_price"] = 50
	bad_pair["development_state"]["lucky_blast_price"] = 70
	t.that(SaveGameCodec.validate_save_data(bad_pair).has("_invalid_reason"), "G4D 50/70 pair is rejected by the codec")
	var no_blast: Dictionary = payload.duplicate(true)
	no_blast["development_state"].erase("lucky_blast_price")
	t.that(not SaveGameCodec.validate_save_data(no_blast).has("_invalid_reason"), "G4D add-only payload is accepted as blast 100")
	var missing_both: Dictionary = payload.duplicate(true)
	missing_both["development_state"].erase("add_ball_price")
	missing_both["development_state"].erase("lucky_blast_price")
	t.that(not SaveGameCodec.validate_save_data(missing_both).has("_invalid_reason"), "G4D missing both prices is accepted as 50/100")
	var blast_only: Dictionary = payload.duplicate(true)
	blast_only["development_state"].erase("add_ball_price")
	t.that(SaveGameCodec.validate_save_data(blast_only).has("_invalid_reason"), "G4D blast-only payload is rejected by the codec")
	var null_blast: Dictionary = payload.duplicate(true)
	null_blast["development_state"]["lucky_blast_price"] = null
	t.that(SaveGameCodec.validate_save_data(null_blast).has("_invalid_reason"), "G4D null blast price is rejected by the codec")

	await _dispose_async(_main)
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
	var restored: DevelopmentState = second.runtime.development
	t.that(restored != null, "G4D price-70 restore has development state")
	t.eq(restored.add_ball_price, 80, "G4D price-70 restore keeps add-ball 80")
	t.eq(restored.lucky_blast_price, 70, "G4D price-70 restore keeps blast 70")
	t.eq(restored.reserve.lucky_blast_cost(), 70, "G4D price-70 restore keeps the 70 cost")
	t.gt(second._buy_lucky_blast(0), 0, "G4D restored 70 price still casts the blast")

	await _dispose_async(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)


func _test_no_reward_duplication(t: TestAssert) -> void:
	await _start(t)
	var development: DevelopmentState = _main.runtime.development
	var chamber: ControlChamber = _main.runtime.chambers[0]
	# Five reserve hits fund 50 and never leak into materials or pending.
	_main.set_development_mode(0, int(DevelopmentState.Mode.RESERVE))
	for i in range(5):
		chamber.pending_count = 8
		chamber.chamber_state.pending_count = 8
		chamber._on_left_gate(chamber.balls[0])
	t.eq(development.reserve_balance(0), 50, "G4D five reserve hits credit 50")
	t.eq(development.material_balance(0), 0, "G4D reserve hits never credit materials")
	t.eq(chamber.pending_count, 8, "G4D reserve hits never multiply pending")
	# Switching does not replay or duplicate the earlier awards.
	_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION))
	t.eq(development.reserve_balance(0), 50, "G4D switch does not duplicate reserve")
	t.eq(development.material_balance(0), 0, "G4D switch does not create materials")
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(development.material_balance(0), 10, "G4D construction hit credits 10")
	t.eq(development.reserve_balance(0), 50, "G4D construction hit leaves reserve")
	_main.set_development_mode(0, int(DevelopmentState.Mode.PRODUCTION))
	chamber.pending_count = 8
	chamber.chamber_state.pending_count = 8
	chamber._on_left_gate(chamber.balls[0])
	t.eq(chamber.pending_count, 16, "G4D production hit multiplies")
	t.eq(development.reserve_balance(0), 50, "G4D production hit leaves reserve")
	t.eq(development.material_balance(0), 10, "G4D production hit leaves materials")


func _test_save_restore(t: TestAssert) -> void:
	await _restart(t)
	var development: DevelopmentState = _main.runtime.development
	t.that(_import(
		[int(DevelopmentState.Mode.RESERVE), int(DevelopmentState.Mode.PRODUCTION), int(DevelopmentState.Mode.CONSTRUCTION), int(DevelopmentState.Mode.RESERVE)],
		[30, 0, 0, 12], [0, 0, 50, 0]
	), "G4D save fixture imports four directions")
	_sync_all_modes()
	var green_cell: Vector2i = _main._find_default_construction_cell(2)
	t.that(_main._try_build_auxiliary(2, green_cell), "G4D save fixture builds green")
	t.eq(development.mode(2), int(DevelopmentState.Mode.PRODUCTION), "G4D save fixture build returned to production")
	var blast_before: String = development.blast_state_text()
	# Give blue a real running burst so the restore must not consume or duplicate
	# a locked chamber and its in-flight volley.
	var chamber0: ControlChamber = _main.runtime.chambers[0]
	chamber0.pending_count = 12
	chamber0.chamber_state.pending_count = 12
	t.that(_main._on_chamber_release_requested(0, 12, chamber0), "G4D save fixture starts a real burst")
	t.that(chamber0.is_locked, "G4D save fixture chamber is locked")

	var save_path: String = _main._get_save_path(7)
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "G4D development save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	t.eq(str(payload.get("entity_mode", "")), "construction", "G4D payload uses the construction entity shape")
	t.eq(str(payload.get("economy_mode", "")), "development", "G4D payload marks development economy")
	t.that(payload.has("development_state"), "G4D payload carries development_state")
	t.that(not payload.has("construction_state"), "G4D payload omits construction_state")
	t.that(not payload.has("reserve_state"), "G4D payload omits reserve_state")
	var block: Dictionary = payload.get("development_state", {})
	t.eq(block.get("modes", []), [1, 0, 0, 1], "G4D payload keeps directions")
	t.eq(block.get("auxiliary_ids", []), [0, 0, 5, 0], "G4D payload keeps auxiliary ids")
	t.eq((payload.get("combat_entities", []) as Array).size(), 5, "G4D payload has five entities")
	t.eq(int(payload.get("next_entity_id", -1)), 6, "G4D payload keeps next entity id 6")
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "G4D development payload validates")

	# Illegal / contradictory economy blocks are rejected.
	var bad_mode: Dictionary = payload.duplicate(true)
	bad_mode["development_state"]["modes"][0] = 3
	t.that(SaveGameCodec.validate_save_data(bad_mode).has("_invalid_reason"), "G4D invalid mode is rejected")
	var bad_reserve: Dictionary = payload.duplicate(true)
	bad_reserve["development_state"]["reserve_balances"][0] = 401
	t.that(SaveGameCodec.validate_save_data(bad_reserve).has("_invalid_reason"), "G4D reserve overflow is rejected")
	var bad_material: Dictionary = payload.duplicate(true)
	bad_material["development_state"]["material_balances"][0] = 401
	t.that(SaveGameCodec.validate_save_data(bad_material).has("_invalid_reason"), "G4D material overflow is rejected")
	var bad_blast: Dictionary = payload.duplicate(true)
	bad_blast["development_state"]["blast_state"] = 12345
	t.that(SaveGameCodec.validate_save_data(bad_blast).has("_invalid_reason"), "G4D non-text blast state is rejected")
	var bad_duplicate: Dictionary = payload.duplicate(true)
	bad_duplicate["construction_state"] = {"balances": [0, 0, 0, 0], "auxiliary_ids": [0, 0, 0, 0], "gate_enabled": [false, false, false, false]}
	t.that(SaveGameCodec.validate_save_data(bad_duplicate).has("_invalid_reason"), "G4D duplicate construction block is rejected")
	var bad_built_mode: Dictionary = payload.duplicate(true)
	bad_built_mode["development_state"]["modes"][2] = 2
	t.that(SaveGameCodec.validate_save_data(bad_built_mode).has("_invalid_reason"), "G4D built faction in construction is rejected")
	var bad_orphan: Dictionary = payload.duplicate(true)
	bad_orphan["development_state"]["auxiliary_ids"][0] = 6
	t.that(SaveGameCodec.validate_save_data(bad_orphan).has("_invalid_reason"), "G4D orphan auxiliary id is rejected")
	var bad_missing: Dictionary = payload.duplicate(true)
	bad_missing.erase("development_state")
	t.that(SaveGameCodec.validate_save_data(bad_missing).has("_invalid_reason"), "G4D missing development_state is rejected")
	var bad_entity: Dictionary = payload.duplicate(true)
	bad_entity["entity_mode"] = "classic"
	t.that(SaveGameCodec.validate_save_data(bad_entity).has("_invalid_reason"), "G4D development with classic entities is rejected")

	await _dispose_async(_main)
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
	t.that(bool(second.runtime.development_lab), "G4D development mode is restored")
	var restored: DevelopmentState = second.runtime.development
	t.that(restored != null, "G4D development state is restored")
	t.eq(restored.mode(0), int(DevelopmentState.Mode.RESERVE), "G4D restored direction 0")
	t.eq(restored.mode(2), int(DevelopmentState.Mode.PRODUCTION), "G4D restored direction 2")
	t.eq(restored.reserve_balance(0), 30, "G4D restored reserve 0")
	t.eq(restored.reserve_balance(3), 12, "G4D restored reserve 3")
	t.eq(restored.material_balance(2), 0, "G4D restore does not replay the build charge")
	t.eq(restored.auxiliary_id(2), 5, "G4D restored auxiliary id")
	t.eq(restored.blast_state_text(), blast_before, "G4D restored blast RNG state")
	t.eq(second.runtime.combat_turrets.size(), 5, "G4D restore keeps five entities")
	t.eq(second.runtime.turret_roster.next_id(), 6, "G4D restore keeps next entity id")
	var restored_chamber0: ControlChamber = second.runtime.chambers[0]
	var restored_chamber3: ControlChamber = second.runtime.chambers[3]
	t.that(restored_chamber0.reserve_enabled, "G4D restore derives reserve flag")
	t.that(not restored_chamber0.construction_materials_enabled, "G4D restore clears materials flag")
	t.that(restored_chamber3.reserve_enabled, "G4D restore derives reserve flag for faction 3")
	t.gt(restored_chamber0.locked_remaining, 0, "G4D restore keeps a running burst")
	t.that(restored_chamber0.linked_turret != null and is_instance_valid(restored_chamber0.linked_turret), "G4D restore keeps the linked burst turret")

	# A real left-gate hit after restore still pays exactly one direction.
	restored_chamber0.pending_count = 8
	restored_chamber0.chamber_state.pending_count = 8
	restored_chamber0._on_left_gate(restored_chamber0.balls[0])
	t.eq(restored.reserve_balance(0), 40, "G4D restored reserve hit awards 10")
	t.eq(restored.material_balance(0), 0, "G4D restored reserve hit earns no materials")
	var restored_chamber2: ControlChamber = second.runtime.chambers[2]
	restored_chamber2.pending_count = 8
	restored_chamber2.chamber_state.pending_count = 8
	restored_chamber2._on_left_gate(restored_chamber2.balls[0])
	t.eq(restored_chamber2.pending_count, 16, "G4D restored production still multiplies")
	t.eq(restored.material_balance(2), 0, "G4D restored production earns no materials")

	await _dispose_async(second)
	await _flush()
	SaveFlowController._remove_if_exists(save_path)
