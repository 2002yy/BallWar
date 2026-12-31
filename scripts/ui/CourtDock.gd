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
var _skin: StyleBoxTexture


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


func fit(width: float, mobile: bool, padded: bool) -> void:
	if visible and _skin != null:
		_skin.content_margin_top = 9 if padded and not mobile else 3
		_skin.content_margin_bottom = _skin.content_margin_top
	var tight := width < 1100
	add_theme_constant_override("separation", 8 if tight else 19)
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
	_message.text = hint if show_hint else feed
	_message.tooltip_text = feed + "\n" + hint
	var tone := QUIET if show_hint else GOLD
	if _message.get_theme_color("font_color") != tone:
		_message.add_theme_color_override("font_color", tone)


func activate(panel, enabled: bool) -> void:
	visible = enabled
	var row := get_parent() as HBoxContainer
	row.add_theme_constant_override("separation", 7 if enabled else 8)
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
		var skin := StyleBoxTexture.new()
		_skin = skin
		skin.texture = PLATE
		for edge in 4:
			skin.set_texture_margin(edge, 16)
		var mobile: bool = panel._main.is_mobile_layout
		skin.content_margin_left = 16
		skin.content_margin_right = 10
		skin.content_margin_top = 3 if mobile else 9
		skin.content_margin_bottom = 3 if mobile else 9
		panel._quick_bar.add_theme_stylebox_override("panel", skin)
		refresh(panel, panel._ff())
	for action in panel._quick_direction_buttons + [panel._quick_expand_btn, panel._quick_incoming_btn]:
		_style_button(action, enabled, action == panel._quick_expand_btn, action == panel._quick_incoming_btn)
	panel._sync_expand_caption()
	panel._quick_expand_btn.icon = _icon(5) if enabled else null
	if enabled:
		panel._quick_expand_btn.add_theme_constant_override("icon_max_width", 18)
	else:
		panel._quick_expand_btn.remove_theme_constant_override("icon_max_width")


func _style_button(button: Button, enabled: bool, details: bool, incoming: bool) -> void:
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
		elif state == "hover":
			face.bg_color = Color("#38586a")
		elif state == "disabled":
			face.bg_color = Color("#101c25")
		elif incoming:
			face.bg_color = Color("#493727")
		button.add_theme_stylebox_override(state, face)
