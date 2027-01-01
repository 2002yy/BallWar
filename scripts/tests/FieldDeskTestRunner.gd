extends "res://scripts/tests/PlayerUIRefactorTestRunner.gd"

var scenario := ""

func _config(map_id: String, mode: String, human: int = 0) -> Dictionary:
	var config := super._config(map_id, mode, human)
	config.scenario = scenario
	return config

func _run() -> void:
	_t = TestAssert.new()
	OS.set_environment("BALLWAR_COURT_STUDY", "1")
	for id in MapRules.formal_map_ids() + [MapRules.THRONE, "capitals"]:
		var map_id: String = MapRules.HEXAGON_6 if id == "capitals" else id
		scenario = "throne" if id == MapRules.THRONE else ("capitals" if id == "capitals" else "")
		var me := MapRules.faction_count(map_id) - 1
		var ok := await _boot(map_id, "command", me)
		_t.that(ok, "start " + id)
		if ok:
			await _check_desk(id, me)
	scenario = ""
	if await _boot(MapRules.OCTAGON_8, "spectate", -1):
		_main._apply_view_size(Vector2(1365, 768))
		await process_frame
		var p = _panel()
		_t.that(not p._quick_bar.visible and not p._command_panel.visible, "observer cannot issue orders")
		_t.eq(p._field_desk.rows.size(), 8, "observer sees all seats")
		p._field_desk.rows[1].pressed.emit()
		_t.that(p._faction_popup.visible and _main.runtime.human_faction == -1, "inspection stays read-only")
	else:
		_t.that(false, "observer starts")
	if await _boot(MapRules.RING_MAZE, "lab"):
		var lab = _main.game_layer.get_node("FormalMatchPanel")
		_t.that(_panel() == null and lab.is_panel_collapsed(), "maze keeps lab tools")
		lab._panel_toggle_button.pressed.emit()
		_t.that(lab._panel_container.visible, "lab expands")
	else:
		_t.that(false, "lab starts")
	await _dispose_main()
	_t.report("FieldDeskTest")
	quit(0 if _t.failures.is_empty() else 1)

func _check_desk(id: String, me: int) -> void:
	var p = _panel()
	var desk = p._field_desk
	var scores = _main._hud_ref("ui_canvas")
	var rt = _main.runtime
	_t.eq(desk.rows.size(), rt.faction_count - 1, "opponents " + id)
	_t.that(not desk.seats.has(me), "own seat stays on left")
	for extent in [Vector2(1120, 720), Vector2(1120, 840), Vector2(1152, 720), Vector2(1365, 768), Vector2(1600, 800)]:
		_main._apply_view_size(extent)
		for i in 3:
			await process_frame
		var ctx := "%s %s" % [id, extent]
		var view := Rect2(Vector2.ZERO, extent)
		var header: Rect2 = scores.top_panel.get_rect()
		_t.that(header.position.x >= p._top_left_buttons.get_rect().end.x and header.end.x <= scores.settings_button.position.x, "header " + ctx)
		_t.that(desk.visible and desk.left.visible, "briefing " + ctx)
		for rect in _main._chamber_screen_rects():
			_t.that(not rect.intersects(desk.left.get_rect()) and (not desk.right.visible or not rect.intersects(desk.right.get_rect())), "rails " + ctx)
		if not p._compact:
			_t.that(not desk.right.visible and p._command_panel.visible, "permanent console " + ctx)
			continue
		_t.that(desk.right.visible and view.encloses(desk.right.get_rect()), "roster " + ctx)
		var bar: Rect2 = p._quick_bar.get_rect()
		if rt.contest != null:
			var objective = p.get_node("Objective")
			_t.eq(objective.order.get_global_rect().position.x, desk.left.position.x, "aligned objective " + ctx)
			for button in [objective.order] + objective.wings:
				var bounds: Rect2 = button.get_global_rect()
				_t.that(bounds.end.y + 8 <= bar.position.y and bounds.end.x <= desk.left.get_rect().end.x + 4, "objective clearance " + ctx)
		_t.that(view.encloses(bar) and bar.position.y >= _main._board_screen_rect().end.y + 7, "board " + ctx)
		_t.that(p._court_dock.visible and not p._quick_resources.visible, "one stock " + ctx)
		_t.that(p._court_dock._message.size.x >= 100, "readable status " + ctx)
		if extent == Vector2(1365, 768):
			p._event_button.pressed.emit()
			_t.that(not desk.right.visible, "event log replaces roster")
			p._event_button.pressed.emit()
			_t.that(desk.right.visible, "restore roster after event log")
			p._debug_button.pressed.emit()
			_t.that(p._court_dock._message.text.ends_with("FPS"), "debug uses centre slot")
			p._debug_button.pressed.emit()
			_t.that(not p._court_dock._message.text.ends_with("FPS"), "restore field message")
		for row in desk.rows:
			_t.that(desk.right.get_rect().encloses(row.get_rect()) and not row.get_rect().intersects(bar), "roster target " + ctx)
		desk.rows[0].pressed.emit()
		p._refresh()
		_t.that(p._faction_popup.visible and not desk.visible and p._info_faction == 0, "open " + ctx)
		_t.eq(rt.human_faction, me, "inspection never transfers control")
		p.close_faction_popup()
		p._quick_expand_btn.pressed.emit()
		_t.that(p._command_panel.visible and not desk.right.visible, "drawer replaces roster " + ctx)
		p._quick_expand_btn.pressed.emit()
		_t.that(desk.right.visible, "restore roster " + ctx)
