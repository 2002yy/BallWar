extends SceneTree

const TestAssert = preload("res://scripts/tests/TestAssert.gd")

class MockController extends RefCounted:
	var toggle_pause_called: int = 0
	var save_exit_called: int = 0
	var toggle_settings_called: int = 0
	var pause_state: bool = false

	func _toggle_pause() -> void:
		toggle_pause_called += 1
		pause_state = not pause_state

	func _save_and_exit_to_menu() -> void:
		save_exit_called += 1

	func _toggle_settings_panel() -> void:
		toggle_settings_called += 1


func _initialize() -> void:
	call_deferred("_run")


func _run() -> void:
	var t: TestAssert = TestAssert.new()
	print("[GameHUDSceneTest] v2.1.7 — scene load + button signal tests")

	var scene_path: String = "res://scenes/ui/GameHUD.tscn"
	var resource = load(scene_path)
	t.that(resource != null, "scene loadable")
	if resource == null:
		t.report("[GameHUDSceneTest]")
		quit(1)
		return

	var instance = resource.instantiate()
	t.that(instance != null, "instantiable")
	t.that(instance is CanvasLayer, "root is CanvasLayer")
	if instance == null:
		t.report("[GameHUDSceneTest]")
		quit(1)
		return

	get_root().add_child(instance)
	await process_frame

	t.that(instance.has_method("get_static_parts"), "has get_static_parts")
	t.that(instance.has_method("setup_static"), "has setup_static")
	var layout: Dictionary = LayoutProfiles.get_profile(40).duplicate(true)
	layout.merge(LayoutCoordinator.calculate_layout(40, Vector2(1120, 720), false), true)

	var mock := MockController.new()
	instance.setup_static(mock, Vector2(1120, 720), layout, false)
	await process_frame

	var parts: Dictionary = instance.get_static_parts()
	t.that(parts.has("top_bar_segments"), "part: top_bar_segments")
	t.that(parts.has("leader_label"), "part: leader_label")
	t.that(parts.has("timer_label"), "part: timer_label")
	t.that(parts.has("stage_label"), "part: stage_label")
	# V03.2C: 战斗中不再常驻大标题 / 品牌徽章 / 配色名称，改由模式标签补位。
	# 这条断言是反向的：谁再把标题加回战场 HUD，测试会立刻失败。
	t.that(not parts.has("game_title_label"), "no persistent title in battle HUD")
	t.that(instance.get_node_or_null("TopPanel/GameTitleLabel") == null, "title node removed")
	t.that(instance.get_node_or_null("TopPanel/Badge") == null, "brand badge removed")
	t.that(instance.get_node_or_null("TopPanel/PaletteLabel") == null, "palette label removed")
	t.that(instance.get_node_or_null("TopPanel/ModeLabel") is Label, "mode label present")
	t.that(parts.has("fps_label"), "part: fps_label")
	t.that(parts.has("event_label"), "part: event_label")
	t.that(parts.has("settings_button"), "part: settings_button")
	t.that(parts.has("pause_button"), "part: pause_button")
	t.that(parts.has("exit_button"), "part: exit_button")
	t.that(parts.has("settings_panel"), "part: settings_panel")
	t.that(parts["settings_panel"] != null, "settings_panel not null")
	t.that(parts["settings_panel"] is Control, "settings_panel is Control")
	t.that(parts.has("pause_overlay"), "part: pause_overlay")
	t.that(parts.has("winner_label"), "part: winner_label")
	t.that(parts.has("event_log_label"), "part: event_log_label")
	t.that(parts["event_log_label"] is RichTextLabel, "event_log_label is RichTextLabel")

	t.that(parts["fps_label"] is Label, "fps_label is Label")
	t.that(parts["event_label"] is Label, "event_label is Label")
	t.that(parts["settings_button"] is Button, "settings_button is Button")
	t.that(parts["pause_button"] is Button, "pause_button is Button")
	t.that(parts["exit_button"] is Button, "exit_button is Button")
	# 可见性由设置决定（Main._apply_performance_setting），几何函数不得改写它。
	# 场景里 FPSLabel 默认不可见，所以 setup_static 之后仍应不可见。
	t.that(not parts["fps_label"].visible, "setup_static does not force dev readout visible")
	t.that(layout["hud_positions"]["bar_inner_rect"].size.y >= 40.0,
		"card band is at least 40px tall (V03.2C space redistribution)")
	t.that((parts["top_bar_segments"] as Dictionary).size() == 4, "top bar has 4 segments")
	t.that(instance.get_node("TopPanel").position == layout["hud_positions"]["top_panel_rect"].position, "top panel uses merged layout")

	_test_button_click(parts, mock, t)
	_test_event_log_label(parts, t)

	t.report("[GameHUDSceneTest]")

	if t.failures.is_empty():
		quit(0)
	else:
		quit(1)


func _test_button_click(parts: Dictionary, mock: MockController, t: TestAssert) -> void:
	var pause_btn: Button = parts["pause_button"] as Button
	var exit_btn: Button = parts["exit_button"] as Button
	var settings_btn: Button = parts["settings_button"] as Button

	pause_btn.pressed.emit()
	t.eq(mock.toggle_pause_called, 1, "pause button pressed → _toggle_pause called once")

	pause_btn.pressed.emit()
	t.eq(mock.toggle_pause_called, 2, "pause button pressed again → _toggle_pause called twice")

	exit_btn.pressed.emit()
	t.eq(mock.save_exit_called, 1, "exit button pressed → _save_and_exit_to_menu called once")

	settings_btn.pressed.emit()
	t.eq(mock.toggle_settings_called, 1, "settings button pressed → _toggle_settings_panel called once")


func _test_event_log_label(parts: Dictionary, t: TestAssert) -> void:
	var log_label = parts.get("event_log_label", null)
	t.that(log_label != null, "event_log_label exists")
	if log_label == null or not is_instance_valid(log_label):
		return

	t.eq(log_label.mouse_filter, Control.MOUSE_FILTER_IGNORE, "event_log_label mouse_filter is IGNORE")
	t.eq(log_label.scroll_active, false, "event_log_label scroll_active is false")
	t.eq(log_label.selection_enabled, false, "event_log_label selection_enabled is false")
	t.eq(log_label.bbcode_enabled, true, "event_log_label bbcode_enabled is true")

	var parent_has_toggle: bool = false
	if log_label.get_parent() != null:
		parent_has_toggle = log_label.get_parent().has_node("EventLogToggle")
	t.that(parent_has_toggle, "event_log_label parent has EventLogToggle button")

	# 输入检查：点一次开、点两次关，面板与文字必须同进同退。
	# 面板默认收起（日志从常驻改为底栏抽屉），所以这条同时验证了"初始不可见"。
	var panel = log_label.get_parent().get("event_log_panel")
	var btn = log_label.get_parent().get_node_or_null("EventLogToggle")
	t.that(panel != null, "EventLogPanel exists")
	t.that(btn != null, "EventLogToggle exists")
	if panel == null or btn == null:
		return
	t.that(not panel.visible and not log_label.visible, "log starts collapsed")
	btn.emit_signal("pressed")
	t.that(panel.visible and log_label.visible, "one press expands panel and text together")
	btn.emit_signal("pressed")
	t.that(not panel.visible and not log_label.visible, "second press collapses both")
