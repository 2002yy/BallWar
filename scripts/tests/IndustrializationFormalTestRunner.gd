extends SceneTree

# G5-E4-B1 formal industrialization: the existing event assembled from the
# validated formal config, with the frozen 260/270 s window, rewards, restart,
# save/restore and war review facts. No natural strategy matrix.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const FormalMatchConfigScript = preload("res://scripts/FormalMatchConfig.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const GlobalPhaseEventScript = preload("res://scripts/GlobalPhaseEvent.gd")

const GRID: int = 40
const SEED: int = 20002
const PREVIEW: int = 15600
const APPLY: int = 16200

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[IndustrializationFormalTest] config, start, boundaries, rewards, restore")
	_test_config(t)
	await _test_start(t)
	await _test_restart(t)
	await _test_boundaries(t)
	await _dispose_async(_main)
	_main = null
	for frame in range(3):
		await process_frame
	t.report("IndustrializationFormalTest")
	quit(0 if t.failures.is_empty() else 1)


func _config() -> Dictionary:
	return FormalMatchConfigScript.make(
		"spectate", -1, [2, 2, 2, 2], [0, 1, 2, 3], SEED, GRID,
		"elimination", 15, 0, 2, 5, true,
		MapRules.CLASSIC_PLAINS, MapRules.DEFAULT_VERSION, MapRules.TERRITORY_CLASSIC,
		FormalMatchConfigScript.RULE_DYNAMIC,
		FormalMatchConfigScript.EVENT_INDUSTRIALIZATION,
		FormalMatchConfigScript.EVENT_VERSION_INDUSTRIALIZATION,
		FormalMatchConfigScript.INDUSTRIALIZATION_PREVIEW_TICK,
		FormalMatchConfigScript.INDUSTRIALIZATION_APPLY_TICK,
		0
	)


func _test_config(t: TestAssert) -> void:
	var config := _config()
	t.that(bool(FormalMatchConfigScript.validate(config).get("ok", false)),
		"E-B1 formal industrialization validates")
	var wrong_window := config.duplicate(true)
	wrong_window["event_apply_tick"] = 16260
	t.that(not bool(FormalMatchConfigScript.validate(wrong_window).get("ok", true)),
		"E-B1 freezes the 270 second trigger")
	var wrong_preview := config.duplicate(true)
	wrong_preview["event_preview_tick"] = 15660
	t.that(not bool(FormalMatchConfigScript.validate(wrong_preview).get("ok", true)),
		"E-B1 freezes the 260 second preview")
	var wrong_territory := config.duplicate(true)
	wrong_territory["territory_rule"] = MapRules.TERRITORY_NEUTRAL_EXPERIMENT
	t.that(not bool(FormalMatchConfigScript.validate(wrong_territory).get("ok", true)),
		"E-B1 first release uses classic territory")
	var wrong_width := config.duplicate(true)
	wrong_width["event_width"] = 6
	t.that(not bool(FormalMatchConfigScript.validate(wrong_width).get("ok", true)),
		"E-B1 industrialization has no collapse width")
	var wrong_version := config.duplicate(true)
	wrong_version["event_version"] = 2
	t.that(not bool(FormalMatchConfigScript.validate(wrong_version).get("ok", true)),
		"E-B1 rejects an unknown event version")
	var wrong_map := config.duplicate(true)
	wrong_map["map_id"] = MapRules.BORDER_FACILITY
	t.that(not bool(FormalMatchConfigScript.validate(wrong_map).get("ok", true)),
		"E-B1 first release is classic plains only")
	var central_window := config.duplicate(true)
	central_window["event_id"] = FormalMatchConfigScript.EVENT_CENTRAL_COLLAPSE
	central_window["event_version"] = FormalMatchConfigScript.EVENT_VERSION_CENTRAL
	t.that(not bool(FormalMatchConfigScript.validate(central_window).get("ok", true)),
		"E-B1 the two formal events keep separate windows")
	t.eq(FormalMatchConfigScript.event_runtime_id(FormalMatchConfigScript.EVENT_INDUSTRIALIZATION),
		"industrialization", "E-B1 the formal id maps to the live event id")


func _test_start(t: TestAssert) -> void:
	await _start()
	t.that(_main.runtime.phase_event != null, "E-B1 the formal event object exists")
	if _main.runtime.phase_event != null:
		t.that(bool(_main.runtime.phase_event.is_enabled()), "E-B1 the event is armed by config")
		t.eq(int(_main.runtime.phase_event.preview_tick()), PREVIEW, "E-B1 preview is 260 s")
		t.eq(int(_main.runtime.phase_event.apply_tick()), APPLY, "E-B1 apply is 270 s")
		t.that(not bool(_main.runtime.phase_event.is_triggered()), "E-B1 the event starts pending")
	t.that(_main.runtime.central_collapse == null, "E-B1 no central collapse is armed")
	t.that(_main.runtime.gravity_field == null, "E-B1 no gravity lens is armed")
	t.eq(str(_main.runtime.formal_config.get("event_id", "")),
		FormalMatchConfigScript.EVENT_INDUSTRIALIZATION, "E-B1 runtime keeps the event identity")
	t.that(_main.runtime.war_review != null, "E-B1 formal spectate records by default")
	if _main.runtime.war_review != null:
		var summaries: Array = _summaries(_main.runtime.war_review)
		t.gte(summaries.size(), 1, "E-B1 the opening summary is recorded")


func _test_restart(t: TestAssert) -> void:
	var before_seed: int = int(_main.runtime.formal_config.get("seed", -1))
	t.that(_main.restart_formal_match(), "E-B1 restart succeeds")
	t.eq(int(_main.runtime.formal_config.get("seed", -1)), before_seed, "E-B1 restart keeps the seed")
	t.eq(str(_main.runtime.formal_config.get("event_id", "")),
		FormalMatchConfigScript.EVENT_INDUSTRIALIZATION, "E-B1 restart keeps the event")
	t.that(_main.runtime.phase_event != null and bool(_main.runtime.phase_event.is_enabled()),
		"E-B1 restart re-arms the event")
	if _main.runtime.phase_event != null:
		t.that(not bool(_main.runtime.phase_event.is_triggered()),
			"E-B1 restart does not inherit a triggered event")


func _test_boundaries(t: TestAssert) -> void:
	await _advance_to(PREVIEW - 600)
	t.that(not bool(_main.runtime.phase_event.is_announced()), "E-B1 nothing is announced before 260 s")
	var saved_before: Dictionary = _main._save_game_progress()
	t.that(bool(saved_before.get("ok", false)), "E-B1 the pre-preview save succeeds")
	_main._continue_saved_game()
	await _wait_restore()
	t.that(_main.runtime.phase_event != null and bool(_main.runtime.phase_event.is_enabled()),
		"E-B1 continue keeps the event armed")
	t.that(not bool(_main.runtime.phase_event.is_announced()),
		"E-B1 a pre-preview restore is still pending")
	await _advance_to(PREVIEW + 10)
	t.that(bool(_main.runtime.phase_event.is_announced()), "E-B1 the preview fires at 260 s")
	var recorder = _main.runtime.war_review
	t.that(_has_kind(recorder, "event_preview"), "E-B1 the preview is in the war review")

	# Controlled queue: lock one live faction before the apply. The reward must
	# queue, then be cancelled at the authoritative end instead of unlocked into
	# an extra ball.
	await _advance_to(APPLY - 20)
	var chamber_before = _main.runtime.chambers.get(2)
	if chamber_before != null and is_instance_valid(chamber_before):
		chamber_before.start_locked(120)
	await _advance_to(APPLY + 10)
	t.that(bool(_main.runtime.phase_event.is_triggered()), "E-B1 the event applies at 270 s")
	t.eq(int(_main.runtime.phase_event.triggered_tick()), APPLY, "E-B1 the applied tick is 270 s")
	t.that(_has_kind(recorder, "event_apply"), "E-B1 the apply is in the war review")
	var delivered: int = 0
	var rewarded: int = 0
	for faction in range(4):
		var status: String = str(_main.runtime.phase_event.faction_status(faction))
		if status == "added" or status == "pending" or status == "queued":
			delivered += 1
			if int(_main.runtime.phase_event.faction_actual_amount(faction)) > 0:
				rewarded += 1
	t.gte(delivered, 1, "E-B1 at least one surviving faction is served")
	t.gte(rewarded, 1, "E-B1 delivered rewards carry a real amount")
	t.that(_has_kind(recorder, "event_reward"), "E-B1 reward facts are in the war review")
	t.eq(str(_main.runtime.phase_event.faction_status(2)), "queued",
		"E-B1 the controlled faction is queued")
	var saved_after: Dictionary = _main._save_game_progress()
	t.that(bool(saved_after.get("ok", false)), "E-B1 the queued save succeeds")
	var payload: Dictionary = _read_payload()
	t.that(not payload.is_empty(), "E-B1 the industrial save can be read")
	if not payload.is_empty():
		var valid: Dictionary = SaveGameCodec.validate_save_data(payload)
		t.that(not valid.has("_invalid_reason"),
			"E-B1 the industrial save validates: %s" % str(valid.get("_invalid_reason", "")))
		var future_reward: Dictionary = payload.duplicate(true)
		future_reward["global_event"]["factions"]["2"]["delivered_tick"] = int(payload.get("match_tick", 0)) + 100
		t.that(SaveGameCodec.validate_save_data(future_reward).has("_invalid_reason"),
			"E-B1 rejects a reward delivered after the save tick")
	var early_claim: Dictionary = {
		"version": 1, "enabled": true, "event_id": "industrialization",
		"preview_tick": 15600, "apply_tick": 16200,
		"announced": true, "triggered": false, "triggered_tick": -1,
		"factions": {}, "log": [],
	}
	t.that(not bool(GlobalPhaseEventScript.validate_state(early_claim, 16250).get("ok", true)),
		"E-B1 rejects a save past apply without a trigger")

	# End the war while faction 2 is the winner and its reward is still queued.
	for faction in [0, 1, 3]:
		# F2: kill every live turret of the faction (AI aux turrets included), then
		# give the periodic win check a few physics frames to run.
		for entity_id in _main.runtime.turret_roster.live_ids(faction):
			var turret = _main.runtime.turret_roster.entity(entity_id)
			if turret != null and is_instance_valid(turret):
				turret.take_damage(99999)
	_main.win_check_timer = 0.0
	var end_guard: int = 0
	while not _main.is_game_over and end_guard < 120:
		end_guard += 1
		await physics_frame
	t.that(_main.is_game_over, "E-B1 the controlled end is reached")
	recorder = _main.runtime.war_review
	t.eq(_end_faction(recorder), 2, "E-B1 the controlled winner is faction 2")
	var chamber_after = _main.runtime.chambers.get(2)
	t.that(chamber_after != null and not bool(chamber_after.is_locked),
		"E-B1 the end unlocks the winner chamber")
	t.eq(str(_main.runtime.phase_event.faction_status(2)), "cancelled",
		"E-B1 the queued reward is cancelled at the end")
	t.eq(int(_main.runtime.phase_event.faction_actual_amount(2)), 0,
		"E-B1 the cancelled reward has no actual amount")
	if chamber_after != null and is_instance_valid(chamber_after):
		t.eq(_industrialization_queue_count(chamber_after), 0,
			"E-B1 the end removes the queued modifier")
	t.that(_has_reward_status(recorder, "cancelled"),
		"E-B1 the cancellation is a war review fact")
	t.eq(_count_faction_reward_status(recorder, 2, "cancelled"), 1,
		"E-B1 the controlled faction cancellation is recorded")

	var saved_end: Dictionary = _main._save_game_progress()
	t.that(bool(saved_end.get("ok", false)), "E-B1 the finished save succeeds")
	_main._continue_saved_game()
	await _wait_restore()
	t.that(_main.is_game_over, "E-B1 the finished state restores as finished")
	recorder = _main.runtime.war_review
	t.eq(str(_main.runtime.phase_event.faction_status(2)), "cancelled",
		"E-B1 the cancelled reward survives the restore")
	t.eq(int(_main.runtime.phase_event.faction_actual_amount(2)), 0,
		"E-B1 the cancelled amount stays zero")
	t.eq(_count_faction_reward_status(recorder, 2, "cancelled"), 1,
		"E-B1 the restore does not duplicate the cancellation")
	t.eq(_count_log_kind("apply"), 1, "E-B1 the restored event cannot apply twice")


func _end_faction(recorder) -> int:
	if recorder == null:
		return -2
	for entry in recorder.records:
		if str(entry.get("kind", "")) == "end":
			return int(entry.get("faction", -2))
	return -2


func _count_faction_reward_status(recorder, faction: int, status: String) -> int:
	if recorder == null:
		return 0
	var count: int = 0
	for entry in recorder.records:
		if str(entry.get("kind", "")) != "event_reward":
			continue
		var payload: Dictionary = entry.get("payload", {})
		if int(entry.get("faction", -1)) == faction and str(payload.get("status", "")) == status:
			count += 1
	return count


func _has_reward_status(recorder, status: String) -> bool:
	return _count_reward_status(recorder, status) > 0


func _count_reward_status(recorder, status: String) -> int:
	if recorder == null:
		return 0
	var count: int = 0
	for entry in recorder.records:
		if str(entry.get("kind", "")) != "event_reward":
			continue
		var payload: Dictionary = entry.get("payload", {})
		if str(payload.get("status", "")) == status:
			count += 1
	return count


func _industrialization_queue_count(chamber) -> int:
	var count: int = 0
	for modifier in chamber.get_queued_round_modifiers():
		if modifier is Dictionary and str((modifier as Dictionary).get("source", "")) == "industrialization":
			count += 1
	return count


func _read_payload() -> Dictionary:
	var result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	return result.get("data", {}) if result is Dictionary else {}


func _count_log_kind(kind: String) -> int:
	var count: int = 0
	for entry in _main.runtime.phase_event.get_log():
		if entry is Dictionary and str((entry as Dictionary).get("kind", "")) == kind:
			count += 1
	return count


func _summaries(recorder) -> Array:
	var out: Array = []
	if recorder == null:
		return out
	for entry in recorder.records:
		if str(entry.get("kind", "")) == "summary":
			out.append(entry)
	return out


func _has_kind(recorder, kind: String) -> bool:
	if recorder == null:
		return false
	for entry in recorder.records:
		if str(entry.get("kind", "")) == kind:
			return true
	return false


func _start() -> void:
	await _dispose_async(_main)
	_main = MainScene.new()
	_main.name = "Industrialization_Main"
	_main.selected_grid_size = GRID
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = SEED
	get_root().add_child(_main)
	await process_frame
	_main.start_formal_match(_config())
	await process_frame


func _advance_to(target: int) -> void:
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND * 10
	Engine.time_scale = 10.0
	Engine.max_physics_steps_per_frame = maxi(Engine.max_physics_steps_per_frame, 30)
	var guard: int = 0
	while int(_main.match_tick) < target and not _main.is_game_over and guard < 60000:
		guard += 1
		await physics_frame
	Engine.time_scale = 1.0
	Engine.physics_ticks_per_second = MatchClock.TICKS_PER_SECOND


func _wait_restore() -> void:
	var wait: int = 0
	while wait < 1200:
		wait += 1
		if _main.runtime != null and _main.runtime.battlefield != null \
			and not _main.is_simulation_frozen() and _main.bullet_restore_queue.pending_count() == 0:
			break
		await process_frame


func _dispose_async(node) -> void:
	if node == null or not is_instance_valid(node):
		return
	var audio = node.get("audio_manager")
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	await create_timer(0.3).timeout
	if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
		audio.stop_all()
	if node.get_parent() != null:
		node.get_parent().remove_child(node)
	node.free()
