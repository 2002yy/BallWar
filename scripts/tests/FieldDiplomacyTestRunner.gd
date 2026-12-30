extends "res://scripts/tests/PlayerUIRefactorTestRunner.gd"

const Field = preload("res://scripts/ui/FieldDiplomacy.gd")


func _run() -> void:
	_t = TestAssert.new()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_campaign_from_board()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		_revise_offer()
	if await _boot(MapRules.BRIDGEHEADS, "command"):
		await _compact_readability()
	if await _boot(MapRules.HEXAGON_6, "command", 4):
		_reversed_order()
	if await _boot(MapRules.CLASSIC_PLAINS, "command"):
		_truce()
	if await _boot(MapRules.OCTAGON_8, "spectate"):
		_t.that(not _panel().field_orders.handle(_press(2)), "spectating is read only")
	if await _boot(MapRules.HEXAGON_6, "command", 4):
		await _mobile_commands()
	await _dispose_main()
	_t.report("FieldDiplomacyTest")
	quit(0 if _t.failures.is_empty() else 1)


func _mobile_commands() -> void:
	var panel = _panel()
	var orders = panel.field_orders
	_main.is_mobile_layout = true
	panel.refit(Vector2(1120,720))
	await process_frame
	_t.that(panel._quick_expand_btn.size.y >= 48, "touch-sized command drawer")
	_t.that(panel._quick_bar.get_global_rect().end.y <= 720, "mobile commands fit")
	var tap := InputEventScreenTouch.new()
	tap.position = _press(3).position + Vector2(30,0)
	tap.pressed = true
	tap.index = 1
	_t.that(not orders.handle(tap), "second finger cannot change an order")
	tap.index = 0
	tap.canceled = true
	_t.that(not orders.handle(tap), "cancelled gesture ignored")
	tap.canceled = false
	_t.that(orders.handle(tap) and orders.focus_id == 3, "nearby touch selects the nearest gun")
	_main.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_t.that(not paused and orders.mode == Field.Mode.CLOSED, "back dismisses diplomacy first")
	panel._on_expand_pressed()
	_main.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_t.that(not paused and not panel._expanded, "back folds the drawer")
	_main.notification(Node.NOTIFICATION_APPLICATION_PAUSED)
	_main.notification(Node.NOTIFICATION_APPLICATION_FOCUS_OUT)
	_t.that(paused and _main._has_save_file(SLOT), "duplicate suspend pauses and saves once")
	var tick: int = _main.match_tick
	await physics_frame
	_t.eq(_main.match_tick,tick,"background freezes simulation")
	_main.notification(Node.NOTIFICATION_WM_GO_BACK_REQUEST)
	_t.that(not paused, "resume from pause overlay")
	SaveFlowController._remove_if_exists(_main._get_save_path(SLOT))


func _press(id: int) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = MOUSE_BUTTON_LEFT
	ev.pressed = true
	ev.position = _main.runtime.turrets[id].get_global_transform_with_canvas().origin
	return ev


func _revise_offer() -> void:
	var w = _panel().field_orders
	var rt = _main.runtime
	var before: int = rt.battlefield.owner_counts[0]
	w.handle(_press(2))
	w.enlist.pressed.emit()
	w.handle(_press(1))
	w.prices.get_child(0).pressed.emit()
	var count: int = w.cells.size()
	w.send.pressed.emit()
	_t.that(w.revise.visible and w.cells.is_empty(), "declined quote offers a new preview")
	w.revise.pressed.emit()
	_t.that(w.mode == Field.Mode.QUOTE and w.ally == 2 and w.foe == 1, "keep partner and objective")
	_t.that(w.cells.size() > count and not w.revise.visible, "fresh higher price")
	_t.that(not rt.diplomacy.has_ally(0) and rt.battlefield.owner_counts[0] == before, "preview cannot transfer land")
	w.prices.get_child(0).pressed.emit()
	w.send.pressed.emit()
	_t.that(w.retarget.visible, "retry can change the target instead")
	w.retarget.pressed.emit()
	_t.that(w.mode == Field.Mode.PICK_FOE and w.ally == 2 and w.foe == -1, "keep only the invited partner")
	w.handle(_press(3))
	_t.that(w.mode == Field.Mode.QUOTE and w.ally == 2 and w.foe == 3 and w.tier == 1, "new target defaults to standard preview")
	w.close()
	_t.eq(w.declined_count, 0, "closing discards refusal")


func _compact_readability() -> void:
	_main._apply_view_size(Vector2(1152, 720))
	var p = _panel()
	var hud = _main._hud_ref("ui_canvas")
	var w = p.field_orders
	_t.that(w.handle(_press(1)), "open the first intel card")
	for i in 4:
		await process_frame
	_t.that(w.card.size.y <= w.card.get_combined_minimum_size().y + 1, "no empty area from first-frame wrapping")
	for target in range(1, 8):
		w.close()
		_t.that(w.handle(_press(target)), "inspect enemy %d" % target)
		for i in 3:
			await process_frame
		var covered: Rect2 = w.card.get_global_rect().grow(25)
		_t.that(not covered.has_point(_press(0).position), "intel leaves our primary visible")
		_t.that(not covered.has_point(_press(target).position), "intel leaves the selected gun visible")
	_t.that(w.note.get_theme_font_size("font_size") >= 14, "readable field note")
	_t.that(p._top_left_buttons.get_global_rect().end.x <= hud.top_panel.get_global_rect().position.x,
		"narrow entries %s clear of standings %s" % [p._top_left_buttons.get_global_rect(), hud.top_panel.get_global_rect()])
	for f in 8:
		var name_tag: Label = hud.top_bar_name_labels[f]
		var value: Label = hud.top_bar_labels[f]
		var status: Label = hud.top_bar_state_labels[f]
		_t.that(status.get_theme_font_size("font_size") >= 13, "readable faction status")
		_t.that(name_tag.get_rect().end.x <= value.position.x, "score clears name")
		_t.that(status.get_rect().end.y <= hud.top_bar_segments[f].size.y + 1, "status fits card")
	w.close()
	p._quick_expand_btn.pressed.emit()
	p._tab_buttons["diplomacy"].pressed.emit()
	for i in 4:
		await process_frame
	_t.that(p._quick_bar.visible and p._command_panel.visible, "expanded narrow view")
	_t.that(p._quick_expand_btn.size.y >= 30 and p._quick_resources.get_theme_font_size("font_size") >= 14, "compact controls stay legible")
	_t.that(p._command_panel.get_global_rect().end.y <= p._quick_bar.position.y, "sheet clears quick commands")
	_main._finish_with_winner(0, "胜负已定")
	_t.that(not hud.winner_label.text.is_empty() and not hud.winner_label.visible, "single result with saved winner text")


func _campaign_from_board() -> void:
	var p = _panel()
	var w = p.field_orders
	var rt = _main.runtime
	var d: DiplomacyState = rt.diplomacy
	var original := p.current_tab() as String
	_t.that(w.handle(_press(0)) and w.mode == Field.Mode.OWN and not w.actions.visible, "own turret opens upgrade only")
	w.close()
	var event := _press(2)
	event.device = InputEvent.DEVICE_ID_EMULATION
	_t.that(not w.handle(event), "ignore duplicate emulated touch")
	_main._construction_faction = 0
	_t.that(not w.handle(_press(1)), "does not take construction input")
	_main._construction_faction = -1
	_main._local_gravity_target_faction = 0
	_t.that(not w.handle(_press(1)), "does not take gravity input")
	_main._local_gravity_target_faction = -1
	_main._restore_barrier_active = true
	_t.that(not w.handle(_press(1)), "restore barrier")
	_main._restore_barrier_active = false
	_t.that(_main.propose_alliance(7, 6, 2, 2, 0).accepted, "attacking pair")
	_main._unhandled_input(_press(7))
	_t.eq(w.mode, Field.Mode.INTEL, "real input route opens intel")
	_t.that(w.warning.text.contains("合围我方") and w.warning.text.contains("集火"), "current threat")
	_t.that(w.truce.disabled and w.enlist.disabled and not w.surround.disabled, "hostile coalition cannot sign, may be targeted")
	w.surround.pressed.emit()
	_t.eq(w.mode, Field.Mode.PICK_ALLY, "choose a partner on board")
	_t.eq(w.candidates, [1, 2, 5], "only free neighbors selectable")
	w.handle(_press(4))
	_t.eq(w.mode, Field.Mode.PICK_ALLY, "invalid click does not sign")
	w.handle(_press(2))
	w.prices.get_child(2).pressed.emit()
	_t.eq(w.mode, Field.Mode.QUOTE, "click partner then adjust price")
	_t.eq(w.ally, 2, "selected partner")
	_t.eq(w.foe, 7, "clicked objective")
	_t.eq(p.visible_offer_cells(), _main.get_diplomacy_proposal_terms(0, 2, 2, 7).cells, "preview uses real terms")
	_t.that(not p._expanded and p.current_tab() == original, "no panel required")
	_t.that(not d.has_ally(0) and not d.has_pending_for(0), "no implicit land transfer")
	if w.cells.is_empty():
		_t.that(false, "quote has cells")
		return
	var field = rt.battlefield
	var xf: Transform2D = field.get_global_transform_with_canvas()
	for cell in w.cells:
		var pos: Vector2 = xf * ((Vector2(cell) + Vector2.ONE * 0.5) * field.cell_size)
		_t.that(not w.card.get_global_rect().has_point(pos), "no quote cell hidden")
	w.send.button_down.emit()
	_t.eq(field.transfer_cells([w.cells[0]], 0, 1), 1, "change the quoted border")
	w.refresh()
	w.send.pressed.emit()
	_t.that(not d.has_ally(0) and w.note.text.contains("边境有变"), "stale pointer-down quote cannot be sent")
	var before := int(field.owner_counts[0])
	var count: int = w.cells.size()
	w.send.button_down.emit()
	w.send.pressed.emit()
	_t.that(d.are_allies(0, 2) and d.goal(0) == 7, "actual partnership, correct objective")
	_t.eq(int(field.owner_counts[0]), before - count, "only confirmed amount paid")
	_t.that(w.mode == Field.Mode.RECEIPT and p.visible_offer_cells().is_empty(), "receipt clears hatching")
	w.handle(_press(2))
	_t.that(w.truce.disabled and w.surround.disabled, "cannot target ally or join twice")
	_main._toggle_pause()
	_t.that(w.mode == Field.Mode.CLOSED and not w.handle(_press(1)), "pause cancels")
	_main._toggle_pause()


func _reversed_order() -> void:
	var p = _panel()
	var w = p.field_orders
	for id in 6:
		if id == 4:
			continue
		var ev := _press(id)
		_t.that(w.handle(ev) and w.focus_id == id, "rotated seat %d" % id)
		_t.that(_rect_inside(w.card.get_global_rect(), p._view_size), "bounded card")
	_main._apply_view_size(Vector2(1152, 720))
	p._on_expand_pressed()
	_t.that(p.is_compact_layout() and p._expanded, "compact sheet initially open")
	var touch := InputEventScreenTouch.new()
	touch.position = _press(3).position
	touch.pressed = true
	_t.that(w.handle(touch) and not p._expanded and w.focus_id == 3, "touch picks partner and folds details")
	w.enlist.pressed.emit()
	_t.that(w.mode == Field.Mode.PICK_FOE and not w.candidates.has(3) and not w.candidates.has(4), "partner first")
	w.handle(_press(1))
	_t.that(w.mode == Field.Mode.QUOTE and w.foe == 1 and w.ally == 3, "target second")
	var esc := InputEventKey.new()
	esc.pressed = true
	esc.keycode = KEY_ESCAPE
	_t.that(w.handle(esc) and w.mode == Field.Mode.CLOSED and p.visible_offer_cells().is_empty(), "escape drops draft")
	_t.that(not _main.runtime.diplomacy.has_ally(4), "cancel costs nothing")
	w.handle(_press(3))
	var right := _press(1)
	right.button_index = MOUSE_BUTTON_RIGHT
	_t.that(w.handle(right) and not w.card.visible, "right click closes")
	w.handle(_press(3))
	_main.runtime.turrets[3].is_destroyed = true
	w.refresh()
	_t.that(w.mode == Field.Mode.CLOSED, "destroyed target clears menu")


func _truce() -> void:
	var w = _panel().field_orders
	w.handle(_press(1))
	_t.that(not w.enlist.visible and not w.surround.visible, "four factions have no campaign")
	w.truce.pressed.emit()
	_t.that(w.mode == Field.Mode.QUOTE and w.foe == -1 and not w.prices.visible, "fixed truce offer")
	_t.eq(w.cells, _main.get_diplomacy_proposal_terms(0, 1).cells, "default compensation")
	var empty := _press(1)
	empty.position = Vector2(8, 300)
	_t.that(w.handle(empty) and not w.card.visible, "click away cancels")
