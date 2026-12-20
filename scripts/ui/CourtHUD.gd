extends Control

const Court = preload("res://scripts/RoyalCourt.gd")
const UI = preload("res://scripts/ui/NeutralTheme.gd")
const GOLD := Color("#ffda8b")
const INK := Color("#101924")
var main
var c
var brief := Label.new()
var clues := Button.new()
var book := PanelContainer.new()
var rows := []
var markers := []


func setup(battle) -> void:
	name = "Objective"
	main = battle
	c = main.runtime.contest
	mouse_filter = MOUSE_FILTER_IGNORE
	add_child(brief)
	brief.mouse_filter = MOUSE_FILTER_IGNORE
	UI.apply_label(brief, 16, GOLD)
	brief.add_theme_constant_override("outline_size", 5)
	brief.add_theme_color_override("font_outline_color", INK)
	for i in 3:
		var marker := Button.new()
		marker.focus_mode = Control.FOCUS_NONE
		UI.apply_button(marker, 15)
		marker.add_theme_stylebox_override("normal", UI.card_style(GOLD))
		marker.tooltip_text = "每 16 秒可集火 10 秒。九格占五格控制，合围与边境命令优先。"
		marker.pressed.connect(c.command.bind(main, Court.FIRST_GATE + i))
		markers.append(marker)
		add_child(marker)
	add_child(clues)
	UI.apply_button(clues, 16)
	clues.toggle_mode = true
	clues.text = "查看线索"
	clues.toggled.connect(_toggle)
	add_child(book)
	book.hide()
	book.add_theme_stylebox_override("panel", UI.card_style(GOLD))
	var box := VBoxContainer.new()
	book.add_child(box)
	for i in 10:
		var row := Label.new()
		UI.apply_label(row, 16, GOLD if i == 0 else Color("#d5e3ee"))
		box.add_child(row)
		rows.append(row)
	rows[0].text = "最近集火令   /   出局亮身份   /   占五格夺门"
	rows[8].text = "君主与两禁卫消灭三叛军，叛军要破城。"
	rows[9].text = "野心家存活且占两门，破城时独胜。"
	_process(0)


func _toggle(open: bool) -> void:
	book.visible = open
	clues.text = "收起线索" if open else "查看线索"


func _process(_delta: float) -> void:
	if not is_instance_valid(main) or not is_instance_valid(c) or main.runtime.contest != c or main.is_game_over:
		hide()
		return
	var rt = main.runtime
	var me: int = rt.human_faction
	var age: int = main.match_tick - c.times[me]
	var status := "点门楼或敌炮"
	if not main._diplomacy_faction_alive(me):
		status = "观战 · 等待终局"
	elif rt.turrets[me].is_destroyed:
		status = "主炮已毁"
	elif age < Court.DURATION:
		status = "%s %d秒" % [c.clue(me), ceili((Court.DURATION - age) / 60.0)]
	elif age < Court.RESET:
		status = "集火冷却 %d秒" % ceili((Court.RESET - age) / 60.0)
	var width := 166.0
	for rect in main._chamber_screen_rects():
		width = minf(width, rect.position.x - 18.0)
	brief.add_theme_font_size_override("font_size", 15 if width < 140 else 17)
	brief.position = Vector2(10, main._view_size.y - 222)
	brief.text = "%s  ·  %d 门\n%s\n%s" % [c.roles[me], c.owners.count(me), c.mission(me), status]
	clues.position = brief.position + Vector2(0, 90)
	clues.size = Vector2(maxf(102, width), 38)
	if book.visible:
		for f in 7:
			var live: bool = main._diplomacy_faction_alive(f)
			var ident: String = c.visible_role(f, me, live)
			rows[f + 1].text = "%s   %s%s   ·   %s   /   攻城令 %d 次" % [GameConfig.faction_name(f),
				"" if live else "已亡·", ident, c.clue(f), c.sieges[f]]
			rows[f + 1].add_theme_color_override("font_color", GameConfig.faction_color(f).lightened(0.52))
		book.reset_size()
		book.position = Vector2(10, clues.position.y - book.size.y - 8)
	var field = rt.battlefield
	var xf: Transform2D = get_global_transform_with_canvas().affine_inverse() * field.get_global_transform_with_canvas()
	for i in 3:
		var p: Vector2 = xf * (Rect2(MapRules.COURT_GATES[i]).get_center() * field.cell_size)
		var marker: Button = markers[i]
		var f: int = c.owners[i]
		var mine := 0 if c.progress[i].is_empty() else int(c.progress[i][me])
		var value: String = GameConfig.faction_name(f) if f >= 0 else ("我%d/5" % mine if mine else "中立")
		marker.disabled = not c.ready(main, me)
		marker.text = Court.GATES[i] + " " + value
		var tint: Color = GOLD if f < 0 else GameConfig.faction_color(f).lightened(0.48)
		marker.add_theme_color_override("font_color", tint)
		marker.add_theme_color_override("font_disabled_color", tint)
		marker.reset_size()
		marker.position = (p - Vector2(marker.size.x * 0.5, marker.size.y + 2 * field.cell_size)).round()
	queue_redraw()


func _draw() -> void:
	if not is_instance_valid(c):
		return
	var field = main.runtime.battlefield
	var xf: Transform2D = get_global_transform_with_canvas().affine_inverse() * field.get_global_transform_with_canvas()
	for i in 3:
		var path := PackedVector2Array()
		for corner in [Vector2.ZERO, Vector2.RIGHT, Vector2.ONE, Vector2.DOWN, Vector2.ZERO]:
			path.append(xf * ((Vector2(MapRules.COURT_GATES[i].position) + corner * 3.0) * field.cell_size))
		draw_polyline(path, INK, 5, true)
		draw_polyline(path, GOLD if c.owners[i] < 0 else GameConfig.faction_color(c.owners[i]).lightened(0.4), 2, true)
	var pos: Vector2 = xf * (Vector2.ONE * 36 * field.cell_size) + Vector2(0, -34)
	draw_circle(pos, 14, INK)
	draw_string(ThemeDB.fallback_font, pos + Vector2(-9, 6), "王", HORIZONTAL_ALIGNMENT_CENTER, 18, 17, GOLD)
