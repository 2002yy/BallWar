extends Control

const Rules = preload("res://scripts/Contest.gd")
const ThemeUI = preload("res://scripts/ui/NeutralTheme.gd")
const GOLD := Color("#ffda8b")
var main
var c
var commands := Control.new()
var order := Button.new()
var status := Label.new()
var wings: Array[Button] = []
var slim := false
var last_view := Vector2.ZERO


func setup(battle) -> void:
	name = "Objective"
	main = battle
	c = main.runtime.contest
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	commands.mouse_filter = Control.MOUSE_FILTER_IGNORE
	add_child(commands)
	commands.add_child(status)
	commands.add_child(order)
	status.mouse_filter = Control.MOUSE_FILTER_IGNORE
	status.add_theme_font_size_override("font_size", 16)
	status.add_theme_color_override("font_color", GOLD)
	status.add_theme_constant_override("outline_size", 5)
	status.add_theme_color_override("font_outline_color", Color("#101924"))
	status.position = Vector2(12, 0)
	order.position = Vector2(12, 54)
	order.custom_minimum_size = Vector2(164, 38)
	order.add_theme_color_override("font_disabled_color", Color("#d7dce4"))
	order.add_theme_font_size_override("font_size", 16)
	order.add_theme_stylebox_override("normal", ThemeUI.card_style(GOLD))
	order.tooltip_text = "首炮起集火 6 秒，20 秒后可再用。待发时再点撤销。合围与边境指令优先。"
	order.pressed.connect(c.call_focus.bind(main))
	if c.mode == Rules.THRONE:
		for delta in [1, 5]:
			var f: int = (main.runtime.human_faction + delta) % 6
			var button := Button.new()
			button.name = "Flank%d" % f
			button.position = Vector2(12 + wings.size() * 84, 98)
			button.custom_minimum_size = Vector2(80, 36)
			button.add_theme_font_size_override("font_size", 16)
			button.add_theme_color_override("font_color", GameConfig.faction_color(f).lightened(0.35))
			button.add_theme_color_override("font_disabled_color", Color("#aabbcb"))
			button.text = "攻" + GameConfig.faction_name(f)
			button.tooltip_text = "转向邻国主炮 6 秒，与集火王座共用冷却。盟友不可选。"
			button.pressed.connect(c.call_focus.bind(main, f))
			commands.add_child(button)
			wings.append(button)
	_process(0)


func _fit() -> void:
	var margin: float = main._view_size.x
	for rect in main._chamber_screen_rects():
		margin = minf(margin, rect.position.x)
	var inset := 0.0
	var desk = get_parent()._field_desk
	if desk != null:
		# The objective controls share the briefing's left edge. Reserve space
		# for both wing buttons before deciding whether to stack them.
		inset = maxf(0, desk.edge - 12)
		margin -= inset
	slim = margin < 184
	var width := clampf(floorf(margin - 16), 96, 164)
	if desk != null:
		width = minf(width, desk.width)
		slim = slim or width < 164
	# Keep the board overlay at canvas origin even when the narrow command
	# column needs a negative inset. Godot culls off-screen control origins.
	var x := inset if desk != null else (-4.0 if slim else 0.0)
	var bottom := 248 if slim and not wings.is_empty() else 210
	commands.position = Vector2(x, main._view_size.y - bottom - (10 if desk != null else 0))
	status.add_theme_font_size_override("font_size", 15 if slim else 16)
	order.add_theme_font_size_override("font_size", 15 if slim else 16)
	order.custom_minimum_size.x = width
	order.reset_size()
	for i in wings.size():
		wings[i].position = Vector2(12, 98 + 40 * i) if slim else Vector2(12 + 84 * i, 98)
		wings[i].custom_minimum_size.x = width if slim else 80
		wings[i].reset_size()


func _process(_delta: float) -> void:
	if not is_instance_valid(main) or not is_instance_valid(c) or main.runtime.contest != c or main.runtime.diplomacy == null:
		hide()
		return
	visible = not main.is_game_over
	if not visible:
		return
	if last_view != main._view_size:
		last_view = main._view_size
		_fit()
	var me: int = main.runtime.human_faction
	var throne: bool = c.mode == Rules.THRONE
	var age: int = main.match_tick - c.called
	var alive: bool = main._diplomacy_faction_alive(me) and not main.runtime.turrets[me].is_destroyed
	order.visible = alive
	order.disabled = age < Rules.CYCLE or main.is_simulation_frozen()
	for i in wings.size():
		var neighbor: int = (me + [1, 5][i]) % 6
		wings[i].visible = alive
		wings[i].text = ("撤销" if c.pending == neighbor else "攻") + GameConfig.faction_name(neighbor)
		wings[i].disabled = order.disabled or not c.can_flank(main, me, neighbor)
	var action := "集火王座" if throne else "集火敌都"
	if not throne and main.runtime.diplomacy != null and main.runtime.diplomacy.are_allies(me, 3 - c.patron[me]):
		order.disabled = true
		action = "与敌都停火中"
	elif c.pending == -1:
		action = "待发 · 撤销"
	elif c.pending >= 0:
		action = "改攻王座"
	elif age < Rules.BURST:
		var label := "攻" + GameConfig.faction_name(c.flank) if c.flank >= 0 else action
		if not main.runtime.diplomacy.orders.get(me, {}).get("focus", false):
			label = "合围优先" if main.runtime.diplomacy.goal(me) >= 0 else "等待瞄准"
		action = label + "  %d 秒" % ceili((Rules.BURST - age) / 60.0)
	elif age < Rules.CYCLE:
		action += "  %d 秒" % ceili((Rules.CYCLE - age) / 60.0)
	order.text = action.replace("  ", " ").replace("集火", "攻").replace("与敌都停火中", "停火中") if slim else action
	if throne:
		var line := "王座待夺" if c.king < 0 else "%s守城  %d 秒" % [GameConfig.faction_name(c.king), ceili((Rules.HOLD - c.held) / 60.0)]
		status.text = line + "\n我方 %d 格  ·  夺 9 守 4" % c.tiles[me]
		if slim:
			status.text = line.replace("守城  ", " ") + "\n%d 格  夺9守4" % c.tiles[me]
	else:
		var home: int = c.patron[me]
		status.text = ("首都指挥" if home == me else "暗卫 · 守" + GameConfig.faction_name(home)) \
			+ "\n击破" + GameConfig.faction_name(3 - home) + "主炮"
		if not alive:
			status.text += "\n随队结算"
	queue_redraw()


func _draw() -> void:
	if not is_instance_valid(c) or not is_instance_valid(main.runtime.battlefield):
		return
	var field = main.runtime.battlefield
	var xf: Transform2D = get_global_transform_with_canvas().affine_inverse() * field.get_global_transform_with_canvas()
	if c.mode == Rules.THRONE:
		# One live copper pip per remaining hit, directly on each breakable gate.
		var terrain = field.fortress
		if terrain != null:
			for gate in range(1, terrain.wall_count() + 1):
				if not terrain.is_wall_breakable(gate) or not terrain.is_wall_active(gate):
					continue
				var rect: Rect2 = terrain.wall_rect(gate)
				var step := Vector2.RIGHT if rect.size.x > rect.size.y else Vector2.DOWN
				for pip in terrain.wall_hp(gate):
					draw_circle(xf * (rect.get_center() + step * (pip - 1) * field.cell_size), 2, GOLD)
		var center := xf * (Vector2.ONE * float(field.cell_size) * 36.0)
		var half := xf.x * float(field.cell_size) * 2.0
		var down := xf.y * float(field.cell_size) * 2.0
		var pts := PackedVector2Array([center-half-down, center+half-down, center+half+down, center-half+down, center-half-down])
		draw_polyline(pts, Color("#111923"), 5.0, true)
		draw_polyline(pts, GOLD, 2.0, true)
		if c.king >= 0:
			draw_arc(center, half.length() * 1.65, -PI / 2, -PI / 2 + TAU * c.held / Rules.HOLD,
				60, GameConfig.faction_color(c.king).lightened(0.24), 5, true)
	else:
		for f in [0, 3]:
			var gun = main.runtime.turrets.get(f)
			if not is_instance_valid(gun):
				continue
			var pos: Vector2 = get_global_transform_with_canvas().affine_inverse() * gun.get_global_transform_with_canvas().origin
			var home: bool = f == c.patron[main.runtime.human_faction]
			var label := "守" if home else "攻"
			var badge := pos + Vector2(36, -12)
			draw_circle(badge, 14, Color("#101924"))
			draw_circle(badge, 13, GOLD if home else Color("#ff987d"), false, 2, true)
			draw_string(get_theme_default_font(), badge + Vector2(-11, 6), label,
				HORIZONTAL_ALIGNMENT_CENTER, 22, 17, GOLD if home else Color("#ff987d"))
