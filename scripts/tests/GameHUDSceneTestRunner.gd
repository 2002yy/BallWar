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
	await _test_segment_resize_cleanup(instance, mock, t, layout)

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
	# The log keeps its allocated rect and follows the newest entry instead of
	# growing past the lower rack button, so scrolling is intentionally enabled.
	t.eq(log_label.scroll_active, true, "event_log_label scroll_active is true")
	t.eq(log_label.scroll_following, true, "event_log_label follows newest entry")
	t.eq(log_label.fit_content, false, "event_log_label fit_content is false")
	t.eq(log_label.clip_contents, true, "event_log_label clips to its rect")
	t.eq(log_label.selection_enabled, false, "event_log_label selection_enabled is false")
	t.eq(log_label.bbcode_enabled, true, "event_log_label bbcode_enabled is true")

	var parent_has_toggle: bool = false
	if log_label.get_parent() != null:
		parent_has_toggle = log_label.get_parent().has_node("EventLogToggle")
	t.that(parent_has_toggle, "event_log_label parent has EventLogToggle button")


# T0 review: re-running setup_static on the SAME HUD (six/eight -> four) must
# prune cloned faction cards from both the bar and the lookup dictionaries.
func _test_segment_resize_cleanup(instance, mock, t: TestAssert, classic_layout: Dictionary) -> void:
	var viewport := Vector2(1120, 720)
	var layout6: Dictionary = LayoutProfiles.get_profile(60).duplicate(true)
	layout6.merge(LayoutCoordinator.calculate_layout(60, viewport, false, 6, MapRules.HEXAGON_6), true)
	instance.setup_static(mock, viewport, layout6, false)
	await process_frame
	var parts6: Dictionary = instance.get_static_parts()
	t.eq((parts6["top_bar_segments"] as Dictionary).size(), 6, "same HUD six-faction layout has six segments")
	t.that(instance.get_node_or_null("TopPanel/BarBG/BarInner/FactionSegment_4") != null, "same HUD six-faction layout adds faction 4 card")
	t.that(instance.get_node_or_null("TopPanel/BarBG/BarInner/FactionSegment_5") != null, "same HUD six-faction layout adds faction 5 card")

	var layout8: Dictionary = LayoutProfiles.get_profile(60).duplicate(true)
	layout8.merge(LayoutCoordinator.calculate_layout(60, viewport, false, 8, MapRules.OCTAGON_8), true)
	instance.setup_static(mock, viewport, layout8, false)
	await process_frame
	var parts8: Dictionary = instance.get_static_parts()
	t.eq((parts8["top_bar_segments"] as Dictionary).size(), 8, "same HUD eight-faction layout has eight segments")
	t.that(instance.get_node_or_null("TopPanel/BarBG/BarInner/FactionSegment_7") != null, "same HUD eight-faction layout adds faction 7 card")

	instance.setup_static(mock, viewport, classic_layout, false)
	await process_frame
	var parts4: Dictionary = instance.get_static_parts()
	var segs4: Dictionary = parts4["top_bar_segments"] as Dictionary
	t.eq(segs4.size(), 4, "same HUD returning to classic has four segments")
	t.that(segs4.has(0) and segs4.has(1) and segs4.has(2) and segs4.has(3), "same HUD returning to classic keeps factions 0..3")
	t.that(not segs4.has(4) and not segs4.has(5) and not segs4.has(6) and not segs4.has(7), "same HUD returning to classic drops extra segment lookups")
	t.eq((parts4["top_bar_labels"] as Dictionary).size(), 4, "same HUD returning to classic drops extra value label lookups")
	t.eq((parts4["top_bar_name_labels"] as Dictionary).size(), 4, "same HUD returning to classic drops extra name label lookups")
	t.eq((parts4["top_bar_state_labels"] as Dictionary).size(), 4, "same HUD returning to classic drops extra state label lookups")
	t.that(instance.find_children("FactionSegment_*", "Panel", true, false).is_empty(), "same HUD returning to classic leaves no cloned faction card nodes")
	var bar: Control = instance.get_node("TopPanel/BarBG/BarInner")
	var max_right: float = 0.0
	for fid in segs4.keys():
		var seg: Control = segs4[fid] as Control
		max_right = maxf(max_right, seg.position.x + seg.size.x)
	t.that(max_right <= bar.size.x + 0.5, "four cards fit inside the classic top bar after pruning")
