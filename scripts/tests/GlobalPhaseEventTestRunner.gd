extends SceneTree

# G5-E1 global phase event: fixed trigger, full/locked delivery, persistence.

const TestAssert = preload("res://scripts/tests/TestAssert.gd")
const MainScene = preload("res://scripts/Main.gd")
const SaveGameCodec = preload("res://scripts/SaveGameCodec.gd")
const SaveFlowController = preload("res://scripts/SaveFlowController.gd")

var _main: Node2D = null


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[GlobalPhaseEventTest] trigger, queue, pending, persistence")
	await _start_dev(t)
	await _test_fixed_trigger(t)
	await _test_locked_queue(t)
	await _test_local_queue_isolation(t)
	await _test_full_pending(t)
	await _test_seven_to_eight_unlock(t)
	await _test_save_identity(t)
	if _main != null and is_instance_valid(_main):
		var audio = _main.get("audio_manager")
		if audio != null and is_instance_valid(audio) and audio.has_method("stop_all"):
			audio.stop_all()
		await create_timer(0.12).timeout
		if _main.get_parent() != null:
			_main.get_parent().remove_child(_main)
		_main.free()
		_main = null
	t.report("GlobalPhaseEventTest")
	quit(0 if t.failures.is_empty() else 1)


func _start_dev(t: TestAssert) -> void:
	GameConfig.reset_runtime_defaults()
	_main = MainScene.new()
	_main.name = "Event_Main"
	_main.selected_grid_size = 20
	_main.selected_palette_name = "经典"
	_main.selected_quality_name = GameConfig.QUALITY_MEDIUM
	_main.selected_game_mode_name = GameConfig.GAME_MODE_BASIC
	_main.selected_save_slot = 5
	_main.match_seed = 20001
	get_root().add_child(_main)
	await process_frame
	t.that(_main.start_development_lab(20), "E1 development match starts")


func _test_fixed_trigger(t: TestAssert) -> void:
	t.that(_main.enable_industrialization_event(120, 180), "E1 event enables")
	var before: Array = []
	for faction in range(4):
		before.append(int(_main.runtime.chambers[faction].balls.size()))
	_main.runtime.phase_event.tick(120)
	t.that(bool(_main.runtime.phase_event.export_state().get("announced", false)), "E1 preview is recorded")
	_main.runtime.phase_event.tick(180)
	var after: Array = []
	for faction in range(4):
		after.append(int(_main.runtime.chambers[faction].balls.size()))
	t.eq(after[0], before[0] + 1, "E1 adds one ball to each alive faction")
	var state: Dictionary = _main.runtime.phase_event.export_state()
	t.eq(int(state.get("triggered_tick", -1)), 180, "E1 records the apply tick")
	t.eq(str(state.get("event_id", "")), "industrialization", "E1 records its event id")
	t.that(not _main.runtime.phase_event.enable_industrialization(300, 360), "E1 one-shot event cannot re-enable")


func _test_locked_queue(t: TestAssert) -> void:
	var chamber = _main.runtime.chambers[0]
	chamber.start_locked(50)
	_main.runtime.phase_event.reset()
	t.that(_main.enable_industrialization_event(200, 260), "E1 queue event enables")
	_main.runtime.phase_event.tick(260)
	var state: Dictionary = _main.runtime.phase_event.export_state()
	t.eq(str(state["factions"]["0"]["status"]), "queued", "E1 locked chamber queues")
	t.eq(int(chamber.balls.size()), 2, "E1 queued ball is not delivered while locked")
	chamber.set_locked(false)
	_main.runtime.phase_event.tick(261)
	state = _main.runtime.phase_event.export_state()
	t.eq(str(state["factions"]["0"]["status"]), "added", "E1 queued ball delivers on unlock")
	t.eq(int(chamber.balls.size()), 3, "E1 queued delivery adds the ball")


func _test_local_queue_isolation(t: TestAssert) -> void:
	var chamber = _main.runtime.chambers[2]
	var before: int = int(chamber.balls.size())
	chamber.start_locked(10)
	chamber.queue_next_round_modifier({"type": "add_ball"})
	chamber.set_locked(false)
	t.eq(int(chamber.balls.size()), before, "E1 local add_ball queue keeps historical drop semantics")
	t.eq(int(chamber.get_queued_modifier_count()), 0, "E1 local add_ball queue is cleared on unlock")


func _test_full_pending(t: TestAssert) -> void:
	var chamber = _main.runtime.chambers[1]
	while chamber.balls.size() < GameConfig.MAX_CONTROL_BALLS_PER_CHAMBER:
		chamber.add_control_ball()
	var pending_before: int = int(chamber.pending_count)
	_main.runtime.phase_event.reset()
	t.that(_main.enable_industrialization_event(300, 360), "E1 full-rack event enables")
	_main.runtime.phase_event.tick(360)
	var state: Dictionary = _main.runtime.phase_event.export_state()
	t.eq(str(state["factions"]["1"]["status"]), "pending", "E1 full rack converts to pending")
	t.eq(int(chamber.pending_count), pending_before + 10, "E1 full rack grants pending +10")


func _test_seven_to_eight_unlock(t: TestAssert) -> void:
	var chamber = _main.runtime.chambers[3]
	while chamber.balls.size() < 7:
		chamber.add_control_ball()
	chamber.start_locked(40)
	var pending_before: int = int(chamber.pending_count)
	_main.runtime.phase_event.reset()
	t.that(_main.enable_industrialization_event(400, 460), "E1 seven-ball event enables")
	_main.runtime.phase_event.tick(460)
	t.eq(str(_main.runtime.phase_event.export_state()["factions"]["3"]["status"]), "queued", "E1 seven-ball reward queues")
	t.that(chamber.add_control_ball_for_purchase(), "E1 eighth ball can be bought while locked")
	t.eq(int(chamber.balls.size()), 8, "E1 chamber has eight balls before unlock")
	chamber.set_locked(false)
	t.eq(int(chamber.balls.size()), 8, "E1 queued reward never creates a ninth ball")
	t.eq(int(chamber.pending_count), pending_before + 10, "E1 queued reward converts to pending +10")
	t.eq(int(chamber.locked_remaining), 0, "E1 unlock does not restore the old lock count")
	t.eq(int(chamber.get_queued_modifier_count()), 0, "E1 queue is empty after delivery")
	_main.runtime.phase_event.tick(461)
	t.eq(str(_main.runtime.phase_event.export_state()["factions"]["3"]["status"]), "pending", "E1 receipt records pending conversion")


func _test_save_identity(t: TestAssert) -> void:
	_main.match_tick = 461
	_main.game_elapsed_time = 461.0 / 60.0
	_main.runtime.telemetry.tick = 461
	var saved: Dictionary = _main._save_game_progress()
	t.that(bool(saved.get("ok", false)), "E1 event save succeeds")
	var read_result: Dictionary = SaveFlowController._read_save_dictionary(_main._get_save_path(5))
	var payload: Dictionary = read_result.get("data", {}) if read_result is Dictionary else {}
	var clean: Dictionary = SaveGameCodec.validate_save_data(payload)
	t.that(not clean.has("_invalid_reason"), "E1 event save validates: %s" % str(clean.get("_invalid_reason", "")))
	var block: Dictionary = payload.get("global_event", {})
	t.eq(str(block.get("event_id", "")), "industrialization", "E1 save carries the event identity")
	var restored = load("res://scripts/GlobalPhaseEvent.gd").new()
	t.that(restored.import_state(block), "E1 event state imports")
	t.eq(int(restored.export_state().get("triggered_tick", -1)), 460, "E1 event state keeps the trigger tick")
	restored.free()

	_main._continue_saved_game()
	await create_timer(0.4).timeout
	t.that(_main.runtime.phase_event != null, "E1 restore creates the event controller")
	t.eq(int(_main.runtime.phase_event.export_state().get("triggered_tick", -1)), 460, "E1 restore keeps the event trigger")
	t.eq(str(_main.runtime.phase_event.export_state()["factions"]["1"]["status"]), "pending", "E1 restore keeps the pending delivery")
