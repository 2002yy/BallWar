extends Control

# Screen-space interaction only. Main owns the quote, transfer and AI response.
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const Campaign = preload("res://scripts/AllianceCampaign.gd")
const GOLD := Color("#ffda8c")
const FOE := Color("#ff967d")
const FRIEND := Color("#89ecd0")
const INK := Color("#091522")
enum Mode { CLOSED, INTEL, PICK_ALLY, PICK_FOE, QUOTE, RECEIPT }

var panel
var main
var mode := Mode.CLOSED
var focus_id := -1
var ally := -1
var foe := -1
var tier := 1
var hover := -1
var selected_gun
var hover_gun
var candidates: Array[int] = []
var tags := {}
var cells: Array = []
var pressed_cells: Array = []
var message := ""
var card := PanelContainer.new()
var title := Label.new()
var stats := Label.new()
var warning := Label.new()
var note := Label.new()
var actions := HBoxContainer.new()
var truce := Button.new()
var enlist := Button.new()
var surround := Button.new()
var prices := HBoxContainer.new()
var send := Button.new()
var hint := PanelContainer.new()
var instruction := Label.new()


func setup(command_panel) -> void:
	panel = command_panel
	main = panel._main
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	UI.apply_panel(card, true, 10, 12)
	card.custom_minimum_size.x = 276
	add_child(card)
	var box := VBoxContainer.new()
	card.add_child(box)
	box.add_theme_constant_override("separation", 6)
	var header := HBoxContainer.new()
	box.add_child(header)
	title.size_flags_horizontal = SIZE_EXPAND_FILL
	UI.apply_label(title, 17)
	header.add_child(title)
	var dismiss := Button.new()
	_button(header, dismiss, "关闭", close)
	dismiss.size_flags_horizontal = SIZE_SHRINK_END
	for line in [stats, warning, note]:
		UI.apply_label(line, 13, UI.TEXT_MUTED)
		box.add_child(line)
	note.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	note.add_theme_color_override("font_color", GOLD)
	box.add_child(actions)
	_button(actions, truce, "谈停火", _quote_truce)
	_button(actions, enlist, "邀其合围", _pick.bind(false))
	_button(actions, surround, "合围此方", _pick.bind(true))
	box.add_child(prices)
	for i in 3:
		var btn := Button.new()
		_button(prices, btn, "", _price.bind(i))
		btn.toggle_mode = true
	_button(box, send, "", _send)
	send.button_down.connect(func(): pressed_cells = cells.duplicate())
	send.custom_minimum_size.y = 36
	UI.apply_button(send, 14, true)
	for state in ["normal", "hover", "pressed"]:
		var box_style := UI.card_style(GOLD)
		box_style.bg_color = {"normal": Color("#ddb872"), "hover": GOLD, "pressed": Color("#c39250")}[state]
		send.add_theme_stylebox_override(state, box_style)
		send.add_theme_color_override("font_color" if state == "normal" else "font_" + state + "_color", INK)
	UI.apply_panel(hint, true, 9, 7)
	add_child(hint)
	var row := HBoxContainer.new()
	hint.add_child(row)
	UI.apply_label(instruction, 14, GOLD)
	row.add_child(instruction)
	_button(row, Button.new(), "取消", close)
	close()


func _button(parent: Control, b: Button, text: String, action: Callable) -> void:
	b.text = text
	b.focus_mode = FOCUS_NONE
	b.size_flags_horizontal = SIZE_EXPAND_FILL
	b.custom_minimum_size.y = 30
	UI.apply_button(b, 13)
	b.pressed.connect(action)
	parent.add_child(b)


func close() -> void:
	mode = Mode.CLOSED
	selected_gun = null
	hover_gun = null
	hover = -1
	focus_id = -1
	ally = -1
	foe = -1
	tier = 1
	cells = []
	pressed_cells = []
	message = ""
	candidates.clear()
	tags.clear()
	card.hide()
	hint.hide()
	queue_redraw()


func _available() -> bool:
	return is_instance_valid(main) and main.runtime != null and main.runtime.diplomacy != null \
		and main._player_command_panel == panel and panel._command_live() and not main.is_game_over \
		and not main.is_simulation_frozen() and main._construction_faction < 0 and main._local_gravity_target_faction < 0


func _alive(id: int) -> bool:
	return id >= 0 and main._diplomacy_faction_alive(id)


func _positions() -> Dictionary:
	var points := {}
	var rt = main.runtime
	var guns: Dictionary = rt.combat_turrets if not rt.combat_turrets.is_empty() else rt.turrets
	for gun in guns.values():
		if is_instance_valid(gun) and not gun.is_destroyed:
			points[gun] = gun.get_global_transform_with_canvas().origin
	return points


func _hit(pos: Vector2) -> int:
	if mode in [Mode.PICK_ALLY, Mode.PICK_FOE]:
		for id in tags:
			if candidates.has(id) and tags[id].has_point(pos):
				hover_gun = null
				return id
	var nearest := 26.0
	var id := -1
	hover_gun = null
	var points := _positions()
	for gun in points:
		var distance := pos.distance_to(points[gun])
		if distance < nearest:
			nearest = distance
			id = gun.faction_id
			hover_gun = gun
	return id if id != panel._ff() and id < main.runtime.faction_count else -1


func _anchors() -> Dictionary:
	var out := {}
	var points := _positions()
	for gun in points:
		var id: int = gun.faction_id
		if not out.has(id) or gun == main.runtime.turrets.get(id):
			out[id] = points[gun]
	if points.has(selected_gun) and selected_gun.faction_id == focus_id:
		out[focus_id] = points[selected_gun]
	if hover >= 0 and points.has(hover_gun) and hover_gun.faction_id == hover:
		out[hover] = points[hover_gun]
	return out


func handle(event: InputEvent) -> bool:
	if not _available():
		if mode != Mode.CLOSED or hover >= 0:
			close()
		return false
	if event is InputEventMouseMotion:
		var previous = hover_gun
		var id := _hit(event.position)
		if id != hover or hover_gun != previous:
			hover = id
			queue_redraw()
		return false
	if mode != Mode.CLOSED and ((event is InputEventKey and event.pressed and event.keycode == KEY_ESCAPE) \
			or (event is InputEventMouseButton and event.pressed and event.button_index == MOUSE_BUTTON_RIGHT)):
		close()
		return true
	if not ((event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT) or event is InputEventScreenTouch) \
			or not event.pressed or event.device == InputEvent.DEVICE_ID_EMULATION:
		return false
	var id := _hit(event.position)
	if id < 0:
		var active := mode != Mode.CLOSED
		close()
		return active
	var clicked = hover_gun
	if mode in [Mode.PICK_ALLY, Mode.PICK_FOE]:
		refresh()
		if candidates.has(id):
			if mode == Mode.PICK_ALLY:
				ally = id
			else:
				foe = id
			mode = Mode.QUOTE
			focus_id = id
			selected_gun = clicked
			hover = -1
			refresh()
		return true
	close()
	panel.close_faction_popup()
	if panel._compact and panel._expanded:
		panel._on_expand_pressed()
	mode = Mode.INTEL
	focus_id = id
	selected_gun = clicked
	refresh()
	return true


func _quote_truce() -> void:
	ally = focus_id
	foe = -1
	mode = Mode.QUOTE
	refresh()


func _pick(against: bool) -> void:
	foe = focus_id if against else -1
	ally = -1 if against else focus_id
	mode = Mode.PICK_ALLY if against else Mode.PICK_FOE
	hover = -1
	refresh()


func _price(value: int) -> void:
	tier = value
	message = ""
	pressed_cells = []
	refresh()


func _send() -> void:
	if mode != Mode.QUOTE or not _available():
		close()
		return
	var me: int = panel._ff()
	var fresh: Dictionary = main.get_diplomacy_proposal_terms(me, ally, tier, foe)
	if not fresh.ok or cells != fresh.cells or (not pressed_cells.is_empty() and pressed_cells != fresh.cells):
		pressed_cells = []
		message = "边境有变，请核对新的金色斜纹"
		refresh()
		return
	var actor := int(FactionAIState.Controller.HUMAN)
	var result: Dictionary = main.propose_alliance(me, ally, actor, tier, foe)
	if result.accepted:
		main._confirm_player_action(me, actor, "合围" if foe >= 0 else "停火")
		message = "盟约已生效 · 让出 %d 格" % result.cells
	elif result.pending:
		message = "提案已送达，等待对方回应"
	elif result.has("evaluation"):
		message = "提议被拒绝 · " + str(result.evaluation.reason)
	else:
		message = panel._diplomacy_reason(result.reason, ally, me)
	cells = []
	pressed_cells = []
	mode = Mode.RECEIPT
	focus_id = ally
	panel._refresh()
	refresh()


func _choices(me: int, against: bool, first_only := false) -> Array[int]:
	var options: Array[int] = []
	for id in main.runtime.faction_count:
		if id in [me, focus_id] or not _alive(id):
			continue
		if not against or main.get_diplomacy_proposal_terms(me, id, 1, focus_id).ok:
			options.append(id)
			if first_only:
				break
	return options


func _threat(me: int, id: int) -> void:
	var rt = main.runtime
	var d: DiplomacyState = rt.diplomacy
	var area: int = rt.battlefield.owner_counts.get(id, 0)
	var own: int = rt.battlefield.owner_counts.get(me, 0)
	stats.text = "领土 %d 格    火力 %d    存活炮塔 %d" % [area, main.get_faction_fire_inventory(id), rt.turret_roster.live_ids(id).size()]
	var goal := d.goal(id)
	var group := PackedStringArray()
	for side in d.group(id):
		if side != id:
			group.append("我方" if side == me else panel._faction_name(side))
	warning.add_theme_color_override("font_color", FOE if goal == me else UI.TEXT)
	if goal == me:
		var phase: int = (main.match_tick - d.alliance_started_tick[d.host(id)]) % DiplomacyState.SALVO_PERIOD
		var active := phase < DiplomacyState.SALVO_TICKS
		var left := d.remaining(id, main.match_tick)
		var next := DiplomacyState.SALVO_PERIOD - phase
		var timing := "正集火" if active else ("%.1f 秒后集火" % (next / 60.0) if next < left else "即将结束")
		warning.text = "正与%s合围我方 · %s" % ["、".join(group), timing]
	elif goal >= 0:
		warning.text = "与%s合围%s" % ["、".join(group), panel._faction_name(goal)]
	elif not group.is_empty():
		warning.text = "与%s停火中" % "、".join(group)
	else:
		warning.text = "暂无盟约  ·  " + ("领土相当" if own == area else "比我方%s %d 格" % ["多" if area > own else "少", absi(area - own)])


func refresh() -> void:
	if mode == Mode.CLOSED:
		return
	if not _available() or not _alive(focus_id) or (ally >= 0 and not _alive(ally)) or (foe >= 0 and not _alive(foe)):
		close()
		return
	var me: int = panel._ff()
	var d: DiplomacyState = main.runtime.diplomacy
	var picking := mode in [Mode.PICK_ALLY, Mode.PICK_FOE]
	var campaign := Campaign.enabled(main.runtime)
	card.visible = not picking
	hint.visible = picking
	queue_redraw()
	if picking:
		candidates = _choices(me, mode == Mode.PICK_ALLY)
		if mode == Mode.PICK_FOE and not main.get_diplomacy_proposal_terms(me, ally).ok:
			candidates.clear()
		if candidates.is_empty():
			instruction.text = "局势有变，暂无可选阵营"
		elif mode == Mode.PICK_ALLY:
			instruction.text = "合围%s    点亮圈炮塔选盟友" % panel._faction_name(foe)
		else:
			instruction.text = "联合%s    点亮圈炮塔选目标" % panel._faction_name(ally)
		hint.reset_size()
		hint.position = ((size - hint.size) * 0.5).floor()
		return
	title.text = panel._faction_name(focus_id) + "   /   战场情报"
	title.add_theme_color_override("font_color", GameConfig.faction_color(focus_id).lightened(0.56))
	if mode != Mode.QUOTE:
		_threat(me, focus_id)
	actions.visible = mode == Mode.INTEL
	prices.visible = mode == Mode.QUOTE and campaign
	send.visible = mode == Mode.QUOTE
	if mode == Mode.INTEL:
		var terms: Dictionary = main.get_diplomacy_proposal_terms(me, focus_id)
		truce.disabled = not terms.ok
		enlist.visible = campaign
		enlist.disabled = not terms.ok
		surround.visible = campaign
		surround.disabled = not campaign or d.has_ally(me) or _choices(me, true, true).is_empty()
		note.text = "可谈判 · 可让边境 %d 格" % terms.eligible.size() if terms.ok else panel._diplomacy_reason(terms.reason, focus_id, me)
		if d.are_allies(me, focus_id):
			note.text = "我方盟友"
		elif d.goal(focus_id) == me:
			note.text = "合围还剩 %d 秒" % ceili(d.remaining(focus_id, main.match_tick) / 60.0)
			if not surround.disabled:
				note.text += "   ·   可邀请邻国反击"
		elif not surround.disabled and not terms.ok:
			note.text = "无法直接结盟 · 可邀请邻国合围此方"
	elif mode == Mode.QUOTE:
		var terms: Dictionary = main.get_diplomacy_proposal_terms(me, ally, tier, foe)
		cells = terms.cells
		var plan := "与%s停火" % panel._faction_name(ally) if foe < 0 else "联合%s合围%s" % [panel._faction_name(ally), panel._faction_name(foe)]
		title.text = plan
		title.add_theme_color_override("font_color", GOLD)
		stats.text = "合围 60 秒    前 15 秒不可背盟" if foe >= 0 else "对方接受后让地，解除盟约时不退"
		warning.text = "每 6 秒集火 2 秒，消耗各自弹药" if foe >= 0 else "停火期间双方无法互相攻击"
		warning.add_theme_color_override("font_color", UI.TEXT)
		send.disabled = not terms.ok
		send.text = "确认提议  ·  让出 %d 格" % cells.size() if terms.ok else "暂不可提议"
		note.text = (message if not message.is_empty() else "金色斜纹是将让出的土地") if terms.ok else panel._diplomacy_reason(terms.reason, ally, me)
		if campaign:
			for i in 3:
				var btn: Button = prices.get_child(i)
				var offer: Dictionary = terms if i == tier else main.get_diplomacy_proposal_terms(me, ally, i, foe)
				btn.text = ["少量", "标准", "高价"][i] + " %d" % offer.count
				btn.set_pressed_no_signal(i == tier)
				btn.disabled = not offer.ok
	else:
		note.text = message
	_place()


func _place() -> void:
	card.reset_size()
	var points := _anchors()
	if not points.has(focus_id):
		close()
		return
	var p: Vector2 = points[focus_id]
	var end := size - card.size - Vector2(10, 54)
	if not panel._compact:
		end.x = minf(end.x, panel._command_panel.position.x - card.size.x - 10)
	var start := Vector2(10, 96)
	end = end.max(start)
	var best := INF
	var field = main.runtime.battlefield
	var xf: Transform2D = field.get_global_transform_with_canvas()
	# Leave the offered cells visible, including on rotated boards.
	var offsets := [Vector2(42, -card.size.y / 2), Vector2(-42 - card.size.x, -card.size.y / 2),
		Vector2(-card.size.x / 2, 42), Vector2(-card.size.x / 2, -42 - card.size.y)]
	var chambers: Array = main._chamber_screen_rects()
	offsets.append_array([Vector2(start.x - p.x, -card.size.y / 2), Vector2(end.x - p.x, -card.size.y / 2)])
	if not cells.is_empty():
		offsets.append_array([start - p, end - p, Vector2(start.x, end.y) - p, Vector2(end.x, start.y) - p])
	for offset in offsets:
		var pos: Vector2 = (p + offset).clamp(start, end)
		var area := Rect2(pos, card.size).grow(30)
		var score := pos.distance_to(p + offset) + p.distance_to(pos + card.size / 2) * 0.2
		for chamber in chambers:
			if Rect2(pos, card.size).intersects(chamber):
				score += 130
		for cell in cells:
			if area.has_point(xf * ((Vector2(cell) + Vector2.ONE * 0.5) * field.cell_size)):
				score += 2000
		for id in points:
			if area.has_point(points[id]):
				score += 1000 if id in [focus_id, ally, foe] else 250
		if score < best:
			best = score
			card.position = pos.floor()


func _draw() -> void:
	if (mode == Mode.CLOSED and hover < 0) or not _available():
		return
	var points := _anchors()
	tags.clear()
	var font := ThemeDB.fallback_font
	for id in points:
		var p: Vector2 = points[id]
		var selectable := mode in [Mode.PICK_ALLY, Mode.PICK_FOE] and candidates.has(id)
		var hovered: bool = id == hover and (mode == Mode.CLOSED or selectable)
		if id not in [focus_id, ally, foe] and not selectable and not hovered:
			continue
		var color := FOE if id == foe else (FRIEND if id == ally else GOLD)
		if selectable:
			color = FRIEND if mode == Mode.PICK_ALLY else FOE
		var radius := 25.0 if hovered else 22.0
		if selectable:
			for k in 4:
				var angle := PI * 0.25 + k * PI * 0.5
				draw_arc(p, 29, angle - 0.28, angle + 0.28, 9, INK, 6, true)
				draw_arc(p, 29, angle - 0.28, angle + 0.28, 9, color, 3, true)
		draw_arc(p, radius, 0, TAU, 48, INK, 5, true)
		draw_arc(p, radius, 0, TAU, 48, color, 2.5, true)
		var tag := ""
		if selectable:
			tag = panel._faction_name(id)
		elif mode == Mode.CLOSED and id == hover:
			tag = panel._faction_name(id) + " · 点击外交"
		elif mode == Mode.RECEIPT and not main.runtime.diplomacy.are_allies(panel._ff(), ally):
			continue
		elif id == foe:
			tag = "目标"
		elif id == ally:
			tag = "盟友" if mode == Mode.RECEIPT and main.runtime.diplomacy.are_allies(panel._ff(), ally) else "拟邀"
		if tag.is_empty():
			continue
		var w := font.get_string_size(tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x + 14.0
		var at := p + Vector2(-w / 2, 44 if p.y < 160 else -54)
		var label_rect := Rect2(at, Vector2(w, 22))
		if selectable:
			tags[id] = label_rect
		draw_rect(label_rect, INK)
		draw_string(font, at + Vector2(7, 16), tag, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, color)
