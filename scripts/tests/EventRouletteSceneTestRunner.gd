extends SceneTree

const TestAssert = preload("res://scripts/tests/TestAssert.gd")

func _initialize() -> void:
	call_deferred("_run")

func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[EventRouletteSceneTest] v2.0.8 — scene load verification")

	var scene_path: String = "res://scenes/ui/EventRouletteView.tscn"
	var resource = load(scene_path)
	t.that(resource != null, "scene loadable")
	if resource == null:
		quit(1)
		return

	var instance = resource.instantiate()
	t.that(instance != null, "instantiable")
	t.that(instance is Control, "root is Control")
	if instance == null:
		quit(1)
		return

	get_root().add_child(instance)
	await process_frame
	instance.setup(Vector2(1120, 720), {}, false)
	await process_frame

	t.that(instance.has_node("StagePanel"), "has StagePanel")
	var panel = instance.get_node("StagePanel")
	t.that(panel != null, "StagePanel not null")
	t.that(panel.has_node("HeaderLabel"), "has HeaderLabel")
	t.that(panel.has_node("LeftTitleLabel"), "has LeftTitleLabel")
	t.that(panel.has_node("RightTitleLabel"), "has RightTitleLabel")
	t.that(panel.has_node("LeftValueLabel"), "has LeftValueLabel")
	t.that(panel.has_node("RightValueLabel"), "has RightValueLabel")
	t.that(panel.has_node("LeftPointer"), "has LeftPointer")
	t.that(panel.has_node("RightPointer"), "has RightPointer")
	t.that(panel.has_node("ResultLabel"), "has ResultLabel")
	var stage_panel_count: int = 0
	for child in instance.get_children():
		if child.name == "StagePanel":
			stage_panel_count += 1
	t.eq(stage_panel_count, 1, "setup should reuse scene StagePanel")
	instance.setup(Vector2(1120, 720), {"court_column": Rect2(), "court_cabinets": {1: Rect2(830, 95, 57, 140)}}, false)
	t.that(panel.position.x > 887 and panel.get_rect().end.x <= 1120 and instance._stage_shown_y > 550, "wheel clears court and letter")
	instance.setup(Vector2(1120, 720), {}, false)
	t.that(instance.header_label.visible and panel.position.x < 800, "restore standard wheel")

	# V03.2C: removing the decorative header must not change the persisted
	# history window or discard the latest result on restore.
	var old_mode: String = GameConfig.get_game_mode_name()
	GameConfig.set_game_mode_by_name(GameConfig.GAME_MODE_BASIC)
	var controller := EventRouletteController.new()
	controller.reset_for_new_game()
	var live := ControlChamber.new()
	var out := ControlChamber.new()
	out.is_damaged = true
	controller.chambers = {0: out, 1: live, 3: live}
	var names := controller._faction_item_names(3)
	t.eq(names, [GameConfig.faction_name(1), GameConfig.faction_name(3)], "skip eliminated seats during animation")
	instance.play_event({"faction_id": 3, "faction_items": names, "effect_sequence": [EventRouletteController.EFFECT_ADD_BALL]})
	t.eq(instance._color_target_index, 1, "filtered wheel lands on the selected faction")
	instance.cancel_event()
	var resolved := {"faction_id": 0, "final_effect": EventRouletteController.EFFECT_ADD_BALL}
	controller._apply_resolved_event(resolved)
	t.that(resolved.get("cancelled", false) and out.balls.is_empty() and controller.last_event_faction == -1, "no reward after elimination")
	controller.chambers.clear()
	live.free()
	out.free()
	t.eq(controller.event_history.size(), 0, "mode header no longer occupies event history")
	for i in range(EventRouletteController.MAX_EVENT_HISTORY + 1):
		controller._finish_event_round({"faction_id": 0, "final_effect": EventRouletteController.EFFECT_ADD_BALL, "result_text": "event %d" % i})
	t.eq(controller.event_history.size(), EventRouletteController.MAX_EVENT_HISTORY, "runtime history uses save-compatible limit")
	var exported: Dictionary = controller.export_save_state()
	var history: Array = exported.get("event_history", [])
	t.eq(history.size(), EventRouletteController.MAX_EVENT_HISTORY, "export keeps exactly 24 results")
	if not history.is_empty():
		t.that(str(history[0].get("log_text", "")).ends_with("event 1"), "oldest result evicted")
		t.that(str(history[-1].get("log_text", "")).ends_with("event 24"), "latest result retained")
	var restored := EventRouletteController.new()
	restored.import_save_state(exported)
	t.eq(restored.export_save_state().get("event_history", []), history, "history round trip retains the full window")
	controller.free()
	restored.free()
	GameConfig.set_game_mode_by_name(old_mode)

	t.report("[EventRouletteSceneTest]")

	if t.failures.is_empty():
		quit(0)
	else:
		quit(1)
