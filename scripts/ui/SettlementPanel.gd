extends Control

const Rules = preload("res://scripts/Aftermath.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const CREST = preload("res://assets/ui/joint_guard.png")
var panel
var card := PanelContainer.new()
var title := Label.new()
var offer := Label.new()
var legend := Label.new()
var tip := Label.new()
var rail := ProgressBar.new()
var actions: Array[Button] = []
var proposals := []
var pressed := {}
var hover := 0
var stale := false


func setup(owner_panel) -> void:
	panel = owner_panel
	mouse_filter = MOUSE_FILTER_IGNORE
	set_anchors_and_offsets_preset(PRESET_FULL_RECT)
	UI.apply_panel(card, true, 9, 7)
	add_child(card)
	var box := VBoxContainer.new()
	card.add_child(box)
	var head := HBoxContainer.new()
	box.add_child(head)
	var crest := TextureRect.new()
	crest.texture = CREST
	crest.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	crest.custom_minimum_size = Vector2(21, 21)
	head.add_child(crest)
	head.add_child(title)
	UI.apply_label(title, 16, UI.WARN)
	rail.show_percentage = false
	rail.max_value = Rules.WINDOW
	rail.custom_minimum_size.y = 3
	for key in ["background", "fill"]:
		var style := StyleBoxFlat.new()
		style.bg_color = UI.WARN if key == "fill" else UI.BORDER
		rail.add_theme_stylebox_override(key, style)
	box.add_child(rail)
	box.add_child(offer)
	box.add_child(legend)
	UI.apply_label(offer, 15)
	UI.apply_label(legend, 14, UI.TEXT)
	for i in 3:
		var b := Button.new()
		UI.apply_button(b, 15, i == 0)
		b.custom_minimum_size.y = 36
		b.focus_mode = FOCUS_NONE
		b.mouse_entered.connect(_preview.bind(i))
		b.mouse_exited.connect(_preview.bind(0))
		b.button_down.connect(_capture.bind(i))
		b.pressed.connect(_commit.bind(i))
		actions.append(b)
		box.add_child(b)
	box.add_child(tip)
	UI.apply_label(tip, 14, UI.WARN)
	hide()


func _capture(i: int) -> void:
	if visible and i < proposals.size():
		pressed = proposals[i]


func _preview(i: int) -> void:
	hover = i
	stale = false
	if visible and not proposals.is_empty():
		_update_tip()
	queue_redraw()


func _commit(i: int) -> void:
	if not visible or pressed.is_empty():
		return
	var main = panel._main
	stale = not Rules.choose(main, panel._ff(), i, pressed)
	pressed = {}
	refresh()


func refresh() -> void:
	var main = panel._main
	var d = main.runtime.diplomacy
	var me: int = panel._ff()
	if d == null or d.talks.is_empty() or not panel._command_live() or main.is_game_over or main.is_simulation_frozen():
		hide()
		return
	var row := Rules.find_for(d, me)
	if row.is_empty() or row.a != me:
		hide()
		return
	if not visible:
		hover = 0
		stale = false
		pressed = {}
		show()
	var margin := 278.0
	for rect in main._chamber_screen_rects():
		margin = minf(margin, rect.position.x)
	var slim := margin < 223
	var width := clampf(floorf(margin - 18), 119, 246)
	var notice: Rect2 = main._court_notice_rect()
	if notice.has_area():
		width = notice.size.x
	card.custom_minimum_size.x = width
	card.position = Vector2(notice.position.x if notice.has_area() else 9.0, 286)
	var remaining: int = maxi(0, row.start + Rules.WINDOW - main.match_tick)
	rail.value = remaining
	title.text = "划界 %ds" % ceili(remaining / 60.0) if slim else "战后划界   ·   %.1f 秒" % (remaining / 60.0)
	var partner: String = panel._faction_name(row.b)
	offer.text = partner + ["提议平分", "愿意让利", "要求多拿"][row.second]
	legend.text = "我方  /  " + partner if slim else "分配%s边境    我方  /  %s" % [panel._faction_name(row.foe), partner]
	var land := Rules.borders(main, row)
	proposals.clear()
	for i in 3:
		var deal := Rules.quote(row, i, land)
		proposals.append({"start": row.start, "foe": row.foe, "deal": deal})
		var label: String = ["接受", "让利", "争抢"][i]
		var counts := "%d / %d" % [deal.cells[0].size(), deal.cells[1].size()]
		actions[i].text = label + (" " if slim else "           ") + counts
		actions[i].add_theme_color_override("font_color", [UI.TEXT, UI.SUCCESS, UI.DANGER][i])
	_update_tip()
	card.reset_size()
	queue_redraw()


func _update_tip() -> void:
	var message: String = ["超时自动接受", "提升对方好感", "对方将记仇"][hover]
	if proposals[hover].deal.conflict:
		message = "争抢将两败俱伤"
	if stale:
		message = "边界变化，请重选"
	tip.text = message


func _draw() -> void:
	if proposals.is_empty():
		return
	var rt = panel._main.runtime
	var row := Rules.find_for(rt.diplomacy, panel._ff())
	if row.is_empty():
		return
	var xf: Transform2D = rt.battlefield.get_global_transform_with_canvas()
	var step: float = rt.battlefield.cell_size
	var preview: Array = proposals[hover].deal.cells
	for i in 2:
		var tint := GameConfig.faction_color(row.a if i == 0 else row.b)
		for cell in preview[i]:
			var points := PackedVector2Array()
			for corner in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, Vector2.ZERO]:
				points.append(xf * ((Vector2(cell) + corner) * step))
			draw_colored_polygon(points.slice(0, 4), tint)
			draw_polyline(points, Color("#fff2be") if i == 0 else Color("#d1fff4"), 1.4)
			draw_line(points[i], points[i + 2], Color.WHITE, 1.0)
