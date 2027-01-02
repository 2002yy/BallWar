extends HBoxContainer

# Court presentation only. The existing command buttons retain input, focus,
# diplomacy and disabled states. The resource values come from the detail sheet.
const ATLAS = preload("res://assets/ui/court_dock.png")
const PLATE = preload("res://assets/ui/court_titanium.png")
const TITLE = preload("res://assets/ui/fonts/Strong.tres")
const CAPTIONS := ["火力", "储备", "建材", "弹珠"]
const KEYS := ["fire", "reserve", "materials", "balls"]
const GOLD := Color("#f6d696")
const QUIET := Color("#aac1cf")
var _side: Label
var _names: Array[Label] = []
var _counts: Array[Label] = []
var _saved := {}
var _message: Label
var keep_hint: Button
var _sections: Array[PanelContainer] = []
var _row: HBoxContainer
var _empty := StyleBoxEmpty.new()
var _skin := StyleBoxTexture.new()


func wrap(row: HBoxContainer, content: Control) -> PanelContainer:
	_row = row
	var section := PanelContainer.new()
	section.add_theme_stylebox_override("panel", _empty)
	section.visible = content.visible
	_sections.append(section)
	row.add_child(section)
	section.add_child(content)
	return section


func _icon(index: int) -> AtlasTexture:
	var tex := AtlasTexture.new()
	tex.atlas = ATLAS
	tex.region = Rect2(index % 3 * 96, index / 3 * 96, 96, 96)
	tex.filter_clip = true
	return tex


func _label(parent: Control, value: String, px: int, tint: Color) -> Label:
	var label := Label.new()
	label.text = value
	label.add_theme_font_size_override("font_size", px)
	label.add_theme_color_override("font_color", tint)
	label.mouse_filter = MOUSE_FILTER_IGNORE
	parent.add_child(label)
	return label


func _init() -> void:
	_skin.texture = PLATE
	for edge in 4:
		_skin.set_texture_margin(edge, 16)
	name = "CourtStock"
	visible = false
	texture_filter = TEXTURE_FILTER_LINEAR_WITH_MIPMAPS
	mouse_filter = MOUSE_FILTER_IGNORE
	add_theme_constant_override("separation", 15)
	for i in 5:
		var group := HBoxContainer.new()
		group.add_theme_constant_override("separation", 5)
		group.mouse_filter = MOUSE_FILTER_IGNORE
		add_child(group)
		var mark := TextureRect.new()
		mark.texture = _icon(i)
		mark.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
		mark.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
		mark.custom_minimum_size = Vector2.ONE * (24 if i == 0 else 20)
		mark.size_flags_vertical = SIZE_SHRINK_CENTER
		mark.mouse_filter = MOUSE_FILTER_IGNORE
		group.add_child(mark)
		if i == 0:
			_side = _label(group, "", 16, GOLD)
			_side.add_theme_font_override("font", TITLE)
			var rule := VSeparator.new()
			rule.custom_minimum_size.y = 18
			rule.size_flags_vertical = SIZE_SHRINK_CENTER
			add_child(rule)
		else:
			_names.append(_label(group, CAPTIONS[i - 1], 14, QUIET))
			var amount := _label(group, "", 17, Color("#ffefcf"))
			amount.add_theme_font_override("font", TITLE)
			_counts.append(amount)


func fit(width: float, mobile: bool, padded: bool, short_bar := false) -> void:
	if visible:
		var split := padded and not mobile
		var bar := _row.get_parent() as PanelContainer
		_skin.content_margin_top = 9 if split and not short_bar else 3
		_skin.content_margin_bottom = _skin.content_margin_top
		_skin.content_margin_left = 12 if split else 16
		_skin.content_margin_right = 12 if split else 10
		bar.add_theme_stylebox_override("panel", _empty if split else _skin)
		_row.add_theme_constant_override("separation", 14 if split else 7)
		for section in _sections:
			section.add_theme_stylebox_override("panel", _skin if split else _empty)
	var tight := width < 1100
	add_theme_constant_override("separation", 8 if tight else (12 if padded else 19))
	for label in _names:
		label.visible = not tight
	_side.visible = width >= 900
	for count in _counts:
		count.add_theme_font_size_override("font_size", 16 if tight else (19 if mobile else 17))


func refresh(panel, faction: int) -> void:
	_side.text = panel._faction_name(faction)
	var tint := GameConfig.faction_color(faction).lightened(0.36)
	if _side.get_theme_color("font_color") != tint:
		_side.add_theme_color_override("font_color", tint)
	for i in KEYS.size():
		_counts[i].text = panel._resource_labels[KEYS[i]].text
	accessibility_name = _side.text + " · " + panel._quick_resources.text
	var feed: String = panel._quick_event_label.text.trim_prefix("战争事件：")
	var hint: String = panel._field_hint.text
	var show_hint: bool = feed.is_empty() or feed == "战局展开中" or panel._main.is_game_over or panel._main.court_trial != null
	var action: String = panel.field_orders.dock_hint() if show_hint and not panel._main.is_game_over and panel._main.court_trial == null else ""
	if not action.is_empty():
		hint = action
	elif show_hint and is_instance_valid(keep_hint) and keep_hint.is_visible_in_tree():
		hint = "自动装弹  ·  点王城选集火" if _message.size.x >= 165 else "点王城选集火"
	_message.text = hint if show_hint else feed
	_message.tooltip_text = feed + "\n" + hint
	if panel._field_desk != null and not panel._main.is_game_over:
		if panel._main.player_settings.get("show_performance_info", false):
			_message.text = "%d FPS" % Engine.get_frames_per_second()
			_message.tooltip_text = panel._main._hud_ref("fps_label").text
		elif show_hint and action.is_empty() and _message.size.x < 260:
			_message.text = "点炮外交 · 点边境进攻" if _message.size.x >= 145 else "点敌炮外交"
	var tone := QUIET if show_hint else GOLD
	if _message.get_theme_color("font_color") != tone:
		_message.add_theme_color_override("font_color", tone)


func activate(panel, enabled: bool) -> void:
	visible = enabled
	_sections[0].visible = enabled
	_row.add_theme_constant_override("separation", 7 if enabled else 8)
	panel._quick_expand_btn.get_parent().add_theme_constant_override("separation", 7 if enabled else 8)
	for section in _sections:
		section.add_theme_stylebox_override("panel", _empty)
	panel._quick_identity.visible = not enabled
	panel._quick_resources.visible = not enabled
	var space: Control = panel._field_hint.get_parent()
	panel._field_hint.visible = not enabled and space.size.x >= 235
	panel._quick_event_label.visible = not enabled
	if not is_instance_valid(_message):
		_message = _label(space, "", 14, QUIET)
		_message.name = "CourtMessage"
		_message.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
		_message.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
		_message.clip_text = true
		_message.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
		_message.mouse_filter = Control.MOUSE_FILTER_PASS
		_message.set_anchors_and_offsets_preset(Control.PRESET_FULL_RECT)
	_message.visible = enabled
	if enabled:
		fit(panel._view_size.x, panel._main.is_mobile_layout, panel._main.runtime.current_layout.get("court_strip", false))
		refresh(panel, panel._ff())
	for action in panel._quick_direction_buttons + [panel._quick_expand_btn, panel._quick_incoming_btn]:
		_style_button(action, enabled, action == panel._quick_expand_btn, action == panel._quick_incoming_btn, panel._field_desk == null)
	panel._sync_expand_caption()
	panel._quick_expand_btn.icon = _icon(5) if enabled else null
	if enabled:
		panel._quick_expand_btn.add_theme_constant_override("icon_max_width", 18)
	else:
		panel._quick_expand_btn.remove_theme_constant_override("icon_max_width")


func _style_button(button: Button, enabled: bool, details: bool, incoming: bool, court: bool) -> void:
	if not enabled:
		for key in _saved.get(button, {}):
			button.add_theme_stylebox_override(key, _saved[button][key])
		_saved.erase(button)
		button.remove_theme_font_override("font")
		button.custom_minimum_size = Vector2(78 if details else (0 if incoming else 60), 32)
		return
	_saved[button] = {}
	button.add_theme_font_override("font", TITLE)
	button.custom_minimum_size.x = 94 if details else 83
	for state in ["normal", "pressed", "hover", "hover_pressed", "disabled"]:
		_saved[button][state] = button.get_theme_stylebox(state)
		var face := StyleBoxFlat.new()
		face.content_margin_left = 6
		face.content_margin_right = 6
		face.set_corner_radius_all(6)
		face.bg_color = Color("#233b4a") if details else Color("#162836")
		if state == "pressed" or state == "hover_pressed":
			face.bg_color = GOLD if state == "hover_pressed" else Color("#e7bd7d")
			face.border_width_top = 1
			face.border_color = Color("#fff2c4")
			if not details and not incoming and state == "pressed" and court:
				face.bg_color = Color("#8ac8c6")
				face.border_color = Color("#b7ede5")
		elif state == "hover":
			face.bg_color = Color("#38586a")
		elif state == "disabled":
			face.bg_color = Color("#101c25")
		elif incoming:
			face.bg_color = Color("#493727")
		button.add_theme_stylebox_override(state, face)
