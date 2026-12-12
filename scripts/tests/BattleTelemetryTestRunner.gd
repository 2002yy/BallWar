extends SceneTree

# G5-A1: authority tick, bounded observation window, tri-state site probe,
# production-shot counting and the save/restore contract for AI input.
#
# The unit part exercises BattleTelemetry directly (no scene). The integration
# part runs a real Main so the tick boundary, pause/step behaviour and the
# observation hook are tested where they actually live.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[BattleTelemetryTest] authority tick, history window, shot counting, restore")
	_test_pure_telemetry(t)
	_test_pure_validation(t)
	await _test_tick_authority(t)
	await _test_snapshot_values(t)
	await _test_entity_identity(t)
	await _test_samples_and_phase(t)
	await _test_shot_counting(t)
	await _test_buildable_tristate(t)
	await _test_save_restore(t)
	await _test_performance(t)
	await _dispose_async(_main)
	_main = null
	await _flush(2)
	t.report("BattleTelemetryTest")
	quit(0 if t.failures.is_empty() else 1)


func _dispose(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.12).timeout
	_dispose(node)


func _make_main(grid_size: int = 40) -> Node2D:
	GameConfig.reset_runtime_defaults()
	var main: Node2D = MainScene.new()
	main.name = "BattleTelemetry_Main"
	main.selected_grid_size = grid_size
	main.selected_palette_name = "缁忓吀"
	main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 5
	main.selected_save_slot = 7
	main.match_seed = 20001
	return main


func _flush(frames: int = 3) -> void:
	for i in range(frames):
		await process_frame


func _start(t: TestAssert, grid_size: int = 40, development: bool = true) -> bool:
	paused = false
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND
	await _dispose_async(_main)
	_main = null
	await _flush(1)
	_main = _make_main(grid_size)
	get_root().add_child(_main)
	await _flush()
	var ok: bool
	if development:
		ok = _main.start_development_lab(grid_size)
	else:
		_main._start_game(grid_size, true, false)
		ok = _main.runtime != null and _main.runtime.battlefield != null
	t.that(ok, "G5A1 match starts (%d, development=%s)" % [grid_size, str(development)])
	await _flush(1)
	return ok


func _wait_ticks(target: int, max_frames: int = 4000) -> bool:
	var guard: int = 0
	while _main.match_tick < target and guard < max_frames:
		guard += 1
		await process_frame
	return _main.match_tick >= target


func _history_tick(source, target: int) -> int:
	var window: Dictionary = source.window_description()
	return int(window.get("to_tick", -1))


# --- pure telemetry -------------------------------------------------------

func _test_pure_telemetry(t: TestAssert) -> void:
	var telemetry := BattleTelemetry.new()
	telemetry.begin_match()
	t.eq(telemetry.last_sampled_tick, -1, "G5A1 fresh telemetry has no sample")
	t.eq(telemetry.production_shots(0), 0, "G5A1 fresh telemetry has no shots")
	t.that(not bool(telemetry.territory_delta(0).get("ok", true)), "G5A1 delta without history is not ok")
	t.that(not bool(telemetry.shots_delta(0).get("ok", true)), "G5A1 shot delta without history is not ok")

	t.that(not telemetry.record_sample(30, [1, 2, 3, 4]), "G5A1 off-phase sample is rejected")
	t.that(telemetry.record_sample(0, [10, 20, 30, 40]), "G5A1 tick 0 sample is accepted")
	t.that(not telemetry.record_sample(0, [9, 9, 9, 9]), "G5A1 duplicate sample is rejected")
	t.that(not telemetry.record_sample(-60, [9, 9, 9, 9]), "G5A1 negative sample is rejected")
	t.that(not telemetry.record_sample(60, [9, 9, 9, 9]), "G5A1 future sample is rejected")
	telemetry.note_tick(60)
	t.that(not telemetry.record_sample(60, [1, 2, 3]), "G5A1 wrong faction count is rejected")

	telemetry.note_production_shot(0)
	telemetry.note_production_shot(0)
	telemetry.note_production_shot(3)
	t.eq(telemetry.production_shots(0), 2, "G5A1 production shots accumulate")
	t.eq(telemetry.production_shots(3), 1, "G5A1 production shots stay per faction")

	t.that(telemetry.record_sample(60, [40, 20, 30, 40]), "G5A1 tick 60 sample is accepted")
	telemetry.note_tick(120)
	t.that(telemetry.record_sample(120, [70, 20, 30, 40]), "G5A1 tick 120 sample is accepted")
	telemetry.note_production_shot(0)
	telemetry.note_tick(180)
	t.that(telemetry.record_sample(180, [90, 20, 30, 40]), "G5A1 tick 180 sample is accepted")

	var territory_delta: Dictionary = telemetry.territory_delta(0)
	t.eq(int(territory_delta.get("value", 0)), 80, "G5A1 territory delta uses the sample window")
	t.eq(int(territory_delta.get("window_ticks", 0)), 180, "G5A1 partial window reports its real length")
	t.that(not bool(territory_delta.get("full", true)), "G5A1 short match is not a full 30s window")
	var shots_delta: Dictionary = telemetry.shots_delta(0)
	t.eq(int(shots_delta.get("value", 0)), 3, "G5A1 shot delta counts production spawns")

	# Fill exactly 30 seconds; the oldest sample must be evicted afterwards.
	for tick in range(240, 1801, 60):
		telemetry.note_tick(tick)
		telemetry.record_sample(tick, [tick, 0, 0, 0])
	t.eq(telemetry.sample_count(), BattleTelemetry.HISTORY_CAPACITY, "G5A1 history keeps 31 points")
	var full_window: Dictionary = telemetry.territory_delta(0)
	t.eq(int(full_window.get("window_ticks", 0)), 1800, "G5A1 full window is 1800 ticks")
	t.that(bool(full_window.get("full", false)), "G5A1 full window is flagged full")
	t.eq(int(full_window.get("value", 0)), 1790, "G5A1 full-window territory delta")
	telemetry.note_tick(1860)
	t.that(telemetry.record_sample(1860, [1, 0, 0, 0]), "G5A1 next sample after capacity")
	t.eq(telemetry.sample_count(), BattleTelemetry.HISTORY_CAPACITY, "G5A1 history stays bounded")
	var bounded: Dictionary = telemetry.territory_delta(0)
	t.eq(int(bounded.get("value", 0)), -39, "G5A1 bounded window still covers 30s")
	t.eq(int(bounded.get("window_ticks", 0)), 1800, "G5A1 bounded window length stays 1800")

	var exported: Dictionary = telemetry.export_state()
	var restored := BattleTelemetry.new()
	t.that(restored.import_state(exported), "G5A1 export/import round-trips")
	t.eq(_json(restored.window_description()), _json(telemetry.window_description()), "G5A1 round-trip keeps the window")
	t.eq(_json(restored.shots_delta(0)), _json(telemetry.shots_delta(0)), "G5A1 round-trip keeps shot deltas")
	t.eq(restored.production_shots(0), telemetry.production_shots(0), "G5A1 round-trip keeps counters")

	# Export and import must be copies, not aliases.
	exported["samples"][0]["territory"][0] = 999
	t.eq(int(telemetry.export_state()["samples"][0]["territory"][0]), 40, "G5A1 export is a copy")
	var external: Dictionary = telemetry.export_state()
	var imported := BattleTelemetry.new()
	t.that(imported.import_state(external), "G5A1 imports an external dictionary")
	external["production_shots"][0] = 0
	t.eq(imported.production_shots(0), telemetry.production_shots(0), "G5A1 import copies its input")

	# Buildable probe cache is not history and is not carried across a restore.
	telemetry.set_buildable(0, int(BattleTelemetry.Buildable.AVAILABLE))
	t.eq(telemetry.buildable(0), int(BattleTelemetry.Buildable.AVAILABLE), "G5A1 buildable cache stores a probe")
	var fresh_import := BattleTelemetry.new()
	t.that(fresh_import.import_state(telemetry.export_state()), "G5A1 reimports state")
	t.eq(fresh_import.buildable(0), int(BattleTelemetry.Buildable.UNKNOWN), "G5A1 restore resets the probe cache")


func _valid_block() -> Dictionary:
	var telemetry := BattleTelemetry.new()
	telemetry.begin_match()
	telemetry.note_production_shot(0)
	telemetry.record_sample(0, [10, 20, 30, 40])
	telemetry.note_production_shot(1)
	telemetry.note_tick(60)
	telemetry.record_sample(60, [11, 21, 30, 40])
	telemetry.note_tick(75)
	return telemetry.export_state()


func _test_pure_validation(t: TestAssert) -> void:
	var base: Dictionary = _valid_block()
	t.that(bool(BattleTelemetry.validate_state(base).get("ok", false)), "G5A1 valid block validates")

	var wrong_version: Dictionary = base.duplicate(true)
	wrong_version["version"] = 0
	t.that(not bool(BattleTelemetry.validate_state(wrong_version).get("ok", true)), "G5A1 wrong version is rejected")

	var negative_tick: Dictionary = base.duplicate(true)
	negative_tick["tick"] = -1
	t.that(not bool(BattleTelemetry.validate_state(negative_tick).get("ok", true)), "G5A1 negative tick is rejected")

	var null_tick: Dictionary = base.duplicate(true)
	null_tick["tick"] = null
	t.that(not bool(BattleTelemetry.validate_state(null_tick).get("ok", true)), "G5A1 null tick is rejected")

	var float_tick: Dictionary = base.duplicate(true)
	float_tick["tick"] = 75.0
	t.that(not bool(BattleTelemetry.validate_state(float_tick).get("ok", true)), "G5A1 float tick is rejected")

	var off_phase: Dictionary = base.duplicate(true)
	off_phase["samples"][1]["tick"] = 61
	off_phase["last_sampled_tick"] = 61
	t.that(not bool(BattleTelemetry.validate_state(off_phase).get("ok", true)), "G5A1 off-phase sample is rejected")

	var too_many: Dictionary = base.duplicate(true)
	too_many["samples"] = []
	for index in range(BattleTelemetry.HISTORY_CAPACITY + 1):
		too_many["samples"].append({"tick": index * 60, "territory": [0, 0, 0, 0], "shots": [0, 0, 0, 0]})
	too_many["last_sampled_tick"] = BattleTelemetry.HISTORY_CAPACITY * 60
	too_many["tick"] = BattleTelemetry.HISTORY_CAPACITY * 60
	too_many["history_floor_tick"] = 0
	t.that(not bool(BattleTelemetry.validate_state(too_many).get("ok", true)), "G5A1 oversized history is rejected")

	var regression: Dictionary = base.duplicate(true)
	regression["samples"][1]["shots"] = [0, 0, 0, 0]
	regression["samples"][0]["shots"] = [1, 0, 0, 0]
	t.that(not bool(BattleTelemetry.validate_state(regression).get("ok", true)), "G5A1 shot regression is rejected")

	var above_counter: Dictionary = base.duplicate(true)
	above_counter["production_shots"] = [0, 0, 0, 0]
	t.that(not bool(BattleTelemetry.validate_state(above_counter).get("ok", true)), "G5A1 sample above counter is rejected")

	var last_mismatch: Dictionary = base.duplicate(true)
	last_mismatch["last_sampled_tick"] = 120
	t.that(not bool(BattleTelemetry.validate_state(last_mismatch).get("ok", true)), "G5A1 last sample mismatch is rejected")

	var bad_floor: Dictionary = base.duplicate(true)
	bad_floor["history_floor_tick"] = 120
	t.that(not bool(BattleTelemetry.validate_state(bad_floor).get("ok", true)), "G5A1 floor after first sample is rejected")

	var hole: Dictionary = base.duplicate(true)
	hole["samples"][1]["tick"] = 120
	hole["last_sampled_tick"] = 120
	hole["tick"] = 120
	t.that(not bool(BattleTelemetry.validate_state(hole).get("ok", true)), "G5A1 missing middle sample is rejected")

	var stale: Dictionary = base.duplicate(true)
	stale["tick"] = 120
	t.that(not bool(BattleTelemetry.validate_state(stale).get("ok", true)), "G5A1 stale newest sample is rejected")

	var bool_shot: Dictionary = base.duplicate(true)
	bool_shot["production_shots"][0] = true
	t.that(not bool(BattleTelemetry.validate_state(bool_shot).get("ok", true)), "G5A1 bool counter is rejected")

	var malformed: BattleTelemetry = BattleTelemetry.new()
	t.that(not malformed.import_state({"version": 1}), "G5A1 truncated block is rejected")


# --- Main integration ----------------------------------------------------

func _test_tick_authority(t: TestAssert) -> void:
	await _start(t, 20)
	# Sample on the physics boundary: a render frame is not one simulation step,
	# so comparing tick deltas across process frames is phase-sensitive. Both the
	# baseline and the endpoint are read right after a physics step begins.
	await physics_frame
	var tick_a: int = _main.match_tick
	var frames_a: int = Engine.get_physics_frames()
	for i in range(20):
		await physics_frame
	var tick_b: int = _main.match_tick
	var frames_b: int = Engine.get_physics_frames()
	t.eq(tick_b - tick_a, frames_b - frames_a, "G5A1 tick advances once per simulation step")
	t.gte(tick_b, 10, "G5A1 tick reached a plausible value")

	# Pause is not simulated time.
	paused = true
	var paused_tick: int = _main.match_tick
	var paused_sample: int = _main.runtime.telemetry.last_sampled_tick
	for i in range(5):
		await process_frame
	t.eq(_main.match_tick, paused_tick, "G5A1 paused match does not advance the tick")
	t.eq(_main.runtime.telemetry.last_sampled_tick, paused_sample, "G5A1 pause records no history")

	# Single step: exactly one tick, through the same clock the debug panel uses.
	var stepper := MatchClock.new(self)
	stepper.request_step()
	var guard: int = 0
	while guard < 600 and (_main.match_tick == paused_tick or not paused):
		guard += 1
		await process_frame
	t.eq(_main.match_tick, paused_tick + 1, "G5A1 a single step advances exactly one tick")
	stepper.cancel_step()
	paused = false
	await _flush(2)

	# Speed changes the wall-clock rate, not the tick per step.
	var clock := MatchClock.new(self)
	clock.set_speed(5)
	await physics_frame
	var fast_tick: int = _main.match_tick
	var fast_frames: int = Engine.get_physics_frames()
	for i in range(20):
		await physics_frame
	t.eq(_main.match_tick - fast_tick, Engine.get_physics_frames() - fast_frames, "G5A1 5x speed keeps one tick per step")
	clock.set_speed(1)
	await _flush(2)
	t.eq(int(Engine.physics_ticks_per_second), MatchClock.TICKS_PER_SECOND, "G5A1 speed reset restores the clock")

	# Game over is not simulated time.
	_main.is_game_over = true
	var over_tick: int = _main.match_tick
	var over_sample: int = _main.runtime.telemetry.last_sampled_tick
	for i in range(4):
		await process_frame
	t.eq(_main.match_tick, over_tick, "G5A1 game over does not advance the tick")
	t.eq(_main.runtime.telemetry.last_sampled_tick, over_sample, "G5A1 game over observation is stable")
	_main.is_game_over = false


func _test_snapshot_values(t: TestAssert) -> void:
	await _start(t, 20)
	var snapshot: BattleSnapshot = _main.battle_snapshot()
	t.eq(snapshot.faction_count(), 4, "G5A1 snapshot has four factions")
	t.eq(snapshot.tick, _main.match_tick, "G5A1 snapshot reports the authority tick")
	t.eq(snapshot.grid_size, 20, "G5A1 snapshot reports the grid")
	t.eq(snapshot.total_cells, 400, "G5A1 snapshot reports the cell count")
	var blue: Dictionary = snapshot.faction(0)
	t.that(bool(blue.get("alive", false)), "G5A1 fresh faction is alive")
	t.gt(int(blue.get("primary_health", 0)), 0, "G5A1 fresh primary has health")
	t.eq(int(blue.get("mode", -1)), int(DevelopmentState.Mode.PRODUCTION), "G5A1 development mode is visible")
	t.eq(int(blue.get("add_ball_price", 0)), 80, "G5A1 snapshot reads the live add-ball price")
	t.eq(int(blue.get("lucky_blast_price", 0)), 70, "G5A1 snapshot reads the live blast price")
	t.eq(int(blue.get("shots_total", -1)), 0, "G5A1 fresh snapshot has zero shots")
	t.eq(int(blue.get("max_control_balls", 0)), 8, "G5A1 snapshot exposes the ball cap")
	t.that(float(blue.get("territory_ratio", 1.0)) <= 1.0, "G5A1 territory ratio is a fraction")
	t.that(blue.has("is_locked") and blue.has("locked_remaining"), "G5A1 lock state and count are separate")
	t.that(not bool(blue.get("is_locked", true)), "G5A1 fresh chamber is not locked")
	t.eq(int(blue.get("locked_remaining", -1)), 0, "G5A1 fresh chamber has no locked shots")
	t.gt(int(blue.get("next_turret_id", 0)), 0, "G5A1 snapshot names the next firing turret")
	t.gt(int(blue.get("health_max_total", 0)), 0, "G5A1 snapshot reports max health of live turrets")

	# The public faction list is copied, not a live handle.
	var listed: Array = snapshot.factions_copy()
	listed[0]["territory_cells"] = 123456
	t.neq(int(snapshot.faction(0).get("territory_cells", 0)), 123456, "G5A1 factions_copy returns a copy")

	# Consumers must not be able to reach the observer through a snapshot.
	blue["territory_cells"] = 999999
	t.neq(int(snapshot.faction(0).get("territory_cells", 0)), 999999, "G5A1 snapshot faction() returns a copy")

	# Capture is read-only: no owner, account or RNG change.
	var field: Battlefield = _main.runtime.battlefield
	var counts_before: Array = _main._battle_territory_counts()
	var rng_before: Array = _main.runtime.match_random.serialize_states()
	var blast_before: String = _main.runtime.development.blast_state_text()
	for i in range(8):
		_main.battle_snapshot()
	t.eq(_json(_main._battle_territory_counts()), _json(counts_before), "G5A1 snapshot does not change territory")
	t.eq(_json(_main.runtime.match_random.serialize_states()), _json(rng_before), "G5A1 snapshot draws no RNG")
	t.eq(_main.runtime.development.blast_state_text(), blast_before, "G5A1 snapshot does not touch the economy")
	t.eq(_json(field.owner_counts), _json(field.count_cells_by_team()), "G5A1 owner counts stay consistent")

	# Classic matches expose no development mode but still produce values.
	await _start(t, 20, false)
	var classic: BattleSnapshot = _main.battle_snapshot()
	t.eq(int(classic.faction(0).get("mode", 0)), -1, "G5A1 classic snapshot has no development mode")
	t.eq(int(classic.faction(0).get("add_ball_price", 1)), 0, "G5A1 classic snapshot has no AI price")
	t.that(bool(classic.faction(0).get("alive", false)), "G5A1 classic snapshot still reports factions")


func _test_entity_identity(t: TestAssert) -> void:
	await _start(t, 20)
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G5A1 identity fixture enters construction")
	t.that(bool(_main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [50, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	})), "G5A1 identity fixture imports")
	_main._apply_development_derived(0)
	var cell: Vector2i = _main._find_default_construction_cell(0)
	t.that(_main._try_build_auxiliary(0, cell), "G5A1 identity fixture builds the auxiliary")
	var primary: Turret = _main.runtime.turrets[0]
	var aux: Turret = _main.runtime.combat_turrets.get(_main.runtime.development.auxiliary_id(0))
	t.that(aux != null and is_instance_valid(aux), "G5A1 identity fixture has a stable auxiliary id")
	if aux == null:
		return
	primary.take_damage(primary.health)
	var snapshot: BattleSnapshot = _main.battle_snapshot()
	var blue: Dictionary = snapshot.faction(0)
	t.that(bool(blue.get("alive", false)), "G5A1 faction survives on its auxiliary")
	t.eq(int(blue.get("live_turrets", 0)), 1, "G5A1 live count follows the stable roster")
	t.eq(int(blue.get("primary_health", -1)), 0, "G5A1 dead primary reports zero health")
	t.eq(int(blue.get("aux_health", 0)), int(aux.health), "G5A1 auxiliary health uses its entity id")
	t.eq(int(blue.get("health_total", -1)), int(aux.health), "G5A1 health total follows live entities")
	t.gt(int(blue.get("aux_id", 0)), 4, "G5A1 auxiliary id stays above the primary range")


func _test_samples_and_phase(t: TestAssert) -> void:
	await _start(t, 20)
	paused = false
	t.that(await _wait_ticks(130), "G5A1 match reached 130 ticks")
	var telemetry: BattleTelemetry = _main.runtime.telemetry
	t.eq(telemetry.last_sampled_tick, 120, "G5A1 samples land on exact second boundaries")
	t.eq(telemetry.sample_count(), 3, "G5A1 three boundary samples at 120 ticks")
	var window: Dictionary = telemetry.window_description()
	t.eq(int(window.get("window_ticks", 0)), 120, "G5A1 young match reports the available window")
	t.that(not bool(window.get("full", true)), "G5A1 young match is not a full window")
	var delta: Dictionary = telemetry.territory_delta(0)
	t.that(bool(delta.get("ok", false)), "G5A1 young match still has a usable delta")
	t.that(not bool(delta.get("full", true)), "G5A1 young delta is flagged partial")
	t.eq(int(delta.get("window_ticks", 0)), 120, "G5A1 young delta reports 120 ticks")

	# No duplicate history while the world stands still.
	paused = true
	for i in range(4):
		await process_frame
	t.eq(telemetry.last_sampled_tick, 120, "G5A1 paused world adds no duplicate sample")
	paused = false


func _test_shot_counting(t: TestAssert) -> void:
	await _start(t, 20)
	var telemetry: BattleTelemetry = _main.runtime.telemetry
	var field: Battlefield = _main.runtime.battlefield
	var pool = _main.runtime.bullet_pool
	var launch: Dictionary = _clear_launch_point(_main.runtime.turrets[0], _main.runtime.turrets.values())
	t.that(not launch.is_empty(), "G5A1 finds a clear launch point")
	if launch.is_empty():
		return
	var before: int = telemetry.production_shots(0)
	var bullet = pool.spawn_bullet(0, launch["start"], launch["dir"], field, _main.runtime.turrets)
	t.that(bullet != null, "G5A1 production spawn succeeded")
	t.eq(telemetry.production_shots(0), before + 1, "G5A1 production spawn is counted")
	t.eq(telemetry.production_shots(1), 0, "G5A1 other factions are not credited")

	var states: Array = SaveGameCodec.collect_bullet_states(pool)
	t.gte(states.size(), 1, "G5A1 bullet state can be collected")
	var restored_count: int = telemetry.production_shots(0)
	var restored = pool.spawn_bullet_from_state(states[0], field, _main.runtime.turrets)
	t.that(restored != null, "G5A1 bullet restore spawn succeeded")
	t.eq(telemetry.production_shots(0), restored_count, "G5A1 restored bullets are not counted as new fire")


func _test_buildable_tristate(t: TestAssert) -> void:
	await _start(t, 20)
	var telemetry: BattleTelemetry = _main.runtime.telemetry
	t.eq(telemetry.buildable(0), int(BattleTelemetry.Buildable.UNKNOWN), "G5A1 site probe starts unknown")
	t.that(_main.set_development_mode(0, int(DevelopmentState.Mode.CONSTRUCTION)), "G5A1 enters construction")
	t.that(bool(_main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [50, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	})), "G5A1 construction fixture imports")
	_main._apply_development_derived(0)
	t.eq(telemetry.buildable(0), int(BattleTelemetry.Buildable.UNKNOWN), "G5A1 site probe is unknown before a query")
	var query: Dictionary = _main.query_buildable_site(0)
	t.eq(int(query.get("state", -1)), int(BattleTelemetry.Buildable.AVAILABLE), "G5A1 query reports an available site")
	t.that(Vector2i(query.get("cell", Vector2i(-1, -1))).x >= 0, "G5A1 query returns a concrete cell")
	t.eq(telemetry.buildable(0), int(BattleTelemetry.Buildable.AVAILABLE), "G5A1 query updates the probe cache")
	t.that(_main._try_build_auxiliary(0, query.get("cell", Vector2i(-1, -1))), "G5A1 the queried site builds")
	t.eq(telemetry.buildable(0), int(BattleTelemetry.Buildable.UNKNOWN), "G5A1 a build invalidates the probe cache")

	# No own territory -> an actual scan finds nothing and says so.
	var field: Battlefield = _main.runtime.battlefield
	for x in range(field.grid_size):
		for y in range(field.grid_size):
			field.owners[x][y] = 1
	field.rebuild_owner_counts()
	_main.runtime.development.import_state({
		"modes": [int(DevelopmentState.Mode.CONSTRUCTION), 0, 0, 0],
		"reserve_balances": [0, 0, 0, 0],
		"material_balances": [50, 0, 0, 0],
		"auxiliary_ids": [0, 0, 0, 0],
		"blast_state": "12345",
		"add_ball_price": 80,
		"lucky_blast_price": 70,
	})
	_main._apply_development_derived(0)
	var empty_query: Dictionary = _main.query_buildable_site(0)
	t.eq(int(empty_query.get("state", -1)), int(BattleTelemetry.Buildable.UNAVAILABLE), "G5A1 empty territory reports unavailable")
	t.that(not bool(empty_query.get("ok", true)), "G5A1 unavailable query is not ok")


func _test_save_restore(t: TestAssert) -> void:
	await _start(t, 20)
	t.that(await _wait_ticks(140), "G5A1 restore fixture reached 140 ticks")
	var telemetry: BattleTelemetry = _main.runtime.telemetry
	t.that(bool(_main._save_game_progress().get("ok", false)), "G5A1 save succeeds")
	var cut_export: Dictionary = telemetry.export_state()
	var cut_delta: Dictionary = telemetry.territory_delta(0)
	var cut_shots: Dictionary = telemetry.shots_delta(0)
	var save_path: String = _main._get_save_path(7)
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(save_path)
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	t.that(payload.has("match_tick"), "G5A1 payload carries match_tick")
	t.that(payload.has("battle_telemetry"), "G5A1 payload carries battle_telemetry")
	t.eq(int(payload.get("match_tick", -1)), int(payload.get("battle_telemetry", {}).get("tick", -2)), "G5A1 payload tick agrees with telemetry")
	var valid: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not valid.has("_invalid_reason"), "G5A1 saved payload validates")

	# Mutation cases must be rejected, not silently repaired.
	var bad_version: Dictionary = payload.duplicate(true)
	bad_version["battle_telemetry"]["version"] = 2
	t.that(SaveGameCodec.validate_save_data(bad_version).has("_invalid_reason"), "G5A1 bad telemetry version is rejected")
	var bad_tick: Dictionary = payload.duplicate(true)
	bad_tick["match_tick"] = int(bad_tick["match_tick"]) + 60
	t.that(SaveGameCodec.validate_save_data(bad_tick).has("_invalid_reason"), "G5A1 tick mismatch is rejected")
	var bad_sample: Dictionary = payload.duplicate(true)
	bad_sample["battle_telemetry"]["samples"][0]["tick"] = 1
	t.that(SaveGameCodec.validate_save_data(bad_sample).has("_invalid_reason"), "G5A1 off-phase saved sample is rejected")
	var bad_shots: Dictionary = payload.duplicate(true)
	bad_shots["battle_telemetry"]["production_shots"][0] = -1
	t.that(SaveGameCodec.validate_save_data(bad_shots).has("_invalid_reason"), "G5A1 negative saved counter is rejected")
	var bad_territory: Dictionary = payload.duplicate(true)
	bad_territory["battle_telemetry"]["samples"][0]["territory"][0] = 401
	t.that(SaveGameCodec.validate_save_data(bad_territory).has("_invalid_reason"), "G5A1 territory beyond the grid is rejected")
	var bad_total: Dictionary = payload.duplicate(true)
	for index in range(4):
		bad_total["battle_telemetry"]["samples"][0]["territory"][index] = 101
	t.that(SaveGameCodec.validate_save_data(bad_total).has("_invalid_reason"), "G5A1 territory total beyond the grid is rejected")
	var bad_time: Dictionary = payload.duplicate(true)
	bad_time["match_tick"] = int(bad_time["match_tick"]) + 6
	bad_time["battle_telemetry"]["tick"] = int(bad_time["battle_telemetry"]["tick"]) + 6
	t.that(SaveGameCodec.validate_save_data(bad_time).has("_invalid_reason"), "G5A1 tick/elapsed disagreement is rejected")
	var bad_type: Dictionary = payload.duplicate(true)
	bad_type["battle_telemetry"]["tick"] = str(bad_type["battle_telemetry"]["tick"])
	t.that(SaveGameCodec.validate_save_data(bad_type).has("_invalid_reason"), "G5A1 string saved tick is rejected")

	# Pre-A1 saves have neither field and must still validate.
	var legacy: Dictionary = payload.duplicate(true)
	legacy.erase("battle_telemetry")
	legacy.erase("match_tick")
	t.that(not SaveGameCodec.validate_save_data(legacy).has("_invalid_reason"), "G5A1 legacy payload without telemetry validates")
	var tick_only: Dictionary = payload.duplicate(true)
	tick_only.erase("battle_telemetry")
	t.that(SaveGameCodec.validate_save_data(tick_only).has("_invalid_reason"), "G5A1 tick without a window is rejected")
	var window_only: Dictionary = payload.duplicate(true)
	window_only.erase("match_tick")
	t.that(SaveGameCodec.validate_save_data(window_only).has("_invalid_reason"), "G5A1 window without a tick is rejected")

	# Cold restore in a new Main.
	await _dispose_async(_main)
	_main = null
	await _flush(1)
	_main = _make_main(20)
	get_root().add_child(_main)
	await _flush()
	_main._continue_saved_game()
	_main.match_seed = 20001
	# Capture the restored state at the exact restore boundary, before the
	# barrier is lifted and the match advances again.
	var restored_tick: int = _main.match_tick
	var restored_export: Dictionary = {}
	var restored_territory: Dictionary = {}
	var restored_shots: Dictionary = {}
	var restored_count: int = -1
	if _main.runtime != null and _main.runtime.telemetry != null:
		restored_export = _main.runtime.telemetry.export_state()
		restored_territory = _main.runtime.telemetry.territory_delta(0)
		restored_shots = _main.runtime.telemetry.shots_delta(0)
		restored_count = _main.runtime.telemetry.sample_count()
	var guard: int = 0
	while guard < 900:
		guard += 1
		if _main.runtime != null and _main.runtime.battlefield != null and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame
	await _flush(2)

	t.that(_main.runtime.telemetry != null, "G5A1 restore created telemetry")
	t.eq(restored_tick, int(cut_export.get("tick", -1)), "G5A1 restore keeps the authority tick")
	t.eq(_json(restored_export), _json(cut_export), "G5A1 restore reproduces the exact window state")
	t.eq(_json(restored_territory), _json(cut_delta), "G5A1 restored territory delta matches the cut")
	t.eq(_json(restored_shots), _json(cut_shots), "G5A1 restored shot delta matches the cut")
	t.eq(restored_count, (cut_export.get("samples", []) as Array).size(), "G5A1 restored sample count matches")

	# Continue the restored match and make sure the window keeps advancing on the
	# same phase instead of restarting at zero.
	var restored_start_tick: int = _main.match_tick
	t.that(await _wait_ticks(restored_start_tick + 120), "G5A1 restored match advanced 120 ticks")
	var after: Dictionary = _main.runtime.telemetry.window_description()
	t.eq(int(after.get("to_tick", -1)) % 60, 0, "G5A1 restored sampling keeps the original phase")
	t.gt(int(after.get("to_tick", -1)), int(cut_export.get("last_sampled_tick", -1)), "G5A1 restored window advanced")

	# Legacy restore boundary: no block -> derive the tick, never fabricate history.
	_main.game_elapsed_time = 12.5
	var legacy_ok: bool = _main._restore_battle_telemetry({})
	t.that(legacy_ok, "G5A1 legacy restore boundary accepts an old payload")
	t.eq(_main.match_tick, 750, "G5A1 legacy restore derives the tick from elapsed time")
	t.eq(_main.runtime.telemetry.sample_count(), 0, "G5A1 legacy restore invents no history")
	t.that(not bool(_main.runtime.telemetry.territory_delta(0).get("ok", true)), "G5A1 legacy window is unavailable until observed")
	var fresh_window: Dictionary = _main.runtime.telemetry.window_description()
	t.eq(int(fresh_window.get("floor_tick", -1)), 750, "G5A1 legacy observation starts at the restore tick")


func _test_performance(t: TestAssert) -> void:
	await _start(t, 40)
	var samples: Array = []
	for i in range(200):
		var started: int = Time.get_ticks_usec()
		_main.battle_snapshot()
		samples.append(Time.get_ticks_usec() - started)
	var summary: Dictionary = _perf_summary(samples)
	print("[Perf] snapshot 40x40 mean=%.3fms p95=%.3fms max=%.3fms" % [
		float(summary["mean_us"]) / 1000.0, float(summary["p95_us"]) / 1000.0, float(summary["max_us"]) / 1000.0
	])
	t.that(float(summary["mean_us"]) < 1000.0, "G5A1 snapshot mean stays under the 1ms budget")
	var sample_us: Array = []
	for i in range(200):
		var next_tick: int = _main.runtime.telemetry.last_sampled_tick + 60
		_main.runtime.telemetry.note_tick(next_tick)
		var started: int = Time.get_ticks_usec()
		_main.runtime.telemetry.record_sample(next_tick, [1, 2, 3, 4])
		sample_us.append(Time.get_ticks_usec() - started)
	var sample_summary: Dictionary = _perf_summary(sample_us)
	print("[Perf] record_sample mean=%.3fms p95=%.3fms max=%.3fms" % [
		float(sample_summary["mean_us"]) / 1000.0, float(sample_summary["p95_us"]) / 1000.0, float(sample_summary["max_us"]) / 1000.0
	])

	await _start(t, 60)
	var large: Array = []
	for i in range(100):
		var started: int = Time.get_ticks_usec()
		_main.battle_snapshot()
		large.append(Time.get_ticks_usec() - started)
	var large_summary: Dictionary = _perf_summary(large)
	print("[Perf] snapshot 60x60 mean=%.3fms p95=%.3fms max=%.3fms" % [
		float(large_summary["mean_us"]) / 1000.0, float(large_summary["p95_us"]) / 1000.0, float(large_summary["max_us"]) / 1000.0
	])
	t.that(float(large_summary["mean_us"]) < 1000.0, "G5A1 60x60 snapshot mean stays under the 1ms budget")


func _json(value) -> String:
	return JSON.stringify(value, "", true, true)


func _perf_summary(values: Array) -> Dictionary:
	var sorted_values: Array = values.duplicate()
	sorted_values.sort()
	var total: int = 0
	for value in sorted_values:
		total += int(value)
	var p95_index: int = clampi(int(ceil(float(sorted_values.size()) * 0.95)) - 1, 0, sorted_values.size() - 1)
	return {
		"mean_us": float(total) / float(sorted_values.size()),
		"p95_us": float(sorted_values[p95_index]),
		"max_us": float(sorted_values[sorted_values.size() - 1]),
	}


# Copied from the existing gameplay tests: find a starting point and direction
# from a turret that does not immediately hit another turret.
func _clear_launch_point(turret, all_turrets: Array) -> Dictionary:
	var field: Battlefield = _main.runtime.battlefield
	if turret == null or not is_instance_valid(turret):
		return {}
	var base: Vector2 = field.to_local(turret.global_position)
	for angle_index in range(16):
		var angle: float = TAU * float(angle_index) / 16.0
		var direction: Vector2 = Vector2.RIGHT.rotated(angle)
		var start: Vector2 = base + direction * (GameConfig.TURRET_RADIUS + 20.0)
		var clear: bool = true
		for other in all_turrets:
			if other == null or not is_instance_valid(other):
				continue
			var other_local: Vector2 = field.to_local(other.global_position)
			var projected: float = (other_local - start).dot(direction)
			if projected < 0.0 or projected > 120.0:
				continue
			var closest: Vector2 = start + direction * projected
			if closest.distance_to(other_local) < GameConfig.TURRET_RADIUS + 6.0:
				clear = false
				break
		if clear:
			return {"start": field.to_global(start), "dir": direction}
	return {}
