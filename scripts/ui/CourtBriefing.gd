extends Control

# Only the observing player's private role is passed to this readout.
const Court = preload("res://scripts/RoyalCourt.gd")
const ART = preload("res://assets/ui/court_seals.png")
const ROLES := [Court.LORD, Court.GUARD, Court.REBEL, Court.CLAIMANT]
const PAPER := Color("#f0f4f7")
const QUIET := Color("#b1c5d4")
const MINT := Color("#92e2ce")
const RULE := Color("#455968")
var body := SystemFont.new()
var title := SystemFont.new()
var _state := []
var _icons := []
var _panels := {}
var _tabs := {}
var _back := StyleBoxFlat.new()


func _init() -> void:
	name = "CourtBriefing"
	mouse_filter = Control.MOUSE_FILTER_IGNORE
	for face in [body, title]:
		face.font_names = PackedStringArray(["Noto Sans SC", "Microsoft YaHei UI", "PingFang SC", "Noto Sans CJK SC"])
	title.font_weight = 650
	_back.bg_color = Color("#101d28", 0.96)
	_back.set_corner_radius_all(8)
	_back.corner_radius_top_left = 0
	_back.corner_radius_bottom_left = 0
	for i in 9:
		var icon := AtlasTexture.new()
		icon.atlas = ART
		icon.region = Rect2(i % 3 * 128, i / 3 * 128, 128, 128)
		icon.filter_clip = true
		_icons.append(icon)


func _button(button: Button, index: int, enabled: bool) -> void:
	button.icon = _icons[index] if enabled else null
	if enabled:
		button.add_theme_constant_override("icon_max_width", 16)
		button.add_theme_constant_override("h_separation", 4)
		button.add_theme_color_override("icon_pressed_color", Color("#14222d"))
		button.add_theme_color_override("icon_hover_pressed_color", Color("#14222d"))
	else:
		button.remove_theme_constant_override("icon_max_width")
		button.remove_theme_constant_override("h_separation")
		button.remove_theme_color_override("icon_pressed_color")
		button.remove_theme_color_override("icon_hover_pressed_color")


# Only switch themes on entry or F7. The regular HUD owns input and layout.
func set_study(enabled: bool, hud) -> void:
	var panel = hud.get_parent()
	var theme_override := Theme.new()
	theme_override.default_font = body
	for node in [panel._command_panel, panel._quick_bar, hud.clues, hud.book]:
		node.theme = theme_override if enabled else null
	for node in [panel._command_panel, panel._quick_bar]:
		if enabled:
			var current: StyleBoxFlat = node.get_theme_stylebox("panel")
			_panels[node] = current
			var surface := current.duplicate() as StyleBoxFlat
			surface.bg_color = Color("#101e29")
			surface.border_color = Color("#435665")
			surface.border_width_top = 1
			if node == panel._command_panel:
				surface.content_margin_left = 6
				surface.content_margin_right = 6
			surface.set_corner_radius_all(5)
			node.add_theme_stylebox_override("panel", surface)
		elif _panels.has(node):
			node.add_theme_stylebox_override("panel", _panels[node])
			_panels.erase(node)
	for tab in panel._tab_buttons.values():
		if enabled:
			var original: StyleBoxFlat = tab.get_theme_stylebox("pressed")
			_tabs[tab] = original
			var pressed := original.duplicate() as StyleBoxFlat
			pressed.bg_color = Color("#ace1d6")
			pressed.border_color = Color("#c4ede5")
			tab.add_theme_stylebox_override("pressed", pressed)
			tab.add_theme_stylebox_override("hover_pressed", pressed)
			tab.add_theme_color_override("font_hover_pressed_color", Color("#14222d"))
		else:
			tab.add_theme_stylebox_override("pressed", _tabs[tab])
			tab.add_theme_stylebox_override("hover_pressed", _tabs[tab])
			tab.remove_theme_color_override("font_hover_pressed_color")
			_tabs.erase(tab)
	for group in [panel._direction_buttons, panel._quick_direction_buttons]:
		for i in group.size():
			_button(group[i], 4 + i, enabled)
	_button(hud.clues, 7, enabled)
	for button in panel._action_buttons.values():
		button.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART if enabled else TextServer.AUTOWRAP_OFF
	for value in panel._resource_labels.values():
		if enabled:
			value.add_theme_font_override("font", title)
		else:
			value.remove_theme_font_override("font")
	for ch in hud.main.runtime.chambers.values():
		ch.set_court_font(title if enabled else null)
	panel.set_court_preview(enabled)


func update_info(hud, width: float, role: String, gates: int, mission: String, status: String) -> void:
	var news := []
	if hud.public_line.visible:
		news.append([hud.public_line.text, Color("#a4c9ea")])
	news.append([hud.pledge.text, QUIET])
	if hud.private_line.visible:
		news.append([hud.private_line.text, MINT])
	var next := [role, gates, mission, status, news]
	if _state == next and is_equal_approx(size.x, width):
		return
	_state = next
	size = Vector2(width, (104 if news.size() == 3 else 116) + news.size() * _news_height(news.size()))
	queue_redraw()


func _news_height(count: int) -> int:
	return 43 if count == 3 else 59


func _line(text: String, x: float, baseline: float, point: int, color: Color, strong := false, end := 0.0) -> void:
	var face: Font = title if strong else body
	var available := size.x - x - end
	while point > 12 and face.get_string_size(text, HORIZONTAL_ALIGNMENT_LEFT, -1, point).x > available:
		point -= 1
	draw_string(face, Vector2(x, baseline), text, HORIZONTAL_ALIGNMENT_LEFT, available, point, color)


func _draw() -> void:
	if _state.is_empty():
		return
	draw_style_box(_back, Rect2(-10, -13, size.x + 16, size.y + 60))
	var role: String = _state[0]
	var news: Array = _state[4]
	var narrow := size.x < 145
	var y := 0.0
	for message in news:
		var lines: PackedStringArray = message[0].split("\n", true, 1)
		_line(lines[0], 0, y + 16, 15 if narrow else 16, message[1])
		_line(lines[1], 0, y + (35 if news.size() == 3 else 39), 15 if narrow else 16, QUIET if message[1] == QUIET else PAPER)
		y += _news_height(news.size())
	draw_line(Vector2(0, y), Vector2(size.x, y), RULE, 1)
	var index := ROLES.find(role)
	if index >= 0:
		draw_texture_rect(_icons[index], Rect2(0, y + 14, 25, 25), false)
	_line(role, 31, y + 34, 20 if narrow else 22, PAPER, true, 38)
	_line("%d 门" % _state[1], size.x - 34, y + 33, 15, QUIET)
	_line(_state[2], 0, y + 65, 17 if narrow else 18, PAPER, true)
	_line(_state[3], 0, y + 92, 15 if narrow else 16, MINT)
