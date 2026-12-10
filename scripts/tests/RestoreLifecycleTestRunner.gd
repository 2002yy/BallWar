extends SceneTree

# T2.2-C1-H: restore lifecycle through the real production entry points.
# Every case starts from a real save file written by Main._save_game_progress,
# then continues through Main._continue_saved_game and the restore barrier.

const MainScene = preload("res://scripts/Main.gd")
const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const Fixtures = preload("res://scripts/tests/TestFixtures.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const Layouts = preload("res://scripts/FortressLayouts.gd")

const SAVE_PATH: String = "user://ballwar_save_slot_1.save"

var _assert: TestAssert


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	_assert = TestAssert.new()
	print("[RestoreLifecycleTest] real save -> menu -> restore barrier")
	_cleanup_all()

	await _test_multi_batch_cross_quality()
	_cleanup_all()

	await _test_low_and_medium_capacity_chain()
	_cleanup_all()

	await _test_restore_interruptions()
	_cleanup_all()

	await _test_pause_and_single_step()
	_cleanup_all()

	await _test_game_over_restore()
	_cleanup_all()

	await _test_event_presentation_resume()
	_cleanup_all()

	await _test_multi_turret_lab()
	_cleanup_all()
	await _flush(8)

	await _test_fortress_with_multi_turrets()
	_cleanup_all()
	await _flush(8)

	await _test_fortress_lab()
	_cleanup_all()
	await _flush(8)

	await _test_fortress_layouts()
	_cleanup_all()
	await _flush(8)

	_assert.report("RestoreLifecycleTest")
	quit(0 if _assert.failures.is_empty() else 1)


func _cleanup_all() -> void:
	GameConfig.reset_runtime_defaults()
	paused = false
	_remove_if_exists(ProjectSettings.globalize_path("user://menu_preferences.json"))
	for slot in range(1, 6):
		for suffix in ["", ".bak", ".tmp", ".json"]:
			_remove_if_exists(ProjectSettings.globalize_path("user://ballwar_save_slot_%d.save%s" % [slot, suffix]))
			_remove_if_exists(ProjectSettings.globalize_path("user://ballwar_save_slot_%d.json" % slot))
	_remove_if_exists(ProjectSettings.globalize_path("user://ballwar_save.json"))


func _remove_if_exists(path: String) -> void:
	if FileAccess.file_exists(path):
		DirAccess.remove_absolute(path)


func _make_main(quality_name: String = GameConfig.QUALITY_MEDIUM) -> Node2D:
	GameConfig.reset_runtime_defaults()
	var main: Node2D = MainScene.new()
	main.name = "RestoreLifecycle_Main"
	main.selected_grid_size = 20
	main.selected_palette_name = "经典"
	main.selected_quality_name = quality_name
	main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	main.selected_time_limit_minutes = 5
	main.selected_save_slot = 1
	GameConfig.set_palette_by_name("经典")
	GameConfig.set_quality_by_name(quality_name)
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	GameConfig.set_time_limit_minutes(5)
	return main


func _add_and_start(main: Node2D, grid_size: int = 20) -> void:
	get_root().add_child(main)
	main._start_game(grid_size, true, false)
	await _flush()


func _flush(frames: int = 3) -> void:
	for i in range(frames):
		await process_frame


func _check_classic_turret_bindings(main: Node2D, label: String) -> void:
	var roster: TurretRoster = main.runtime.turret_roster
	_assert.that(roster != null, "%s: real match binds turret roster" % label)
	if roster == null:
		return
	_assert.eq(roster.next_id(), 5, "%s: next entity ID follows four classic IDs" % label)
	for faction_id in range(4):
		var turret = main.runtime.turrets.get(faction_id)
		_assert.that(is_instance_valid(turret) and roster.entity(faction_id + 1) == turret, "%s: faction %d maps to stable entity" % [label, faction_id])
	_assert.eq(roster.live_factions(), [0, 1, 2, 3], "%s: all four factions initially live" % label)


func _spawn_bullets(main: Node2D, count: int) -> void:
	var pool = main.runtime.bullet_pool
	var battlefield = main.runtime.battlefield
	if pool == null or battlefield == null:
		return
	var map_size: float = float(battlefield.grid_size) * float(battlefield.cell_size)
	for i in range(count):
		var column: int = i % 78
		var row: int = int(i / 78) % 78
		var x: float = 2.0 + (float(column) / 78.0) * maxf(map_size - 4.0, 1.0)
		var y: float = 2.0 + (float(row) / 78.0) * maxf(map_size - 4.0, 1.0)
		var angle: float = float(i) * 0.37
		var bullet = pool.spawn_bullet(
			i % 4,
			battlefield.to_global(Vector2(x, y)),
			Vector2(cos(angle), sin(angle)),
			battlefield,
			main.runtime.turrets
		)
		if bullet != null:
			bullet.age = 1.0 + float(i % 17) * 0.01
			bullet.turret_hit_check_timer = float(i % 6) * 0.01


func _states_by_serial(states: Array) -> Dictionary:
	var result: Dictionary = {}
	for state in states:
		if state is Dictionary:
			result[int(state.get("spawn_serial", -1))] = state
	return result


func _state_bytes(state: Dictionary, key: String) -> String:
	return var_to_bytes(state.get(key, null)).hex_encode()


func _file_bytes(path: String) -> String:
	if not FileAccess.file_exists(path):
		return ""
	return FileAccess.get_file_as_bytes(path).hex_encode()


func _make_saved_battle(main: Node2D, bullet_count: int) -> Dictionary:
	await _add_and_start(main, 20)
	_spawn_bullets(main, bullet_count)
	main.game_elapsed_time = 123.5
	# Synthetic time jump: restart the observation window at the new tick rather
	# than claiming 123 seconds of history that never ran.
	main.match_tick = int(round(123.5 * 60.0))
	if main.runtime.telemetry != null:
		main.runtime.telemetry.begin_at(main.match_tick)
	main._sync_chamber_game_elapsed_time()
	for faction_id in main.runtime.chambers.keys():
		var chamber = main.runtime.chambers[faction_id]
		if chamber != null and is_instance_valid(chamber):
			chamber.pending_count = 7 + int(faction_id)
			chamber.chamber_state.pending_count = 7 + int(faction_id)
	for faction_id in main.runtime.turrets.keys():
		var turret = main.runtime.turrets[faction_id]
		if turret != null and is_instance_valid(turret):
			turret.health = maxi(1, int(turret.health) - 3)
	var event_controller = main.runtime.event_controller
	if event_controller != null and is_instance_valid(event_controller):
		event_controller.next_event_time_left = 42.5
		event_controller.current_event_interval = 77.0
		event_controller.reroll_count = 1
		event_controller.last_event_faction = GameConfig.Faction.GREEN
		event_controller.last_event_effect = EventRouletteController.EFFECT_X2

	var saved_states: Array = SaveGameCodec.collect_bullet_states(main.runtime.bullet_pool)
	var pending_before: Dictionary = {}
	for faction_id in main.runtime.chambers.keys():
		var chamber = main.runtime.chambers[faction_id]
		pending_before[faction_id] = int(chamber.pending_count) if chamber != null and is_instance_valid(chamber) else -1
	var health_before: Dictionary = {}
	for faction_id in main.runtime.turrets.keys():
		var turret = main.runtime.turrets[faction_id]
		health_before[faction_id] = int(turret.health) if turret != null and is_instance_valid(turret) else -1
	var save_result: Dictionary = main._save_game_progress()
	_assert.that(bool(save_result.get("ok", false)), "save: %d bullets written through the production path" % bullet_count)
	return {
		"states": saved_states,
		"elapsed": main.game_elapsed_time,
		"pending": pending_before,
		"health": health_before,
		"event_next": event_controller.next_event_time_left if event_controller != null and is_instance_valid(event_controller) else 0.0,
		"event_interval": event_controller.current_event_interval if event_controller != null and is_instance_valid(event_controller) else 0.0,
		"event_reroll": int(event_controller.reroll_count) if event_controller != null and is_instance_valid(event_controller) else 0,
	}


func _continue_from_menu(main: Node2D, menu_quality: String) -> void:
	main.selected_quality_name = menu_quality
	GameConfig.set_quality_by_name(menu_quality)
	main.selected_save_slot = 1
	main._continue_saved_game()


func _wait_for_restore(main: Node2D, max_frames: int = 2000) -> Dictionary:
	var release_snapshot: Dictionary = {}
	var frames: int = 0
	while bool(main._restore_barrier_active) and frames < max_frames:
		if main.bullet_restore_queue.pending_count() == 0 and release_snapshot.is_empty():
			release_snapshot = {
				"frames": frames,
				"elapsed": main.game_elapsed_time,
				"frozen": main.is_simulation_frozen(),
				"lift_pending": bool(main._restore_barrier_lift_pending),
				"batches": int(main.restore_batches_completed),
				"created": int(main.restore_bullets_created),
			}
		await physics_frame
		frames += 1
	return release_snapshot


# ---------------------------------------------------------------------------
# 1. 6000 in-flight bullets, high-quality save, low-quality menu.
#    Must cross many batches and stay frozen until every bullet exists.
# ---------------------------------------------------------------------------
func _test_multi_batch_cross_quality() -> void:
	print("  [C1H] 6000 bullets: high-quality save -> low-quality menu -> restore")
	var main: Node2D = _make_main(GameConfig.QUALITY_HIGH)
	var saved: Dictionary = await _make_saved_battle(main, 6000)
	var saved_map: Dictionary = _states_by_serial(saved["states"])
	_assert.eq(saved_map.size(), 6000, "saved state count is 6000")
	_check_classic_turret_bindings(main, "before save exit")

	main._save_and_exit_to_menu()
	await _flush()
	_continue_from_menu(main, GameConfig.QUALITY_LOW)

	_assert.that(bool(main._restore_barrier_active), "continue starts in RESTORING")
	_assert.eq(int(main.bullet_restore_queue.pending_count()), 6000, "all 6000 states are queued before the first batch")
	_check_classic_turret_bindings(main, "restoring")
	_assert.eq(int(main.restore_bullets_created), 0, "no bullet exists before the first restore frame")
	_assert.that(main.is_simulation_frozen(), "simulation is frozen at RESTORING")

	var release: Dictionary = await _wait_for_restore(main)
	_assert.that(not release.is_empty(), "RELEASE_PENDING snapshot was observed")
	_assert.that(bool(release.get("lift_pending", false)), "release snapshot is in RELEASE_PENDING")
	_assert.that(bool(release.get("frozen", false)), "simulation stays frozen in RELEASE_PENDING")
	_assert.eq(str(GameConfig.get_quality_name()), GameConfig.QUALITY_HIGH, "continue restores the save's high-quality runtime config")
	_assert.eq(int(release.get("created", 0)), 6000, "every saved bullet was created through the queue")
	_assert.gte(int(release.get("batches", 0)), 3, "restore crossed at least three batches")
	_assert.that(not bool(main.is_simulation_frozen()), "barrier released after the final batch")
	_check_classic_turret_bindings(main, "after barrier release")

	var pool = main.runtime.bullet_pool
	_assert.eq(int(pool.get_active_count()), 6000, "active bullet count is 6000 before the first tick")
	_assert.eq(int(pool.step_order.size()), 6000, "step_order holds all 6000 bullets")
	var serials: Array = []
	for bullet in pool.step_order:
		if bullet != null and is_instance_valid(bullet) and bullet.is_active:
			serials.append(int(bullet.spawn_serial))
	_assert.eq(serials.size(), 6000, "step_order has 6000 live entries")
	var ascending: bool = true
	for i in range(1, serials.size()):
		if int(serials[i]) <= int(serials[i - 1]):
			ascending = false
			break
	_assert.that(ascending, "step_order is strictly ascending by spawn_serial")
	_assert.eq(int(serials[0]) if not serials.is_empty() else -1, 1, "first restored serial is 1")
	_assert.eq(int(serials[serials.size() - 1]) if not serials.is_empty() else -1, 6000, "last restored serial is 6000")
	_assert.eq(int(pool.next_spawn_serial), 6001, "next_spawn_serial continues after the saved set")

	var restored_map: Dictionary = _states_by_serial(SaveGameCodec.collect_bullet_states(pool))
	_assert.eq(restored_map.size(), 6000, "restored state count is 6000")
	var direction_mismatches: int = 0
	var age_mismatches: int = 0
	var timer_mismatches: int = 0
	var cell_mismatches: int = 0
	var position_mismatches: int = 0
	var missing_mismatches: int = 0
	for serial in saved_map.keys():
		if not restored_map.has(serial):
			missing_mismatches += 1
			continue
		var expected: Dictionary = saved_map[serial]
		var actual: Dictionary = restored_map[serial]
		if _state_bytes(expected, "direction") != _state_bytes(actual, "direction"):
			direction_mismatches += 1
		if _state_bytes(expected, "age") != _state_bytes(actual, "age"):
			age_mismatches += 1
		if _state_bytes(expected, "turret_hit_check_timer") != _state_bytes(actual, "turret_hit_check_timer"):
			timer_mismatches += 1
		if _state_bytes(expected, "last_cell") != _state_bytes(actual, "last_cell"):
			cell_mismatches += 1
		if _state_bytes(expected, "position") != _state_bytes(actual, "position"):
			position_mismatches += 1
	_assert.eq(missing_mismatches, 0, "every saved serial was restored")
	_assert.eq(direction_mismatches, 0, "direction is bit-exact for all 6000")
	_assert.eq(age_mismatches, 0, "age is bit-exact for all 6000")
	_assert.eq(timer_mismatches, 0, "turret hit timer is bit-exact for all 6000")
	_assert.eq(cell_mismatches, 0, "last_cell is bit-exact for all 6000")
	_assert.eq(position_mismatches, 0, "local position is bit-exact for all 6000")

	_assert.eq(float(release.get("elapsed", -1.0)), float(saved["elapsed"]), "game time did not advance inside the barrier")
	for faction_id in saved["pending"].keys():
		var chamber = main.runtime.chambers.get(faction_id, null)
		_assert.eq(int(chamber.pending_count) if chamber != null and is_instance_valid(chamber) else -1,
			int(saved["pending"][faction_id]), "chamber %d pending did not advance" % int(faction_id))
	for faction_id in saved["health"].keys():
		var turret = main.runtime.turrets.get(faction_id, null)
		_assert.eq(int(turret.health) if turret != null and is_instance_valid(turret) else -1,
			int(saved["health"][faction_id]), "turret %d health did not advance" % int(faction_id))
	var ec = main.runtime.event_controller
	_assert.eq(float(ec.next_event_time_left), float(saved["event_next"]), "event countdown did not advance inside the barrier")
	_assert.eq(float(ec.current_event_interval), float(saved["event_interval"]), "event interval did not advance inside the barrier")
	_assert.eq(int(ec.reroll_count), int(saved["event_reroll"]), "reroll count did not advance inside the barrier")

	await _flush(3)
	_assert.that(main.game_elapsed_time > float(saved["elapsed"]), "simulation advances only after the barrier release")

	Fixtures.cleanup_node(main)
	await _flush(8)


# ---------------------------------------------------------------------------
# 1b. The other two production capacities: 1800 (low) and 2800 (medium).
#     Both must restore every bullet, not just pass validation.
# ---------------------------------------------------------------------------
func _test_low_and_medium_capacity_chain() -> void:
	print("  [C1H] 1800 low / 2800 medium: full restore chain")
	var cases: Array = [
		{"count": 1800, "quality": GameConfig.QUALITY_LOW},
		{"count": 2800, "quality": GameConfig.QUALITY_MEDIUM},
	]
	for entry in cases:
		var count: int = int(entry["count"])
		var quality_name: String = str(entry["quality"])
		var main: Node2D = _make_main(quality_name)
		await _make_saved_battle(main, count)
		main._save_and_exit_to_menu()
		await _flush()
		_continue_from_menu(main, GameConfig.QUALITY_LOW)
		_assert.that(bool(main._restore_barrier_active), "%d-bullet restore starts frozen" % count)
		var release: Dictionary = await _wait_for_restore(main)
		_assert.that(not release.is_empty(), "%d-bullet restore reaches RELEASE_PENDING" % count)
		_assert.eq(str(GameConfig.get_quality_name()), quality_name, "%d-bullet save keeps its quality" % count)
		var pool = main.runtime.bullet_pool
		_assert.eq(int(pool.get_active_count()), count, "%d bullets restored" % count)
		_assert.eq(int(pool.step_order.size()), count, "%d step_order entries" % count)
		_assert.eq(int(release.get("created", 0)), count, "%d bullets created through the queue" % count)
		_assert.gte(int(release.get("batches", 0)), 3, "%d-bullet restore crosses three batches" % count)
		_assert.eq(int(pool.next_spawn_serial), count + 1, "%d-bullet next_spawn_serial continues" % count)
		var first_serial: int = -1
		var last_serial: int = -1
		for bullet in pool.step_order:
			if bullet != null and is_instance_valid(bullet) and bullet.is_active:
				if first_serial < 0:
					first_serial = int(bullet.spawn_serial)
				last_serial = int(bullet.spawn_serial)
		_assert.eq(first_serial, 1, "%d-bullet first serial" % count)
		_assert.eq(last_serial, count, "%d-bullet last serial" % count)
		Fixtures.cleanup_node(main)
		await _flush()
		_cleanup_all()


# ---------------------------------------------------------------------------
# 2. Exit/restart during restore: in-flight save is refused, queued release
#    callbacks must not touch the next match.
# ---------------------------------------------------------------------------
func _test_restore_interruptions() -> void:
	print("  [C1H] exit/restart during restore")
	var main: Node2D = _make_main(GameConfig.QUALITY_MEDIUM)
	await _make_saved_battle(main, 600)
	main._save_and_exit_to_menu()
	await _flush()
	var bytes_before: String = _file_bytes(SAVE_PATH)
	_assert.that(bytes_before != "", "save file exists before the interruption")

	_continue_from_menu(main, GameConfig.QUALITY_LOW)
	_assert.that(bool(main._restore_barrier_active), "restore is still running before exit")
	_assert.gt(int(main.bullet_restore_queue.pending_count()), 0, "batches remain when the exit starts")
	var blocked: Dictionary = main._save_game_progress()
	_assert.that(not bool(blocked.get("ok", true)), "saving during restore is refused")
	_assert.that(str(blocked.get("error_message", "")).contains("恢复"), "refusal explains the incomplete restore")

	main._save_and_exit_to_menu()
	await _flush(4)
	_assert.eq(_file_bytes(SAVE_PATH), bytes_before, "incomplete restore did not overwrite the valid save")
	_assert.that(not bool(main._restore_barrier_active), "exit clears the barrier")
	_assert.that(main.runtime.battlefield == null, "exit frees the restoring match")
	_assert.that(main.runtime.turret_roster == null, "exit clears turret identity bindings")
	_assert.that(not main.is_simulation_frozen(), "menu is not frozen by the stale barrier")
	var status_label = main.menu_status_label
	_assert.that(status_label != null and is_instance_valid(status_label) and str(status_label.text).contains("恢复"),
		"menu explains that the incomplete restore was not saved")

	main._start_game(20, true, false)
	await _flush(3)
	_assert.that(main.game_elapsed_time > 0.0, "new match after exit advances normally")
	_assert.that(not main.is_simulation_frozen(), "stale release did not freeze the new match")

	# Restart straight from the restoring match.
	_continue_from_menu(main, GameConfig.QUALITY_LOW)
	_assert.that(bool(main._restore_barrier_active), "second restore is running before restart")
	main._start_game(20, true, false)
	await _flush(4)
	_assert.that(not bool(main._restore_barrier_active), "restart clears the restoring barrier")
	_assert.eq(int(main.bullet_restore_queue.pending_count()), 0, "restart clears the restore backlog")
	_assert.that(not main.is_simulation_frozen(), "new match after restart is not frozen")
	_assert.eq(int(main.game_layer.process_mode), int(Node.PROCESS_MODE_PAUSABLE), "new layer runs PAUSABLE, not DISABLED")
	await _flush(3)
	_assert.that(main.game_elapsed_time > 0.0, "new match after restart advances normally")
	_check_classic_turret_bindings(main, "new world after interrupted restore")

	Fixtures.cleanup_node(main)
	await _flush()


# ---------------------------------------------------------------------------
# 3. Pause/resume and DEV-SPEED single-step while the barrier is active.
# ---------------------------------------------------------------------------
func _test_pause_and_single_step() -> void:
	print("  [C1H] pause/resume and single-step during restore")
	var main: Node2D = _make_main(GameConfig.QUALITY_MEDIUM)
	var saved: Dictionary = await _make_saved_battle(main, 600)
	main._save_and_exit_to_menu()
	await _flush()

	_continue_from_menu(main, GameConfig.QUALITY_LOW)
	_assert.that(bool(main._restore_barrier_active), "restore running before the pause")
	paused = true
	_assert.eq(float(main.game_elapsed_time), float(saved["elapsed"]), "pause does not advance before the barrier completes")
	var release: Dictionary = await _wait_for_restore(main)
	_assert.that(not release.is_empty(), "restore completes while paused")
	_assert.that(main.is_simulation_frozen(), "paused tree stays frozen after the barrier release")
	_assert.eq(float(main.game_elapsed_time), float(saved["elapsed"]), "no tick was consumed by the restore frames")

	paused = false
	await _flush(3)
	_assert.that(not main.is_simulation_frozen(), "resume unfreezes the match")
	_assert.that(main.game_elapsed_time > float(saved["elapsed"]), "simulation advances after resume")

	# Single-step through MatchClock's pause boundary.
	var second_elapsed: float = main.game_elapsed_time
	main._save_and_exit_to_menu()
	await _flush()
	_continue_from_menu(main, GameConfig.QUALITY_LOW)
	_assert.that(bool(main._restore_barrier_active), "restore running before the single step")
	paused = true
	var owns_clock: bool = main.dev_speed == null
	var clock: MatchClock = main.dev_speed.clock if main.dev_speed != null else MatchClock.new(self)
	clock.request_step()
	await clock.step_completed
	_assert.eq(float(main.game_elapsed_time), second_elapsed, "single step did not advance the frozen restore")
	release = await _wait_for_restore(main)
	_assert.that(not release.is_empty(), "restore completes under the single-step pause")
	_assert.that(bool(paused), "the single step re-pauses after one tick")
	_assert.eq(float(main.game_elapsed_time), second_elapsed, "restore still consumed no game tick")

	clock.request_step()
	await clock.step_completed
	_assert.that(bool(paused), "second single step re-pauses")
	var delta: float = main.game_elapsed_time - second_elapsed
	_assert.that(absf(delta - MatchClock.STEP_SECONDS) < 0.000001, "one single step advances exactly one tick")
	clock.cancel_step()
	if owns_clock:
		clock.reset()
	paused = false

	Fixtures.cleanup_node(main)
	await _flush()


# ---------------------------------------------------------------------------
# 4. Game-over save continues as a finished match without advancing.
# ---------------------------------------------------------------------------
func _test_game_over_restore() -> void:
	print("  [C1H] game-over save restore")
	var main: Node2D = _make_main(GameConfig.QUALITY_MEDIUM)
	await _add_and_start(main, 20)
	_spawn_bullets(main, 40)
	main.game_elapsed_time = 88.25
	main.match_tick = int(round(88.25 * 60.0))
	if main.runtime.telemetry != null:
		main.runtime.telemetry.begin_at(main.match_tick)
	main.is_game_over = true
	var winner_label = main._hud_ref("winner_label")
	if winner_label != null and is_instance_valid(winner_label):
		winner_label.text = "蓝方胜利"
	var save_result: Dictionary = main._save_game_progress()
	_assert.that(bool(save_result.get("ok", false)), "game-over save succeeded")
	var saved_elapsed: float = main.game_elapsed_time

	main._save_and_exit_to_menu()
	await _flush()
	_continue_from_menu(main, GameConfig.QUALITY_LOW)
	var release: Dictionary = await _wait_for_restore(main)
	_assert.that(not release.is_empty(), "game-over restore completes")
	_assert.that(main.is_game_over, "continue restores the finished state")
	_assert.eq(int(main.runtime.bullet_pool.get_active_count()), 40, "game-over snapshot keeps its bullets")
	await _flush(4)
	_assert.eq(float(main.game_elapsed_time), saved_elapsed, "finished match does not tick after continue")

	Fixtures.cleanup_node(main)
	await _flush()


# ---------------------------------------------------------------------------
# 5. Save while an event is presenting, continue with the remaining time.
#    The view may replay, but it must not change when the effect applies and
#    must not leave an overlay behind.
# ---------------------------------------------------------------------------
func _test_event_presentation_resume() -> void:
	print("  [C1H] event presentation mid-save -> continue")
	var main: Node2D = _make_main(GameConfig.QUALITY_MEDIUM)
	await _add_and_start(main, 20)
	var ec = main.runtime.event_controller
	_assert.that(ec != null and is_instance_valid(ec), "event controller exists")
	if ec == null or not is_instance_valid(ec):
		Fixtures.cleanup_node(main)
		return

	for attempt in range(12):
		ec.random_source.seed = 7000 + attempt
		ec._start_event_round()
		if ec.is_presenting_event:
			break
	_assert.that(ec.is_presenting_event, "a real event round is presenting")
	if not ec.is_presenting_event:
		Fixtures.cleanup_node(main)
		return

	ec._presentation_time_left = 0.30
	var pending_before: Dictionary = ec._pending_simulation_state()
	var save_result: Dictionary = main._save_game_progress()
	_assert.that(bool(save_result.get("ok", false)), "save during event presentation succeeded")
	var elapsed_before: float = main.game_elapsed_time

	main._save_and_exit_to_menu()
	await _flush()
	_continue_from_menu(main, GameConfig.QUALITY_LOW)
	var ec2 = main.runtime.event_controller
	var finished_count: Array = [0]
	var on_finished = func(_payload: Dictionary) -> void:
		finished_count[0] += 1
	ec2.event_round_finished.connect(on_finished)

	_assert.that(ec2.is_presenting_event, "continue restores the presenting flag")
	_assert.that(float(ec2._presentation_time_left) > 0.0 and float(ec2._presentation_time_left) <= 0.31, "continue keeps the saved remaining time, not the full animation")
	_assert.eq(str(ec2._pending_simulation_state()), str(pending_before), "pending faction/effect/sequence survive the save")

	var release: Dictionary = await _wait_for_restore(main)
	_assert.that(not release.is_empty(), "event restore barrier completes")
	_assert.that(ec2.is_presenting_event, "event does not apply inside the barrier")

	var guard: int = 0
	while ec2.is_presenting_event and guard < 600:
		await process_frame
		guard += 1
	_assert.that(not ec2.is_presenting_event, "event applies after the saved remaining time")
	_assert.eq(int(finished_count[0]), 1, "event round finished exactly once")
	var view = main.runtime.event_view
	if view != null and is_instance_valid(view):
		_assert.that(not bool(view.visible), "no overlay is left after the event finishes")
		_assert.that(not bool(view._is_playing), "view animation stopped after the event finishes")
	await _flush(4)
	_assert.that(main.game_elapsed_time > elapsed_before, "simulation is not blocked after the event")
	_assert.that(float(ec2.next_event_time_left) > 0.0, "no duplicate event was scheduled immediately")

	Fixtures.cleanup_node(main)
	await _flush()


# G2-B2: run the real Main lab entry in the isolated runner profile.
func _test_multi_turret_lab() -> void:
	var main: Node2D = _make_main()
	await _add_and_start(main, 20)
	var original_save: Dictionary = main._save_game_progress()
	_assert.that(bool(original_save.get("ok", false)), "classic save exists before lab")
	_assert.that(bool(main._save_game_progress().get("ok", false)), "second classic save creates backup")
	var bytes_before: String = _file_bytes(SAVE_PATH)
	var backup_before: String = _file_bytes(SAVE_PATH + ".bak")
	_assert.that(not bytes_before.is_empty() and not backup_before.is_empty(), "classic slot and backup bytes available")
	_assert.that(not main.start_multi_turret_lab(10), "lab rejects overlapping small layout")
	_assert.that(main.start_multi_turret_lab(20), "real Main multi-turret lab starts")
	_assert.eq(GameConfig.get_time_limit_minutes(), 5, "production menu minimum stays 5 minutes")
	_assert.eq(GameConfig.get_time_limit_seconds(), 60.0, "lab match uses the 60-second override")
	var roster: TurretRoster = main.runtime.turret_roster
	var pool: BulletPool = main.runtime.bullet_pool
	_assert.eq(main.runtime.combat_turrets.size(), 8, "four primaries and four auxiliaries")
	_assert.eq(roster.next_id(), 9, "eight stable identities")
	_assert.eq(roster.live_ids(0), [1, 5], "blue entity membership")
	_assert.eq(_file_bytes(SAVE_PATH), bytes_before, "opening lab did not delete classic slot")
	var primary: Turret = roster.entity(1)
	var auxiliary: Turret = roster.entity(5)
	var chamber: ControlChamber = main.runtime.chambers[0]
	var enemy_aux: Turret = roster.entity(6)
	_assert.that(primary != null and auxiliary != null and enemy_aux != null, "actual turret nodes present")
	if primary == null or auxiliary == null or enemy_aux == null:
		Fixtures.cleanup_node(main)
		await _flush()
		return
	_assert.eq(auxiliary.max_health, ceili(float(primary.max_health) / 2.0), "auxiliary half health prototype")
	_assert.that(auxiliary.sweep_random != primary.sweep_random, "independent sweep stream")
	_assert.that(auxiliary.all_turrets.has(8) and primary.all_turrets.has(8), "shared live entity target map")
	var red_card: Control = main.runtime.ui_runtime["top_bar_segments"][1]
	var switcher: Button = red_card.get_node("SwitchNextTurret")
	var route_label: Label = main.runtime.ui_runtime["top_bar_state_labels"][1]
	switcher.pressed.emit()
	_assert.that(enemy_aux.shows_next_volley and not roster.entity(2).shows_next_volley, "board marker follows selected turret")
	main._on_scores_changed(main.current_score_counts)
	_assert.that(route_label.text.contains("副炮"), "score refresh preserves selected route")
	main._on_chamber_release_requested(1, 3, main.runtime.chambers[1])
	_assert.eq(enemy_aux.burst_remaining, 3, "card sends next batch to selected auxiliary")
	switcher.pressed.emit()
	_assert.eq(enemy_aux.burst_remaining, 3, "switching during burst preserves current batch")
	switcher.pressed.emit()
	enemy_aux.cancel_burst()
	chamber.chamber_state.pending_count = 10
	chamber.pending_count = 10
	chamber._on_right_gate(chamber.balls[0])
	_assert.that(chamber.linked_turret == primary and primary.burst_remaining == 10 and auxiliary.burst_remaining == 0, "first batch goes to primary")
	main._on_chamber_release_requested(0, 99, chamber)
	_assert.eq(primary.burst_remaining, 10, "duplicate release does not add a burst")
	_assert.eq(pool.get_tracked_queue_total(), 10, "one queue after duplicate release")
	primary.cancel_burst()
	chamber.chamber_state.pending_count = 7
	chamber.pending_count = 7
	chamber._on_right_gate(chamber.balls[0])
	_assert.that(chamber.linked_turret == auxiliary and auxiliary.burst_remaining == 7, "second batch goes to auxiliary")
	primary.burst_progress.emit(0, 3)
	primary.burst_lock_changed.emit(0, false)
	_assert.that(chamber.is_locked and chamber.locked_remaining == 7, "inactive primary progress and unlock cannot alter active chamber")
	primary.burst_progress.emit(0, 0)
	primary.take_damage(primary.health)
	_assert.that(not chamber.is_damaged and chamber.linked_turret == auxiliary and chamber.is_locked, "primary destroyed during auxiliary burst leaves chamber intact")
	_assert.that(main.runtime.turrets[0] == auxiliary and not main.is_game_over, "living representative survives for event and HUD")
	_assert.that(main.runtime.event_controller.turrets[0] == auxiliary, "event controller observes living representative")
	auxiliary._physics_process(MatchClock.STEP_SECONDS)
	_assert.that(pool.get_active_count() > 0 and auxiliary.burst_remaining < 7, "auxiliary really fires after primary dies")
	auxiliary.cancel_burst()
	chamber.chamber_state.pending_count = 4
	chamber.pending_count = 4
	chamber._on_right_gate(chamber.balls[0])
	_assert.that(chamber.linked_turret == auxiliary and auxiliary.burst_remaining == 4, "survivor receives future batches")
	auxiliary.take_damage(auxiliary.health)
	_assert.that(chamber.is_damaged and roster.live_ids(0).is_empty(), "last entity destroyed eliminates blue")
	var red_chamber: ControlChamber = main.runtime.chambers[1]
	var red_primary: Turret = roster.entity(2)
	main._on_chamber_release_requested(1, 5, red_chamber)
	red_primary.take_damage(red_primary.health)
	_assert.that(not red_chamber.is_damaged and not red_chamber.is_locked and red_chamber.linked_turret == enemy_aux, "active primary death unlocks and relinks surviving chamber")
	_assert.eq(enemy_aux.burst_remaining, 0, "destroyed queue not duplicated or silently transferred")
	main._on_chamber_release_requested(1, 5, red_chamber)
	_assert.eq(enemy_aux.burst_remaining, 5, "next red batch goes to survivor")
	main._on_chamber_release_requested(2, 6, main.runtime.chambers[2])
	main._finish_with_winner(3, "lab test")
	for turret in main.runtime.combat_turrets.values():
		_assert.eq(int(turret.burst_remaining), 0, "terminal state clears every entity queue")
	_assert.eq(pool.get_tracked_queue_total(), 0, "terminal state clears aggregate queue")
	main.selected_save_slot = 5
	var lab_save: Dictionary = main._save_game_progress()
	_assert.that(bool(lab_save.get("ok", false)), "lab save now succeeds with the multi-entity schema")
	main._save_and_exit_to_menu()
	await _flush()
	_assert.eq(_file_bytes(SAVE_PATH), bytes_before, "lab exit preserves classic slot bytes")
	_assert.eq(_file_bytes(SAVE_PATH + ".bak"), backup_before, "lab exit preserves backup bytes")
	_assert.that(not main.runtime.multi_turret_lab and main.runtime.combat_turrets.is_empty(), "lab state cleared on exit")
	_assert.eq(GameConfig.get_time_limit_seconds(), 300.0, "lab time override cleared on exit")
	main.selected_save_slot = 1
	_continue_from_menu(main, GameConfig.QUALITY_MEDIUM)
	await _wait_for_restore(main)
	_assert.that(not main.runtime.multi_turret_lab and main.runtime.turret_roster.next_id() == 5, "classic continue has only four original entities")
	Fixtures.cleanup_node(main)
	await _flush()


# G2-C: the real Main fortress entry keeps classic saves and scoring intact.
# G2-C C07: eight real turrets attack the fortress. Experimental config only;
# no new production menu. The manual tick loop pins bullets spawned this frame
# to "already spawned" so they advance in the same loop.
func _test_fortress_with_multi_turrets() -> void:
	var main: Node2D = _make_main()
	# This fixture must not depend on the random default seed: a run with no
	# fortress contact would fail the C07 assertion for reasons unrelated to the
	# code under test. 20001 is the fixed seed used by the G2-D baselines.
	main.match_seed = 20001
	get_root().add_child(main)
	await _flush()
	_assert.that(main.start_multi_turret_lab(40), "C07 eight-turret lab starts for fortress")
	# Deterministic fixture: do not let engine frames advance the match between
	# start and the manual loop. The loop below drives every turret and the pool
	# explicitly, so the tick count is exactly 600 regardless of frame pacing.
	var bf = main.runtime.battlefield
	# B1 is the frozen production layout and sits on the real front line, so the
	# eight-turret volleys reliably reach it. The legacy centre layout did not:
	# its walls sit behind the kill line and the hit count depended on timing.
	var specs: Array = Layouts.specs("B1", 40)
	var terrain := FortressTerrain.new(40, bf.cell_size, false, [], specs)
	var clear: bool = true
	for turret in main.runtime.combat_turrets.values():
		if turret == null or not is_instance_valid(turret):
			continue
		if not terrain.has_turret_clearance(bf.to_local(turret.global_position), GameConfig.TURRET_RADIUS):
			clear = false
	_assert.that(clear, "C07 every turret has wall clearance")
	_assert.that(bf.attach_fortress(terrain), "C07 fortress attaches to eight-turret battlefield")
	var pool = main.runtime.bullet_pool
	for chamber in main.runtime.chambers.values():
		if chamber != null and is_instance_valid(chamber):
			chamber.set_physics_process(false)
	for turret in main.runtime.combat_turrets.values():
		if turret != null and is_instance_valid(turret):
			turret.set_physics_process(false)
	pool.clear_active()
	var step: float = MatchClock.STEP_SECONDS
	for tick in range(600):
		if tick % 120 == 0:
			for faction_id in main.runtime.chambers.keys():
				var chamber = main.runtime.chambers[faction_id]
				if chamber != null and is_instance_valid(chamber) and not chamber.is_locked:
					main._on_chamber_release_requested(faction_id, 8, chamber)
		for turret in main.runtime.combat_turrets.values():
			if turret != null and is_instance_valid(turret) and not turret.is_destroyed:
				turret._physics_process(step)
		var frame: int = Engine.get_physics_frames()
		for bullet in pool.get_active_bullets():
			if bullet.spawn_frame == frame:
				bullet.spawn_frame = -1
		pool.step_controlled(step)
	var events: int = int(terrain.total_reflections) + int(terrain.total_absorbed)
	_assert.gt(events, 0, "C07 eight turrets actually hit the fortress")
	_assert.eq(terrain.wall_count(), 4, "C07 four walls remain authoritative")
	_assert.eq(main.runtime.combat_turrets.size(), 8, "C07 eight entities remain tracked")
	var total: int = 0
	for faction_id in [0, 1, 2, 3]:
		total += int(bf.owner_counts[faction_id])
	_assert.eq(total, 40 * 40, "C07 denominator stays grid²")
	bf.detach_fortress()
	main._finish_with_winner(0, "C07")
	Fixtures.cleanup_node(main)
	await _flush()


func _test_fortress_lab() -> void:
	var main: Node2D = _make_main()
	await _add_and_start(main, 20)
	_assert.that(main.runtime.battlefield.fortress == null, "classic start has no fortress layer")
	_assert.that(not main.runtime.fortress_lab, "classic start is not a fortress lab")
	var original_save: Dictionary = main._save_game_progress()
	_assert.that(bool(original_save.get("ok", false)), "classic save exists before fortress lab")
	_assert.that(bool(main._save_game_progress().get("ok", false)), "second classic save creates backup")
	var bytes_before: String = _file_bytes(SAVE_PATH)
	var backup_before: String = _file_bytes(SAVE_PATH + ".bak")
	_assert.that(not main.start_fortress_lab(10), "fortress lab rejects overlapping small layout")
	_assert.that(main.start_fortress_lab(20), "real Main fortress lab starts")
	var terrain = main.runtime.battlefield.fortress
	_assert.that(terrain != null and bool(terrain.is_valid_layout()), "fortress terrain attached")
	if terrain == null:
		Fixtures.cleanup_node(main)
		await _flush()
		return
	_assert.eq(main.runtime.turrets.size(), 4, "fortress match keeps the classic four turrets")
	_assert.eq(terrain.wall_count(), 4, "four walls on the board")
	_assert.that(terrain.is_wall_breakable(2) and terrain.is_wall_breakable(3), "diagonal pair is breakable")
	_assert.that(not terrain.is_wall_breakable(1) and not terrain.is_wall_breakable(4), "the other pair is permanent")
	var counts_before: Dictionary = main.runtime.battlefield.owner_counts.duplicate()
	var flat_before: Array = _owners_flat(main.runtime.battlefield)
	terrain.damage_wall(2, 1)
	_assert.eq(main.runtime.battlefield.owner_counts, counts_before, "wall damage leaves territory counts alone")
	_assert.eq(_owners_flat(main.runtime.battlefield), flat_before, "wall damage leaves owners alone")
	_assert.eq(terrain.wall_hp(2), FortressTerrain.WALL_HEALTH - 1, "wall HP drops by one")
	main.selected_save_slot = 5
	var lab_save: Dictionary = main._save_game_progress()
	_assert.that(bool(lab_save.get("ok", false)), "fortress lab save now succeeds with the multi-entity schema")
	main._save_and_exit_to_menu()
	await _flush()
	_assert.eq(_file_bytes(SAVE_PATH), bytes_before, "fortress lab exit preserves classic slot bytes")
	_assert.eq(_file_bytes(SAVE_PATH + ".bak"), backup_before, "fortress lab exit preserves backup bytes")
	_assert.that(not main.runtime.fortress_lab, "fortress lab state cleared on exit")
	main.selected_save_slot = 1
	_continue_from_menu(main, GameConfig.QUALITY_MEDIUM)
	await _wait_for_restore(main)
	_assert.that(main.runtime.battlefield.fortress == null, "classic continue has no fortress layer")
	Fixtures.cleanup_node(main)
	await _flush()


# G2-C2: the real Main entry must accept every experimental layout, keep four
# wall entities, and preserve the recorded area and turret clearance.
func _test_fortress_layouts() -> void:
	var expected := {"A": 16, "B": 16, "B1": 16, "C": 16, "D": 40}
	for layout_id in ["A", "B", "B1", "C", "D"]:
		var main: Node2D = _make_main()
		get_root().add_child(main)
		await _flush()
		var started: bool = main.start_fortress_lab(40, layout_id)
		_assert.that(started, "layout %s starts from the real Main entry" % layout_id)
		if started:
			var terrain = main.runtime.battlefield.fortress
			_assert.eq(terrain.wall_count(), 4, "layout %s keeps four wall entities" % layout_id)
			_assert.eq(terrain.blocked_cells().size(), int(expected[layout_id]), "layout %s covers the recorded area" % layout_id)
			var clear: bool = true
			for turret in main.runtime.turrets.values():
				if turret == null or not is_instance_valid(turret):
					continue
				if not terrain.has_turret_clearance(main.runtime.battlefield.to_local(turret.global_position), GameConfig.TURRET_RADIUS):
					clear = false
			_assert.that(clear, "layout %s keeps every turret clear of walls" % layout_id)
			var saved: Dictionary = main._save_game_progress()
			_assert.that(bool(saved.get("ok", false)), "layout %s saves with the multi-entity schema" % layout_id)
		Fixtures.cleanup_node(main)
		await _flush()


func _owners_flat(bf) -> Array:
	var flat: Array = []
	for x in range(bf.grid_size):
		for y in range(bf.grid_size):
			flat.append(int(bf.owners[x][y]))
	return flat
