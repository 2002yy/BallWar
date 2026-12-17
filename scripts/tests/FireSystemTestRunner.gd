extends SceneTree

# F2 fire pipeline: shared faction inventory, the Fire Flood prototype, the
# active-bullet ceiling and the formal-mode integration. Unit-level checks run
# against a real Main so the inventory, turrets and pool are the shipped ones.
#
# This is the NEW-mode baseline. Old-mode (locked chamber) behaviour keeps its
# own runners; these checks do not require the old end times or eliminations.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const FireSystemScript = preload("res://scripts/FireSystem.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

const GRID: int = 40
const SEED: int = 20002

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[FireSystemTest] shared inventory, flood, caps, determinism, restore")
	_test_inventory_unit(t)
	_test_flood_unit(t)
	await _test_integration(t)
	_test_stockpile_unit(t)
	await _test_stockpile_integration(t)
	await _test_pool_ceiling(t)
	_test_restore_roundtrip(t)
	_test_validation(t)
	await _test_midcast_save_restore(t)
	await _test_historical_formal_legacy(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("FireSystemTest")
	quit(0 if t.failures.is_empty() else 1)


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.12).timeout
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_STANDARD, "", 0, 0, 0, 0
	)


func _start() -> bool:
	await _dispose_async(_main)
	_main = null
	_main = MainScene.new()
	_main.name = "FireSystem_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	SaveFlowController._remove_if_exists(_main._get_save_path(5))
	var ok: bool = _main.start_formal_match(_config())
	if ok:
		# M1-6C gives classic new matches 32 silent starting fire (see
		# MapSelectionTestRunner). These F2 fixtures isolate the fire system
		# from that stock, so zero inventory and epoch baseline.
		var fs_fixture = _main.runtime.fire_system
		for fi in range(4):
			fs_fixture.inventory[fi] = 0
			fs_fixture.epoch_base_inventory[fi] = 0
			fs_fixture.inventory_peak[fi] = 0
	await process_frame
	return ok


func _test_inventory_unit(t: TestAssert) -> void:
	var fs = FireSystemScript.new()
	var cap: int = GameConfig.get_faction_fire_inventory_cap()
	var accepted: int = fs.add(0, cap + 10)
	t.eq(accepted, cap, "F2 inventory accepts exactly the cap")
	t.eq(int(fs.inventory[0]), cap, "F2 inventory equals the cap")
	t.that(fs.add(0, 5) == 0, "F2 inventory rejects fire above the cap")
	t.that(fs.draw(0), "F2 draw takes a shot")
	t.eq(int(fs.inventory[0]), cap - 1, "F2 draw decreases the shared pool")
	fs.inventory[1] = 1
	t.that(fs.draw(1), "F2 draw works per faction")
	t.eq(int(fs.inventory[0]), cap - 1, "F2 other factions keep their own pool")
	t.that(not fs.draw(3), "F2 draw refuses an empty pool")


func _test_flood_unit(t: TestAssert) -> void:
	var fs = FireSystemScript.new()
	fs.add(0, 1000)
	var check: Dictionary = fs.can_cast_flood(0)
	t.that(bool(check.get("ok", false)), "F2 flood can cast with inventory")
	var planned: int = fs.flood_plan_amount(0)
	t.eq(planned, mini(300, GameConfig.FIRE_FLOOD_MAX_SHOTS), "F2 flood plans 30% capped at 512")
	var cast: Dictionary = fs.cast_flood(0, 0.5, 1)
	t.that(bool(cast.get("ok", false)), "F2 flood cast starts")
	t.eq(int(cast.get("amount", 0)), planned, "F2 flood reserves the planned amount")
	t.eq(int(fs.inventory[0]), 1000, "F2 cast does not remove fire from the inventory")
	t.eq(fs.reserved(0), planned, "F2 cast reserves the planned shots")
	t.eq(fs.available(0), 1000 - planned, "F2 turrets cannot draw reserved shots")
	t.that(fs.draw(0), "F2 draw still works above the reserve")
	t.eq(int(fs.inventory[0]), 999, "F2 draw consumes only free shots")
	t.that(fs.flood_cooldown_left(0) > 0.0, "F2 flood starts a cooldown")
	var recast: Dictionary = fs.cast_flood(0, 0.0, 1)
	t.that(not bool(recast.get("ok", false)), "F2 flood refuses a second cast during cooldown")

	# Wave angle: each wave sweeps the full fan in the opposite direction.
	var half: float = GameConfig.FIRE_FLOOD_HALF_ANGLE_RAD
	var a_w0_start: float = FireSystemScript.flood_angle(0.0, 0, 10, 0, 0)
	var a_w0_end: float = FireSystemScript.flood_angle(0.0, 9, 10, 0, 0)
	var a_w1_start: float = FireSystemScript.flood_angle(0.0, 0, 10, 1, 0)
	var a_w1_end: float = FireSystemScript.flood_angle(0.0, 9, 10, 1, 0)
	t.that(a_w0_start < 0.0 and a_w0_end > 0.0, "F2 wave 0 sweeps from -half to +half")
	t.that(a_w1_start > 0.0 and a_w1_end < 0.0, "F2 wave 1 sweeps the opposite way")
	t.that(is_equal_approx(FireSystemScript.flood_angle(0.0, 3, 10, 0, 0), FireSystemScript.flood_angle(0.0, 3, 10, 0, 0)),
		"F2 flood angle is deterministic")
	t.that(absf(a_w0_end) <= half + 0.04 and absf(a_w0_start) <= half + 0.04,
		"F2 flood fan stays inside the half angle")

	# Cooldown decays and a cancel leaves the inventory untouched (the reserve
	# was never removed from it), so the cap can never be overflowed.
	fs.tick(1.0, null)
	t.that(fs.flood_cooldown_left(0) < GameConfig.FIRE_FLOOD_COOLDOWN, "F2 flood cooldown decays")
	var before_cancel: int = int(fs.inventory[0])
	var unspent: int = fs.cancel_flood(0)
	t.that(unspent > 0, "F2 cancel reports unspent fire")
	t.eq(int(fs.inventory[0]), before_cancel, "F2 cancel does not change the inventory (no double count)")
	t.eq(fs.reserved(0), 0, "F2 canceled cast releases its reserve")
	t.that(not bool(fs.flood_active[0]), "F2 cancelled cast is inactive")

	# Cap safety: casting at a full inventory, having a submission rejected,
	# then cancelling must leave the inventory exactly at the cap (no truncation).
	var cap_fs = FireSystemScript.new()
	var cap: int = GameConfig.get_faction_fire_inventory_cap()
	cap_fs.add(1, cap)
	cap_fs.cast_flood(1, 0.0, 1)
	t.eq(cap_fs.add(1, 10), 0, "F2 full inventory rejects submissions during a cast")
	var cap_unspent: int = cap_fs.cancel_flood(1)
	t.eq(int(cap_fs.inventory[1]), cap, "F2 cancel at cap keeps every shot (no truncation)")
	t.eq(cap_unspent, int(cap_fs.flood_cast_total[1]), "F2 cancel returns the full cast reserve")


func _test_integration(t: TestAssert) -> void:
	var ok: bool = await _start()
	t.that(ok, "F2 formal match starts")
	if not ok:
		return
	var fs = _main.runtime.fire_system
	t.that(fs != null, "F2 formal match owns a fire system")
	if fs == null:
		return
	t.that(_main.runtime.bullet_pool.fire_system == fs, "F2 pool is bound to the fire system")

	# A chamber submission lands in the shared inventory, not in one turret.
	var chamber = _main.runtime.chambers[0]
	chamber.pending_count = 40
	chamber.chamber_state.pending_count = 40
	var accepted: bool = _main._on_chamber_release_requested(0, 40, chamber)
	t.that(accepted, "F2 chamber submission is accepted")
	t.eq(int(fs.inventory[0]), 40, "F2 submission lands in the shared inventory")
	t.that(_main.get_faction_fire_inventory(0) >= 40, "F2 inventory readout sees the pool")
	t.that(not bool(chamber.is_locked), "F2 chamber does not lock for the burst")

	# The turret drains the pool in the following ticks.
	var before: int = int(fs.inventory[0])
	var guard: int = 0
	while int(fs.inventory[0]) >= before and guard < 60:
		guard += 1
		await physics_frame
	t.that(int(fs.inventory[0]) < before, "F2 turret fires from the shared inventory")
	t.that(_main.runtime.bullet_pool.get_active_count() > 0, "F2 shots are live bullets")

	# Flood through the Main entry point: consumes inventory and emits bullets
	# with the flood markers.
	fs.add(0, 300)
	var inventory_before: int = int(fs.inventory[0])
	var result: Dictionary = _main._request_fire_flood(0, int(FactionAIState.Controller.AI))
	t.that(bool(result.get("ok", false)), "F2 flood through Main succeeds")
	var cast_amount: int = int(result.get("amount", 0))
	t.that(cast_amount > 0, "F2 flood reports the reserved amount")
	t.eq(int(fs.inventory[0]), inventory_before, "F2 cast keeps the inventory until shots are emitted")
	var review_records: Array = _main.runtime.war_review.records if _main.runtime.war_review != null else []
	var has_reserve_record: bool = false
	for rec in review_records:
		if str(rec.get("kind", "")) == "fire_flood" and str(rec.get("payload", {}).get("phase", "")) == "reserve":
			has_reserve_record = true
	t.that(has_reserve_record, "F2 war review records the flood reserve phase")
	var active_before: int = int(_main.runtime.bullet_pool.get_active_count())
	var base_angle: float = float(fs.flood_base_angle[0])
	fs.tick(0.6, _main)
	t.eq(int(fs.flood_wave_index[0]), 0, "F2 first wave uses wave index 0")
	var first_wave_angles: Array = []
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bool(bullet.is_flood):
			first_wave_angles.append(wrapf(bullet.direction.angle() - base_angle, -PI, PI))
	t.that(not first_wave_angles.is_empty(), "F2 first wave emits bullets")
	if not first_wave_angles.is_empty():
		t.that(float(first_wave_angles[0]) < -0.5, "F2 wave 0 starts on the negative half of the fan")
	for i in range(7):
		fs.tick(0.6, _main)
	var emitted: int = int(fs.flood_emitted_total[0])
	t.that(emitted > 0, "F2 flood emits shots")
	t.that(int(_main.runtime.bullet_pool.get_active_count()) > active_before, "F2 flood emits bullets")
	t.eq(int(fs.inventory[0]), inventory_before - emitted, "F2 inventory drops by exactly the emitted shots")
	# Cancel mid-cast: unspent shots were never removed from the inventory, so
	# cancellation must not add them back (no double count, conservation holds).
	if bool(fs.flood_active[0]):
		var inv_before_cancel: int = int(fs.inventory[0])
		var unspent: int = fs.cancel_flood(0)
		t.eq(int(fs.inventory[0]), inv_before_cancel, "F2 mid-cast cancel does not change inventory")
		t.eq(int(fs.inventory[0]) + emitted, inventory_before, "F2 mid-cast cancel conserves fire")
		t.eq(unspent, cast_amount - emitted, "F2 mid-cast cancel reports exactly the unspent shots")
		t.eq(fs.reserved(0), 0, "F2 mid-cast cancel releases the reserve")
		var has_cancel_record: bool = false
		for rec in review_records:
			if str(rec.get("kind", "")) == "fire_flood" and str(rec.get("payload", {}).get("phase", "")) == "cancel":
				has_cancel_record = true
		t.that(has_cancel_record, "F2 war review records the flood cancel phase")
	var flooded: int = 0
	var immune: int = 0
	for bullet in _main.runtime.bullet_pool.get_active_bullets():
		if bullet != null and is_instance_valid(bullet) and bool(bullet.is_flood):
			flooded += 1
			if bool(bullet.gravity_immune):
				immune += 1
	t.that(flooded > 0, "F2 flood bullets carry the flood marker")
	t.eq(immune, flooded, "F2 flood bullets are gravity immune")


func _test_validation(t: TestAssert) -> void:
	var fs = FireSystemScript.new()
	fs.add(0, 500)
	fs.cast_flood(0, 0.25, 3)
	var valid: Dictionary = fs.export_state()
	t.that(bool(FireSystemScript.validate_state(valid).get("ok", false)), "F2 exported state validates")
	t.that(not bool(FireSystemScript.validate_state("nope").get("ok", true)), "F2 validation rejects non-dictionary")
	var bad_version: Dictionary = valid.duplicate(true)
	bad_version["version"] = 5
	t.that(not bool(FireSystemScript.validate_state(bad_version).get("ok", true)), "F2 validation rejects wrong version")
	var bad_rows: Dictionary = valid.duplicate(true)
	bad_rows["factions"].pop_back()
	t.that(not bool(FireSystemScript.validate_state(bad_rows).get("ok", true)), "F2 validation rejects missing factions")
	var bad_inv: Dictionary = valid.duplicate(true)
	bad_inv["factions"][0]["inventory"] = GameConfig.get_faction_fire_inventory_cap() + 1
	t.that(not bool(FireSystemScript.validate_state(bad_inv).get("ok", true)), "F2 validation rejects inventory over cap")
	var bad_type: Dictionary = valid.duplicate(true)
	bad_type["factions"][0]["flood_active"] = 1
	t.that(not bool(FireSystemScript.validate_state(bad_type).get("ok", true)), "F2 validation rejects non-bool active flag")
	var bad_missing: Dictionary = valid.duplicate(true)
	bad_missing["factions"][1].erase("flood_base_angle")
	t.that(not bool(FireSystemScript.validate_state(bad_missing).get("ok", true)), "F2 validation rejects missing field")
	var bad_reserve: Dictionary = valid.duplicate(true)
	bad_reserve["factions"][0]["flood_shots_left"] = int(bad_reserve["factions"][0]["inventory"]) + 1
	t.that(not bool(FireSystemScript.validate_state(bad_reserve).get("ok", true)), "F2 validation rejects reserve above inventory")
	var bad_inactive: Dictionary = valid.duplicate(true)
	bad_inactive["factions"][0]["flood_active"] = false
	t.that(not bool(FireSystemScript.validate_state(bad_inactive).get("ok", true)), "F2 validation rejects inactive cast keeping a reserve")
	var bad_angle: Dictionary = valid.duplicate(true)
	bad_angle["factions"][0]["flood_base_angle"] = NAN
	t.that(not bool(FireSystemScript.validate_state(bad_angle).get("ok", true)), "F2 validation rejects non-finite angle")
	var bad_neg: Dictionary = valid.duplicate(true)
	bad_neg["factions"][2]["flood_timer"] = -1.0
	t.that(not bool(FireSystemScript.validate_state(bad_neg).get("ok", true)), "F2 validation rejects negative timer")
	var importer = FireSystemScript.new()
	t.that(not importer.import_state(bad_inv), "F2 import refuses an invalid block")
	t.eq(int(importer.inventory[0]), 0, "F2 refused import leaves the inventory untouched")


func _wait_restore() -> void:
	var guard: int = 0
	while guard < 1200:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame


func _test_midcast_save_restore(t: TestAssert) -> void:
	var ok: bool = await _start()
	t.that(ok, "F2 mid-cast restore fixture starts")
	if not ok:
		return
	var fs = _main.runtime.fire_system
	fs.add(0, 500)
	var cast: Dictionary = _main._request_fire_flood(0, int(FactionAIState.Controller.AI))
	t.that(bool(cast.get("ok", false)), "F2 mid-cast fixture cast succeeds")
	for i in range(3):
		await physics_frame
	t.that(bool(fs.flood_active[0]), "F2 mid-cast fixture keeps the cast running")
	var saved: Dictionary = {
		"tick": int(_main.match_tick),
		"inventory": int(fs.inventory[0]),
		"shots_left": int(fs.flood_shots_left[0]),
		"cast_total": int(fs.flood_cast_total[0]),
		"wave_index": int(fs.flood_wave_index[0]),
		"wave_shots_left": int(fs.flood_wave_shots_left[0]),
		"base": float(fs.flood_base_angle[0]),
	}
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "F2 mid-cast save succeeds")
	# Advance the live match so the restore has to roll state back.
	for i in range(5):
		await physics_frame
	_main._continue_saved_game()
	# Capture the restored state at the first frame the fire system exists at the
	# rollback tick (simulation is still frozen by the restore barrier), before
	# later ticks can drain more shots. This keeps the check timing-independent.
	var rfs_snapshot: Dictionary = {}
	var capture_guard: int = 0
	while capture_guard < 1200:
		capture_guard += 1
		if _main.runtime != null and _main.runtime.fire_system != null \
			and int(_main.match_tick) <= saved.tick + 2:
			var cand = _main.runtime.fire_system
			rfs_snapshot = {
				"inventory": int(cand.inventory[0]),
				"shots_left": int(cand.flood_shots_left[0]),
				"cast_total": int(cand.flood_cast_total[0]),
				"wave_index": int(cand.flood_wave_index[0]),
				"active": bool(cand.flood_active[0]),
				"base": float(cand.flood_base_angle[0]),
				"tick": int(_main.match_tick),
			}
			break
		await process_frame
	t.that(not rfs_snapshot.is_empty(), "F2 mid-cast restore reaches the fire system")
	await _wait_restore()
	var rfs = _main.runtime.fire_system
	t.that(rfs != null, "F2 mid-cast restore recreates the fire system")
	if not rfs_snapshot.is_empty():
		t.eq(int(rfs_snapshot["tick"]), int(saved["tick"]), "F2 mid-cast restore rolls back to the saved tick")
		t.that(bool(rfs_snapshot["active"]), "F2 mid-cast restore keeps the cast active")
		t.eq(int(rfs_snapshot["inventory"]), int(saved["inventory"]), "F2 mid-cast restore keeps the inventory")
		t.eq(int(rfs_snapshot["shots_left"]), int(saved["shots_left"]), "F2 mid-cast restore keeps reserved shots")
		t.eq(int(rfs_snapshot["cast_total"]), int(saved["cast_total"]), "F2 mid-cast restore keeps the cast total")
		t.eq(int(rfs_snapshot["wave_index"]), int(saved["wave_index"]), "F2 mid-cast restore keeps the wave index")
		t.that(is_equal_approx(float(rfs_snapshot["base"]), float(saved["base"])), "F2 mid-cast restore keeps the fan centre")
	if rfs != null:
		t.eq(rfs.conservation_gap(0), 0, "F2 mid-cast restore rebuilds the conservation baseline")
		var before_emit: int = int(rfs.inventory[0])
		var guard: int = 0
		while int(rfs.inventory[0]) >= before_emit and guard < 180:
			guard += 1
			await physics_frame
		t.that(int(rfs.inventory[0]) < before_emit, "F2 restored cast keeps emitting")
		t.eq(rfs.conservation_gap(0), 0, "F2 conservation holds after restored emission")
	SaveFlowController._remove_if_exists(_main._get_save_path(5))


func _test_historical_formal_legacy(t: TestAssert) -> void:
	var ok: bool = await _start()
	t.that(ok, "F2 legacy-save fixture starts")
	if not ok:
		return
	var save_path: String = _main._get_save_path(5)
	var save_result: Dictionary = _main._save_game_progress()
	t.that(bool(save_result.get("ok", false)), "F2 legacy-save fixture save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = (read_result.get("data", {}) as Dictionary).duplicate(true)
	t.that(payload.has("fire_system"), "F2 new formal save carries the fire_system block")
	payload.erase("fire_system")
	payload.erase(SaveGameCodec.PAYLOAD_HASH_KEY)
	var marked: bool = false
	for row in payload.get("factions", []):
		if row is Dictionary and int(row.get("faction_id", -1)) == 0:
			row["chamber_pending_count"] = 1
			row["chamber_is_locked"] = true
			row["chamber_locked_remaining"] = 120
			row["chamber_state_locked_remaining"] = 120
			row["turret_burst_remaining"] = 120
			row["turret_burst_total"] = 120
			row["turret_burst_timer"] = 0.0
			row["turret_burst_index"] = 0
			row["turret_burst_last_reported_remaining"] = 120
			row["turret_burst_locked"] = true
			marked = true
	t.that(marked, "F2 legacy-save fixture marks faction 0")
	SaveFlowController._write_json_atomically(save_path, payload)
	_main._continue_saved_game()
	await _wait_restore()
	t.that(_main.runtime.fire_system == null, "F2 historical formal save stays on the legacy pipeline")
	var chamber = _main.runtime.chambers.get(0)
	t.that(chamber != null, "F2 legacy save restores the chamber")
	if chamber != null:
		t.that(bool(chamber.is_locked), "F2 historical locked chamber restores locked")
		var guard: int = 0
		while bool(chamber.is_locked) and guard < 2400:
			guard += 1
			await physics_frame
		t.that(not bool(chamber.is_locked), "F2 legacy unlock signal reaches the restored chamber")
	SaveFlowController._remove_if_exists(save_path)


func _test_stockpile_unit(t: TestAssert) -> void:
	var fs = FireSystemScript.new()
	fs.add(0, 100)
	t.that(not fs.is_stockpiling(0), "F2-C0 default policy is continuous fire")
	t.that(fs.draw(0), "F2-C0 continuous fire draws")
	t.that(not fs.set_reserve_target(0, 300), "F2-C0 rejects a target outside the allowed set")
	# Stockpile target 512: only fire above the floor may be drawn.
	var ts = FireSystemScript.new()
	ts.add(0, 1000)
	t.that(ts.set_reserve_target(0, 512), "F2-C0 reserve target 512 accepted")
	t.that(ts.is_stockpiling(0), "F2-C0 reserve target reports stockpiling")
	t.eq(ts.available(0), 488, "F2-C0 available = inventory - reserve target")
	var drawn_to_floor: int = 0
	while ts.draw(0):
		drawn_to_floor += 1
	t.eq(drawn_to_floor, 488, "F2-C0 turrets fire exactly down to the reserve target")
	t.eq(int(ts.inventory[0]), 512, "F2-C0 reserve target stays in the inventory")
	t.that(not ts.has_inventory(0), "F2-C0 no drawable fire at the reserve target")
	t.that(not ts.draw(0), "F2-C0 draw is refused at the reserve target")
	# Flood may spend the stockpile floor: plan is computed from total stock.
	t.eq(ts.flood_plan_amount(0), 153, "F2-C0 flood plans from the full inventory including the reserve")
	var cast: Dictionary = ts.cast_flood(0, 0.0, 1)
	t.that(bool(cast.get("ok", false)), "F2-C0 flood casts from the reserve")
	t.eq(ts.reserved(0), 153, "F2-C0 flood reserves 30% of the stockpile")
	t.eq(ts.available(0), 0, "F2-C0 large reserve target withholds the larger of target and cast reserve")
	# Withheld = max(target, cast reserve), never double-counted.
	var ts2 = FireSystemScript.new()
	ts2.add(0, 1000)
	ts2.cast_flood(0, 0.0, 1)
	t.eq(ts2.reserved(0), 300, "F2-C0 continuous cast reserves 300")
	t.eq(ts2.available(0), 700, "F2-C0 continuous mode withholds only the cast reserve")
	var mix = FireSystemScript.new()
	mix.add(0, 1000)
	mix.set_reserve_target(0, 256)
	mix.cast_flood(0, 0.0, 1)
	t.eq(mix.available(0), 700, "F2-C0 stockpile withholds max(target, cast reserve), not the sum")
	mix.set_reserve_target(0, 0)
	t.that(mix.draw(0), "F2-C0 switching back to continuous fire resumes draws")
	t.eq(mix.available(0), 699, "F2-C0 continuous fire withholds only the cast reserve after resume")
	# Save validation: v3 stores reserve_target; v2 stockpile bool and v1 still load.
	ts.set_reserve_target(2, 1024)
	var exported: Dictionary = ts.export_state()
	# F3 bump: version 4 adds aggregation_weight + emit_accum + flood_emit_budget.
	t.eq(int(exported.get("version", 0)), 4, "F3 exports save version 4")
	t.eq(int(exported.get("aggregation_weight", 0)), 1, "F3 default aggregation weight is 1")
	t.that(bool(FireSystemScript.validate_state(exported).get("ok", false)), "F3 v4 state validates")
	var restored = FireSystemScript.new()
	t.that(restored.import_state(exported), "F3 v4 state imports")
	t.eq(restored.get_reserve_target(0), 512, "F2-C0 restore keeps the reserve target 512")
	t.eq(restored.get_reserve_target(2), 1024, "F2-C0 restore keeps the reserve target 1024")
	t.eq(restored.get_aggregation_weight(), 1, "F3 v4 restore keeps aggregation weight 1")
	var v3: Dictionary = exported.duplicate(true)
	v3["version"] = 3
	v3.erase("aggregation_weight")
	for row in v3["factions"]:
		row.erase("emit_accum")
		row.erase("flood_emit_budget")
	t.that(bool(FireSystemScript.validate_state(v3).get("ok", false)), "F3 v3 state without F3 fields still validates")
	var imported_v3 = FireSystemScript.new()
	t.that(imported_v3.import_state(v3), "F3 v3 state imports")
	t.eq(imported_v3.get_aggregation_weight(), 1, "F3 historical v3 defaults to weight 1")
	t.eq(int(imported_v3.emit_accum[0]), 0, "F3 historical v3 defaults to zero accumulator")
	var v1: Dictionary = v3.duplicate(true)
	v1["version"] = 1
	for row in v1["factions"]:
		row.erase("reserve_target")
	t.that(bool(FireSystemScript.validate_state(v1).get("ok", false)), "F2-C0 v1 state without reserve_target validates")
	var imported_v1 = FireSystemScript.new()
	t.that(imported_v1.import_state(v1), "F2-C0 v1 state imports")
	t.eq(imported_v1.get_reserve_target(0), 0, "F2-C0 v1 state defaults to continuous fire")
	var v2: Dictionary = v1.duplicate(true)
	v2["version"] = 2
	for row in v2["factions"]:
		row.erase("reserve_target")
		row["stockpile"] = false
	v2["factions"][1]["stockpile"] = true
	t.that(bool(FireSystemScript.validate_state(v2).get("ok", false)), "F2-C0 v2 state with stockpile bool validates")
	var imported_v2 = FireSystemScript.new()
	t.that(imported_v2.import_state(v2), "F2-C0 v2 state imports")
	t.eq(imported_v2.get_reserve_target(1), GameConfig.FIRE_RESERVE_TARGET_DEFAULT, "F2-C0 v2 stockpile true maps to the default target")
	t.eq(imported_v2.get_reserve_target(0), 0, "F2-C0 v2 stockpile false maps to continuous fire")
	var bad_target: Dictionary = exported.duplicate(true)
	bad_target["factions"][0]["reserve_target"] = 300
	t.that(not bool(FireSystemScript.validate_state(bad_target).get("ok", true)), "F2-C0 validation rejects a target outside allowed options")
	var bad_type: Dictionary = exported.duplicate(true)
	bad_type["factions"][0]["reserve_target"] = "512"
	t.that(not bool(FireSystemScript.validate_state(bad_type).get("ok", true)), "F2-C0 validation rejects a non-int target")
	var bad_version: Dictionary = exported.duplicate(true)
	bad_version["version"] = 5
	t.that(not bool(FireSystemScript.validate_state(bad_version).get("ok", true)), "F2-C0 validation rejects an unknown version")


func _test_stockpile_integration(t: TestAssert) -> void:
	var ok: bool = await _start()
	t.that(ok, "F2-C0 formal match starts")
	if not ok:
		return
	var fs = _main.runtime.fire_system
	t.that(not _main.set_fire_policy(0, int(FactionAIState.Controller.HUMAN), true),
		"F2-C0 an AI faction rejects a human policy toggle")
	t.that(_main.set_fire_policy(0, int(FactionAIState.Controller.AI), true), "F2-C0 AI actor can set stockpile")
	t.eq(_main.get_faction_reserve_target(0), GameConfig.FIRE_RESERVE_TARGET_DEFAULT, "F2-C0 default reserve target applied")
	fs.add(0, 800)
	var drawn_before: int = int(fs.drawn_total[0])
	# The chamber keeps submitting small rounds while stockpiling, so the pool
	# hovers around the target (a new round raises it briefly above the target).
	var guard_settle: int = 0
	while int(fs.inventory[0]) > GameConfig.FIRE_RESERVE_TARGET_DEFAULT + 64 and guard_settle < 900:
		guard_settle += 1
		await physics_frame
	t.that(int(fs.drawn_total[0]) > drawn_before, "F2-C0 turrets fire on inventory above the reserve target")
	t.that(int(fs.inventory[0]) <= GameConfig.FIRE_RESERVE_TARGET_DEFAULT + 64, "F2-C0 turrets stop around the reserve target")
	t.that(int(fs.inventory[0]) >= GameConfig.FIRE_RESERVE_TARGET_DEFAULT, "F2-C0 reserve target is not spent by regular fire")
	# Flood may spend the reserve while stockpiling.
	var inventory_before_cast: int = int(fs.inventory[0])
	var cast: Dictionary = _main._request_fire_flood(0, int(FactionAIState.Controller.AI))
	t.that(bool(cast.get("ok", false)), "F2-C0 flood casts from the stockpile")
	var drawn_at_cast: int = int(fs.drawn_total[0])
	fs.tick(0.6, _main)
	fs.tick(0.6, _main)
	t.that(int(fs.flood_emitted_total[0]) > 0, "F2-C0 flood emits from stockpiled inventory")
	t.that(int(fs.inventory[0]) < inventory_before_cast, "F2-C0 flood consumes stockpiled fire")
	t.eq(int(fs.drawn_total[0]), drawn_at_cast, "F2-C0 regular fire stays above the reserve target during the cast")
	t.eq(fs.conservation_gap(0), 0, "F2-C0 conservation holds across reserve and flood")
	fs.cancel_flood(0)
	fs.flood_cooldown[0] = 0.0
	t.that(_main.set_fire_policy(0, int(FactionAIState.Controller.AI), false), "F2-C0 continuous fire can be restored")
	var guard_drain: int = 0
	while int(fs.inventory[0]) > 100 and guard_drain < 1800:
		guard_drain += 1
		await physics_frame
	t.that(int(fs.inventory[0]) <= 100, "F2-C0 turrets drain below the old reserve after switching to continuous")
	t.that(int(fs.drawn_total[0]) > drawn_at_cast, "F2-C0 draws resume after switching to continuous")
	t.eq(fs.conservation_gap(0), 0, "F2-C0 conservation holds after resume")


func _test_pool_ceiling(t: TestAssert) -> void:
	var pool = _main.runtime.bullet_pool
	var limit: int = GameConfig.get_max_active_bullets()
	var backup: Array = pool.active_bullets.duplicate()
	pool.active_bullets.clear()
	for i in range(limit):
		pool.active_bullets.append(null)
	var recycled_before: int = pool.recycled_bullets_total
	var bullet = pool.spawn_bullet(0, Vector2.ZERO, Vector2.RIGHT, _main.runtime.battlefield, {})
	t.that(bullet == null, "F2 pool refuses a shot at the active ceiling")
	t.eq(pool.active_bullets.size(), limit, "F2 pool does not recycle live bullets to make room")
	t.eq(pool.recycled_bullets_total, recycled_before, "F2 ceiling does not recycle anything")
	pool.active_bullets.clear()
	for b in backup:
		pool.active_bullets.append(b)


func _test_restore_roundtrip(t: TestAssert) -> void:
	var fs = FireSystemScript.new()
	fs.add(2, 500)
	fs.cast_flood(2, 1.25, 7)
	fs.flood_timer[2] = 0.4
	fs.tick(0.0, null)
	var exported: Dictionary = fs.export_state()
	var restored = FireSystemScript.new()
	t.that(bool(restored.import_state(exported)), "F2 fire state imports")
	t.eq(int(restored.inventory[2]), int(fs.inventory[2]), "F2 restore keeps the inventory")
	t.eq(bool(restored.flood_active[2]), bool(fs.flood_active[2]), "F2 restore keeps an active flood")
	t.eq(int(restored.flood_shots_left[2]), int(fs.flood_shots_left[2]), "F2 restore keeps the reserved shots")
	t.eq(int(restored.flood_wave_index[2]), int(fs.flood_wave_index[2]), "F2 restore keeps the wave index")
	t.that(is_equal_approx(float(restored.flood_base_angle[2]), float(fs.flood_base_angle[2])),
		"F2 restore keeps the fan centre")
	t.that(is_equal_approx(float(restored.flood_cooldown[2]), float(fs.flood_cooldown[2])),
		"F2 restore keeps the cooldown")
	var bad := {"factions": [{"inventory": -5}]}
	var rejected = FireSystemScript.new()
	rejected.import_state(bad)
	t.eq(int(rejected.inventory[0]), 0, "F2 import clamps a negative inventory")
